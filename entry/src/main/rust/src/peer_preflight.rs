//! One user-confirmed measurement. No session state, login or credential lookup.
//! Only a server-initiated TestDelay on a verified encrypted transport is echoed.
use super::*;
use serde::{Deserialize, Serialize};
use tokio::sync::Notify;

#[cfg(test)]
mod tests;

type Checked<T> = Result<T, &'static str>;
const TOTAL: Duration = Duration::from_secs(12);
const SAMPLE: Duration = Duration::from_millis(3600);

// Shared handshakes emit UI session transitions. Scope only this future,
// not the whole executor or a concurrently starting normal connection.
tokio::task_local! { static ISOLATED: (); }

pub(super) fn isolated() -> bool {
    ISOLATED.try_with(|_| ()).is_ok()
}

#[derive(Deserialize)]
#[serde(deny_unknown_fields)]
struct Target {
    peer: String,
    server: String,
    key: String,
    relay_only: bool,
    account_required: bool,
}

#[derive(Debug, Serialize)]
struct Report {
    route: u8,
    ms: u32,
    reason: &'static str,
}

impl Target {
    fn validate(&mut self) -> Checked<()> {
        if self.peer.is_empty()
            || self.peer.len() > 64
            || !self
                .peer
                .bytes()
                .all(|b| b.is_ascii_alphanumeric() || b"._-".contains(&b))
            || direct_peer_endpoint(&self.peer) != Ok(None)
            || self.server.len() > 260
            || !self
                .server
                .bytes()
                .all(|b| b.is_ascii_alphanumeric() || b"._-:[]".contains(&b))
        {
            return Err("invalid");
        }
        self.key = default_server_key(&self.server, &self.key);
        let pk = get_rs_pk(&self.key).ok_or("key")?;
        if pk.0 == [0; 32] || base64::encode(pk.0, Variant::Original) != self.key {
            return Err("key");
        }
        Ok(())
    }

    // Reject missing / mismatched rendezvous proof before opening any peer socket.
    fn check_binding(&self, signed: &[u8]) -> Checked<()> {
        let pk = get_rs_pk(&self.key).ok_or("key")?;
        let (id, _) = decode_id_pk(signed, &pk).map_err(|_| "identity")?;
        if id != self.peer {
            return Err("identity");
        }
        Ok(())
    }
}

fn bound(stream: &mut Stream) {
    if let Stream::Tcp(socket) = stream {
        socket.codec_mut().set_max_packet_length(64 * 1024);
    }
}

async fn heartbeat(stream: &mut Stream) -> Checked<u32> {
    if !stream.is_secured() {
        return Err("identity");
    }
    let mut echoed = false;
    let mut challenge = false;
    // Official hosts can send a Hash and disabled-permission flags before
    // their first heartbeat. Never answer a challenge or dispatch any payload.
    for _ in 0..24 {
        let bytes = stream
            .next()
            .await
            .ok_or("unsupported")?
            .map_err(|_| "unsupported")?;
        if bytes.len() > 64 * 1024 {
            return Err("unsupported");
        }
        let msg = PeerMessage::parse_from_bytes(&bytes).map_err(|_| "unsupported")?;
        match msg.union {
            Some(message::Union::Hash(_)) if !challenge => challenge = true,
            Some(message::Union::Misc(m))
                if matches!(m.union, Some(misc::Union::PermissionInfo(_))) => {}
            Some(message::Union::TestDelay(t)) if !t.from_client => {
                // last_delay describes the preceding round, NOT this packet.
                if echoed {
                    return match t.last_delay {
                        1..=3600 => Ok(t.last_delay),
                        _ => Err("no_sample"),
                    };
                }
                let mut reply = PeerMessage::new();
                reply.set_test_delay(t);
                stream.send(&reply).await.map_err(|_| "unsupported")?;
                echoed = true;
            }
            _ => return Err("unsupported"),
        }
    }
    Err("unsupported")
}

async fn measure(mut target: Target) -> Checked<Report> {
    target.validate()?;
    let (mut rv, endpoint) = connect_rendezvous(&rendezvous_candidates(&target.server))
        .await
        .map_err(|_| "server")?;
    bound(&mut rv);
    let token = api_account::token_for(&endpoint, &target.key, target.server.is_empty());
    if target.account_required && token.is_empty() {
        return Err("account");
    }
    if !token.is_empty() {
        secure_rendezvous_connection_with_timeout(
            &mut rv,
            &target.key,
            RendezvousHandshakeContext::Account,
            3_000,
        )
        .await
        .map_err(|_| "account")?;
        if !rv.is_secured() {
            return Err("account");
        }
    }
    let nat = if target.relay_only {
        NatType::SYMMETRIC
    } else {
        NatType::from_i32(Config::get_nat_type()).unwrap_or(NatType::UNKNOWN_NAT)
    };
    let mut ask = punch_hole_request(
        &target.peer,
        &target.key,
        ConnType::DEFAULT_CONN,
        target.relay_only,
        nat,
        0,
        vec![],
        String::new(),
    );
    api_account::attach(&mut ask, &token);
    rv.send(&ask).await.map_err(|_| "server")?;
    let response = next_punch_response(&mut rv, 4_000, false)
        .await
        .map_err(|_| "server")?
        .ok_or("timeout")?;
    let local = rv.local_addr();
    let tcp = matches!(&rv, Stream::Tcp(_));
    let tls = rendezvous_stream_transport(&rv) == RendezvousTransport::WebSocketTls;
    drop(rv);
    let (mut stream, route, signed) = match response.union {
        Some(rendezvous_message::Union::RelayResponse(r)) => {
            if !r.refuse_reason.is_empty() {
                return Err("refused");
            }
            let signed = r.pk().to_vec();
            target.check_binding(&signed)?;
            if r.uuid.is_empty() || r.relay_server.trim().is_empty() {
                return Err("path");
            }
            let socket = create_relay(
                &target.peer,
                &r.uuid,
                r.relay_server.trim(),
                &target.key,
                local.is_ipv4(),
            )
            .await
            .map_err(|_| "path")?;
            (socket, 2, signed)
        }
        Some(rendezvous_message::Union::PunchHoleResponse(p)) => {
            if !p.other_failure.is_empty() {
                return Err("refused");
            }
            let relay = p.relay_server.trim();
            if p.socket_addr.is_empty() && relay.is_empty() {
                return Err(match p.failure.enum_value() {
                    Ok(punch_hole_response::Failure::OFFLINE) => "offline",
                    Ok(punch_hole_response::Failure::ID_NOT_EXIST) => "not_found",
                    _ => "refused",
                });
            }
            target.check_binding(&p.pk)?;
            let direct = if tcp && !target.relay_only && !p.is_udp && !p.socket_addr.is_empty() {
                let address = AddrMangle::decode(&p.socket_addr);
                let limit = if p.is_local() {
                    LOCAL_DIRECT_CONNECT_TIMEOUT
                } else {
                    DIRECT_CONNECT_TIMEOUT
                };
                if address.port() == 0 || address.ip().is_unspecified() {
                    None
                } else {
                    connect_direct_peer(address, local, limit).await.ok()
                }
            } else {
                None
            };
            if let Some(socket) = direct {
                (socket, 1, p.pk.to_vec())
            } else if !relay.is_empty() {
                let socket = request_relay(
                    &target.peer,
                    relay,
                    &endpoint,
                    true,
                    &target.key,
                    &token,
                    tls,
                )
                .await
                .map_err(|_| "path")?;
                (socket, 2, p.pk.to_vec())
            } else {
                return Err("path");
            }
        }
        _ => return Err("unsupported"),
    };
    bound(&mut stream);
    if !secure_peer_connection_with_timeout(
        &target.peer,
        &signed,
        &target.key,
        &mut stream,
        INSECURE_NONE,
        3_000,
    )
    .await
    .map_err(|err| {
        if err.downcast_ref::<PeerHandshakeTransportError>().is_some() {
            "path"
        } else {
            "identity"
        }
    })? {
        return Err("identity");
    }
    let ms = tokio::time::timeout(SAMPLE, heartbeat(&mut stream))
        .await
        .map_err(|_| "unsupported")??;
    Ok(Report {
        route,
        ms,
        reason: "ok",
    })
}

// A single reservation also covers queued N-API work. Keep a running slot
// until its socket has been dropped; cancel before dispatch releases it now.
struct Job {
    id: u32,
    signal: Arc<Notify>,
    started: bool,
}
static ACTIVE: Mutex<Option<Job>> = Mutex::new(None);

#[no_mangle]
pub extern "C" fn rust_peer_preflight_reserve(id: u32) -> bool {
    let Ok(mut slot) = ACTIVE.lock() else {
        return false;
    };
    if id == 0 || slot.is_some() || CONNECTION_ACTIVE.load(Ordering::SeqCst) {
        return false;
    }
    *slot = Some(Job {
        id,
        signal: Arc::new(Notify::new()),
        started: false,
    });
    true
}

#[no_mangle]
pub extern "C" fn rust_peer_preflight_cancel(id: u32) {
    if let Ok(mut slot) = ACTIVE.lock() {
        if let Some(job) = slot.as_ref().filter(|job| id == 0 || id == job.id) {
            if job.started {
                job.signal.notify_one();
            } else {
                *slot = None;
            }
        }
    }
}

fn execute(id: u32, input: *const c_char) -> Checked<Report> {
    let signal = {
        let mut slot = ACTIVE.lock().map_err(|_| "busy")?;
        let job = slot
            .as_mut()
            .filter(|job| job.id == id && !job.started)
            .ok_or("cancelled")?;
        job.started = true;
        job.signal.clone()
    };
    let result = std::panic::catch_unwind(|| {
        let json = cstr_to_string(input).filter(|s| s.len() <= 2048).ok_or("invalid")?;
        let target = serde_json::from_str(&json).map_err(|_| "invalid")?;
        runtime().block_on(async {
            tokio::select! {
                biased;
                _ = signal.notified() => Err("cancelled"),
                result = tokio::time::timeout(TOTAL, ISOLATED.scope((), measure(target))) => result.unwrap_or(Err("timeout")),
            }
        })
    }).unwrap_or(Err("internal"));
    if let Ok(mut slot) = ACTIVE.lock() {
        *slot = None;
    }
    result
}

#[no_mangle]
pub extern "C" fn rust_peer_preflight_run(id: u32, input: *const c_char) -> *mut c_char {
    let reply = execute(id, input).unwrap_or_else(|reason| Report {
        route: 0,
        ms: 0,
        reason,
    });
    serde_json::to_vec(&reply)
        .ok()
        .and_then(|json| CString::new(json).ok())
        .map(CString::into_raw)
        .unwrap_or(std::ptr::null_mut())
}
