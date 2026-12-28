//! Restricted RustDesk HTTP proxy for the three unauthenticated web-login routes.
//! There is no general URL, HTTP header, password or bearer-token entry point.
use super::*;
use hbb_common::rendezvous_proto::{HeaderEntry, HttpProxyRequest, HttpProxyResponse};
use serde::{Deserialize, Serialize};
use tokio::sync::Notify;

#[cfg(test)]
mod tests;

const MAX_BODY: usize = 2 * 1024 * 1024;
const TIME_LIMIT: Duration = Duration::from_secs(12);

#[derive(Deserialize)]
#[serde(deny_unknown_fields)]
struct LoginRequestData {
    api: String,
    rendezvous: String,
    key: String,
    route: String,
    body: String,
}

#[derive(Serialize)]
struct Reply {
    status: i32,
    body: String,
    bytes: usize,
    reason: &'static str,
}

type ResultOf<T> = Result<T, &'static str>;

// Only send the same HTTPS API's validated path, never an absolute URL.
// A custom ID server does not, on its own, authorize a different API host.
fn endpoint(data: &LoginRequestData) -> ResultOf<String> {
    let key = get_rs_pk(&data.key).ok_or("invalid_key")?;
    if key.0 == [0; 32] || base64::encode(key.0, Variant::Original) != data.key {
        return Err("invalid_key");
    }
    if data.api.len() > 2048 || data.rendezvous.len() > 260
        || !data.rendezvous.bytes().all(|b| b.is_ascii_alphanumeric() || b".-:[]".contains(&b))
    {
        return Err("invalid_target");
    }
    let api = url::Url::parse(&data.api).map_err(|_| "invalid_target")?;
    let target = url::Url::parse(&format!("https://{}", data.rendezvous)).map_err(|_| "invalid_target")?;
    let host = api.host_str().ok_or("invalid_target")?;
    if api.scheme() != "https" || !api.username().is_empty() || api.password().is_some()
        || api.port() == Some(0) || target.port() == Some(0) || api.query().is_some() || api.fragment().is_some()
        || target.host_str() != Some(host) || host.ends_with('.') || host == "rustdesk.com" || host.ends_with(".rustdesk.com")
        || api.as_str().trim_end_matches('/') != data.api
        || !api.path().bytes().all(|b| b.is_ascii_alphanumeric() || b"/-._~".contains(&b))
        || api.path().contains("//")
    {
        return Err("invalid_target");
    }
    // Parse host and port literally; do not use URL's HTTPS default for ID port 443.
    let id = data.rendezvous.to_ascii_lowercase();
    let port = if id == host {
        RENDEZVOUS_PORT as u16
    } else {
        id.strip_prefix(host).and_then(|s| s.strip_prefix(':'))
            .and_then(|s| s.parse::<u16>().ok()).filter(|p| *p > 0).ok_or("invalid_target")?
    };
    Ok(format!("{host}:{port}"))
}

#[derive(Deserialize)]
#[serde(deny_unknown_fields, rename_all = "camelCase")]
struct Authorization {
    op: String,
    id: String,
    uuid: String,
    device_info: Device,
    api_domain: String,
}

#[derive(Deserialize)]
#[serde(deny_unknown_fields)]
struct Device {
    name: String,
    os: String,
    r#type: String,
}

fn valid_id(id: &str, uuid: &str) -> bool {
    (6..=10).contains(&id.len()) && !id.starts_with('0') && id.bytes().all(|b| b.is_ascii_digit())
        && base64::decode(uuid, Variant::Original).is_ok_and(|bytes|
            bytes.len() == 32 && bytes.iter().any(|&b| b != 0) && base64::encode(&bytes, Variant::Original) == uuid)
}

fn request(data: &LoginRequestData) -> ResultOf<HttpProxyRequest> {
    let invalid = "invalid_request";
    let mut req = HttpProxyRequest::new();
    let api = url::Url::parse(&data.api).map_err(|_| invalid)?;
    let header = |name: &str| HeaderEntry {
        name: name.to_owned(), value: "application/json".to_owned(), ..Default::default()
    };
    req.headers.push(header("Accept"));
    req.method = match data.route.as_str() {
        "/api/login-options" if data.body.is_empty() => "GET",
        "/api/oidc/auth" if data.body.len() <= 16 * 1024 => {
            let fields: Authorization = serde_json::from_str(&data.body).map_err(|_| invalid)?;
            if fields.api_domain != data.api || fields.op.trim().is_empty() || fields.op.len() > 512
                || fields.op.chars().any(char::is_control) || !valid_id(&fields.id, &fields.uuid)
                || fields.device_info.r#type != "client" || fields.device_info.os != "harmonyos"
                || fields.device_info.name.len() > 1024 {
                return Err(invalid);
            }
            req.headers.push(header("Content-Type"));
            req.body = data.body.as_bytes().to_vec().into();
            "POST"
        }
        path if data.body.is_empty() && path.starts_with("/api/oidc/auth-query?") => {
            // Validate components without rewriting percent encoding or changing an opaque code.
            if path.len() > 150_000 || !path.is_ascii() || path.bytes().any(|b| b <= 32 || b >= 127 || b == b'#' || b == b'\\') {
                return Err(invalid);
            }
            let (_, query) = path.split_once('?').ok_or(invalid)?;
            let mut pairs = url::form_urlencoded::parse(query.as_bytes());
            let (Some((c, code)), Some((i, id)), Some((u, uuid)), None) =
                (pairs.next(), pairs.next(), pairs.next(), pairs.next()) else { return Err(invalid); };
            if c != "code" || i != "id" || u != "uuid" || code.trim().is_empty()
                || code.chars().any(char::is_control) || !valid_id(&id, &uuid) {
                return Err(invalid);
            }
            "GET"
        }
        _ => return Err(invalid),
    }.to_string();
    req.path = format!("{}{}", api.path().trim_end_matches('/'), data.route);
    Ok(req)
}

fn response(reply: HttpProxyResponse) -> ResultOf<Reply> {
    if !reply.error.is_empty() {
        return Err("proxy_error");
    }
    if !(200..=599).contains(&reply.status) {
        return Err("invalid_response");
    }
    let bytes = reply.body.len();
    if bytes > MAX_BODY {
        return Err("response_limit");
    }
    // Never forward arbitrary exception text, headers or redirect targets to the UI.
    let body = if reply.status == 200 {
        std::str::from_utf8(&reply.body).map_err(|_| "invalid_response")?.to_owned()
    } else {
        String::new()
    };
    Ok(Reply { status: reply.status, body, bytes, reason: "response" })
}

async fn exchange(data: LoginRequestData) -> ResultOf<Reply> {
    let target = endpoint(&data)?;
    let request = request(&data)?;
    let mut socket = connect_tcp_local(target.as_str(), None, 4_000).await.map_err(|_| "connect")?;
    let Stream::Tcp(stream) = &mut socket else { return Err("invalid_target"); };
    stream.codec_mut().set_max_packet_length(64 * 1024);
    let mut conn = verified_rendezvous_candidate(socket, &data.key, RendezvousHandshakeContext::OidcProxy, 4_000, 1)
        .await.map_err(|e| match e {
            RendezvousHandshakeError::InvalidServerKey | RendezvousHandshakeError::SignatureInvalid
            | RendezvousHandshakeError::InvalidPeerKey => "identity",
            RendezvousHandshakeError::ReceiveTimeout | RendezvousHandshakeError::SendTimeout => "timeout",
            _ => "handshake",
        })?;
    if let Stream::Tcp(stream) = &mut conn {
        stream.codec_mut().set_max_packet_length(MAX_BODY + 64 * 1024);
    }
    let mut msg = RendezvousMessage::new();
    msg.set_http_proxy_request(request);
    conn.send(&msg).await.map_err(|_| "send")?;
    let bytes = conn.next().await.ok_or("closed")?.map_err(|_| "receive")?;
    let incoming = RendezvousMessage::parse_from_bytes(&bytes).map_err(|_| "invalid_response")?;
    match incoming.union {
        Some(rendezvous_message::Union::HttpProxyResponse(reply)) => response(reply),
        _ => Err("unexpected_message"),
    }
}

// Register on the N-API caller thread, before queueing. Cancellation also
// reaches queued work, and dropping the future closes the dedicated socket.
static ACTIVE: Mutex<BTreeMap<u32, Arc<Notify>>> = Mutex::new(BTreeMap::new());

#[no_mangle]
pub extern "C" fn rust_oidc_proxy_reserve(id: u32) -> bool {
    let Ok(mut jobs) = ACTIVE.lock() else { return false; };
    if id == 0 || jobs.contains_key(&id) || jobs.len() >= 4 {
        return false;
    }
    jobs.insert(id, Arc::new(Notify::new()));
    true
}

#[no_mangle]
pub extern "C" fn rust_oidc_proxy_cancel(id: u32) {
    if let Ok(mut jobs) = ACTIVE.lock() {
        if id == 0 {
            for job in std::mem::take(&mut *jobs).into_values() {
                job.notify_one();
            }
        } else if let Some(job) = jobs.remove(&id) {
            job.notify_one();
        }
    }
}

async fn run(id: u32, data: LoginRequestData) -> ResultOf<Reply> {
    let signal = ACTIVE.lock().ok().and_then(|jobs| jobs.get(&id).cloned()).ok_or("cancelled")?;
    tokio::select! {
        biased;
        _ = signal.notified() => Err("cancelled"),
        result = tokio::time::timeout(TIME_LIMIT, exchange(data)) => result.unwrap_or(Err("timeout")),
    }
}

#[no_mangle]
pub extern "C" fn rust_oidc_proxy_run(id: u32, input: *const c_char) -> *mut c_char {
    let result = std::panic::catch_unwind(|| {
        let json = cstr_to_string(input).ok_or("invalid_request")?;
        let data = serde_json::from_str(&json).map_err(|_| "invalid_request")?;
        runtime().block_on(run(id, data))
    }).unwrap_or(Err("internal"));
    rust_oidc_proxy_cancel(id);
    let reply = result.unwrap_or_else(|reason| Reply { status: 0, body: String::new(), bytes: 0, reason });
    serde_json::to_vec(&reply).ok().and_then(|json| CString::new(json).ok())
        .map(CString::into_raw).unwrap_or(std::ptr::null_mut())
}
