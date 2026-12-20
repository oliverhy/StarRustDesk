//! Normalize H.264 encoder access units without exposing raw screen buffers.
use crate::{AccessUnit, VIDEO_CAP};

const MAX_NALS: usize = 256;
const MAX_PARAMETER_SET: usize = 64 * 1024;

#[derive(Default)]
pub(crate) struct Avc {
    sps: Vec<Vec<u8>>,
    pps: Vec<Vec<u8>>,
    length_bytes: Option<usize>,
    ready: bool,
}

fn prefix(data: &[u8]) -> Option<usize> {
    if data.starts_with(&[0, 0, 0, 1]) {
        Some(4)
    } else if data.starts_with(&[0, 0, 1]) {
        Some(3)
    } else {
        None
    }
}

fn chunk<'a>(buf: &'a [u8], n: usize, at: &mut usize) -> Result<&'a [u8], ()> {
    let end = at.checked_add(n).ok_or(())?;
    let result = buf.get(*at..end).ok_or(())?;
    *at = end;
    Ok(result)
}

fn length_nal<'a>(data: &'a [u8], size: usize, at: &mut usize) -> Result<&'a [u8], ()> {
    let n = chunk(data, size, at)?
        .iter()
        .fold(0usize, |n, b| (n << 8) | usize::from(*b));
    chunk(data, n, at)
}

fn split(data: &[u8], length_bytes: Option<usize>) -> Result<Vec<&[u8]>, ()> {
    let mut nals = Vec::new();
    if let Some(size) = length_bytes {
        let mut at = 0;
        while at < data.len() && nals.len() < MAX_NALS {
            nals.push(length_nal(data, size, &mut at)?);
        }
        return if at == data.len() { Ok(nals) } else { Err(()) };
    }
    let mut from = prefix(data).ok_or(())?;
    let mut at = from;
    while at < data.len() {
        if let Some(n) = prefix(&data[at..]) {
            if nals.len() + 1 >= MAX_NALS {
                return Err(());
            }
            nals.push(&data[from..at]);
            at += n;
            from = at;
        } else {
            at += 1;
        }
    }
    nals.push(&data[from..]);
    Ok(nals)
}

type ConfigNals<'a> = (usize, Vec<&'a [u8]>);

fn configuration(data: &[u8]) -> Result<ConfigNals<'_>, ()> {
    if data.len() < 7 || data[0] != 1 || data[4] & 0xfc != 0xfc || data[5] & 0xe0 != 0xe0 {
        return Err(());
    }
    let size = usize::from((data[4] & 3) + 1);
    if size == 3 {
        return Err(());
    }
    let mut at = 6;
    let mut nals = Vec::new();
    for _ in 0..data[5] & 31 {
        let data = length_nal(data, 2, &mut at)?;
        if data.first().map(|b| b & 31) != Some(7) {
            return Err(());
        }
        nals.push(data);
    }
    let count = chunk(data, 1, &mut at)?[0];
    for _ in 0..count {
        let data = length_nal(data, 2, &mut at)?;
        if data.first().map(|b| b & 31) != Some(8) {
            return Err(());
        }
        nals.push(data);
    }
    if nals.len() > MAX_NALS {
        return Err(());
    }
    Ok((size, nals))
}

fn append(out: &mut Vec<u8>, nal: &[u8]) -> Result<(), ()> {
    if out.len() + 4 + nal.len() > VIDEO_CAP - 128 {
        return Err(());
    }
    out.extend_from_slice(&[0, 0, 0, 1]);
    out.extend_from_slice(nal);
    Ok(())
}

impl Avc {
    pub(crate) fn require_keyframe(&mut self) {
        self.ready = false;
    }

    pub(crate) fn cache_initial_config(&mut self, data: &[u8]) -> Result<(), ()> {
        let result = self.push(data, true, 0).map(|_| ());
        self.ready = false;
        result
    }

    pub(crate) fn push(
        &mut self,
        data: &[u8],
        codec_data: bool,
        pts_ms: i64,
    ) -> Result<Option<AccessUnit>, ()> {
        if data.is_empty() || data.len() > VIDEO_CAP - 128 {
            return Err(());
        }
        let nals = if codec_data && prefix(data).is_none() {
            let (size, nals) = configuration(data)?;
            self.length_bytes = Some(size);
            nals
        } else {
            // Encoders may emit separate Annex-B parameter sets before the frame data.
            split(data, if codec_data { None } else { self.length_bytes })?
        };
        let mut sps = Vec::new();
        let mut pps = Vec::new();
        let mut picture = Vec::new();
        let mut key = false;
        let mut vcl = false;
        for nal in nals {
            let header = *nal.first().ok_or(())?;
            if header & 0x80 != 0 {
                return Err(());
            }
            match header & 31 {
                7 | 8 if nal.len() > MAX_PARAMETER_SET => return Err(()),
                7 => sps.push(nal.to_vec()),
                8 => pps.push(nal.to_vec()),
                1..=5 => {
                    key |= header & 31 == 5;
                    vcl = true;
                    picture.push(nal);
                }
                6 | 9 | 12 => picture.push(nal),
                _ => return Err(()),
            }
        }
        if !sps.is_empty() && sps != self.sps {
            self.sps = sps;
            self.ready = false;
        }
        if !pps.is_empty() && pps != self.pps {
            self.pps = pps;
            self.ready = false;
        }
        if !vcl || (!self.ready && !key) || (key && (self.sps.is_empty() || self.pps.is_empty())) {
            return Ok(None);
        }
        let mut annex_b = Vec::new();
        if key {
            for nal in self.sps.iter().chain(&self.pps) {
                append(&mut annex_b, nal)?;
            }
        }
        for nal in picture {
            append(&mut annex_b, nal)?;
        }
        self.ready = true;
        Ok(Some(AccessUnit {
            annex_b,
            key,
            pts_ms: pts_ms.max(0),
        }))
    }
}

#[cfg(test)]
mod tests {
    use super::*;
    #[test]
    fn adds_parameter_sets_to_idr_and_waits_after_configuration_changes() {
        let mut a = Avc::default();
        assert!(a.push(&[0, 0, 1, 0x67, 0x11], true, 0).unwrap().is_none());
        assert!(a.push(&[0, 0, 1, 0x68, 0x22], true, 0).unwrap().is_none());
        assert!(a.push(&[0, 0, 1, 0x41, 0x11], false, 9).unwrap().is_none());
        let frame = a.push(&[0, 0, 1, 0x65, 0x33], false, 20).unwrap().unwrap();
        assert_eq!(
            crate::annex_b_markers(&frame.annex_b).unwrap(),
            (true, true, true)
        );
        assert!(a.push(&[0, 0, 1, 0x41, 0x44], false, 30).unwrap().is_some());
        a.push(&[0, 0, 1, 0x68, 0x99], true, 0).unwrap();
        assert!(a.push(&[0, 0, 1, 0x41, 0x11], false, 40).unwrap().is_none());
    }
    #[test]
    fn avcc_normalizes_and_checks_lengths() {
        let mut a = Avc::default();
        a.push(
            &[
                1, 66, 0, 30, 255, 225, 0, 2, 0x67, 0x11, 1, 0, 2, 0x68, 0x22,
            ],
            true,
            0,
        )
        .unwrap();
        assert!(a.push(&[0, 0, 0, 8, 0x65, 0x33], false, 10).is_err());
        let frame = a
            .push(&[0, 0, 0, 2, 0x65, 0x33], false, 12)
            .unwrap()
            .unwrap();
        assert_eq!(
            crate::annex_b_markers(&frame.annex_b).unwrap(),
            (true, true, true)
        );
    }

    #[test]
    fn after_queue_loss_resumes_only_at_an_idr_with_parameter_sets() {
        let mut a = Avc::default();
        let config = [0, 0, 1, 0x67, 0x11, 0, 0, 1, 0x68, 0x22];
        a.cache_initial_config(&config).unwrap();
        let key = [0, 0, 1, 0x65, 0x33];
        assert!(a.push(&key, false, 1).unwrap().is_some());
        a.require_keyframe();
        assert!(a.push(&[0, 0, 1, 0x41, 0x44], false, 2).unwrap().is_none());
        let frame = a.push(&key, false, 4).unwrap().unwrap();
        assert_eq!(
            crate::annex_b_markers(&frame.annex_b).unwrap(),
            (true, true, true)
        );
    }
}
