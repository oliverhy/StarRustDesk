//! Fixed-ID IPv4 transport. The service may suggest a path, never a dial target
//! outside the two endpoints authorized on this PC. All winners are handed to
//! the same signed identity/password/2FA state machine, including hbbr streams.
use crate::{fixed::Server, lan::lan_route, Progress, CONTROL_CAP, IO_TIMEOUT};
use hbb_common::{
    anyhow::{bail, ensure, Context},
    bytes::Bytes,
    bytes_codec::BytesCodec,
    futures::SinkExt,
    protobuf::Message as _,
    rendezvous_proto::{
        rendezvous_message::Union, ConnType, NatType, PunchHoleSent, RelayResponse,
        RendezvousMessage, RequestRelay,
    },
    tcp::{FramedStream, TcpStreamTrait},
    tokio::{
        self,
        net::{TcpSocket, TcpStream},
        time::{timeout, Duration, Instant},
    },
    tokio_util::codec::Framed,
    uuid::Uuid,
    ResultType,
};
use std::net::{Ipv4Addr, SocketAddr, SocketAddrV4};

pub(crate) type Link = Box<dyn TcpStreamTrait + Send>;
#[cfg(test)]
#[path = "route_tests.rs"]
mod tests;
pub(crate) const LAN: i32 = 1;
pub(crate) const TCP: i32 = 2;
pub(crate) const UDP: i32 = 3;
pub(crate) const RELAY: i32 = 4;
const DIRECT_WINDOW: Duration = Duration::from_secs(6);
pub(crate) fn public_peer(ip: Ipv4Addr) -> bool {
    !matches!(
        ip.octets(),
        [0 | 10 | 127 | 224..=255, ..]
            | [100, 64..=127, ..]
            | [169, 254, ..]
            | [172, 16..=31, ..]
            | [192, 168, ..]
            | [192, 0, 0 | 2, _]
            | [192, 88, 99, _]
            | [198, 18 | 19, ..]
            | [198, 51, 100, _]
            | [203, 0, 113, _]
    )
}

pub(crate) struct Relay {
    host: String,
    port: u16,
    licence: String,
}
impl Relay {
    pub(crate) fn configured(id: &Server, configured: &str, key: &str) -> ResultType<Self> {
        let (host, port) = if configured.is_empty() {
            (
                id.name.clone(),
                id.port
                    .checked_add(1)
                    .context("invalid default relay port")?,
            )
        } else {
            let s = Server::parse(configured, key)?;
            (
                s.name,
                if configured.contains(':') {
                    s.port
                } else {
                    21117
                },
            )
        };
        ensure!(
            host != id.name || port != id.port,
            "relay equals rendezvous"
        );
        Ok(Self {
            host,
            port,
            licence: key.to_owned(),
        })
    }
    pub(crate) fn name(&self) -> String {
        format!("{}:{}", self.host, self.port)
    }
    fn matches(&self, s: &str) -> bool {
        s.eq_ignore_ascii_case(&self.name())
            || (self.port == 21117 && s.eq_ignore_ascii_case(&self.host))
    }
    async fn resolve(
        &self,
        server: &Server,
        broker: SocketAddrV4,
        local: Ipv4Addr,
    ) -> ResultType<SocketAddrV4> {
        if self.host == server.name {
            return Ok(SocketAddrV4::new(*broker.ip(), self.port));
        }
        let ip = tokio::net::lookup_host((self.host.as_str(), self.port))
            .await?
            .find_map(|a| match a {
                SocketAddr::V4(v)
                    if *v.ip() != local && (public_peer(*v.ip()) || v.ip().is_private()) =>
                {
                    Some(v)
                }
                _ => None,
            })
            .context("relay resolution failed")?;
        ensure!(ip != broker, "invalid relay");
        Ok(ip)
    }
}

pub(crate) struct Network<'a> {
    pub local: Ipv4Addr,
    pub peer: Ipv4Addr,
    pub broker: SocketAddrV4,
    pub server: &'a Server,
    pub relay: &'a Relay,
    pub device: &'a str,
}
pub(crate) enum Request {
    Direct(SocketAddrV4, PunchHoleSent, bool),
    Forward(Bytes, Option<String>),
}
impl Request {
    pub fn path(&self) -> i32 {
        match self {
            Self::Direct(_, _, false) => TCP,
            Self::Direct(_, _, true) => UDP,
            Self::Forward(..) => RELAY,
        }
    }
}
impl Network<'_> {
    pub fn validate(&self, msg: Union, progress: &Progress) -> ResultType<Option<Request>> {
        let (src, policy) = match &msg {
            Union::PunchHole(p) => (
                &p.socket_addr,
                p.control_permissions.is_some() || p.controlled_context.is_some(),
            ),
            Union::RequestRelay(r) => (
                &r.socket_addr,
                r.control_permissions.is_some() || r.controlled_context.is_some(),
            ),
            Union::FetchLocalAddr(f) => (
                &f.socket_addr,
                f.control_permissions.is_some() || f.controlled_context.is_some(),
            ),
            _ => return Ok(None),
        };
        let Some(peer) = lan_route(src, self.peer) else {
            return Ok(None);
        };
        if policy {
            progress.mark(64);
            bail!("unsupported server policy");
        }
        match msg {
            Union::RequestRelay(r) => {
                if !r.secure
                    || !(r.conn_type.enum_value() == Ok(ConnType::DEFAULT_CONN) ||
                        (progress.automatic.load(std::sync::atomic::Ordering::Relaxed) &&
                         r.conn_type.enum_value() == Ok(ConnType::FILE_TRANSFER)))
                    || (!r.id.is_empty() && r.id != self.device)
                    || !r.switch_code.is_empty()
                    || Uuid::parse_str(&r.uuid).map_or(true, |id| {
                        id.is_nil() || id.hyphenated().to_string() != r.uuid
                    })
                {
                    progress.mark(69);
                    bail!("invalid secure desktop request");
                }
                if !self.relay.matches(&r.relay_server) {
                    progress.mark(67);
                    bail!("relay not configured");
                }
                progress.last_relay_offer.store(1, std::sync::atomic::Ordering::Relaxed);
                Ok(Some(Request::Forward(r.socket_addr, Some(r.uuid))))
            }
            Union::PunchHole(p) => {
                let reason = if p.force_relay { 2 }
                    else if p.nat_type.enum_value() == Ok(NatType::SYMMETRIC) { 3 }
                    else if p.udp_port == 0 && !p.webrtc_sdp_offer.is_empty() { 4 }
                    else { 0 };
                if reason != 0 {
                    progress.last_relay_offer.store(reason, std::sync::atomic::Ordering::Relaxed);
                    return Ok(Some(Request::Forward(p.socket_addr, None)));
                }
                let udp = p.udp_port != 0;
                let mut dest = peer;
                if udp {
                    dest.set_port(p.udp_port.try_into().context("invalid UDP port")?);
                }
                if dest.port() < 1024 {
                    progress.last_relay_offer.store(5, std::sync::atomic::Ordering::Relaxed);
                    return Ok(Some(Request::Forward(p.socket_addr, None)));
                }
                let info = PunchHoleSent {
                    socket_addr: p.socket_addr,
                    id: self.device.to_owned(),
                    relay_server: self.relay.name(),
                    version: crate::HOST_VERSION.to_owned(),
                    ..Default::default()
                };
                Ok(Some(Request::Direct(dest, info, udp)))
            }
            Union::FetchLocalAddr(f) => {
                progress.last_relay_offer.store(7, std::sync::atomic::Ordering::Relaxed);
                Ok(Some(Request::Forward(f.socket_addr, None)))
            }
            _ => Ok(None),
        }
    }

    pub async fn open(&self, req: Request) -> ResultType<Link> {
        match req {
            Request::Direct(peer, msg, udp) => {
                let mut report = RendezvousMessage::new();
                report.set_punch_hole_sent(msg);
                if udp {
                    timeout(
                        DIRECT_WINDOW,
                        crate::udp_host::open(
                            self.local,
                            self.broker,
                            peer,
                            report.write_to_bytes()?,
                        ),
                    )
                    .await?
                } else {
                    let socket = timeout(DIRECT_WINDOW, self.tcp(peer, report)).await??;
                    socket.set_nodelay(true)?;
                    Ok(Box::new(socket))
                }
            }
            Request::Forward(addr, uuid) => {
                timeout(Duration::from_secs(8), self.forward(addr, uuid)).await?
            }
        }
    }

    async fn forward(&self, addr: Bytes, request: Option<String>) -> ResultType<Link> {
        let target = self
            .relay
            .resolve(self.server, self.broker, self.local)
            .await?;
        let local = SocketAddrV4::new(self.local, 0);
        let mut response = RelayResponse {
            socket_addr: addr,
            version: crate::HOST_VERSION.to_owned(),
            ..Default::default()
        };
        let uuid = match request {
            Some(id) => id,
            None => {
                response.set_id(self.device.to_owned());
                response.relay_server = self.relay.name();
                response.uuid = Uuid::new_v4().to_string();
                response.uuid.clone()
            }
        };
        let mut msg = RendezvousMessage::new();
        msg.set_relay_response(response);
        let mut broker = control(connect(local, self.broker).await?)?;
        broker.send(&msg).await?;

        let stream = connect(local, target).await?;
        stream.set_nodelay(true)?;
        let mut join = RendezvousMessage::new();
        join.set_request_relay(RequestRelay {
            uuid,
            licence_key: self.relay.licence.clone(),
            ..Default::default()
        });
        // Write the rendezvous frame without reading ahead into the session stream.
        let mut codec = BytesCodec::new();
        codec.set_max_packet_length(CONTROL_CAP);
        let mut framed = Framed::new(stream, codec);
        timeout(IO_TIMEOUT, framed.send(Bytes::from(join.write_to_bytes()?))).await??;
        Ok(Box::new(framed.into_inner()))
    }

    async fn tcp(&self, peer: SocketAddrV4, msg: RendezvousMessage) -> ResultType<TcpStream> {
        let socket = connect(SocketAddrV4::new(self.local, 0), self.broker).await?;
        let SocketAddr::V4(bound) = socket.local_addr()? else {
            bail!("IPv4 only")
        };
        let mut broker = control(socket)?;
        // Prime the exact port hbbs will advertise. A simultaneous open may
        // already have succeeded by the time we send the report.
        let first = timeout(Duration::from_millis(30), connect(bound, peer)).await;
        broker.send(&msg).await?;
        drop(broker);
        if let Ok(Ok(stream)) = first {
            return Ok(stream);
        }
        let listen = async {
            let listener = reusable(bound)?.listen(4)?;
            for _ in 0..8 {
                let (socket, from) = listener.accept().await?;
                if from.ip() == *peer.ip() {
                    return Ok::<_, hbb_common::anyhow::Error>(socket);
                }
            }
            bail!("unexpected peer")
        };
        let dial = async {
            for ms in [80, 150, 300, 500, 850, 1200, 1800] {
                let end = Instant::now() + Duration::from_millis(ms);
                if let Ok(Ok(stream)) = tokio::time::timeout_at(end, connect(bound, peer)).await {
                    return Ok::<_, hbb_common::anyhow::Error>(stream);
                }
                tokio::time::sleep_until(end).await;
            }
            bail!("TCP punch timed out")
        };
        tokio::select! {
            Ok(stream)=listen=>Ok(stream),
            Ok(stream)=dial=>Ok(stream),
            else=>bail!("no direct path")
        }
    }
}

fn reusable(bind: SocketAddrV4) -> ResultType<TcpSocket> {
    let sock = TcpSocket::new_v4()?;
    #[cfg(unix)]
    {
        sock.set_reuseaddr(true)?;
        sock.set_reuseport(true)?;
    }
    #[cfg(windows)]
    sock.set_reuseaddr(true)?;
    sock.bind(bind.into())?;
    Ok(sock)
}
async fn connect(bind: SocketAddrV4, remote: SocketAddrV4) -> ResultType<TcpStream> {
    Ok(timeout(IO_TIMEOUT, reusable(bind)?.connect(remote.into())).await??)
}
fn control(socket: TcpStream) -> ResultType<FramedStream> {
    let local = socket.local_addr()?;
    let mut broker = FramedStream::from(socket, local);
    broker.codec_mut().set_max_packet_length(CONTROL_CAP);
    broker.set_send_timeout(IO_TIMEOUT.as_millis() as u64);
    Ok(broker)
}
