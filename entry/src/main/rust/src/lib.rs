use std::collections::BTreeMap;
mod kcp_stream;
mod communication;
mod api_account;
mod oidc_proxy;
mod peer_preflight;
mod refusal_diagnostics;
mod performance;
mod session_recording;
mod input_compat;
mod input_diagnostics;
mod session_health;
mod file_transfer_state;
mod file_clipboard;
mod clipboard_delivery;
mod session_recovery;
mod multi_display_routing;
mod display_controls;
mod peer_password;
mod route_password;
mod peer_kx;
mod observer;
mod trusted_device;
use file_transfer_state::{TransferWatchdog, UploadTransferState, TRANSFER_IDLE_TIMEOUT};
use performance::PerformanceConfig;
#[cfg(test)]
mod keyboard_tests;
#[cfg(test)]
mod network_tests;
#[cfg(test)]
mod security_tests;
#[cfg(test)]
mod file_transfer_tests;
#[cfg(test)]
mod clipboard_tests;
use std::ffi::{CStr, CString};
use std::net::{IpAddr, SocketAddr};
use std::os::raw::{c_char, c_uchar};
use std::path::PathBuf;
use std::sync::atomic::{AtomicBool, AtomicI32, AtomicU64, Ordering};
use std::sync::mpsc::{self, Sender};
use std::sync::{Arc, Mutex, OnceLock};
use std::thread;
use std::time::{Duration, Instant, SystemTime, UNIX_EPOCH};

use hbb_common::config::{
    Config, READ_TIMEOUT, RELAY_PORT, RENDEZVOUS_PORT, RENDEZVOUS_SERVERS, RS_PUB_KEY,
};
use hbb_common::fs::{self, DataSource, JobType, TransferJob};
use hbb_common::futures::future::{select_ok, BoxFuture, FutureExt};
use hbb_common::message_proto::{
    file_action, file_response, file_transfer_send_confirm_request, key_event, login_response,
    message, misc, supported_decoding, video_frame, AudioFormat, Auth2FA, CaptureDisplays,
    Clipboard, ClipboardFormat, CodecAbility, ControlKey, CursorData, EncodedVideoFrames,
    FileAction, FileTransfer, FileTransferCancel, FileTransferSendConfirmRequest, Hash, IdPk,
    KeyEvent, KeyboardMode, LoginRequest, Message as PeerMessage, Misc, MouseEvent,
    OptionMessage, PublicKey, ReadDir, SupportedDecoding, SwitchDisplay, TestDelay,
    TogglePrivacyMode, VideoFrame,
};
use hbb_common::protobuf::MessageField;
use hbb_common::rendezvous_proto::{
    punch_hole_response, rendezvous_message, ConnType, KeyExchange, NatType, OnlineRequest,
    PunchHoleRequest, RendezvousMessage, RequestRelay, TestNatRequest,
};
use hbb_common::sha2::{Digest, Sha256};
use hbb_common::socket_client::{
    check_port, connect_tcp, connect_tcp_local, ipv4_to_ipv6, new_direct_udp_for, split_host_port,
};
use hbb_common::sodiumoxide::{
    base64::{self, Variant},
    crypto::{box_, secretbox, sign},
};
use hbb_common::tokio::net::UdpSocket;
use hbb_common::uuid::Uuid;
use hbb_common::webrtc::WebRTCStream;
use hbb_common::{AddrMangle, Stream};
use protobuf::{Enum, EnumOrUnknown, Message};
use tokio::runtime::Runtime;
use tokio::sync::mpsc as tokio_mpsc;

use crate::kcp_stream::KcpStream;

type FrameCallback = extern "C" fn(*const c_uchar, i32, i32, i32, i32, i64);
type SecondaryFrameCallback = extern "C" fn(*const c_uchar, i32, i32, i32, i32, i64, i32, i32);
type EventCallback = extern "C" fn(*const c_char);
type AudioStartCallback = extern "C" fn(i32, i32) -> i32;
type AudioStopCallback = extern "C" fn();
type AudioFrameCallback = extern "C" fn(*const c_uchar, i32);

static CONNECTION: Mutex<Option<Stream>> = Mutex::new(None);
static FRAME_CALLBACK: Mutex<Option<FrameCallback>> = Mutex::new(None);
static SECONDARY_FRAME_CALLBACK: Mutex<Option<SecondaryFrameCallback>> = Mutex::new(None);
static SECONDARY_DISPLAY: AtomicI32 = AtomicI32::new(-1);
static DISPLAY_SUBSCRIPTION_LOCK: Mutex<()> = Mutex::new(());
static EVENT_CALLBACK: Mutex<Option<EventCallback>> = Mutex::new(None);
static AUDIO_START_CALLBACK: Mutex<Option<AudioStartCallback>> = Mutex::new(None);
static AUDIO_STOP_CALLBACK: Mutex<Option<AudioStopCallback>> = Mutex::new(None);
static AUDIO_FRAME_CALLBACK: Mutex<Option<AudioFrameCallback>> = Mutex::new(None);
static PASSWORD_HASH: Mutex<Vec<u8>> = Mutex::new(Vec::new());
static CURRENT_PEER_ID: Mutex<String> = Mutex::new(String::new());
static CURRENT_CLIENT_HWID: Mutex<Vec<u8>> = Mutex::new(Vec::new());
static CURRENT_CLIENT_ID: Mutex<String> = Mutex::new(String::new());
static DISPLAY_COUNT: Mutex<i32> = Mutex::new(1);
static CURRENT_DISPLAY: Mutex<i32> = Mutex::new(0);
static DISPLAY_INFOS: Mutex<Vec<(i32, i32, i32, i32, bool)>> = Mutex::new(Vec::new());
static DISPLAY_CONTROLS: std::sync::LazyLock<Mutex<display_controls::DisplayControls>> =
    std::sync::LazyLock::new(|| Mutex::new(display_controls::DisplayControls::default()));
// The common pointer path must not take an extra mutex on every move.
static DISPLAY_RESIZE_IN_FLIGHT: AtomicBool = AtomicBool::new(false);
static PEER_SUPPORTS_MULTI_DISPLAY_FRAMES: AtomicBool = AtomicBool::new(false);
static LAST_DROPPED_DISPLAY_FRAME_LOG_MS: AtomicU64 = AtomicU64::new(0);
static PEER_IS_ANDROID: AtomicBool = AtomicBool::new(false);
static PEER_SAS_ENABLED: AtomicBool = AtomicBool::new(false);
static CURRENT_PEER_PLATFORM: Mutex<String> = Mutex::new(String::new());
static PEER_IS_ONE_KVM: AtomicBool = AtomicBool::new(false);
static PEER_IS_WAYLAND: AtomicBool = AtomicBool::new(false);
static FILE_ONLY_SESSION: AtomicBool = AtomicBool::new(false);
static LOCK_AFTER_DISCONNECT: AtomicBool = AtomicBool::new(false);
static PRIVACY_REQUESTED: AtomicBool = AtomicBool::new(false);
static PRIVACY_REQUEST_SENT: AtomicBool = AtomicBool::new(false);
static PRIVACY_ACTIVE: AtomicBool = AtomicBool::new(false);
static PRIVACY_STATUS: AtomicI32 = AtomicI32::new(0);
static PEER_PRIVACY_SUPPORTED: AtomicBool = AtomicBool::new(false);
static PRIVACY_IMPL_KEY: Mutex<String> = Mutex::new(String::new());
static PEER_E2EE: AtomicBool = AtomicBool::new(false);
static AUTO_UNLOCK_SENT: AtomicBool = AtomicBool::new(false);
// 0 = automatic, 1 = Map 1:1, 2 = Legacy. Configured before accepting local input.
static INPUT_KEYBOARD_MODE: AtomicI32 = AtomicI32::new(0);
static INPUT_RELATIVE_MOUSE: AtomicBool = AtomicBool::new(false);
static CURRENT_PEER_VERSION: Mutex<String> = Mutex::new(String::new());
static REMOTE_CURSOR_X: AtomicI32 = AtomicI32::new(0);
static REMOTE_CURSOR_Y: AtomicI32 = AtomicI32::new(0);
static REMOTE_CURSOR_SEQUENCE: AtomicU64 = AtomicU64::new(0);
static REMOTE_CURSOR_VALID: AtomicBool = AtomicBool::new(false);
static REMOTE_CURSOR_IMAGES: Mutex<BTreeMap<u64, RemoteCursorImage>> = Mutex::new(BTreeMap::new());
static REMOTE_CURSOR_IMAGE_ID: AtomicU64 = AtomicU64::new(0);
static REMOTE_CURSOR_IMAGE_SEQUENCE: AtomicU64 = AtomicU64::new(0);
static REMOTE_CURSOR_IMAGE_VALID: AtomicBool = AtomicBool::new(false);
// Latest snapshot, not a paste queue. Swap under the lock; conversion, logging
// and notifications must never hold it or race a previous peer into a new one.
static REMOTE_CLIPBOARD_TEXT: Mutex<Option<(u64, u32, String)>> = Mutex::new(None);
static CLIPBOARD_DELIVERY: Mutex<clipboard_delivery::Delivery> =
    Mutex::new(clipboard_delivery::Delivery::new());
static FILE_CLIPBOARD: OnceLock<Mutex<file_clipboard::State>> = OnceLock::new();
static REMOTE_DIRECTORY_RESULT: Mutex<String> = Mutex::new(String::new());
static FILE_TRANSFER_STATUS: Mutex<String> = Mutex::new(String::new());
static PEER_ONLINE_RESULT: Mutex<String> = Mutex::new(String::new());
static PEER_ONLINE_QUERY_ACTIVE: AtomicBool = AtomicBool::new(false);
static PEER_ONLINE_QUERY_SEQUENCE: AtomicU64 = AtomicU64::new(0);
static NEXT_FILE_JOB_ID: AtomicI32 = AtomicI32::new(10_000);
static RUNTIME: OnceLock<Runtime> = OnceLock::new();
static PEER_MESSAGE_SENDER: Mutex<Option<(u64, tokio_mpsc::UnboundedSender<QueuedPeerCommand>)>> =
    Mutex::new(None);
static PEER_TASK_CONTROL: Mutex<Option<PeerTaskControl>> = Mutex::new(None);
static FILE_MESSAGE_SENDER: Mutex<Option<Sender<QueuedPeerCommand>>> = Mutex::new(None);
static CURRENT_CONNECTION_CONFIG: Mutex<Option<ConnectionConfig>> = Mutex::new(None);
static SESSION_ID: AtomicU64 = AtomicU64::new(0);
type SharedTrustedSession = Arc<Mutex<trusted_device::Session>>;
static TRUSTED_SESSION: Mutex<Option<SharedTrustedSession>> = Mutex::new(None);
static PEER_PASSWORD_GATE: Mutex<peer_password::PeerPasswordGate> =
    Mutex::new(peer_password::PeerPasswordGate::new(0));
#[cfg(test)]
static TEST_TRUSTED_STORE: Mutex<Option<Arc<dyn trusted_device::CredentialStore>>> = Mutex::new(None);

fn trusted_store() -> Arc<dyn trusted_device::CredentialStore> {
    #[cfg(test)]
    if let Some(store) = TEST_TRUSTED_STORE.lock().unwrap().as_ref() { return Arc::clone(store); }
    Arc::new(trusted_device::PlatformStore)
}

// Serialize session replacement with credential persistence and 2FA dispatch.
fn advance_session() -> u64 {
    advance_session_with_mode(false)
}

fn advance_session_with_mode(view_only: bool) -> u64 {
    let mut state = TRUSTED_SESSION.lock().unwrap_or_else(|e| e.into_inner());
    *state = None;
    let id = SESSION_ID.fetch_add(1, Ordering::SeqCst) + 1;
    observer::begin(id, view_only);
    if let Ok(mut gate) = PEER_PASSWORD_GATE.lock() {
        *gate = peer_password::PeerPasswordGate::new(id);
    }
    id
}

fn record_peer_password_challenge(session_id: u64, hash: &Hash) -> bool {
    PEER_PASSWORD_GATE.lock().is_ok_and(|mut gate| gate.record(session_id, hash))
}

fn can_write_peer_login(session_id: u64) -> bool {
    SESSION_ID.load(Ordering::SeqCst) == session_id &&
        PEER_PASSWORD_GATE.lock().is_ok_and(|gate| gate.can_write(session_id))
}

fn peer_login_written(session_id: u64, login: &LoginRequest) {
    if SESSION_ID.load(Ordering::SeqCst) != session_id { return; }
    let prompt = PEER_PASSWORD_GATE.lock()
        .is_ok_and(|mut gate| gate.written(session_id, login.password.is_empty()));
    if prompt {
        // RustDesk can open its approval window without sending "Empty Password".
        // Keep the same stream alive for either a local submission or remote approval.
        emit_event("peer-login: prompt_source=empty_login");
        emit_event("peer-login: password_required");
    }
}

#[no_mangle]
pub extern "C" fn rust_peer_password_accepted() -> i32 {
    let id = SESSION_ID.load(Ordering::SeqCst);
    i32::from(CONNECTION_ACTIVE.load(Ordering::SeqCst) &&
        PEER_PASSWORD_GATE.lock().is_ok_and(|gate| gate.accepted_submission(id)))
}

fn finish_peer_password_challenge(session_id: u64) {
    if let Ok(mut gate) = PEER_PASSWORD_GATE.lock() { gate.finish(session_id); }
}

fn close_peer_password_prompt(session_id: u64) {
    if let Ok(mut gate) = PEER_PASSWORD_GATE.lock() { gate.close_prompt(session_id); }
}

fn accept_peer_password_challenge(session_id: u64) {
    // A companion file connection may need the corrected password. Replace
    // only this session's in-memory credentials, after both factors complete.
    let Ok(_active) = TRUSTED_SESSION.lock() else { return; };
    if SESSION_ID.load(Ordering::SeqCst) != session_id { return; }
    if let Some(password) = PEER_PASSWORD_GATE.lock().ok().and_then(|mut gate| gate.accept(session_id)) {
        if let Ok(mut config) = CURRENT_CONNECTION_CONFIG.lock() {
            if let Some(config) = config.as_mut() { config.password = password; }
        }
    }
}

fn handle_peer_password_prompt(session_id: u64, error: &str) -> bool {
    let Some(prompt) = peer_password::peer_prompt(error) else { return false; };
    if SESSION_ID.load(Ordering::SeqCst) != session_id ||
        !PEER_PASSWORD_GATE.lock().is_ok_and(|mut gate| gate.prompt(session_id, prompt)) {
        return false;
    }
    emit_event(match prompt {
        peer_password::Prompt::Required => "peer-login: password_required",
        peer_password::Prompt::Wrong => "peer-login: password_wrong",
        peer_password::Prompt::AwaitApproval => "peer-login: awaiting_remote_approval",
    });
    true
}

#[derive(Default)]
struct VerifiedPeer {
    trust: Option<trusted_device::Scope>,
    route: Option<route_password::Identity>,
}

// Called only after the selected transport verified the peer's SignedId and
// enabled its cipher. The long-lived signing key is NOT the ephemeral KX key.
fn verified_peer(config: &ConnectionConfig, signed: &[u8], encrypted: bool) -> VerifiedPeer {
    if !encrypted { return VerifiedPeer::default(); }
    let Some(key) = get_rs_pk(if config.key.is_empty() { RS_PUB_KEY } else { &config.key })
        else { return VerifiedPeer::default(); };
    let Ok((id, peer_key)) = decode_id_pk(signed, &key) else { return VerifiedPeer::default(); };
    if id != config.peer { return VerifiedPeer::default(); }
    VerifiedPeer {
        trust: Some(trusted_device::scope(&config.peer, &config.rendezvous_addr, &config.key, &peer_key)),
        route: (!config.public_server && !config.key.is_empty() && !config.rendezvous_addr.is_empty())
            .then(|| route_password::identity(&id, &key.0, &peer_key)),
    }
}

#[cfg(test)]
fn verified_trust_scope(config: &ConnectionConfig, signed: &[u8], encrypted: bool) -> Option<trusted_device::Scope> {
    verified_peer(config, signed, encrypted).trust
}

#[no_mangle]
pub extern "C" fn rust_verified_route_proof(output: *mut u8, length: usize) -> i32 {
    if output.is_null() || length != 64 { return 0; }
    let Ok(_session) = TRUSTED_SESSION.lock() else { return 0; };
    if !CONNECTION_ACTIVE.load(Ordering::SeqCst) || INSECURE_SESSION_REASON.load(Ordering::SeqCst) != INSECURE_NONE {
        return 0;
    }
    let sid = SESSION_ID.load(Ordering::SeqCst);
    let Some(identity) = PEER_PASSWORD_GATE.lock().ok().and_then(|gate| gate.accepted_identity(sid))
        else { return 0; };
    let Ok(guard) = CURRENT_CONNECTION_CONFIG.lock() else { return 0; };
    let Some(config) = guard.as_ref().filter(|c| !c.password.is_empty()) else { return 0; };
    let mut proof = route_password::proof(&identity, config.password.as_bytes());
    unsafe { std::ptr::copy_nonoverlapping(proof.as_ptr(), output, proof.len()); }
    proof.fill(0);
    1
}

async fn verified_route_password(sid: u64, identity: Option<route_password::Identity>) -> Option<Vec<u8>> {
    let identity = identity?;
    if INSECURE_SESSION_REASON.load(Ordering::SeqCst) != INSECURE_NONE { return None; }
    let alias = PEER_PASSWORD_GATE.lock().ok()?.route_source(sid)?.to_owned();
    let password = route_password::load(alias.clone(), identity).await?;
    if SESSION_ID.load(Ordering::SeqCst) != sid ||
        PEER_PASSWORD_GATE.lock().ok()?.route_source(sid) != Some(&alias) { return None; }
    Some(password)
}

async fn prepare_trusted_session(session_id: u64, scope: Option<trusted_device::Scope>) -> SharedTrustedSession {
    // Native security services may block; a slow/unavailable store must not
    // prevent normal password and 2FA authentication.
    let is_verified = scope.is_some();
    let store = trusted_store();
    let task = tokio::task::spawn_blocking(move ||
        trusted_device::Session::new(session_id, scope, store.as_ref()));
    let session = match tokio::time::timeout(Duration::from_secs(3), task).await {
        Ok(Ok(session)) => session,
        _ => trusted_device::Session::unavailable(session_id, is_verified),
    };
    emit_event(if session.store_unavailable { "trusted-device phase=prepare outcome=store_unavailable" }
        else if session.offered_v2 { "trusted-device phase=prepare outcome=ready" }
        else { "trusted-device phase=prepare outcome=identity_unverified" });
    Arc::new(Mutex::new(session))
}

fn install_trusted_session(session_id: u64, state: &SharedTrustedSession) -> bool {
    let mut current = TRUSTED_SESSION.lock().unwrap_or_else(|e| e.into_inner());
    if SESSION_ID.load(Ordering::SeqCst) != session_id { return false; }
    *current = Some(Arc::clone(state));
    true
}

fn trusted_challenge(state: &SharedTrustedSession, response: &hbb_common::message_proto::LoginResponse) -> bool {
    let Ok(mut session) = state.lock() else { return false; };
    if SESSION_ID.load(Ordering::SeqCst) != session.session_id { return false; }
    let mode = session.challenge(response);
    emit_event(match mode {
        trusted_device::TrustMode::V2 => "trusted-device phase=challenge mode=v2",
        trusted_device::TrustMode::Legacy => "trusted-device phase=challenge mode=legacy",
        trusted_device::TrustMode::Disabled => "trusted-device phase=challenge mode=disabled",
    });
    mode != trusted_device::TrustMode::Disabled
}

fn finish_trusted_session(state: &SharedTrustedSession, response: &hbb_common::message_proto::LoginResponse, primary: bool) {
    let current = TRUSTED_SESSION.lock().unwrap_or_else(|e| e.into_inner());
    let Ok(mut session) = state.lock() else { return; };
    if SESSION_ID.load(Ordering::SeqCst) != session.session_id { return; }
    if primary && !current.as_ref().is_some_and(|active| Arc::ptr_eq(active, state)) { return; }
    let result = session.finish(response, trusted_store().as_ref());
    let label = match result {
        trusted_device::SaveResult::NotRequested => "not_requested",
        trusted_device::SaveResult::Saved => "saved",
        trusted_device::SaveResult::Failed => "not_saved",
        trusted_device::SaveResult::Unsolicited => "unsolicited_ignored",
    };
    drop(session);
    drop(current);
    emit_event(&format!("trusted-device phase=enroll outcome={label}"));
}
static PROTOCOL_SESSION_ID: AtomicU64 = AtomicU64::new(0);
static LAST_FPS_HINT_MS: AtomicU64 = AtomicU64::new(0);
static LAST_VIDEO_RECEIVED_MS: AtomicU64 = AtomicU64::new(0);
static CONNECTION_ACTIVE: AtomicBool = AtomicBool::new(false);
static CONNECTION_ROUTE: AtomicI32 = AtomicI32::new(0);
static USING_PUBLIC_SERVER: AtomicBool = AtomicBool::new(true);
static CONNECTION_TRANSPORT: AtomicI32 = AtomicI32::new(0);
static CONNECTION_DELAY_MS: AtomicI32 = AtomicI32::new(0);
// A monotonically changing sequence distinguishes a fresh peer delay sample
// from repeated UI reads of an old value. Never infer loss from a stale value.
// High 32 bits are the sequence, low 32 bits are the delay. Keeping the pair
// atomic prevents a poll from combining a new value with an old sequence.
static CONNECTION_DELAY_SAMPLE: AtomicU64 = AtomicU64::new(0);
// Sampling only: never export key codes, pointer coordinates or text.
static VIDEO_INTERACTION_SEQ: AtomicU64 = AtomicU64::new(0);
static CONNECTION_TARGET_BITRATE_KB: AtomicI32 = AtomicI32::new(0);
static AUDIO_RESET_IN_PROGRESS: AtomicBool = AtomicBool::new(false);
static REMOTE_AUDIO_ENABLED: AtomicBool = AtomicBool::new(true);
static BACKGROUND_VIDEO_MODE: AtomicBool = AtomicBool::new(false);
static GAME_MODE: AtomicBool = AtomicBool::new(false);
static GAME_FPS_CAP: AtomicI32 = AtomicI32::new(60);
static HIGH_PERFORMANCE_PRIORITY: AtomicBool = AtomicBool::new(false);
static APP_LIFECYCLE_EPOCH: AtomicU64 = AtomicU64::new(0);
// Consent is bound to the exact failure reason, including for file channels.
const INSECURE_NONE: i32 = 0;
const INSECURE_SERVER_KEY: i32 = 1;
const INSECURE_MISSING_SIGNATURE: i32 = 2;
const INSECURE_DIRECT_ENDPOINT: i32 = 3;
static INSECURE_SESSION_REASON: AtomicI32 = AtomicI32::new(INSECURE_NONE);
// Conservative defaults keep older native shells safe until they report the
// decoders that can actually be created on the current device.
static H264_DECODER_SUPPORTED: AtomicBool = AtomicBool::new(true);
static VP9_DECODER_SUPPORTED: AtomicBool = AtomicBool::new(false);
static VP8_DECODER_SUPPORTED: AtomicBool = AtomicBool::new(false);
static AV1_DECODER_SUPPORTED: AtomicBool = AtomicBool::new(false);
static H265_DECODER_SUPPORTED: AtomicBool = AtomicBool::new(false);
// The HarmonyOS client draws a low-latency local cursor by default. Ask the
// controlled peer to embed its cursor only when that local overlay is disabled,
// otherwise the delayed video cursor and local cursor are both visible.
static SHOW_REMOTE_CURSOR: AtomicBool = AtomicBool::new(true);
static PEER_ROUTE_HISTORY_LOCK: Mutex<()> = Mutex::new(());

const DIRECT_CONNECT_TIMEOUT: u64 = 1_500;
const DIRECT_ONLY_CONNECT_TIMEOUT: u64 = 5_000;
const LOCAL_DIRECT_CONNECT_TIMEOUT: u64 = 1_000;
const ADAPTIVE_DIRECT_MAX_TIMEOUT: u64 = 6_000;
const ADAPTIVE_DIRECT_RETRY_MAX_TIMEOUT: u64 = 3_500;
const ADAPTIVE_DIRECT_ONLY_MAX_TIMEOUT: u64 = 8_000;
const SERVER_CONNECT_TIMEOUT: u64 = 8_000;
const RENDEZVOUS_REPLY_TIMEOUT: u64 = 6_000;
// Re-pair once after a transient peer-handshake transport failure. The outer
// connection deadline and cancellation still bound the whole operation.
const PEER_RELAY_RETRY_BUDGET_MS: u64 = 8_000;
// A second, independently verified ID-server channel may rescue a stalled
// handshake without shortening the original 18-second read window. Neither
// attempt receives an account token until one has been verified and selected.
const ACCOUNT_HANDSHAKE_HEDGE_DELAY_MS: u64 = 3_000;
const CONNECTION_DEADLINE: Duration = Duration::from_secs(28);
const ONLINE_QUERY_DEADLINE: Duration = Duration::from_secs(10);
// RustDesk wire-protocol compatibility version, not the HarmonyOS package version.
const RUSTDESK_PROTOCOL_VERSION: &str = "1.5.0";
const PUNCH_REPLY_TIMEOUTS: [u64; 3] = [1_500, 2_500, 4_000];
// Recovery never reuses a closed signal socket or changes the configured ID
// server. The outer connection deadline and session cancellation still apply.
const PUNCH_RECOVERY_MAX_RETRIES: usize = 2;
const PUNCH_RECOVERY_CONNECT_TIMEOUT_MS: u64 = 4_000;
const PUNCH_RECOVERY_DELAYS_MS: [u64; PUNCH_RECOVERY_MAX_RETRIES] = [100, 250];
// ICE trickle messages are side-band, not the punch result. This client uses
// non-trickle SDP and cannot authenticate/apply them yet; bound how many it
// will ignore while waiting for the actual response.
const MAX_IGNORED_PUNCH_ICE: usize = 128;
const MAX_RENDEZVOUS_DIAGNOSTIC_EVENTS: usize = 8;
const NAT_PROBE_TIMEOUT: u64 = 1_500;
const PEER_ROUTE_HISTORY_OPTION: &str = "peer-route-history-v1";
const PEER_ROUTE_HISTORY_TTL_MS: u64 = 30 * 60 * 1_000;
const PEER_ROUTE_HISTORY_MAX_ENTRIES: usize = 128;
const PEER_ROUTE_HISTORY_MAX_FAILURES: u8 = 3;
const MAX_IME_BACKSPACES: u32 = 512;
const MAX_IME_TEXT_BYTES: usize = 128 * 1024;

enum QueuedPeerCommand {
    ClipboardText {
        session_id: u64,
        revision: u32,
        ticket: i32,
        message: PeerMessage,
    },
    Message {
        session_id: u64,
        message: PeerMessage,
        voice_timestamp: i64,
    },
    ImeEdit {
        session_id: u64,
        edit_id: u32,
        messages: Vec<PeerMessage>,
    },
    StartUpload {
        session_id: u64,
        job: TransferJob,
        receive: PeerMessage,
    },
    StartDownload {
        session_id: u64,
        jobs: Vec<DownloadJobCommand>,
    },
    CancelTransfer {
        session_id: u64,
    },
    Close {
        session_id: u64,
        completed: Sender<()>,
    },
}

struct DownloadJobCommand {
    job: TransferJob,
    send: PeerMessage,
}

#[derive(Default)]
struct DownloadBatchState {
    active: bool,
    total_jobs: usize,
    completed_jobs: usize,
    completed_bytes: u64,
    total_bytes: u64,
    watchdog: Option<TransferWatchdog>,
}

// Every exit from a file session must resolve a pending UI task. Directory-only
// sessions and already terminal tasks are deliberately left untouched.
struct FileSessionTransferGuard(u64);

impl Drop for FileSessionTransferGuard {
    fn drop(&mut self) {
        if SESSION_ID.load(Ordering::SeqCst) != self.0 { return; }
        let current = FILE_TRANSFER_STATUS.lock().ok().and_then(|value|
            serde_json::from_str::<serde_json::Value>(&value).ok());
        if let Some(value) = current {
            if value["sessionId"].as_u64() == Some(self.0)
                && matches!(value["state"].as_str(), Some("starting" | "transferring" | "waiting_confirmation")) {
                set_file_transfer_status_detail(
                    value["direction"].as_str().unwrap_or("upload"), "failed",
                    value["transferred"].as_u64().unwrap_or(0),
                    value["total"].as_u64().unwrap_or(0),
                    "文件传输连接已中断，请重试",
                    value["completedItems"].as_u64().unwrap_or(0) as usize,
                    value["totalItems"].as_u64().unwrap_or(1) as usize);
                emit_event("file-session:transfer-failed reason=session_closed");
            }
        }
    }
}

struct PeerTaskControl {
    session_id: u64,
    abort_handle: tokio::task::AbortHandle,
    completed: mpsc::Receiver<()>,
}

struct PeerTaskCompletion(Option<Sender<()>>);

impl Drop for PeerTaskCompletion {
    fn drop(&mut self) {
        if let Some(completed) = self.0.take() {
            let _ = completed.send(());
        }
    }
}

#[derive(Clone)]
struct ConnectionConfig {
    public_server: bool,
    peer: String,
    password: String,
    rendezvous_addr: String,
    relay_override: String,
    key: String,
    client_hwid: Vec<u8>,
    client_id: String,
    os_password: String,
}

#[derive(Clone, Debug, Default, serde::Deserialize, serde::Serialize, PartialEq, Eq)]
#[serde(default, rename_all = "camelCase")]
struct PeerRouteRecord {
    route: i32,
    transport: i32,
    direct_failures: u8,
    direct_failure_ms: u64,
    updated_ms: u64,
}

#[derive(serde::Serialize)]
#[serde(rename_all = "camelCase")]
struct RemoteDirectoryEntry {
    name: String,
    entry_type: i32,
    size: u64,
    modified_time: u64,
}

#[derive(serde::Serialize)]
#[serde(rename_all = "camelCase")]
struct RemoteDirectoryResult {
    path: String,
    entries: Vec<RemoteDirectoryEntry>,
    error: String,
}

#[derive(serde::Serialize)]
#[serde(rename_all = "camelCase")]
struct FileTransferStatus {
    session_id: u64,
    state: String,
    transferred: u64,
    total: u64,
    error: String,
    direction: String,
    completed_items: usize,
    total_items: usize,
}

#[derive(serde::Serialize)]
#[serde(rename_all = "camelCase")]
struct PeerOnlineState {
    id: String,
    online: bool,
}

#[derive(serde::Serialize)]
#[serde(rename_all = "camelCase")]
struct PeerOnlineResult {
    peers: Vec<PeerOnlineState>,
    error: String,
    server: String,
}

#[derive(serde::Deserialize)]
#[serde(rename_all = "camelCase")]
struct FileDownloadRequest {
    remote_path: String,
    local_name: String,
    is_directory: bool,
}

static PERFORMANCE_CONFIG: Mutex<PerformanceConfig> = Mutex::new(PerformanceConfig::DEFAULT);

#[derive(Clone)]
struct RemoteCursorImage {
    id: u64,
    hotx: i32,
    hoty: i32,
    width: i32,
    height: i32,
    colors: Vec<u8>,
}

fn runtime() -> &'static Runtime {
    RUNTIME.get_or_init(|| Runtime::new().expect("failed to create tokio runtime"))
}

fn new_protocol_session_id() -> u64 {
    let uuid = Uuid::new_v4().as_u128();
    let session_id = (uuid as u64) ^ ((uuid >> 64) as u64);
    if session_id == 0 {
        1
    } else {
        session_id
    }
}

fn reset_display_state() {
    SECONDARY_DISPLAY.store(-1, Ordering::SeqCst);
    PEER_IS_ONE_KVM.store(false, Ordering::SeqCst);
    PEER_IS_WAYLAND.store(false, Ordering::SeqCst);
    INPUT_KEYBOARD_MODE.store(0, Ordering::SeqCst);
    INPUT_RELATIVE_MOUSE.store(false, Ordering::SeqCst);
    if let Ok(mut guard) = DISPLAY_COUNT.try_lock() {
        *guard = 1;
    }
    if let Ok(mut guard) = CURRENT_DISPLAY.lock() {
        *guard = 0;
    }
    if let Ok(mut guard) = DISPLAY_INFOS.lock() {
        guard.clear();
    }
    if let Ok(mut controls) = DISPLAY_CONTROLS.lock() {
        *controls = display_controls::DisplayControls::default();
        DISPLAY_RESIZE_IN_FLIGHT.store(false, Ordering::SeqCst);
    }
    PEER_SUPPORTS_MULTI_DISPLAY_FRAMES.store(false, Ordering::SeqCst);
    LAST_DROPPED_DISPLAY_FRAME_LOG_MS.store(0, Ordering::Relaxed);
    PEER_IS_ANDROID.store(false, Ordering::SeqCst);
    PEER_SAS_ENABLED.store(false, Ordering::SeqCst);
    if let Ok(mut guard) = CURRENT_PEER_PLATFORM.try_lock() {
        guard.clear();
    }
    if let Ok(mut guard) = CURRENT_PEER_VERSION.try_lock() {
        guard.clear();
    }
    REMOTE_CURSOR_VALID.store(false, Ordering::SeqCst);
    REMOTE_CURSOR_SEQUENCE.fetch_add(1, Ordering::SeqCst);
    REMOTE_CURSOR_IMAGE_VALID.store(false, Ordering::SeqCst);
    REMOTE_CURSOR_IMAGE_ID.store(0, Ordering::SeqCst);
    REMOTE_CURSOR_IMAGE_SEQUENCE.fetch_add(1, Ordering::SeqCst);
    if let Ok(mut guard) = REMOTE_CURSOR_IMAGES.try_lock() {
        guard.clear();
    }
}

fn clear_connection_for_session(session_id: u64) -> bool {
    if SESSION_ID.load(Ordering::SeqCst) == session_id { communication::reset(); }
    clear_peer_message_sender();
    if let Ok(mut guard) = CONNECTION.try_lock() {
        if SESSION_ID.load(Ordering::SeqCst) == session_id {
            *guard = None;
        }
        return true;
    }
    emit_event("connection cleanup skipped: connection busy");
    false
}

fn clear_peer_message_sender() {
    if let Ok(mut guard) = PEER_MESSAGE_SENDER.try_lock() {
        *guard = None;
    }
}

fn clear_peer_message_sender_for_session(session_id: u64) {
    if let Ok(mut guard) = PEER_MESSAGE_SENDER.try_lock() {
        if guard
            .as_ref()
            .is_some_and(|(stored_session_id, _)| *stored_session_id == session_id)
        {
            *guard = None;
        }
    }
}

#[no_mangle]
pub extern "C" fn rust_set_frame_callback(cb: Option<FrameCallback>) {
    if let Ok(mut guard) = FRAME_CALLBACK.lock() {
        *guard = cb;
    }
}

#[no_mangle]
pub extern "C" fn rust_set_secondary_frame_callback(cb: Option<SecondaryFrameCallback>) {
    if cb.is_none() && SECONDARY_DISPLAY.load(Ordering::SeqCst) >= 0 {
        let _ = rust_set_secondary_display(-1);
    }
    if let Ok(mut guard) = SECONDARY_FRAME_CALLBACK.lock() { *guard = cb; }
}

#[no_mangle]
pub extern "C" fn rust_set_event_callback(cb: Option<EventCallback>) {
    if let Ok(mut guard) = EVENT_CALLBACK.lock() {
        *guard = cb;
    }
}

#[no_mangle]
pub extern "C" fn rust_set_audio_callbacks(
    start_cb: Option<AudioStartCallback>,
    stop_cb: Option<AudioStopCallback>,
    frame_cb: Option<AudioFrameCallback>,
) {
    if let Ok(mut guard) = AUDIO_START_CALLBACK.lock() {
        *guard = start_cb;
    }
    if let Ok(mut guard) = AUDIO_STOP_CALLBACK.lock() {
        *guard = stop_cb;
    }
    if let Ok(mut guard) = AUDIO_FRAME_CALLBACK.lock() {
        *guard = frame_cb;
    }
}

#[no_mangle]
pub extern "C" fn rust_set_video_codec_support(
    h264_supported: i32,
    vp9_supported: i32,
    vp8_supported: i32,
    av1_supported: i32,
    h265_supported: i32,
) {
    let h264 = h264_supported != 0;
    let vp9 = vp9_supported != 0;
    let vp8 = vp8_supported != 0;
    let av1 = av1_supported != 0;
    let h265 = h265_supported != 0;
    H264_DECODER_SUPPORTED.store(h264, Ordering::SeqCst);
    VP9_DECODER_SUPPORTED.store(vp9, Ordering::SeqCst);
    VP8_DECODER_SUPPORTED.store(vp8, Ordering::SeqCst);
    AV1_DECODER_SUPPORTED.store(av1, Ordering::SeqCst);
    H265_DECODER_SUPPORTED.store(h265, Ordering::SeqCst);
    emit_event(&format!(
        "video decoder capabilities h264={} vp9={} vp8={} av1={} h265={}",
        if h264 { "yes" } else { "no" },
        if vp9 { "yes" } else { "no" },
        if vp8 { "yes" } else { "no" },
        if av1 { "yes" } else { "no" },
        if h265 { "yes" } else { "no" }
    ));
}

#[no_mangle]
pub extern "C" fn rust_get_build_id() -> *const c_char {
    b"public-account-auth-20260918-r2\0".as_ptr() as *const c_char
}

#[no_mangle]
pub extern "C" fn rust_connect(
    peer_id: *const c_char,
    password: *const c_char,
    rendezvous_server: *const c_char,
    relay_server: *const c_char,
    server_key: *const c_char,
    client_hwid: *const c_char,
    client_id: *const c_char,
    force_relay: i32,
    allow_insecure_fallback: i32,
    file_only: i32,
    lock_after_disconnect: i32,
    privacy_mode: i32,
    os_password: *const c_char,
    transport_policy: i32,
) -> i32 {
    connect_impl(peer_id, password, rendezvous_server, relay_server, server_key, client_hwid,
        client_id, force_relay, allow_insecure_fallback, file_only, lock_after_disconnect,
        privacy_mode, os_password, transport_policy, None, false, None)
}

// A route login accepts only a local asset alias, never the original password,
// OS unlock options, address book credentials or an insecure downgrade.
#[no_mangle]
pub extern "C" fn rust_connect_saved_route(
    peer_id: *const c_char, rendezvous: *const c_char, relay: *const c_char,
    key: *const c_char, hwid: *const c_char, client: *const c_char, force_relay: i32,
    file_only: i32, transport: i32, observer: i32, alias: *const c_char,
) -> i32 {
    let Some(alias) = cstr_to_string(alias).filter(|id| route_password::valid_alias(id)) else { return -37; };
    if observer != 0 && (!cfg!(feature = "pc-home") || file_only != 0) { return -37; }
    connect_impl(peer_id, std::ptr::null(), rendezvous, relay, key, hwid, client, force_relay,
        INSECURE_NONE, file_only, 0, 0, std::ptr::null(), transport, None, observer != 0, Some(alias))
}

struct BookCredential {
    first_hash: bool,
    bytes: Vec<u8>,
}

impl BookCredential {
    fn parse(kind: i32, value: &[u8]) -> Option<Self> {
        match kind {
            1 => {
                let mut bytes = base64::decode(value, Variant::Original).ok()?;
                if bytes.len() != 32 {
                    bytes.fill(0);
                    return None;
                }
                Some(Self { first_hash: true, bytes })
            }
            2 if !value.is_empty() && value.len() < 512 && std::str::from_utf8(value).is_ok() =>
                Some(Self { first_hash: false, bytes: value.to_vec() }),
            _ => None,
        }
    }
}

impl Drop for BookCredential {
    fn drop(&mut self) { self.bytes.fill(0); }
}

#[no_mangle]
pub extern "C" fn rust_connect_with_address_book(
    peer_id: *const c_char, rendezvous_server: *const c_char, relay_server: *const c_char,
    server_key: *const c_char, client_hwid: *const c_char, client_id: *const c_char,
    force_relay: i32, transport_policy: i32, credential_kind: i32, credential_value: *const c_char,
) -> i32 {
    if credential_value.is_null() { return -37; }
    let bytes = unsafe { CStr::from_ptr(credential_value) }.to_bytes();
    let Some(credential) = BookCredential::parse(credential_kind, bytes) else {
        emit_event("address-book-auth phase=credential outcome=invalid");
        return -37;
    };
    connect_impl(peer_id, std::ptr::null(), rendezvous_server, relay_server, server_key, client_hwid,
        client_id, force_relay, INSECURE_NONE, 0, 0, 0, std::ptr::null(), transport_policy, Some(credential), false, None)
}

fn connect_impl(
    peer_id: *const c_char, password: *const c_char, rendezvous_server: *const c_char,
    relay_server: *const c_char, server_key: *const c_char, client_hwid: *const c_char,
    client_id: *const c_char, force_relay: i32, allow_insecure_fallback: i32, file_only: i32,
    lock_after_disconnect: i32, privacy_mode: i32, os_password: *const c_char, transport_policy: i32,
    book_credential: Option<BookCredential>,
    view_only: bool,
    route_alias: Option<String>,
) -> i32 {
    if peer_id.is_null() {
        return -1;
    }

    let peer = match cstr_to_string(peer_id) {
        Some(s) if !s.is_empty() => s,
        _ => return -1,
    };
    // Classify before contacting rendezvous. Malformed literals must not leak
    // to a public server as IDs.
    let direct_addr = match direct_peer_endpoint(&peer) {
        Ok(address) => address,
        Err(error) => {
            emit_event(error);
            return -23;
        }
    };
    if (book_credential.is_some() || route_alias.is_some()) && direct_addr.is_some() {
        emit_event("address-book-auth phase=identity outcome=direct_endpoint_blocked");
        return -37;
    }
    emit_event("rust_connect entered");
    peer_preflight::rust_peer_preflight_cancel(0);
    let session_id = advance_session_with_mode(view_only);
    if let Some(alias) = route_alias {
        if !PEER_PASSWORD_GATE.lock().is_ok_and(|mut gate| gate.set_route_source(session_id, alias)) {
            return -19;
        }
    }
    PROTOCOL_SESSION_ID.store(new_protocol_session_id(), Ordering::SeqCst);
    CONNECTION_ACTIVE.store(false, Ordering::SeqCst);
    CONNECTION_ROUTE.store(0, Ordering::SeqCst);
    CONNECTION_TRANSPORT.store(0, Ordering::SeqCst);
    CONNECTION_DELAY_MS.store(0, Ordering::SeqCst);
    CONNECTION_DELAY_SAMPLE.store(0, Ordering::SeqCst);
    VIDEO_INTERACTION_SEQ.store(0, Ordering::Relaxed);
    CONNECTION_TARGET_BITRATE_KB.store(0, Ordering::SeqCst);
    let insecure_reason = match allow_insecure_fallback {
        INSECURE_SERVER_KEY | INSECURE_MISSING_SIGNATURE | INSECURE_DIRECT_ENDPOINT => allow_insecure_fallback,
        _ => INSECURE_NONE,
    };
    INSECURE_SESSION_REASON.store(insecure_reason, Ordering::SeqCst);
    reset_display_state();
    let _ = clear_connection_for_session(session_id);
    emit_event("previous connection cleared");
    FILE_ONLY_SESSION.store(file_only != 0, Ordering::SeqCst);
    LOCK_AFTER_DISCONNECT.store(lock_after_disconnect != 0 && file_only == 0, Ordering::SeqCst);
    PRIVACY_REQUESTED.store(privacy_mode != 0 && file_only == 0, Ordering::SeqCst);
    PRIVACY_REQUEST_SENT.store(false, Ordering::SeqCst);
    PRIVACY_ACTIVE.store(false, Ordering::SeqCst);
    PRIVACY_STATUS.store(0, Ordering::SeqCst);
    PEER_PRIVACY_SUPPORTED.store(false, Ordering::SeqCst);
    if let Ok(mut key) = PRIVACY_IMPL_KEY.lock() { key.clear(); }
    PEER_E2EE.store(false, Ordering::SeqCst);
    AUTO_UNLOCK_SENT.store(false, Ordering::SeqCst);
    let os_password = cstr_to_string(os_password).unwrap_or_default();
    emit_event(&format!("remote security: requested lock={} privacy={} auto_unlock_configured={}",
        lock_after_disconnect != 0, privacy_mode != 0, !os_password.is_empty()));
    let pass = cstr_to_string(password).unwrap_or_default();
    let rv = cstr_to_string(rendezvous_server).unwrap_or_default();
    let relay_override = cstr_to_string(relay_server).unwrap_or_default();
    let key = cstr_to_string(server_key).unwrap_or_default();
    let key_source = if !key.is_empty() { "configured" }
        else if rv.trim().is_empty() { "builtin_public" } else { "empty" };
    let key = default_server_key(&rv, &key);
    emit_event(&format!("connection auth config server_mode={} key_source={} effective_key_set={}",
        if rv.trim().is_empty() { "default" } else { "custom" }, key_source, !key.is_empty()));
    let client_hwid = cstr_to_string(client_hwid).unwrap_or_default().into_bytes();
    let client_id = cstr_to_string(client_id).unwrap_or_else(|| "harmony-client".to_string());

    let Ok(mut password_guard) = PASSWORD_HASH.try_lock() else {
        emit_event("connect failed: credential lock busy");
        return -22;
    };
    *password_guard = pass.as_bytes().to_vec();
    drop(password_guard);

    let Ok(mut peer_guard) = CURRENT_PEER_ID.try_lock() else {
        emit_event("connect failed: peer lock busy");
        return -22;
    };
    *peer_guard = peer.clone();
    drop(peer_guard);

    if let Ok(mut hwid_guard) = CURRENT_CLIENT_HWID.lock() {
        *hwid_guard = client_hwid.clone();
    }
    if let Ok(mut client_id_guard) = CURRENT_CLIENT_ID.lock() {
        *client_id_guard = client_id.clone();
    }

    clear_clipboard_state();

    let public_server = rv.trim().is_empty();
    USING_PUBLIC_SERVER.store(public_server, Ordering::SeqCst);
    let rendezvous_candidates = if direct_addr.is_some() {
        Vec::new()
    } else {
        rendezvous_candidates(&rv)
    };
    let rendezvous_addr = rendezvous_candidates.first().cloned().unwrap_or_default();
    if let Ok(mut config) = CURRENT_CONNECTION_CONFIG.lock() {
        *config = Some(ConnectionConfig {
            public_server,
            peer: peer.clone(),
            password: pass.clone(),
            rendezvous_addr: rendezvous_addr.clone(),
            relay_override: relay_override.clone(),
            key: key.clone(),
            client_hwid,
            client_id,
            os_password,
        });
    }
    emit_event(&format!("connect start custom={} relay_configured={} key_set={}",
        !rv.is_empty(), !relay_override.is_empty(), !key.is_empty()));
    let rt = runtime();

    // Direct IP/host connections bypass rendezvous identity verification and
    // do not negotiate a peer stream key. Never start them without consent.
    if direct_addr.is_some() {
        emit_event(&format!("rv_diag phase=peer_security mode=direct_endpoint outcome={} scope=session",
            if insecure_reason == INSECURE_DIRECT_ENDPOINT { "user_approved" } else { "consent_required" }));
        if insecure_reason != INSECURE_DIRECT_ENDPOINT {
            return -35;
        }
    }

    if file_only != 0 {
        let Some(config) = CURRENT_CONNECTION_CONFIG.lock().ok().and_then(|c| c.clone()) else { return -22; };
        let (sender, receiver) = mpsc::channel();
        if let Ok(mut s) = FILE_MESSAGE_SENDER.lock() { *s = Some(sender); }
        CONNECTION_ACTIVE.store(true, Ordering::SeqCst);
        thread::spawn(move || {
            runtime().block_on(run_file_session(session_id, config, receiver));
            if SESSION_ID.load(Ordering::SeqCst) == session_id {
                finish_peer_password_challenge(session_id);
                CONNECTION_ACTIVE.store(false, Ordering::SeqCst);
                if let Ok(mut s) = FILE_MESSAGE_SENDER.lock() { *s = None; }
                emit_event("file-only session ended");
            }
        });
        return 0;
    }

    let result = rt.block_on(async {
      match await_connection_attempt(session_id, &SESSION_ID, CONNECTION_DEADLINE, async {
        if let Some(address) = direct_addr {
            // Upstream Client::_start selects the direct listener for literals,
            // even with force_relay. No rendezvous identity exists on this route.
            // This is never a fallback after an ID/signature validation failure.
            let mut stream = match connect_direct_endpoint(address).await {
                Ok(stream) => stream,
                Err(error) => {
                    let _ = error; // DNS errors may contain the user's hostname.
                    emit_event("direct endpoint connection failed; see direct endpoint phase diagnostics");
                    return -14;
                }
            };
            if SESSION_ID.load(Ordering::SeqCst) != session_id { return -19; }
            stream.set_send_timeout(5000);
            CONNECTION_ROUTE.store(1, Ordering::SeqCst);
            CONNECTION_TRANSPORT.store(stream_transport_code(&stream), Ordering::SeqCst);
            CONNECTION_ACTIVE.store(true, Ordering::SeqCst);
            let trust = prepare_trusted_session(session_id, None).await;
            if !install_trusted_session(session_id, &trust) { return -19; }
            spawn_receive_loop(session_id, stream, None, trust, None);
            emit_event("IP direct connected; rendezvous bypassed; awaiting peer login challenge");
            return 0;
        }
        let (rv_conn, active_rendezvous_addr) = match connect_rendezvous(&rendezvous_candidates).await {
            Ok(value) => value,
            Err(_) => {
                emit_event("rendezvous tcp failed: transport_or_dns_error raw_redacted=true");
                return -1;
            }
        };
        emit_event("rendezvous tcp connected");
        let account_token = api_account::token_for(&active_rendezvous_addr, &key, public_server);
        let transport_policy = GameTransportPolicy::from_wire(transport_policy, file_only != 0);
        DesktopIdConnection {
            peer, key, session_id, active_rendezvous_addr, account_token, public_server,
            relay_override, force_relay, insecure_reason, transport_policy, book_credential,
        }.connect(rv_conn).await
        }).await {
            Ok(result) => result,
            Err(ConnectionAttemptError::Cancelled) => {
                emit_event(&format!("connect cancelled session={session_id}"));
                -19
            }
            Err(ConnectionAttemptError::Deadline) => {
                emit_event(&format!("connect deadline exceeded session={session_id}"));
                -20
            }
      }
    });
    if result != 0 && SESSION_ID.load(Ordering::SeqCst) == session_id {
        if let Ok(mut config) = CURRENT_CONNECTION_CONFIG.lock() { *config = None; }
    }
    result
}

// Only an authenticated ID-server binding followed by an unverifiable peer
// signature can request a new registration. Neither a relay retry with the
// old binding nor an insecure-consent prompt can fix that condition.
const PEER_IDENTITY_UNVERIFIED: i32 = -38;
// A UDP mediator may wait for its normal registration tick. Leave one tick
// of slack without extending the 28-second overall connection deadline.
const PEER_REGISTRATION_WAIT: Duration =
    Duration::from_millis(hbb_common::config::REG_INTERVAL as u64 + 1_500);

struct DesktopIdConnection {
    peer: String,
    key: String,
    session_id: u64,
    active_rendezvous_addr: String,
    account_token: String,
    public_server: bool,
    relay_override: String,
    force_relay: i32,
    insecure_reason: i32,
    transport_policy: GameTransportPolicy,
    book_credential: Option<BookCredential>,
}

#[derive(Clone, Copy)]
struct RegistrationRoute {
    transport: RendezvousTransport,
    authenticated: bool,
}

impl DesktopIdConnection {
    fn current(&self) -> bool {
        SESSION_ID.load(Ordering::SeqCst) == self.session_id &&
            api_account::token_for(&self.active_rendezvous_addr, &self.key, self.public_server) == self.account_token
    }

    async fn connect(mut self, initial: Stream) -> i32 {
        let mut refresh = None;
        let result = self.attempt(initial, &mut refresh).await;
        let Some(route) = refresh else { return result; };
        // The old stream and all its candidate sockets have been dropped.
        // Stay inside the original deadline/cancellation guard. Do not restart
        // connect_impl, change the account, or rediscover another ID server.
        if !self.current() { return -19; }
        // There is no usable direct transport here. Leaving the old route
        // visible makes the UI's 10s direct-login watchdog replay the session.
        CONNECTION_ROUTE.store(0, Ordering::SeqCst);
        CONNECTION_TRANSPORT.store(0, Ordering::SeqCst);
        emit_event("rv_diag phase=peer_registration outcome=waiting");
        tokio::time::sleep(PEER_REGISTRATION_WAIT).await;
        if !self.current() {
            emit_event("rv_diag phase=peer_registration outcome=cancelled");
            return -19;
        }
        let tls = route.transport == RendezvousTransport::WebSocketTls;
        let Some(next) = connect_punch_retry(&self.active_rendezvous_addr, route.transport, tls, 2).await else {
            emit_event("rv_diag phase=peer_registration outcome=unavailable");
            return PEER_IDENTITY_UNVERIFIED;
        };
        if !self.current() { return -19; }
        emit_event("rv_diag phase=peer_registration outcome=retrying");
        // One fresh punch, including a fresh server-signed identity. Never
        // surface a retry's transport/consent code to the UI retry machinery.
        let result = self.attempt(next, &mut refresh).await;
        match result {
            0 => { emit_event("rv_diag phase=peer_registration outcome=verified"); 0 }
            -19 => -19,
            _ => {
                emit_event("rv_diag phase=peer_registration outcome=not_verified");
                PEER_IDENTITY_UNVERIFIED
            }
        }
    }

    async fn attempt(&mut self, rv_conn: Stream, refresh: &mut Option<RegistrationRoute>) -> i32 {
        let retry = refresh.is_some();
        let Self { session_id, public_server, force_relay, insecure_reason, transport_policy, .. } = *self;
        let peer = self.peer.as_str();
        let key = self.key.as_str();
        let relay_override = self.relay_override.as_str();
        let account_token = self.account_token.as_str();
        let active_rendezvous_addr = &self.active_rendezvous_addr;
        let require_secure = refresh.is_some_and(|r| r.authenticated);
        let require_tls = refresh.is_some_and(|r| r.transport == RendezvousTransport::WebSocketTls);
        let mut preparation_policy = transport_preparation_policy(public_server, force_relay != 0);
        if transport_policy == GameTransportPolicy::TcpFallback {
            // Re-negotiate, do not interpret the peer's UDP socket as TCP.
            preparation_policy.udp_kcp = false;
            preparation_policy.ipv6_kcp = false;
            preparation_policy.webrtc = false;
        }
        emit_event(&format!("game_transport phase=preparation policy={} forced_relay={} insecure_approved={}",
            transport_policy.label(), force_relay != 0, insecure_reason != INSECURE_NONE));
        let preparation_started = Instant::now();
        let (mut rv_conn, (udp_candidate, ipv6_candidate)) = match prepare_authenticated_rendezvous(
            rv_conn, &active_rendezvous_addr, &key, !account_token.is_empty() || require_secure, public_server,
            preparation_policy, transport_policy).await {
            Ok(result) => result,
            Err(error) => return error.connection_result(),
        };
        if SESSION_ID.load(Ordering::SeqCst) != session_id {
            emit_event("rv_diag phase=preparation outcome=cancelled token_sent=false");
            return -19;
        }
        // UDP configuration updates must never be applied while a required
        // account handshake is pending or has failed.
        if let Some(update) = udp_candidate.as_ref().and_then(|candidate| candidate.config_update.as_ref()) {
            apply_rendezvous_config_update(update);
        }
        if let Ok(mut config) = CURRENT_CONNECTION_CONFIG.lock() {
            if let Some(config) = config.as_mut() {
                config.rendezvous_addr = active_rendezvous_addr.clone();
            }
        }

        let nat_type = if force_relay != 0 {
            NatType::SYMMETRIC
        } else {
            let cached = NatType::from_i32(Config::get_nat_type()).unwrap_or(NatType::UNKNOWN_NAT);
            if cached == NatType::UNKNOWN_NAT {
                // NAT classification improves later attempts, but it must not
                // delay the current connection before its first punch request.
                let probe_server = active_rendezvous_addr.clone();
                tokio::spawn(async move {
                    let _ = detect_nat_type(&probe_server, public_server).await;
                });
            }
            cached
        };
        let mut webrtc_candidate = if preparation_policy.webrtc {
            prepare_webrtc_offerer(false).await
        } else {
            None
        };
        let mut webrtc_guard = PendingWebRtcGuard(
            webrtc_candidate.as_ref().map(|(stream, _)| stream.clone()));
        // ICE candidates must not be disclosed in plaintext, even for an
        // anonymous connection. A failed exchange consumes the old stream.
        if webrtc_candidate.is_some() && account_token.is_empty() && !require_secure {
            let encryption_started = Instant::now();
            emit_event("webrtc offer encryption start budget_ms=1500");
            let encryption = tokio::time::timeout(Duration::from_millis(1500),
                secure_rendezvous_connection(&mut rv_conn, &key, RendezvousHandshakeContext::WebRtc)).await;
            if !matches!(&encryption, Ok(Ok(()))) {
                emit_event(&format!("webrtc offer encryption unavailable; reconnect without offer reason={} elapsed_ms={} raw_redacted=true",
                    if encryption.is_err() { "timeout" } else { "handshake_failed" },
                    encryption_started.elapsed().as_millis()));
                webrtc_candidate = None;
                let reconnect_started = Instant::now();
                rv_conn = match connect_transport_endpoint(active_rendezvous_addr.clone(),
                    EndpointRole::Rendezvous, SERVER_CONNECT_TIMEOUT).await {
                    Ok(stream) => {
                        emit_event(&format!("webrtc offer fallback reconnected elapsed_ms={}", reconnect_started.elapsed().as_millis()));
                        stream
                    }
                    Err(_) => {
                        emit_event(&format!("webrtc offer fallback failed elapsed_ms={} raw_redacted=true", reconnect_started.elapsed().as_millis()));
                        return -1;
                    }
                };
            } else {
                emit_event(&format!("webrtc offer encryption ready elapsed_ms={}", encryption_started.elapsed().as_millis()));
            }
        }
        emit_event(&format!(
            "transport preparation completed elapsed_ms={} udp={} ipv6={} webrtc={}",
            preparation_started.elapsed().as_millis(),
            udp_candidate.is_some(),
            ipv6_candidate.is_some(),
            webrtc_candidate.is_some(),
        ));
        let udp_port = udp_candidate.as_ref().map(|candidate| candidate.port).unwrap_or(0);
        let socket_addr_v6 = ipv6_candidate
            .as_ref()
            .map(|(_, address)| address.clone())
            .unwrap_or_default();
        let webrtc_sdp_offer = webrtc_candidate
            .as_ref()
            .map(|(_, endpoint)| endpoint.clone())
            .unwrap_or_default();
        let mut req = punch_hole_request(
            &peer,
            &key,
            ConnType::DEFAULT_CONN,
            force_relay != 0,
            nat_type,
            udp_port,
            socket_addr_v6,
            webrtc_sdp_offer,
        );

        if retry && !self.current() { return -19; }
        if require_tls && rendezvous_stream_transport(&rv_conn) != RendezvousTransport::WebSocketTls {
            return PEER_IDENTITY_UNVERIFIED;
        }
        if (!account_token.is_empty() || require_secure) && !rv_conn.is_secured() {
            emit_event("rv_diag phase=handshake_retry outcome=unsecured_request_blocked token_sent=false");
            return -33;
        }
        api_account::attach(&mut req, &account_token);
        let punch_started = Instant::now();
        let (rv_conn, response) = match send_punch_with_recovery(
            rv_conn, &active_rendezvous_addr, &key, &req, public_server, session_id, &SESSION_ID,
        ).await {
            Ok((conn, msg)) => {
                emit_event("rendezvous response received");
                (conn, msg)
            }
            Err(code) => return code,
        };
        let local_addr = rv_conn.local_addr();
        let punch_elapsed_ms = punch_started.elapsed().as_millis().min(u64::MAX as u128) as u64;
        log_peer_signature_response("control", &response.union);

        let mut peer_addr: Option<SocketAddr> = None;
        let relay_from_server: String;
        let mut signed_id_pk = Vec::new();
        let mut is_local = false;
        let mut peer_nat_type = NatType::UNKNOWN_NAT;
        let mut peer_is_udp = false;
        let mut peer_ipv6_addr: Option<SocketAddr> = None;
        let mut webrtc_sdp_answer = String::new();
        let mut relay_uuid: Option<String> = None;

        match response.union {
            Some(rendezvous_message::Union::PunchHoleResponse(ph)) => {
                is_local = ph.is_local();
                peer_nat_type = ph.nat_type();
                emit_event(&format!(
                    "punch response socket_addr={} relay_set={} pk_len={} is_local={} peer_nat={} udp={} refusal={}",
                    ph.socket_addr.len(),
                    !ph.relay_server.is_empty(),
                    ph.pk.len(),
                    is_local,
                    peer_nat_type.value(),
                    ph.is_udp,
                    classify_rendezvous_refusal(&ph.other_failure)
                ));
                if !ph.other_failure.is_empty() {
                    log_rendezvous_refusal("punch", &ph.other_failure);
                    return refusal_diagnostics::connection_code(&ph.other_failure);
                }
                signed_id_pk = ph.pk.to_vec();
                peer_is_udp = ph.is_udp;
                if !ph.socket_addr.is_empty() {
                    peer_addr = Some(AddrMangle::decode(&ph.socket_addr));
                }
                if !ph.socket_addr_v6.is_empty() {
                    let address = AddrMangle::decode(&ph.socket_addr_v6);
                    if address.port() > 0 {
                        peer_ipv6_addr = Some(address);
                    }
                }
                webrtc_sdp_answer = ph.webrtc_sdp_answer;
                relay_from_server = negotiated_relay("punch", &ph.relay_server, &relay_override);
                if peer_addr.is_none()
                    && peer_ipv6_addr.is_none()
                    && webrtc_sdp_answer.is_empty()
                    && relay_from_server.is_empty()
                {
                    match ph.failure.enum_value() {
                        Ok(punch_hole_response::Failure::ID_NOT_EXIST) => return -8,
                        Ok(punch_hole_response::Failure::OFFLINE) => return -9,
                        Ok(punch_hole_response::Failure::LICENSE_MISMATCH) => return -10,
                        Ok(punch_hole_response::Failure::LICENSE_OVERUSE) => return -11,
                        Err(_) => return -3,
                    }
                }
            }
            Some(rendezvous_message::Union::PunchHole(ph)) => {
                emit_event(&format!(
                    "punch hole socket_addr={} relay_set={}",
                    ph.socket_addr.len(),
                    !ph.relay_server.is_empty()
                ));
                if !ph.socket_addr.is_empty() {
                    peer_addr = Some(AddrMangle::decode(&ph.socket_addr));
                }
                if !ph.socket_addr_v6.is_empty() {
                    let address = AddrMangle::decode(&ph.socket_addr_v6);
                    if address.port() > 0 {
                        peer_ipv6_addr = Some(address);
                    }
                }
                relay_from_server = negotiated_relay("punch", &ph.relay_server, &relay_override);
            }
            Some(rendezvous_message::Union::RelayResponse(rr)) => {
                emit_event(&format!(
                    "relay response relay_set={} uuid_len={} pk_len={} refusal={}",
                    !rr.relay_server.is_empty(),
                    rr.uuid.len(),
                    rr.pk().len(),
                    classify_rendezvous_refusal(&rr.refuse_reason)
                ));
                if !rr.refuse_reason.is_empty() {
                    log_rendezvous_refusal("relay", &rr.refuse_reason);
                    return refusal_diagnostics::connection_code(&rr.refuse_reason);
                }
                signed_id_pk = rr.pk().to_vec();
                let relay = negotiated_relay("relay_response", &rr.relay_server, &relay_override);
                if relay.is_empty() || rr.uuid.is_empty() {
                    emit_event("relay response missing relay server or uuid");
                    return -4;
                }
                relay_from_server = relay;
                relay_uuid = Some(rr.uuid);
                if !rr.socket_addr_v6.is_empty() {
                    let address = AddrMangle::decode(&rr.socket_addr_v6);
                    if address.port() > 0 {
                        peer_ipv6_addr = Some(address);
                    }
                }
                webrtc_sdp_answer = rr.webrtc_sdp_answer;
            }
            _ => {
                emit_event(&format!(
                    "unexpected rendezvous response kind={}",
                    rendezvous_message_kind(&response.union)
                ));
                return -5;
            }
        }

        // The TCP punch reuses the rendezvous connection's local endpoint.
        // The UDP/KCP sockets and WebRTC ICE sockets were prepared independently.
        let rendezvous_authenticated = rv_conn.is_secured();
        let registration_route = RegistrationRoute {
            transport: rendezvous_stream_transport(&rv_conn), authenticated: rendezvous_authenticated,
        };
        let rendezvous_tls_required = rendezvous_stream_transport(&rv_conn) == RendezvousTransport::WebSocketTls;
        // TCP punching relies on reusing the signaling socket's local TCP
        // address. A WebSocket signaling connection cannot be reused that way;
        // keep UDP/WebRTC and authenticated relay fallback available instead.
        let rendezvous_tcp_punch_allowed = matches!(&rv_conn, Stream::Tcp(_));
        drop(rv_conn);

        let mut udp_socket = udp_candidate.map(|candidate| candidate.socket);
        if force_relay != 0 || !peer_is_udp {
            udp_socket = None;
        } else if let (Some(socket), Some(address)) = (udp_socket.as_ref(), peer_addr) {
            if let Err(error) = socket.connect(address).await {
                emit_event(&format!("udp peer endpoint rejected: {error}"));
                udp_socket = None;
            }
        } else {
            udp_socket = None;
        }

        let mut ipv6_socket = ipv6_candidate.map(|(socket, _)| socket);
        if force_relay != 0 {
            ipv6_socket = None;
        } else if let (Some(socket), Some(address)) = (ipv6_socket.as_ref(), peer_ipv6_addr) {
            if let Err(error) = socket.connect(address).await {
                emit_event(&format!("ipv6 peer endpoint rejected: {error}"));
                ipv6_socket = None;
            }
        } else {
            ipv6_socket = None;
        }

        let mut webrtc_stream = webrtc_candidate.map(|(stream, _)| stream);
        if let Some(stream) = webrtc_stream.as_ref() {
            if webrtc_sdp_answer.is_empty() {
                stream.close().await;
                webrtc_stream = None;
            } else if let Err(error) = stream.set_remote_endpoint(&webrtc_sdp_answer).await {
                emit_event(&format!("webrtc answer rejected: {error}"));
                stream.close().await;
                webrtc_stream = None;
            }
        }

        let direct_failures = recent_peer_direct_failures(&peer, now_ms());
        let direct_timeout = adaptive_direct_timeout(
            is_local,
            peer_nat_type,
            nat_type,
            !relay_from_server.is_empty(),
            direct_failures,
            punch_elapsed_ms,
        );
        emit_event(&format!("rv_diag phase=direct_policy punch_ms={} peer_nat={} local_nat={} relay_available={} recent_failures={} timeout_ms={}",
            punch_elapsed_ms, peer_nat_type.value(), nat_type.value(), !relay_from_server.is_empty(),
            direct_failures, direct_timeout));
        let tcp_peer = if force_relay == 0 && !peer_is_udp && rendezvous_tcp_punch_allowed {
            peer_addr
        } else {
            None
        };
        if !rendezvous_tcp_punch_allowed && peer_addr.is_some() && !peer_is_udp {
            emit_event("rv_diag phase=direct_candidates action=skip_tcp reason=non_tcp_signaling");
        }
        emit_event(&format!(
            "rv_diag phase=direct_candidates tcp={} udp_kcp={} ipv6_kcp={} webrtc={} timeout_ms={direct_timeout}",
            tcp_peer.is_some(),
            udp_socket.is_some(),
            ipv6_socket.is_some(),
            webrtc_stream.is_some(),
        ));
        let can_prepare_relay = should_prepare_relay_standby(rendezvous_authenticated, relay_uuid.is_some(),
            !relay_from_server.is_empty(), force_relay != 0,
            tcp_peer.is_some() || udp_socket.is_some() || ipv6_socket.is_some() || webrtc_stream.is_some());
        emit_event(&format!("rv_diag phase=relay_preconnect action=policy enabled={} authenticated_rendezvous={} pairing_ready={}",
            can_prepare_relay, rendezvous_authenticated, relay_uuid.is_some()));
        let direct_future = connect_direct_transports(
            tcp_peer,
            local_addr,
            direct_timeout,
            udp_socket,
            ipv6_socket,
            webrtc_stream,
            if force_relay != 0 { 2 } else { 1 },
            transport_policy,
        );
        let (direct_result, prepared_relay) = if can_prepare_relay {
            direct_with_standby(direct_future,
                prepare_relay_transport(&relay_from_server, local_addr.is_ipv4())).await
        } else {
            (direct_future.await, None)
        };
        if can_prepare_relay && direct_result.is_ok() {
            emit_event("rv_diag phase=relay_preconnect outcome=not_needed request_sent=false");
        }

        let selected = match direct_result {
            Ok(transport) => {
                emit_event(&format!("transport connected type={}", transport.label));
                transport
            }
            Err(_) if should_retry_game_udp_as_tcp(transport_policy, force_relay != 0,
                peer_is_udp, insecure_reason) => {
                emit_event("game_transport phase=fallback reason=udp_direct_failed next=tcp_renegotiation security=unchanged");
                return -36;
            }
            Err(direct_error) if !relay_from_server.is_empty() => {
                emit_event(&format!("direct transports failed: {direct_error}; try relay"));
                if force_relay == 0 {
                    record_peer_direct_failure(&peer, now_ms());
                }
                let relay_result = if let Some(uuid) = relay_uuid.as_deref() {
                    create_relay_with_standby(
                        prepared_relay,
                        &peer,
                        uuid,
                        &relay_from_server,
                        &key,
                        local_addr.is_ipv4(),
                    ).await
                } else {
                    request_relay(
                        &peer,
                        &relay_from_server,
                        &active_rendezvous_addr,
                        !signed_id_pk.is_empty(),
                        &key,
                        &account_token,
                        rendezvous_tls_required,
                    ).await
                };
                match relay_result {
                    Ok(stream) => {
                        let transport = stream_transport_code(&stream);
                        ConnectedTransport {
                            stream,
                            kcp: None,
                            label: stream_transport_label(transport),
                            route: 2,
                            transport,
                        }
                    }
                    Err(error) => {
                        let _ = error;
                        emit_event("relay failed: transport_or_pairing_error raw_redacted=true");
                        return -15;
                    }
                }
            }
            Err(error) => {
                emit_event(&format!("all direct transports failed: {error}"));
                return -14;
            }
        };

        let security_context = PeerSecurityRecoveryContext {
            peer: &peer,
            signed_id_pk: &signed_id_pk,
            key: &key,
            relay_server: &relay_from_server,
            rendezvous_server: &active_rendezvous_addr,
            token: &account_token,
            require_tls: rendezvous_tls_required,
            insecure_reason,
            session_id,
            current_session: &SESSION_ID,
            attempt_route: &CONNECTION_ROUTE,
            attempt_transport: &CONNECTION_TRANSPORT,
        };
        if retry && !self.current() { return -19; }
        let (mut selected, peer_encrypted) = match secure_transport_with_recovery(selected, &security_context, !retry).await {
            Ok(value) => value,
            Err(PEER_IDENTITY_UNVERIFIED) if !retry => {
                *refresh = Some(registration_route);
                return PEER_IDENTITY_UNVERIFIED;
            }
            Err(code) => return code,
        };
        if retry && !peer_encrypted { return PEER_IDENTITY_UNVERIFIED; }
        if retry && !self.current() { return -19; }
        emit_event("secure fallback completed");

        if SESSION_ID.load(Ordering::SeqCst) != session_id {
            emit_event("connect session stale before store");
            return -19;
        }
        PEER_E2EE.store(peer_encrypted, Ordering::SeqCst);
        emit_event(&format!("remote security: e2ee={peer_encrypted}"));
        let verified = CURRENT_CONNECTION_CONFIG.lock().ok().and_then(|guard|
            guard.as_ref().map(|config| verified_peer(config, &signed_id_pk, peer_encrypted))).unwrap_or_default();
        if self.book_credential.is_some() && verified.trust.is_none() {
            emit_event("address-book-auth phase=identity outcome=unverified");
            return -37;
        }
        if let Ok(mut gate) = PEER_PASSWORD_GATE.lock() { gate.set_identity(session_id, verified.route); }
        let trust = prepare_trusted_session(session_id, verified.trust).await;
        if !install_trusted_session(session_id, &trust) { return -19; }
        record_peer_route_success(&peer, selected.route, selected.transport, now_ms());
        selected.stream.set_send_timeout(5000);
        CONNECTION_ACTIVE.store(true, Ordering::SeqCst);
        CONNECTION_ROUTE.store(selected.route, Ordering::SeqCst);
        CONNECTION_TRANSPORT.store(selected.transport, Ordering::SeqCst);
        emit_event(&format!("game_transport phase=selected policy={} route={} transport={} encrypted={}",
            transport_policy.label(), selected.route, selected.label, peer_encrypted));

        if selected.stream.is_webrtc() {
            // Only the authenticated winning stream is transferred to the
            // session. Any losing or cancelled offer is closed by the guard.
            webrtc_guard.0 = None;
        }
        spawn_receive_loop(session_id, selected.stream, selected.kcp, trust, self.book_credential.take());
        emit_event(&format!("receive loop spawned transport={}", selected.label));
        0
    }
}

#[no_mangle]
pub extern "C" fn rust_set_performance_preset(preset: *const c_char) -> i32 {
    let preset = cstr_to_string(preset).unwrap_or_else(|| "smooth".to_string());
    let config = PerformanceConfig::from_preset(&preset);
    if let Ok(mut guard) = PERFORMANCE_CONFIG.lock() {
        *guard = config;
    }
    0
}

fn queue_game_performance_update(reason: &str) -> i32 {
    if !CONNECTION_ACTIVE.load(Ordering::SeqCst) || FILE_ONLY_SESSION.load(Ordering::SeqCst) {
        return 0;
    }
    let performance = performance_config();
    let mut misc = Misc::new();
    misc.set_option(OptionMessage {
        image_quality: performance.quality.into(),
        custom_image_quality: performance.wire_quality(),
        custom_fps: performance.fps,
        ..Default::default()
    });
    let mut option = PeerMessage::new();
    option.set_misc(misc);
    let option_result = queue_peer_message(option);
    if option_result != 0 { return option_result; }
    let mut misc = Misc::new();
    misc.set_auto_adjust_fps(performance.fps as u32);
    let mut fps = PeerMessage::new();
    fps.set_misc(misc);
    let fps_result = queue_peer_message(fps);
    emit_event(&format!("game mode performance queued reason={} enabled={} target_fps={} effective_fps={} option_result={} fps_result={}",
        reason, GAME_MODE.load(Ordering::SeqCst), GAME_FPS_CAP.load(Ordering::SeqCst), performance.fps,
        option_result, fps_result));
    fps_result
}

fn queue_game_fps_update() -> i32 {
    if !CONNECTION_ACTIVE.load(Ordering::SeqCst) || FILE_ONLY_SESSION.load(Ordering::SeqCst) {
        return 0;
    }
    let performance = performance_config();
    // A changing frame-rate cap must not repeatedly replace the peer's image
    // quality or codec negotiation; those fields stay unset on this update.
    let mut misc = Misc::new();
    misc.set_option(OptionMessage { custom_fps: performance.fps, ..Default::default() });
    let mut option = PeerMessage::new();
    option.set_misc(misc);
    let option_result = queue_peer_message(option);
    if option_result != 0 { return option_result; }
    let mut misc = Misc::new();
    misc.set_auto_adjust_fps(performance.fps as u32);
    let mut fps = PeerMessage::new();
    fps.set_misc(misc);
    let fps_result = queue_peer_message(fps);
    emit_event(&format!("game fps queued target_fps={} effective_fps={} option_result={} fps_result={}",
        GAME_FPS_CAP.load(Ordering::SeqCst), performance.fps, option_result, fps_result));
    fps_result
}

#[no_mangle]
pub extern "C" fn rust_set_game_mode(enabled: i32, apply_live: i32) -> i32 {
    let enabled = enabled != 0;
    let previous = GAME_MODE.swap(enabled, Ordering::SeqCst);
    if previous != enabled { GAME_FPS_CAP.store(60, Ordering::SeqCst); }
    // The transport can be active before the peer has accepted login. Only
    // publish runtime options after the native layer confirms authentication.
    if apply_live != 0 { queue_game_performance_update("mode") } else { 0 }
}

#[no_mangle]
pub extern "C" fn rust_set_game_fps(fps: i32, apply_live: i32) -> i32 {
    if !GAME_MODE.load(Ordering::SeqCst) { return -3; }
    GAME_FPS_CAP.store(fps.clamp(20, 60), Ordering::SeqCst);
    if apply_live != 0 { queue_game_fps_update() } else { 0 }
}

#[no_mangle]
pub extern "C" fn rust_get_game_mode() -> i32 {
    GAME_MODE.load(Ordering::SeqCst) as i32
}

#[no_mangle]
pub extern "C" fn rust_get_game_effective_fps() -> i32 {
    if GAME_MODE.load(Ordering::SeqCst) { performance_config().fps } else { 0 }
}

#[no_mangle]
pub extern "C" fn rust_set_high_performance(enabled: i32, apply_live: i32) -> i32 {
    HIGH_PERFORMANCE_PRIORITY.store(enabled != 0, Ordering::SeqCst);
    if apply_live != 0 { queue_game_performance_update("high_performance") } else { 0 }
}

// These are the effective values sent to the peer after local restrictions,
// not a measurement of the peer's actual encoder or displayed frames.
#[no_mangle]
pub extern "C" fn rust_get_requested_performance_fps() -> i32 {
    performance_config().fps
}

#[no_mangle]
pub extern "C" fn rust_get_requested_bitrate_percent() -> i32 {
    performance_config().custom_quality
}

#[no_mangle]
pub extern "C" fn rust_set_remote_cursor_visible(visible: i32) -> i32 {
    let visible = visible != 0;
    SHOW_REMOTE_CURSOR.store(visible, Ordering::SeqCst);
    if !CONNECTION_ACTIVE.load(Ordering::SeqCst) {
        return 0;
    }

    let mut misc = Misc::new();
    misc.set_option(OptionMessage {
        show_remote_cursor: if visible {
            hbb_common::message_proto::option_message::BoolOption::Yes
        } else {
            hbb_common::message_proto::option_message::BoolOption::No
        }
        .into(),
        ..Default::default()
    });
    let mut msg = PeerMessage::new();
    msg.set_misc(misc);
    let result = queue_peer_message(msg);
    if result == 0 {
        emit_event(&format!(
            "remote cursor visibility updated: {}",
            if visible { "video" } else { "local-overlay" }
        ));
    }
    result
}

#[no_mangle]
pub extern "C" fn rust_set_audio_enabled(enabled: i32) -> i32 {
    let enabled = enabled != 0;
    REMOTE_AUDIO_ENABLED.store(enabled, Ordering::SeqCst);
    if !enabled {
        reset_audio_async();
    }
    if !CONNECTION_ACTIVE.load(Ordering::SeqCst) {
        return 0;
    }

    let mut misc = Misc::new();
    misc.set_option(OptionMessage {
        disable_audio: if enabled {
            hbb_common::message_proto::option_message::BoolOption::No
        } else {
            hbb_common::message_proto::option_message::BoolOption::Yes
        }
        .into(),
        ..Default::default()
    });
    let mut msg = PeerMessage::new();
    msg.set_misc(misc);
    let result = queue_peer_message(msg);
    if result == 0 {
        emit_event(&format!(
            "remote audio updated: {}",
            if enabled { "enabled" } else { "disabled" }
        ));
    }
    result
}

#[no_mangle]
pub extern "C" fn rust_set_background_video_mode(enabled: i32) -> i32 {
    let enabled = enabled != 0;
    BACKGROUND_VIDEO_MODE.store(enabled, Ordering::SeqCst);
    APP_LIFECYCLE_EPOCH.fetch_add(1, Ordering::SeqCst);
    if !CONNECTION_ACTIVE.load(Ordering::SeqCst) {
        return 0;
    }

    let performance = performance_config();
    let mut misc = Misc::new();
    misc.set_option(OptionMessage {
        image_quality: performance.quality.into(),
        custom_image_quality: performance.wire_quality(),
        custom_fps: performance.fps,
        supported_decoding: MessageField::some(supported_decoding_options(false)),
        disable_audio: if REMOTE_AUDIO_ENABLED.load(Ordering::SeqCst) {
            hbb_common::message_proto::option_message::BoolOption::No
        } else {
            hbb_common::message_proto::option_message::BoolOption::Yes
        }
        .into(),
        show_remote_cursor: if SHOW_REMOTE_CURSOR.load(Ordering::SeqCst) {
            hbb_common::message_proto::option_message::BoolOption::Yes
        } else {
            hbb_common::message_proto::option_message::BoolOption::No
        }
        .into(),
        ..Default::default()
    });
    let mut msg = PeerMessage::new();
    msg.set_misc(misc);
    let result = queue_peer_message(msg);
    if result != 0 {
        return result;
    }
    emit_event(&format!(
        "background video mode updated: {} fps={}",
        enabled, performance.fps
    ));
    if enabled {
        let mut fps_misc = Misc::new();
        fps_misc.set_auto_adjust_fps(performance.fps as u32);
        let mut fps_msg = PeerMessage::new();
        fps_msg.set_misc(fps_misc);
        queue_peer_message(fps_msg)
    } else {
        rust_refresh_video()
    }
}

#[no_mangle]
pub extern "C" fn rust_disconnect() -> i32 {
    session_recording::stop();
    rust_cancel_file_operation();
    let closing_session_id = SESSION_ID.load(Ordering::SeqCst);
    if LOCK_AFTER_DISCONNECT.load(Ordering::SeqCst) && CONNECTION_ACTIVE.load(Ordering::SeqCst) {
        emit_event("remote security: lock_on_disconnect_requested");
    }
    if PRIVACY_ACTIVE.load(Ordering::SeqCst) {
        let result = send_privacy_toggle(false);
        emit_event(&format!("remote security: privacy_off_on_disconnect queued={}", result == 0));
    }
    let graceful_close_completed = request_graceful_peer_close(closing_session_id);
    finish_peer_task(closing_session_id, graceful_close_completed);
    let session_id = advance_session();
    set_file_transfer_status("idle", 0, 0, "");
    if let Ok(mut sender) = FILE_MESSAGE_SENDER.lock() {
        *sender = None;
    }
    CONNECTION_ACTIVE.store(false, Ordering::SeqCst);
    CONNECTION_ROUTE.store(0, Ordering::SeqCst);
    CONNECTION_TRANSPORT.store(0, Ordering::SeqCst);
    CONNECTION_DELAY_MS.store(0, Ordering::SeqCst);
    CONNECTION_TARGET_BITRATE_KB.store(0, Ordering::SeqCst);
    INSECURE_SESSION_REASON.store(INSECURE_NONE, Ordering::SeqCst);
    LOCK_AFTER_DISCONNECT.store(false, Ordering::SeqCst);
    PRIVACY_REQUESTED.store(false, Ordering::SeqCst);
    PRIVACY_REQUEST_SENT.store(false, Ordering::SeqCst);
    PRIVACY_ACTIVE.store(false, Ordering::SeqCst);
    PRIVACY_STATUS.store(0, Ordering::SeqCst);
    PEER_PRIVACY_SUPPORTED.store(false, Ordering::SeqCst);
    if let Ok(mut key) = PRIVACY_IMPL_KEY.lock() { key.clear(); }
    PEER_E2EE.store(false, Ordering::SeqCst);
    AUTO_UNLOCK_SENT.store(false, Ordering::SeqCst);
    if let Ok(mut config) = CURRENT_CONNECTION_CONFIG.lock() { *config = None; }
    reset_audio_async();
    reset_display_state();
    let _ = clear_connection_for_session(session_id);
    clear_clipboard_state();
    0
}

#[no_mangle]
pub extern "C" fn rust_get_connection_status() -> i32 {
    if CONNECTION_ACTIVE.load(Ordering::SeqCst) {
        2
    } else {
        0
    }
}

#[no_mangle]
pub extern "C" fn rust_get_connection_route() -> i32 {
    // Keep the attempted route visible through a failed secure handshake.
    // Connect/disconnect already reset it; ACTIVE is set only after verification.
    CONNECTION_ROUTE.load(Ordering::SeqCst)
}

#[no_mangle]
pub extern "C" fn rust_get_connection_transport() -> i32 {
    CONNECTION_TRANSPORT.load(Ordering::SeqCst)
}

#[no_mangle]
pub extern "C" fn rust_get_connection_delay_ms() -> i32 {
    CONNECTION_DELAY_MS.load(Ordering::SeqCst)
}

#[no_mangle]
pub extern "C" fn rust_get_connection_delay_sample() -> u64 {
    CONNECTION_DELAY_SAMPLE.load(Ordering::SeqCst)
}

#[no_mangle]
pub extern "C" fn rust_get_video_interaction_seq() -> u64 {
    VIDEO_INTERACTION_SEQ.load(Ordering::Relaxed)
}

fn may_change_screen(msg: &PeerMessage) -> bool {
    match &msg.union {
        Some(message::Union::KeyEvent(key)) => key.down || key.press,
        // Button down or scroll, not simple hover, relative move or key/button release.
        Some(message::Union::MouseEvent(mouse)) => matches!(mouse.mask & 7, 1 | 3),
        _ => false,
    }
}

#[no_mangle]
pub extern "C" fn rust_get_connection_target_bitrate_kb() -> i32 {
    CONNECTION_TARGET_BITRATE_KB.load(Ordering::SeqCst)
}

#[no_mangle]
pub extern "C" fn rust_send_mouse_event(x: f64, y: f64, action: i32, modifier_mask: i32) -> i32 {
    let mask = match action {
        0 => 0,            // move
        1 => (1 << 3) | 1, // left down
        2 => (1 << 3) | 2, // left up
        3 => (2 << 3) | 1, // right down
        4 => (2 << 3) | 2, // right up
        5 => (4 << 3) | 1, // middle down
        6 => (4 << 3) | 2, // middle up
        _ => 0,
    };
    let relative = INPUT_RELATIVE_MOUSE.load(Ordering::SeqCst);
    if relative && action == 0 { return 0; }
    let (offset_x, offset_y) = if relative { (0, 0) } else { current_display_origin() };
    let mut msg = PeerMessage::new();
    msg.set_mouse_event(MouseEvent {
        mask,
        x: if relative { 0 } else { x as i32 + offset_x },
        y: if relative { 0 } else { y as i32 + offset_y },
        modifiers: modifier_mask_to_controls(modifier_mask),
        ..Default::default()
    });
    queue_peer_message(msg)
}

// Coordinates are relative to the specifically assigned secondary display,
// never to CURRENT_DISPLAY. A stale or closed surface cannot inject input.
#[no_mangle]
pub extern "C" fn rust_send_secondary_mouse_event(display: i32, x: f64, y: f64,
                                                   action: i32, modifier_mask: i32) -> i32 {
    let Ok(_guard) = DISPLAY_SUBSCRIPTION_LOCK.lock() else { return -1; };
    if !CONNECTION_ACTIVE.load(Ordering::SeqCst) || display < 0 ||
        SECONDARY_DISPLAY.load(Ordering::SeqCst) != display || !x.is_finite() || !y.is_finite() {
        return -1;
    }
    let mask = match action {
        0 => 0, 1 => (1 << 3) | 1, 2 => (1 << 3) | 2,
        3 => (2 << 3) | 1, 4 => (2 << 3) | 2,
        5 => (4 << 3) | 1, 6 => (4 << 3) | 2,
        _ => return -2,
    };
    let Some((left, top, width, height)) = session_health::display_rect_for_index(display, &DISPLAY_INFOS)
        else { return -3; };
    let local_x = x.round().clamp(0.0, f64::from(width - 1)) as i32;
    let local_y = y.round().clamp(0.0, f64::from(height - 1)) as i32;
    let mut msg = PeerMessage::new();
    msg.set_mouse_event(MouseEvent {
        mask, x: left.saturating_add(local_x), y: top.saturating_add(local_y),
        modifiers: modifier_mask_to_controls(modifier_mask), ..Default::default()
    });
    queue_peer_message(msg)
}

// The position update and wheel event are queued under one sender lock. An
// event from the primary window cannot slip between them and scroll elsewhere.
#[no_mangle]
pub extern "C" fn rust_send_secondary_wheel(display: i32, x: f64, y: f64,
                                             delta_x: f64, delta_y: f64, modifier_mask: i32) -> i32 {
    let Ok(_guard) = DISPLAY_SUBSCRIPTION_LOCK.lock() else { return -1; };
    if display_resize_pending() { return -3; }
    if !CONNECTION_ACTIVE.load(Ordering::SeqCst) || FILE_ONLY_SESSION.load(Ordering::SeqCst) ||
        display < 0 || SECONDARY_DISPLAY.load(Ordering::SeqCst) != display ||
        !x.is_finite() || !y.is_finite() || !delta_x.is_finite() || !delta_y.is_finite() { return -1; }
    let Some((left, top, width, height)) = session_health::display_rect_for_index(display, &DISPLAY_INFOS)
        else { return -3; };
    let local_x = x.round().clamp(0.0, f64::from(width - 1)) as i32;
    let local_y = y.round().clamp(0.0, f64::from(height - 1)) as i32;
    let modifiers = modifier_mask_to_controls(modifier_mask);
    let mut move_msg = PeerMessage::new();
    move_msg.set_mouse_event(MouseEvent { mask: 0, x: left.saturating_add(local_x),
        y: top.saturating_add(local_y), modifiers: modifiers.clone(), ..Default::default() });
    let mut wheel_msg = PeerMessage::new();
    wheel_msg.set_mouse_event(MouseEvent { mask: 3, x: delta_x.round().clamp(-32767.0, 32767.0) as i32,
        y: delta_y.round().clamp(-32767.0, 32767.0) as i32, modifiers, ..Default::default() });
    let session_id = SESSION_ID.load(Ordering::SeqCst);
    let Ok(guard) = PEER_MESSAGE_SENDER.lock() else { return -1; };
    if SECONDARY_DISPLAY.load(Ordering::SeqCst) != display || !CONNECTION_ACTIVE.load(Ordering::SeqCst) {
        return -1;
    }
    let Some((_, sender)) = guard.as_ref().filter(|(id, _)| *id == session_id) else { return -1; };
    if sender.send(QueuedPeerCommand::Message { session_id, message: move_msg, voice_timestamp: 0 }).is_err() {
        return -1;
    }
    if sender.send(QueuedPeerCommand::Message { session_id, message: wheel_msg, voice_timestamp: 0 }).is_err() {
        return -1;
    }
    0
}

#[no_mangle]
pub extern "C" fn rust_get_input_capabilities() -> i32 {
    let kvm = PEER_IS_ONE_KVM.load(Ordering::SeqCst);
    let platform = CURRENT_PEER_PLATFORM.lock().map(|p| p.clone()).unwrap_or_default();
    let version = CURRENT_PEER_VERSION.lock().map(|p| p.clone()).unwrap_or_default();
    let relative = platform.eq_ignore_ascii_case("windows") && !version.trim().is_empty()
        && version_at_least(&version, [1, 4, 5]);
    (kvm as i32) | ((relative as i32) << 1) | ((PEER_IS_WAYLAND.load(Ordering::SeqCst) as i32) << 2)
        | ((input_compat::auto_map_keyboard(&platform, kvm) as i32) << 3)
        | ((input_compat::supports_soft_map(&platform, kvm) as i32) << 4)
}

#[no_mangle]
pub extern "C" fn rust_set_input_modes(mode: i32, relative: i32) -> i32 {
    if observer::active() { return -1; }
    if !(0..=2).contains(&mode) { return -1; }
    INPUT_KEYBOARD_MODE.store(mode, Ordering::SeqCst);
    INPUT_RELATIVE_MOUSE.store(relative != 0 && rust_get_input_capabilities() & 2 != 0, Ordering::SeqCst);
    0
}

#[no_mangle]
pub extern "C" fn rust_send_mouse_relative(dx: f64, dy: f64, modifier_mask: i32) -> i32 {
    if !INPUT_RELATIVE_MOUSE.load(Ordering::SeqCst) || rust_get_input_capabilities() & 2 == 0
        || !dx.is_finite() || !dy.is_finite() { return -3; }
    let mut msg = PeerMessage::new();
    // RustDesk MOVE_RELATIVE=5. No display origin or absolute-coordinate conversion.
    msg.set_mouse_event(MouseEvent {
        mask: 5, x: dx.round().clamp(-32767.0, 32767.0) as i32,
        y: dy.round().clamp(-32767.0, 32767.0) as i32,
        modifiers: modifier_mask_to_controls(modifier_mask), ..Default::default()
    });
    queue_peer_message(msg)
}

#[no_mangle]
pub extern "C" fn rust_send_mouse_wheel(delta_x: f64, delta_y: f64, modifier_mask: i32) -> i32 {
    let mut msg = PeerMessage::new();
    msg.set_mouse_event(MouseEvent {
        mask: 3,
        x: delta_x.round() as i32,
        y: delta_y.round() as i32,
        modifiers: modifier_mask_to_controls(modifier_mask),
        ..Default::default()
    });
    queue_peer_message(msg)
}

#[no_mangle]
pub extern "C" fn rust_send_key_event(key_code: i32, action: i32, modifier_mask: i32) -> i32 {
    let platform = CURRENT_PEER_PLATFORM.lock().map(|p| p.clone()).unwrap_or_default();
    let event = input_compat::control_key_event(key_code, action, modifier_mask,
        INPUT_KEYBOARD_MODE.load(Ordering::SeqCst), &platform,
        PEER_IS_ONE_KVM.load(Ordering::SeqCst));
    let mut msg = PeerMessage::new();
    msg.set_key_event(event);
    queue_peer_message(msg)
}

#[no_mangle]
pub extern "C" fn rust_send_printable_shortcut_key(key_code: i32, modifier_mask: i32) -> i32 {
    let Some(event) = input_compat::printable_shortcut_key(key_code, modifier_mask) else {
        return -3;
    };
    let mut msg = PeerMessage::new();
    msg.set_key_event(event);
    queue_peer_message(msg)
}

#[no_mangle]
pub extern "C" fn rust_send_physical_key_event(
    usb_hid_code: i32,
    action: i32,
    modifier_mask: i32,
) -> i32 {
    let mode = INPUT_KEYBOARD_MODE.load(Ordering::SeqCst);
    if mode == 2 || (mode == 0 && PEER_IS_ONE_KVM.load(Ordering::SeqCst)) {
        let Some(event) = input_compat::legacy_physical_key(usb_hid_code as u32, action, modifier_mask) else {
            return -3;
        };
        let mut msg = PeerMessage::new();
        msg.set_key_event(event);
        return queue_peer_message(msg);
    }
    let peer_platform = CURRENT_PEER_PLATFORM
        .lock()
        .map(|guard| guard.clone())
        .unwrap_or_default();
    let Some(peer_code) = map_usb_hid_to_peer_code(usb_hid_code.max(0) as u32, &peer_platform)
    else {
        emit_event(&format!(
            "keyboard map unsupported key=redacted peer_platform={}",
            if peer_platform.is_empty() {
                "unknown"
            } else {
                peer_platform.as_str()
            }
        ));
        return -3;
    };
    let mut event = KeyEvent {
        down: action == 0,
        press: action == 2,
        mode: KeyboardMode::Map.into(),
        modifiers: modifier_mask_to_controls(modifier_mask),
        ..Default::default()
    };
    event.union = Some(key_event::Union::Chr(peer_code));
    let mut msg = PeerMessage::new();
    msg.set_key_event(event);
    queue_peer_message(msg)
}

fn ctrl_alt_del_event(peer_platform: &str) -> KeyEvent {
    let mut event = KeyEvent {
        mode: KeyboardMode::Legacy.into(),
        ..Default::default()
    };
    if peer_platform.eq_ignore_ascii_case("windows") {
        // Windows secure attention sequence. This must be handled by the
        // installed RustDesk service and cannot be synthesized as three normal
        // key presses from a mobile client.
        event.set_control_key(ControlKey::CtrlAltDel);
        event.down = true;
    } else {
        // RustDesk's official client uses a normal Ctrl+Alt+Delete press for
        // supported non-Windows peers such as Linux.
        event.set_control_key(ControlKey::Delete);
        event.modifiers = modifier_mask_to_controls(1 | 4);
        event.press = true;
    }
    event
}

#[no_mangle]
pub extern "C" fn rust_send_ctrl_alt_del() -> i32 {
    let peer_platform = CURRENT_PEER_PLATFORM
        .lock()
        .map(|guard| guard.clone())
        .unwrap_or_default();
    let mut msg = PeerMessage::new();
    msg.set_key_event(ctrl_alt_del_event(&peer_platform));
    queue_peer_message(msg)
}

#[no_mangle]
pub extern "C" fn rust_can_send_ctrl_alt_del() -> i32 {
    let peer_platform = CURRENT_PEER_PLATFORM
        .lock()
        .map(|guard| guard.to_ascii_lowercase())
        .unwrap_or_default();
    if peer_platform.contains("linux")
        || (peer_platform.contains("windows") && PEER_SAS_ENABLED.load(Ordering::SeqCst))
    {
        1
    } else {
        0
    }
}

fn lookup_usb_hid_code(
    hid: u32,
    letters: &[u32; 26],
    digits: &[u32; 10],
    printable: &[u32; 17],
) -> Option<u32> {
    let code = match hid {
        0x04..=0x1D => letters[(hid - 0x04) as usize],
        0x1E..=0x27 => digits[(hid - 0x1E) as usize],
        0x28..=0x38 => printable[(hid - 0x28) as usize],
        _ => 0,
    };
    (code != 0).then_some(code)
}

fn usb_hid_to_windows_scan_code(hid: u32) -> Option<u32> {
    const LETTERS: [u32; 26] = [
        0x1E, 0x30, 0x2E, 0x20, 0x12, 0x21, 0x22, 0x23, 0x17, 0x24, 0x25, 0x26, 0x32, 0x31, 0x18,
        0x19, 0x10, 0x13, 0x1F, 0x14, 0x16, 0x2F, 0x11, 0x2D, 0x15, 0x2C,
    ];
    const DIGITS: [u32; 10] = [0x02, 0x03, 0x04, 0x05, 0x06, 0x07, 0x08, 0x09, 0x0A, 0x0B];
    const PRINTABLE: [u32; 17] = [
        0x1C, 0x01, 0x0E, 0x0F, 0x39, 0x0C, 0x0D, 0x1A, 0x1B, 0x2B, 0, 0x27, 0x28, 0x29, 0x33,
        0x34, 0x35,
    ];
    lookup_usb_hid_code(hid, &LETTERS, &DIGITS, &PRINTABLE)
}

fn usb_hid_to_linux_xorg_code(hid: u32) -> Option<u32> {
    // RustDesk's Linux Map receiver expects Xorg/XKB keycodes, which are
    // Linux evdev codes plus the X11 offset of eight.
    const LETTERS: [u32; 26] = [
        38, 56, 54, 40, 26, 41, 42, 43, 31, 44, 45, 46, 58, 57, 32, 33, 24, 27, 39, 28, 30, 55, 25,
        53, 29, 52,
    ];
    const DIGITS: [u32; 10] = [10, 11, 12, 13, 14, 15, 16, 17, 18, 19];
    const PRINTABLE: [u32; 17] = [
        36, 9, 22, 23, 65, 20, 21, 34, 35, 51, 0, 47, 48, 49, 59, 60, 61,
    ];
    lookup_usb_hid_code(hid, &LETTERS, &DIGITS, &PRINTABLE)
}

fn usb_hid_to_macos_code(hid: u32) -> Option<u32> {
    const LETTERS: [u32; 26] = [
        0, 11, 8, 2, 14, 3, 5, 4, 34, 38, 40, 37, 46, 45, 31, 35, 12, 15, 1, 17, 32, 9, 13, 7, 16,
        6,
    ];
    const DIGITS: [u32; 10] = [18, 19, 20, 21, 23, 22, 26, 28, 25, 29];
    const PRINTABLE: [u32; 17] = [
        36,
        53,
        51,
        48,
        49,
        27,
        24,
        33,
        30,
        42,
        u32::MAX,
        41,
        39,
        50,
        43,
        47,
        44,
    ];
    // macOS virtual keycode 0 is a valid A key, so use a sentinel for the
    // unsupported HID 0x32 slot instead of treating zero as missing.
    let code = match hid {
        0x04..=0x1D => LETTERS[(hid - 0x04) as usize],
        0x1E..=0x27 => DIGITS[(hid - 0x1E) as usize],
        0x28..=0x38 => PRINTABLE[(hid - 0x28) as usize],
        // Carbon virtual keycodes, matching RustDesk's rdev macOS table.
        0x3a..=0x45 => [122, 120, 99, 118, 96, 97, 98, 100, 101, 109, 103, 111][(hid - 0x3a) as usize],
        0x49 => 114, 0x4a => 115, 0x4b => 116, 0x4c => 117,
        0x4d => 119, 0x4e => 121,
        0x4f => 124, 0x50 => 123, 0x51 => 125, 0x52 => 126,
        _ => u32::MAX,
    };
    (code != u32::MAX).then_some(code)
}

fn usb_hid_to_android_code(hid: u32) -> Option<u32> {
    const LETTERS: [u32; 26] = [
        29, 30, 31, 32, 33, 34, 35, 36, 37, 38, 39, 40, 41, 42, 43, 44, 45, 46, 47, 48, 49, 50, 51,
        52, 53, 54,
    ];
    const DIGITS: [u32; 10] = [8, 9, 10, 11, 12, 13, 14, 15, 16, 7];
    const PRINTABLE: [u32; 17] = [
        66, 111, 67, 61, 62, 69, 70, 71, 72, 73, 0, 74, 75, 68, 55, 56, 76,
    ];
    lookup_usb_hid_code(hid, &LETTERS, &DIGITS, &PRINTABLE)
}

fn map_usb_hid_to_peer_code(hid: u32, peer_platform: &str) -> Option<u32> {
    let platform = peer_platform.trim().to_ascii_lowercase();
    if platform.contains("linux") {
        usb_hid_to_linux_xorg_code(hid)
    } else if platform.contains("android") {
        usb_hid_to_android_code(hid)
    } else if platform.contains("mac") || platform.contains("darwin") || platform.contains("osx") {
        usb_hid_to_macos_code(hid)
    } else {
        // Preserve the previous Windows behavior for Windows and for old peers
        // that do not report a platform string.
        usb_hid_to_windows_scan_code(hid)
    }
}

#[no_mangle]
pub extern "C" fn rust_send_text(text: *const c_char) -> i32 {
    if text.is_null() {
        return -1;
    }
    let text = match unsafe { CStr::from_ptr(text) }.to_str() {
        Ok(value) => value,
        Err(_) => return -2,
    };
    if text.is_empty() {
        return 0;
    }
    queue_peer_message(ime_text_message(text))
}

fn ime_text_message(text: &str) -> PeerMessage {
    let mut event = KeyEvent::new();
    event.set_seq(text.to_owned());
    let mut message = PeerMessage::new();
    message.set_key_event(event);
    message
}

// Keep the same upper bound on expanded batches as a regular IME correction.
// Unsupported input (including a mixed Chinese/ASCII candidate) stays one
// intact text commit. Only choose a route before anything has been enqueued.
fn mapped_ime_messages(backspaces: u32, text: &str, platform: &str) -> Option<Vec<PeerMessage>> {
    const MAX_EVENTS: usize = MAX_IME_BACKSPACES as usize;
    let pairs = backspaces as usize + text.len();
    if pairs > MAX_EVENTS / 2 || !text.is_ascii() {
        return None;
    }
    let shift = input_compat::mapped_modifier(16, platform)?;
    let backspace = map_usb_hid_to_peer_code(0x2a, platform)?;
    let mut messages = Vec::with_capacity(pairs * 2);
    for _ in 0..backspaces {
        messages.push(mapped_key_message(backspace, true));
        messages.push(mapped_key_message(backspace, false));
    }
    for byte in text.bytes() {
        let (hid, shifted) = input_compat::soft_key_hid(byte)?;
        let code = map_usb_hid_to_peer_code(hid, platform)?;
        if messages.len() + if shifted { 4 } else { 2 } > MAX_EVENTS {
            return None;
        }
        if shifted { messages.push(mapped_key_message(shift, true)); }
        messages.push(mapped_key_message(code, true));
        messages.push(mapped_key_message(code, false));
        if shifted { messages.push(mapped_key_message(shift, false)); }
    }
    Some(messages)
}

fn build_ime_edit_messages(
    backspaces: u32, text: &str, mode: i32, platform: &str, kvm: bool, map_soft_keys: bool,
) -> Option<Vec<PeerMessage>> {
    if backspaces > MAX_IME_BACKSPACES || text.len() > MAX_IME_TEXT_BYTES ||
        (backspaces == 0 && text.is_empty()) || text.contains(['\n', '\r', '\0']) {
        return None;
    }
    if map_soft_keys && input_compat::supports_soft_map(platform, kvm) {
        if let Some(mapped) = mapped_ime_messages(backspaces, text, platform) {
            return Some(mapped);
        }
    }
    let mut messages = Vec::with_capacity(backspaces as usize + usize::from(!text.is_empty()));
    if backspaces > 0 {
        let mut deletion = PeerMessage::new();
        deletion.set_key_event(input_compat::control_key_event(8, 2, 0, mode, platform, kvm));
        messages.resize(backspaces as usize, deletion);
    }
    if !text.is_empty() {
        messages.push(ime_text_message(text));
    }
    Some(messages)
}

#[no_mangle]
pub extern "C" fn rust_send_ime_edit(
    edit_id: u32, backspaces: u32, text: *const c_char, text_len: usize,
) -> i32 {
    send_ime_edit(edit_id, backspaces, text, text_len, false)
}

#[no_mangle]
pub extern "C" fn rust_send_mapped_ime_edit(
    edit_id: u32, backspaces: u32, text: *const c_char, text_len: usize,
) -> i32 {
    send_ime_edit(edit_id, backspaces, text, text_len, true)
}

fn send_ime_edit(
    edit_id: u32, backspaces: u32, text: *const c_char, text_len: usize, map_soft_keys: bool,
) -> i32 {
    if edit_id == 0 || text.is_null() || text_len > MAX_IME_TEXT_BYTES || backspaces > MAX_IME_BACKSPACES {
        return -3;
    }
    let session_id = SESSION_ID.load(Ordering::SeqCst);
    if !CONNECTION_ACTIVE.load(Ordering::SeqCst) || FILE_ONLY_SESSION.load(Ordering::SeqCst) {
        return -1;
    }
    let Ok(text) = std::str::from_utf8(unsafe { std::slice::from_raw_parts(text.cast::<u8>(), text_len) }) else {
        return -3;
    };
    let platform = CURRENT_PEER_PLATFORM.lock().map(|p| p.clone()).unwrap_or_default();
    let Some(messages) = build_ime_edit_messages(backspaces, text, INPUT_KEYBOARD_MODE.load(Ordering::SeqCst),
        &platform, PEER_IS_ONE_KVM.load(Ordering::SeqCst), map_soft_keys) else {
        return -3;
    };
    let Ok(sender) = peer_sender_for_session(session_id) else { return -2; };
    // One channel command: a rejected enqueue cannot leave deletion events
    // behind. This is not a transaction on the remote application.
    sender.send(QueuedPeerCommand::ImeEdit { session_id, edit_id, messages })
        .map(|_| 0).unwrap_or(-2)
}

#[no_mangle]
pub extern "C" fn rust_send_clipboard_text(text: *const c_char) -> i32 {
    if FILE_ONLY_SESSION.load(Ordering::SeqCst) { return -3; }
    if text.is_null() {
        return -1;
    }
    let text = match unsafe { CStr::from_ptr(text) }.to_str() {
        Ok(value) => value,
        Err(_) => return -2,
    };
    let session = SESSION_ID.load(Ordering::SeqCst);
    let Some(revision) = clipboard_permission_revision(session) else { return -3; };
    enqueue_clipboard_text(text, |msg| {
        // Compression may outlive the session or a permission change.
        if !CONNECTION_ACTIVE.load(Ordering::SeqCst) ||
            clipboard_permission_revision(session) != Some(revision) {
            return -3;
        }
        let Ok(sender) = peer_sender_for_session(session) else { return -2; };
        let Ok(mut delivery) = CLIPBOARD_DELIVERY.lock() else { return -2; };
        let ticket = delivery.begin(session, revision);
        if sender.send(QueuedPeerCommand::ClipboardText {
            session_id: session, revision, ticket, message: msg,
        }).is_err() {
            delivery.invalidate();
            return -2;
        }
        ticket
    })
}

#[no_mangle]
pub extern "C" fn rust_clipboard_send_age_ms(ticket: i32) -> i32 {
    if !CONNECTION_ACTIVE.load(Ordering::SeqCst) { return -2; }
    let session = SESSION_ID.load(Ordering::SeqCst);
    let Some(revision) = clipboard_permission_revision(session) else { return -2; };
    CLIPBOARD_DELIVERY.lock().map_or(-2, |delivery|
        delivery.age_ms(ticket, session, revision, Instant::now()))
}

// Do not deduplicate clipboard values here. The same value can be copied again
// after the other peer changes its clipboard, or after an enqueue failure.
fn enqueue_clipboard_text<F>(text: &str, enqueue: F) -> i32
where
    F: FnOnce(PeerMessage) -> i32,
{
    if text.is_empty() {
        return 0;
    }
    let compressed = hbb_common::compress::compress(text.as_bytes());
    let compress = compressed.len() < text.as_bytes().len();
    let content = if compress {
        compressed
    } else {
        text.as_bytes().to_vec()
    };
    let clipboard = Clipboard {
        compress,
        content: content.into(),
        format: ClipboardFormat::Text.into(),
        ..Default::default()
    };
    let mut msg = PeerMessage::new();
    msg.set_clipboard(clipboard);
    let result = enqueue(msg);
    if result >= 0 {
        emit_event("local clipboard text queued");
    }
    result
}

fn queue_mouse_mask(mask: i32) -> i32 {
    let mut msg = PeerMessage::new();
    msg.set_mouse_event(MouseEvent {
        mask,
        ..Default::default()
    });
    queue_peer_message(msg)
}

fn mapped_key_message(scan_code: u32, down: bool) -> PeerMessage {
    let mut event = KeyEvent {
        down,
        mode: KeyboardMode::Map.into(),
        ..Default::default()
    };
    event.union = Some(key_event::Union::Chr(scan_code));
    let mut msg = PeerMessage::new();
    msg.set_key_event(event);
    msg
}

fn queue_mapped_key(scan_code: u32, down: bool) -> i32 {
    queue_peer_message(mapped_key_message(scan_code, down))
}

fn version_at_least(version: &str, required: [u32; 3]) -> bool {
    if version.trim().is_empty() {
        return true;
    }
    let mut parsed = [0_u32; 3];
    for (index, part) in version.split('.').take(3).enumerate() {
        let digits: String = part.chars().take_while(|ch| ch.is_ascii_digit()).collect();
        parsed[index] = digits.parse::<u32>().unwrap_or(0);
    }
    parsed >= required
}

/// Sends the Android controlled-side actions used by the official RustDesk
/// client. Android's accessibility service maps the back mouse button to Back,
/// a short middle-button click to Home, and a held middle-button click to
/// Recents. Volume and power use Flutter's USB HID usages in map mode.
#[no_mangle]
pub extern "C" fn rust_send_mobile_action(action: i32) -> i32 {
    if !CONNECTION_ACTIVE.load(Ordering::SeqCst) {
        return -1;
    }
    if !PEER_IS_ANDROID.load(Ordering::SeqCst) {
        return -2;
    }

    const BACK_UP: i32 = (8 << 3) | 2;
    const RIGHT_UP: i32 = (2 << 3) | 2;
    const MIDDLE_DOWN: i32 = (4 << 3) | 1;
    const MIDDLE_UP: i32 = (4 << 3) | 2;
    const HID_POWER: u32 = 0x66;
    const HID_VOLUME_UP: u32 = 0x80;
    const HID_VOLUME_DOWN: u32 = 0x81;

    let result = match action {
        0 => {
            let peer_version = CURRENT_PEER_VERSION
                .lock()
                .map(|guard| guard.clone())
                .unwrap_or_default();
            // RustDesk before 1.3.8 used right-button release for Android Back.
            queue_mouse_mask(if version_at_least(&peer_version, [1, 3, 8]) {
                BACK_UP
            } else {
                RIGHT_UP
            })
        }
        1 => {
            let down_result = queue_mouse_mask(MIDDLE_DOWN);
            if down_result == 0 {
                queue_mouse_mask(MIDDLE_UP)
            } else {
                down_result
            }
        }
        2 => {
            let down_result = queue_mouse_mask(MIDDLE_DOWN);
            if down_result == 0 {
                let session_id = SESSION_ID.load(Ordering::SeqCst);
                runtime().spawn(async move {
                    tokio::time::sleep(Duration::from_millis(500)).await;
                    if SESSION_ID.load(Ordering::SeqCst) == session_id
                        && CONNECTION_ACTIVE.load(Ordering::SeqCst)
                    {
                        let _ = queue_mouse_mask(MIDDLE_UP);
                    }
                });
            }
            down_result
        }
        3 | 4 | 5 => {
            let scan_code = match action {
                3 => HID_VOLUME_UP,
                4 => HID_VOLUME_DOWN,
                _ => HID_POWER,
            };
            let down_result = queue_mapped_key(scan_code, true);
            if down_result == 0 {
                let session_id = SESSION_ID.load(Ordering::SeqCst);
                runtime().spawn(async move {
                    tokio::time::sleep(Duration::from_millis(100)).await;
                    if SESSION_ID.load(Ordering::SeqCst) == session_id
                        && CONNECTION_ACTIVE.load(Ordering::SeqCst)
                    {
                        let _ = queue_mapped_key(scan_code, false);
                    }
                });
            }
            down_result
        }
        _ => -3,
    };
    emit_event(&format!("mobile action: action={action} result={result}"));
    result
}

#[no_mangle]
pub extern "C" fn rust_is_peer_android() -> i32 {
    if CONNECTION_ACTIVE.load(Ordering::SeqCst) && PEER_IS_ANDROID.load(Ordering::SeqCst) {
        1
    } else {
        0
    }
}

#[no_mangle]
pub extern "C" fn rust_get_2fa_trust_mode() -> i32 {
    let current = TRUSTED_SESSION.lock().unwrap_or_else(|e| e.into_inner());
    let Some(state) = current.as_ref() else { return 0; };
    let Ok(session) = state.lock() else { return 0; };
    if session.session_id != SESSION_ID.load(Ordering::SeqCst) { return 0; }
    match session.mode { trusted_device::TrustMode::Disabled => 0,
        trusted_device::TrustMode::Legacy => 1, trusted_device::TrustMode::V2 => 2 }
}

#[no_mangle]
pub extern "C" fn rust_submit_peer_password(password: *const c_char) -> i32 {
    let Some(password) = cstr_to_string(password) else { return -1; };
    if password.is_empty() || password.len() > 1024 { return -1; }
    // The same lock as the 2FA path serializes dispatch with session replacement.
    let Ok(active) = TRUSTED_SESSION.lock() else { return -3; };
    let Some(trust) = active.as_ref() else { return -3; };
    let id = SESSION_ID.load(Ordering::SeqCst);
    if !CONNECTION_ACTIVE.load(Ordering::SeqCst) { return -3; }
    let Some(hash) = PEER_PASSWORD_GATE.lock().ok().and_then(|mut gate| gate.take(id)) else { return -3; };
    let response = login_challenge_response(password.as_bytes(), false, &hash);
    let message = if FILE_ONLY_SESSION.load(Ordering::SeqCst) {
        CURRENT_CONNECTION_CONFIG.lock().ok().and_then(|config|
            build_file_login(id, trust, config.as_ref()?, response).ok())
    } else {
        build_peer_login(id, trust, response)
    };
    let Ok(mut gate) = PEER_PASSWORD_GATE.lock() else { return -3; };
    if !gate.stage(id, password) { return -3; }
    if !message.is_some_and(|msg| enqueue_peer_message_for_session(id, msg).is_ok()) {
        gate.prompt(id, peer_password::Prompt::Required);
        return -4;
    }
    drop(gate);
    drop(active);
    emit_event("peer-login: password_retry_queued");
    0
}

#[no_mangle]
pub extern "C" fn rust_take_trusted_device_notice() -> i32 {
    let current = TRUSTED_SESSION.lock().unwrap_or_else(|e| e.into_inner());
    let Some(state) = current.as_ref() else { return 0; };
    let Ok(mut session) = state.lock() else { return 0; };
    if session.session_id != SESSION_ID.load(Ordering::SeqCst) { return 0; }
    std::mem::replace(&mut session.notice, 0)
}

#[no_mangle]
pub extern "C" fn rust_send_2fa(code: *const c_char, client_hwid: *const c_char, trust_requested: i32) -> i32 {
    let Some(code) = cstr_to_string(code) else {
        return -1;
    };
    if code.len() != 6 || !code.bytes().all(|byte| byte.is_ascii_digit()) {
        return -2;
    }
    let current = TRUSTED_SESSION.lock().unwrap_or_else(|e| e.into_inner());
    let Some(state) = current.as_ref() else { return -3; };
    let Ok(mut session) = state.lock() else { return -3; };
    let session_id = session.session_id;
    if session_id != SESSION_ID.load(Ordering::SeqCst) || !CONNECTION_ACTIVE.load(Ordering::SeqCst) || !session.awaiting_2fa { return -3; }
    let legacy = session.mode == trusted_device::TrustMode::Legacy;
    let trust = trust_requested != 0 && session.mode != trusted_device::TrustMode::Disabled;
    let hwid = if legacy && trust { cstr_to_string(client_hwid).unwrap_or_default().into_bytes() } else { Vec::new() };
    let mut msg = PeerMessage::new();
    msg.set_auth_2fa(Auth2FA {
        code,
        hwid: hwid.clone().into(),
        trust_this_device: trust && session.mode == trusted_device::TrustMode::V2,
        ..Default::default()
    });
    if enqueue_peer_message_for_session(session_id, msg).is_err() { return -4; }
    session.mark_submitted(trust);
    if legacy {
        if let Ok(mut guard) = CURRENT_CLIENT_HWID.lock() { *guard = hwid.clone(); }
        if let Ok(mut guard) = CURRENT_CONNECTION_CONFIG.lock() {
            if let Some(config) = guard.as_mut() { config.client_hwid = hwid; }
        }
    }
    drop(session);
    drop(current);
    emit_event("trusted-device phase=2fa outcome=queued");
    0
}

#[no_mangle]
pub extern "C" fn rust_request_remote_directory(path: *const c_char) -> i32 {
    if observer::active() { return -1; }
    let Some(mut path) = cstr_to_string(path) else {
        return -1;
    };
    if path.is_empty() {
        path = "/".to_string();
    }
    if path.len() > 4096 || path.bytes().any(|byte| byte == 0) {
        return -2;
    }
    if let Ok(mut result) = REMOTE_DIRECTORY_RESULT.lock() {
        result.clear();
    }
    let mut action = FileAction::new();
    action.set_read_dir(ReadDir {
        path,
        include_hidden: false,
        ..Default::default()
    });
    let mut msg = PeerMessage::new();
    msg.set_file_action(action);
    let Some(sender) = ensure_file_session() else {
        return -3;
    };
    let session_id = SESSION_ID.load(Ordering::SeqCst);
    sender
        .send(QueuedPeerCommand::Message {
            session_id,
            message: msg,
            voice_timestamp: 0,
        })
        .map(|_| 0)
        .unwrap_or(-4)
}

// File operations use their own id/result, never the transfer progress channel.
static FILE_OPERATION_ID: AtomicI32 = AtomicI32::new(0);
static FILE_OPERATION_RESULT: Mutex<String> = Mutex::new(String::new());
static CANCELLED_FILE_OPERATIONS: Mutex<Vec<i32>> = Mutex::new(Vec::new());

fn safe_remote_operation_path(path: &str) -> bool {
    let trimmed = path.trim_end_matches(['/', '\\']);
    !trimmed.is_empty() && path.len() <= 4096 && !trimmed.ends_with(':') &&
        !path.chars().any(|c| c.is_control()) &&
        !path.split(['/', '\\']).any(|part| part == "." || part == "..")
}

#[no_mangle]
pub extern "C" fn rust_remote_file_operation(kind: i32, path: *const c_char, name: *const c_char) -> i32 {
    if observer::active() { return -1; }
    use hbb_common::message_proto::{FileDirCreate, FileRemoveDir, FileRemoveFile, FileRename};
    let Some(path) = cstr_to_string(path) else { return -1; };
    let name = cstr_to_string(name).unwrap_or_default();
    if !safe_remote_operation_path(&path) {
        return -2;
    }
    if kind == 1 && (name.is_empty() || name == "." || name == ".." || name.len() > 255 || name.contains(['/', '\\', '\0'])) { return -2; }
    let Some(sender) = ensure_file_session() else { return -3; };
    let id = next_file_job_id();
    if FILE_OPERATION_ID.compare_exchange(0, id, Ordering::SeqCst, Ordering::SeqCst).is_err() { return -4; }
    if let Ok(mut result) = FILE_OPERATION_RESULT.lock() { result.clear(); }
    let mut action = FileAction::new();
    match kind {
        0 => action.set_create(FileDirCreate { id, path, ..Default::default() }),
        1 => action.set_rename(FileRename { id, path, new_name: name, ..Default::default() }),
        2 => action.set_remove_file(FileRemoveFile { id, path, ..Default::default() }),
        3 => action.set_remove_dir(FileRemoveDir { id, path, recursive: true, ..Default::default() }),
        _ => { FILE_OPERATION_ID.store(0, Ordering::SeqCst); return -2; }
    }
    let mut msg = PeerMessage::new(); msg.set_file_action(action);
    if sender.send(QueuedPeerCommand::Message { session_id: SESSION_ID.load(Ordering::SeqCst), message: msg, voice_timestamp: 0 }).is_err() {
        FILE_OPERATION_ID.store(0, Ordering::SeqCst); return -5;
    }
    emit_event(&format!("file-operation queued kind={kind} id={id}"));
    id
}

#[no_mangle]
pub extern "C" fn rust_take_file_operation_result() -> *mut c_char {
    let result = FILE_OPERATION_RESULT.lock().map(|mut value| std::mem::take(&mut *value)).unwrap_or_default();
    CString::new(result).unwrap_or_default().into_raw()
}

#[no_mangle]
pub extern "C" fn rust_cancel_file_operation() {
    let id = FILE_OPERATION_ID.swap(0, Ordering::SeqCst);
    if id > 0 {
        if let Ok(mut ids) = CANCELLED_FILE_OPERATIONS.lock() {
            if ids.len() >= 64 { ids.remove(0); }
            ids.push(id);
        }
    }
    if let Ok(mut result) = FILE_OPERATION_RESULT.lock() { result.clear(); }
}

fn consume_file_operation_result(response: &hbb_common::message_proto::FileResponse) -> bool {
    let (id, ok) = match &response.union {
        Some(file_response::Union::Done(done)) => (done.id, true),
        Some(file_response::Union::Error(error)) => (error.id, false),
        _ => return false,
    };
    if id <= 0 { return false; }
    if CANCELLED_FILE_OPERATIONS.lock().map(|ids| ids.contains(&id)).unwrap_or(false) { return true; }
    if FILE_OPERATION_ID.compare_exchange(id, 0, Ordering::SeqCst, Ordering::SeqCst).is_err() { return false; }
    if let Ok(mut result) = FILE_OPERATION_RESULT.lock() { *result = serde_json::json!({"id": id, "ok": ok}).to_string(); }
    emit_event(&format!("file-operation completed id={id} ok={ok}"));
    true
}

#[no_mangle]
pub extern "C" fn rust_take_remote_directory_result() -> *mut c_char {
    let value = REMOTE_DIRECTORY_RESULT
        .lock()
        .map(|mut result| std::mem::take(&mut *result))
        .unwrap_or_default();
    CString::new(value)
        .unwrap_or_else(|_| CString::new("").unwrap())
        .into_raw()
}

#[no_mangle]
pub extern "C" fn rust_start_file_upload(
    local_path: *const c_char,
    file_name: *const c_char,
    remote_directory: *const c_char,
) -> i32 {
    if observer::active() { return -1; }
    let Some(local_path) = cstr_to_string(local_path) else {
        return -1;
    };
    let Some(file_name) = cstr_to_string(file_name) else {
        return -1;
    };
    let Some(remote_directory) = cstr_to_string(remote_directory) else {
        return -1;
    };
    if file_name.is_empty()
        || file_name.len() > 255
        || file_name.contains(['/', '\\', '\0'])
        || remote_directory.is_empty()
        || remote_directory.len() > 4096
    {
        return -2;
    }
    let Ok(metadata) = std::fs::metadata(&local_path) else {
        return -3;
    };
    if !metadata.is_file() && !metadata.is_dir() {
        return -4;
    }

    let separator = if remote_directory.contains('\\') || remote_directory.ends_with(':') {
        '\\'
    } else {
        '/'
    };
    let remote_path = if remote_directory.ends_with(['/', '\\']) {
        format!("{remote_directory}{file_name}")
    } else {
        format!("{remote_directory}{separator}{file_name}")
    };
    let id = next_file_job_id();
    let mut job = match TransferJob::new_read(
        id,
        JobType::Generic,
        remote_path.clone(),
        DataSource::FilePath(PathBuf::from(local_path)),
        0,
        true,
        false,
        true,
    ) {
        Ok(job) => job,
        Err(_) => return -5,
    };
    job.set_overwrite_strategy(Some(true));
    let receive = fs::new_receive(id, remote_path, 0, job.files().clone(), job.total_size());
    let session_id = SESSION_ID.load(Ordering::SeqCst);
    let Some(sender) = ensure_file_session() else {
        return -6;
    };
    set_file_transfer_status("starting", 0, job.total_size(), "");
    sender
        .send(QueuedPeerCommand::StartUpload {
            session_id,
            job,
            receive,
        })
        .map(|_| 0)
        .unwrap_or(-7)
}

#[no_mangle]
pub extern "C" fn rust_start_file_download_batch(
    requests_json: *const c_char,
    local_root: *const c_char,
) -> i32 {
    if observer::active() { return -1; }
    let Some(requests_json) = cstr_to_string(requests_json) else {
        return -1;
    };
    let Some(local_root) = cstr_to_string(local_root) else {
        return -1;
    };
    if local_root.is_empty() || local_root.len() > 4096 || local_root.bytes().any(|byte| byte == 0)
    {
        return -2;
    }
    let Ok(requests) = serde_json::from_str::<Vec<FileDownloadRequest>>(&requests_json) else {
        return -3;
    };
    if requests.is_empty() || requests.len() > 100 {
        return -4;
    }
    if std::fs::create_dir_all(&local_root).is_err() {
        return -5;
    }

    let mut commands = Vec::with_capacity(requests.len());
    for request in requests {
        if request.remote_path.is_empty()
            || request.remote_path.len() > 4096
            || request.remote_path.bytes().any(|byte| byte == 0)
            || request.local_name.is_empty()
            || request.local_name.len() > 255
            || request.local_name == "."
            || request.local_name == ".."
            || request.local_name.contains(['/', '\\', '\0'])
        {
            return -6;
        }
        let local_path = PathBuf::from(&local_root).join(&request.local_name);
        if request.is_directory && std::fs::create_dir_all(&local_path).is_err() {
            return -7;
        }
        let id = next_file_job_id();
        let mut job = TransferJob::new_write(
            id,
            JobType::Generic,
            request.remote_path.clone(),
            DataSource::FilePath(local_path),
            0,
            false,
            true,
            true,
        );
        job.set_overwrite_strategy(Some(true));
        let send = fs::new_send(id, JobType::Generic, request.remote_path, 0, false);
        commands.push(DownloadJobCommand { job, send });
    }

    let Some(sender) = ensure_file_session() else {
        return -8;
    };
    let session_id = SESSION_ID.load(Ordering::SeqCst);
    set_file_transfer_status_detail("download", "starting", 0, 0, "", 0, commands.len());
    sender
        .send(QueuedPeerCommand::StartDownload {
            session_id,
            jobs: commands,
        })
        .map(|_| 0)
        .unwrap_or(-9)
}

fn next_file_job_id() -> i32 {
    let id = NEXT_FILE_JOB_ID.fetch_add(1, Ordering::SeqCst);
    if id >= i32::MAX - 1_000 {
        NEXT_FILE_JOB_ID.store(10_000, Ordering::SeqCst);
    }
    id.max(1)
}

#[no_mangle]
pub extern "C" fn rust_get_file_transfer_status() -> *mut c_char {
    let value = FILE_TRANSFER_STATUS
        .lock()
        .map(|status| status.clone())
        .unwrap_or_default();
    CString::new(value)
        .unwrap_or_else(|_| CString::new("").unwrap())
        .into_raw()
}

#[no_mangle]
pub extern "C" fn rust_cancel_file_transfer() -> i32 {
    let Some(sender) = FILE_MESSAGE_SENDER
        .lock()
        .ok()
        .and_then(|guard| guard.clone())
    else {
        return -1;
    };
    let session_id = SESSION_ID.load(Ordering::SeqCst);
    sender
        .send(QueuedPeerCommand::CancelTransfer { session_id })
        .map(|_| 0)
        .unwrap_or(-2)
}

fn ensure_file_session() -> Option<Sender<QueuedPeerCommand>> {
    if observer::active() { return None; }
    if !CONNECTION_ACTIVE.load(Ordering::SeqCst) {
        return None;
    }
    if let Some(sender) = FILE_MESSAGE_SENDER
        .lock()
        .ok()
        .and_then(|guard| guard.clone())
    {
        return Some(sender);
    }
    let config = CURRENT_CONNECTION_CONFIG.lock().ok()?.clone()?;
    let session_id = SESSION_ID.load(Ordering::SeqCst);
    let (sender, receiver) = mpsc::channel::<QueuedPeerCommand>();
    if let Ok(mut current) = FILE_MESSAGE_SENDER.lock() {
        *current = Some(sender.clone());
    } else {
        return None;
    }
    thread::spawn(move || {
        runtime().block_on(run_file_session(session_id, config, receiver));
        if SESSION_ID.load(Ordering::SeqCst) == session_id {
            if let Ok(mut current) = FILE_MESSAGE_SENDER.lock() {
                *current = None;
            }
        }
    });
    Some(sender)
}

async fn run_file_session(
    session_id: u64,
    config: ConnectionConfig,
    receiver: mpsc::Receiver<QueuedPeerCommand>,
) {
    let _transfer_guard = FileSessionTransferGuard(session_id);
    emit_event("file-session:connecting");
    let connection = await_connection_attempt(
        session_id,
        &SESSION_ID,
        CONNECTION_DEADLINE,
        connect_file_stream_with_scope(&config),
    )
    .await;
    let result = match connection {
        Err(ConnectionAttemptError::Cancelled) => return,
        Err(ConnectionAttemptError::Deadline) => {
            Err("file connection deadline exceeded".to_string())
        }
        Ok(result) => result,
    };
    if SESSION_ID.load(Ordering::SeqCst) != session_id {
        return;
    }
    let (mut stream, verified) = match result {
        Ok(value) => value,
        Err(error) => {
            emit_event("file-session:connect-failed");
            let error = match error.as_str() {
                MISSING_PEER_SIGNATURE => {
                    if FILE_ONLY_SESSION.load(Ordering::SeqCst) {
                        emit_event("file-only session security_signature_missing");
                    }
                    "文件连接缺少远端身份签名，未建立未加密连接".to_string()
                }
                "invalid server key" | "server key mismatch" => {
                    if FILE_ONLY_SESSION.load(Ordering::SeqCst) {
                        emit_event("file-only session security_key_invalid");
                    }
                    "文件连接无法验证服务器密钥".to_string()
                }
                _ => error,
            };
            set_remote_directory_result(RemoteDirectoryResult {
                path: String::new(),
                entries: Vec::new(),
                error,
            });
            return;
        }
    };
    let trust = prepare_trusted_session(session_id, verified.trust).await;
    if FILE_ONLY_SESSION.load(Ordering::SeqCst) {
        if let Ok(mut gate) = PEER_PASSWORD_GATE.lock() { gate.set_identity(session_id, verified.route); }
    }
    if SESSION_ID.load(Ordering::SeqCst) != session_id { return; }
    if FILE_ONLY_SESSION.load(Ordering::SeqCst) && !install_trusted_session(session_id, &trust) { return; }
    stream.set_send_timeout(5000);
    let mut authenticated = false;
    let mut pending = Vec::new();
    let mut read_jobs: Vec<TransferJob> = Vec::new();
    let mut write_jobs: Vec<TransferJob> = Vec::new();
    let mut download_state = DownloadBatchState::default();
    let mut upload_state: Option<UploadTransferState> = None;
    let login_started = Instant::now();
    loop {
        if SESSION_ID.load(Ordering::SeqCst) != session_id {
            return;
        }
        while let Ok(command) = receiver.try_recv() {
            let authentication = matches!(&command, QueuedPeerCommand::Message { message, .. }
                if matches!(message.union, Some(message::Union::Auth2fa(_)) | Some(message::Union::LoginRequest(_))));
            if authenticated || authentication {
                if !send_file_command(
                    command,
                    session_id,
                    &mut stream,
                    &mut read_jobs,
                    &mut write_jobs,
                    &mut download_state,
                    &mut upload_state,
                )
                .await
                {
                    return;
                }
            } else {
                pending.push(command);
            }
        }
        if authenticated {
            drive_file_upload(&mut read_jobs, &mut upload_state, &mut stream).await;
            check_file_transfer_timeout(&mut read_jobs, &mut write_jobs,
                &mut upload_state, &mut download_state, &mut stream, Instant::now()).await;
        }
        if !authenticated && login_started.elapsed().as_secs() > 120 {
            emit_event("file-session:login-timeout");
            set_remote_directory_result(RemoteDirectoryResult { path: String::new(), entries: Vec::new(), error: "文件传输登录超时".into() });
            return;
        }
        match tokio::time::timeout(Duration::from_millis(20), stream.next()).await {
            Ok(Some(Ok(bytes))) => {
                let Ok(message) = PeerMessage::parse_from_bytes(&bytes) else {
                    continue;
                };
                match message.union {
                    Some(message::Union::Hash(hash)) => {
                        if FILE_ONLY_SESSION.load(Ordering::SeqCst) &&
                            !record_peer_password_challenge(session_id, &hash) { continue; }
                        let mut login_config = config.clone();
                        if login_config.password.is_empty() {
                            if let Some(value) = verified_route_password(session_id, verified.route).await {
                                login_config.password = String::from_utf8(value).unwrap_or_default();
                            }
                        }
                        if SESSION_ID.load(Ordering::SeqCst) != session_id { return; }
                        if let Err(error) = send_file_login(session_id, &trust, hash, &login_config, &mut stream).await {
                            emit_event("file-session:login-send-failed");
                            set_remote_directory_result(RemoteDirectoryResult {
                                path: String::new(),
                                entries: Vec::new(),
                                error: error.to_string(),
                            });
                            return;
                        }
                    }
                    Some(message::Union::LoginResponse(response)) => {
                        let trust_enabled = match response.union.as_ref() {
                            Some(login_response::Union::Error(error)) if error == "2FA Required" || error == "Wrong 2FA Code" => trusted_challenge(&trust, &response),
                            Some(login_response::Union::PeerInfo(_)) => { finish_trusted_session(&trust, &response, FILE_ONLY_SESSION.load(Ordering::SeqCst)); false },
                            _ => false,
                        };
                        match response.union {
                        Some(login_response::Union::Error(error)) => {
                            if FILE_ONLY_SESSION.load(Ordering::SeqCst) {
                                if !authenticated && handle_peer_password_prompt(session_id, &error) { continue; }
                                if error == "2FA Required" || error == "Wrong 2FA Code" {
                                    close_peer_password_prompt(session_id);
                                    emit_event(&format!("login response: 2fa-required enable_trusted_devices={}", if trust_enabled { 1 } else { 0 }));
                                    if error == "Wrong 2FA Code" { emit_event("login response: 2fa-wrong"); }
                                    continue;
                                }
                                finish_peer_password_challenge(session_id);
                                emit_event(&format!("login response: error={error}"));
                            }
                            set_remote_directory_result(RemoteDirectoryResult {
                                path: String::new(),
                                entries: Vec::new(),
                                error,
                            });
                            emit_event("file-session:login-rejected");
                            return;
                        }
                        Some(login_response::Union::PeerInfo(_)) => {
                            if FILE_ONLY_SESSION.load(Ordering::SeqCst) { accept_peer_password_challenge(session_id); }
                            authenticated = true;
                            emit_event("file-session:authenticated");
                            if FILE_ONLY_SESSION.load(Ordering::SeqCst) { emit_event("file-only session ready"); }
                            for command in pending.drain(..) {
                                if is_root_directory_command(&command) {
                                    continue;
                                }
                                if !send_file_command(
                                    command,
                                    session_id,
                                    &mut stream,
                                    &mut read_jobs,
                                    &mut write_jobs,
                                    &mut download_state,
                                    &mut upload_state,
                                )
                                .await
                                {
                                    return;
                                }
                            }
                        }
                        _ => { emit_event("file-session:login-response-invalid"); return; }
                    } },
                    Some(message::Union::FileResponse(response)) => {
                        handle_file_session_response(
                            response,
                            &mut read_jobs,
                            &mut write_jobs,
                            &mut download_state,
                            &mut upload_state,
                            &mut stream,
                        )
                        .await;
                    }
                    Some(message::Union::FileAction(action)) => {
                        if let Some(file_action::Union::SendConfirm(confirm)) = action.union {
                            handle_file_send_confirm(confirm, &mut read_jobs, &mut upload_state).await;
                        }
                    }
                    Some(message::Union::TestDelay(delay)) => { send_test_delay_response(delay, &mut stream, false).await; }
                    _ => {}
                }
            }
            Ok(Some(Err(_error))) => {
                emit_event("file-session:transport-failed");
                return;
            }
            Ok(None) => { emit_event("file-session:transport-closed"); return; }
            Err(_) => {}
        }
    }
}

fn file_cancel_message(id: i32) -> PeerMessage {
    let mut action = FileAction::new();
    action.set_cancel(FileTransferCancel { id, ..Default::default() });
    let mut message = PeerMessage::new();
    message.set_file_action(action);
    message
}

async fn handle_file_send_confirm(confirm: FileTransferSendConfirmRequest,
    read_jobs: &mut [TransferJob], upload_state: &mut Option<UploadTransferState>) {
    if let Some(job) = fs::get_job(confirm.id, read_jobs) {
        job.confirm(&confirm).await;
        if let Some(state) = upload_state.as_mut().filter(|state| state.id == confirm.id) {
            state.watchdog.restart(Instant::now());
        }
        emit_event(&format!("file-session:upload-confirmed job={} file={}", confirm.id, confirm.file_num));
    }
}

async fn drive_file_upload(
    read_jobs: &mut Vec<TransferJob>,
    upload_state: &mut Option<UploadTransferState>,
    stream: &mut Stream,
) {
    let Some(state) = upload_state.as_mut() else { return; };
    if state.waiting_confirmation || read_jobs.is_empty() { return; }
    if let Err(error) = fs::handle_read_jobs(read_jobs, stream).await {
        set_file_transfer_status("failed", state.transferred, state.total, &error.to_string());
        emit_event(&format!("file-session:upload-failed job={} reason=send bytes={} total={}",
            state.id, state.transferred, state.total));
        read_jobs.clear();
        *upload_state = None;
    } else if let Some(job) = fs::get_job_immutable(state.id, read_jobs) {
        state.transferred = job.finished_size();
        state.watchdog.progress(state.transferred, Instant::now());
        set_file_transfer_status("transferring", state.transferred, state.total, "");
    } else {
        // Sending our Done is not proof of a successful remote write. Keep the
        // job identity/counters after the vendor sender removes its read job.
        if state.transferred != state.total {
            set_file_transfer_status("failed", state.transferred, state.total,
                "本地文件在传输过程中发生变化，请重新选择文件");
            emit_event(&format!("file-session:upload-failed job={} reason=size_mismatch bytes={} total={}",
                state.id, state.transferred, state.total));
            let _ = stream.send(&file_cancel_message(state.id)).await;
            *upload_state = None;
            return;
        }
        state.data_sent(Instant::now());
        set_file_transfer_status("waiting_confirmation", state.transferred, state.total, "");
        emit_event(&format!("file-session:upload-waiting-confirmation job={} bytes={} total={}",
            state.id, state.transferred, state.total));
    }
}

async fn check_file_transfer_timeout(
    read_jobs: &mut Vec<TransferJob>,
    write_jobs: &mut Vec<TransferJob>,
    upload_state: &mut Option<UploadTransferState>,
    download_state: &mut DownloadBatchState,
    stream: &mut Stream,
    now: Instant,
) {
    if let Some(state) = upload_state.as_mut() {
        if state.expired(now) {
            let reason = if state.waiting_confirmation { "confirmation_timeout" } else { "data_timeout" };
            let error = if state.waiting_confirmation {
                "等待远端确认超时，文件可能已送达，请检查远端后重试"
            } else { "文件传输长时间没有进展，请检查连接后重试" };
            set_file_transfer_status("failed", state.transferred, state.total, error);
            emit_event(&format!("file-session:upload-failed job={} reason={} bytes={} total={} idle_ms={}",
                state.id, reason, state.transferred, state.total, state.watchdog.idle(now).as_millis()));
            let _ = stream.send(&file_cancel_message(state.id)).await;
            read_jobs.clear();
            *upload_state = None;
        } else if state.watchdog.should_report(now) {
            emit_event(&format!("file-session:upload-progress job={} waiting_confirmation={} bytes={} total={} idle_ms={}",
                state.id, state.waiting_confirmation, state.transferred, state.total, state.watchdog.idle(now).as_millis()));
        }
    }
    if !download_state.active { return; }
    let transferred = download_state.completed_bytes.saturating_add(write_jobs.iter().map(TransferJob::finished_size).sum::<u64>());
    let watchdog = download_state.watchdog.get_or_insert_with(|| TransferWatchdog::new(now));
    watchdog.progress(transferred, now);
    if watchdog.idle(now) >= TRANSFER_IDLE_TIMEOUT {
        let idle_ms = watchdog.idle(now).as_millis();
        set_download_transfer_status("failed", write_jobs, download_state,
            "文件传输长时间没有进展，请检查连接后重试");
        emit_event(&format!("file-session:download-failed reason=data_timeout bytes={} items={} idle_ms={}",
            transferred, download_state.completed_jobs, idle_ms));
        for job in write_jobs.iter() {
            let _ = stream.send(&file_cancel_message(job.id())).await;
            job.remove_download_file();
        }
        write_jobs.clear();
        download_state.active = false;
    } else if watchdog.should_report(now) {
        emit_event(&format!("file-session:download-progress bytes={} items={} idle_ms={}",
            transferred, download_state.completed_jobs, watchdog.idle(now).as_millis()));
    }
}

fn is_root_directory_command(command: &QueuedPeerCommand) -> bool {
    let QueuedPeerCommand::Message { message, .. } = command else {
        return false;
    };
    let Some(message::Union::FileAction(action)) = &message.union else {
        return false;
    };
    matches!(
        &action.union,
        Some(file_action::Union::ReadDir(read_dir)) if read_dir.path == "/"
    )
}

async fn send_file_command(
    command: QueuedPeerCommand,
    session_id: u64,
    stream: &mut Stream,
    read_jobs: &mut Vec<TransferJob>,
    write_jobs: &mut Vec<TransferJob>,
    download_state: &mut DownloadBatchState,
    upload_state: &mut Option<UploadTransferState>,
) -> bool {
    match command {
        QueuedPeerCommand::Message {
            session_id: command_session,
            message,
            ..
        } => {
            if command_session != session_id { return false; }
            if let Some(message::Union::LoginRequest(login)) = &message.union {
                if !can_write_peer_login(session_id) { return true; }
                if stream.send(&message).await.is_err() { return false; }
                peer_login_written(session_id, login);
                true
            } else {
                stream.send(&message).await.is_ok()
            }
        }
        QueuedPeerCommand::ImeEdit { .. } | QueuedPeerCommand::ClipboardText { .. } => false,
        QueuedPeerCommand::StartUpload {
            session_id: command_session,
            job,
            receive,
        } => {
            if command_session != session_id || stream.send(&receive).await.is_err() {
                return false;
            }
            read_jobs.clear();
            write_jobs.clear();
            *download_state = DownloadBatchState::default();
            let total = job.total_size();
            *upload_state = Some(UploadTransferState::new(job.id(), total, Instant::now()));
            emit_event(&format!("file-session:upload-started job={} bytes={} items={}", job.id(), total, job.files().len()));
            read_jobs.push(job);
            set_file_transfer_status("transferring", 0, total, "");
            true
        }
        QueuedPeerCommand::StartDownload {
            session_id: command_session,
            jobs,
        } => {
            if command_session != session_id || jobs.is_empty() {
                return false;
            }
            read_jobs.clear();
            write_jobs.clear();
            *upload_state = None;
            *download_state = DownloadBatchState {
                active: true,
                total_jobs: jobs.len(),
                watchdog: Some(TransferWatchdog::new(Instant::now())),
                ..Default::default()
            };
            for command in jobs {
                if stream.send(&command.send).await.is_err() {
                    set_download_transfer_status(
                        "failed",
                        write_jobs,
                        download_state,
                        "发送下载请求失败",
                    );
                    write_jobs.clear();
                    download_state.active = false;
                    return false;
                }
                write_jobs.push(command.job);
            }
            set_download_transfer_status("transferring", write_jobs, download_state, "");
            emit_event(&format!(
                "file-session:download-started items={}",
                download_state.total_jobs
            ));
            true
        }
        QueuedPeerCommand::CancelTransfer {
            session_id: command_session,
        } => {
            if command_session != session_id {
                return true;
            }
            let is_download = download_state.active || !write_jobs.is_empty();
            let direction = if is_download { "download" } else { "upload" };
            let completed_items = download_state.completed_jobs;
            let total_items = if is_download {
                download_state.total_jobs
            } else {
                1
            };
            let completed_bytes = download_state.completed_bytes;
            let active_finished = write_jobs
                .iter()
                .map(TransferJob::finished_size)
                .sum::<u64>();
            let active_total = write_jobs.iter().map(TransferJob::total_size).sum::<u64>();
            let upload_finished = upload_state.as_ref().map(|state| state.transferred).unwrap_or(0);
            let upload_total = upload_state.as_ref().map(|state| state.total).unwrap_or(0);

            if let Some(state) = upload_state.as_ref().filter(|state| state.waiting_confirmation) {
                let _ = stream.send(&file_cancel_message(state.id)).await;
            }

            for job in read_jobs.iter().chain(write_jobs.iter()) {
                let mut action = FileAction::new();
                action.set_cancel(FileTransferCancel {
                    id: job.id(),
                    ..Default::default()
                });
                let mut message = PeerMessage::new();
                message.set_file_action(action);
                let _ = stream.send(&message).await;
            }
            for job in write_jobs.iter() {
                job.remove_download_file();
            }
            read_jobs.clear();
            write_jobs.clear();
            *download_state = DownloadBatchState::default();
            *upload_state = None;

            let transferred = if is_download {
                completed_bytes.saturating_add(active_finished)
            } else {
                upload_finished
            };
            let total = if is_download {
                completed_bytes.saturating_add(active_total)
            } else {
                upload_total
            };
            set_file_transfer_status_detail(
                direction,
                "cancelled",
                transferred,
                total,
                "",
                completed_items,
                total_items,
            );
            emit_event(&format!(
                "file-session:transfer-cancelled direction={direction}"
            ));
            true
        }
        QueuedPeerCommand::Close { completed, .. } => {
            let _ = completed.send(());
            false
        }
    }
}

async fn send_file_login(
    session_id: u64,
    trust: &SharedTrustedSession,
    hash: Hash,
    config: &ConnectionConfig,
    stream: &mut Stream,
) -> Result<(), hbb_common::anyhow::Error> {
    let response = login_challenge_response(config.password.as_bytes(), false, &hash);
    let request = build_file_login(session_id, trust, config, response)?;
    stream.send(&request).await?;
    // A companion transfer must never change the control session's login UI.
    if FILE_ONLY_SESSION.load(Ordering::SeqCst) {
        if let Some(message::Union::LoginRequest(login)) = &request.union {
            peer_login_written(session_id, login);
        }
    }
    Ok(())
}

fn build_file_login(
    session_id: u64, trust: &SharedTrustedSession, config: &ConnectionConfig, response_password: Vec<u8>,
) -> Result<PeerMessage, hbb_common::anyhow::Error> {
    let mut login = LoginRequest {
        username: config.peer.clone(),
        password: response_password.into(),
        my_id: config.client_id.clone(),
        my_name: "芝麻远控 HarmonyOS".to_string(),
        my_platform: "HarmonyOS".to_string(),
        session_id: PROTOCOL_SESSION_ID.load(Ordering::SeqCst),
        version: "1.2.0".to_string(),
        // No OS credentials: an empty OSLogin still requests system login on strict peers.
        hwid: config.client_hwid.clone().into(),
        ..Default::default()
    };
    login.set_file_transfer(FileTransfer {
        dir: "/".to_string(),
        show_hidden: false,
        ..Default::default()
    });
    if let Ok(mut session) = trust.lock() {
        if SESSION_ID.load(Ordering::SeqCst) != session_id || session.session_id != session_id {
            hbb_common::bail!("stale session");
        }
        session.apply_login(&mut login);
    } else { hbb_common::bail!("trusted session unavailable"); }
    let mut message = PeerMessage::new();
    message.set_login_request(login);
    Ok(message)
}

#[no_mangle]
pub extern "C" fn rust_take_remote_clipboard_text() -> *mut c_char {
    let snapshot = REMOTE_CLIPBOARD_TEXT.lock().unwrap_or_else(|e| e.into_inner()).take();
    let text = snapshot.filter(|(id, rev, _)| clipboard_permission_revision(*id) == Some(*rev))
        .map(|(_, _, text)| text).unwrap_or_default();
    CString::new(text)
        .unwrap_or_else(|_| CString::new("").unwrap())
        .into_raw()
}

fn file_clipboard_state() -> &'static Mutex<file_clipboard::State> {
    FILE_CLIPBOARD.get_or_init(|| Mutex::new(file_clipboard::State::default()))
}

fn clipboard_permission_revision(session: u64) -> Option<u32> {
    if observer::watching(session) { return None; }
    let state = file_clipboard_state().lock().ok()?;
    if session != SESSION_ID.load(Ordering::SeqCst) { return None; }
    state.text_revision(session)
}

fn can_exchange_file_clipboard(session: u64) -> bool {
    !observer::watching(session) && SESSION_ID.load(Ordering::SeqCst) == session &&
        CONNECTION_ACTIVE.load(Ordering::SeqCst) &&
        PEER_E2EE.load(Ordering::SeqCst) &&
        !FILE_ONLY_SESSION.load(Ordering::SeqCst)
}

fn queue_file_clipboard(session: u64, clip: hbb_common::message_proto::Cliprdr) -> bool {
    if !can_exchange_file_clipboard(session) { return false; }
    let mut msg = PeerMessage::new();
    msg.set_cliprdr(clip);
    enqueue_peer_message_for_session(session, msg).is_ok()
}

#[no_mangle]
pub extern "C" fn rust_file_clipboard_status() -> *mut c_char {
    let session = SESSION_ID.load(Ordering::SeqCst);
    let mut state = file_clipboard_state().lock().unwrap_or_else(|e| e.into_inner());
    state.scope(session);
    let status = if can_exchange_file_clipboard(session) {
        state.status()
    } else {
        state.text_only_status()
    };
    CString::new(serde_json::to_string(&status).unwrap_or_default())
        .map(CString::into_raw).unwrap_or(std::ptr::null_mut())
}

#[cfg(unix)]
fn authorized_clipboard_sources(json: &str) -> Option<Vec<file_clipboard::Source>> {
    use std::os::fd::FromRawFd;
    #[derive(serde::Deserialize)]
    struct AuthorizedFd { fd: i32, name: String }
    let sources: Vec<AuthorizedFd> = serde_json::from_str(json).ok()?;
    if sources.is_empty() || sources.len() > file_clipboard::MAX_ROOTS { return None; }
    sources.into_iter().map(|source| {
        if source.fd <= 2 { return None; }
        // ArkTS retains each read-only handle returned by fileIo.open(uri)
        // until this synchronous FFI call returns. No path from the peer is opened.
        let fd = unsafe { libc::fcntl(source.fd, libc::F_DUPFD_CLOEXEC, 3) };
        if fd < 0 { return None; }
        Some(file_clipboard::Source { file: unsafe { std::fs::File::from_raw_fd(fd) }, name: source.name })
    }).collect()
}

#[cfg(not(unix))]
fn authorized_clipboard_sources(_: &str) -> Option<Vec<file_clipboard::Source>> { None }

#[no_mangle]
pub extern "C" fn rust_file_clipboard_command(command: i32, session: u64, payload: *const c_char) -> i32 {
    let mut state = file_clipboard_state().lock().unwrap_or_else(|e| e.into_inner());
    if session == 0 || SESSION_ID.load(Ordering::SeqCst) != session { return -1; }
    state.scope(session);
    match command {
        0 => { state.disable(); return 0; }
        4 => { state.cancel(); return 0; }
        5 => { state.revoke_offer(); return 0; }
        _ => {}
    }
    if !can_exchange_file_clipboard(session) { return -1; }
    let input_limit = if command == 2 { 1024 * 1024 } else { 16384 };
    let input = if payload.is_null() { "" } else {
        match unsafe { CStr::from_ptr(payload) }.to_str() {
            Ok(input) if input.len() <= input_limit => input,
            _ => return -2,
        }
    };
    if command == 2 {
        let Some(sources) = authorized_clipboard_sources(input) else { return -2 };
        let Some(token) = state.begin_prepare_offer() else { return -3 };
        // Snapshot the authorized descriptors now while ArkTS still holds them.
        // Enumerating a large tree is filesystem work, never a UI-thread task.
        let worker = std::thread::Builder::new().name("clipboard-manifest".into()).spawn(move || {
            let prepared = file_clipboard::prepare_sources(sources, &token);
            let Ok(mut state) = file_clipboard_state().lock() else { return };
            if !can_exchange_file_clipboard(session) { return; }
            state.scope(session);
            if let Some(message) = state.finish_prepare_offer(&token, prepared) {
                if !queue_file_clipboard(session, message) { state.revoke_offer(); }
            }
        });
        if worker.is_err() {
            state.revoke_offer();
            return -4;
        }
        emit_event("file-clipboard: operation=2 stage=preparing");
        return 0;
    }
    let message = match command {
        1 => state.enable(),
        3 if !input.is_empty() => state.begin(std::path::Path::new(input)),
        _ => return -2,
    };
    let Some(message) = message else { return -3; };
    if !queue_file_clipboard(session, message) {
        state.disable();
        return -4;
    }
    emit_event(&format!("file-clipboard: operation={command} stage=queued"));
    0
}

#[no_mangle]
pub extern "C" fn rust_get_display_count() -> i32 {
    DISPLAY_COUNT
        .try_lock()
        .map(|guard| *guard)
        .unwrap_or(1)
        .max(1)
}

#[no_mangle]
pub extern "C" fn rust_get_current_display() -> i32 {
    CURRENT_DISPLAY.try_lock().map(|guard| *guard).unwrap_or(0)
}

fn display_resize_pending() -> bool {
    if !DISPLAY_RESIZE_IN_FLIGHT.load(Ordering::SeqCst) { return false; }
    let Ok(controls) = DISPLAY_CONTROLS.lock() else { return true; };
    let pending = controls.resizing(SESSION_ID.load(Ordering::SeqCst), std::time::Instant::now());
    if !pending { DISPLAY_RESIZE_IN_FLIGHT.store(false, Ordering::SeqCst); }
    pending
}

#[no_mangle]
pub extern "C" fn rust_get_display_controls() -> *mut c_char {
    let display = CURRENT_DISPLAY.lock().map(|d| *d).unwrap_or(-1);
    let (_, _, width, height) = session_health::display_rect_for_index(display, &DISPLAY_INFOS)
        .unwrap_or((0, 0, 0, 0));
    let controls = DISPLAY_CONTROLS.lock().ok();
    let session = if CONNECTION_ACTIVE.load(Ordering::SeqCst) && !FILE_ONLY_SESSION.load(Ordering::SeqCst) {
        SESSION_ID.load(Ordering::SeqCst)
    } else { 0 };
    let json = controls.and_then(|c| serde_json::to_string(&c.snapshot(session, display,
        display_controls::Mode { width, height }, std::time::Instant::now())).ok())
        .unwrap_or_else(|| "{}".into());
    CString::new(json).unwrap_or_default().into_raw()
}

#[no_mangle]
pub extern "C" fn rust_request_display_resolution(display: i32, width: i32, height: i32) -> i32 {
    let Ok(_route) = DISPLAY_SUBSCRIPTION_LOCK.lock() else { return -1; };
    let session = SESSION_ID.load(Ordering::SeqCst);
    if !CONNECTION_ACTIVE.load(Ordering::SeqCst) || FILE_ONLY_SESSION.load(Ordering::SeqCst) ||
        display < 0 || CURRENT_DISPLAY.lock().ok().map(|d| *d) != Some(display) { return -1; }
    let target = display_controls::Mode { width, height };
    let Ok(mut controls) = DISPLAY_CONTROLS.lock() else { return -1; };
    if !controls.begin_resize(session, display, target, std::time::Instant::now()) { return -2; }
    DISPLAY_RESIZE_IN_FLIGHT.store(true, Ordering::SeqCst);
    let addressed = PEER_SUPPORTS_MULTI_DISPLAY_FRAMES.load(Ordering::SeqCst);
    if enqueue_peer_message_for_session(session, display_controls::resize_message(display, target, addressed)).is_err() {
        controls.cancel_resize();
        DISPLAY_RESIZE_IN_FLIGHT.store(false, Ordering::SeqCst);
        return -3;
    }
    0
}

#[no_mangle]
pub extern "C" fn rust_confirm_display_resolution(display: i32, width: i32, height: i32) -> i32 {
    let Ok(_route) = DISPLAY_SUBSCRIPTION_LOCK.lock() else { return 0; };
    if CURRENT_DISPLAY.lock().ok().map(|d| *d) != Some(display) { return 0; }
    let Some((_, _, reported_width, reported_height)) = session_health::display_rect_for_index(display, &DISPLAY_INFOS)
        else { return 0; };
    let Ok(mut controls) = DISPLAY_CONTROLS.lock() else { return 0; };
    if !controls.confirm_resize(SESSION_ID.load(Ordering::SeqCst), display,
        display_controls::Mode { width: reported_width, height: reported_height },
        display_controls::Mode { width, height }, std::time::Instant::now()) { return 0; }
    DISPLAY_RESIZE_IN_FLIGHT.store(false, Ordering::SeqCst);
    1
}

#[no_mangle]
pub extern "C" fn rust_add_virtual_display() -> i32 {
    let Ok(_route) = DISPLAY_SUBSCRIPTION_LOCK.lock() else { return -1; };
    let session = SESSION_ID.load(Ordering::SeqCst);
    if !CONNECTION_ACTIVE.load(Ordering::SeqCst) || FILE_ONLY_SESSION.load(Ordering::SeqCst) || display_resize_pending() {
        return -1;
    }
    let index = DISPLAY_CONTROLS.lock().ok().and_then(|c| c.add_index(session));
    let Some(index) = index else { return -2; };
    if enqueue_peer_message_for_session(session, display_controls::add_virtual_display_message(index)).is_err() {
        return -3;
    }
    0
}

#[no_mangle]
pub extern "C" fn rust_get_remote_cursor_position(
    x: *mut i32,
    y: *mut i32,
    sequence: *mut u64,
) -> i32 {
    if !REMOTE_CURSOR_VALID.load(Ordering::SeqCst)
        || x.is_null()
        || y.is_null()
        || sequence.is_null()
    {
        return 0;
    }
    let (origin_x, origin_y) = current_display_origin();
    unsafe {
        *x = REMOTE_CURSOR_X.load(Ordering::SeqCst) - origin_x;
        *y = REMOTE_CURSOR_Y.load(Ordering::SeqCst) - origin_y;
        *sequence = REMOTE_CURSOR_SEQUENCE.load(Ordering::SeqCst);
    }
    1
}

#[no_mangle]
pub extern "C" fn rust_get_remote_cursor_data(
    id: *mut u64,
    hotx: *mut i32,
    hoty: *mut i32,
    width: *mut i32,
    height: *mut i32,
    sequence: *mut u64,
    colors: *mut c_uchar,
    colors_capacity: i32,
) -> i32 {
    if !REMOTE_CURSOR_IMAGE_VALID.load(Ordering::SeqCst)
        || id.is_null()
        || hotx.is_null()
        || hoty.is_null()
        || width.is_null()
        || height.is_null()
        || sequence.is_null()
    {
        return 0;
    }
    let current_id = REMOTE_CURSOR_IMAGE_ID.load(Ordering::SeqCst);
    let Ok(guard) = REMOTE_CURSOR_IMAGES.lock() else {
        return 0;
    };
    let Some(cursor) = guard.get(&current_id) else {
        return 0;
    };
    let required = cursor.colors.len().min(i32::MAX as usize) as i32;
    unsafe {
        *id = cursor.id;
        *hotx = cursor.hotx;
        *hoty = cursor.hoty;
        *width = cursor.width;
        *height = cursor.height;
        *sequence = REMOTE_CURSOR_IMAGE_SEQUENCE.load(Ordering::SeqCst);
        if !colors.is_null() && colors_capacity >= required && required > 0 {
            std::ptr::copy_nonoverlapping(cursor.colors.as_ptr(), colors, required as usize);
        }
    }
    required
}

#[no_mangle]
pub extern "C" fn rust_is_remote_cursor_embedded() -> i32 {
    let current = CURRENT_DISPLAY.try_lock().map(|guard| *guard).unwrap_or(0);
    let index = current.max(0) as usize;
    DISPLAY_INFOS
        .try_lock()
        .ok()
        .and_then(|guard| guard.get(index).map(|display| display.4))
        .unwrap_or(false) as i32
}

#[no_mangle]
pub extern "C" fn rust_switch_display(display: i32) -> i32 {
    if display < 0 {
        return -1;
    }
    let Ok(_guard) = DISPLAY_SUBSCRIPTION_LOCK.lock() else { return -1; };
    if display_resize_pending() { return -4; }
    if let Ok(mut guard) = CURRENT_DISPLAY.lock() {
        *guard = display;
    }
    let mut misc = Misc::new();
    misc.set_switch_display(SwitchDisplay {
        display,
        ..Default::default()
    });
    let mut msg = PeerMessage::new();
    msg.set_misc(misc);
    let switch_result = queue_peer_message(msg);
    if switch_result != 0 {
        return switch_result;
    }

    // Since RustDesk 1.2.4 a client advertising multi-UI support must also
    // narrow the capture subscription. Without this message every newly
    // selected monitor remains subscribed and its VideoFrames are interleaved
    // on our single HarmonyOS rendering surface.
    let secondary = SECONDARY_DISPLAY.load(Ordering::SeqCst);
    let mut capture_set = vec![display];
    if secondary >= 0 && secondary != display {
        capture_set.push(secondary);
    } else if secondary == display {
        // Two windows must never consume the same display through separate decoders.
        SECONDARY_DISPLAY.store(-1, Ordering::SeqCst);
        emit_event("multi-display secondary_stopped reason=primary_selected_same_display");
    }
    let mut capture_misc = Misc::new();
    capture_misc.set_capture_displays(CaptureDisplays {
        set: capture_set,
        ..Default::default()
    });
    let mut capture_msg = PeerMessage::new();
    capture_msg.set_misc(capture_misc);
    let capture_result = queue_peer_message(capture_msg);
    emit_event(&format!(
        "switch display requested display={display} capture_set_result={capture_result}"
    ));
    capture_result
}

/// Protocol capability only; decoder and surface resources are checked at start.
#[no_mangle]
pub extern "C" fn rust_is_secondary_display_supported() -> i32 {
    i32::from(multi_display_routing::supports_secondary(
        CONNECTION_ACTIVE.load(Ordering::SeqCst),
        FILE_ONLY_SESSION.load(Ordering::SeqCst),
        PEER_SUPPORTS_MULTI_DISPLAY_FRAMES.load(Ordering::SeqCst),
        PEER_IS_WAYLAND.load(Ordering::SeqCst),
    ))
}

// This never changes authentication and retains a fail-closed protocol gate.
#[no_mangle]
pub extern "C" fn rust_set_secondary_display(display: i32) -> i32 {
    let Ok(_guard) = DISPLAY_SUBSCRIPTION_LOCK.lock() else { return -1; };
    let primary = CURRENT_DISPLAY.lock().map(|guard| *guard).unwrap_or(-1);
    if display < 0 {
        SECONDARY_DISPLAY.store(-1, Ordering::SeqCst);
        if !CONNECTION_ACTIVE.load(Ordering::SeqCst) || primary < 0 { return 0; }
        return send_capture_display_set(vec![primary]);
    }
    if !CONNECTION_ACTIVE.load(Ordering::SeqCst) || FILE_ONLY_SESSION.load(Ordering::SeqCst) { return -1; }
    if display_resize_pending() { return -4; }
    if rust_is_secondary_display_supported() == 0 {
        return -2;
    }
    if SECONDARY_FRAME_CALLBACK.lock().ok().and_then(|guard| *guard).is_none() { return -3; }
    let valid = DISPLAY_INFOS.lock().ok().and_then(|infos| {
        let selection = multi_display_routing::DisplaySelection::checked(primary, display, infos.len(), true)?;
        let first = infos.get(selection.primary as usize)?;
        let second = infos.get(selection.secondary as usize)?;
        if first.2 <= 0 || first.3 <= 0 || second.2 <= 0 || second.3 <= 0 { return None; }
        Some(selection.capture_set())
    });
    let Some(capture_set) = valid else { return -4; };
    let session_id = SESSION_ID.load(Ordering::SeqCst);
    let previous = SECONDARY_DISPLAY.swap(display, Ordering::SeqCst);
    let result = send_capture_display_set(capture_set);
    if result != 0 || SESSION_ID.load(Ordering::SeqCst) != session_id {
        SECONDARY_DISPLAY.store(if SESSION_ID.load(Ordering::SeqCst) == session_id { previous } else { -1 }, Ordering::SeqCst);
        return if result != 0 { result } else { -1 };
    }
    emit_event("multi-display secondary_subscription_requested");
    0
}

fn send_capture_display_set(set: Vec<i32>) -> i32 {
    let mut misc = Misc::new();
    misc.set_capture_displays(CaptureDisplays { set, ..Default::default() });
    let mut msg = PeerMessage::new();
    msg.set_misc(misc);
    queue_peer_message(msg)
}

#[no_mangle]
pub extern "C" fn rust_refresh_video() -> i32 {
    let mut refresh_misc = Misc::new();
    refresh_misc.set_refresh_video(true);
    let mut refresh_msg = PeerMessage::new();
    refresh_msg.set_misc(refresh_misc);
    let refresh_result = queue_peer_message(refresh_msg);
    if refresh_result != 0 {
        return refresh_result;
    }
    queue_video_received()
}

#[no_mangle]
pub extern "C" fn rust_fallback_video_to_vp9() -> i32 {
    if !CONNECTION_ACTIVE.load(Ordering::SeqCst) {
        return -1;
    }
    if !VP9_DECODER_SUPPORTED.load(Ordering::SeqCst) {
        emit_event("video fallback skipped: vp9 decoder unavailable");
        return -3;
    }
    let performance = performance_config();
    let mut option_misc = Misc::new();
    option_misc.set_option(OptionMessage {
        image_quality: performance.quality.into(),
        custom_image_quality: performance.wire_quality(),
        custom_fps: performance.fps,
        supported_decoding: MessageField::some(supported_decoding_options(true)),
        disable_audio: if REMOTE_AUDIO_ENABLED.load(Ordering::SeqCst) {
            hbb_common::message_proto::option_message::BoolOption::No
        } else {
            hbb_common::message_proto::option_message::BoolOption::Yes
        }
        .into(),
        show_remote_cursor: if SHOW_REMOTE_CURSOR.load(Ordering::SeqCst) {
            hbb_common::message_proto::option_message::BoolOption::Yes
        } else {
            hbb_common::message_proto::option_message::BoolOption::No
        }
        .into(),
        ..Default::default()
    });
    let mut option_msg = PeerMessage::new();
    option_msg.set_misc(option_misc);
    let option_result = queue_peer_message(option_msg);
    if option_result != 0 {
        return option_result;
    }
    emit_event("video fallback: requested vp9");
    rust_refresh_video()
}

#[no_mangle]
pub extern "C" fn rust_query_peer_online_states(
    peers_json: *const c_char,
    rendezvous_server: *const c_char,
    requester_id: *const c_char,
) -> i32 {
    let peers_json = match cstr_to_string(peers_json) {
        Some(value) if !value.is_empty() => value,
        _ => return -1,
    };
    let mut peers: Vec<String> = match serde_json::from_str(&peers_json) {
        Ok(value) => value,
        Err(_) => return -2,
    };
    peers.retain(|peer| !peer.trim().is_empty());
    peers.sort();
    peers.dedup();
    if peers.is_empty() || peers.len() > 512 {
        return -3;
    }
    if PEER_ONLINE_QUERY_ACTIVE.swap(true, Ordering::SeqCst) {
        return 1;
    }

    let server = cstr_to_string(rendezvous_server)
        .unwrap_or_default()
        .trim()
        .to_string();
    // OnlineRequest is handled by hbbs on the auxiliary NAT-test port, which
    // is one lower than the normal rendezvous port (21115 for the default
    // 21116 service). Sending it to the main port makes hbbs close the stream
    // without an OnlineResponse.
    let rendezvous_addr = online_query_addr(&server);
    let requester_id = cstr_to_string(requester_id).unwrap_or_else(|| "harmony-client".to_string());
    if let Ok(guard) = PEER_ONLINE_RESULT.lock() {
        if !guard.is_empty() {
            PEER_ONLINE_QUERY_ACTIVE.store(false, Ordering::SeqCst);
            return 1;
        }
    }
    emit_event(&format!("online state query started count={}", peers.len()));

    runtime().spawn(async move {
        let started = Instant::now();
        let query_id = PEER_ONLINE_QUERY_SEQUENCE.fetch_add(1, Ordering::Relaxed) + 1;
        online_query_phase(query_id, started, "begin");
        let result = match tokio::time::timeout(
            ONLINE_QUERY_DEADLINE,
            query_peer_online_states(peers, rendezvous_addr, requester_id, query_id, started),
        )
        .await
        {
            Ok(result) => result,
            Err(_) => {
                online_query_phase(query_id, started, "deadline_including_dns");
                Err("deadline")
            }
        };
        let payload = match result {
            Ok(states) => {
                emit_event(&format!(
                    "online state query completed count={} online={} elapsed_ms={}",
                    states.len(),
                    states.iter().filter(|peer| peer.online).count(),
                    started.elapsed().as_millis()
                ));
                PeerOnlineResult {
                    peers: states,
                    error: String::new(),
                    server: server.clone(),
                }
            }
            Err(reason) => {
                emit_event(&format!("online state query failed query_id={query_id} reason={reason} elapsed_ms={}",
                    started.elapsed().as_millis()));
                PeerOnlineResult {
                    peers: Vec::new(),
                    error: reason.to_owned(),
                    server,
                }
            }
        };
        if let Ok(serialized) = serde_json::to_string(&payload) {
            if let Ok(mut guard) = PEER_ONLINE_RESULT.lock() {
                *guard = serialized;
            }
        }
        PEER_ONLINE_QUERY_ACTIVE.store(false, Ordering::SeqCst);
        online_query_phase(query_id, started, "finished");
    });
    0
}

async fn query_peer_online_states(
    peers: Vec<String>,
    rendezvous_addr: String,
    requester_id: String,
    query_id: u64,
    started: Instant,
) -> Result<Vec<PeerOnlineState>, &'static str> {
    // hbbs knows IDs, not IP listeners. Omit literals so callers retain an
    // unknown status instead of leaking local addresses or inventing offline.
    let peers: Vec<_> = peers
        .into_iter()
        .filter(|peer| matches!(direct_peer_endpoint(peer), Ok(None)))
        .collect();
    if peers.is_empty() {
        return Ok(Vec::new());
    }
    // OnlineRequest belongs on hbbs's auxiliary TCP port (ID port - 1).
    // The generic connector also probes WebSocket ports, which are not valid
    // online-query endpoints and can compete with a real connection.
    online_query_phase(query_id, started, "resolve_connect_start");
    let endpoint_kind = match rendezvous_addr.parse::<SocketAddr>() {
        Ok(addr) if addr.is_ipv6() => "ipv6_literal",
        Ok(addr) => match addr.ip() {
            std::net::IpAddr::V4(ip) if ip.is_private() || ip.is_loopback() => "ipv4_local",
            _ => "ipv4_public",
        },
        Err(_) => "hostname_or_url",
    };
    emit_event(&format!("online query id={query_id} endpoint_kind={endpoint_kind}"));
    let mut connection = connect_tcp_local(
        rendezvous_addr,
        None,
        SERVER_CONNECT_TIMEOUT,
    )
    .await
    .map_err(|error| online_connect_failure(&error))?;
    online_query_phase(query_id, started, "resolve_connect_complete");
    let mut request = RendezvousMessage::new();
    request.set_online_request(OnlineRequest {
        id: requester_id,
        peers: peers.clone(),
        ..Default::default()
    });
    online_query_phase(query_id, started, "send_start");
    connection
        .send(&request)
        .await
        .map_err(|_| "send")?;
    online_query_phase(query_id, started, "send_complete_wait_response");
    let response = next_rendezvous_checked(&mut connection, RENDEZVOUS_REPLY_TIMEOUT, false, RendezvousPhase::Online)
        .await
        .map_err(|_| "receive")?
        .ok_or("response_timeout")?;
    online_query_phase(query_id, started, "response_decoded");
    let online = match response.union {
        Some(rendezvous_message::Union::OnlineResponse(value)) => value,
        _ => return Err("unexpected_response"),
    };
    let states = online.states.as_ref();
    emit_event(&format!("online query id={query_id} phase=validate_response state_bytes={} peers={}", states.len(), peers.len()));
    if states.len() < (peers.len() + 7) / 8 {
        return Err("truncated_response");
    }
    Ok(peers
        .into_iter()
        .enumerate()
        .map(|(index, id)| {
            let byte = states.get(index / 8).copied().unwrap_or(0);
            let mask = 0x80_u8 >> (index % 8);
            PeerOnlineState {
                id,
                online: byte & mask != 0,
            }
        })
        .collect())
}

fn online_query_phase(id: u64, started: Instant, phase: &str) {
    emit_event(&format!("online query id={id} phase={phase} elapsed_ms={}", started.elapsed().as_millis()));
}

fn online_connect_failure(error: &hbb_common::anyhow::Error) -> &'static str {
    use std::io::ErrorKind;
    if let Some(io) = error.downcast_ref::<std::io::Error>() {
        match io.kind() {
            ErrorKind::ConnectionRefused => return "connection_refused",
            ErrorKind::TimedOut => return "connect_timeout",
            ErrorKind::ConnectionReset => return "connection_reset",
            ErrorKind::NetworkUnreachable | ErrorKind::HostUnreachable => return "unreachable",
            _ => {}
        }
    }
    let kind = online_query_error_kind(&error.to_string());
    if kind == "timeout" { "connect_timeout" } else { kind }
}

fn online_query_error_kind(error: &str) -> &'static str {
    let error = error.to_ascii_lowercase();
    if error.contains("timeout") || error.contains("timed out") || error.contains("deadline") { "timeout" }
    else if error.contains("truncated") { "truncated_response" }
    else if error.contains("unexpected response") { "unexpected_response" }
    else if error.contains("refused") { "connection_refused" }
    else if error.contains("dns") || error.contains("resolve") || error.contains("lookup") ||
        error.contains("look up") || error.contains("name or service") { "resolution" }
    else if error.contains("send failed") { "send" }
    else { "transport" }
}

#[no_mangle]
pub extern "C" fn rust_take_peer_online_states() -> *mut c_char {
    let result = PEER_ONLINE_RESULT
        .lock()
        .map(|mut guard| std::mem::take(&mut *guard))
        .unwrap_or_default();
    CString::new(result).unwrap_or_default().into_raw()
}

#[no_mangle]
pub extern "C" fn rust_get_device_id() -> *mut c_char {
    let id = format!(
        "{:03}-{:03}-{:03}",
        rand_simple(),
        rand_simple(),
        rand_simple()
    );
    CString::new(id).unwrap().into_raw()
}

#[no_mangle]
pub extern "C" fn rust_free_string(s: *mut c_char) {
    if !s.is_null() {
        unsafe {
            let _ = CString::from_raw(s);
        }
    }
}

fn cstr_to_string(ptr: *const c_char) -> Option<String> {
    if ptr.is_null() {
        return None;
    }
    Some(unsafe { CStr::from_ptr(ptr).to_string_lossy().trim().to_string() })
}

fn emit_event(message: &str) {
    if peer_preflight::isolated() { return; }
    // Copy and release before calling native code. Lifecycle events also update
    // connection state, so concurrent emitters must not silently drop them.
    let cb = match EVENT_CALLBACK.lock() {
        Ok(guard) => *guard,
        Err(_) => return,
    };
    if let Some(cb) = cb {
        if let Ok(c_message) = CString::new(message) {
            cb(c_message.as_ptr());
        }
    }
}

#[derive(Debug, PartialEq, Eq)]
enum ConnectionAttemptError {
    Cancelled,
    Deadline,
}

async fn await_connection_attempt<T>(
    session_id: u64,
    current_session: &AtomicU64,
    deadline: Duration,
    attempt: impl std::future::Future<Output = T>,
) -> Result<T, ConnectionAttemptError> {
    tokio::select! {
        biased;
        _ = async {
            while current_session.load(Ordering::SeqCst) == session_id {
                tokio::time::sleep(Duration::from_millis(50)).await;
            }
        } => Err(ConnectionAttemptError::Cancelled),
        _ = tokio::time::sleep(deadline) => Err(ConnectionAttemptError::Deadline),
        result = attempt => Ok(result),
    }
}

fn direct_peer_addr(peer: &str) -> Result<Option<SocketAddr>, &'static str> {
    let peer = peer.trim();
    let address = peer.parse::<SocketAddr>().ok().or_else(|| {
        // Parse bare IPv6 as a whole: a trailing numeric component is not a
        // port. IPv6 with a port must use [address]:port.
        let ip = peer
            .strip_prefix('[')
            .and_then(|s| s.strip_suffix(']'))
            .unwrap_or(peer);
        ip.parse::<IpAddr>()
            .ok()
            .map(|ip| SocketAddr::new(ip, (RELAY_PORT + 1) as u16))
    });
    if let Some(address) = address {
        if address.port() == 0 {
            return Err("invalid direct IP port");
        }
        return Ok(Some(address));
    }
    if peer.is_empty()
        || peer.contains([':', '[', ']'])
        || (peer.contains('.') && peer.chars().all(|c| c.is_ascii_digit() || c == '.'))
    {
        return Err("invalid direct IP address or port");
    }
    Ok(None)
}

// Only explicit host:port is DNS direct access; bare dotted names remain IDs.
fn direct_peer_endpoint(peer: &str) -> Result<Option<String>, &'static str> {
    match direct_peer_addr(peer) {
        Ok(address) => Ok(address.map(|value| value.to_string())),
        Err(error) => {
            let Some((host, port)) = peer.trim().split_once(':') else { return Err(error); };
            let valid_host = host.len() <= 253 && !host.is_empty()
                && host.bytes().any(|c| c.is_ascii_alphabetic())
                && host.split('.').all(|part| !part.is_empty() && part.len() <= 63
                    && !part.starts_with('-') && !part.ends_with('-')
                    && part.bytes().all(|c| c.is_ascii_alphanumeric() || c == b'-'));
            let valid_port = !port.is_empty() && port.bytes().all(|c| c.is_ascii_digit())
                && port.parse::<u16>().is_ok_and(|value| value > 0);
            if valid_host && valid_port { Ok(Some(format!("{host}:{port}"))) } else { Err(error) }
        }
    }
}

async fn connect_direct_endpoint(endpoint: String) -> hbb_common::ResultType<Stream> {
    let started = Instant::now();
    let kind = if endpoint.parse::<SocketAddr>().is_ok() { "ip" } else { "domain" };
    emit_event(&format!("direct endpoint phase=resolve_connect_start kind={kind} timeout_ms={SERVER_CONNECT_TIMEOUT}"));
    // Shared connector: one deadline for DNS and staggered IPv4/IPv6 attempts,
    // without an ID-server handshake or a signature-validation bypass.
    let result = tokio::time::timeout(Duration::from_millis(SERVER_CONNECT_TIMEOUT),
        connect_tcp_local(endpoint, None, SERVER_CONNECT_TIMEOUT)).await;
    let outcome = match &result { Ok(Ok(_)) => "connected", Ok(Err(_)) => "failed", Err(_) => "timeout" };
    emit_event(&format!("direct endpoint phase=resolve_connect_result kind={kind} outcome={outcome} elapsed_ms={}", started.elapsed().as_millis()));
    result?
}

async fn connect_ip_literal(address: SocketAddr) -> hbb_common::ResultType<Stream> {
    // Match upstream's IP-listener protocol: no PunchHoleRequest, no empty
    // compatibility handshake, no signed-ID exchange. The receive loop handles
    // the listener's Hash/password challenge normally.
    tokio::time::timeout(
        Duration::from_millis(SERVER_CONNECT_TIMEOUT),
        connect_tcp_local(address, None, SERVER_CONNECT_TIMEOUT),
    )
    .await?
}

fn default_server_key(server: &str, key: &str) -> String {
    // Upstream common::get_key supplies RS_PUB_KEY for public service access.
    // Never replace an explicit key (even invalid: validation must fail closed)
    // or inject a public key into a custom self-hosted configuration.
    if server.trim().is_empty() && key.is_empty() {
        RS_PUB_KEY.to_string()
    } else {
        key.to_string()
    }
}

fn punch_hole_request(
    peer: &str,
    key: &str,
    conn_type: ConnType,
    force_relay: bool,
    nat_type: NatType,
    udp_port: u16,
    socket_addr_v6: Vec<u8>,
    webrtc_sdp_offer: String,
) -> RendezvousMessage {
    // Deliberately no password parameter. The remote password belongs only to
    // peer login; token is an account access token, not a password or server key.
    let mut request = RendezvousMessage::new();
    request.set_punch_hole_request(PunchHoleRequest {
        id: peer.to_string(),
        token: String::new(),
        nat_type: nat_type.into(),
        licence_key: key.to_string(),
        conn_type: conn_type.into(),
        force_relay,
        version: RUSTDESK_PROTOCOL_VERSION.to_string(),
        udp_port: udp_port as i32,
        socket_addr_v6: socket_addr_v6.into(),
        webrtc_sdp_offer,
        ..Default::default()
    });
    request
}

fn default_rendezvous_addr(server: &str) -> String {
    // Public bootstrap shipped by upstream hbb_common (config.rs). Its full
    // desktop client can also use configured/latency-selected servers; this
    // standalone core has no discovery mediator and uses the shipped bootstrap.
    // Never redirect an explicitly configured self-hosted server to public.
    with_port(
        if server.trim().is_empty() {
            RENDEZVOUS_SERVERS[0]
        } else {
            server
        },
        RENDEZVOUS_PORT,
    )
}

fn rendezvous_candidates(server: &str) -> Vec<String> {
    if !server.trim().is_empty() {
        return vec![default_rendezvous_addr(server)];
    }
    let mut candidates = Vec::new();
    // StarRustDesk keeps self-hosted settings outside hbb_common. Reading
    // Config::get_rendezvous_server(s) here could therefore leak a stale
    // custom-rendezvous-server into the public-server path. Only consume the
    // server list delivered by an official ConfigureUpdate plus the built-in
    // official bootstrap list.
    for candidate in Config::get_option("rendezvous-servers")
        .split(',')
        .map(str::trim)
        .filter(|candidate| !candidate.is_empty())
        .map(str::to_string)
        .chain(RENDEZVOUS_SERVERS.iter().map(|server| server.to_string()))
    {
        let candidate = with_port(&candidate, RENDEZVOUS_PORT);
        if !candidates.contains(&candidate) {
            candidates.push(candidate);
        }
    }
    if candidates.is_empty() {
        candidates.push(default_rendezvous_addr(""));
    }
    candidates
}

#[derive(Clone, Copy)]
enum EndpointRole {
    Rendezvous,
    Relay,
}

fn websocket_fallback_candidates(endpoint: &str, role: EndpointRole) -> Vec<String> {
    if endpoint.starts_with("ws://") || endpoint.starts_with("wss://") {
        return Vec::new();
    }
    let Some((host, port)) = split_host_port(endpoint) else {
        return Vec::new();
    };
    let host_without_brackets = host.trim_start_matches('[').trim_end_matches(']');
    let is_ip = host_without_brackets.parse::<IpAddr>().is_ok();
    let path = match role {
        EndpointRole::Rendezvous => "/ws/id",
        EndpointRole::Relay => "/ws/relay",
    };
    let websocket_port = port + 2;
    let mut candidates = Vec::new();
    if is_ip {
        candidates.push(format!("ws://{host}:{websocket_port}"));
    } else {
        // Official deployments commonly expose the path on HTTPS/443, while
        // self-hosted deployments commonly expose the dedicated +2 port.
        candidates.push(format!("wss://{host_without_brackets}{path}"));
        candidates.push(format!(
            "ws://{host_without_brackets}:{websocket_port}{path}"
        ));
        candidates.push(format!("ws://{host_without_brackets}{path}"));
    }
    candidates
}

async fn connect_transport_endpoint(
    endpoint: String,
    role: EndpointRole,
    timeout_ms: u64,
) -> hbb_common::ResultType<Stream> {
    connect_transport_endpoint_traced(endpoint, role, timeout_ms, None).await
}

async fn connect_transport_endpoint_traced(
    endpoint: String,
    role: EndpointRole,
    timeout_ms: u64,
    trace: Option<(u64, Instant)>,
) -> hbb_common::ResultType<Stream> {
    let mut candidates = vec![endpoint.clone()];
    candidates.extend(websocket_fallback_candidates(&endpoint, role));
    let attempts: Vec<BoxFuture<'static, hbb_common::ResultType<(Stream, usize)>>> = candidates
        .into_iter()
        .enumerate()
        .map(|(index, candidate)| {
            async move {
                if let Some((id, started)) = trace {
                    emit_event(&format!("online query id={id} phase=candidate_start candidate={index} elapsed_ms={}", started.elapsed().as_millis()));
                }
                let result = connect_tcp(candidate, timeout_ms).await;
                if let Some((id, started)) = trace {
                    let outcome = match &result {
                        Ok(_) => "connected",
                        Err(error) => online_query_error_kind(&error.to_string()),
                    };
                    emit_event(&format!("online query id={id} phase=candidate_result candidate={index} outcome={outcome} elapsed_ms={}", started.elapsed().as_millis()));
                }
                result.map(|stream| (stream, index))
            }
            .boxed()
        })
        .collect();
    let ((stream, index), _) = select_ok(attempts).await?;
    if index > 0 {
        emit_event(match role {
            EndpointRole::Rendezvous => "rendezvous websocket fallback connected",
            EndpointRole::Relay => "relay websocket fallback connected",
        });
    }
    Ok(stream)
}

async fn connect_rendezvous(candidates: &[String]) -> Result<(Stream, String), String> {
    if candidates.is_empty() {
        return Err("no rendezvous server configured".to_string());
    }
    let total = candidates.len();
    let attempts: Vec<BoxFuture<'static, Result<(Stream, String), String>>> = candidates
        .iter()
        .cloned()
        .enumerate()
        .map(|(index, candidate)| {
            async move {
                emit_event(&format!(
                    "rendezvous candidate attempt={}/{}",
                    index + 1,
                    total
                ));
                connect_transport_endpoint(
                    candidate.clone(),
                    EndpointRole::Rendezvous,
                    SERVER_CONNECT_TIMEOUT,
                )
                .await
                .map(|stream| (stream, candidate))
                .map_err(|error| error.to_string())
            }
            .boxed()
        })
        .collect();
    select_ok(attempts)
        .await
        .map(|(winner, _)| winner)
        .map_err(|error| error.to_string())
}

#[derive(Clone, Copy, Debug, PartialEq, Eq)]
enum RendezvousTransport {
    Tcp,
    WebSocket,
    WebSocketTls,
    Other,
}

impl RendezvousTransport {
    fn label(self) -> &'static str {
        match self {
            Self::Tcp => "tcp",
            Self::WebSocket => "websocket",
            Self::WebSocketTls => "websocket_tls",
            Self::Other => "other",
        }
    }
}

fn rendezvous_stream_transport(stream: &Stream) -> RendezvousTransport {
    match stream {
        Stream::Tcp(_) => RendezvousTransport::Tcp,
        Stream::WebSocket(ws) if ws.is_tls_protected() => RendezvousTransport::WebSocketTls,
        Stream::WebSocket(_) => RendezvousTransport::WebSocket,
        Stream::WebRTC(_) => RendezvousTransport::Other,
    }
}

fn rendezvous_target_transport(target: &str) -> RendezvousTransport {
    if target.starts_with("wss://") {
        RendezvousTransport::WebSocketTls
    } else if target.starts_with("ws://") {
        RendezvousTransport::WebSocket
    } else if target.contains("://") {
        RendezvousTransport::Other
    } else {
        RendezvousTransport::Tcp
    }
}

// Only derive candidates from the selected logical server, never from a
// public bootstrap when a custom server was configured. A TLS-protected
// signaling connection may only be retried over TLS, even if the ordinary
// connector also knows about plaintext alternatives.
fn rendezvous_retry_target_groups(
    endpoint: &str, current: RendezvousTransport, require_tls: bool,
) -> (Vec<String>, Vec<String>) {
    let mut targets = vec![endpoint.to_owned()];
    targets.extend(websocket_fallback_candidates(endpoint, EndpointRole::Rendezvous));
    let mut alternate = Vec::new();
    let mut same = Vec::new();
    for target in targets {
        let kind = rendezvous_target_transport(&target);
        if require_tls && kind != RendezvousTransport::WebSocketTls {
            continue;
        }
        let group = if kind == current { &mut same } else { &mut alternate };
        if !group.contains(&target) {
            group.push(target);
        }
    }
    (alternate, same)
}

async fn connect_punch_retry_group(
    targets: Vec<String>, require_tls: bool, attempt: usize,
) -> Option<Stream> {
    connect_rendezvous_candidate_group(
        targets, require_tls, attempt, "punch_recovery", PUNCH_RECOVERY_CONNECT_TIMEOUT_MS,
    ).await
}

async fn connect_rendezvous_candidate_group(
    targets: Vec<String>, require_tls: bool, attempt: usize, phase: &'static str, timeout_ms: u64,
) -> Option<Stream> {
    if targets.is_empty() {
        return None;
    }
    let attempts: Vec<BoxFuture<'static, Result<Stream, ()>>> = targets.into_iter().map(|target| {
        async move {
            let kind = rendezvous_target_transport(&target).label();
            let started = Instant::now();
            emit_event(&format!("rv_diag phase={phase} action=candidate_start attempt={attempt} path={kind}"));
            let result = connect_tcp(target, timeout_ms).await;
            match result {
                Ok(stream) if !require_tls || rendezvous_stream_transport(&stream) == RendezvousTransport::WebSocketTls => {
                    emit_event(&format!("rv_diag phase={phase} action=candidate_result attempt={attempt} path={} outcome=connected elapsed_ms={}",
                        rendezvous_stream_transport(&stream).label(), started.elapsed().as_millis()));
                    Ok(stream)
                }
                Ok(_) => {
                    emit_event(&format!("rv_diag phase={phase} action=candidate_result attempt={attempt} path={kind} outcome=tls_floor_blocked"));
                    Err(())
                }
                Err(_) => {
                    // Never format a transport error: it may contain an address,
                    // URL, credentials, or server-controlled response text.
                    emit_event(&format!("rv_diag phase={phase} action=candidate_result attempt={attempt} path={kind} outcome=connect_failed elapsed_ms={}",
                        started.elapsed().as_millis()));
                    Err(())
                }
            }
        }.boxed()
    }).collect();
    match tokio::time::timeout(
        Duration::from_millis(timeout_ms), select_ok(attempts),
    ).await {
        Ok(Ok((stream, _))) => Some(stream),
        _ => None,
    }
}

async fn connect_punch_retry(
    endpoint: &str, current: RendezvousTransport, require_tls: bool, attempt: usize,
) -> Option<Stream> {
    let (alternate, same) = rendezvous_retry_target_groups(endpoint, current, require_tls);
    // First retry reopens the existing route, avoiding an unnecessary relay for
    // a transient close. If it fails again, prefer an allowed alternate path.
    // Each candidate group has a bounded deadline.
    let (first, second) = if attempt == 2 { (same, alternate) } else { (alternate, same) };
    if let Some(stream) = connect_punch_retry_group(first, require_tls, attempt).await {
        return Some(stream);
    }
    connect_punch_retry_group(second, require_tls, attempt).await
}

struct ConnectedTransport {
    stream: Stream,
    kcp: Option<KcpStream>,
    label: &'static str,
    route: i32,
    transport: i32,
}

#[derive(Clone, Copy, Debug, PartialEq, Eq)]
enum GameTransportPolicy { Automatic, UdpPreferred, TcpFallback }

impl GameTransportPolicy {
    fn from_wire(value: i32, file_only: bool) -> Self {
        if file_only { return Self::Automatic; }
        match value { 1 => Self::UdpPreferred, 2 => Self::TcpFallback, _ => Self::Automatic }
    }
    fn label(self) -> &'static str {
        match self { Self::Automatic => "automatic", Self::UdpPreferred => "udp_preferred", Self::TcpFallback => "tcp_fallback" }
    }
}

fn should_retry_game_udp_as_tcp(policy: GameTransportPolicy, force_relay: bool,
    peer_is_udp: bool, insecure_reason: i32) -> bool {
    policy == GameTransportPolicy::UdpPreferred && !force_relay && peer_is_udp &&
        insecure_reason == INSECURE_NONE
}

const GAME_UDP_PREFERENCE_MS: u64 = 350;

fn game_candidate_delay_ms(policy: GameTransportPolicy, udp_available: bool, udp_candidate: bool) -> u64 {
    if policy == GameTransportPolicy::UdpPreferred && udp_available && !udp_candidate {
        GAME_UDP_PREFERENCE_MS
    } else { 0 }
}

const TRANSPORT_TCP: i32 = 1;
const TRANSPORT_UDP_KCP: i32 = 2;
const TRANSPORT_IPV6_KCP: i32 = 3;
const TRANSPORT_WEBRTC: i32 = 4;
const TRANSPORT_WEBSOCKET: i32 = 5;

fn stream_transport_code(stream: &Stream) -> i32 {
    match stream {
        Stream::Tcp(_) => TRANSPORT_TCP,
        Stream::WebSocket(_) => TRANSPORT_WEBSOCKET,
        Stream::WebRTC(_) => TRANSPORT_WEBRTC,
    }
}

fn stream_transport_label(transport: i32) -> &'static str {
    match transport {
        TRANSPORT_TCP => "TCP",
        TRANSPORT_UDP_KCP => "UDP/KCP",
        TRANSPORT_IPV6_KCP => "IPv6/KCP",
        TRANSPORT_WEBRTC => "WebRTC",
        TRANSPORT_WEBSOCKET => "WebSocket",
        _ => "Unknown",
    }
}

#[derive(Clone, Copy, Debug, PartialEq, Eq)]
struct TransportPreparationPolicy {
    udp_kcp: bool,
    ipv6_kcp: bool,
    webrtc: bool,
}

fn transport_preparation_policy(
    public_server: bool,
    force_relay: bool,
) -> TransportPreparationPolicy {
    if force_relay {
        return TransportPreparationPolicy {
            udp_kcp: false,
            ipv6_kcp: false,
            webrtc: false,
        };
    }
    TransportPreparationPolicy {
        udp_kcp: true,
        ipv6_kcp: true,
        // A self-hosted hbbs/hbbr does not advertise WebRTC capability before
        // PunchHoleRequest. Starting ICE unconditionally made every custom
        // connection wait for STUN even when the server could never use it.
        webrtc: public_server,
    }
}

const UDP_NAT_TEST_TIMEOUT: Duration = Duration::from_millis(300);
// A game-mode connection intentionally spends a little more time waiting for
// the ID server's response. Never manufacture a port if the server is silent.
const GAME_UDP_NAT_TEST_TIMEOUT: Duration = Duration::from_millis(800);
const UDP_PREPARATION_TOTAL_TIMEOUT: u64 = 3_000;
const IPV6_PREPARATION_TIMEOUT: u64 = 300;
const WEBRTC_OFFER_TIMEOUT: u64 = 500;
const WEBRTC_CONNECT_TIMEOUT: u64 = 3_500;
const PUNCH_PROBE: [u8; 4] = *b"RDP?";
const PUNCH_ACK: [u8; 4] = *b"RDP!";
const PUNCH_PACKET_LEN: usize = 12;

struct UdpPunchCandidate {
    socket: Arc<UdpSocket>,
    port: u16,
    // A public-server update is applied by the caller only after any required
    // account handshake succeeds, not by an overlapping unverified probe.
    config_update: Option<hbb_common::rendezvous_proto::ConfigUpdate>,
}

type DirectSocketCandidates = (Option<UdpPunchCandidate>, Option<(Arc<UdpSocket>, Vec<u8>)>);

async fn prepare_authenticated_rendezvous(
    conn: Stream, endpoint: &str, key: &str, account_secured: bool,
    public_server: bool, policy: TransportPreparationPolicy, transport: GameTransportPolicy,
) -> Result<(Stream, DirectSocketCandidates), RendezvousHandshakeError> {
    let started = Instant::now();
    emit_event(&format!("rv_diag phase=preparation action=start overlap_account={} udp={} ipv6={} token_sent=false",
        account_secured, policy.udp_kcp, policy.ipv6_kcp));
    let auth_future = async {
        if !account_secured { return Ok(conn); }
        emit_event("account rendezvous encryption start token_sent=false");
        match secure_rendezvous_with_retry(conn, endpoint, key, RendezvousHandshakeContext::Account).await {
            Ok(conn) => {
                emit_event(&format!("account rendezvous encryption ready elapsed_ms={}", started.elapsed().as_millis()));
                Ok(conn)
            }
            Err(error) => {
                emit_event(&format!("account rendezvous encryption failed; token not sent elapsed_ms={} raw_redacted=true",
                    started.elapsed().as_millis()));
                Err(error)
            }
        }
    };
    // UDP/IPv6 probing uses only the already-selected ID server. ICE/STUN
    // gathering remains after authentication, so failed authorization does
    // not start new third-party WebRTC activity or disclose an ICE offer.
    let socket_future = async {
        let candidates = prepare_direct_socket_candidates(endpoint, public_server, policy, transport).await;
        emit_event(&format!("rv_diag phase=preparation action=sockets_ready elapsed_ms={} udp={} ipv6={}",
            started.elapsed().as_millis(), candidates.0.is_some(), candidates.1.is_some()));
        Ok::<_, RendezvousHandshakeError>(candidates)
    };
    tokio::try_join!(auth_future, socket_future)
}

async fn prepare_direct_socket_candidates(
    rendezvous: &str, public_server: bool, policy: TransportPreparationPolicy, transport: GameTransportPolicy,
) -> DirectSocketCandidates {
    let udp = async {
        if !policy.udp_kcp { return None; }
        match tokio::time::timeout(Duration::from_millis(UDP_PREPARATION_TOTAL_TIMEOUT),
            prepare_udp_punch_socket(rendezvous, public_server, udp_probe_budget(transport))).await {
            Ok(candidate) => candidate,
            Err(_) => {
                emit_event("rv_diag phase=preparation kind=udp outcome=timeout");
                None
            }
        }
    };
    let ipv6 = async {
        if !policy.ipv6_kcp { return None; }
        match tokio::time::timeout(Duration::from_millis(IPV6_PREPARATION_TIMEOUT),
            prepare_ipv6_punch_socket(rendezvous)).await {
            Ok(candidate) => candidate,
            Err(_) => {
                emit_event("ipv6 preparation skipped after fast budget");
                None
            }
        }
    };
    tokio::join!(udp, ipv6)
}

async fn prepare_udp_punch_socket(
    rendezvous: &str,
    public_server: bool,
    budget: Duration,
) -> Option<UdpPunchCandidate> {
    let (socket, server_addr) = match new_direct_udp_for(rendezvous).await {
        Ok(value) => value,
        Err(_) => {
            emit_event("udp mapping socket unavailable reason=resolve_or_bind_failed raw_redacted=true");
            return None;
        }
    };
    let request = {
        let mut message = RendezvousMessage::new();
        message.set_test_nat_request(TestNatRequest {
            serial: Config::get_serial(),
            ..Default::default()
        });
        match message.write_to_bytes() {
            Ok(bytes) => bytes,
            Err(error) => {
                emit_event(&format!("udp mapping request encode failed: {error}"));
                return None;
            }
        }
    };
    let socket_for_probe = socket.clone();
    let started = Instant::now();
    let result = tokio::time::timeout(budget, async move {
        let mut retry = Duration::from_millis(20);
        let mut buf = [0_u8; 1500];
        loop {
            let _ = socket_for_probe.send_to(&request, server_addr).await;
            match tokio::time::timeout(retry, socket_for_probe.recv_from(&mut buf)).await {
                Ok(Ok((size, source))) if source.ip() == server_addr.ip() => {
                    let Ok(message) = RendezvousMessage::parse_from_bytes(&buf[..size]) else {
                        continue;
                    };
                    if let Some(rendezvous_message::Union::TestNatResponse(response)) =
                        message.union
                    {
                        if response.port > 0 && response.port <= u16::MAX as i32 {
                            let update = if public_server { response.cu.as_ref().cloned() } else { None };
                            return Some((response.port as u16, update));
                        }
                    }
                }
                _ => {}
            }
            retry = std::cmp::min(retry.mul_f64(1.5), Duration::from_millis(180));
        }
    })
    .await
    .ok()
    .flatten();
    match result {
        Some((port, config_update)) => {
            emit_event(&format!("udp mapping available port={port}"));
            Some(UdpPunchCandidate { socket, port, config_update })
        }
        None => {
            emit_event(&format!("udp mapping unavailable; keep tcp/webrtc/relay fallbacks elapsed_ms={} budget_ms={} reason=no_valid_response",
                started.elapsed().as_millis(), budget.as_millis()));
            None
        }
    }
}

fn udp_probe_budget(policy: GameTransportPolicy) -> Duration {
    if policy == GameTransportPolicy::UdpPreferred { GAME_UDP_NAT_TEST_TIMEOUT }
    else { UDP_NAT_TEST_TIMEOUT }
}

async fn prepare_ipv6_punch_socket(rendezvous: &str) -> Option<(Arc<UdpSocket>, Vec<u8>)> {
    let addresses = hbb_common::tokio::net::lookup_host(rendezvous).await.ok()?;
    let server = addresses.into_iter().find(SocketAddr::is_ipv6)?;
    let probe = UdpSocket::bind("[::]:0").await.ok()?;
    probe.connect(server).await.ok()?;
    let local = probe.local_addr().ok()?;
    if local.ip().is_unspecified() || local.ip().is_loopback() {
        return None;
    }
    drop(probe);
    let socket = Arc::new(UdpSocket::bind(SocketAddr::new(local.ip(), 0)).await.ok()?);
    let advertised = AddrMangle::encode(socket.local_addr().ok()?);
    emit_event("ipv6 punch candidate prepared");
    Some((socket, advertised))
}

async fn prepare_webrtc_offerer(force_relay: bool) -> Option<(WebRTCStream, String)> {
    let stream = match tokio::time::timeout(
        Duration::from_millis(WEBRTC_OFFER_TIMEOUT),
        WebRTCStream::new("", force_relay, WEBRTC_CONNECT_TIMEOUT),
    )
    .await
    {
        Ok(Ok(stream)) => stream,
        Ok(Err(_)) => {
            emit_event("webrtc offer unavailable reason=initialization_failed raw_redacted=true");
            return None;
        }
        Err(_) => {
            emit_event("webrtc offer skipped after fast budget");
            return None;
        }
    };
    match stream.get_local_endpoint().await {
        Ok(endpoint) => {
            emit_event("webrtc offer prepared");
            Some((stream, endpoint))
        }
        Err(_) => {
            emit_event("webrtc offer unavailable reason=local_endpoint_failed raw_redacted=true");
            stream.close().await;
            None
        }
    }
}

struct PendingWebRtcGuard(Option<WebRTCStream>);

impl Drop for PendingWebRtcGuard {
    fn drop(&mut self) {
        let Some(stream) = self.0.take() else { return; };
        // The guard is owned by the connection future, including its timeout
        // and cancellation paths. Closing is asynchronous and must not block
        // the winning transport or leave an unused peer connection active.
        if let Ok(handle) = tokio::runtime::Handle::try_current() {
            handle.spawn(async move { stream.close().await; });
        }
    }
}

fn punch_packet(tag: &[u8; 4], transaction: u64) -> [u8; PUNCH_PACKET_LEN] {
    let mut packet = [0_u8; PUNCH_PACKET_LEN];
    packet[..4].copy_from_slice(tag);
    packet[4..].copy_from_slice(&transaction.to_le_bytes());
    packet
}

fn punch_transaction(packet: &[u8], tag: &[u8; 4]) -> Option<u64> {
    if packet.len() != PUNCH_PACKET_LEN || packet[..4] != tag[..] {
        return None;
    }
    packet[4..].try_into().ok().map(u64::from_le_bytes)
}

async fn punch_udp(socket: Arc<UdpSocket>) -> hbb_common::ResultType<()> {
    let transaction =
        ((hbb_common::time_based_rand() as u64) << 32) | hbb_common::time_based_rand() as u64;
    let probe = punch_packet(&PUNCH_PROBE, transaction);
    let mut buf = [0_u8; 1500];
    while socket.try_recv(&mut buf).is_ok() {}
    let deadline = Instant::now() + Duration::from_secs(3);
    let mut retry = Duration::from_millis(20);
    loop {
        socket.send(&probe).await.ok();
        let remaining = deadline.saturating_duration_since(Instant::now());
        if remaining.is_zero() {
            hbb_common::bail!("UDP punch timeout");
        }
        match tokio::time::timeout(std::cmp::min(retry, remaining), socket.recv(&mut buf)).await {
            Ok(Ok(size)) => {
                if punch_transaction(&buf[..size], &PUNCH_ACK) == Some(transaction) {
                    return Ok(());
                }
                if let Some(peer_transaction) = punch_transaction(&buf[..size], &PUNCH_PROBE) {
                    socket
                        .send(&punch_packet(&PUNCH_ACK, peer_transaction))
                        .await
                        .ok();
                } else if size > 0 {
                    return Ok(());
                }
            }
            Ok(Err(_)) => tokio::time::sleep(Duration::from_millis(10)).await,
            Err(_) => {}
        }
        retry = std::cmp::min(retry.mul_f64(1.5), Duration::from_millis(200));
    }
}

async fn connect_udp_kcp(
    socket: Arc<UdpSocket>,
    label: &'static str,
    timeout_ms: u64,
) -> hbb_common::ResultType<ConnectedTransport> {
    punch_udp(socket.clone()).await?;
    let (kcp, stream) = KcpStream::connect(socket, Duration::from_millis(timeout_ms)).await?;
    Ok(ConnectedTransport {
        stream,
        kcp: Some(kcp),
        label,
        route: 1,
        transport: if label == "IPv6/KCP" {
            TRANSPORT_IPV6_KCP
        } else {
            TRANSPORT_UDP_KCP
        },
    })
}

async fn connect_direct_transports(
    tcp_peer: Option<SocketAddr>,
    local_addr: SocketAddr,
    timeout_ms: u64,
    udp: Option<Arc<UdpSocket>>,
    ipv6: Option<Arc<UdpSocket>>,
    webrtc: Option<WebRTCStream>,
    webrtc_route: i32,
    policy: GameTransportPolicy,
) -> Result<ConnectedTransport, String> {
    let udp_available = udp.is_some() || ipv6.is_some();
    let fallback_delay = game_candidate_delay_ms(policy, udp_available, false);
    emit_event(&format!("game_transport phase=candidate_policy policy={} udp_available={} fallback_delay_ms={}",
        policy.label(), udp_available, fallback_delay));
    let mut attempts: Vec<BoxFuture<'static, hbb_common::ResultType<ConnectedTransport>>> =
        Vec::new();
    if let Some(peer) = tcp_peer {
        attempts.push(
            trace_direct_candidate("tcp", async move {
                if fallback_delay > 0 { tokio::time::sleep(Duration::from_millis(fallback_delay)).await; }
                let stream = connect_direct_peer(peer, local_addr, timeout_ms).await?;
                Ok(ConnectedTransport {
                    stream,
                    kcp: None,
                    label: "TCP",
                    route: 1,
                    transport: TRANSPORT_TCP,
                })
            })
            .boxed(),
        );
    }
    if let Some(socket) = udp {
        attempts.push(trace_direct_candidate("udp_kcp", connect_udp_kcp(socket, "UDP/KCP", timeout_ms)).boxed());
    }
    if let Some(socket) = ipv6 {
        attempts.push(trace_direct_candidate("ipv6_kcp", connect_udp_kcp(socket, "IPv6/KCP", timeout_ms)).boxed());
    }
    if let Some(mut stream) = webrtc {
        attempts.push(
            trace_direct_candidate("webrtc", async move {
                if fallback_delay > 0 { tokio::time::sleep(Duration::from_millis(fallback_delay)).await; }
                stream.wait_connected(WEBRTC_CONNECT_TIMEOUT).await?;
                Ok(ConnectedTransport {
                    stream: Stream::WebRTC(stream),
                    kcp: None,
                    label: "WebRTC",
                    route: webrtc_route,
                    transport: TRANSPORT_WEBRTC,
                })
            })
            .boxed(),
        );
    }
    if attempts.is_empty() {
        return Err("no direct transport candidate".to_string());
    }
    select_ok(attempts)
        .await
        .map(|(winner, _)| winner)
        .map_err(|error| error.to_string())
}

async fn trace_direct_candidate(
    kind: &'static str,
    candidate: impl std::future::Future<Output = hbb_common::ResultType<ConnectedTransport>>,
) -> hbb_common::ResultType<ConnectedTransport> {
    let started = Instant::now();
    emit_event(&format!("rv_diag phase=direct_attempt kind={} action=start", kind));
    let result = candidate.await;
    emit_event(&format!("rv_diag phase=direct_attempt kind={} outcome={} elapsed_ms={}",
        kind, if result.is_ok() { "connected" } else { "failed" }, started.elapsed().as_millis()));
    result
}

async fn send_punch_request(
    conn: &mut Stream,
    request: &RendezvousMessage,
    allow_config_updates: bool,
) -> Result<Option<RendezvousMessage>, i32> {
    for (index, reply_timeout) in PUNCH_REPLY_TIMEOUTS.into_iter().enumerate() {
        let attempt = index + 1;
        let started = Instant::now();
        if let Err(error) = conn.send(request).await {
            let kind = error.downcast_ref::<std::io::Error>().map(|e| format!("{:?}", e.kind()))
                .unwrap_or_else(|| "transport_error".into());
            emit_event(&format!("punch request send failed attempt={attempt} kind={kind} raw_redacted=true"));
            return Err(-2);
        }
        emit_event(&format!(
            "punch request sent attempt={attempt}/{} token_attached={}",
            PUNCH_REPLY_TIMEOUTS.len(), !request.punch_hole_request().token.is_empty()
        ));
        emit_event(&format!("rv_diag phase=punch action=wait_response attempt={attempt}"));
        match next_punch_response(conn, reply_timeout, allow_config_updates).await? {
            Some(response) => {
                emit_event(&format!("rv_diag phase=punch action=received attempt={} elapsed_ms={}",
                    attempt, started.elapsed().as_millis()));
                return Ok(Some(response));
            }
            None => emit_event(&format!("rv_diag phase=punch action=timeout attempt={} elapsed_ms={}",
                attempt, started.elapsed().as_millis())),
        }
    }
    Ok(None)
}

// Retry only transport failures. The UI already performs bounded fresh-session
// retries on a response timeout; duplicating that budget here would multiply
// user-visible wait time. A refusal or invalid response is returned to the
// normal response handler, not converted
// into a retry or an insecure direct/relay connection. The winning socket must
// be returned because TCP hole punching reuses its local endpoint.
async fn send_punch_with_recovery(
    initial: Stream, endpoint: &str, key: &str, request: &RendezvousMessage,
    allow_config_updates: bool, session_id: u64, current_session: &AtomicU64,
) -> Result<(Stream, RendezvousMessage), i32> {
    let started = Instant::now();
    let has_token = !request.punch_hole_request().token.is_empty();
    let has_offer = !request.punch_hole_request().webrtc_sdp_offer.is_empty();
    let require_secure = initial.is_secured() || has_token || has_offer;
    let mut current_path = rendezvous_stream_transport(&initial);
    let mut require_tls = current_path == RendezvousTransport::WebSocketTls;
    let mut stream = Some(initial);
    let mut last_error = -28;

    for attempt in 1..=(PUNCH_RECOVERY_MAX_RETRIES + 1) {
        if current_session.load(Ordering::SeqCst) != session_id {
            emit_event("rv_diag phase=punch_recovery outcome=cancelled");
            return Err(-19);
        }
        if attempt > 1 {
            tokio::time::sleep(Duration::from_millis(PUNCH_RECOVERY_DELAYS_MS[attempt - 2])).await;
            if current_session.load(Ordering::SeqCst) != session_id {
                emit_event("rv_diag phase=punch_recovery outcome=cancelled");
                return Err(-19);
            }
            emit_event(&format!("rv_diag phase=punch_recovery action=reconnect attempt={attempt} tls_required={} message_security_required={}",
                require_tls, require_secure));
            let Some(mut replacement) = connect_punch_retry(endpoint, current_path, require_tls, attempt).await else {
                emit_event(&format!("rv_diag phase=punch_recovery action=reconnect_result attempt={attempt} outcome=connect_failed"));
                continue;
            };
            current_path = rendezvous_stream_transport(&replacement);
            // Once a TLS transport has been selected, a later retry may not
            // silently fall back to plaintext even when the first path was TCP.
            require_tls |= current_path == RendezvousTransport::WebSocketTls;
            if require_secure {
                let context = if has_token { RendezvousHandshakeContext::Account }
                    else { RendezvousHandshakeContext::WebRtc };
                emit_event(&format!("rv_diag phase=punch_recovery action=authenticate attempt={attempt} path={}", current_path.label()));
                if let Err(error) = secure_rendezvous_connection(&mut replacement, key, context).await {
                    last_error = error.connection_result();
                    emit_event(&format!("rv_diag phase=punch_recovery action=authenticate_result attempt={attempt} outcome={} transient={} token_sent=false",
                        error.as_str(), error.is_transient()));
                    if !error.is_transient() {
                        return Err(last_error);
                    }
                    continue;
                }
            }
            stream = Some(replacement);
        }
        let Some(mut candidate) = stream.take() else { return Err(last_error); };
        if require_secure && !candidate.is_secured() {
            emit_event("rv_diag phase=punch_recovery outcome=unsecured_request_blocked token_sent=false");
            return Err(-33);
        }
        if current_session.load(Ordering::SeqCst) != session_id {
            emit_event("rv_diag phase=punch_recovery outcome=cancelled");
            return Err(-19);
        }
        emit_event(&format!("rv_diag phase=punch_recovery action=send attempt={attempt} path={} family={} encrypted={} tls={}",
            current_path.label(), if candidate.local_addr().is_ipv4() { "ipv4" } else { "ipv6" },
            candidate.is_secured(), require_tls));
        let mut attempt_request = request.clone();
        if matches!(current_path, RendezvousTransport::WebSocket | RendezvousTransport::WebSocketTls) {
            // Like the official WebSocket path, classic socket punching cannot
            // reuse this signaling connection. Request a relay instead; a
            // separately protected WebRTC offer may still negotiate its own path.
            let punch = attempt_request.mut_punch_hole_request();
            punch.force_relay = true;
            // Older hbbs releases forward nat_type but do not understand the
            // newer force_relay field. Match upstream's symmetric-NAT marker so
            // the controlled peer also requests relay on those servers.
            punch.nat_type = NatType::SYMMETRIC.into();
            punch.udp_port = 0;
            punch.socket_addr_v6.clear();
            emit_event("rv_diag phase=punch_recovery action=relay_requested reason=websocket_signaling");
        }
        match send_punch_request(&mut candidate, &attempt_request, allow_config_updates).await {
            Ok(Some(response)) => {
                if current_session.load(Ordering::SeqCst) != session_id {
                    emit_event("rv_diag phase=punch_recovery outcome=cancelled");
                    return Err(-19);
                }
                emit_event(&format!("rv_diag phase=punch_recovery outcome=response attempt={attempt} path={} elapsed_ms={}",
                    current_path.label(), started.elapsed().as_millis()));
                return Ok((candidate, response));
            }
            Ok(None) => {
                emit_event(&format!("rv_diag phase=punch_recovery outcome=timeout attempt={attempt} owner=session_retry"));
                return Err(-7);
            }
            Err(error @ (-2 | -28)) => {
                last_error = error;
                emit_event(&format!("rv_diag phase=punch_recovery action=retry_decision attempt={attempt} reason={}",
                    if error == -2 { "send_error" } else { "receive_closed_or_error" }));
            }
            Err(error) => {
                emit_event(&format!("rv_diag phase=punch_recovery outcome=terminal attempt={attempt} category=protocol_error"));
                return Err(error);
            }
        }
        // Drop this exact socket before retrying: reusing its closed connection
        // or local punch endpoint would not create a valid new attempt.
        drop(candidate);
    }
    emit_event(&format!("rv_diag phase=punch_recovery outcome=exhausted attempts={} elapsed_ms={}",
        PUNCH_RECOVERY_MAX_RETRIES + 1, started.elapsed().as_millis()));
    Err(last_error)
}

// Keep the original per-attempt deadline while consuming known side-band ICE
// messages. Never treat a candidate (or its untrusted contents) as a punch
// response, and never downgrade authentication or encryption to recover.
async fn next_punch_response(
    conn: &mut Stream,
    timeout_ms: u64,
    allow_config_updates: bool,
) -> Result<Option<RendezvousMessage>, i32> {
    let deadline = tokio::time::Instant::now() + Duration::from_millis(timeout_ms);
    let mut ignored_ice = 0usize;
    loop {
        let remaining = deadline.saturating_duration_since(tokio::time::Instant::now());
        if remaining.is_zero() {
            emit_event("rv_diag phase=punch action=deadline");
            return Ok(None);
        }
        let remaining_ms = remaining.as_millis().clamp(1, u64::MAX as u128) as u64;
        let response = next_rendezvous_checked(
            conn, remaining_ms, allow_config_updates, RendezvousPhase::Punch,
        ).await.map_err(|_| -28)?;
        let Some(message) = response else { return Ok(None); };
        if matches!(&message.union, Some(rendezvous_message::Union::IceCandidate(_))) {
            ignored_ice += 1;
            if ignored_ice <= MAX_RENDEZVOUS_DIAGNOSTIC_EVENTS {
                emit_event("rv_diag phase=punch kind=ice_candidate action=ignore_unsupported_trickle");
            } else if ignored_ice == MAX_RENDEZVOUS_DIAGNOSTIC_EVENTS + 1 {
                emit_event("rv_diag phase=punch kind=ice_candidate action=further_logs_suppressed");
            }
            if ignored_ice >= MAX_IGNORED_PUNCH_ICE {
                emit_event("rv_diag phase=punch kind=ice_candidate action=limit_exceeded");
                return Err(-5);
            }
            continue;
        }
        return Ok(Some(message));
    }
}

async fn detect_nat_type(server: &str, public_server: bool) -> NatType {
    let cached = NatType::from_i32(Config::get_nat_type()).unwrap_or(NatType::UNKNOWN_NAT);
    if cached != NatType::UNKNOWN_NAT {
        return cached;
    }
    let mut request = RendezvousMessage::new();
    request.set_test_nat_request(TestNatRequest {
        serial: Config::get_serial(),
        ..Default::default()
    });
    let mut ports = [0_i32; 2];
    let mut local_addr = None;
    for (index, endpoint) in [server.to_string(), online_query_addr(server)]
        .into_iter()
        .enumerate()
    {
        let Ok(mut socket) = connect_tcp_local(endpoint, local_addr, NAT_PROBE_TIMEOUT).await
        else {
            emit_event("nat probe unavailable");
            return NatType::UNKNOWN_NAT;
        };
        if index == 0 {
            local_addr = Some(socket.local_addr());
        }
        if socket.send(&request).await.is_err() {
            return NatType::UNKNOWN_NAT;
        }
        let Some(response) = next_rendezvous_for_phase(&mut socket, NAT_PROBE_TIMEOUT, false, RendezvousPhase::Nat).await else {
            return NatType::UNKNOWN_NAT;
        };
        let Some(rendezvous_message::Union::TestNatResponse(response)) = response.union else {
            return NatType::UNKNOWN_NAT;
        };
        ports[index] = response.port;
        if public_server {
            if let Some(update) = response.cu.as_ref() {
                apply_rendezvous_config_update(update);
            }
        }
    }
    let detected = if ports[0] > 0 && ports[1] > 0 {
        if ports[0] == ports[1] {
            NatType::ASYMMETRIC
        } else {
            NatType::SYMMETRIC
        }
    } else {
        NatType::UNKNOWN_NAT
    };
    if detected != NatType::UNKNOWN_NAT {
        Config::set_nat_type(detected.value());
    }
    emit_event(&format!("nat probe completed type={}", detected.value()));
    detected
}

fn apply_rendezvous_config_update(update: &hbb_common::rendezvous_proto::ConfigUpdate) {
    if !update.rendezvous_servers.is_empty() {
        Config::set_option(
            "rendezvous-servers".to_string(),
            update.rendezvous_servers.join(","),
        );
    }
    Config::set_serial(update.serial);
    emit_event(&format!(
        "rendezvous configuration updated serial={} servers={}",
        update.serial,
        update.rendezvous_servers.len()
    ));
}

fn log_rendezvous_refusal(source: &str, reason: &str) {
    emit_event(&format!("rendezvous rejected source={} category={} detail={} reason_bytes={} raw_redacted=true",
        source, classify_rendezvous_refusal(reason), refusal_diagnostics::detail(reason), reason.len()));
}

fn classify_rendezvous_refusal(reason: &str) -> &'static str {
    if reason.is_empty() {
        return "none";
    }
    let reason = reason.to_ascii_lowercase();
    if reason.contains("version") || reason.contains("update") || reason.contains("old client") {
        "client_version"
    } else if reason.contains("license") || reason.contains("licence") || reason.contains("key") {
        "server_key"
    } else if reason.contains("token") || reason.contains("auth") || reason.contains("login") {
        "authentication"
    } else if reason.contains("rate") || reason.contains("frequent") || reason.contains("limit") {
        "rate_limit"
    } else if reason.contains("deny") || reason.contains("forbid") || reason.contains("block") {
        "policy"
    } else if reason.contains("busy")
        || reason.contains("overload")
        || reason.contains("unavailable")
    {
        "server_busy"
    } else {
        "other"
    }
}

fn adaptive_direct_timeout(
    is_local: bool,
    peer_nat_type: NatType,
    local_nat_type: NatType,
    relay_available: bool,
    recent_direct_failures: u8,
    punch_elapsed_ms: u64,
) -> u64 {
    if is_local || peer_nat_type == NatType::SYMMETRIC {
        return LOCAL_DIRECT_CONNECT_TIMEOUT;
    }
    if !relay_available {
        return punch_elapsed_ms.saturating_mul(6)
            .clamp(DIRECT_ONLY_CONNECT_TIMEOUT, ADAPTIVE_DIRECT_ONLY_MAX_TIMEOUT);
    }
    // Like upstream, use observed punch latency, NAT types and recent
    // failures. Keep explicit bounds so slow or forged timing never consumes
    // the entire connection deadline before an available relay can be used.
    if peer_nat_type == NatType::ASYMMETRIC && local_nat_type == NatType::SYMMETRIC {
        return LOCAL_DIRECT_CONNECT_TIMEOUT;
    }
    let factor = if recent_direct_failures > 0 { 3 } else { 6 };
    let max = if recent_direct_failures > 0 { ADAPTIVE_DIRECT_RETRY_MAX_TIMEOUT }
        else { ADAPTIVE_DIRECT_MAX_TIMEOUT };
    let estimate = punch_elapsed_ms.saturating_mul(factor);
    let estimate = if peer_nat_type == NatType::ASYMMETRIC && local_nat_type == NatType::ASYMMETRIC
        && recent_direct_failures == 0 { estimate.max(DIRECT_CONNECT_TIMEOUT) } else { estimate };
    estimate.clamp(LOCAL_DIRECT_CONNECT_TIMEOUT, max)
}

fn peer_route_history_key(peer: &str) -> String {
    Sha256::digest(peer.trim().as_bytes())[..12]
        .iter()
        .map(|byte| format!("{byte:02x}"))
        .collect()
}

fn load_peer_route_history() -> BTreeMap<String, PeerRouteRecord> {
    serde_json::from_str(&Config::get_option(PEER_ROUTE_HISTORY_OPTION)).unwrap_or_default()
}

fn prune_peer_route_history(history: &mut BTreeMap<String, PeerRouteRecord>, now: u64) {
    history.retain(|_, record| {
        record.updated_ms > 0 && now.saturating_sub(record.updated_ms) <= PEER_ROUTE_HISTORY_TTL_MS
    });
    if history.len() <= PEER_ROUTE_HISTORY_MAX_ENTRIES {
        return;
    }
    let mut oldest = history
        .iter()
        .map(|(key, record)| (record.updated_ms, key.clone()))
        .collect::<Vec<_>>();
    oldest.sort_unstable();
    for (_, key) in oldest
        .into_iter()
        .take(history.len() - PEER_ROUTE_HISTORY_MAX_ENTRIES)
    {
        history.remove(&key);
    }
}

fn apply_peer_direct_failure(
    history: &mut BTreeMap<String, PeerRouteRecord>,
    peer_key: String,
    now: u64,
) -> u8 {
    let record = history.entry(peer_key).or_default();
    record.direct_failures = record
        .direct_failures
        .saturating_add(1)
        .min(PEER_ROUTE_HISTORY_MAX_FAILURES);
    record.direct_failure_ms = now;
    record.updated_ms = now;
    record.direct_failures
}

fn apply_peer_route_success(
    history: &mut BTreeMap<String, PeerRouteRecord>,
    peer_key: String,
    route: i32,
    transport: i32,
    now: u64,
) -> PeerRouteRecord {
    let record = history.entry(peer_key).or_default();
    record.route = route;
    record.transport = transport;
    record.updated_ms = now;
    if route == 1 {
        record.direct_failures = 0;
        record.direct_failure_ms = 0;
    }
    record.clone()
}

fn recent_direct_failures(record: Option<&PeerRouteRecord>, now: u64) -> u8 {
    record
        .filter(|record| {
            record.direct_failure_ms > 0
                && now.saturating_sub(record.direct_failure_ms) <= PEER_ROUTE_HISTORY_TTL_MS
        })
        .map(|record| record.direct_failures)
        .unwrap_or(0)
}

fn recent_peer_direct_failures(peer: &str, now: u64) -> u8 {
    let Ok(_guard) = PEER_ROUTE_HISTORY_LOCK.lock() else {
        return 0;
    };
    let history = load_peer_route_history();
    recent_direct_failures(history.get(&peer_route_history_key(peer)), now)
}

fn save_peer_route_history(history: &BTreeMap<String, PeerRouteRecord>) {
    if let Ok(serialized) = serde_json::to_string(history) {
        Config::set_option(PEER_ROUTE_HISTORY_OPTION.to_string(), serialized);
    }
}

fn record_peer_direct_failure(peer: &str, now: u64) {
    let Ok(_guard) = PEER_ROUTE_HISTORY_LOCK.lock() else {
        return;
    };
    let mut history = load_peer_route_history();
    let failures = apply_peer_direct_failure(&mut history, peer_route_history_key(peer), now);
    prune_peer_route_history(&mut history, now);
    save_peer_route_history(&history);
    emit_event(&format!("route history direct_failure count={failures}"));
}

fn record_peer_route_success(peer: &str, route: i32, transport: i32, now: u64) {
    let Ok(_guard) = PEER_ROUTE_HISTORY_LOCK.lock() else {
        return;
    };
    let mut history = load_peer_route_history();
    let record = apply_peer_route_success(
        &mut history,
        peer_route_history_key(peer),
        route,
        transport,
        now,
    );
    prune_peer_route_history(&mut history, now);
    save_peer_route_history(&history);
    emit_event(&format!(
        "route history success route={} transport={} direct_failures={}",
        record.route, record.transport, record.direct_failures
    ));
}

fn with_port(host: &str, port: i32) -> String {
    let host = host.trim();
    if host.starts_with("ws://") || host.starts_with("wss://") {
        return host.to_string();
    }
    if host.is_empty() {
        return format!("127.0.0.1:{port}");
    }
    if host.parse::<SocketAddr>().is_ok() {
        return host.to_string();
    }
    if let Ok(ip) = host.parse::<IpAddr>() {
        return match ip {
            IpAddr::V4(_) => format!("{host}:{port}"),
            IpAddr::V6(_) => format!("[{host}]:{port}"),
        };
    }
    if host.starts_with('[') && host.ends_with(']') {
        return format!("{host}:{port}");
    }
    if host.matches(':').count() == 1 {
        if let Some((_, port_text)) = host.rsplit_once(':') {
            if port_text.parse::<u16>().is_ok() {
                return host.to_string();
            }
        }
    }
    format!("{host}:{port}")
}

fn online_query_addr(server: &str) -> String {
    let rendezvous_addr = default_rendezvous_addr(server);
    if let Ok(mut addr) = rendezvous_addr.parse::<SocketAddr>() {
        if addr.port() > 1 {
            addr.set_port(addr.port() - 1);
        }
        return addr.to_string();
    }
    if let Some((host, port_text)) = rendezvous_addr.rsplit_once(':') {
        if let Ok(port) = port_text.parse::<u16>() {
            if port > 1 {
                return format!("{host}:{}", port - 1);
            }
        }
    }
    with_port(server, 21115)
}

fn rendezvous_message_kind(union: &Option<rendezvous_message::Union>) -> &'static str {
    match union {
        Some(rendezvous_message::Union::RegisterPeer(_)) => "register_peer",
        Some(rendezvous_message::Union::RegisterPeerResponse(_)) => "register_peer_response",
        Some(rendezvous_message::Union::PunchHoleRequest(_)) => "punch_hole_request",
        Some(rendezvous_message::Union::PunchHole(_)) => "punch_hole",
        Some(rendezvous_message::Union::PunchHoleSent(_)) => "punch_hole_sent",
        Some(rendezvous_message::Union::PunchHoleResponse(_)) => "punch_hole_response",
        Some(rendezvous_message::Union::FetchLocalAddr(_)) => "fetch_local_addr",
        Some(rendezvous_message::Union::LocalAddr(_)) => "local_addr",
        Some(rendezvous_message::Union::ConfigureUpdate(_)) => "configure_update",
        Some(rendezvous_message::Union::RegisterPk(_)) => "register_pk",
        Some(rendezvous_message::Union::RegisterPkResponse(_)) => "register_pk_response",
        Some(rendezvous_message::Union::SoftwareUpdate(_)) => "software_update",
        Some(rendezvous_message::Union::RequestRelay(_)) => "request_relay",
        Some(rendezvous_message::Union::RelayResponse(_)) => "relay_response",
        Some(rendezvous_message::Union::TestNatRequest(_)) => "test_nat_request",
        Some(rendezvous_message::Union::TestNatResponse(_)) => "test_nat_response",
        Some(rendezvous_message::Union::PeerDiscovery(_)) => "peer_discovery",
        Some(rendezvous_message::Union::OnlineRequest(_)) => "online_request",
        Some(rendezvous_message::Union::OnlineResponse(_)) => "online_response",
        Some(rendezvous_message::Union::KeyExchange(_)) => "key_exchange",
        Some(rendezvous_message::Union::Hc(_)) => "hc",
        Some(rendezvous_message::Union::HttpProxyRequest(_)) => "http_proxy_request",
        Some(rendezvous_message::Union::HttpProxyResponse(_)) => "http_proxy_response",
        Some(rendezvous_message::Union::IceCandidate(_)) => "ice_candidate",
        Some(_) => "unknown",
        None => "none",
    }
}

// Only fixed response types and the presence of a signature are recorded;
// neither identity bytes nor the server response are written to diagnostics.
fn log_peer_signature_response(context: &'static str, union: &Option<rendezvous_message::Union>) {
    let present = match union {
        Some(rendezvous_message::Union::PunchHoleResponse(response)) => !response.pk.is_empty(),
        Some(rendezvous_message::Union::RelayResponse(response)) => !response.pk().is_empty(),
        _ => false,
    };
    emit_event(&format!("rv_diag phase=peer_identity context={context} response={} signature_present={present}",
        rendezvous_message_kind(union)));
}

fn should_skip_rendezvous_message(union: &Option<rendezvous_message::Union>) -> bool {
    matches!(
        union,
        Some(rendezvous_message::Union::KeyExchange(_))
            | Some(rendezvous_message::Union::SoftwareUpdate(_))
            | Some(rendezvous_message::Union::Hc(_))
    )
}

async fn next_rendezvous(conn: &mut Stream, timeout: u64) -> Option<RendezvousMessage> {
    next_rendezvous_with_updates(conn, timeout, false).await
}

#[derive(Clone, Copy)]
enum RendezvousPhase { Generic, Punch, FilePunch, Relay, Online, Nat }

impl RendezvousPhase {
    fn as_str(self) -> &'static str {
        match self {
            Self::Generic => "generic",
            Self::Punch => "punch",
            Self::FilePunch => "file_punch",
            Self::Relay => "relay",
            Self::Online => "online",
            Self::Nat => "nat",
        }
    }
}

// Only fixed enum-derived names and boolean/count metadata enter exported logs.
// In particular, never format the protobuf object or a remote field value here.
fn log_rendezvous_observation(
    phase: RendezvousPhase, kind: &'static str, action: &'static str,
    unknown_fields: bool, observed: &mut usize,
) {
    if action == "deliver" || *observed < MAX_RENDEZVOUS_DIAGNOSTIC_EVENTS {
        emit_event(&format!("rv_diag phase={} kind={} action={} unknown_fields={}",
            phase.as_str(), kind, action, unknown_fields));
    } else if *observed == MAX_RENDEZVOUS_DIAGNOSTIC_EVENTS {
        emit_event(&format!("rv_diag phase={} action=further_logs_suppressed", phase.as_str()));
    }
    *observed = observed.saturating_add(1);
}

async fn next_rendezvous_with_updates(
    conn: &mut Stream,
    timeout: u64,
    allow_config_updates: bool,
) -> Option<RendezvousMessage> {
    next_rendezvous_for_phase(conn, timeout, allow_config_updates, RendezvousPhase::Generic).await
}

async fn next_rendezvous_for_phase(
    conn: &mut Stream, timeout: u64, allow_config_updates: bool, phase: RendezvousPhase,
) -> Option<RendezvousMessage> {
    next_rendezvous_checked(conn, timeout, allow_config_updates, phase).await.ok().flatten()
}

async fn next_rendezvous_checked(
    conn: &mut Stream,
    timeout: u64,
    allow_config_updates: bool,
    phase: RendezvousPhase,
) -> Result<Option<RendezvousMessage>, ()> {
    let deadline = tokio::time::Instant::now() + Duration::from_millis(timeout);
    let mut observed = 0usize;
    match tokio::time::timeout_at(deadline, async {
        loop {
            let bytes = match conn.next().await {
                Some(Ok(bytes)) => bytes,
                Some(Err(error)) => {
                    emit_event(&format!("rendezvous receive failed kind={:?} raw_redacted=true", error.kind()));
                    emit_event(&format!("rv_diag phase={} action=receive_error", phase.as_str()));
                    return Err(());
                }
                None => {
                    emit_event("rendezvous receive failed kind=eof raw_redacted=true");
                    emit_event(&format!("rv_diag phase={} action=eof", phase.as_str()));
                    return Err(());
                }
            };
            if bytes.is_empty() {
                log_rendezvous_observation(phase, "heartbeat", "skip", false, &mut observed);
                continue;
            }
            match RendezvousMessage::parse_from_bytes(&bytes) {
                Ok(msg) => {
                    let kind = rendezvous_message_kind(&msg.union);
                    let unknown_fields = msg.special_fields().unknown_fields().iter().next().is_some();
                    if let Some(rendezvous_message::Union::ConfigureUpdate(update)) =
                        msg.union.as_ref()
                    {
                        log_rendezvous_observation(phase, kind, "skip", unknown_fields, &mut observed);
                        if allow_config_updates {
                            apply_rendezvous_config_update(update);
                        } else {
                            emit_event("skip rendezvous message kind=configure_update");
                        }
                        continue;
                    }
                    if should_skip_rendezvous_message(&msg.union) {
                        log_rendezvous_observation(phase, kind, "skip", unknown_fields, &mut observed);
                        emit_event(&format!("skip rendezvous message kind={kind}"));
                        continue;
                    }
                    // Punch ICE is logged, with its own aggregate limit, by the
                    // side-band handler rather than once more for every packet.
                    if !matches!((phase, &msg.union),
                        (RendezvousPhase::Punch, Some(rendezvous_message::Union::IceCandidate(_)))) {
                        log_rendezvous_observation(phase, kind, "deliver", unknown_fields, &mut observed);
                    }
                    emit_event(&format!("rendezvous message kind={kind}"));
                    return Ok(Some(msg));
                }
                Err(_) => {
                    log_rendezvous_observation(phase, "parse_error", "skip", false, &mut observed);
                    emit_event(&format!(
                        "rendezvous parse failed len={} raw_redacted=true",
                        bytes.len()
                    ));
                }
            }
        }
    }).await {
        Ok(result) => result,
        Err(_) => {
            emit_event("rendezvous receive timeout");
            emit_event(&format!("rv_diag phase={} action=timeout", phase.as_str()));
            Ok(None)
        }
    }
}

async fn connect_direct_peer(
    addr: SocketAddr,
    local: SocketAddr,
    timeout: u64,
) -> hbb_common::ResultType<Stream> {
    // Reuse the punch-hole port, but don't force IPv4 peers through an
    // unrelated IPv6 socket and external nip.io DNS on dual-stack Wi-Fi.
    let deadline = tokio::time::Instant::now() + Duration::from_millis(timeout);
    let attempt = async {
        if addr.is_ipv4() != local.is_ipv4() {
            let mut matching = hbb_common::config::Config::get_any_listen_addr(addr.is_ipv4());
            matching.set_port(local.port());
            if let Ok(Ok(stream)) = tokio::time::timeout(
                Duration::from_millis(timeout / 2),
                connect_tcp_local(addr, Some(matching), timeout / 2),
            )
            .await
            {
                emit_event("direct peer address-family fallback connected");
                return Ok(stream);
            }
        }
        connect_tcp_local(addr, Some(local), timeout).await
    };
    tokio::time::timeout_at(deadline, attempt).await?
}

#[cfg(test)]
async fn connect_file_stream(config: &ConnectionConfig) -> Result<Stream, String> {
    connect_file_stream_with_scope(config).await.map(|(stream, _)| stream)
}

async fn connect_file_stream_with_scope(config: &ConnectionConfig) -> Result<(Stream, VerifiedPeer), String> {
    if let Some(address) = direct_peer_endpoint(&config.peer).map_err(str::to_string)? {
        if INSECURE_SESSION_REASON.load(Ordering::SeqCst) != INSECURE_DIRECT_ENDPOINT {
            emit_event("rv_diag phase=file_peer_security mode=direct_endpoint outcome=consent_required");
            return Err("direct endpoint requires unencrypted approval".to_string());
        }
        return connect_direct_endpoint(address)
            .await
            .map(|stream| (stream, VerifiedPeer::default()))
            .map_err(|_| "direct endpoint connection failed".to_string());
    }
    let mut rendezvous = connect_transport_endpoint(
        config.rendezvous_addr.clone(),
        EndpointRole::Rendezvous,
        SERVER_CONNECT_TIMEOUT,
    )
    .await
    .map_err(|error| error.to_string())?;
    let account_token = api_account::token_for(&config.rendezvous_addr, &config.key, config.public_server);
    if !account_token.is_empty() {
        rendezvous = secure_rendezvous_with_retry(rendezvous, &config.rendezvous_addr, &config.key,
            RendezvousHandshakeContext::FileAccount).await
            .map_err(|_| "账号连接认证需要安全的 ID 服务器通道，令牌未发送".to_string())?;
        emit_event("file account rendezvous encryption ready");
    }
    let mut request = punch_hole_request(
        &config.peer,
        &config.key,
        ConnType::FILE_TRANSFER,
        false,
        NatType::from_i32(Config::get_nat_type()).unwrap_or(NatType::UNKNOWN_NAT),
        0,
        Vec::new(),
        String::new(),
    );
    if !account_token.is_empty() && !rendezvous.is_secured() {
        return Err("账号连接认证需要安全的 ID 服务器通道，令牌未发送".to_string());
    }
    api_account::attach(&mut request, &account_token);
    rendezvous
        .send(&request)
        .await
        .map_err(|error| error.to_string())?;
    emit_event(&format!("file punch request sent token_attached={}", !account_token.is_empty()));
    let local_addr = rendezvous.local_addr();
    let response = next_rendezvous_for_phase(&mut rendezvous, RENDEZVOUS_REPLY_TIMEOUT, false, RendezvousPhase::FilePunch)
        .await
        .ok_or_else(|| "文件传输连接超时".to_string())?;
    log_peer_signature_response("file", &response.union);
    let mut peer_addr = None;
    let relay: String;
    let mut signed_id_pk = Vec::new();
    let mut is_local = false;
    if let Some(rendezvous_message::Union::RelayResponse(response)) = response.union {
        if !response.refuse_reason.is_empty() {
            log_rendezvous_refusal("file_relay", &response.refuse_reason);
            return Err(format!("文件连接被服务器拒绝：{}", refusal_diagnostics::detail(&response.refuse_reason)));
        }
        signed_id_pk = response.pk().to_vec();
        relay = negotiated_relay("file_relay_response", &response.relay_server, &config.relay_override);
        if relay.is_empty() || response.uuid.is_empty() {
            return Err("文件中继信息不完整".to_string());
        }
        let mut stream = create_relay_with_type(
            &config.peer,
            &response.uuid,
            &relay,
            &config.key,
            local_addr.is_ipv4(),
            ConnType::FILE_TRANSFER,
        )
        .await
        .map_err(|error| error.to_string())?;
        let encrypted = secure_peer_connection(
            &config.peer,
            &signed_id_pk,
            &config.key,
            &mut stream,
            INSECURE_SESSION_REASON.load(Ordering::SeqCst),
        )
        .await
        .map_err(|error| error.to_string())?;
        return Ok((stream, verified_peer(config, &signed_id_pk, encrypted)));
    } else {
        match response.union {
            Some(rendezvous_message::Union::PunchHoleResponse(response)) => {
                is_local = response.is_local();
                if !response.other_failure.is_empty() {
                    log_rendezvous_refusal("file_punch", &response.other_failure);
                    return Err(format!("文件连接被服务器拒绝：{}", refusal_diagnostics::detail(&response.other_failure)));
                }
                signed_id_pk = response.pk.to_vec();
                if !response.socket_addr.is_empty() {
                    peer_addr = Some(AddrMangle::decode(&response.socket_addr));
                }
                relay = negotiated_relay("file_punch", &response.relay_server, &config.relay_override);
            }
            Some(rendezvous_message::Union::PunchHole(response)) => {
                if !response.socket_addr.is_empty() {
                    peer_addr = Some(AddrMangle::decode(&response.socket_addr));
                }
                relay = negotiated_relay("file_punch", &response.relay_server, &config.relay_override);
            }
            _ => return Err("文件传输握手响应无效".to_string()),
        }
    }

    drop(rendezvous);

    let mut stream = if let Some(address) = peer_addr {
        let direct_timeout = if is_local {
            LOCAL_DIRECT_CONNECT_TIMEOUT
        } else {
            DIRECT_CONNECT_TIMEOUT
        };
        match connect_direct_peer(address, local_addr, direct_timeout).await {
            Ok(stream) => stream,
            Err(_) if !relay.is_empty() => request_relay_with_type(
                &config.peer,
                &relay,
                &config.rendezvous_addr,
                !signed_id_pk.is_empty(),
                &config.key,
                &account_token,
                ConnType::FILE_TRANSFER,
                false,
            )
            .await
            .map_err(|error| error.to_string())?,
            Err(error) => return Err(error.to_string()),
        }
    } else if !relay.is_empty() {
        request_relay_with_type(
            &config.peer,
            &relay,
            &config.rendezvous_addr,
            !signed_id_pk.is_empty(),
            &config.key,
            &account_token,
            ConnType::FILE_TRANSFER,
            false,
        )
        .await
        .map_err(|error| error.to_string())?
    } else {
        return Err("远端没有可用的文件传输路径".to_string());
    };
    let encrypted = secure_peer_connection(
        &config.peer,
        &signed_id_pk,
        &config.key,
        &mut stream,
        INSECURE_SESSION_REASON.load(Ordering::SeqCst),
    )
    .await
    .map_err(|error| error.to_string())?;
    Ok((stream, verified_peer(config, &signed_id_pk, encrypted)))
}

// The host advertises the relay it is prepared to join. An outgoing client
// cannot move that pairing to a locally configured hbbr (including on retry).
// Never synthesize an offer when hbbs returned only a refusal or a direct path.
fn negotiated_relay(phase: &'static str, offered: &str, configured: &str) -> String {
    let offered = offered.trim();
    let configured = configured.trim();
    let differs = !configured.is_empty() && !offered.is_empty()
        && !configured.eq_ignore_ascii_case(offered);
    emit_event(&format!(
        "rv_diag phase={phase} action=relay_selection offered={} configured={} differs={differs}",
        !offered.is_empty(), !configured.is_empty()
    ));
    offered.to_owned()
}

async fn request_relay(
    peer: &str,
    relay_server: &str,
    rendezvous_server: &str,
    secure: bool,
    key: &str,
    token: &str,
    require_tls: bool,
) -> Result<Stream, hbb_common::anyhow::Error> {
    request_relay_with_type(
        peer,
        relay_server,
        rendezvous_server,
        secure,
        key,
        token,
        ConnType::DEFAULT_CONN,
        require_tls,
    )
    .await
}

async fn request_relay_with_type(
    peer: &str,
    relay_server: &str,
    rendezvous_server: &str,
    secure: bool,
    key: &str,
    token: &str,
    conn_type: ConnType,
    require_tls: bool,
) -> Result<Stream, hbb_common::anyhow::Error> {
    let mut last_error = "relay request timeout".to_string();

    for attempt in 1..=3 {
        // hbbs pairs every retry by a fresh source socket and UUID. Reusing the
        // first rendezvous socket can leave a valid peer waiting on another
        // relay slot, which is why the official clients reconnect per attempt.
        let connection = if require_tls {
            let (mut alternate, same) = rendezvous_retry_target_groups(
                rendezvous_server, RendezvousTransport::WebSocketTls, true,
            );
            alternate.extend(same);
            connect_rendezvous_candidate_group(alternate, true, attempt,
                "relay_rendezvous", SERVER_CONNECT_TIMEOUT).await
        } else {
            connect_transport_endpoint(
                rendezvous_server.to_string(), EndpointRole::Rendezvous, SERVER_CONNECT_TIMEOUT,
            ).await.ok()
        };
        let mut rv_conn = match connection {
            Some(conn) => conn,
            None => {
                last_error = "relay rendezvous transport failed".to_string();
                emit_event(&format!("rv_diag phase=relay_rendezvous outcome=connect_failed attempt={attempt} tls_required={require_tls}"));
                continue;
            }
        };
        if !token.is_empty() {
            if require_tls {
                // The generic handshake hedge may pick a different transport.
                // Do not let it replace a TLS-only rendezvous connection.
                if let Err(error) = secure_rendezvous_connection(&mut rv_conn, key,
                    RendezvousHandshakeContext::RelayAccount).await {
                    if error.is_transient() {
                        last_error = "relay rendezvous authentication transport failed".to_string();
                        continue;
                    }
                    return Err(error.into());
                }
            } else {
                rv_conn = secure_rendezvous_with_retry(rv_conn, rendezvous_server, key,
                    RendezvousHandshakeContext::RelayAccount).await?;
            }
            if !rv_conn.is_secured() {
                hbb_common::bail!("account relay channel was not secured");
            }
        }
        let ipv4 = rv_conn.local_addr().is_ipv4();
        let uuid = Uuid::new_v4().to_string();
        emit_event(&format!(
            "relay request attempt={attempt}/3 secure={secure} token_set={} conn_type={}",
            !token.is_empty(),
            conn_type.value()
        ));

        let mut req = RendezvousMessage::new();
        req.set_request_relay(RequestRelay {
            id: peer.to_string(),
            token: token.to_string(),
            uuid: uuid.clone(),
            relay_server: relay_server.to_string(),
            secure,
            conn_type: conn_type.into(),
            ..Default::default()
        });
        rv_conn.send(&req).await?;
        emit_event(&format!("relay request sent attempt={attempt}/3 token_attached={}", !token.is_empty()));

        match next_rendezvous_for_phase(&mut rv_conn, RENDEZVOUS_REPLY_TIMEOUT, false, RendezvousPhase::Relay).await {
            Some(msg) => match msg.union {
                Some(rendezvous_message::Union::RelayResponse(resp))
                    if resp.refuse_reason.is_empty() =>
                {
                    emit_event(&format!("relay request accepted attempt={attempt}/3"));
                    return create_relay_with_type(peer, &uuid, relay_server, key, ipv4, conn_type)
                        .await;
                }
                Some(rendezvous_message::Union::RelayResponse(resp)) => {
                    log_rendezvous_refusal("relay_request", &resp.refuse_reason);
                    hbb_common::bail!("relay refused: {}", refusal_diagnostics::detail(&resp.refuse_reason))
                }
                other => {
                    last_error = format!(
                        "unexpected rendezvous response kind={}",
                        rendezvous_message_kind(&other)
                    );
                    emit_event(&format!(
                        "relay request attempt={attempt}/3 failed: {last_error}"
                    ));
                }
            },
            None => {
                last_error = "relay request timeout".to_string();
                emit_event(&format!(
                    "relay request attempt={attempt}/3 failed: {last_error}"
                ));
            }
        }
    }

    hbb_common::bail!("{last_error} after 3 attempts")
}

#[derive(Clone, Copy)]
enum RendezvousHandshakeContext { Account, FileAccount, RelayAccount, WebRtc, OidcProxy }

impl RendezvousHandshakeContext {
    fn as_str(self) -> &'static str {
        match self {
            Self::Account => "account",
            Self::FileAccount => "file_account",
            Self::RelayAccount => "relay_account",
            Self::WebRtc => "webrtc",
            Self::OidcProxy => "oidc_proxy",
        }
    }
}

// These categories are fixed labels, never upstream error text or message data.
#[derive(Clone, Copy, Debug, PartialEq, Eq)]
enum RendezvousHandshakeError {
    InvalidServerKey, ReceiveTimeout, ReceiveClosed, ReceiveError, DecodeError,
    UnexpectedMessage, InvalidExchange, SignatureInvalid, InvalidPeerKey,
    SendTimeout, SendError,
}

impl RendezvousHandshakeError {
    fn as_str(self) -> &'static str {
        match self {
            Self::InvalidServerKey => "invalid_server_key",
            Self::ReceiveTimeout => "receive_timeout",
            Self::ReceiveClosed => "receive_closed",
            Self::ReceiveError => "receive_error",
            Self::DecodeError => "decode_error",
            Self::UnexpectedMessage => "unexpected_message",
            Self::InvalidExchange => "invalid_exchange",
            Self::SignatureInvalid => "signature_invalid",
            Self::InvalidPeerKey => "invalid_peer_key",
            Self::SendTimeout => "send_timeout",
            Self::SendError => "send_error",
        }
    }

    // -13 remains reserved for an actual server refusal. These new codes are
    // only returned from the account-channel handshake, not peer encryption.
    fn connection_result(self) -> i32 {
        match self {
            Self::ReceiveTimeout | Self::SendTimeout => -29,
            Self::ReceiveClosed => -30,
            Self::ReceiveError | Self::SendError => -31,
            Self::DecodeError | Self::UnexpectedMessage | Self::InvalidExchange => -32,
            Self::InvalidServerKey | Self::SignatureInvalid | Self::InvalidPeerKey => -33,
        }
    }

    fn is_transient(self) -> bool {
        matches!(self, Self::ReceiveTimeout | Self::ReceiveClosed | Self::ReceiveError |
            Self::SendTimeout | Self::SendError)
    }
}

impl std::fmt::Display for RendezvousHandshakeError {
    fn fmt(&self, f: &mut std::fmt::Formatter<'_>) -> std::fmt::Result {
        f.write_str(self.as_str())
    }
}

impl std::error::Error for RendezvousHandshakeError {}

fn log_rendezvous_handshake(
    context: RendezvousHandshakeContext, step: &'static str, outcome: &'static str, started: Instant,
    attempt: u8,
) {
    emit_event(&format!("rv_diag phase=handshake context={} step={} outcome={} elapsed_ms={} attempt={}",
        context.as_str(), step, outcome, started.elapsed().as_millis(), attempt));
}

fn handshake_failure(
    context: RendezvousHandshakeContext, step: &'static str, started: Instant,
    error: RendezvousHandshakeError, attempt: u8,
) -> RendezvousHandshakeError {
    log_rendezvous_handshake(context, step, error.as_str(), started, attempt);
    error
}

async fn secure_rendezvous_connection(
    conn: &mut Stream, key: &str, context: RendezvousHandshakeContext,
) -> Result<(), RendezvousHandshakeError> {
    secure_rendezvous_connection_with_timeout(conn, key, context, READ_TIMEOUT).await
}

async fn secure_rendezvous_connection_with_timeout(
    conn: &mut Stream, key: &str, context: RendezvousHandshakeContext, timeout_ms: u64,
) -> Result<(), RendezvousHandshakeError> {
    secure_rendezvous_attempt(conn, key, context, timeout_ms, 0).await
}

async fn secure_rendezvous_attempt(
    conn: &mut Stream, key: &str, context: RendezvousHandshakeContext, timeout_ms: u64, attempt: u8,
) -> Result<(), RendezvousHandshakeError> {
    let started = Instant::now();
    log_rendezvous_handshake(context, "validate_server_key", "start", started, attempt);
    let rs_pk = get_rs_pk(key).ok_or_else(|| handshake_failure(
        context, "validate_server_key", started, RendezvousHandshakeError::InvalidServerKey, attempt,
    ))?;
    log_rendezvous_handshake(context, "wait_server_key", "start", started, attempt);
    // next_timeout() conflates timeout and EOF. Keep these outcomes distinct,
    // without ever exposing transport errors or remote data in diagnostics.
    let bytes = match tokio::time::timeout(Duration::from_millis(timeout_ms), conn.next()).await {
        Err(_) => return Err(handshake_failure(context, "wait_server_key", started, RendezvousHandshakeError::ReceiveTimeout, attempt)),
        Ok(None) => return Err(handshake_failure(context, "wait_server_key", started, RendezvousHandshakeError::ReceiveClosed, attempt)),
        Ok(Some(Err(_))) => return Err(handshake_failure(context, "wait_server_key", started, RendezvousHandshakeError::ReceiveError, attempt)),
        Ok(Some(Ok(bytes))) => bytes,
    };
    let message = RendezvousMessage::parse_from_bytes(&bytes).map_err(|_| handshake_failure(
        context, "decode_response", started, RendezvousHandshakeError::DecodeError, attempt,
    ))?;
    let kind = rendezvous_message_kind(&message.union);
    let unknown_fields = message.special_fields().unknown_fields().iter().next().is_some();
    emit_event(&format!("rv_diag phase=handshake context={} step=decode_response outcome=received kind={} unknown_fields={} elapsed_ms={} attempt={}",
        context.as_str(), kind, unknown_fields, started.elapsed().as_millis(), attempt));
    let Some(rendezvous_message::Union::KeyExchange(exchange)) = message.union else {
        return Err(handshake_failure(context, "decode_response", started, RendezvousHandshakeError::UnexpectedMessage, attempt));
    };
    // Newer protocol versions may add fields inside KeyExchange itself. Log
    // only their presence, never their values or the server's response bytes.
    let exchange_unknown_fields = exchange.special_fields().unknown_fields().iter().next().is_some();
    emit_event(&format!("rv_diag phase=handshake context={} step=validate_exchange outcome=received unknown_fields={} elapsed_ms={} attempt={}",
        context.as_str(), exchange_unknown_fields, started.elapsed().as_millis(), attempt));
    if exchange.keys.len() != 1 {
        return Err(handshake_failure(context, "validate_exchange", started, RendezvousHandshakeError::InvalidExchange, attempt));
    }
    log_rendezvous_handshake(context, "verify_server_signature", "start", started, attempt);
    let their_pk = verify_signed_payload(&exchange.keys[0], &rs_pk).map_err(|_| handshake_failure(
        context, "verify_server_signature", started, RendezvousHandshakeError::SignatureInvalid, attempt,
    ))?;
    let their_pk = get_pk(&their_pk).ok_or_else(|| handshake_failure(
        context, "validate_server_exchange_key", started, RendezvousHandshakeError::InvalidPeerKey, attempt,
    ))?;
    // This signed X25519 bit is a protocol feature marker in newer upstream
    // servers; do not print the key or infer the server version from it.
    emit_event(&format!("rv_diag phase=handshake context={} step=validate_server_exchange_key outcome=verified signed_params_marker={} elapsed_ms={} attempt={}",
        context.as_str(), their_pk[31] & 0x80 != 0, started.elapsed().as_millis(), attempt));
    let (asymmetric_value, symmetric_value, secret_key) = create_symmetric_key_msg(their_pk);
    let mut response = RendezvousMessage::new();
    response.set_key_exchange(KeyExchange {
        keys: vec![asymmetric_value, symmetric_value],
        ..Default::default()
    });
    log_rendezvous_handshake(context, "send_client_key", "start", started, attempt);
    match tokio::time::timeout(Duration::from_millis(timeout_ms), conn.send(&response)).await {
        Err(_) => return Err(handshake_failure(context, "send_client_key", started, RendezvousHandshakeError::SendTimeout, attempt)),
        Ok(Err(_)) => return Err(handshake_failure(context, "send_client_key", started, RendezvousHandshakeError::SendError, attempt)),
        Ok(Ok(())) => {}
    }
    conn.set_key(secret_key);
    log_rendezvous_handshake(context, "secure_channel", "ready", started, attempt);
    if !matches!(context, RendezvousHandshakeContext::OidcProxy) {
        emit_event("rendezvous relay request encrypted");
    }
    Ok(())
}

async fn verified_rendezvous_candidate(
    mut conn: Stream, key: &str, context: RendezvousHandshakeContext, timeout_ms: u64, attempt: u8,
) -> Result<Stream, RendezvousHandshakeError> {
    secure_rendezvous_attempt(&mut conn, key, context, timeout_ms, attempt).await?;
    // Keep this boundary explicit: the token-bearing request is constructed by
    // the caller only after this function returns a verified, secured stream.
    if !conn.is_secured() {
        emit_event("rv_diag phase=handshake_retry outcome=unsecured_channel_blocked token_sent=false");
        return Err(RendezvousHandshakeError::InvalidExchange);
    }
    Ok(conn)
}

async fn verified_rendezvous_backup(
    endpoint: &str, key: &str, context: RendezvousHandshakeContext,
    handshake_timeout_ms: u64, connect_timeout_ms: u64,
) -> Result<Stream, RendezvousHandshakeError> {
    emit_event(&format!("rv_diag phase=handshake_retry context={} attempt=2 action=connect token_sent=false",
        context.as_str()));
    // Reconnect only to the originally selected logical server. Do not search
    // for a different trust domain or attach account data to this socket.
    let conn = connect_transport_endpoint(endpoint.to_string(), EndpointRole::Rendezvous, connect_timeout_ms)
        .await.map_err(|_| {
            emit_event(&format!("rv_diag phase=handshake_retry context={} attempt=2 outcome=connect_failed token_sent=false",
                context.as_str()));
            RendezvousHandshakeError::ReceiveError
        })?;
    verified_rendezvous_candidate(conn, key, context, handshake_timeout_ms, 2).await
}

async fn secure_rendezvous_with_retry(
    conn: Stream, endpoint: &str, key: &str, context: RendezvousHandshakeContext,
) -> Result<Stream, RendezvousHandshakeError> {
    secure_rendezvous_with_retry_options(conn, endpoint, key, context,
        Duration::from_millis(ACCOUNT_HANDSHAKE_HEDGE_DELAY_MS), READ_TIMEOUT, SERVER_CONNECT_TIMEOUT).await
}

async fn secure_rendezvous_with_retry_options(
    conn: Stream, endpoint: &str, key: &str, context: RendezvousHandshakeContext,
    hedge_delay: Duration, handshake_timeout_ms: u64, connect_timeout_ms: u64,
) -> Result<Stream, RendezvousHandshakeError> {
    let started = Instant::now();
    let first = verified_rendezvous_candidate(conn, key, context, handshake_timeout_ms, 1);
    tokio::pin!(first);
    emit_event(&format!("rv_diag phase=handshake_retry context={} attempt=1 action=start token_sent=false",
        context.as_str()));
    tokio::select! {
        biased;
        result = &mut first => {
            match result {
                Ok(conn) => {
                    emit_event(&format!("rv_diag phase=handshake_retry context={} outcome=verified winner=1 elapsed_ms={}",
                        context.as_str(), started.elapsed().as_millis()));
                    return Ok(conn);
                }
                Err(error) if !error.is_transient() => {
                    emit_event(&format!("rv_diag phase=handshake_retry context={} outcome=terminal reason={} token_sent=false",
                        context.as_str(), error.as_str()));
                    return Err(error);
                }
                Err(error) => {
                    emit_event(&format!("rv_diag phase=handshake_retry context={} action=retry reason={} token_sent=false",
                        context.as_str(), error.as_str()));
                    let result = verified_rendezvous_backup(endpoint, key, context,
                        handshake_timeout_ms, connect_timeout_ms).await;
                    emit_event(&format!("rv_diag phase=handshake_retry context={} outcome={} winner={} elapsed_ms={} token_sent=false",
                        context.as_str(), if result.is_ok() { "verified" } else { "failed" },
                        if result.is_ok() { 2 } else { 0 }, started.elapsed().as_millis()));
                    return result;
                }
            }
        }
        _ = tokio::time::sleep(hedge_delay) => {
            emit_event(&format!("rv_diag phase=handshake_retry context={} action=hedge original_pending=true elapsed_ms={} token_sent=false",
                context.as_str(), started.elapsed().as_millis()));
        }
    }

    let backup = verified_rendezvous_backup(endpoint, key, context, handshake_timeout_ms, connect_timeout_ms);
    tokio::pin!(backup);
    let mut first_error = None;
    let mut backup_error = None;
    loop {
        tokio::select! {
            biased;
            result = &mut first, if first_error.is_none() => match result {
                Ok(conn) => {
                    emit_event(&format!("rv_diag phase=handshake_retry context={} outcome=verified winner=1 elapsed_ms={} token_sent=false",
                        context.as_str(), started.elapsed().as_millis()));
                    return Ok(conn);
                }
                Err(error) if !error.is_transient() => {
                    emit_event(&format!("rv_diag phase=handshake_retry context={} outcome=terminal reason={} token_sent=false",
                        context.as_str(), error.as_str()));
                    return Err(error);
                }
                Err(error) => first_error = Some(error),
            },
            result = &mut backup, if backup_error.is_none() => match result {
                Ok(conn) => {
                    emit_event(&format!("rv_diag phase=handshake_retry context={} outcome=verified winner=2 elapsed_ms={} token_sent=false",
                        context.as_str(), started.elapsed().as_millis()));
                    return Ok(conn);
                }
                Err(error) if !error.is_transient() => {
                    emit_event(&format!("rv_diag phase=handshake_retry context={} outcome=terminal reason={} token_sent=false",
                        context.as_str(), error.as_str()));
                    return Err(error);
                }
                Err(error) => backup_error = Some(error),
            },
        }
        if first_error.is_some() && backup_error.is_some() {
            let error = backup_error.unwrap_or(RendezvousHandshakeError::ReceiveError);
            emit_event(&format!("rv_diag phase=handshake_retry context={} outcome=failed reason={} elapsed_ms={} token_sent=false",
                context.as_str(), error.as_str(), started.elapsed().as_millis()));
            return Err(error);
        }
    }
}

async fn create_relay(
    peer: &str,
    uuid: &str,
    relay_server: &str,
    key: &str,
    ipv4: bool,
) -> Result<Stream, hbb_common::anyhow::Error> {
    create_relay_with_type(peer, uuid, relay_server, key, ipv4, ConnType::DEFAULT_CONN).await
}

async fn create_relay_with_type(
    peer: &str,
    uuid: &str,
    relay_server: &str,
    key: &str,
    ipv4: bool,
    conn_type: ConnType,
) -> Result<Stream, hbb_common::anyhow::Error> {
    let relay_conn = open_relay_transport(relay_server, ipv4).await?;
    join_relay_transport(relay_conn, peer, uuid, key, conn_type).await
}

async fn open_relay_transport(relay_server: &str, ipv4: bool) -> Result<Stream, hbb_common::anyhow::Error> {
    let relay_addr = check_port(relay_server.to_string(), RELAY_PORT);
    let mut relay_conn = match connect_transport_endpoint(
        relay_addr.clone(),
        EndpointRole::Relay,
        SERVER_CONNECT_TIMEOUT,
    )
    .await
    {
        Ok(conn) => conn,
        Err(error) => {
            let fallback = ipv4_to_ipv6(relay_addr.clone(), ipv4);
            if fallback == relay_addr {
                return Err(error);
            }
            emit_event("relay address-family fallback started");
            connect_transport_endpoint(fallback, EndpointRole::Relay, SERVER_CONNECT_TIMEOUT)
                .await?
        }
    };
    relay_conn.set_send_timeout(5000);
    Ok(relay_conn)
}

async fn join_relay_transport(
    mut relay_conn: Stream, peer: &str, uuid: &str, key: &str, conn_type: ConnType,
) -> Result<Stream, hbb_common::anyhow::Error> {
    let mut create = RendezvousMessage::new();
    create.set_request_relay(RequestRelay {
        licence_key: key.to_string(),
        id: peer.to_string(),
        uuid: uuid.to_string(),
        conn_type: conn_type.into(),
        ..Default::default()
    });
    relay_conn.send(&create).await?;
    Ok(relay_conn)
}

struct PreparedRelay {
    conn: Stream,
    ready_at: Instant,
}

const PREPARED_RELAY_MAX_IDLE: Duration = Duration::from_millis(2_500);

fn should_prepare_relay_standby(
    authenticated_rendezvous: bool, pairing_ready: bool, relay_available: bool,
    force_relay: bool, direct_candidate: bool,
) -> bool {
    authenticated_rendezvous && pairing_ready && relay_available && !force_relay && direct_candidate
}

async fn prepare_relay_transport(relay_server: &str, ipv4: bool) -> Option<PreparedRelay> {
    let started = Instant::now();
    emit_event("rv_diag phase=relay_preconnect action=start request_sent=false");
    match open_relay_transport(relay_server, ipv4).await {
        Ok(conn) => {
            emit_event(&format!("rv_diag phase=relay_preconnect outcome=ready elapsed_ms={} request_sent=false",
                started.elapsed().as_millis()));
            Some(PreparedRelay { conn, ready_at: Instant::now() })
        }
        Err(_) => {
            emit_event(&format!("rv_diag phase=relay_preconnect outcome=failed elapsed_ms={} request_sent=false",
                started.elapsed().as_millis()));
            None
        }
    }
}

// The standby opens only a socket: it sends no relay pairing, peer login,
// credentials, or media. Dropping it when direct succeeds cancels unused work.
async fn direct_with_standby<T, E, S>(
    direct: impl std::future::Future<Output = Result<T, E>>,
    standby: impl std::future::Future<Output = Option<S>>,
) -> (Result<T, E>, Option<S>) {
    tokio::pin!(direct);
    tokio::pin!(standby);
    tokio::select! {
        biased;
        result = &mut direct => {
            if result.is_ok() { (result, None) } else { (result, standby.await) }
        }
        ready = &mut standby => {
            let result = direct.await;
            if result.is_ok() { (result, None) } else { (result, ready) }
        }
    }
}

async fn create_relay_with_standby(
    prepared: Option<PreparedRelay>, peer: &str, uuid: &str, relay_server: &str, key: &str, ipv4: bool,
) -> Result<Stream, hbb_common::anyhow::Error> {
    if let Some(prepared) = prepared {
        let idle = prepared.ready_at.elapsed();
        if idle <= PREPARED_RELAY_MAX_IDLE {
            emit_event(&format!("rv_diag phase=relay_preconnect outcome=selected idle_ms={} request_sent=false", idle.as_millis()));
            // A failed write may have been partially received. Do not repeat it
            // with the same UUID; the normal retry creates a fresh pairing.
            return join_relay_transport(prepared.conn, peer, uuid, key, ConnType::DEFAULT_CONN).await;
        }
        emit_event(&format!("rv_diag phase=relay_preconnect outcome=expired idle_ms={} request_sent=false", idle.as_millis()));
    }
    create_relay(peer, uuid, relay_server, key, ipv4).await
}

const MISSING_PEER_SIGNATURE: &str = "peer signature unavailable";

// Only these fixed, transport-level failures are eligible for automatic
// recovery. Never turn a failed identity or signature check into a retry or
// an implicit insecure connection.
#[derive(Clone, Copy, Debug, PartialEq, Eq)]
enum PeerHandshakeTransportError {
    ReceiveTimeout,
    ReceiveClosed,
    ReceiveError,
    SendTimeout,
    SendError,
}

impl PeerHandshakeTransportError {
    fn label(self) -> &'static str {
        match self {
            Self::ReceiveTimeout => "receive_timeout",
            Self::ReceiveClosed => "receive_closed",
            Self::ReceiveError => "receive_error",
            Self::SendTimeout => "send_timeout",
            Self::SendError => "send_error",
        }
    }
}

impl std::fmt::Display for PeerHandshakeTransportError {
    fn fmt(&self, f: &mut std::fmt::Formatter<'_>) -> std::fmt::Result {
        write!(f, "peer handshake transport {}", self.label())
    }
}

impl std::error::Error for PeerHandshakeTransportError {}

// Log only stable error classes, never OS error text (which can include
// endpoints or other sensitive network details).
fn peer_io_error_kind(kind: std::io::ErrorKind) -> &'static str {
    use std::io::ErrorKind;
    match kind {
        ErrorKind::ConnectionReset => "connection_reset",
        ErrorKind::ConnectionAborted => "connection_aborted",
        ErrorKind::ConnectionRefused => "connection_refused",
        ErrorKind::BrokenPipe => "broken_pipe",
        ErrorKind::TimedOut => "timed_out",
        ErrorKind::UnexpectedEof => "unexpected_eof",
        ErrorKind::NotConnected => "not_connected",
        ErrorKind::PermissionDenied => "permission_denied",
        _ => "other",
    }
}

struct PeerSecurityRecoveryContext<'a> {
    peer: &'a str,
    signed_id_pk: &'a [u8],
    key: &'a str,
    relay_server: &'a str,
    rendezvous_server: &'a str,
    token: &'a str,
    require_tls: bool,
    insecure_reason: i32,
    session_id: u64,
    current_session: &'a AtomicU64,
    attempt_route: &'a AtomicI32,
    attempt_transport: &'a AtomicI32,
}

async fn secure_transport_with_recovery(
    mut selected: ConnectedTransport,
    context: &PeerSecurityRecoveryContext<'_>,
    allow_recovery: bool,
) -> Result<(ConnectedTransport, bool), i32> {
    let mut retried = false;
    let mut kx = peer_kx::Negotiation::default();
    loop {
        if context.current_session.load(Ordering::SeqCst) != context.session_id {
            emit_event("rv_diag phase=peer_security_retry outcome=cancelled");
            return Err(-19);
        }
        // Publish the attempted route before verification, not just after a
        // successful handshake. This must not mark the connection active.
        context.attempt_route.store(selected.route, Ordering::SeqCst);
        context.attempt_transport.store(selected.transport, Ordering::SeqCst);
        emit_event(&format!("rv_diag phase=peer_security_retry action=handshake route={} attempt={}",
            selected.route, if retried { 2 } else { 1 }));
        match secure_peer_attempt(context.peer, context.signed_id_pk, context.key,
            &mut selected.stream, context.insecure_reason, READ_TIMEOUT, &mut kx).await {
            Ok(encrypted) => {
                if retried && !encrypted {
                    // Defensive invariant: automatic recovery is encrypted only.
                    emit_event("rv_diag phase=peer_security_retry outcome=unencrypted_blocked");
                    return Err(-16);
                }
                if retried {
                    emit_event("rv_diag phase=peer_security_retry outcome=secured attempt=2");
                }
                return Ok((selected, encrypted));
            }
            Err(error) => {
                if error.is::<PeerSignatureMismatch>() && allow_recovery &&
                    context.insecure_reason == INSECURE_NONE && !selected.stream.is_webrtc() {
                    if context.current_session.load(Ordering::SeqCst) != context.session_id {
                        return Err(-19);
                    }
                    // RustDesk's registration hint is a tagged empty PublicKey,
                    // NOT an empty Message, login, session key or encryption opt-out.
                    // No receive loop will ever be installed on this stream.
                    let mut hint = PeerMessage::new();
                    hint.set_public_key(PublicKey::new());
                    if !matches!(tokio::time::timeout(Duration::from_millis(500),
                        selected.stream.send(&hint)).await, Ok(Ok(()))) {
                        emit_event("rv_diag phase=peer_registration outcome=notify_failed");
                        return Err(-16);
                    }
                    // KCP queues the write; let the worker flush before it is dropped.
                    if selected.kcp.is_some() {
                        tokio::time::sleep(Duration::from_millis(30)).await;
                    }
                    emit_event("rv_diag phase=peer_registration outcome=notified");
                    return Err(PEER_IDENTITY_UNVERIFIED);
                }
                let transient = error.downcast_ref::<PeerHandshakeTransportError>().copied();
                if !allow_recovery || retried || transient.is_none() || context.insecure_reason != INSECURE_NONE ||
                    context.relay_server.is_empty() || !(selected.route == 1 || selected.route == 2) {
                    emit_event(&format!("rv_diag phase=peer_security_retry outcome=stopped class={} attempt={}",
                        transient.map(|value| value.label()).unwrap_or("identity_or_protocol"),
                        if retried { 2 } else { 1 }));
                    return Err(peer_security_error_code(&error));
                }
                let class = transient.unwrap().label();
                emit_event(&format!("rv_diag phase=peer_security_retry action=request_relay reason={} previous_route={} attempt=2 security=required tls_required={}",
                    class, selected.route, context.require_tls));
                selected.stream.close_webrtc().await;
                // Drop both the stream and any KCP worker before creating a
                // fresh rendezvous socket and UUID for the relay retry.
                drop(selected);
                if context.current_session.load(Ordering::SeqCst) != context.session_id {
                    emit_event("rv_diag phase=peer_security_retry outcome=cancelled");
                    return Err(-19);
                }
                retried = true;
                let started = Instant::now();
                let relay = tokio::time::timeout(Duration::from_millis(PEER_RELAY_RETRY_BUDGET_MS),
                    request_relay(context.peer, context.relay_server, context.rendezvous_server,
                        true, context.key, context.token, context.require_tls)).await;
                if context.current_session.load(Ordering::SeqCst) != context.session_id {
                    emit_event("rv_diag phase=peer_security_retry outcome=cancelled");
                    return Err(-19);
                }
                let stream = match relay {
                    Ok(Ok(stream)) => stream,
                    Ok(Err(_)) => {
                        emit_event(&format!("rv_diag phase=peer_security_retry outcome=relay_request_failed elapsed_ms={} raw_redacted=true",
                            started.elapsed().as_millis()));
                        return Err(-16);
                    }
                    Err(_) => {
                        emit_event(&format!("rv_diag phase=peer_security_retry outcome=relay_request_timeout elapsed_ms={}",
                            started.elapsed().as_millis()));
                        return Err(-16);
                    }
                };
                let transport = stream_transport_code(&stream);
                emit_event(&format!("rv_diag phase=peer_security_retry outcome=relay_requested elapsed_ms={} pairing_confirmed=false",
                    started.elapsed().as_millis()));
                selected = ConnectedTransport {
                    stream,
                    kcp: None,
                    label: stream_transport_label(transport),
                    route: 2,
                    transport,
                };
            }
        }
    }
}

fn peer_security_error_code(error: &hbb_common::anyhow::Error) -> i32 {
    match error.to_string().as_str() {
        MISSING_PEER_SIGNATURE => -34,
        "invalid server key" | "server key mismatch" => -24,
        _ => -16,
    }
}

async fn secure_peer_connection(
    peer_id: &str,
    signed_id_pk: &[u8],
    key: &str,
    conn: &mut Stream,
    insecure_reason: i32,
) -> Result<bool, hbb_common::anyhow::Error> {
    secure_peer_connection_with_timeout(peer_id, signed_id_pk, key, conn, insecure_reason, READ_TIMEOUT).await
}

async fn secure_peer_connection_with_timeout(
    peer_id: &str,
    signed_id_pk: &[u8],
    key: &str,
    conn: &mut Stream,
    insecure_reason: i32,
    timeout_ms: u64,
) -> Result<bool, hbb_common::anyhow::Error> {
    let mut kx = peer_kx::Negotiation::default();
    secure_peer_attempt(peer_id, signed_id_pk, key, conn, insecure_reason, timeout_ms, &mut kx).await
}

async fn secure_peer_attempt(
    peer_id: &str,
    signed_id_pk: &[u8],
    key: &str,
    conn: &mut Stream,
    insecure_reason: i32,
    timeout_ms: u64,
    kx: &mut peer_kx::Negotiation,
) -> Result<bool, hbb_common::anyhow::Error> {
    emit_event(&format!("rv_diag phase=peer_security signature_present={} insecure_reason={}",
        !signed_id_pk.is_empty(), insecure_reason));
    let rs_pk = get_rs_pk(if key.is_empty() { RS_PUB_KEY } else { key });
    if rs_pk.is_none() {
        if insecure_reason == INSECURE_SERVER_KEY {
            emit_event("secure peer: invalid_server_key user_approved_insecure_once");
            conn.send(&PeerMessage::new()).await?;
            return Ok(false);
        }
        emit_event("secure peer: rejected reason=invalid_server_key");
        hbb_common::bail!("invalid server key");
    }
    let mut sign_pk = None;

    if let (Some(rs_pk), false) = (rs_pk, signed_id_pk.is_empty()) {
        match decode_id_pk(signed_id_pk, &rs_pk) {
            Ok((id, pk)) if id == peer_id => {
                sign_pk = Some(sign::PublicKey(pk));
            }
            Ok((_, _)) => {
                if insecure_reason == INSECURE_SERVER_KEY {
                    emit_event("secure peer: rendezvous_id_mismatch user_approved_insecure_once");
                    conn.send(&PeerMessage::new()).await?;
                    return Ok(false);
                }
                emit_event("secure peer: rejected reason=rendezvous_id_mismatch");
                hbb_common::bail!("server key mismatch");
            }
            Err(_) => {
                if insecure_reason == INSECURE_SERVER_KEY {
                    emit_event(
                        "secure peer: invalid_rendezvous_signature user_approved_insecure_once",
                    );
                    conn.send(&PeerMessage::new()).await?;
                    return Ok(false);
                }
                emit_event("secure peer: rejected reason=invalid_rendezvous_signature");
                hbb_common::bail!("server key mismatch");
            }
        }
    }

    let Some(sign_pk) = sign_pk else {
        if insecure_reason != INSECURE_MISSING_SIGNATURE {
            emit_event("rv_diag phase=peer_security outcome=signature_missing action=blocked");
            hbb_common::bail!(MISSING_PEER_SIGNATURE);
        }
        emit_event("rv_diag phase=peer_security outcome=signature_missing action=user_approved");
        emit_event("secure peer: signature_unavailable user_approved_insecure_once");
        // Compatibility is used only after an explicit, session-scoped choice.
        conn.send(&PeerMessage::new()).await?;
        return Ok(false);
    };

    let started = Instant::now();
    let mut io_kind = "none";
    let bytes = match tokio::time::timeout(Duration::from_millis(timeout_ms), conn.next()).await {
        Err(_) => Err(PeerHandshakeTransportError::ReceiveTimeout),
        Ok(None) => Err(PeerHandshakeTransportError::ReceiveClosed),
        Ok(Some(Err(error))) => {
            io_kind = peer_io_error_kind(error.kind());
            Err(PeerHandshakeTransportError::ReceiveError)
        }
        Ok(Some(Ok(bytes))) => Ok(bytes),
    }.map_err(|error| {
        emit_event(&format!("rv_diag phase=peer_security step=wait_signed_id outcome={} io_kind={} elapsed_ms={}",
            error.label(), io_kind, started.elapsed().as_millis()));
        error
    })?;
    emit_event(&format!("rv_diag phase=peer_security step=wait_signed_id outcome=received elapsed_ms={}",
        started.elapsed().as_millis()));

    let msg = match PeerMessage::parse_from_bytes(&bytes) {
        Ok(msg) => msg,
        Err(_) => {
            emit_event("secure peer: rejected reason=invalid_handshake_message");
            hbb_common::bail!("invalid handshake message");
        }
    };
    let Some(message::Union::SignedId(signed_id)) = msg.union else {
        emit_event("secure peer: rejected reason=expected_signed_id");
        hbb_common::bail!("expected signed id");
    };

    let identity = match verify_signed_payload(&signed_id.id, &sign_pk) {
        Ok(payload) => IdPk::parse_from_bytes(&payload),
        Err(_) => {
            emit_event("secure peer: rejected reason=invalid_peer_signature");
            // An unverified payload can only disqualify a refresh. It is never
            // used as an identity, endpoint, key, or source of trusted data.
            if plausible_registration_hint(&signed_id.id, peer_id) {
                return Err(PeerSignatureMismatch.into());
            }
            hbb_common::bail!("invalid peer signature");
        }
    };
    match identity {
        Ok(identity) if identity.id == peer_id => {
            if let Stream::WebRTC(channel) = conn {
                let fingerprint = channel.remote_dtls_fingerprint().await.ok();
                peer_kx::verify_dtls(&identity, fingerprint.as_deref())?;
            }
            let prepared = kx.prepare(&identity, conn.is_webrtc())?;
            let mut msg_out = PeerMessage::new();
            msg_out.set_public_key(prepared.response);
            let started = Instant::now();
            let mut io_kind = "none";
            match tokio::time::timeout(Duration::from_millis(timeout_ms), conn.send(&msg_out)).await {
                Err(_) => Err(PeerHandshakeTransportError::SendTimeout),
                Ok(Err(error)) => {
                    io_kind = error.downcast_ref::<std::io::Error>()
                        .map(|error| peer_io_error_kind(error.kind())).unwrap_or("other");
                    Err(PeerHandshakeTransportError::SendError)
                }
                Ok(Ok(())) => Ok(()),
            }.map_err(|error| {
                emit_event(&format!("rv_diag phase=peer_security step=send_client_key outcome={} io_kind={} elapsed_ms={}",
                    error.label(), io_kind, started.elapsed().as_millis()));
                error
            })?;
            // The PublicKey response itself is sent in the original framing.
            // Commit the negotiated keys only after that write succeeded.
            if let Some(cipher) = prepared.cipher {
                conn.set_peer_cipher(cipher)?;
            }
            if !conn.is_secured() {
                hbb_common::bail!("peer cipher not active");
            }
            emit_event(&format!("rv_diag phase=peer_kx outcome=negotiated mode={}", prepared.mode));
            emit_event("secure peer: encrypted stream enabled");
        }
        Ok(_) => {
            emit_event("secure peer: rejected reason=peer_id_mismatch");
            hbb_common::bail!("peer signed id mismatch");
        }
        Err(_) => {
            emit_event("secure peer: rejected reason=invalid_handshake_message");
            hbb_common::bail!("invalid signed identity encoding");
        }
    }
    Ok(true)
}

#[derive(Debug)]
struct PeerSignatureMismatch;
impl std::fmt::Display for PeerSignatureMismatch {
    fn fmt(&self, f: &mut std::fmt::Formatter<'_>) -> std::fmt::Result {
        f.write_str("invalid peer signature")
    }
}
impl std::error::Error for PeerSignatureMismatch {}

fn plausible_registration_hint(signed: &[u8], peer_id: &str) -> bool {
    if signed.len() > 4096 || peer_id.is_empty() { return false; }
    signed.get(sign::SIGNATUREBYTES..)
        .and_then(|raw| IdPk::parse_from_bytes(raw).ok())
        .is_some_and(|untrusted| untrusted.id == peer_id && untrusted.pk.len() == 32)
}

fn get_rs_pk(str_base64: &str) -> Option<sign::PublicKey> {
    base64::decode(str_base64, Variant::Original)
        .ok()
        .and_then(|pk| get_pk(&pk).map(sign::PublicKey))
}

fn get_pk(bytes: &[u8]) -> Option<[u8; 32]> {
    if bytes.len() != 32 {
        return None;
    }
    let mut pk = [0_u8; 32];
    pk.copy_from_slice(bytes);
    Some(pk)
}

fn verified_identity(signed: &[u8], key: &sign::PublicKey) -> hbb_common::ResultType<IdPk> {
    let verified = verify_signed_payload(signed, key)?;
    Ok(IdPk::parse_from_bytes(&verified)?)
}

fn decode_id_pk(
    signed: &[u8],
    key: &sign::PublicKey,
) -> Result<(String, [u8; 32]), hbb_common::anyhow::Error> {
    let res = verified_identity(signed, key)?;
    let Some(pk) = get_pk(&res.pk) else {
        hbb_common::bail!("wrong public key length");
    };
    Ok((res.id, pk))
}

fn verify_signed_payload(
    signed: &[u8],
    key: &sign::PublicKey,
) -> Result<Vec<u8>, hbb_common::anyhow::Error> {
    sign::verify(signed, key).map_err(|_| hbb_common::anyhow::anyhow!("signature mismatch"))
}

fn create_symmetric_key_msg(
    their_pk_b: [u8; 32],
) -> (
    hbb_common::bytes::Bytes,
    hbb_common::bytes::Bytes,
    secretbox::Key,
) {
    let their_pk_b = box_::PublicKey(their_pk_b);
    let (our_pk_b, mut out_sk_b) = box_::gen_keypair();
    let key = secretbox::gen_key();
    let nonce = box_::Nonce([0_u8; box_::NONCEBYTES]);
    let sealed_key = box_::seal(&key.0, &nonce, &their_pk_b, &out_sk_b);
    zeroize::Zeroize::zeroize(&mut out_sk_b.0);
    (Vec::from(our_pk_b.0).into(), sealed_key.into(), key)
}

fn spawn_receive_loop(session_id: u64, mut stream: Stream, kcp_guard: Option<KcpStream>,
    trust: SharedTrustedSession, mut book_credential: Option<BookCredential>) {
    let (tx, mut rx) = tokio_mpsc::unbounded_channel::<QueuedPeerCommand>();
    if let Ok(mut guard) = PEER_MESSAGE_SENDER.lock() {
        *guard = Some((session_id, tx));
    }
    let (task_completed, task_completed_receiver) = mpsc::channel();
    emit_event(&format!("peer-login: transport_ready session_id={session_id} route={} transport={}",
        CONNECTION_ROUTE.load(Ordering::SeqCst), CONNECTION_TRANSPORT.load(Ordering::SeqCst)));
    let task = runtime().spawn(async move {
            let _task_completion = PeerTaskCompletion(Some(task_completed));
            let _kcp_guard = kcp_guard;
            let mut stale = false;
            let mut read_jobs: Vec<TransferJob> = Vec::new();
            let receive_started_at = Instant::now();
            let mut received_messages = 0_u64;
            let mut video_messages = 0_u64;
            let mut test_delay_messages = 0_u64;
            let mut misc_messages = 0_u64;
            let mut last_message_kind = "none";
            let mut last_message_at = receive_started_at;
            let mut next_login_wait_ms = 5000_u128;
            let mut challenge_received = false;
            let mut login_request_written = false;
            let mut login_response_received = false;
            let mut health = session_health::PeerHealth::new(receive_started_at,
                APP_LIFECYCLE_EPOCH.load(Ordering::SeqCst));
            let mut health_timer = tokio::time::interval(Duration::from_secs(1));
            health_timer.set_missed_tick_behavior(tokio::time::MissedTickBehavior::Skip);
            emit_event(&format!("receive loop started session_id={session_id}"));
            loop {
                if SESSION_ID.load(Ordering::SeqCst) != session_id {
                    stale = true;
                    break;
                }
                let had_upload = !read_jobs.is_empty();
                if had_upload {
                    let total = read_jobs[0].total_size();
                    if let Err(error) = fs::handle_read_jobs(&mut read_jobs, &mut stream).await {
                        set_file_transfer_status("failed", 0, total, &error.to_string());
                        read_jobs.clear();
                    } else if let Some(job) = read_jobs.first() {
                        set_file_transfer_status("transferring", job.finished_size(), job.total_size(), "");
                    } else {
                        set_file_transfer_status("completed", total, total, "");
                    }
                }
                let keep_running = tokio::select! {
                    _ = health_timer.tick() => {
                        let elapsed_ms = receive_started_at.elapsed().as_millis();
                        if !login_response_received && next_login_wait_ms <= 25000 && elapsed_ms >= next_login_wait_ms {
                            emit_event(&format!("peer-login: waiting session_id={session_id} elapsed_ms={elapsed_ms} received={received_messages} challenge={challenge_received} request_written={login_request_written}"));
                            next_login_wait_ms += 10000;
                        }
                        if health.timed_out(Instant::now(), APP_LIFECYCLE_EPOCH.load(Ordering::SeqCst),
                            BACKGROUND_VIDEO_MODE.load(Ordering::SeqCst),
                            video_messages > 0 && test_delay_messages > 0) {
                            emit_event(&format!("peer heartbeat timeout session_id={} idle_ms={} received={} video={} test_delay={}",
                                session_id, last_message_at.elapsed().as_millis(), received_messages,
                                video_messages, test_delay_messages));
                            mark_connection_lost(session_id, "peer heartbeat timeout");
                            break;
                        }
                        true
                    }
                    command = rx.recv() => {
                        let Some(command) = command else {
                            emit_event("peer command channel closed");
                            break;
                        };
                        let command_session_id = match &command {
                            QueuedPeerCommand::Message { session_id, .. }
                            | QueuedPeerCommand::ClipboardText { session_id, .. }
                            | QueuedPeerCommand::ImeEdit { session_id, .. }
                            | QueuedPeerCommand::StartUpload { session_id, .. }
                            | QueuedPeerCommand::StartDownload { session_id, .. }
                            | QueuedPeerCommand::CancelTransfer { session_id }
                            | QueuedPeerCommand::Close { session_id, .. } => *session_id,
                        };
                        if SESSION_ID.load(Ordering::SeqCst) != command_session_id ||
                            !observer::allows_command(command_session_id, &command) {
                            if let QueuedPeerCommand::ImeEdit { edit_id, .. } = &command {
                                emit_event(&format!("input-ime: edit={edit_id} phase=stale written=0"));
                            }
                            emit_event("skip stale peer command");
                            true
                        } else {
                            match command {
                                QueuedPeerCommand::ClipboardText { session_id, revision, ticket, message } => {
                                    // Recheck after queueing. Never hold a state lock across I/O.
                                    if rust_clipboard_send_age_ms(ticket) != -1 { continue; }
                                    if stream.send(&message).await.is_err() {
                                        emit_event("clipboard transport write failed");
                                        mark_connection_lost(session_id, "clipboard transport write failed");
                                        return;
                                    }
                                    if let Ok(mut delivery) = CLIPBOARD_DELIVERY.lock() {
                                        delivery.written(ticket, session_id, revision, Instant::now());
                                    }
                                    true
                                }
                                QueuedPeerCommand::Message { message, voice_timestamp, .. } => {
                                    if !communication::consume_frame(voice_timestamp) { continue; }
                                    let is_login = matches!(&message.union, Some(message::Union::LoginRequest(_)));
                                    // An approval/2FA response can beat an already queued password.
                                    if is_login && !can_write_peer_login(session_id) { continue; }
                                    if is_login { emit_event("peer-login: request_write_start"); }
                                    trace_input_message("network_send", &message);
                                    if let Err(e) = stream.send(&message).await {
                                        if is_login { emit_event("peer-login: request_write_failed"); }
                                        emit_event(&format!("peer message send failed: {e}"));
                                        mark_connection_lost(command_session_id, &e.to_string());
                                        return;
                                    }
                                    if let Some(message::Union::LoginRequest(login)) = &message.union {
                                        login_request_written = true;
                                        emit_event("login request sent");
                                        emit_event(&format!("peer-login: request_written session_id={session_id} elapsed_ms={}", receive_started_at.elapsed().as_millis()));
                                        peer_login_written(session_id, login);
                                    }
                                    if may_change_screen(&message) {
                                        VIDEO_INTERACTION_SEQ.fetch_add(1, Ordering::Relaxed);
                                    }
                                    trace_input_message("network_sent", &message);
                                    true
                                }
                                QueuedPeerCommand::ImeEdit { edit_id, messages, .. } => {
                                    let total = messages.len();
                                    for (written, message) in messages.iter().enumerate() {
                                        if SESSION_ID.load(Ordering::SeqCst) != command_session_id {
                                            emit_event(&format!("input-ime: edit={edit_id} phase=stale written={written}"));
                                            return;
                                        }
                                        if let Err(error) = stream.send(message).await {
                                            emit_event(&format!("input-ime: edit={edit_id} phase=write_failed written={written} events={total}"));
                                            mark_connection_lost(command_session_id, &error.to_string());
                                            return;
                                        }
                                    }
                                    if total > 0 { VIDEO_INTERACTION_SEQ.fetch_add(1, Ordering::Relaxed); }
                                    emit_event(&format!("input-ime: edit={edit_id} phase=written events={total}"));
                                    true
                                }
                                QueuedPeerCommand::StartUpload { job, receive, .. } => {
                                    read_jobs.clear();
                                    if let Err(e) = stream.send(&receive).await {
                                        set_file_transfer_status("failed", 0, job.total_size(), &e.to_string());
                                    } else {
                                        read_jobs.push(job);
                                        set_file_transfer_status("transferring", 0, read_jobs[0].total_size(), "");
                                    }
                                    true
                                }
                                QueuedPeerCommand::StartDownload { .. } => {
                                    set_file_transfer_status_detail(
                                        "download", "failed", 0, 0,
                                        "下载请求进入了错误的连接通道", 0, 0,
                                    );
                                    true
                                }
                                QueuedPeerCommand::CancelTransfer { .. } => {
                                    set_file_transfer_status_detail(
                                        "download", "cancelled", 0, 0, "", 0, 0,
                                    );
                                    true
                                }
                                QueuedPeerCommand::Close { completed, .. } => {
                                    let mut misc = Misc::new();
                                    misc.set_close_reason(String::new());
                                    let mut message = PeerMessage::new();
                                    message.set_misc(misc);
                                    let result = stream.send(&message).await;
                                    if let Err(error) = result {
                                        emit_event(&format!("close reason send failed: {error}"));
                                    } else {
                                        emit_event("close reason sent");
                                        // EOF/reset is the observable point at which the host has
                                        // completed old video-subscriber cleanup. The deadline is
                                        // only a safety fallback for non-compliant peers.
                                        let deadline = Instant::now() + Duration::from_millis(1200);
                                        loop {
                                            if Instant::now() >= deadline {
                                                emit_event("close wait: peer close timeout");
                                                break;
                                            }
                                            match hbb_common::timeout(20, stream.next()).await {
                                                Ok(None) => {
                                                    emit_event("close wait: peer eof observed");
                                                    break;
                                                }
                                                Ok(Some(Err(_))) => {
                                                    emit_event("close wait: peer close observed");
                                                    break;
                                                }
                                                Ok(Some(Ok(_))) | Err(_) => continue,
                                            }
                                        }
                                    }
                                    let _ = completed.send(());
                                    return;
                                }
                            }
                        }
                    }
                    bytes = stream.next() => {
                        match bytes {
                            Some(Ok(bytes)) => {
                                if received_messages == 0 {
                                    emit_event(&format!("peer-login: first_packet session_id={session_id} elapsed_ms={} bytes={}",
                                        receive_started_at.elapsed().as_millis(), bytes.len()));
                                }
                                let message_kind =
                                    handle_peer_bytes(session_id, &trust, &bytes, &mut read_jobs, &mut stream,
                                        &mut book_credential).await;
                                challenge_received |= message_kind == "hash";
                                login_response_received |= message_kind == "login_response";
                                received_messages += 1;
                                if message_kind == "video_frame" {
                                    video_messages += 1;
                                } else if message_kind == "test_delay" {
                                    test_delay_messages += 1;
                                } else if message_kind.starts_with("misc_") {
                                    misc_messages += 1;
                                }
                                last_message_kind = message_kind;
                                last_message_at = Instant::now();
                                health.received(last_message_at);
                                message_kind != "misc_close_reason"
                            }
                            Some(Err(e)) => {
                                if SESSION_ID.load(Ordering::SeqCst) == session_id {
                                    emit_event("peer transport interrupted");
                                }
                                emit_event(&format!(
                                    "receive loop error session_id={} elapsed_ms={} received={} video={} test_delay={} misc={} last_message={} last_message_age_ms={} route={} error={}",
                                    session_id,
                                    receive_started_at.elapsed().as_millis(),
                                    received_messages,
                                    video_messages,
                                    test_delay_messages,
                                    misc_messages,
                                    last_message_kind,
                                    last_message_at.elapsed().as_millis(),
                                    CONNECTION_ROUTE.load(Ordering::SeqCst),
                                    sanitize_remote_value(e.to_string(), 256),
                                ));
                                false
                            }
                            None => {
                                if SESSION_ID.load(Ordering::SeqCst) == session_id {
                                    emit_event("peer transport interrupted");
                                }
                                emit_event(&format!(
                                    "receive loop peer eof session_id={} elapsed_ms={} received={} video={} test_delay={} misc={} last_message={} last_message_age_ms={} route={} active={}",
                                    session_id,
                                    receive_started_at.elapsed().as_millis(),
                                    received_messages,
                                    video_messages,
                                    test_delay_messages,
                                    misc_messages,
                                    last_message_kind,
                                    last_message_at.elapsed().as_millis(),
                                    CONNECTION_ROUTE.load(Ordering::SeqCst),
                                    CONNECTION_ACTIVE.load(Ordering::SeqCst),
                                ));
                                false
                            }
                        }
                    }
                };
                if !keep_running {
                    break;
                }
            }
            if stale {
                emit_event("stale receive loop ended");
                return;
            }
            emit_event(&format!(
                "receive loop ended session_id={} elapsed_ms={} received={} video={} test_delay={} misc={} last_message={} last_message_age_ms={}",
                session_id,
                receive_started_at.elapsed().as_millis(),
                received_messages,
                video_messages,
                test_delay_messages,
                misc_messages,
                last_message_kind,
                last_message_at.elapsed().as_millis(),
            ));
            stream.close_webrtc().await;
            if SESSION_ID.load(Ordering::SeqCst) == session_id {
                finish_peer_password_challenge(session_id);
                CONNECTION_ACTIVE.store(false, Ordering::SeqCst);
                CONNECTION_ROUTE.store(0, Ordering::SeqCst);
                CONNECTION_TRANSPORT.store(0, Ordering::SeqCst);
                CONNECTION_DELAY_MS.store(0, Ordering::SeqCst);
                CONNECTION_TARGET_BITRATE_KB.store(0, Ordering::SeqCst);
                reset_audio_async();
                reset_display_state();
                clear_peer_message_sender_for_session(session_id);
            }
    });
    if let Ok(mut guard) = PEER_TASK_CONTROL.lock() {
        *guard = Some(PeerTaskControl {
            session_id,
            abort_handle: task.abort_handle(),
            completed: task_completed_receiver,
        });
    }
}

async fn handle_peer_bytes(
    session_id: u64,
    trust: &SharedTrustedSession,
    bytes: &[u8],
    read_jobs: &mut Vec<TransferJob>,
    stream: &mut Stream,
    book_credential: &mut Option<BookCredential>,
) -> &'static str {
    if SESSION_ID.load(Ordering::SeqCst) != session_id { return "stale"; }
    let msg = match PeerMessage::parse_from_bytes(bytes) {
        Ok(m) => m,
        Err(e) => {
            emit_event(&format!(
                "peer message parse failed len={} err={e}",
                bytes.len()
            ));
            return "parse_error";
        }
    };
    match msg.union {
        Some(message::Union::Hash(hash)) => {
            if !record_peer_password_challenge(session_id, &hash) { return "hash"; }
            emit_event("peer message: Hash");
            send_login(session_id, trust, hash, book_credential.take()).await;
            "hash"
        }
        Some(message::Union::LoginResponse(resp)) => {
            emit_event("peer message: LoginResponse");
            let trust_enabled = match resp.union.as_ref() {
                Some(login_response::Union::Error(error)) if error == "2FA Required" || error == "Wrong 2FA Code" => trusted_challenge(trust, &resp),
                Some(login_response::Union::PeerInfo(_)) => { finish_trusted_session(trust, &resp, true); false },
                _ => false,
            };
            match resp.union {
                Some(login_response::Union::Error(err)) => {
                    if handle_peer_password_prompt(session_id, &err) { return "login_response"; }
                    if err == "2FA Required" {
                        close_peer_password_prompt(session_id);
                        emit_event(&format!(
                            "login response: 2fa-required enable_trusted_devices={}",
                            if trust_enabled { 1 } else { 0 }
                        ));
                    } else if err == "Wrong 2FA Code" {
                        close_peer_password_prompt(session_id);
                        emit_event(&format!("login response: 2fa-required enable_trusted_devices={}", if trust_enabled { 1 } else { 0 }));
                        emit_event("login response: 2fa-wrong");
                    } else {
                        finish_peer_password_challenge(session_id);
                        emit_event(&format!("login response: error={err}"));
                        let _ = rust_disconnect();
                    }
                }
                Some(login_response::Union::PeerInfo(info)) => {
                    accept_peer_password_challenge(session_id);
                    let file_clipboard_capable = serde_json::from_str::<serde_json::Value>(&info.platform_additions)
                        .ok().and_then(|v| v.get("has_file_clipboard").and_then(|v| v.as_bool()))
                        == Some(true);
                    if let Ok(mut state) = file_clipboard_state().lock() {
                        if SESSION_ID.load(Ordering::SeqCst) == session_id {
                            state.peer(session_id, file_clipboard_capable, info.platform.eq_ignore_ascii_case("windows"));
                        }
                    }
                    let advertised_impls = serde_json::from_str::<serde_json::Value>(&info.platform_additions).ok()
                        .and_then(|additions| additions.get("supported_privacy_mode_impl").cloned());
                    let privacy_impl = advertised_impls.as_ref().and_then(|value| value.as_array())
                        .and_then(|list| list.iter().find_map(|entry| {
                            let key = entry.as_array()?.first()?.as_str()?;
                            if key == "privacy_mode_impl_mag" { Some(key.to_string()) } else { None }
                        }).or_else(|| list.first().and_then(|entry| entry.as_array())
                            .and_then(|entry| entry.first()).and_then(|key| key.as_str())
                            .map(str::to_string)))
                        .unwrap_or_else(|| "privacy_mode_impl_mag".to_string());
                    if let Ok(mut key) = PRIVACY_IMPL_KEY.lock() { *key = privacy_impl; }
                    let privacy_supported = info.features.as_ref().map(|features| features.privacy_mode).unwrap_or(false)
                        && !info.version.trim().is_empty() && version_at_least(&info.version, [1, 2, 4])
                        && advertised_impls.as_ref().and_then(|value| value.as_array()).map(|list| !list.is_empty()).unwrap_or(true);
                    PEER_PRIVACY_SUPPORTED.store(privacy_supported, Ordering::SeqCst);
                    if PRIVACY_REQUESTED.load(Ordering::SeqCst) && !privacy_supported {
                        PRIVACY_REQUESTED.store(false, Ordering::SeqCst);
                        PRIVACY_STATUS.store(-2, Ordering::SeqCst);
                        emit_event("remote security: privacy_skipped unsupported_peer");
                    }
                    let wayland = info.platform.eq_ignore_ascii_case("linux") &&
                        serde_json::from_str::<serde_json::Value>(&info.platform_additions).ok()
                            .and_then(|v| v.get("is_wayland").and_then(|v| v.as_bool())).unwrap_or(false);
                    PEER_IS_WAYLAND.store(wayland, Ordering::SeqCst);
                    PEER_IS_ONE_KVM.store(input_compat::is_one_kvm(&info.username,
                        &info.displays.iter().map(|d| d.name.clone()).collect::<Vec<_>>()), Ordering::SeqCst);
                    let is_android = info.platform.eq_ignore_ascii_case("android");
                    PEER_IS_ANDROID.store(is_android, Ordering::SeqCst);
                    PEER_SAS_ENABLED.store(info.sas_enabled, Ordering::SeqCst);
                    if let Ok(mut guard) = CURRENT_PEER_PLATFORM.try_lock() {
                        *guard = info.platform.clone();
                    }
                    if let Ok(mut guard) = CURRENT_PEER_VERSION.try_lock() {
                        *guard = info.version.clone();
                    }
                    PEER_SUPPORTS_MULTI_DISPLAY_FRAMES.store(
                        !info.version.trim().is_empty()
                            && version_at_least(&info.version, [1, 2, 4]),
                        Ordering::SeqCst,
                    );
                    let display_count = info.displays.len().min(display_controls::MAX_DISPLAYS).max(1) as i32;
                    let displays: Vec<(i32, i32, i32, i32, bool)> = info
                        .displays
                        .iter()
                        .take(display_controls::MAX_DISPLAYS)
                        .map(|display| {
                            (
                                display.x,
                                display.y,
                                display.width,
                                display.height,
                                display.cursor_embedded,
                            )
                        })
                        .collect();
                    if let Ok(mut guard) = DISPLAY_COUNT.try_lock() {
                        *guard = display_count;
                    }
                    if let Ok(mut guard) = CURRENT_DISPLAY.lock() {
                        *guard = info.current_display;
                    }
                    if let Ok(mut guard) = DISPLAY_INFOS.lock() {
                        *guard = displays;
                    }
                    if let Ok(mut controls) = DISPLAY_CONTROLS.lock() {
                        if SESSION_ID.load(Ordering::SeqCst) == session_id {
                            controls.authenticate(session_id, info.platform.eq_ignore_ascii_case("windows"),
                                &info.displays, info.current_display, info.resolutions.as_ref(), &info.platform_additions);
                        }
                    }
                    emit_event(&format!(
                        "login response: ok/peer info platform={} version={} displays={} current={}",
                        info.platform,
                        info.version,
                        display_count,
                        info.current_display
                    ));
                    send_performance_options(true).await;
                    schedule_auto_unlock(&info.platform);
                }
                _ => {
                    emit_event("login response: ok/peer info");
                    send_performance_options(true).await;
                }
            }
            "login_response"
        }
        Some(message::Union::VideoFrame(frame)) => {
            forward_video_frame(frame);
            "video_frame"
        }
        Some(message::Union::TestDelay(delay)) => {
            send_test_delay_response(delay, stream, true).await;
            "test_delay"
        }
        Some(message::Union::Clipboard(clipboard)) => {
            handle_remote_clipboards(session_id, vec![clipboard]);
            "clipboard"
        }
        Some(message::Union::MultiClipboards(multi_clipboards)) => {
            handle_remote_clipboards(session_id, multi_clipboards.clipboards);
            "multi_clipboards"
        }
        Some(message::Union::Cliprdr(clip)) => {
            if can_exchange_file_clipboard(session_id) {
                let response = tokio::task::spawn_blocking(move || {
                    let mut state = file_clipboard_state().lock().ok()?;
                    if !can_exchange_file_clipboard(session_id) { return None; }
                    state.scope(session_id);
                    state.incoming(clip)
                }).await.ok().flatten();
                if let Some(response) = response { queue_file_clipboard(session_id, response); }
            }
            "file_clipboard"
        }
        Some(message::Union::Misc(misc_msg)) => handle_misc_message(misc_msg, session_id),
        Some(message::Union::PeerInfo(info)) => {
            apply_display_topology(info, session_id);
            "peer_display_topology"
        }
        Some(message::Union::MessageBox(message_box)) if message_box.title == "Virtual display" => {
            if let Ok(mut controls) = DISPLAY_CONTROLS.lock() {
                if SESSION_ID.load(Ordering::SeqCst) == session_id {
                    controls.note_virtual_error(session_id);
                }
            }
            // The peer message can contain arbitrary text. Expose only the failure counter.
            "virtual_display_notice"
        }
        Some(message::Union::AudioFrame(frame)) => {
            handle_audio_frame(&frame.data);
            "audio_frame"
        }
        Some(message::Union::VoiceCallRequest(request)) => {
            communication::receive_request(request);
            "voice_call_request"
        }
        Some(message::Union::VoiceCallResponse(response)) => {
            communication::receive_response(response);
            "voice_call_response"
        }
        Some(message::Union::FileResponse(response)) => {
            handle_file_response(response, read_jobs, stream).await;
            "file_response"
        }
        Some(message::Union::CursorData(cursor)) => {
            handle_remote_cursor_data(cursor);
            "cursor_data"
        }
        Some(message::Union::CursorPosition(position)) => {
            REMOTE_CURSOR_X.store(position.x, Ordering::SeqCst);
            REMOTE_CURSOR_Y.store(position.y, Ordering::SeqCst);
            REMOTE_CURSOR_VALID.store(true, Ordering::SeqCst);
            REMOTE_CURSOR_SEQUENCE.fetch_add(1, Ordering::SeqCst);
            "cursor_position"
        }
        Some(message::Union::CursorId(id)) => {
            select_remote_cursor_image(id);
            "cursor_id"
        }
        Some(_) => {
            emit_event("peer message: unhandled type");
            "unhandled"
        }
        None => {
            emit_event("peer message: empty");
            "empty"
        }
    }
}

fn handle_remote_cursor_data(cursor: CursorData) {
    if cursor.width <= 0 || cursor.height <= 0 || cursor.width > 512 || cursor.height > 512 {
        emit_event(&format!(
            "remote cursor rejected id={} size={}x{} reason=invalid_dimensions",
            cursor.id, cursor.width, cursor.height
        ));
        return;
    }
    let Some(expected) = (cursor.width as usize)
        .checked_mul(cursor.height as usize)
        .and_then(|pixels| pixels.checked_mul(4))
    else {
        emit_event("remote cursor rejected reason=size_overflow");
        return;
    };
    let colors = hbb_common::compress::decompress(&cursor.colors);
    if colors.len() != expected {
        emit_event(&format!(
            "remote cursor rejected id={} size={}x{} rgba={} expected={}",
            cursor.id,
            cursor.width,
            cursor.height,
            colors.len(),
            expected
        ));
        return;
    }
    let image = RemoteCursorImage {
        id: cursor.id,
        hotx: cursor.hotx.clamp(0, cursor.width.saturating_sub(1)),
        hoty: cursor.hoty.clamp(0, cursor.height.saturating_sub(1)),
        width: cursor.width,
        height: cursor.height,
        colors,
    };
    if let Ok(mut guard) = REMOTE_CURSOR_IMAGES.lock() {
        guard.insert(image.id, image.clone());
        while guard.len() > 64 {
            if let Some(stale_id) = guard.keys().copied().find(|id| *id != image.id) {
                guard.remove(&stale_id);
            } else {
                break;
            }
        }
    } else {
        emit_event("remote cursor cache unavailable");
        return;
    }
    REMOTE_CURSOR_IMAGE_ID.store(image.id, Ordering::SeqCst);
    REMOTE_CURSOR_IMAGE_VALID.store(true, Ordering::SeqCst);
    REMOTE_CURSOR_IMAGE_SEQUENCE.fetch_add(1, Ordering::SeqCst);
    emit_event(&format!(
        "remote cursor data id={} size={}x{} hotspot={},{}",
        image.id, image.width, image.height, image.hotx, image.hoty
    ));
}

fn select_remote_cursor_image(id: u64) {
    let found = REMOTE_CURSOR_IMAGES
        .lock()
        .map(|guard| guard.contains_key(&id))
        .unwrap_or(false);
    if found {
        REMOTE_CURSOR_IMAGE_ID.store(id, Ordering::SeqCst);
        REMOTE_CURSOR_IMAGE_VALID.store(true, Ordering::SeqCst);
        REMOTE_CURSOR_IMAGE_SEQUENCE.fetch_add(1, Ordering::SeqCst);
    } else {
        emit_event(&format!("remote cursor id={} not cached", id));
    }
}

async fn handle_file_session_response(
    response: hbb_common::message_proto::FileResponse,
    read_jobs: &mut Vec<TransferJob>,
    write_jobs: &mut Vec<TransferJob>,
    download_state: &mut DownloadBatchState,
    upload_state: &mut Option<UploadTransferState>,
    stream: &mut Stream,
) {
    if consume_file_operation_result(&response) { return; }
    match response.union {
        Some(file_response::Union::Dir(directory)) => {
            if fs::get_job_immutable(directory.id, write_jobs).is_none() {
                let mut response = hbb_common::message_proto::FileResponse::new();
                response.set_dir(directory);
                handle_file_response(response, read_jobs, stream).await;
                return;
            }
            let mut entries = directory.entries;
            fs::transform_windows_path(&mut entries);
            let mut error = String::new();
            if let Some(job) = fs::get_job(directory.id, write_jobs) {
                let previous_total = job.total_size();
                match job.set_files(entries) {
                    Ok(()) => {
                        job.set_finished_size_on_resume();
                        download_state.total_bytes = download_state
                            .total_bytes
                            .saturating_sub(previous_total)
                            .saturating_add(job.total_size());
                    }
                    Err(err) => error = err.to_string(),
                }
            }
            if error.is_empty() {
                set_download_transfer_status("transferring", write_jobs, download_state, "");
            } else {
                set_download_transfer_status("failed", write_jobs, download_state, &error);
                write_jobs.clear();
                download_state.active = false;
            }
        }
        Some(file_response::Union::Digest(digest)) if digest.is_upload => {
            let Some(state) = upload_state.as_mut().filter(|state| state.id == digest.id && !state.waiting_confirmation) else {
                emit_event(&format!("file-session:reply-ignored kind=upload_digest job={}", digest.id));
                return;
            };
            let Some(job) = fs::get_job(digest.id, read_jobs) else { return; };
            let confirm = FileTransferSendConfirmRequest {
                id: digest.id, file_num: digest.file_num,
                union: Some(file_transfer_send_confirm_request::Union::OffsetBlk(0)),
                ..Default::default()
            };
            job.confirm(&confirm).await;
            if stream.send(&fs::new_send_confirm(confirm)).await.is_err() {
                set_file_transfer_status("failed", state.transferred, state.total, "发送文件传输确认失败");
                emit_event(&format!("file-session:upload-failed job={} reason=send_confirm", state.id));
                read_jobs.clear();
                *upload_state = None;
            } else {
                state.watchdog.restart(Instant::now());
                emit_event(&format!("file-session:upload-confirmed job={} file={} overwrite=true", digest.id, digest.file_num));
            }
        }
        Some(file_response::Union::Digest(digest)) => {
            if let Some(job) = fs::get_job(digest.id, write_jobs) {
                job.set_digest(digest.file_size, digest.last_modified);
                let confirm = FileTransferSendConfirmRequest {
                    id: digest.id,
                    file_num: digest.file_num,
                    union: Some(file_transfer_send_confirm_request::Union::OffsetBlk(0)),
                    ..Default::default()
                };
                job.confirm(&confirm).await;
                if let Some(watchdog) = download_state.watchdog.as_mut() { watchdog.restart(Instant::now()); }
                if let Err(error) = stream.send(&fs::new_send_confirm(confirm)).await {
                    set_download_transfer_status(
                        "failed",
                        write_jobs,
                        download_state,
                        &error.to_string(),
                    );
                    write_jobs.clear();
                    download_state.active = false;
                }
            }
        }
        Some(file_response::Union::Block(block)) => {
            if !download_state.active || fs::get_job_immutable(block.id, write_jobs).is_none() {
                emit_event(&format!("file-session:reply-ignored kind=download_block job={}", block.id));
                return;
            }
            let mut error = String::new();
            if let Some(job) = fs::get_job(block.id, write_jobs) {
                // A change of file also publishes the preceding .download file.
                if cfg!(feature = "pc-home") && job.file_num() != block.file_num
                    && job.flush_download().await.is_err()
                {
                    error = "本地文件写入失败".to_owned();
                } else if let Err(err) = job.write(block).await {
                    error = err.to_string();
                }
            }
            if error.is_empty() {
                set_download_transfer_status("transferring", write_jobs, download_state, "");
            } else {
                set_download_transfer_status("failed", write_jobs, download_state, &error);
                write_jobs.clear();
                download_state.active = false;
            }
        }
        Some(file_response::Union::Done(done)) => {
            if let Some(state) = upload_state.as_ref().filter(|state| state.id == done.id && state.waiting_confirmation) {
                set_file_transfer_status_detail("upload", "completed", state.transferred, state.total, "", 1, 1);
                emit_event(&format!("file-session:upload-completed job={} bytes={} total={} confirmed=true", state.id, state.transferred, state.total));
                *upload_state = None;
                return;
            }
            if !download_state.active || fs::get_job_immutable(done.id, write_jobs).is_none() {
                emit_event(&format!("file-session:reply-ignored kind=done job={}", done.id));
                return;
            }
            #[cfg(feature = "pc-home")]
            if let Some(job) = fs::get_job(done.id, write_jobs) {
                if job.flush_download().await.is_err() {
                    set_download_transfer_status("failed", write_jobs, download_state, "本地文件写入失败");
                    write_jobs.clear();
                    download_state.active = false;
                    return;
                }
            }
            if let Some(job) = fs::remove_job(done.id, write_jobs) {
                job.modify_time();
                download_state.completed_bytes = download_state
                    .completed_bytes
                    .saturating_add(job.finished_size());
                download_state.completed_jobs = download_state.completed_jobs.saturating_add(1);
                if let Some(watchdog) = download_state.watchdog.as_mut() { watchdog.restart(Instant::now()); }
            }
            if download_state.active
                && download_state.completed_jobs >= download_state.total_jobs
                && write_jobs.is_empty()
            {
                set_download_transfer_status("completed", write_jobs, download_state, "");
                download_state.active = false;
                emit_event(&format!(
                    "file-session:download-completed items={} bytes={}",
                    download_state.completed_jobs, download_state.completed_bytes
                ));
            } else {
                set_download_transfer_status("transferring", write_jobs, download_state, "");
            }
        }
        Some(file_response::Union::Error(error)) => {
            if let Some(state) = upload_state.as_ref().filter(|state| state.id == error.id) {
                let message = sanitize_remote_value(error.error, 512);
                set_file_transfer_status("failed", state.transferred, state.total, &message);
                emit_event(&format!("file-session:upload-failed job={} reason=remote bytes={} total={}", state.id, state.transferred, state.total));
                read_jobs.clear();
                *upload_state = None;
            } else if download_state.active && fs::get_job_immutable(error.id, write_jobs).is_some() {
                let message = sanitize_remote_value(error.error, 512);
                set_download_transfer_status("failed", write_jobs, download_state, &message);
                emit_event(&format!("file-session:download-failed job={} reason=remote", error.id));
                write_jobs.clear();
                download_state.active = false;
            } else {
                emit_event(&format!("file-session:reply-ignored kind=unmatched_error job={}", error.id));
                let mut response = hbb_common::message_proto::FileResponse::new();
                response.set_error(error);
                handle_file_response(response, read_jobs, stream).await;
            }
        }
        union => {
            let mut response = hbb_common::message_proto::FileResponse::new();
            response.union = union;
            handle_file_response(response, read_jobs, stream).await;
        }
    }
}

async fn handle_file_response(
    response: hbb_common::message_proto::FileResponse,
    read_jobs: &mut Vec<TransferJob>,
    stream: &mut Stream,
) {
    match response.union {
        Some(file_response::Union::Dir(directory)) => {
            let path = sanitize_remote_value(directory.path, 4096);
            let entries = directory
                .entries
                .into_iter()
                .take(2048)
                .filter_map(|entry| {
                    let name = sanitize_remote_value(entry.name, 512);
                    if name.is_empty() {
                        return None;
                    }
                    Some(RemoteDirectoryEntry {
                        name,
                        entry_type: entry.entry_type.value(),
                        size: entry.size,
                        modified_time: entry.modified_time,
                    })
                })
                .collect();
            set_remote_directory_result(RemoteDirectoryResult {
                path,
                entries,
                error: String::new(),
            });
        }
        Some(file_response::Union::Digest(digest)) if digest.is_upload => {
            if let Some(job) = fs::get_job(digest.id, read_jobs) {
                let confirm = FileTransferSendConfirmRequest {
                    id: digest.id,
                    file_num: digest.file_num,
                    union: Some(file_transfer_send_confirm_request::Union::OffsetBlk(0)),
                    ..Default::default()
                };
                job.confirm(&confirm).await;
                if let Err(error) = stream.send(&fs::new_send_confirm(confirm)).await {
                    set_file_transfer_status(
                        "failed",
                        job.finished_size(),
                        job.total_size(),
                        &error.to_string(),
                    );
                }
            }
        }
        Some(file_response::Union::Error(error)) => {
            let message = sanitize_remote_value(error.error, 512);
            if fs::remove_job(error.id, read_jobs).is_some() {
                set_file_transfer_status("failed", 0, 0, &message);
            } else {
                set_remote_directory_result(RemoteDirectoryResult {
                    path: String::new(),
                    entries: Vec::new(),
                    error: message,
                });
            }
        }
        _ => {}
    }
}

fn sanitize_remote_value(value: String, max_len: usize) -> String {
    value
        .chars()
        .filter(|character| !character.is_control())
        .take(max_len)
        .collect()
}

fn set_remote_directory_result(result: RemoteDirectoryResult) {
    if let Ok(json) = serde_json::to_string(&result) {
        if let Ok(mut value) = REMOTE_DIRECTORY_RESULT.lock() {
            *value = json;
        }
    }
}

fn set_file_transfer_status(state: &str, transferred: u64, total: u64, error: &str) {
    set_file_transfer_status_detail("upload", state, transferred, total, error, 0, 1);
}

fn set_download_transfer_status(
    state: &str,
    write_jobs: &[TransferJob],
    download_state: &DownloadBatchState,
    error: &str,
) {
    let active_finished = write_jobs
        .iter()
        .map(TransferJob::finished_size)
        .sum::<u64>();
    let active_total = write_jobs.iter().map(TransferJob::total_size).sum::<u64>();
    let total = download_state
        .total_bytes
        .max(download_state.completed_bytes.saturating_add(active_total));
    set_file_transfer_status_detail(
        "download",
        state,
        download_state
            .completed_bytes
            .saturating_add(active_finished),
        total,
        error,
        download_state.completed_jobs,
        download_state.total_jobs,
    );
}

fn set_file_transfer_status_detail(
    direction: &str,
    state: &str,
    transferred: u64,
    total: u64,
    error: &str,
    completed_items: usize,
    total_items: usize,
) {
    let status = FileTransferStatus {
        session_id: SESSION_ID.load(Ordering::SeqCst),
        state: state.to_string(),
        transferred,
        total,
        error: sanitize_remote_value(error.to_string(), 512),
        direction: direction.to_string(),
        completed_items,
        total_items,
    };
    if let Ok(json) = serde_json::to_string(&status) {
        if let Ok(mut value) = FILE_TRANSFER_STATUS.lock() {
            *value = json;
        }
    }
}

fn apply_display_topology(info: hbb_common::message_proto::PeerInfo, session_id: u64) {
    let Ok(_route) = DISPLAY_SUBSCRIPTION_LOCK.lock() else { return; };
    let Ok(mut controls) = DISPLAY_CONTROLS.lock() else { return; };
    if SESSION_ID.load(Ordering::SeqCst) != session_id || !controls.is_authenticated(session_id) { return; }
    let displays: Vec<_> = info.displays.iter().take(display_controls::MAX_DISPLAYS)
        .map(|d| (d.x, d.y, d.width, d.height, d.cursor_embedded)).collect();
    let count = displays.len();
    if let Ok(mut current) = DISPLAY_INFOS.lock() { *current = displays; }
    if let Ok(mut current) = DISPLAY_COUNT.lock() { *current = count.max(1) as i32; }
    controls.update_topology(session_id, &info.displays, &info.platform_additions);
    // The stock update puts zero in current_display, even if another screen is selected.
    let active = CURRENT_DISPLAY.lock().map(|d| *d).unwrap_or(-1);
    let request_modes = PEER_SUPPORTS_MULTI_DISPLAY_FRAMES.load(Ordering::SeqCst) &&
        controls.take_mode_query(session_id, active);
    drop(controls);
    if request_modes {
        let _ = enqueue_peer_message_for_session(session_id, display_controls::mode_query_message(active));
    }
    REMOTE_CURSOR_SEQUENCE.fetch_add(1, Ordering::SeqCst);
}

fn handle_misc_message(misc_msg: Misc, session_id: u64) -> &'static str {
    match misc_msg.union {
        Some(misc::Union::PermissionInfo(permission)) => {
            let kind = permission.permission.value();
            if kind == 0 {
                if let Ok(mut controls) = DISPLAY_CONTROLS.lock() {
                    if SESSION_ID.load(Ordering::SeqCst) == session_id {
                        controls.permission(session_id, permission.enabled);
                    }
                }
            }
            if matches!(kind, 2 | 4) && SESSION_ID.load(Ordering::SeqCst) == session_id {
                if let Ok(mut state) = file_clipboard_state().lock() {
                    if SESSION_ID.load(Ordering::SeqCst) == session_id {
                        state.permission(session_id, kind, permission.enabled);
                    }
                }
            }
            if permission.permission.value() == 8 && !permission.enabled {
                PRIVACY_REQUESTED.store(false, Ordering::SeqCst);
                PEER_PRIVACY_SUPPORTED.store(false, Ordering::SeqCst);
                PRIVACY_STATUS.store(-2, Ordering::SeqCst);
                emit_event("remote security: privacy_permission_denied");
            }
            "misc_permission"
        }
        Some(misc::Union::BackNotification(notification)) => {
            if let Some(hbb_common::message_proto::back_notification::Union::PrivacyModeState(state)) =
                notification.union {
                let code = state.value();
                PRIVACY_ACTIVE.store(code == 4, Ordering::SeqCst);
                PRIVACY_STATUS.store(match code { 4 => 2, 8 | 9 | 11 => 0, _ => -2 }, Ordering::SeqCst);
                emit_event(&format!("remote security: privacy_result state={code}"));
            }
            "misc_back_notification"
        }
        Some(misc::Union::ChatMessage(chat)) => {
            communication::receive_chat(chat.text);
            "chat_message"
        }
        Some(misc::Union::AudioFormat(format)) => {
            handle_audio_format(format);
            "misc_audio_format"
        }
        Some(misc::Union::SwitchDisplay(display)) => {
            if display.display < 0 || display.display as usize >= display_controls::MAX_DISPLAYS ||
                SESSION_ID.load(Ordering::SeqCst) != session_id { return "misc_switch_display_ignored"; }
            let index = display.display as usize;
            // The HarmonyOS client owns a single selected surface. Keep the
            // local selection as the source of truth because an acknowledgement
            // from an old subscription can still be queued ahead of the new
            // capture set and must not switch the UI back.
            let selected_display = CURRENT_DISPLAY.try_lock().map(|guard| *guard).unwrap_or(0);
            if let Ok(mut guard) = DISPLAY_INFOS.lock() {
                if guard.len() <= index {
                    guard.resize(index + 1, (0, 0, 0, 0, false));
                }
                let previous = guard[index];
                guard[index] = (
                    display.x,
                    display.y,
                    if display.width > 0 {
                        display.width
                    } else {
                        previous.2
                    },
                    if display.height > 0 {
                        display.height
                    } else {
                        previous.3
                    },
                    display.cursor_embedded,
                );
            }
            if let Ok(mut controls) = DISPLAY_CONTROLS.lock() {
                if SESSION_ID.load(Ordering::SeqCst) == session_id {
                    controls.update_modes(session_id, display.display, display.resolutions.as_ref());
                }
            }
            REMOTE_CURSOR_SEQUENCE.fetch_add(1, Ordering::SeqCst);
            emit_event(&format!(
                "switch display received display={} selected={} size={}x{} cursor_embedded={}",
                display.display,
                selected_display,
                display.width,
                display.height,
                display.cursor_embedded
            ));
            "misc_switch_display"
        }
        Some(misc::Union::CloseReason(reason)) => {
            emit_event(&format!(
                "peer close reason class={}",
                session_recovery::classify_peer_close_reason(&reason)
            ));
            "misc_close_reason"
        }
        Some(_) => {
            emit_event("peer message: Misc kind=other");
            "misc_other"
        }
        None => {
            emit_event("peer message: Misc kind=empty");
            "misc_empty"
        }
    }
}

fn handle_audio_format(format: AudioFormat) {
    let sample_rate = format.sample_rate as i32;
    let channels = format.channels.clamp(1, 2) as i32;
    let start_result = match AUDIO_START_CALLBACK.try_lock() {
        Ok(guard) => guard.map(|cb| cb(sample_rate, channels)).unwrap_or(-1),
        Err(_) => -1,
    };
    emit_event(&format!(
        "audio format received sample_rate={} channels={} start_result={}",
        sample_rate, channels, start_result
    ));
}

fn handle_audio_frame(data: &[u8]) {
    if data.is_empty() {
        return;
    }
    let frame_cb = match AUDIO_FRAME_CALLBACK.try_lock() {
        Ok(guard) => *guard,
        Err(_) => None,
    };
    if let Some(cb) = frame_cb {
        cb(data.as_ptr(), data.len() as i32);
    }
}

fn reset_audio() {
    let stop_cb = match AUDIO_STOP_CALLBACK.try_lock() {
        Ok(guard) => *guard,
        Err(_) => None,
    };
    if let Some(cb) = stop_cb {
        cb();
    }
}

fn reset_audio_async() {
    if AUDIO_RESET_IN_PROGRESS.swap(true, Ordering::SeqCst) {
        return;
    }
    thread::spawn(|| {
        reset_audio();
        AUDIO_RESET_IN_PROGRESS.store(false, Ordering::SeqCst);
    });
}

fn handle_remote_clipboards(session_id: u64, clipboards: Vec<Clipboard>) {
    let Some(revision) = clipboard_permission_revision(session_id) else { return; };
    let Some(clipboard) = clipboards
        .into_iter()
        .find(|item| item.format.enum_value() == Ok(ClipboardFormat::Text))
    else {
        return;
    };

    let content = if clipboard.compress {
        hbb_common::compress::decompress(&clipboard.content)
    } else {
        clipboard.content.to_vec()
    };
    let Ok(text) = String::from_utf8(content) else {
        return;
    };
    if text.is_empty() || text.as_bytes().contains(&0) {
        return;
    }
    {
        let mut guard = REMOTE_CLIPBOARD_TEXT.lock().unwrap_or_else(|e| e.into_inner());
        if session_id != SESSION_ID.load(Ordering::SeqCst) { return; }
        *guard = Some((session_id, revision, text));
    }
    emit_event("remote clipboard text received");
}

fn clear_clipboard_state() {
    if let Ok(mut delivery) = CLIPBOARD_DELIVERY.lock() { delivery.invalidate(); }
    *REMOTE_CLIPBOARD_TEXT.lock().unwrap_or_else(|e| e.into_inner()) = None;
    if let Ok(mut state) = file_clipboard_state().lock() {
        state.scope(SESSION_ID.load(Ordering::SeqCst));
    }
}

fn login_challenge_response(password: &[u8], first_hash: bool, hash: &Hash) -> Vec<u8> {
    if password.is_empty() { return Vec::new(); }
    let mut second = Sha256::new();
    if first_hash {
        second.update(password);
    } else {
        let mut first = Sha256::new();
        first.update(password);
        first.update(hash.salt.as_bytes());
        second.update(first.finalize());
    }
    second.update(hash.challenge.as_bytes());
    second.finalize().to_vec()
}

async fn send_login(session_id: u64, trust: &SharedTrustedSession, hash: Hash, book_credential: Option<BookCredential>) {
    if SESSION_ID.load(Ordering::SeqCst) != session_id { return; }
    let (routed, identity) = match PEER_PASSWORD_GATE.lock() {
        Ok(gate) => (gate.route_source(session_id).is_some(), gate.route_identity(session_id)),
        Err(_) => return,
    };
    let response_password = if let Some(credential) = book_credential {
        emit_event(if credential.first_hash { "address-book-auth phase=challenge source=personal" }
            else { "address-book-auth phase=challenge source=shared" });
        login_challenge_response(&credential.bytes, credential.first_hash, &hash)
    } else if routed {
        if let Some(mut password) = verified_route_password(session_id, identity).await {
            let value = login_challenge_response(&password, false, &hash);
            password.fill(0);
            value
        } else {
            Vec::new()
        }
    } else {
        PASSWORD_HASH.lock().map(|password| login_challenge_response(&password, false, &hash)).unwrap_or_default()
    };
    let Some(out) = build_peer_login(session_id, trust, response_password) else { return; };
    match enqueue_peer_message_for_session(session_id, out) {
        Ok(_) => {
            emit_event("peer-login: request_queued");
            emit_event(&format!("remote security: lock_option_sent enabled={}",
                LOCK_AFTER_DISCONNECT.load(Ordering::SeqCst)));
        }
        Err(_) => emit_event("peer-login: queue_failed"),
    }
}

fn build_peer_login(session_id: u64, trust: &SharedTrustedSession, response_password: Vec<u8>) -> Option<PeerMessage> {
    if SESSION_ID.load(Ordering::SeqCst) != session_id { return None; }
    let performance = performance_config();
    let peer_id = match CURRENT_PEER_ID.lock() {
        Ok(guard) => guard.clone(),
        Err(_) => String::new(),
    };
    let client_hwid = match CURRENT_CLIENT_HWID.lock() {
        Ok(guard) => guard.clone(),
        Err(_) => Vec::new(),
    };
    let client_id = match CURRENT_CLIENT_ID.lock() {
        Ok(guard) => guard.clone(),
        Err(_) => "harmony-client".to_string(),
    };
    let mut login = LoginRequest {
        username: peer_id,
        password: response_password.into(),
        my_id: client_id,
        my_name: "芝麻远控 HarmonyOS".to_string(),
        my_platform: "HarmonyOS".to_string(),
        option: MessageField::some(OptionMessage {
            lock_after_session_end: if LOCK_AFTER_DISCONNECT.load(Ordering::SeqCst) {
                hbb_common::message_proto::option_message::BoolOption::Yes
            } else {
                hbb_common::message_proto::option_message::BoolOption::NotSet
            }.into(),
            supported_decoding: MessageField::some(supported_decoding_options(false)),
            image_quality: performance.quality.into(),
            custom_image_quality: performance.wire_quality(),
            custom_fps: performance.fps,
            disable_audio: if REMOTE_AUDIO_ENABLED.load(Ordering::SeqCst) {
                hbb_common::message_proto::option_message::BoolOption::No
            } else {
                hbb_common::message_proto::option_message::BoolOption::Yes
            }
            .into(),
            enable_file_transfer: hbb_common::message_proto::option_message::BoolOption::Yes.into(),
            show_remote_cursor: if SHOW_REMOTE_CURSOR.load(Ordering::SeqCst) {
                hbb_common::message_proto::option_message::BoolOption::Yes
            } else {
                hbb_common::message_proto::option_message::BoolOption::No
            }
            .into(),
            ..Default::default()
        }),
        session_id: PROTOCOL_SESSION_ID.load(Ordering::SeqCst),
        version: RUSTDESK_PROTOCOL_VERSION.to_string(),
        // Do not set os_login unless real system credentials were requested.
        hwid: client_hwid.into(),
        ..Default::default()
    };

    if observer::watching(session_id) {
        observer::restrict_options(login.option.as_mut()?);
    }
    if let Ok(mut session) = trust.lock() {
        if session.session_id != session_id || SESSION_ID.load(Ordering::SeqCst) != session_id { return None; }
        session.apply_login(&mut login);
    } else { return None; }

    let mut out = PeerMessage::new();
    out.set_login_request(login);
    Some(out)
}

async fn send_performance_options(refresh_video: bool) {
    let performance = performance_config();
    let mut misc = Misc::new();
    misc.set_option(OptionMessage {
        image_quality: performance.quality.into(),
        custom_image_quality: performance.wire_quality(),
        custom_fps: performance.fps,
        supported_decoding: MessageField::some(supported_decoding_options(false)),
        disable_audio: if REMOTE_AUDIO_ENABLED.load(Ordering::SeqCst) {
            hbb_common::message_proto::option_message::BoolOption::No
        } else {
            hbb_common::message_proto::option_message::BoolOption::Yes
        }
        .into(),
        show_remote_cursor: if SHOW_REMOTE_CURSOR.load(Ordering::SeqCst) {
            hbb_common::message_proto::option_message::BoolOption::Yes
        } else {
            hbb_common::message_proto::option_message::BoolOption::No
        }
        .into(),
        ..Default::default()
    });
    let mut msg = PeerMessage::new();
    msg.set_misc(misc);
    match send_peer_message_async(msg).await {
        Ok(_) => emit_event(&format!(
            "performance options sent fps={} quality={} custom_bitrate_percent={} codec={} h264={} vp9={} vp8={} av1={} h265={}",
            performance.fps,
            performance.quality.value(),
            performance.custom_quality,
            preferred_codec_name(false),
            H264_DECODER_SUPPORTED.load(Ordering::SeqCst),
            VP9_DECODER_SUPPORTED.load(Ordering::SeqCst),
            VP8_DECODER_SUPPORTED.load(Ordering::SeqCst),
            AV1_DECODER_SUPPORTED.load(Ordering::SeqCst),
            H265_DECODER_SUPPORTED.load(Ordering::SeqCst)
        )),
        Err(e) => emit_event(&format!("performance options send failed: {e}")),
    }

    send_auto_adjust_fps(performance.fps as u32).await;

    if refresh_video {
        let mut misc = Misc::new();
        misc.set_refresh_video(true);
        let mut msg = PeerMessage::new();
        msg.set_misc(misc);
        match send_peer_message_async(msg).await {
            Ok(_) => emit_event("refresh video sent"),
            Err(e) => emit_event(&format!("refresh video send failed: {e}")),
        }
        let mut received_misc = Misc::new();
        received_misc.set_video_received(true);
        let mut received_msg = PeerMessage::new();
        received_msg.set_misc(received_misc);
        match send_peer_message_async(received_msg).await {
            Ok(_) => emit_event("initial video received ack sent"),
            Err(e) => emit_event(&format!("initial video received ack failed: {e}")),
        }
    }
}

fn supported_decoding_options(prefer_vp9: bool) -> SupportedDecoding {
    let prefer_vp9 = prefer_vp9 || session_recording::status() > 0;
    let h264_supported = H264_DECODER_SUPPORTED.load(Ordering::SeqCst);
    let vp9_supported = VP9_DECODER_SUPPORTED.load(Ordering::SeqCst);
    let vp8_supported = VP8_DECODER_SUPPORTED.load(Ordering::SeqCst);
    let av1_supported = AV1_DECODER_SUPPORTED.load(Ordering::SeqCst);
    let h265_supported = H265_DECODER_SUPPORTED.load(Ordering::SeqCst);
    // Match the official RustDesk negotiation policy: advertise every decoder
    // that is actually available and let the controlled peer choose the best
    // mutually supported codec. The server's Auto preference favors H.265
    // over H.264 when hardware encoding is available. VP9 is pinned only by
    // the explicit decoder-recovery path.
    let use_vp9 = prefer_vp9 && vp9_supported;
    SupportedDecoding {
        ability_vp8: if vp8_supported { 1 } else { 0 },
        ability_vp9: if vp9_supported { 1 } else { 0 },
        ability_av1: if av1_supported { 1 } else { 0 },
        ability_h264: if h264_supported { 1 } else { 0 },
        ability_h265: if h265_supported { 1 } else { 0 },
        prefer: if use_vp9 {
            supported_decoding::PreferCodec::VP9.into()
        } else {
            supported_decoding::PreferCodec::Auto.into()
        },
        i444: MessageField::some(CodecAbility {
            ..Default::default()
        }),
        ..Default::default()
    }
}

fn preferred_codec_name(prefer_vp9: bool) -> &'static str {
    let vp9_supported = VP9_DECODER_SUPPORTED.load(Ordering::SeqCst);
    if prefer_vp9 && vp9_supported {
        "vp9"
    } else {
        "auto"
    }
}

async fn send_auto_adjust_fps(fps: u32) {
    let mut misc = Misc::new();
    misc.set_auto_adjust_fps(fps);
    let mut msg = PeerMessage::new();
    msg.set_misc(misc);
    match send_peer_message_async(msg).await {
        Ok(_) => emit_event(&format!("auto adjust fps sent fps={fps}")),
        Err(e) => emit_event(&format!("auto adjust fps send failed: {e}")),
    }
}

async fn send_auto_adjust_fps_if_due() {
    let now = now_ms();
    let last = LAST_FPS_HINT_MS.load(Ordering::Relaxed);
    if now.saturating_sub(last) < 3000 {
        return;
    }
    LAST_FPS_HINT_MS.store(now, Ordering::Relaxed);
    let performance = performance_config();
    send_auto_adjust_fps(performance.fps as u32).await;
}

fn performance_config() -> PerformanceConfig {
    let configured = PERFORMANCE_CONFIG
        .lock()
        .map(|guard| *guard)
        .unwrap_or(PerformanceConfig::DEFAULT);
    configured.for_session_with_priority(
        GAME_MODE.load(Ordering::SeqCst),
        GAME_FPS_CAP.load(Ordering::SeqCst),
        HIGH_PERFORMANCE_PRIORITY.load(Ordering::SeqCst),
        BACKGROUND_VIDEO_MODE.load(Ordering::SeqCst),
        USING_PUBLIC_SERVER.load(Ordering::SeqCst) && CONNECTION_ROUTE.load(Ordering::SeqCst) != 1,
    )
}

async fn send_test_delay_response(delay: TestDelay, stream: &mut Stream, report_quality: bool) {
    let should_respond = !delay.from_client;
    if let Some((delay_ms, target_bitrate_kb)) = test_delay_quality_values(&delay).filter(|_| report_quality) {
        CONNECTION_DELAY_MS.store(delay_ms, Ordering::Relaxed);
        CONNECTION_TARGET_BITRATE_KB.store(target_bitrate_kb, Ordering::Relaxed);
        let seq = ((CONNECTION_DELAY_SAMPLE.load(Ordering::SeqCst) >> 32) as u32).wrapping_add(1).max(1);
        CONNECTION_DELAY_SAMPLE.store(((seq as u64) << 32) | delay_ms as u32 as u64, Ordering::SeqCst);
    }
    emit_event(&format!(
        "test delay received time={} from_client={} last_delay={} target_bitrate={} action={}",
        delay.time,
        delay.from_client,
        delay.last_delay,
        delay.target_bitrate,
        if should_respond { "respond" } else { "ignore" },
    ));
    if !should_respond {
        send_auto_adjust_fps_if_due().await;
        return;
    }
    let mut msg = PeerMessage::new();
    msg.set_test_delay(delay);
    if let Err(e) = stream.send(&msg).await {
        emit_event(&format!(
            "test delay response send failed: {}",
            sanitize_remote_value(e.to_string(), 256)
        ));
    } else {
        emit_event("test delay response sent");
    }
    send_auto_adjust_fps_if_due().await;
}

fn test_delay_quality_values(delay: &TestDelay) -> Option<(i32, i32)> {
    if delay.from_client {
        None
    } else {
        Some((
            i32::try_from(delay.last_delay).unwrap_or(i32::MAX),
            i32::try_from(delay.target_bitrate).unwrap_or(i32::MAX),
        ))
    }
}

fn forward_video_frame(frame: VideoFrame) {
    let frame_display = frame.display.max(0);
    let current_display = CURRENT_DISPLAY.lock().map(|guard| *guard).unwrap_or(0);
    let secondary = SECONDARY_DISPLAY.load(Ordering::SeqCst);
    let destination = multi_display_routing::frame_destination(
        frame_display,
        current_display,
        (secondary >= 0).then_some(secondary),
        PEER_SUPPORTS_MULTI_DISPLAY_FRAMES.load(Ordering::SeqCst),
    );
    if destination == multi_display_routing::FrameDestination::Drop {
        let now = now_ms();
        let last = LAST_DROPPED_DISPLAY_FRAME_LOG_MS.load(Ordering::Relaxed);
        if now.saturating_sub(last) >= 2_000
            && LAST_DROPPED_DISPLAY_FRAME_LOG_MS
                .compare_exchange(last, now, Ordering::Relaxed, Ordering::Relaxed)
                .is_ok()
        {
            emit_event(&format!(
                "video frame: ignored stale display={} selected={}",
                frame_display, current_display
            ));
        }
        return;
    }
    let forwarded = match frame.union {
        Some(video_frame::Union::Vp9s(frames)) => forward_frame_for_destination(frames, b'V', destination),
        Some(video_frame::Union::H264s(frames)) => forward_frame_for_destination(frames, b'H', destination),
        Some(video_frame::Union::H265s(frames)) => forward_frame_for_destination(frames, b'5', destination),
        Some(video_frame::Union::Vp8s(frames)) => forward_frame_for_destination(frames, b'8', destination),
        Some(video_frame::Union::Av1s(frames)) => forward_frame_for_destination(frames, b'A', destination),
        Some(video_frame::Union::Rgb(_)) => {
            emit_event("video frame: rgb metadata without raw payload");
            0
        }
        Some(video_frame::Union::Yuv(_)) => {
            emit_event("video frame: yuv metadata without raw payload");
            0
        }
        Some(_) => {
            emit_event("video frame: unknown union");
            0
        }
        None => {
            emit_event("video frame: empty union");
            0
        }
    };
    if forwarded == 0 {
        emit_event("video frame: empty data");
        return;
    }
    if matches!(destination, multi_display_routing::FrameDestination::Primary(_)) &&
        PRIVACY_REQUESTED.load(Ordering::SeqCst) && current_display == 0 &&
        !PRIVACY_REQUEST_SENT.swap(true, Ordering::SeqCst) {
        PRIVACY_STATUS.store(1, Ordering::SeqCst);
        let result = send_privacy_toggle(true);
        emit_event(&format!("remote security: privacy_on_request queued={}", result == 0));
        if result != 0 {
            PRIVACY_REQUEST_SENT.store(false, Ordering::SeqCst);
            PRIVACY_STATUS.store(-2, Ordering::SeqCst);
        }
    }
    queue_video_received_if_due();
}

fn send_privacy_toggle(on: bool) -> i32 {
    let mut misc = Misc::new();
    let impl_key = PRIVACY_IMPL_KEY.lock().map(|key| key.clone()).unwrap_or_default();
    misc.set_toggle_privacy_mode(TogglePrivacyMode {
        impl_key, on, ..Default::default()
    });
    let mut msg = PeerMessage::new();
    msg.set_misc(misc);
    queue_peer_message(msg)
}

#[no_mangle]
pub extern "C" fn rust_set_privacy_mode(on: i32) -> i32 {
    if observer::active() { return -1; }
    if !CONNECTION_ACTIVE.load(Ordering::SeqCst) || FILE_ONLY_SESSION.load(Ordering::SeqCst) { return -1; }
    if on != 0 && !PEER_PRIVACY_SUPPORTED.load(Ordering::SeqCst) {
        emit_event("remote security: privacy_toggle_rejected unsupported_or_denied");
        return -2;
    }
    if on != 0 && CURRENT_DISPLAY.lock().map(|display| *display != 0).unwrap_or(true) {
        emit_event("remote security: privacy_toggle_rejected switch_to_display_1");
        return -3;
    }
    let result = send_privacy_toggle(on != 0);
    if result == 0 {
        PRIVACY_REQUESTED.store(on != 0, Ordering::SeqCst);
        PRIVACY_REQUEST_SENT.store(on != 0, Ordering::SeqCst);
        PRIVACY_STATUS.store(1, Ordering::SeqCst);
    }
    emit_event(&format!("remote security: privacy_toggle on={} queued={}", on != 0, result == 0));
    result
}

#[no_mangle]
pub extern "C" fn rust_get_privacy_mode_state() -> i32 {
    PRIVACY_STATUS.load(Ordering::SeqCst)
}

fn schedule_auto_unlock(platform: &str) {
    let configured = CURRENT_CONNECTION_CONFIG.lock().ok()
        .and_then(|config| config.as_ref().map(|config| config.os_password.clone()))
        .unwrap_or_default();
    if configured.is_empty() { return; }
    if !LOCK_AFTER_DISCONNECT.load(Ordering::SeqCst) {
        emit_event("remote security: auto_unlock_skipped lock_after_disconnect_off");
        return;
    }
    if !PEER_E2EE.load(Ordering::SeqCst) {
        emit_event("remote security: auto_unlock_skipped e2ee_unavailable");
        return;
    }
    if !["windows", "linux", "macos", "mac os"].iter().any(|name| platform.eq_ignore_ascii_case(name)) {
        emit_event("remote security: auto_unlock_skipped unsupported_platform");
        return;
    }
    if AUTO_UNLOCK_SENT.swap(true, Ordering::SeqCst) { return; }
    let session_id = SESSION_ID.load(Ordering::SeqCst);
    emit_event("remote security: auto_unlock_scheduled");
    thread::spawn(move || {
        if SESSION_ID.load(Ordering::SeqCst) != session_id { return; }
        // Wake the remote OS sign-in screen, following the desktop client's activation sequence.
        let _ = rust_send_mouse_event(0.0, 0.0, 2, 0);
        thread::sleep(Duration::from_millis(50));
        let _ = rust_send_mouse_event(0.0, 0.0, 0, 0);
        thread::sleep(Duration::from_millis(50));
        let _ = rust_send_mouse_event(3.0, 3.0, 0, 0);
        thread::sleep(Duration::from_millis(50));
        let _ = rust_send_mouse_event(0.0, 0.0, 1, 0);
        let _ = rust_send_mouse_event(0.0, 0.0, 2, 0);
        thread::sleep(Duration::from_millis(1200));
        if SESSION_ID.load(Ordering::SeqCst) != session_id || !PEER_E2EE.load(Ordering::SeqCst) {
            emit_event("remote security: auto_unlock_cancelled session_changed");
            return;
        }
        let mut password_event = KeyEvent::new();
        password_event.mode = KeyboardMode::Legacy.into();
        password_event.press = true;
        password_event.set_seq(configured);
        let mut msg = PeerMessage::new();
        msg.set_key_event(password_event);
        if queue_peer_message(msg) != 0 {
            emit_event("remote security: auto_unlock_failed password_queue");
            return;
        }
        let mut enter = KeyEvent::new();
        enter.mode = KeyboardMode::Legacy.into();
        enter.press = true;
        enter.set_control_key(ControlKey::Return);
        let mut msg = PeerMessage::new();
        msg.set_key_event(enter);
        emit_event(&format!("remote security: auto_unlock_queued success={}", queue_peer_message(msg) == 0));
    });
}

fn should_forward_video_display(
    frame_display: i32,
    current_display: i32,
    supports_display_tag: bool,
) -> bool {
    matches!(multi_display_routing::frame_destination(frame_display, current_display, None, supports_display_tag),
        multi_display_routing::FrameDestination::Primary(_))
}

fn forward_frame_for_destination(frames: EncodedVideoFrames, codec: u8,
                                 destination: multi_display_routing::FrameDestination) -> usize {
    match destination {
        multi_display_routing::FrameDestination::Primary(display) => forward_encoded_frames(frames, codec, display),
        multi_display_routing::FrameDestination::Secondary(display) => {
            let callback = SECONDARY_FRAME_CALLBACK.lock().ok().and_then(|guard| *guard);
            let Some(cb) = callback else { return 0; };
            let Some((_, _, width, height)) = session_health::display_rect_for_index(display, &DISPLAY_INFOS)
                else { return 0; };
            let mut forwarded = 0;
            for frame in frames.frames {
                // A close or topology switch may have occurred during this batch.
                if SECONDARY_DISPLAY.load(Ordering::SeqCst) != display { break; }
                if frame.data.is_empty() { continue; }
                cb(frame.data.as_ptr(), frame.data.len() as i32, width, height,
                    i32::from(frame.key), frame.pts, display, i32::from(codec));
                forwarded += 1;
            }
            forwarded
        }
        multi_display_routing::FrameDestination::Drop => 0,
    }
}

#[no_mangle]
pub extern "C" fn rust_start_recording(path: *const c_char) -> i32 {
    if !CONNECTION_ACTIVE.load(Ordering::SeqCst) || FILE_ONLY_SESSION.load(Ordering::SeqCst) { return -1; }
    let Some(path) = cstr_to_string(path) else { return -1; };
    let result = session_recording::start(&path);
    if result != 0 { return result; }
    if rust_fallback_video_to_vp9() != 0 { session_recording::stop(); return -4; }
    0
}
#[no_mangle]
pub extern "C" fn rust_stop_recording() -> i32 {
    let status = session_recording::stop();
    runtime().spawn(async { send_performance_options(true).await; });
    status
}
#[no_mangle]
pub extern "C" fn rust_get_recording_status() -> i32 { session_recording::status() }

fn forward_encoded_frames(frames: EncodedVideoFrames, codec_tag: u8, display: i32) -> usize {
    let frame_count = frames.frames.len();
    if frame_count > 1 {
        emit_event(&format!("video frame: batch count={frame_count}"));
    }
    let callback = FRAME_CALLBACK.lock().ok().and_then(|guard| *guard);
    let Some(cb) = callback else {
        return 0;
    };
    let Some((_, _, width, height)) = session_health::display_rect_for_index(display, &DISPLAY_INFOS) else {
        // Wait for real display metadata, never rebuild using invented dimensions.
        return 0;
    };
    let mut forwarded = 0;
    for frame in frames.frames {
        if frame.data.is_empty() {
            continue;
        }
        session_recording::frame(&frame.data, codec_tag, frame.key, width, height);
        let mut tagged = Vec::with_capacity(frame.data.len() + 5);
        tagged.extend_from_slice(b"SRD0");
        tagged.push(codec_tag);
        tagged.extend_from_slice(&frame.data);
        cb(
            tagged.as_ptr(),
            tagged.len() as i32,
            width,
            height,
            i32::from(frame.key),
            frame.pts,
        );
        forwarded += 1;
    }
    forwarded
}

fn queue_video_received_if_due() {
    let now = now_ms();
    let last = LAST_VIDEO_RECEIVED_MS.load(Ordering::Relaxed);
    if now.saturating_sub(last) < 1000 {
        return;
    }
    LAST_VIDEO_RECEIVED_MS.store(now, Ordering::Relaxed);
    let _ = queue_video_received();
}

fn queue_video_received() -> i32 {
    let mut misc = Misc::new();
    misc.set_video_received(true);
    let mut msg = PeerMessage::new();
    msg.set_misc(misc);
    queue_peer_message(msg)
}

fn current_display_rect() -> Option<(i32, i32, i32, i32)> {
    session_health::display_rect(&CURRENT_DISPLAY, &DISPLAY_INFOS)
}

fn current_display_origin() -> (i32, i32) {
    let (x, y, _, _) = current_display_rect().unwrap_or((0, 0, 0, 0));
    (x, y)
}

fn queue_peer_message(msg: PeerMessage) -> i32 {
    if let Some(message::Union::MouseEvent(mouse)) = &msg.union {
        if !display_controls::is_button_release(mouse.mask) && display_resize_pending() { return -3; }
    }
    trace_input_message("queue", &msg);
    if !CONNECTION_ACTIVE.load(Ordering::SeqCst) {
        emit_event("peer message send failed: not connected");
        return -1;
    }
    enqueue_peer_message(msg).map(|_| 0).unwrap_or_else(|e| {
        emit_event(&format!("peer message send failed: {e}"));
        -2
    })
}

fn request_graceful_peer_close(session_id: u64) -> bool {
    let sender = PEER_MESSAGE_SENDER.lock().ok().and_then(|guard| {
        guard
            .as_ref()
            .filter(|(stored_session_id, _)| *stored_session_id == session_id)
            .map(|(_, sender)| sender.clone())
    });
    let Some(sender) = sender else {
        emit_event("close request: active sender unavailable");
        return false;
    };
    let (completed, receiver) = mpsc::channel();
    if let Err(error) = sender.send(QueuedPeerCommand::Close {
        session_id,
        completed,
    }) {
        emit_event(&format!("close request: command send failed: {error}"));
        return false;
    }
    if receiver.recv_timeout(Duration::from_millis(250)).is_err() {
        emit_event("close request: completion timeout");
        return false;
    }
    true
}

fn finish_peer_task(session_id: u64, graceful_close_completed: bool) {
    let control = PEER_TASK_CONTROL.lock().ok().and_then(|mut guard| {
        if guard
            .as_ref()
            .is_some_and(|control| control.session_id == session_id)
        {
            guard.take()
        } else {
            None
        }
    });
    let Some(control) = control else {
        return;
    };
    if !graceful_close_completed {
        emit_event("peer task abort: unresponsive session");
        control.abort_handle.abort();
    }
    if control
        .completed
        .recv_timeout(Duration::from_millis(500))
        .is_err()
    {
        emit_event("peer task abort: completion timeout");
        control.abort_handle.abort();
        let _ = control.completed.recv_timeout(Duration::from_millis(250));
    }
}

fn mark_connection_lost(session_id: u64, reason: &str) {
    let mut trust = TRUSTED_SESSION.lock().unwrap_or_else(|e| e.into_inner());
    if SESSION_ID.load(Ordering::SeqCst) != session_id {
        emit_event("skip stale connection lost");
        return;
    }
    *trust = None;
    SESSION_ID.fetch_add(1, Ordering::SeqCst);
    finish_peer_password_challenge(session_id);
    drop(trust);
    let _ = reason; // Transport errors can contain endpoint or untrusted peer data.
    emit_event("peer transport interrupted");
    communication::reset();
    CONNECTION_ACTIVE.store(false, Ordering::SeqCst);
    set_file_transfer_status("failed", 0, 0, "connection lost");
    CONNECTION_ROUTE.store(0, Ordering::SeqCst);
    CONNECTION_TRANSPORT.store(0, Ordering::SeqCst);
    CONNECTION_DELAY_MS.store(0, Ordering::SeqCst);
    CONNECTION_TARGET_BITRATE_KB.store(0, Ordering::SeqCst);
    reset_audio_async();
    reset_display_state();
    clear_peer_message_sender_for_session(session_id);
    PEER_E2EE.store(false, Ordering::SeqCst);
    if let Ok(mut state) = file_clipboard_state().lock() {
        state.scope(SESSION_ID.load(Ordering::SeqCst));
    }
    if let Ok(mut config) = CURRENT_CONNECTION_CONFIG.lock() { *config = None; }
    if let Ok(mut guard) = CONNECTION.try_lock() {
        *guard = None;
    }
}

async fn send_peer_message_async(msg: PeerMessage) -> Result<(), hbb_common::anyhow::Error> {
    enqueue_peer_message(msg)
}

fn enqueue_peer_message(msg: PeerMessage) -> Result<(), hbb_common::anyhow::Error> {
    let session_id = SESSION_ID.load(Ordering::SeqCst);
    enqueue_peer_message_for_session(session_id, msg)
}

fn enqueue_peer_message_for_session(session_id: u64, mut msg: PeerMessage) -> Result<(), hbb_common::anyhow::Error> {
    if observer::watching(session_id) {
        if !observer::allows_message(&msg) {
            return Err(hbb_common::anyhow::anyhow!("view-only session"));
        }
        if let Some(message::Union::Misc(misc)) = &mut msg.union {
            if let Some(misc::Union::Option(option)) = &mut misc.union {
                observer::restrict_options(option);
            }
        }
    }
    if SESSION_ID.load(Ordering::SeqCst) != session_id {
        return Err(hbb_common::anyhow::anyhow!("stale session"));
    }
    if FILE_ONLY_SESSION.load(Ordering::SeqCst) {
        // File-only sessions have no screen/control stream; only authentication
        // and explicit file-manager messages may use their sender.
        if !matches!(msg.union, Some(message::Union::Auth2fa(_)) | Some(message::Union::LoginRequest(_)) |
            Some(message::Union::FileAction(_))) {
            return Err(hbb_common::anyhow::anyhow!("file-only session"));
        }
        let sender = FILE_MESSAGE_SENDER.lock().ok().and_then(|s| s.clone())
            .ok_or_else(|| hbb_common::anyhow::anyhow!("file session closed"))?;
        return sender.send(QueuedPeerCommand::Message { session_id, message: msg, voice_timestamp: 0 })
            .map_err(|_| hbb_common::anyhow::anyhow!("file session closed"));
    }
    let sender = peer_sender_for_session(session_id)?;
    sender
        .send(QueuedPeerCommand::Message {
            session_id,
            message: msg,
            voice_timestamp: 0,
        })
        .map_err(|_| hbb_common::anyhow::anyhow!("sender closed"))
}

fn peer_sender_for_session(session_id: u64) -> Result<tokio_mpsc::UnboundedSender<QueuedPeerCommand>, hbb_common::anyhow::Error> {
    PEER_MESSAGE_SENDER
        .lock()
        .map_err(|_| hbb_common::anyhow::anyhow!("sender lock poisoned"))?
        .as_ref()
        .filter(|(stored_session_id, _)| *stored_session_id == session_id)
        .map(|(_, sender)| sender.clone())
        .ok_or_else(|| hbb_common::anyhow::anyhow!("not connected"))
}

fn key_code_to_control(key_code: i32) -> Option<ControlKey> {
    match key_code {
        16 => Some(ControlKey::Shift),
        161 => Some(ControlKey::RShift),
        17 => Some(ControlKey::Control),
        163 => Some(ControlKey::RControl),
        18 => Some(ControlKey::Alt),
        165 => Some(ControlKey::RAlt),
        20 => Some(ControlKey::CapsLock),
        13 => Some(ControlKey::Return),
        27 => Some(ControlKey::Escape),
        32 => Some(ControlKey::Space),
        8 => Some(ControlKey::Backspace),
        9 => Some(ControlKey::Tab),
        37 => Some(ControlKey::LeftArrow),
        38 => Some(ControlKey::UpArrow),
        39 => Some(ControlKey::RightArrow),
        40 => Some(ControlKey::DownArrow),
        33 => Some(ControlKey::PageUp),
        34 => Some(ControlKey::PageDown),
        35 => Some(ControlKey::End),
        36 => Some(ControlKey::Home),
        45 => Some(ControlKey::Insert),
        46 => Some(ControlKey::Delete),
        19 => Some(ControlKey::Pause),
        44 => Some(ControlKey::Snapshot),
        93 => Some(ControlKey::Apps),
        145 => Some(ControlKey::Scroll),
        91 => Some(ControlKey::Meta),
        92 => Some(ControlKey::RWin),
        112 => Some(ControlKey::F1),
        113 => Some(ControlKey::F2),
        114 => Some(ControlKey::F3),
        115 => Some(ControlKey::F4),
        116 => Some(ControlKey::F5),
        117 => Some(ControlKey::F6),
        118 => Some(ControlKey::F7),
        119 => Some(ControlKey::F8),
        120 => Some(ControlKey::F9),
        121 => Some(ControlKey::F10),
        122 => Some(ControlKey::F11),
        123 => Some(ControlKey::F12),
        _ => None,
    }
}

fn modifier_bit_for_key_code(key_code: i32) -> i32 {
    match key_code {
        17 | 163 => 1,
        16 | 161 => 2,
        18 | 165 => 4,
        91 | 92 => 8,
        20 => 16,
        _ => 0,
    }
}

fn modifier_mask_to_controls(modifier_mask: i32) -> Vec<EnumOrUnknown<ControlKey>> {
    let mut modifiers = Vec::new();
    if modifier_mask & 1 != 0 {
        modifiers.push(ControlKey::Control.into());
    }
    if modifier_mask & 2 != 0 {
        modifiers.push(ControlKey::Shift.into());
    }
    if modifier_mask & 4 != 0 {
        modifiers.push(ControlKey::Alt.into());
    }
    if modifier_mask & 8 != 0 {
        modifiers.push(ControlKey::Meta.into());
    }
    if modifier_mask & 16 != 0 {
        modifiers.push(ControlKey::CapsLock.into());
    }
    modifiers
}

fn trace_input_message(stage: &str, msg: &PeerMessage) {
    if let Some(summary) = input_diagnostics::trace_summary(stage, msg) {
        emit_event(&summary);
    }
}

fn rand_simple() -> u32 {
    let nanos = SystemTime::now()
        .duration_since(UNIX_EPOCH)
        .unwrap()
        .subsec_nanos();
    (nanos % 900 + 100) as u32
}

fn now_ms() -> u64 {
    SystemTime::now()
        .duration_since(UNIX_EPOCH)
        .map(|duration| duration.as_millis() as u64)
        .unwrap_or(0)
}
