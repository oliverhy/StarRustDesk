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

enum Consent {
    Screen(i32, i32),
    Files(crate::exchange::Grant),
}

type Pairing = Option<(String, Zeroizing<String>, Option<Zeroizing<String>>)>;
struct Trial {
    epoch: u64,
    state: AtomicI32,
    failure: AtomicI32,
    progress: crate::Progress,
    files: AtomicBool,
    stats: crate::exchange::Stats,
    access: AtomicI32, // temporary, fixed, enrollment requested, verified V2
    view_only: AtomicBool,
    request_idr: AtomicBool,
    pairing: Mutex<Pairing>,
    broker_key: Option<String>,
    approval: Mutex<Option<oneshot::Sender<Consent>>>,
    stop: Mutex<Option<oneshot::Sender<()>>>,
    avc: Mutex<Avc>,
    video: mpsc::Sender<AccessUnit>,
    pad: InputPad,
    channels: crate::media::Channels,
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
        // Serialize competing terminal callbacks. Publish the reason before
        // the terminal state so the UI cannot treat a failed login as reason 0.
        let mut stop = self.stop.lock().unwrap_or_else(|e| e.into_inner());
        if self.state.load(SeqCst) >= ENDED { return; }
        self.failure.store(reason, SeqCst);
        self.state.store(to, SeqCst);
        let tx = stop.take();
        drop(stop);
        self.channels.restrict(0);
        self.clear_pairing();
        self.pad.disable(55); // Capture stopped or the encrypted session ended.
        if let Some(tx) = tx {
            let _ = tx.send(());
        }
    }
}

async fn run(
    t: &Trial,
    attempt: OneAttempt,
    approval: oneshot::Receiver<Consent>,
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
            if let Some(limit) = pending.standby {
                hbb_common::anyhow::ensure!(t.progress.trusted_until.set(limit).is_ok(), "duplicate grant");
            }
            t.progress.admission.store(match pending.admission {
                crate::Admission::Confirm => 0,
                crate::Admission::Click => 1,
                crate::Admission::AcceptedClick => 2,
                crate::Admission::Password => 3,
                crate::Admission::TrustedControl => TRUSTED_CONTROL,
            }, SeqCst);
            t.files.store(pending.files, SeqCst);
            // This flag gates screen input and media, not file consent.
            // File transfer always blocks screen control. A true viewer
            // request for a file session was rejected during login.
            t.view_only.store(pending.view_only || pending.files, SeqCst);
            if pending.enrollment.is_some() { t.access.store(2,SeqCst); }
            if pending.trusted { t.access.store(3,SeqCst); }
            if !t.move_to(WAITING, ASK_LOCAL) { return Ok(()); }
            stage = 12;
            let grant = timeout(Duration::from_secs(55), approval).await??;
            if !t.move_to(GRANTED, STREAMING) { return Ok(()); }
            stage = 13;
            let (_hold, revocation) = oneshot::channel();
            // The outer stop branch drops the whole transport even during a write.
            match grant {
                Consent::Screen(w, h) => pending.serve_counted(w, h, video, revocation,
                    Some(&t.progress), Some(&t.pad), Some(&t.channels)).await,
                Consent::Files(files) => pending.serve_files(files, &t.stats, ||
                    t.state.load(SeqCst) == STREAMING).await,
            }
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
pub extern "C" fn slh_admission(epoch: u64) -> i32 {
    current(epoch).map_or(0, |t| {
        if t.state.load(SeqCst) == WAITING && t.progress.manual_offer.load(SeqCst) { 4 }
        else { t.progress.admission.load(SeqCst) }
    })
}

#[no_mangle]
pub extern "C" fn slh_accept_click(epoch: u64) -> bool {
    let Some(t) = current(epoch) else { return false };
    if t.state.load(SeqCst) != WAITING || t.progress.get() != 21 ||
        !t.progress.manual_offer.swap(false, SeqCst) { return false; }
    t.progress.accepted.notify_one();
    true
}

#[no_mangle]
pub extern "C" fn slh_peer_tail(epoch: u64) -> i32 {
    current(epoch).map_or(0, |t| t.progress.peer_tail.load(SeqCst))
}

#[no_mangle]
pub extern "C" fn slh_view_only(epoch: u64) -> bool {
    current(epoch).is_none_or(|t| t.view_only.load(SeqCst))
}

#[no_mangle]
pub extern "C" fn slh_access(epoch: u64) -> i32 {
    current(epoch).map_or(0, |t| t.access.load(SeqCst))
}

const TRUSTED_CONTROL: i32 = 5;

fn trusted_visit(t: &Trial) -> bool {
    matches!(t.state.load(SeqCst), ASK_LOCAL..=STREAMING) &&
        t.progress.admission.load(SeqCst) == TRUSTED_CONTROL &&
        t.progress.trust() == crate::TrustCheck::Verified as i32 &&
        t.access.load(SeqCst) == 3 && !t.files.load(SeqCst) &&
        t.progress.trusted_until.get().is_some_and(|limit| limit.valid())
}

#[no_mangle]
pub extern "C" fn slh_trusted_control(epoch: u64) -> bool {
    current(epoch).is_some_and(|t| trusted_visit(&t))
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
    if !matches!(action, 3 | 5 | 30 | 31) {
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
    let setup = if matches!(action, 30 | 31) {
        OneAttempt::automatic(local.into(), account, action == 31, internet)
    } else {
        OneAttempt::registered(local.into(), peer.into(), account, action == 5, internet)
    };
    let Ok(attempt) = setup else {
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
        files: AtomicBool::new(false),
        stats: crate::exchange::Stats::default(),
        access: AtomicI32::new(i32::from(fixed)),
        view_only: AtomicBool::new(false),
        request_idr: AtomicBool::new(false),
        pairing: Mutex::new(Some((
            attempt.id_for_local_display().to_owned(),
            Zeroizing::new(attempt.code_for_local_display().to_owned()),
            attempt.temporary_for_display().map(|s| Zeroizing::new(s.to_owned())),
        ))),
        broker_key,
        approval: Mutex::new(Some(app_tx)),
        stop: Mutex::new(Some(stop_tx)),
        avc: Mutex::new(Avc::default()),
        video,
        pad: InputPad::default(),
        channels: crate::media::Channels::default(),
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
pub extern "C" fn slh_relay_history(epoch: u64) -> i32 {
    current(epoch).map_or(0, |s| s.progress.relay_history.load(SeqCst))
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
    current(epoch).map_or(0, |s| s.progress.delivery.sent.load(SeqCst))
}

#[no_mangle]
pub extern "C" fn slh_stream_stat(epoch: u64, key: i32) -> i32 {
    let Some(t) = current(epoch) else { return 0; };
    let stats = &t.progress.delivery;
    let field = match key {
        0 => &stats.first_bytes,
        1 => &stats.probes,
        2 => &stats.replies,
        3 => &stats.rtt_ms,
        4 => &stats.peak_ms,
        5 => &stats.tier,
        6 => &stats.queue_full,
        7 => &stats.failure,
        8 => return (t.video.max_capacity() - t.video.capacity()) as i32,
        9 => &t.progress.last_relay_offer,
        _ => return 0,
    };
    field.load(SeqCst)
}

// Native code accepts data channel grants only from the foreground
// chooser. Once streaming, bits can only be cleared, never re-granted.
#[no_mangle]
pub extern "C" fn slh_media(epoch: u64, request: i32) -> u8 {
    let Some(t) = current(epoch) else { return 0 };
    if !t.progress.automatic.load(SeqCst) || t.view_only.load(SeqCst) ||
        t.access.load(SeqCst) == 2 || t.progress.admission.load(SeqCst) == TRUSTED_CONTROL { return 0; }
    match (t.state.load(SeqCst), request) {
        (CHOOSER, 0..=3) => {
            t.channels.grant(request as u8);
            // Configure the OS capture from local consent only. The remote
            // channel mask and keyboard grant apply later during streaming.
            return t.channels.allowed();
        }
        (STREAMING, 0..=3) => t.channels.restrict(request as u8),
        (STREAMING, -1) => (),
        (STREAMING, -2) => return t.channels.allowed(),
        _ => return 0,
    }
    t.channels.mask()
}

#[no_mangle]
pub extern "C" fn slh_audio_generation(epoch: u64) -> u64 {
    current(epoch).filter(|t| t.state.load(SeqCst) == STREAMING)
        .map_or(0, |t| t.channels.audio_generation())
}

#[no_mangle]
pub unsafe extern "C" fn slh_opus(epoch: u64, generation: u64, data: *const u8, size: usize) {
    if data.is_null() || !(1..=1275).contains(&size) { return; }
    if let Some(t) = current(epoch).filter(|t| t.state.load(SeqCst) == STREAMING) {
        t.channels.audio(generation, unsafe { std::slice::from_raw_parts(data, size) });
    }
}

#[no_mangle]
pub unsafe extern "C" fn slh_text(epoch: u64, buf: *mut u8, n: usize, send: bool) -> usize {
    if buf.is_null() || n == 0 || n > crate::media::TEXT_LIMIT { return 0; }
    let Some(t) = current(epoch) else { return 0 };
    if t.state.load(SeqCst) != STREAMING || t.pad.snapshot().enabled == 0 ||
        t.channels.mask() & crate::media::TEXT == 0 { return 0; }
    let bytes = unsafe { std::slice::from_raw_parts_mut(buf, n) };
    if send {
        return if t.channels.copy(bytes) { n } else { 0 };
    }
    if let Some(text) = t.channels.take().filter(|data| data.len() <= n) {
        bytes[..text.len()].copy_from_slice(&text);
        return text.len();
    }
    0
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
            || !t.view_only.load(SeqCst) && t.state.load(SeqCst) == STREAMING && t.progress.delivery.sent.load(SeqCst) > 0,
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
            || !t.view_only.load(SeqCst) && t.state.load(SeqCst) == STREAMING && t.progress.delivery.sent.load(SeqCst) > 0,
        )
    })
}

#[no_mangle]
pub extern "C" fn slh_input_blackhole_for_test(epoch: u64) -> bool {
    current(epoch).is_some_and(|t| t.state.load(SeqCst) == STREAMING && t.pad.blackhole_for_test())
}

#[no_mangle]
pub extern "C" fn slh_input_pump(epoch: u64, allow_text: bool, current_text: bool) {
    if let Some(t) = current(epoch) {
        if t.state.load(SeqCst) == STREAMING {
            t.pad.pump_authorized(|| {
                if !allow_text || t.state.load(SeqCst) != STREAMING { return None; }
                t.channels.clipboard_state().map(|(revision, ready)| (revision, ready && current_text))
            });
        } else {
            t.pad.disable(55);
        }
    }
}

#[no_mangle]
pub extern "C" fn slh_input_disable(epoch: u64, reason: i32) {
    if let Some(t) = current(epoch) {
        t.channels.keyboard(false);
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
    let Some((a, challenge, temporary)) = pair.as_ref() else {
        return false;
    };
    let b = if t.progress.get() == 25 { challenge } else { temporary.as_ref().unwrap_or(challenge) };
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
pub extern "C" fn slh_files(epoch: u64, index: u32) -> u64 {
    let Some(t) = current(epoch).filter(|t| t.files.load(SeqCst)) else { return 0 };
    match index {
        0 => 1,
        1 => t.stats.uploads.load(SeqCst),
        2 => t.stats.downloads.load(SeqCst),
        3 => t.stats.bytes.load(SeqCst),
        4 => t.stats.denied.load(SeqCst),
        _ => 0,
    }
}

fn approve_files(epoch: u64, grant: crate::exchange::Grant) -> bool {
    let Some(t) = current(epoch) else { return false; };
    if !t.files.load(SeqCst) || !t.progress.automatic.load(SeqCst) ||
        !t.move_to(ASK_LOCAL, GRANTED) { return false; }
    let sender = t.approval.lock().ok().and_then(|mut v| v.take());
    let ok = sender.is_some_and(|tx| tx.send(Consent::Files(grant)).is_ok());
    if !ok { t.finish(FAILED, 12); }
    ok
}

// The main ability owns the picker descriptors until this synchronous
// call returns. Duplicate those handles, never reopen a URI supplied by a peer.
#[cfg(unix)]
#[no_mangle]
pub unsafe extern "C" fn slh_allow_files(
    epoch: u64, root: *const std::ffi::c_char, quota: u64, count: usize,
    names: *const *const std::ffi::c_char, descriptors: *const i32,
) -> bool {
    use std::{ffi::CStr, os::fd::BorrowedFd};
    // Validate the live prompt before duplicating descriptors or creating
    // an inbox, then re-check atomically in approve_files after setup.
    let Some(t) = current(epoch) else { return false; };
    if !t.files.load(SeqCst) || !t.progress.automatic.load(SeqCst) ||
        t.state.load(SeqCst) != ASK_LOCAL { return false; }
    if root.is_null() || count > crate::exchange::MAX_ITEMS ||
        (count > 0 && (names.is_null() || descriptors.is_null())) { return false; }
    let Ok(root) = unsafe { CStr::from_ptr(root) }.to_str() else { return false; };
    let mut files = Vec::with_capacity(count);
    for i in 0..count {
        let (name, fd) = unsafe { (*names.add(i), *descriptors.add(i)) };
        if name.is_null() || fd < 0 { return false; }
        let Ok(name) = unsafe { CStr::from_ptr(name) }.to_str() else { return false; };
        let Ok(copy) = unsafe { BorrowedFd::borrow_raw(fd) }.try_clone_to_owned() else { return false; };
        files.push((name.to_owned(), std::fs::File::from(copy)));
    }
    crate::exchange::Grant::new(std::path::Path::new(root), quota, files)
        .is_ok_and(|g| approve_files(epoch, g))
}

#[no_mangle]
pub extern "C" fn slh_begin_chooser(epoch: u64) -> bool {
    current(epoch).is_some_and(|t| !t.files.load(SeqCst) &&
        (t.progress.admission.load(SeqCst) != TRUSTED_CONTROL || trusted_visit(&t)) &&
        t.move_to(ASK_LOCAL, CHOOSER))
}

#[no_mangle]
pub extern "C" fn slh_capture_granted(epoch: u64, w: i32, h: i32) -> bool {
    let Some(t) = current(epoch) else {
        return false;
    };
    if !(16..=1920).contains(&w) || !(16..=1920).contains(&h) ||
        (t.progress.admission.load(SeqCst) == TRUSTED_CONTROL && !trusted_visit(&t)) ||
        !t.move_to(CHOOSER, GRANTED) {
        return false;
    }
    let sender = t.approval.lock().ok().and_then(|mut v| v.take());
    let ok = sender.is_some_and(|tx| tx.send(Consent::Screen(w, h)).is_ok());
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
                    t.progress.delivery.queue_full.fetch_add(1, SeqCst);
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

    fn test_trial() -> (Trial, oneshot::Receiver<()>) {
        let (video, _rx) = mpsc::channel(1);
        let (stop, stopped) = oneshot::channel();
        let t = Trial {
            epoch: 1,
            state: AtomicI32::new(STREAMING),
            failure: AtomicI32::new(0),
            progress: crate::Progress::default(),
            files: AtomicBool::new(false),
            stats: crate::exchange::Stats::default(),
            access: AtomicI32::new(0),
            view_only: AtomicBool::new(false),
            request_idr: AtomicBool::new(false),
            pairing: Mutex::new(None),
            broker_key: None,
            approval: Mutex::new(None),
            stop: Mutex::new(Some(stop)),
            avc: Mutex::new(Avc::default()),
            video,
            pad: InputPad::default(),
            channels: crate::media::Channels::default(),
        };
        t.progress.delivery.sent.store(1, SeqCst);
        (t, stopped)
    }

    // These ABI tests deliberately publish a test session in CURRENT.
    static ABI_TEST: Mutex<()> = Mutex::new(());

    #[test]
    fn trusted_admission_needs_the_current_live_screen_request_and_never_grants_media() {
        use crate::{base64, fixed};
        let _lock = ABI_TEST.lock().unwrap();
        let server = || fixed::Server::parse("visit.example",
            &base64::encode([59; 32], base64::Variant::Original)).unwrap();
        let load = || fixed::Account::load(server(), false).unwrap().unwrap();
        fixed::profile(server(), 1, b"visit-test-123").unwrap();
        let _token = fixed::Enrollment { account: load(), peer: "fixture".into(),
            ip: [192,168,1,2].into() }.issue().unwrap();
        let (trial, _) = test_trial();
        let t = Arc::new(trial);
        assert!(CURRENT.lock().unwrap().replace(t.clone()).is_none());
        t.state.store(ASK_LOCAL, SeqCst);
        t.progress.automatic.store(true, SeqCst);
        t.progress.trust.store(crate::TrustCheck::Verified as i32, SeqCst);
        t.access.store(3, SeqCst);
        assert!(!slh_trusted_control(t.epoch));
        t.progress.admission.store(TRUSTED_CONTROL, SeqCst);
        assert!(!slh_begin_chooser(t.epoch));
        assert!(t.progress.trusted_until.set(load().trust_deadline(0).unwrap()).is_ok());
        t.files.store(true, SeqCst);
        assert!(!slh_trusted_control(t.epoch));
        t.files.store(false, SeqCst);
        assert!(!slh_trusted_control(t.epoch + 1));
        assert!(slh_trusted_control(t.epoch) && slh_begin_chooser(t.epoch));
        assert_eq!(slh_media(t.epoch, 3), 0);
        assert_eq!(t.channels.allowed(), 0);
        t.finish(REVOKED, 1);
        assert!(!slh_trusted_control(t.epoch));
        CURRENT.lock().unwrap().take();
    }

    #[test]
    fn file_approval_is_single_use_and_cannot_start_a_screen_session() {
        let _lock = ABI_TEST.lock().unwrap();
        let (trial, _) = test_trial();
        let t = Arc::new(trial);
        let (consent, mut receiver) = oneshot::channel();
        *t.approval.lock().unwrap() = Some(consent);
        t.state.store(ASK_LOCAL, SeqCst);
        assert!(CURRENT.lock().unwrap().replace(t.clone()).is_none());
        let grant = || {
            let root = std::path::Path::new(env!("CARGO_MANIFEST_DIR"));
            let file = std::fs::File::open(root.join("Cargo.toml")).unwrap();
            crate::exchange::Grant::new(root, 0, vec![("fixture.txt".into(), file)]).unwrap()
        };
        assert!(!approve_files(t.epoch, grant()));
        t.files.store(true, SeqCst);
        assert!(!approve_files(t.epoch, grant()));
        t.progress.automatic.store(true, SeqCst);
        assert!(!slh_begin_chooser(t.epoch));
        assert!(!approve_files(t.epoch + 1, grant()));
        assert!(approve_files(t.epoch, grant()));
        assert!(matches!(receiver.try_recv(), Ok(Consent::Files(_))));
        assert!(!approve_files(t.epoch, grant()));
        assert!(!slh_begin_chooser(t.epoch));
        CURRENT.lock().unwrap().take();
    }

    #[test]
    fn capture_gets_only_the_granted_mask_and_muting_cannot_undo_revocation() {
        use crate::media::{AUDIO, TEXT};
        let _lock = ABI_TEST.lock().unwrap();
        let (trial, _) = test_trial();
        let t = Arc::new(trial);
        assert!(CURRENT.lock().unwrap().replace(t.clone()).is_none());
        t.state.store(CHOOSER, SeqCst);
        assert_eq!(slh_media(t.epoch, 3), 0); // non-home invitation
        t.progress.automatic.store(true, SeqCst);
        t.view_only.store(true, SeqCst);
        assert_eq!(slh_media(t.epoch, 3), 0);
        t.view_only.store(false, SeqCst);
        t.access.store(2, SeqCst);
        assert_eq!(slh_media(t.epoch, 3), 0); // local trust enrolment
        t.access.store(1, SeqCst);
        assert_eq!(slh_media(t.epoch + 1, 3), 0);
        assert_eq!(slh_media(t.epoch, 4), 0);
        assert_eq!(t.channels.allowed(), 0);
        assert_eq!(slh_media(t.epoch, 3), AUDIO | TEXT);
        t.state.store(STREAMING, SeqCst);
        t.channels.keyboard(true);
        t.channels.peer(0);
        assert_eq!(slh_media(t.epoch, -1), 0);
        assert_eq!(slh_media(t.epoch, -2), AUDIO | TEXT);
        slh_media(t.epoch, AUDIO as i32);
        t.channels.peer(AUDIO | TEXT);
        assert_eq!(slh_media(t.epoch, 3), AUDIO);
        assert_eq!(slh_media(t.epoch, -2), AUDIO);
        t.finish(REVOKED, 1);
        assert_eq!(t.channels.allowed(), 0);
        assert_eq!(slh_media(t.epoch, 3), 0);
        CURRENT.lock().unwrap().take();
    }

    #[test]
    fn session_end_releases_a_held_key_and_button_before_notifying_shutdown() {
        let (t, mut stopped) = test_trial();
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
