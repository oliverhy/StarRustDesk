//! One session per explicit invitation. Only the fixed-ID mode can use WAN.

use super::{authenticate, PairingCode, Pending, CONTROL_CAP, IO_TIMEOUT};
use crate::routes::{self, Link, Network, Relay};
use hbb_common::futures::{stream::FuturesUnordered, StreamExt};
use hbb_common::{
    anyhow::{bail, ensure, Context},
    protobuf::Message as _,
    rand::{rngs::OsRng, Rng, RngCore},
    rendezvous_proto::{
        register_pk_response, rendezvous_message, LocalAddr, RegisterPeer, RegisterPk,
        RendezvousMessage,
    },
    sodiumoxide::crypto::sign,
    tcp::FramedStream,
    tokio::{
        net::{TcpListener, TcpSocket, TcpStream, UdpSocket},
        select,
        time::{interval, timeout, Duration, Instant, MissedTickBehavior},
    },
    AddrMangle, ResultType,
};
use std::net::{Ipv4Addr, SocketAddr, SocketAddrV4};
use zeroize::Zeroize;

const ARM_WINDOW: Duration = Duration::from_secs(90);
const ACCEPT_WINDOW: Duration = Duration::from_secs(8);
const MAX_UDP: usize = 4096;

pub struct LanPlan {
    local: Ipv4Addr,
    broker: SocketAddrV4,
    controller: Ipv4Addr,
}

impl LanPlan {
    /// Only explicit, distinct addresses on the same private /24; no DNS, wildcard, or WAN.
    pub fn new(local: Ipv4Addr, broker: SocketAddrV4, controller: Ipv4Addr) -> ResultType<Self> {
        ensure!(
            host_address(local)
                && host_address(*broker.ip())
                && host_address(controller)
                && broker.port() != 0
                && controller != local
                && local.octets()[..3] == broker.ip().octets()[..3]
                && local.octets()[..3] == controller.octets()[..3],
            "invalid LAN test peers"
        );
        // A broker may run on the host, but the controller is always a different device.
        Ok(Self {
            local,
            broker,
            controller,
        })
    }
}

fn host_address(ip: Ipv4Addr) -> bool {
    ip.is_private() && (1..=254).contains(&ip.octets()[3])
}

struct HostKey(sign::SecretKey);

impl Drop for HostKey {
    fn drop(&mut self) {
        self.0 .0.zeroize();
    }
}

/// Arming has no I/O. A local UI displays these two ephemeral values to the operator,
/// then consumes this value to start one attempt. No configuration is stored on disk.
pub struct OneAttempt {
    id: String,
    code: PairingCode,
    plan: LanPlan,
    expires: Instant,
    fixed: Option<crate::fixed::LoginProfile>,
    internet: Option<Relay>,
}

impl OneAttempt {
    pub fn arm(plan: LanPlan) -> Self {
        Self {
            id: OsRng.gen_range(100_000_000_u32..1_000_000_000).to_string(),
            code: PairingCode::generate(),
            plan,
            expires: Instant::now() + ARM_WINDOW,
            fixed: None,
            internet: None,
        }
    }

    pub(crate) fn registered(
        local: Ipv4Addr,
        controller: Ipv4Addr,
        account: crate::fixed::Account,
        trusted_only: bool,
        internet: Option<Relay>,
    ) -> ResultType<Self> {
        // Validate the two peers independently of where the ID service runs.
        let placeholder = SocketAddrV4::new(local, account.server.port);
        let plan = if internet.is_some() {
            ensure!(
                host_address(local) && routes::public_peer(controller),
                "invalid public controller"
            );
            LanPlan {
                local,
                broker: placeholder,
                controller,
            }
        } else {
            LanPlan::new(local, placeholder, controller)?
        };
        let mut attempt = Self::arm(plan);
        attempt.internet = internet;
        attempt.id = account.id().to_owned();
        if trusted_only {
            let remaining = account.remaining_trust();
            ensure!(remaining > 0, "no enrolled controller");
            attempt.expires = Instant::now() + Duration::from_secs(remaining);
        }
        attempt.fixed = Some(crate::fixed::LoginProfile {
            account,
            controller,
            trusted_only,
        });
        Ok(attempt)
    }

    pub fn id_for_local_display(&self) -> &str {
        &self.id
    }

    pub fn code_for_local_display(&self) -> &str {
        self.code.for_local_display()
    }

    /// Dropping the wait future cancels every in-flight route.
    pub async fn wait(self) -> ResultType<Pending<Link>> {
        self.wait_tracked(&crate::Progress::default()).await
    }

    pub(crate) async fn wait_tracked(
        mut self,
        progress: &crate::Progress,
    ) -> ResultType<Pending<Link>> {
        ensure!(Instant::now() < self.expires, "invitation expired");
        if let Some(profile) = self.fixed.as_ref() {
            let a = &profile.account;
            let addrs = timeout(
                Duration::from_secs(6),
                hbb_common::tokio::net::lookup_host((a.server.name.as_str(), a.server.port)),
            )
            .await??;
            self.plan.broker = addrs
                .filter_map(|a| match a {
                    SocketAddr::V4(v)
                        if !v.ip().is_unspecified()
                            && !v.ip().is_loopback()
                            && !v.ip().is_multicast()
                            && !v.ip().is_broadcast()
                            && *v.ip() != self.plan.local =>
                    {
                        Some(v)
                    }
                    _ => None,
                })
                .next()
                .context("ID service has no usable IPv4 address")?;
        }
        self.wait_resolved(progress).await
    }

    async fn wait_resolved(self, progress: &crate::Progress) -> ResultType<Pending<Link>> {
        let Self {
            id,
            code,
            plan,
            expires,
            fixed,
            internet,
        } = self;
        let mut instance = [0u8; 16];
        let secret = if let Some(profile) = fixed.as_ref() {
            let a = &profile.account;
            instance.copy_from_slice(a.uuid());
            HostKey(a.signing_key())
        } else {
            OsRng.fill_bytes(&mut instance);
            HostKey(sign::gen_keypair().1)
        };
        let stream = timeout(expires.saturating_duration_since(Instant::now()), async {
            let udp = UdpSocket::bind((plan.local, 0)).await?;
            udp.connect(plan.broker).await?;
            let mut register = RendezvousMessage::new();
            register.set_register_pk(RegisterPk {
                id: id.clone(), pk: secret.0.0[32..].to_vec().into(), uuid: instance.to_vec().into(),
                ..Default::default()
            });
            let register = register.write_to_bytes()?;
            let mut heartbeat = RendezvousMessage::new();
            heartbeat.set_register_peer(RegisterPeer { id: id.clone(), ..Default::default() });
            let heartbeat = heartbeat.write_to_bytes()?;
            udp.send(&register).await?;
            let mut buf = [0u8; MAX_UDP + 1];
            let mut ready = false;
            let mut beats = interval(Duration::from_secs(8));
            beats.set_missed_tick_behavior(MissedTickBehavior::Skip);
            beats.tick().await; // No duplicate send on the first tick.
            let continuous = fixed.as_ref().is_some_and(|p| p.trusted_only);
            let mut last_ack = Instant::now();
            let network = internet.as_ref().zip(fixed.as_ref()).map(|(relay,profile)| Network {
                local:plan.local,peer:plan.controller,broker:plan.broker,server:&profile.account.server,
                relay,device:&id,
            });
            let mut candidates=FuturesUnordered::new();
            let mut pending=[false;5];
            let mut budget=12u8;
            let controller = loop {
                select! {
                    Some((path, result))=candidates.next(), if !candidates.is_empty()=>{
                        pending[path as usize]=false;
                        if let Ok(link)=result {
                            progress.route.store(path, std::sync::atomic::Ordering::Relaxed);
                            return Ok::<Link,hbb_common::anyhow::Error>(link);
                        }
                        if path==routes::RELAY { progress.mark(68); bail!("configured relay unavailable"); }
                        // hbbs may forward a RequestRelay while a direct leg is still in flight.
                        // Keep the registration alive. Never retry after identity negotiation starts.
                    }
                    _ = beats.tick() => {
                        if continuous && last_ack.elapsed() >= Duration::from_secs(32) {
                            progress.mark(66);
                            bail!("registration heartbeat lost");
                        }
                        udp.send(if ready { &heartbeat } else { &register }).await?;
                    }
                    n = udp.recv(&mut buf) => {
                        let n = n?;
                        if n > MAX_UDP { continue; }
                        let Ok(msg) = RendezvousMessage::parse_from_bytes(&buf[..n]) else { continue; };
                        match msg.union {
                            Some(rendezvous_message::Union::RegisterPkResponse(r)) => {
                                if r.result.enum_value()!=Ok(register_pk_response::Result::OK) {
                                    if fixed.is_some() { progress.mark(match r.result.enum_value(){
                                        Ok(register_pk_response::Result::ID_EXISTS | register_pk_response::Result::UUID_MISMATCH)=>61,
                                        Ok(register_pk_response::Result::TOO_FREQUENT)=>62,
                                        _=>63,
                                    }); }
                                    hbb_common::anyhow::bail!("registration declined");
                                }
                                if fixed.is_some(){progress.mark(17);}
                                last_ack = Instant::now();
                                if !ready { udp.send(&heartbeat).await?; }
                                ready = true;
                            }
                            Some(rendezvous_message::Union::RegisterPeerResponse(r)) if r.request_pk => {
                                ready = false;
                                udp.send(&register).await?;
                            }
                            Some(rendezvous_message::Union::RegisterPeerResponse(_)) if ready => {
                                last_ack = Instant::now();
                            }
                            Some(message) if ready && network.is_some() => {
                                let network=network.as_ref().context("missing network policy")?;
                                if let Some(req)=network.validate(message,progress)? {
                                    let path=req.path();
                                    if pending[path as usize] {continue;}
                                    ensure!(budget>0,"too many route attempts");
                                    budget-=1;
                                    progress.mark(18);
                                    pending[path as usize]=true;
                                    candidates.push(async move {(path,network.open(req).await)});
                                }
                            }
                            Some(rendezvous_message::Union::FetchLocalAddr(f)) if ready => {
                                if fixed.is_some(){
                                    // The requesting address may be a NAT endpoint. It is only
                                    // echoed to this broker, never dialled or used for identity.
                                    ensure!(!f.socket_addr.is_empty() && f.socket_addr.len()<=18, "invalid route");
                                    if f.control_permissions.is_some() || f.controlled_context.is_some() {
                                        progress.mark(64);
                                        hbb_common::anyhow::bail!("unsupported server policy");
                                    }
                                    break f.socket_addr;
                                }
                                if let Some(addr) = lan_route(&f.socket_addr, plan.controller) {
                                    break AddrMangle::encode(addr.into()).into();
                                }
                            }
                            Some(rendezvous_message::Union::PunchHole(_)|rendezvous_message::Union::RequestRelay(_))
                                if ready && fixed.is_some()=>{progress.mark(18);}
                            _ => {}
                        }
                    }
                }
            };
            progress.mark(19);
            let socket=offer_once(&plan, &id, controller).await?;
            progress.route.store(routes::LAN, std::sync::atomic::Ordering::Relaxed);
            Ok(Box::new(socket) as Link)
        }).await??;
        if let Some(profile) = fixed {
            crate::authenticate_host(stream, &id, &secret.0, code, progress, Some(profile)).await
        } else {
            authenticate(stream, &id, &secret.0, code, progress).await
        }
    }
}

// Match RustDesk's IPv4 AddrMangle wire format with checked arithmetic and no IPv6 fallback.
pub(crate) fn lan_route(encoded: &[u8], expected: Ipv4Addr) -> Option<SocketAddrV4> {
    if encoded.is_empty() || encoded.len() > 11 || encoded.last() == Some(&0) {
        return None;
    }
    let mut raw = [0u8; 16];
    raw[..encoded.len()].copy_from_slice(encoded);
    let value = u128::from_le_bytes(raw);
    let stamp = (value >> 17) & u128::from(u32::MAX);
    let ip = u32::try_from((value >> 49).checked_sub(stamp)?).ok()?;
    let port = u16::try_from((value & 0x1ffff).checked_sub(stamp & 0xffff)?).ok()?;
    let ip = Ipv4Addr::from(ip.to_le_bytes());
    (ip == expected && port != 0).then_some(SocketAddrV4::new(ip, port))
}

async fn offer_once(
    plan: &LanPlan,
    device: &str,
    requesting: hbb_common::bytes::Bytes,
) -> ResultType<TcpStream> {
    timeout(ACCEPT_WINDOW, async {
        let listener = TcpListener::bind((plan.local, 0)).await?;
        let socket = TcpSocket::new_v4()?;
        socket.bind(SocketAddrV4::new(plan.local, 0).into())?;
        let route = timeout(IO_TIMEOUT, socket.connect(plan.broker.into())).await??;
        let local_addr = route.local_addr()?;
        let mut broker = FramedStream::from(route, local_addr);
        broker.codec_mut().set_max_packet_length(CONTROL_CAP);
        broker.set_send_timeout(IO_TIMEOUT.as_millis() as u64);
        let mut report = RendezvousMessage::new();
        report.set_local_addr(LocalAddr {
            id: device.to_owned(),
            socket_addr: requesting,
            local_addr: AddrMangle::encode(listener.local_addr()?).into(),
            version: env!("CARGO_PKG_VERSION").to_owned(),
            ..Default::default()
        });
        broker.send(&report).await?;
        let mut limit = 8;
        while limit > 0 {
            let (stream, peer) = listener.accept().await?;
            if matches!(peer, SocketAddr::V4(addr) if *addr.ip() == plan.controller) {
                stream
                    .set_nodelay(true)
                    .context("set LAN transport options")?;
                return Ok(stream);
            }
            // Other local IPs never see a handshake or receive a capture.
            limit -= 1;
        }
        bail!("too many unexpected LAN connections")
    })
    .await?
}

#[cfg(test)]
mod tests {
    use super::*;
    use hbb_common::rendezvous_proto::{FetchLocalAddr, RegisterPkResponse};
    use hbb_common::tokio;

    #[test]
    fn exact_lan_peers_only() {
        let ip = |s: &str| s.parse::<Ipv4Addr>().unwrap();
        let broker = SocketAddrV4::new(ip("192.168.9.1"), 21116);
        assert!(LanPlan::new(ip("192.168.9.8"), broker, ip("192.168.9.9")).is_ok());
        for bad in [
            "192.168.8.9",
            "192.168.9.8",
            "192.168.9.255",
            "192.168.9.0",
            "127.0.0.1",
            "8.8.8.8",
            "0.0.0.0",
        ] {
            assert!(LanPlan::new(ip("192.168.9.8"), broker, ip(bad)).is_err());
        }
    }

    #[test]
    fn route_format_interoperates_and_rejects_malformed_or_wrong_peer() {
        let addr: SocketAddrV4 = "192.168.9.10:45000".parse().unwrap();
        let msg = AddrMangle::encode(addr.into());
        assert_eq!(lan_route(&msg, *addr.ip()), Some(addr));
        assert_eq!(lan_route(&msg, Ipv4Addr::new(192, 168, 9, 11)), None);
        for bad in [
            vec![],
            vec![0; 10],
            vec![0, 0, 2],
            vec![0xff; 11],
            vec![0; 18],
        ] {
            assert_eq!(lan_route(&bad, *addr.ip()), None);
        }
    }

    #[tokio::test]
    async fn relay_preempts_pending_udp_and_plaintext_never_triggers_another_route() {
        use hbb_common::{
            rendezvous_proto::{PunchHole, RequestRelay},
            sodiumoxide::base64,
            uuid::Uuid,
        };
        let local = Ipv4Addr::LOCALHOST;
        let hbbs = TcpListener::bind((local, 0)).await.unwrap();
        let SocketAddr::V4(broker) = hbbs.local_addr().unwrap() else {
            unreachable!()
        };
        let hbbr = TcpListener::bind((local, 0)).await.unwrap();
        let udp = UdpSocket::bind(broker).await.unwrap();
        let silent = UdpSocket::bind((local, 0)).await.unwrap();
        let key = base64::encode([7; 32], base64::Variant::Original);
        let server = crate::fixed::Server::parse(&broker.to_string(), &key).unwrap();
        let relay =
            Relay::configured(&server, &hbbr.local_addr().unwrap().to_string(), &key).unwrap();
        let account = crate::fixed::Account::load(server, true).unwrap().unwrap();
        let mut host = OneAttempt::arm(LanPlan {
            local,
            broker,
            controller: local,
        });
        host.id = account.id().to_owned();
        host.fixed = Some(crate::fixed::LoginProfile {
            controller: local,
            account,
            trusted_only: false,
        });
        host.internet = Some(relay);
        let progress = crate::Progress::default();
        timeout(Duration::from_secs(3), async {
            let (result, ()) = tokio::join!(host.wait_resolved(&progress), async {
                let mut buf = [0u8; MAX_UDP];
                let (n, registration) = udp.recv_from(&mut buf).await.unwrap();
                let pk = RendezvousMessage::parse_from_bytes(&buf[..n])
                    .unwrap()
                    .register_pk()
                    .pk
                    .clone();
                let mut response = RendezvousMessage::new();
                response.set_register_pk_response(RegisterPkResponse::new());
                udp.send_to(&response.write_to_bytes().unwrap(), registration)
                    .await
                    .unwrap();
                let src = AddrMangle::encode(silent.local_addr().unwrap());
                response.set_punch_hole(PunchHole {
                    socket_addr: src.clone().into(),
                    udp_port: silent.local_addr().unwrap().port().into(),
                    ..Default::default()
                });
                udp.send_to(&response.write_to_bytes().unwrap(), registration)
                    .await
                    .unwrap();
                let (n, _) = silent.recv_from(&mut buf).await.unwrap();
                assert_eq!(n, 12);
                assert_eq!(&buf[..4], b"RDP?");
                let uuid = Uuid::new_v4().to_string();
                response.set_request_relay(RequestRelay {
                    secure: true,
                    relay_server: hbbr.local_addr().unwrap().to_string(),
                    uuid: uuid.clone(),
                    socket_addr: src.into(),
                    ..Default::default()
                });
                udp.send_to(&response.write_to_bytes().unwrap(), registration)
                    .await
                    .unwrap();
                let (stream, _) = hbbs.accept().await.unwrap();
                let mut report = FramedStream::from(stream, broker.into());
                let msg =
                    RendezvousMessage::parse_from_bytes(&report.next().await.unwrap().unwrap())
                        .unwrap();
                assert!(msg.has_relay_response());
                let (stream, _) = hbbr.accept().await.unwrap();
                let mut relay = FramedStream::from(stream, hbbr.local_addr().unwrap());
                let join =
                    RendezvousMessage::parse_from_bytes(&relay.next().await.unwrap().unwrap())
                        .unwrap();
                assert_eq!(join.request_relay().uuid, uuid);
                let signed = hbb_common::message_proto::Message::parse_from_bytes(
                    &relay.next().await.unwrap().unwrap(),
                )
                .unwrap();
                let signing = sign::PublicKey(pk.as_ref().try_into().unwrap());
                assert!(sign::verify(&signed.signed_id().id, &signing).is_ok());
                let mut clear = hbb_common::message_proto::Message::new();
                clear.set_login_request(Default::default());
                relay.send(&clear).await.unwrap();
                assert!(!matches!(relay.next().await, Some(Ok(_))));
            });
            assert!(result.is_err());
            assert_eq!(
                progress.route.load(std::sync::atomic::Ordering::Relaxed),
                routes::RELAY
            );
            assert_eq!(progress.get(), 20);
            assert_eq!(progress.trust(), 0);
        })
        .await
        .unwrap();
    }

    #[tokio::test]
    async fn one_shot_routes_via_loopback_broker_then_closes_handshake() {
        // Private constructor is used only in this test to keep all sockets on loopback.
        let tcp = TcpListener::bind((Ipv4Addr::LOCALHOST, 0)).await.unwrap();
        let SocketAddr::V4(broker) = tcp.local_addr().unwrap() else {
            unreachable!()
        };
        let udp = UdpSocket::bind(broker).await.unwrap();
        let plan = LanPlan {
            local: Ipv4Addr::LOCALHOST,
            broker,
            controller: Ipv4Addr::LOCALHOST,
        };
        let attempt = OneAttempt::arm(plan);
        let id = attempt.id_for_local_display().to_owned();
        let host = hbb_common::tokio::spawn(attempt.wait());
        timeout(Duration::from_secs(5), async {
            let mut buf = [0; MAX_UDP];
            let (n, peer) = udp.recv_from(&mut buf).await.unwrap();
            let msg = RendezvousMessage::parse_from_bytes(&buf[..n]).unwrap();
            assert_eq!(msg.register_pk().id, id);
            let registered_key = sign::PublicKey(msg.register_pk().pk.as_ref().try_into().unwrap());
            assert_eq!(msg.register_pk().uuid.len(), 16);
            let mut response = RendezvousMessage::new();
            response.set_register_pk_response(RegisterPkResponse::new());
            udp.send_to(&response.write_to_bytes().unwrap(), peer)
                .await
                .unwrap();
            let request_addr: SocketAddr = "127.0.0.1:12345".parse().unwrap();
            let mut response = RendezvousMessage::new();
            response.set_fetch_local_addr(FetchLocalAddr {
                socket_addr: AddrMangle::encode(request_addr).into(),
                ..Default::default()
            });
            udp.send_to(&response.write_to_bytes().unwrap(), peer)
                .await
                .unwrap();
            let (socket, _) = tcp.accept().await.unwrap();
            let local = socket.local_addr().unwrap();
            let mut from_host = FramedStream::from(socket, local);
            let report =
                RendezvousMessage::parse_from_bytes(&from_host.next().await.unwrap().unwrap())
                    .unwrap();
            assert_eq!(report.local_addr().id, id);
            assert_eq!(
                AddrMangle::decode(&report.local_addr().socket_addr),
                request_addr
            );
            let host_socket = AddrMangle::decode(&report.local_addr().local_addr);
            assert!(host_socket.ip().is_loopback());
            let controller = TcpStream::connect(host_socket).await.unwrap();
            let local = controller.local_addr().unwrap();
            let mut controller = FramedStream::from(controller, local);
            let first = hbb_common::message_proto::Message::parse_from_bytes(
                &controller.next().await.unwrap().unwrap(),
            )
            .unwrap();
            let signed = &first.signed_id().id;
            let identity = sign::verify(signed, &registered_key).unwrap();
            let identity = hbb_common::message_proto::IdPk::parse_from_bytes(&identity).unwrap();
            assert_eq!(identity.id, id);
            let (unregistered_key, _) = sign::gen_keypair();
            assert!(sign::verify(signed, &unregistered_key).is_err());
            drop(controller);
            assert!(host.await.unwrap().is_err());
            assert!(TcpStream::connect(host_socket).await.is_err());
        })
        .await
        .unwrap();
    }
}
