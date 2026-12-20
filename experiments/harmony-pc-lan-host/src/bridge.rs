//! Narrow C ABI for the separate 2-in-1 HAP. Native callbacks cannot start a LAN session.
use crate::{
    avc::Avc,
    input_pad::{InputPad, PadSnapshot, Rect, Scope, Sink},
    lab_broker::Broker,
    lan::{LanPlan, OneAttempt},
    AccessUnit, ResultType, VIDEO_CAP,
};
use hbb_common::tokio::{
    self, select,
    sync::{mpsc, oneshot},
    time::{timeout, Duration},
};
use std::{
    net::{Ipv4Addr, SocketAddrV4},
    sync::{
        atomic::{AtomicBool, AtomicI32, AtomicU64, Ordering::SeqCst},
        Arc, Mutex,
    },
};
use zeroize::Zeroizing;

const WAITING: i32 = 1;
const ASK_LOCAL: i32 = 2;
const CHOOSER: i32 = 3;
const GRANTED: i32 = 4;
const STREAMING: i32 = 5;
const ENDED: i32 = 6;
const FAILED: i32 = 7;
const REVOKED: i32 = 8;

type Pairing = Option<(String, Zeroizing<String>)>;
struct Trial {
    epoch: u64,
    state: AtomicI32,
    failure: AtomicI32,
    progress: crate::Progress,
    access: AtomicI32, // temporary, fixed, enrollment requested, verified V2
    sent: AtomicU64,
    request_idr: AtomicBool,
    pairing: Mutex<Pairing>,
    broker_key: Option<String>,
    approval: Mutex<Option<oneshot::Sender<(i32, i32)>>>,
    stop: Mutex<Option<oneshot::Sender<()>>>,
    avc: Mutex<Avc>,
    video: mpsc::Sender<AccessUnit>,
    pad: InputPad,
}

static CURRENT: Mutex<Option<Arc<Trial>>> = Mutex::new(None);
static EPOCH: AtomicU64 = AtomicU64::new(1);

fn current(epoch: u64) -> Option<Arc<Trial>> {
    CURRENT
        .lock()
        .ok()?
        .as_ref()
        .filter(|t| t.epoch == epoch)
        .cloned()
}

impl Trial {
    fn move_to(&self, from: i32, to: i32) -> bool {
        self.state
            .compare_exchange(from, to, SeqCst, SeqCst)
            .is_ok()
    }

    fn clear_pairing(&self) {
        if let Ok(mut pairing) = self.pairing.lock() {
            *pairing = None;
        }
    }

    fn finish(&self, to: i32, reason: i32) {
        // Resource release remains safe if the user disconnects concurrently with I/O failure.
        if self
            .state
            .fetch_update(SeqCst, SeqCst, |s| (s < ENDED).then_some(to))
            .is_ok()
        {
            self.failure.store(reason, SeqCst);
        }
        self.clear_pairing();
        self.pad.disable(55); // Capture stopped or the encrypted session ended.
        if let Ok(mut stop) = self.stop.lock() {
            if let Some(tx) = stop.take() {
                let _ = tx.send(());
            }
        }
    }
}

async fn run(
    t: &Trial,
    attempt: OneAttempt,
    approval: oneshot::Receiver<(i32, i32)>,
    video: mpsc::Receiver<AccessUnit>,
    stop: oneshot::Receiver<()>,
    broker: Option<Broker>,
) {
    let mut stage = 11;
    let result: ResultType<()> = select! {
        biased;
        _ = stop => Ok(()),
        result = async {
            let pending = if let Some(broker) = broker {
                stage = 16;
                let listeners = broker.open().await?;
                stage = 11;
                select! {
                    result = attempt.wait_tracked(&t.progress) => result?,
                    result = broker.run(listeners, &t.progress) => {
                        result?;
                        return Ok(());
                    }
                }
            } else {
                attempt.wait_tracked(&t.progress).await?
            };
            t.clear_pairing();
            if pending.enrollment.is_some() { t.access.store(2,SeqCst); }
            if pending.trusted { t.access.store(3,SeqCst); }
            if !t.move_to(WAITING, ASK_LOCAL) { return Ok(()); }
            stage = 12;
            let (w,h) = timeout(Duration::from_secs(55), approval).await??;
            if !t.move_to(GRANTED, STREAMING) { return Ok(()); }
            stage = 13;
            let (_hold, revocation) = oneshot::channel();
            // The outer stop branch drops the whole transport even during a write.
            pending.serve_counted(w, h, video, revocation, Some(&t.sent), Some(&t.pad)).await
        } => result,
    };
    if result.is_err() {
        t.finish(
            FAILED,
            if stage == 11 {
                stage.max(t.progress.get())
            } else {
                stage
            },
        );
    } else {
        t.finish(ENDED, 0);
    }
}

/// IPv4 arguments are host-order numbers representing four network-order address bytes.
#[no_mangle]
pub extern "C" fn slh_begin(local: u32, broker: u32, port: u16, peer: u32) -> u64 {
    let Ok(plan) = LanPlan::new(
        Ipv4Addr::from(local),
        SocketAddrV4::new(Ipv4Addr::from(broker), port),
        Ipv4Addr::from(peer),
    ) else {
        return 0;
    };
    let attempt = OneAttempt::arm(plan);
    let broker = (broker == local).then(|| {
        Broker::create(
            Ipv4Addr::from(local),
            port,
            Ipv4Addr::from(peer),
            attempt.id_for_local_display(),
        )
    });
    launch(attempt, broker, false)
}

#[no_mangle]
pub extern "C" fn slh_access(epoch: u64) -> i32 {
    current(epoch).map_or(0, |t| t.access.load(SeqCst))
}

/// The NAPI owner serializes this call with stop/start. Strings are checked,
/// bounded NUL-terminated buffers owned by the caller for this call only.
#[no_mangle]
pub unsafe extern "C" fn slh_fixed(
    addr: *const std::ffi::c_char,
    key: *const std::ffi::c_char,
    password: *const std::ffi::c_char,
    action: u32,
    local: u32,
    peer: u32,
    relay: *const std::ffi::c_char,
) -> i64 {
    use std::ffi::CStr;
    if addr.is_null() || key.is_null() || password.is_null() {
        return -1;
    }
    let (Ok(host), Ok(pin)) = (
        unsafe { CStr::from_ptr(addr) }.to_str(),
        unsafe { CStr::from_ptr(key) }.to_str(),
    ) else {
        return -2;
    };
    let Ok(server) = crate::fixed::Server::parse(host, pin) else {
        return -2;
    };
    let Ok(slot) = CURRENT.lock() else { return -1 };
    if slot.as_ref().is_some_and(|t| t.state.load(SeqCst) < ENDED) {
        return -4;
    }
    if action != 3 && action != 5 {
        return crate::fixed::profile(
            server,
            action,
            unsafe { CStr::from_ptr(password) }.to_bytes(),
        )
        .unwrap_or(-1);
    }
    let Ok(Some(account)) = crate::fixed::Account::load(server, false) else {
        return -1;
    };
    let internet = if relay.is_null() {
        None
    } else {
        let Ok(config) = unsafe { CStr::from_ptr(relay) }.to_str() else { return -2 };
        let Ok(target) = crate::routes::Relay::configured(&account.server, config, pin) else {
            return -2;
        };
        Some(target)
    };
    let Ok(attempt) = OneAttempt::registered(local.into(), peer.into(), account, action == 5, internet) else {
        return -5;
    };
    drop(slot);
    launch(attempt, None, true) as i64
}

fn launch(attempt: OneAttempt, broker: Option<Broker>, fixed: bool) -> u64 {
    let Ok(mut slot) = CURRENT.lock() else {
        return 0;
    };
    if slot.as_ref().is_some_and(|t| t.state.load(SeqCst) < ENDED) {
        return 0;
    }
    let broker_key = broker.as_ref().map(|b| b.key().to_owned());
    let epoch = EPOCH.fetch_add(1, SeqCst);
    let (app_tx, app_rx) = oneshot::channel();
    let (stop_tx, stop_rx) = oneshot::channel();
    let (video, rx) = mpsc::channel(8);
    let trial = Arc::new(Trial {
        epoch,
        state: AtomicI32::new(WAITING),
        failure: AtomicI32::new(0),
        progress: crate::Progress::default(),
        access: AtomicI32::new(i32::from(fixed)),
        sent: AtomicU64::new(0),
        request_idr: AtomicBool::new(false),
        pairing: Mutex::new(Some((
            attempt.id_for_local_display().to_owned(),
            Zeroizing::new(attempt.code_for_local_display().to_owned()),
        ))),
        broker_key,
        approval: Mutex::new(Some(app_tx)),
        stop: Mutex::new(Some(stop_tx)),
        avc: Mutex::new(Avc::default()),
        video,
        pad: InputPad::default(),
    });
    let task = trial.clone();
    let worker = std::thread::Builder::new()
        .name("lan-host".to_owned())
        .spawn(move || {
            match tokio::runtime::Builder::new_current_thread()
                .enable_all()
                .build()
            {
                Ok(rt) => rt.block_on(run(&task, attempt, app_rx, rx, stop_rx, broker)),
                Err(_) => task.finish(FAILED, 10),
            }
        });
    if worker.is_err() {
        return 0;
    }
    *slot = Some(trial);
    epoch
}

#[no_mangle]
pub extern "C" fn slh_trust_result(epoch: u64) -> i32 {
    current(epoch).map_or(0, |s| s.progress.trust())
}

#[no_mangle]
pub extern "C" fn slh_route(epoch: u64) -> i32 {
    current(epoch).map_or(0, |s| s.progress.route.load(SeqCst))
}

#[no_mangle]
pub extern "C" fn slh_progress(epoch: u64) -> i32 {
    current(epoch).map_or(0, |s| s.progress.get())
}

#[no_mangle]
pub extern "C" fn slh_state(epoch: u64) -> i32 {
    current(epoch).map_or(0, |s| s.state.load(SeqCst))
}

#[no_mangle]
pub extern "C" fn slh_failure(epoch: u64) -> i32 {
    current(epoch).map_or(0, |s| s.failure.load(SeqCst))
}

#[no_mangle]
pub extern "C" fn slh_sent(epoch: u64) -> u64 {
    current(epoch).map_or(0, |s| s.sent.load(SeqCst))
}

#[no_mangle]
pub extern "C" fn slh_input_enable(
    epoch: u64,
    left: i32,
    top: i32,
    right: i32,
    bottom: i32,
    text_mode: bool,
    sink: Option<Sink>,
) -> bool {
    current(epoch).is_some_and(|t| {
        t.pad.enable_mode(
            Rect {
                left,
                top,
                right,
                bottom,
            },
            sink,
            if text_mode { Scope::Editor } else { Scope::Pad },
            || t.state.load(SeqCst) == STREAMING && t.sent.load(SeqCst) > 0,
        )
    })
}

#[no_mangle]
pub extern "C" fn slh_desktop_enable(epoch: u64, w: i32, h: i32, sink: Option<Sink>) -> bool {
    current(epoch).is_some_and(|t| {
        t.pad.enable_mode(
            Rect {
                left: 0,
                top: 0,
                right: w,
                bottom: h,
            },
            sink,
            Scope::Desktop,
            || t.state.load(SeqCst) == STREAMING && t.sent.load(SeqCst) > 0,
        )
    })
}

#[no_mangle]
pub extern "C" fn slh_input_blackhole_for_test(epoch: u64) -> bool {
    current(epoch).is_some_and(|t| t.state.load(SeqCst) == STREAMING && t.pad.blackhole_for_test())
}

#[no_mangle]
pub extern "C" fn slh_input_pump(epoch: u64) {
    if let Some(t) = current(epoch) {
        if t.state.load(SeqCst) == STREAMING {
            t.pad.pump();
        } else {
            t.pad.disable(55);
        }
    }
}

#[no_mangle]
pub extern "C" fn slh_input_disable(epoch: u64, reason: i32) {
    if let Some(t) = current(epoch) {
        t.pad.disable(reason);
    }
}

#[no_mangle]
pub unsafe extern "C" fn slh_input_snapshot(epoch: u64, out: *mut PadSnapshot) {
    if !out.is_null() {
        unsafe {
            out.write(current(epoch).map_or_else(PadSnapshot::default, |t| t.pad.snapshot()));
        }
    }
}

#[no_mangle]
pub extern "C" fn slh_take_idr_request(epoch: u64) -> bool {
    current(epoch).is_some_and(|t| {
        matches!(t.state.load(SeqCst), GRANTED | STREAMING) && t.request_idr.swap(false, SeqCst)
    })
}

#[no_mangle]
pub unsafe extern "C" fn slh_pairing(epoch: u64, id: *mut u8, code: *mut u8) -> bool {
    const ID: usize = 16;
    const CODE: usize = 32;
    if id.is_null() || code.is_null() {
        return false;
    }
    // Contract: C++ must supply writable arrays of exactly these minimum sizes.
    let id = unsafe { std::slice::from_raw_parts_mut(id, ID) };
    let code = unsafe { std::slice::from_raw_parts_mut(code, CODE) };
    id.fill(0);
    code.fill(0);
    let Some(t) = current(epoch) else {
        return false;
    };
    let Ok(pair) = t.pairing.lock() else {
        return false;
    };
    let Some((a, b)) = pair.as_ref() else {
        return false;
    };
    if t.state.load(SeqCst) != WAITING || a.len() >= ID || b.len() >= CODE {
        return false;
    }
    id[..a.len()].copy_from_slice(a.as_bytes());
    code[..b.len()].copy_from_slice(b.as_bytes());
    true
}

#[no_mangle]
pub unsafe extern "C" fn slh_broker_key(epoch: u64, key: *mut u8) -> bool {
    const CAP: usize = 48;
    if key.is_null() {
        return false;
    }
    let key = unsafe { std::slice::from_raw_parts_mut(key, CAP) };
    key.fill(0);
    let Some(t) = current(epoch) else {
        return false;
    };
    let Some(public_key) = t.broker_key.as_ref() else {
        return false;
    };
    if t.state.load(SeqCst) != WAITING || public_key.len() >= CAP {
        return false;
    }
    key[..public_key.len()].copy_from_slice(public_key.as_bytes());
    true
}

#[no_mangle]
pub extern "C" fn slh_begin_chooser(epoch: u64) -> bool {
    current(epoch).is_some_and(|t| t.move_to(ASK_LOCAL, CHOOSER))
}

#[no_mangle]
pub extern "C" fn slh_capture_granted(epoch: u64, w: i32, h: i32) -> bool {
    let Some(t) = current(epoch) else {
        return false;
    };
    if !(16..=1920).contains(&w) || !(16..=1920).contains(&h) || !t.move_to(CHOOSER, GRANTED) {
        return false;
    }
    let sender = t.approval.lock().ok().and_then(|mut v| v.take());
    let ok = sender.is_some_and(|tx| tx.send((w, h)).is_ok());
    if !ok {
        t.finish(FAILED, 12);
    }
    ok
}

#[no_mangle]
pub extern "C" fn slh_revoke(epoch: u64, reason: i32) {
    if let Some(t) = current(epoch) {
        t.finish(REVOKED, reason);
    }
}

#[no_mangle]
pub unsafe extern "C" fn slh_offer_frame(
    epoch: u64,
    data: *const u8,
    n: usize,
    flags: u32,
    pts_us: i64,
) -> bool {
    let Some(t) = current(epoch) else {
        return false;
    };
    let state = t.state.load(SeqCst);
    let codec_config = flags & 8 != 0;
    if !(matches!(state, GRANTED | STREAMING) || state == CHOOSER && codec_config) {
        return false;
    }
    if data.is_null() || n == 0 || n > VIDEO_CAP - 128 {
        t.finish(FAILED, 14);
        return false;
    }
    let data = unsafe { std::slice::from_raw_parts(data, n) };
    if state == CHOOSER {
        // Codec initialization may arrive before the surface is granted. Cache only
        // SPS/PPS; do not put an access unit on the network queue from this stage.
        return t
            .avc
            .lock()
            .is_ok_and(|mut avc| avc.cache_initial_config(data).is_ok());
    }
    let Ok(mut avc) = t.avc.lock() else {
        t.finish(FAILED, 14);
        return false;
    };
    let frame = avc.push(data, codec_config, pts_us / 1000);
    match frame {
        Ok(None) => true,
        Ok(Some(f)) if matches!(t.state.load(SeqCst), GRANTED | STREAMING) => {
            match t.video.try_send(f) {
                Ok(()) => true,
                Err(mpsc::error::TrySendError::Full(_)) => {
                    // Never send inter frames that depend on a discarded frame. Keep
                    // the already-queued prefix and resume on a fresh, self-contained IDR.
                    avc.require_keyframe();
                    t.request_idr.store(true, SeqCst);
                    true
                }
                Err(mpsc::error::TrySendError::Closed(_)) => false,
            }
        }
        Ok(Some(_)) => false,
        Err(()) => {
            t.finish(FAILED, 14);
            false
        }
    }
}

#[cfg(test)]
mod tests {
    use super::*;
    use hbb_common::message_proto::{ControlKey, KeyEvent, MouseEvent};

    #[test]
    fn session_end_releases_a_held_key_and_button_before_notifying_shutdown() {
        let (video, _rx) = mpsc::channel(1);
        let (stop, mut stopped) = oneshot::channel();
        let t = Trial {
            epoch: 1,
            state: AtomicI32::new(STREAMING),
            failure: AtomicI32::new(0),
            progress: crate::Progress::default(),
            access: AtomicI32::new(0),
            sent: AtomicU64::new(1),
            request_idr: AtomicBool::new(false),
            pairing: Mutex::new(None),
            broker_key: None,
            approval: Mutex::new(None),
            stop: Mutex::new(Some(stop)),
            avc: Mutex::new(Avc::default()),
            video,
            pad: InputPad::default(),
        };
        let rect = Rect {
            left: 100,
            top: 100,
            right: 200,
            bottom: 200,
        };
        assert!(t.pad.enable(rect, || t.state.load(SeqCst) == STREAMING));
        t.pad.mouse(MouseEvent {
            x: 150,
            y: 150,
            ..Default::default()
        });
        t.pad.mouse(MouseEvent {
            mask: 9,
            ..Default::default()
        });
        let mut key = KeyEvent {
            down: true,
            ..Default::default()
        };
        key.set_control_key(ControlKey::Shift);
        t.pad.key(key.clone());
        assert_eq!((t.pad.snapshot().keys, t.pad.snapshot().buttons), (1, 1));

        // The encrypted read failing or the peer closing uses this same finalizer.
        t.finish(FAILED, 13);
        assert!(stopped.try_recv().is_ok());
        assert!(!t.pad.enable(rect, || t.state.load(SeqCst) == STREAMING));
        t.pad.key(key);
        let s = t.pad.snapshot();
        assert_eq!(
            (
                s.enabled,
                s.keys,
                s.buttons,
                s.released_keys,
                s.released_buttons,
                s.stop_reason
            ),
            (0, 0, 0, 1, 1, 55)
        );
    }
}
