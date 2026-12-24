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
const ROUTE_WINDOW: Duration = Duration::from_secs(12);
const MAX_UDP: usize = 4096;

// Diagnostic-only: retain at most the latest TCP/UDP candidate per route
// for the current invitation. Never use this for routing or authorization.
// NAT can share an IP; this is supporting evidence, not caller identity.
#[derive(Default)]
struct DirectHistory([Option<(Ipv4Addr, Instant, bool)>; 2]);

impl DirectHistory {
    fn slot(&mut self, path: i32) -> Option<&mut Option<(Ipv4Addr, Instant, bool)>> {
        match path {
            routes::TCP => Some(&mut self.0[0]),
            routes::UDP => Some(&mut self.0[1]),
            _ => None,
        }
    }

    fn offered(&mut self, path: i32, source: Ipv4Addr, now: Instant) {
        if let Some(slot) = self.slot(path) {
            *slot = Some((source, now, false));
        }
    }

    fn failed(&mut self, path: i32) {
        if let Some(Some((_, _, failed))) = self.slot(path) {
            *failed = true;
        }
    }

    fn recent(&self, source: Ipv4Addr, now: Instant) -> i32 {
        let mut mask = 0;
        for (i, route) in self.0.iter().enumerate() {
            let Some((peer, start, failed)) = route else { continue };
            if *peer != source || now.saturating_duration_since(*start) >= ROUTE_WINDOW { continue; }
            mask |= 1 << i;
            if *failed { mask |= 4 << i; }
        }
        mask
    }
}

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
        ensure!(account.permanent(), "manual fixed login needs a permanent password");
        ensure!(account.mode() != crate::fixed::Approval::Click, "manual confirmations use the home page");
        ensure!(internet.is_none() || !account.lan_only(), "LAN scope forbids a public route");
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
            ensure!(account.trusted_control(), "trusted control disabled");
            let remaining = account.remaining_trust();
            ensure!(remaining > 0, "no enrolled controller");
            attempt.expires = Instant::now() + Duration::from_secs(remaining);
        }
        attempt.fixed = Some(crate::fixed::LoginProfile {
            account,
            controller,
            trusted_only,
            temporary: None,
        });
        Ok(attempt)
    }

    /// Desktop auto mode is opt-in. The unspecified plan address is never
    /// used as an identity: replace it with the winning path's actual source.
    pub(crate) fn automatic(local: Ipv4Addr, account: crate::fixed::Account,
        trusted_only: bool, internet: Option<Relay>) -> ResultType<Self> {
        ensure!(host_address(local) && internet.is_some(), "invalid automatic host");
        let controller = Ipv4Addr::UNSPECIFIED;
        let mut attempt = Self::arm(LanPlan {
            local, controller, broker: SocketAddrV4::new(local, account.server.port),
        });
        attempt.id = account.id().to_owned();
        let click = account.mode() == crate::fixed::Approval::Click;
        ensure!(!trusted_only || account.trusted_control(), "attended only");
        let temporary = if trusted_only || click { None } else { PairingCode::temporary(account.otp_len()) };
        ensure!(click || temporary.is_some() || account.permanent(), "no password configured");
        // Even at the six-digit setting the public invitation and private
        // second factor are independent and must never have the same value.
        while temporary.as_ref().is_some_and(|otp| otp.0 == attempt.code.0) {
            attempt.code = PairingCode::generate();
        }
        let seconds = if trusted_only { account.remaining_trust() } else { 3600 };
        ensure!(seconds > 0, "no enrolled controller");
        attempt.expires = Instant::now() + Duration::from_secs(seconds);
        attempt.fixed = Some(crate::fixed::LoginProfile { account, controller, trusted_only, temporary });
        attempt.internet = internet;
        Ok(attempt)
    }

    pub(crate) fn temporary_for_display(&self) -> Option<&str> {
        self.fixed.as_ref().filter(|p| p.controller.is_unspecified())
            .map(|p| p.temporary.as_ref().map_or("", PairingCode::for_local_display))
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
        let automatic = plan.controller.is_unspecified();
        progress.automatic.store(automatic, std::sync::atomic::Ordering::Relaxed);
        let (stream, source) = timeout(expires.saturating_duration_since(Instant::now()), async {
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
            let continuous = automatic || fixed.as_ref().is_some_and(|p| p.trusted_only);
            let mut last_ack = Instant::now();
            let network = internet.as_ref().zip(fixed.as_ref()).map(|(relay,profile)| Network {
                local:plan.local,peer:plan.controller,broker:plan.broker,server:&profile.account.server,
                relay,device:&id,
            });
            let mut candidates=FuturesUnordered::new();
            let mut pending=[false;5];
            let mut history = DirectHistory::default();
            let mut budget=12u8;
            let mut window = Instant::now();
            let mut deadline = Instant::now();
            let controller = loop {
                select! {
                    _ = hbb_common::tokio::time::sleep_until(deadline), if !candidates.is_empty() => {
                        candidates.clear();
                        pending.fill(false);
                        progress.route_idle();
                    }
                    Some((path, result))=candidates.next(), if !candidates.is_empty()=>{
                        pending[path as usize]=false;
                        if let Ok((link,source))=result {
                            if path == routes::RELAY {
                                progress.relay_history.store(history.recent(source, Instant::now()),
                                    std::sync::atomic::Ordering::Relaxed);
                            }
                            progress.route.store(path, std::sync::atomic::Ordering::Release);
                            return Ok::<_,hbb_common::anyhow::Error>((link,source));
                        }
                        history.failed(path);
                        if candidates.is_empty() {
                            if path == routes::RELAY {
                                progress.mark(68);
                                bail!("configured relay unavailable");
                            }
                            progress.route_idle();
                        }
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
                        let profile = fixed.as_ref().context("missing identity")?;
                        let Some((source, candidate)) = route_candidate(network, message, profile, progress)? else {
                            continue;
                        };
                        let path = match &candidate {
                            Candidate::Lan(_) => routes::LAN,
                            Candidate::Wan(req) => req.path(),
                        };
                        if pending[path as usize] {continue;}
                        if window.elapsed() >= Duration::from_secs(60) {
                            budget = 12;
                            window = Instant::now();
                        }
                        if budget == 0 { continue; }
                        budget-=1;
                        if candidates.is_empty() { deadline = Instant::now() + ROUTE_WINDOW; }
                        progress.mark(18);
                        pending[path as usize]=true;
                        history.offered(path, source, Instant::now());
                        let lan_plan = LanPlan { local:plan.local, broker:plan.broker, controller:source };
                        let device = &id;
                        let fallback = if profile.account.lan_only() { String::new() } else { network.relay.name() };
                        candidates.push(async move {
                            let result = match candidate {
                                Candidate::Lan(addr) => offer_once(&lan_plan, device, addr, fallback).await
                                    .map(|(s, peer)| (Box::new(s) as Link, peer)),
                                Candidate::Wan(req) => network.open(req).await.map(|s| (s,source)),
                            };
                            (path, result)
                        });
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
                            // A LAN-only/manual invitation has no internet candidates.
                            // Ignoring unsupported offers must not leave it "negotiating".
                            _ => {}
                        }
                    }
                }
            };
            progress.mark(19);
            let (socket,source)=offer_once(&plan, &id, controller, String::new()).await?;
            progress.route.store(routes::LAN, std::sync::atomic::Ordering::Relaxed);
            Ok((Box::new(socket) as Link, source))
        }).await??;
        if let Some(mut profile) = fixed {
            ensure!(!source.is_unspecified(), "missing source");
            profile.controller = source;
            crate::authenticate_host(stream, &id, &secret.0, code, progress, Some(profile)).await
        } else {
            authenticate(stream, &id, &secret.0, code, progress).await
        }
    }
}

enum Candidate {
    Lan(hbb_common::bytes::Bytes),
    Wan(routes::Request),
}

fn route_candidate(network: &Network<'_>, msg: rendezvous_message::Union,
    profile: &crate::fixed::LoginProfile, progress: &crate::Progress)
    -> ResultType<Option<(Ipv4Addr, Candidate)>> {
    use rendezvous_message::Union;
    if !network.peer.is_unspecified() {
        return Ok(network.validate(msg, progress)?.map(|r| (network.peer, Candidate::Wan(r))));
    }
    let bytes = match &msg {
        Union::FetchLocalAddr(f) => &f.socket_addr,
        Union::PunchHole(p) => &p.socket_addr,
        Union::RequestRelay(r) => &r.socket_addr,
        _ => return Ok(None),
    };
    let Some(addr) = decode_route(bytes) else { return Ok(None); };
    let ip = *addr.ip();
    if ip == network.local || ip == *network.broker.ip() { return Ok(None); }
    let lan = host_address(ip) && network.local.octets()[..3] == ip.octets()[..3];
    // hbbs sends the observed public endpoint in FetchLocalAddr for two
    // clients behind the same NAT. It is a return address for hbbs ONLY.
    // The accepted peer must actually be private and on this PC's /24.
    let shared_nat = routes::public_peer(ip) && routes::public_peer(*network.broker.ip());
    if lan || shared_nat {
        if let Union::FetchLocalAddr(f) = &msg {
            if f.control_permissions.is_some() || f.controlled_context.is_some() {
                progress.mark(64);
                bail!("unsupported server policy");
            }
            let expected = if lan { ip } else { Ipv4Addr::UNSPECIFIED };
            return Ok(Some((expected, Candidate::Lan(bytes.clone()))));
        }
    }
    if profile.account.lan_only() || (!lan && !routes::public_peer(ip)) {
        return Ok(None);
    }
    // No arbitrary dial-out on instructions from a UDP datagram. A first
    // contact goes only to the locally configured relay. Even a known IP
    // still requires the signed handshake, password and device proof.
    let direct = !lan && profile.account.known_address(ip);
    let bound = Network { peer: ip, ..*network };
    let original = bytes.clone();
    let Some(req) = bound.validate(msg, progress)? else { return Ok(None); };
    let checked = match req {
        routes::Request::Direct(..) if !direct => {
            progress.last_relay_offer.store(6, std::sync::atomic::Ordering::Relaxed);
            routes::Request::Forward(original, None)
        }
        other => other,
    };
    Ok(Some((ip, Candidate::Wan(checked))))
}

// Match RustDesk's IPv4 AddrMangle wire format with checked arithmetic and no IPv6 fallback.
pub(crate) fn lan_route(encoded: &[u8], expected: Ipv4Addr) -> Option<SocketAddrV4> {
    decode_route(encoded).filter(|addr| *addr.ip() == expected)
}

fn decode_route(encoded: &[u8]) -> Option<SocketAddrV4> {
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
    (port != 0).then_some(SocketAddrV4::new(ip, port))
}

fn accepts_local(plan: &LanPlan, source: Ipv4Addr) -> bool {
    if !plan.controller.is_unspecified() { return source == plan.controller; }
    host_address(plan.local) && host_address(source) && source != plan.local &&
        source != *plan.broker.ip() && source.octets()[..3] == plan.local.octets()[..3]
}

async fn offer_once(
    plan: &LanPlan,
    device: &str,
    requesting: hbb_common::bytes::Bytes,
    relay_server: String,
) -> ResultType<(TcpStream, Ipv4Addr)> {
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
            relay_server,
            version: crate::HOST_VERSION.to_owned(),
            ..Default::default()
        });
        broker.send(&report).await?;
        let mut limit = 8;
        while limit > 0 {
            let (stream, peer) = listener.accept().await?;
            if let SocketAddr::V4(addr) = peer {
                if !accepts_local(plan, *addr.ip()) {
                    limit -= 1;
                    continue;
                }
                stream
                    .set_nodelay(true)
                    .context("set LAN transport options")?;
                return Ok((stream, *addr.ip()));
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
    fn automatic_route_never_calls_a_new_public_endpoint_or_overrides_lan_scope() {
        use crate::fixed::{profile, Account, Enrollment, Server};
        use hbb_common::rendezvous_proto::{rendezvous_message::Union, PunchHole};
        use hbb_common::sodiumoxide::base64;
        let key = base64::encode([29; 32], base64::Variant::Original);
        let server = || Server::parse("home-routing.example", &key).unwrap();
        let local = Ipv4Addr::new(192, 168, 8, 42);
        let public = Ipv4Addr::new(45, 2, 7, 8);
        let relay = || Relay::configured(&server(), "", &key).unwrap();
        let load = || Account::load(server(), false).unwrap().unwrap();
        profile(server(), 6, b"").unwrap();
        for len in [6, 8, 10] {
            profile(server(), 40 + len, b"").unwrap();
            let attempt = OneAttempt::automatic(local, load(), false, Some(relay())).unwrap();
            let password = attempt.temporary_for_display().unwrap();
            assert_eq!(password.len(), len as usize);
            assert!(password.bytes().all(|b| b.is_ascii_digit()));
            assert_ne!(password, attempt.code.for_local_display());
        }
        assert!(OneAttempt::automatic(local, load(), true, Some(relay())).is_err());
        let route = |msg| {
            let attempt = OneAttempt::automatic(local, load(), false, Some(relay())).unwrap();
            let p = attempt.fixed.as_ref().unwrap();
            let network = Network {
                local, peer: p.controller, broker: "192.168.8.1:21116".parse().unwrap(),
                server: &p.account.server, relay: attempt.internet.as_ref().unwrap(), device: &attempt.id,
            };
            route_candidate(&network, msg, p, &crate::Progress::default()).unwrap()
        };
        let addr = |ip| AddrMangle::encode(SocketAddrV4::new(ip, 45231).into()).into();
        let punch = || Union::PunchHole(PunchHole { socket_addr: addr(public), ..Default::default() });
        let fetch = |ip| Union::FetchLocalAddr(FetchLocalAddr { socket_addr: addr(ip), ..Default::default() });
        assert!(matches!(route(punch()), Some((_, Candidate::Wan(routes::Request::Forward(..))))));
        assert!(route(fetch(local)).is_none());
        assert!(route(fetch(Ipv4Addr::LOCALHOST)).is_none());
        assert!(route(fetch(Ipv4Addr::new(192,168,7,10))).is_none());
        profile(server(), 1, b"standby-test42").unwrap();
        let _token = Enrollment { account: load(), peer: "controller".into(), ip: public }.issue().unwrap();
        assert!(matches!(route(punch()), Some((_, Candidate::Wan(routes::Request::Direct(..))))));
        assert!(OneAttempt::automatic(local, load(), true, Some(relay())).is_err());
        profile(server(), 83, b"").unwrap();
        let standby = OneAttempt::automatic(local, load(), true, Some(relay())).unwrap();
        assert_eq!(standby.temporary_for_display(), Some(""));
        profile(server(), 52, b"").unwrap();
        assert!(route(punch()).is_none());
        assert!(route(fetch(public)).is_none());
        assert!(matches!(route(fetch(Ipv4Addr::new(192,168,8,9))), Some((_, Candidate::Lan(_)))));
        let standby = standby.fixed.as_ref().unwrap();
        let broker = "45.2.8.3:21116".parse().unwrap();
        let fallback = relay();
        let network = Network {
            local, peer: Ipv4Addr::UNSPECIFIED, broker,
            server: &standby.account.server, relay: &fallback, device: standby.account.id(),
        };
        let current = load();
        let limited = crate::fixed::LoginProfile {
            account:current, controller:Ipv4Addr::UNSPECIFIED, trusted_only:true, temporary:None,
        };
        for profile in [standby, &limited] {
            let selected = route_candidate(&network, fetch(public), profile, &crate::Progress::default()).unwrap();
            let Some((controller, Candidate::Lan(_))) = selected else { panic!("expected LAN offer"); };
            assert!(controller.is_unspecified());
            let plan = LanPlan { local, broker, controller };
            assert!(accepts_local(&plan, Ipv4Addr::new(192,168,8,9)));
            for rejected in [local, public, *broker.ip(), Ipv4Addr::LOCALHOST, Ipv4Addr::UNSPECIFIED,
                 Ipv4Addr::new(192,168,8,255), Ipv4Addr::new(192,168,7,9)] {
                assert!(!accepts_local(&plan, rejected));
            }
        }
        assert!(route_candidate(&network,punch(),&limited,&crate::Progress::default()).unwrap().is_none());
        assert!(OneAttempt::registered(local, public, load(), false, Some(relay())).is_err());
    }

    #[test]
    fn exhausted_negotiation_returns_to_waiting_but_handshake_never_rewinds() {
        let p = crate::Progress::default();
        p.mark(17);
        for _ in 0..2 {
            p.mark(18);
            p.route_idle();
            assert_eq!(p.get(), 17);
        }
        for stage in [20, 22, 25, 65, 68] {
            p.mark(stage);
            p.route_idle();
            assert_eq!(p.get(), stage);
        }
    }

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

    #[test]
    fn relay_diagnostics_ignore_unrelated_expired_and_superseded_offers() {
        let now = Instant::now();
        let a = Ipv4Addr::LOCALHOST;
        let b = Ipv4Addr::new(127, 0, 0, 2);
        let mut history = DirectHistory::default();
        for path in [routes::LAN, routes::RELAY] {
            history.offered(path, a, now);
            history.failed(path);
        }
        assert_eq!(history.recent(a, now), 0);
        history.offered(routes::TCP, a, now);
        history.failed(routes::TCP);
        history.offered(routes::UDP, a, now);
        assert_eq!(history.recent(a, now), 1 | 2 | 4);
        assert_eq!(history.recent(b, now), 0);
        history.failed(routes::UDP);
        assert_eq!(history.recent(a, now), 15);
        history.offered(routes::TCP, b, now);
        assert_eq!(history.recent(b, now), 1);
        assert_eq!(history.recent(a, now), 2 | 8);
        assert_eq!(history.recent(a, now + ROUTE_WINDOW), 0);
    }

    #[tokio::test]
    async fn relay_preempts_pending_udp_and_plaintext_never_triggers_another_route() {
        preempt_udp(false).await;
    }

    #[tokio::test]
    async fn relay_after_silent_udp_requires_encryption_and_consent_before_video() {
        preempt_udp(true).await;
    }

    async fn preempt_udp(authenticated: bool) {
        use hbb_common::futures::SinkExt;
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
        let expected_id = host.id.clone();
        host.fixed = Some(crate::fixed::LoginProfile {
            controller: local,
            temporary: authenticated.then(|| PairingCode(crate::tests::GOOD_CODE.into())),
            account,
            trusted_only: false,
        });
        host.internet = Some(relay);
        let progress = crate::Progress::default();
        timeout(Duration::from_secs(3), async {
            let (result, client) = tokio::join!(host.wait_resolved(&progress), async {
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
                assert_eq!(msg.relay_response().version, crate::HOST_VERSION);
                let (stream, _) = hbbr.accept().await.unwrap();
                let mut relay = crate::Framed::new(stream, crate::BytesCodec::new());
                let join =
                    RendezvousMessage::parse_from_bytes(&relay.next().await.unwrap().unwrap())
                        .unwrap();
                assert_eq!(join.request_relay().uuid, uuid);
                let signing = sign::PublicKey(pk.as_ref().try_into().unwrap());
                if authenticated {
                    let wire = crate::tests::begin_id(relay, &signing, Some(1), &expected_id).await;
                    return Some(crate::tests::request(wire, |r| {
                        r.username = expected_id;
                        r.my_id = "121212121".to_owned();
                    }).await);
                }
                let signed = hbb_common::message_proto::Message::parse_from_bytes(
                    &relay.next().await.unwrap().unwrap(),
                ).unwrap();
                assert!(sign::verify(&signed.signed_id().id, &signing).is_ok());
                let mut clear = hbb_common::message_proto::Message::new();
                clear.set_login_request(Default::default());
                relay.send(clear.write_to_bytes().unwrap().into()).await.unwrap();
                assert!(!matches!(relay.next().await, Some(Ok(_))));
                None
            });
            assert_eq!(progress.route.load(std::sync::atomic::Ordering::Relaxed), routes::RELAY);
            assert_eq!(progress.relay_history.load(std::sync::atomic::Ordering::Relaxed), 2);
            if let Some(mut client) = client {
                let pending = result.unwrap();
                assert!(!pending.trusted && pending.standby.is_none() && pending.enrollment.is_none());
                assert!(timeout(Duration::from_millis(15), client.read()).await.is_err());
                let mut session = pending.approve_primary_capture(1280, 852).await.unwrap();
                assert!(client.read().await.unwrap().login_response().has_peer_info());
                session.send_h264(vec![0,0,1,0x67,1,0,0,1,0x68,1,0,0,1,0x65,1], true, 50).await.unwrap();
                assert_eq!(client.read().await.unwrap().video_frame().h264s().frames[0].pts, 50);
            } else {
                assert!(result.is_err());
                assert_eq!(progress.get(), 20);
            }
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
