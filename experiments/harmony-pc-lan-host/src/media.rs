//! Per-connection data channels. The owner's grant is an upper bound;
// remote options can mute a channel, never raise that bound.
use super::*;
use hbb_common::message_proto::{
    option_message::BoolOption, AudioFormat, AudioFrame, Clipboard, ClipboardFormat, OptionMessage,
};
use std::{collections::VecDeque, sync::Mutex};

pub(super) const TEXT: u8 = 1;
pub(super) const AUDIO: u8 = 2;
pub(super) const TEXT_LIMIT: usize = 64 * 1024;
pub(super) const MEDIA_CAP: usize = TEXT_LIMIT + 1024;

pub(super) fn unpack(data: &[u8], compressed: bool, limit: usize) -> Option<Vec<u8>> {
    if data.len() > limit { return None; }
    if !compressed { return Some(data.to_vec()); }
    // decode_all would allocate an attacker-controlled amount of memory.
    let mut decoder = zstd::bulk::Decompressor::new().ok()?;
    decoder.set_parameter(zstd::zstd_safe::DParameter::WindowLogMax(20)).ok()?;
    decoder.decompress(data, limit).ok()
}

pub(super) fn valid_text(data: &[u8]) -> bool {
    !data.is_empty() && data.len() <= TEXT_LIMIT && !data.contains(&0) && std::str::from_utf8(data).is_ok()
}

pub(super) fn view_only(opts: &OptionMessage) -> bool {
    !matches!(opts.disable_keyboard.enum_value(), Ok(BoolOption::NotSet | BoolOption::No))
}

pub(super) fn remote_mask(previous: u8, opts: &OptionMessage) -> u8 {
    let mut result = previous;
    for (bit, flag) in [(TEXT, opts.disable_clipboard), (AUDIO, opts.disable_audio)] {
        match flag.enum_value() {
            Ok(BoolOption::NotSet) => (),
            Ok(BoolOption::No) => result |= bit,
            _ => result &= !bit,
        }
    }
    result
}

#[derive(Default)]
struct Buffer {
    allowed: u8,
    remote: u8,
    keyboard: bool,
    revision: u64,
    synchronized: bool,
    incoming: Option<Zeroizing<Vec<u8>>>,
    outgoing: Option<Zeroizing<Vec<u8>>>,
    audio_generation: u64,
    samples: VecDeque<Vec<u8>>,
}

impl Buffer {
    fn mask(&self) -> u8 {
        self.allowed & self.remote & (if self.keyboard { TEXT | AUDIO } else { AUDIO })
    }
    fn purge(&mut self) {
        let mask = self.mask();
        if mask & TEXT == 0 {
            self.synchronized = false;
            self.incoming = None;
            self.outgoing = None;
        }
        if mask & AUDIO == 0 { self.samples.clear(); }
    }
}

#[derive(Default)]
pub(super) struct Channels {
    buffer: Mutex<Buffer>,
    pub wake: hbb_common::tokio::sync::Notify,
}

impl Channels {
    fn change(&self, f: impl FnOnce(&mut Buffer)) {
        if let Ok(mut b) = self.buffer.lock() {
            let muted = b.mask() & AUDIO == 0;
            f(&mut b);
            if muted && b.mask() & AUDIO != 0 {
                b.audio_generation = b.audio_generation.saturating_add(1);
            }
            b.purge();
            self.wake.notify_one();
        }
    }
    pub fn allowed(&self) -> u8 { self.buffer.lock().map_or(0, |b| b.allowed) }
    pub fn mask(&self) -> u8 { self.buffer.lock().map_or(0, |b| b.mask()) }
    pub fn grant(&self, bits: u8) { self.change(|b| b.allowed = bits & (TEXT | AUDIO)); }
    pub fn restrict(&self, bits: u8) { self.change(|b| b.allowed &= bits); }
    pub fn keyboard(&self, on: bool) {
        self.change(|b| {
            // A real local takeover is final for clipboard access. A new
            // keyboard consent must not resurrect a previous text grant.
            if !on && b.keyboard { b.allowed &= !TEXT; }
            b.keyboard = on;
        });
    }
    pub fn peer(&self, bits: u8) { self.change(|b| b.remote = bits); }
    // A paste refers to one version of the current session's text, never to
    // the clipboard that happened to be on the PC before the grant.
    pub fn clipboard_state(&self) -> Option<(u64, bool)> {
        let b = self.buffer.lock().ok()?;
        (b.mask() & TEXT != 0).then_some((b.revision, b.synchronized))
    }
    pub fn receive_list(&self, clips: Vec<Clipboard>) {
        // A new image/file-only clipboard also supersedes the previous text.
        // Invalidate queued paste, without changing the local clipboard.
        self.receive(clips.into_iter().find(|item|
            item.format.enum_value() == Ok(ClipboardFormat::Text)).unwrap_or_default());
    }
    pub fn receive(&self, clip: Clipboard) {
        if self.mask() & TEXT == 0 { return; }
        let value = (clip.format.enum_value() == Ok(ClipboardFormat::Text))
            .then(|| unpack(&clip.content, clip.compress, TEXT_LIMIT)).flatten()
            .filter(|v| valid_text(v)).map(Zeroizing::new);
        self.change(|b| {
            b.revision = b.revision.saturating_add(1);
            b.synchronized = false;
            b.incoming = value;
            b.outgoing = None;
        });
    }
    pub fn take(&self) -> Option<Zeroizing<Vec<u8>>> {
        let mut b = self.buffer.lock().ok()?;
        let text = b.incoming.take()?;
        b.synchronized = true;
        Some(text)
    }
    pub fn copy(&self, text: &[u8]) -> bool {
        if !valid_text(text) { return false; }
        let Ok(mut b) = self.buffer.lock() else { return false; };
        if b.mask() & TEXT == 0 { return false; }
        b.revision = b.revision.saturating_add(1);
        b.incoming = None;
        b.synchronized = true;
        b.outgoing = Some(Zeroizing::new(text.to_vec()));
        self.wake.notify_one();
        true
    }
    // Zero means muted. A fast off/on transition invalidates both native
    // partial frames and any encoder callback that was already in flight.
    pub fn audio_generation(&self) -> u64 {
        self.buffer.lock().map_or(0, |b| if b.mask() & AUDIO != 0 { b.audio_generation } else { 0 })
    }
    pub fn audio(&self, generation: u64, opus: &[u8]) {
        if opus.is_empty() || opus.len() > 1275 { return; }
        let Ok(mut b) = self.buffer.try_lock() else { return; };
        if generation == 0 || generation != b.audio_generation || b.mask() & AUDIO == 0 { return; }
        if b.samples.len() == 4 { b.samples.pop_front(); }
        b.samples.push_back(opus.to_vec());
        self.wake.notify_one();
    }
    pub fn pop(&self) -> Option<(u8, Message)> {
        let mut b = self.buffer.lock().ok()?;
        let mut msg = Message::new();
        let kind = if let Some(text) = b.outgoing.take() {
            msg.set_clipboard(Clipboard {
                content: Bytes::copy_from_slice(&text),
                ..Default::default()
            });
            TEXT
        } else {
            msg.set_audio_frame(AudioFrame { data: b.samples.pop_front()?.into(), ..Default::default() });
            AUDIO
        };
        if !b.samples.is_empty() { self.wake.notify_one(); }
        Some((kind, msg))
    }
}

pub(super) fn format() -> Message {
    let mut msg = Message::new();
    let mut misc = Misc::new();
    misc.set_audio_format(AudioFormat { sample_rate: 48000, channels: 2, ..Default::default() });
    msg.set_misc(misc);
    msg
}
#[cfg(test)]
mod tests {
    use super::*;

    #[test]
    fn no_permission_escalation_or_replay_after_revocation() {
        let c = Channels::default();
        let clip = || Clipboard { content: Bytes::from_static(b"text"), ..Default::default() };
        c.peer(255);
        c.keyboard(true);
        assert_eq!(c.mask(), 0);
        c.grant(AUDIO | TEXT);
        assert!(c.copy(b"out"));
        c.receive(clip());
        c.audio(c.audio_generation(), &[1, 2, 3]);
        c.keyboard(false);
        assert_eq!(c.mask(), AUDIO);
        assert!(c.take().is_none());
        assert_eq!(c.pop().unwrap().0, AUDIO);
        assert!(!c.copy(b"no keyboard"));
        c.receive(clip());
        c.keyboard(true);
        assert!(c.take().is_none() && c.pop().is_none());
        assert!(!c.copy(b"new"));
        c.grant(AUDIO | TEXT);
        assert!(c.copy(b"new"));
        c.receive(clip());
        c.audio(c.audio_generation(), &[4]);
        c.restrict(0);
        c.peer(255);
        c.keyboard(true);
        assert_eq!(c.mask(), 0);
        assert!(c.pop().is_none() && c.take().is_none());
    }

    #[test]
    fn non_text_update_invalidates_a_previous_paste() {
        let c = Channels::default();
        c.peer(TEXT);
        c.grant(TEXT);
        c.keyboard(true);
        let text = || Clipboard { content: Bytes::from_static(b"text"), ..Default::default() };
        let mut other = text();
        other.format = hbb_common::protobuf::EnumOrUnknown::from_i32(99);
        c.receive_list(vec![other.clone(), text()]);
        assert!(c.take().is_some());
        let (revision, synced) = c.clipboard_state().unwrap();
        assert!(synced);
        c.receive_list(vec![other]);
        assert_eq!(c.clipboard_state(), Some((revision + 1, false)));
        assert!(c.take().is_none());
        c.receive_list(vec![text()]);
        c.receive_list(vec![]);
        assert!(c.take().is_none());
    }

    #[test]
    fn audio_mute_flushes_packets_and_rejects_in_flight_callbacks() {
        let c = Channels::default();
        c.grant(AUDIO);
        assert_eq!(c.audio_generation(), 0);
        c.peer(AUDIO);
        let first = c.audio_generation();
        assert!(first > 0);
        c.audio(first, &[1]);
        c.peer(0);
        assert!(c.pop().is_none());
        assert_eq!(c.audio_generation(), 0);
        c.peer(AUDIO);
        let second = c.audio_generation();
        assert!(second > first);
        c.audio(first, &[2]);
        assert!(c.pop().is_none());
        c.audio(second, &[3]);
        assert_eq!(c.pop().unwrap().1.audio_frame().data[0], 3);
        c.restrict(0);
        c.audio(second, &[4]);
        assert!(c.pop().is_none());
    }

    #[test]
    fn unicode_bounded_decode_and_peer_mute() {
        let c = Channels::default();
        c.grant(255);
        c.keyboard(true);
        let mut opt = OptionMessage::new();
        opt.disable_audio = BoolOption::Yes.into();
        c.peer(remote_mask(AUDIO | TEXT, &opt));
        assert_eq!(c.mask(), TEXT);
        let sample = "文字🌳".repeat(100);
        let compressed = |s: &[u8]| Clipboard {
            content: zstd::bulk::compress(s, 1).unwrap().into(), compress: true, ..Default::default()
        };
        c.receive(compressed(sample.as_bytes()));
        assert_eq!(c.take().unwrap().as_slice(), sample.as_bytes());
        c.receive(compressed(&vec![b'x'; TEXT_LIMIT+1]));
        c.receive(compressed(&[0xff]));
        c.receive(compressed(b"x\0y"));
        let mut image = compressed(b"not text");
        image.format = hbb_common::protobuf::EnumOrUnknown::from_i32(99);
        c.receive(image);
        assert!(c.take().is_none());
        assert!(!c.copy(&vec![b'x'; TEXT_LIMIT+1]));
        assert!(c.copy(sample.as_bytes()));
        assert_eq!(c.pop().unwrap().1.clipboard().content.as_ref(), sample.as_bytes());
        assert!(c.pop().is_none());
        c.peer(AUDIO);
        for n in 0..10 { c.audio(c.audio_generation(), &[n]); }
        for n in 6..10 { assert_eq!(c.pop().unwrap().1.audio_frame().data[0], n); }
        assert!(c.pop().is_none());
        c.audio(c.audio_generation(), &[1; 1300]);
        assert!(c.pop().is_none());
        let format = format();
        assert_eq!(format.misc().audio_format().channels, 2);
        assert_eq!(format.misc().audio_format().sample_rate, 48000);
    }
}
