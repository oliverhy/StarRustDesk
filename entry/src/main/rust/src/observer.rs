//! A viewer is a property of a single connection, never a persistent preference.
use super::*;
use hbb_common::message_proto::option_message::BoolOption;

static VIEWER: AtomicU64 = AtomicU64::new(0);

pub(super) fn begin(id: u64, enabled: bool) {
    VIEWER.store(if enabled { id } else { 0 }, Ordering::SeqCst);
}

pub(super) fn watching(id: u64) -> bool {
    id != 0 && VIEWER.load(Ordering::SeqCst) == id
}

pub(super) fn active() -> bool {
    watching(SESSION_ID.load(Ordering::SeqCst))
}

pub(super) fn restrict_options(option: &mut OptionMessage) {
    option.disable_keyboard = BoolOption::Yes.into();
    option.disable_clipboard = BoolOption::Yes.into();
    option.enable_file_transfer = BoolOption::NotSet.into();
    option.show_remote_cursor = BoolOption::Yes.into();
    option.lock_after_session_end = BoolOption::NotSet.into();
}

// Authentication and display negotiation are still necessary. Do not let
// raw input, IME batches, file messages or future control commands through.
pub(super) fn allows_message(msg: &PeerMessage) -> bool {
    match &msg.union {
        Some(message::Union::LoginRequest(_) | message::Union::Auth2fa(_) |
             message::Union::TestDelay(_)) => true,
        Some(message::Union::Misc(m)) => matches!(&m.union, Some(
            misc::Union::Option(_) | misc::Union::RefreshVideo(_) |
            misc::Union::VideoReceived(_) | misc::Union::AutoAdjustFps(_) |
            misc::Union::SwitchDisplay(_) | misc::Union::CaptureDisplays(_) |
            misc::Union::MessageQuery(_) | misc::Union::CloseReason(_))),
        _ => false,
    }
}

pub(super) fn allows_command(id: u64, command: &QueuedPeerCommand) -> bool {
    if !watching(id) { return true; }
    match command {
        QueuedPeerCommand::Message { message, .. } => allows_message(message),
        QueuedPeerCommand::Close { .. } => true,
        _ => false,
    }
}

#[cfg(feature = "pc-home")]
#[no_mangle]
pub extern "C" fn rust_pc_valid_target(peer: *const c_char) -> bool {
    let Some(id) = cstr_to_string(peer) else { return false; };
    match direct_peer_endpoint(&id) {
        Ok(Some(_)) => true,
        Ok(None) => id.len() <= 64 && id.bytes().any(|ch| ch.is_ascii_alphanumeric()) &&
            id.bytes().all(|ch| ch.is_ascii_alphanumeric() || matches!(ch, b'-' | b'_' | b'.')),
        Err(_) => false,
    }
}

#[cfg(feature = "pc-home")]
#[no_mangle]
pub extern "C" fn rust_connect_observer(
    peer_id: *const c_char, password: *const c_char, rendezvous: *const c_char, relay: *const c_char,
    key: *const c_char, hwid: *const c_char, client: *const c_char, force_relay: i32,
    insecure: i32, transport: i32, kind: i32, value: *const c_char,
) -> i32 {
    let credential = if kind == 0 { None } else {
        if value.is_null() || insecure != INSECURE_NONE ||
            cstr_to_string(password).is_some_and(|s| !s.is_empty()) { return -37; }
        let Some(book) = BookCredential::parse(kind, unsafe { CStr::from_ptr(value) }.to_bytes())
            else { return -37; };
        Some(book)
    };
    connect_impl(peer_id, password, rendezvous, relay, key, hwid, client, force_relay,
        insecure, 0, 0, 0, std::ptr::null(), transport, credential, true, None)
}
