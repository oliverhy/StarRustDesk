//! Embedded one-shot test coordinator for a Windows controller that cannot accept incoming
//! connections. This is not a general hbbs replacement. It knows one ID and two IPs up front.
use crate::{lan::lan_route, CONTROL_CAP};
use hbb_common::{
    anyhow::Context,
    message_proto::IdPk,
    protobuf::Message as _,
    rendezvous_proto::{
        rendezvous_message, FetchLocalAddr, PunchHoleResponse, RegisterPeerResponse,
        RegisterPkResponse, RendezvousMessage, TestNatResponse,
    },
    sodiumoxide::{base64, crypto::sign},
    tcp::FramedStream,
    tokio::{
        net::{TcpListener, UdpSocket},
        select,
        time::{timeout, Duration},
    },
    AddrMangle, ResultType,
};
use std::net::{Ipv4Addr, SocketAddr, SocketAddrV4};
use zeroize::Zeroize;

pub(crate) struct Broker {
    local: SocketAddrV4,
    controller: Ipv4Addr,
    id: String,
    public_key: String,
    signer: sign::SecretKey,
}

impl Drop for Broker {
    fn drop(&mut self) {
        self.signer.0.zeroize();
    }
}

struct Registration {
    source: SocketAddr,
    pk: hbb_common::bytes::Bytes,
}

impl Broker {
    pub(crate) fn create(local: Ipv4Addr, port: u16, controller: Ipv4Addr, id: &str) -> Self {
        let (public, signer) = sign::gen_keypair();
        Self {
            local: SocketAddrV4::new(local, port),
            controller,
            id: id.to_owned(),
            public_key: base64::encode(public.0, base64::Variant::Original),
            signer,
        }
    }

    pub(crate) fn key(&self) -> &str {
        &self.public_key
    }

    pub(crate) async fn open(&self) -> ResultType<Listeners> {
        let udp = UdpSocket::bind(self.local).await?;
        let tcp = TcpListener::bind(self.local).await?;
        Ok(Listeners { udp, tcp })
    }

    // Returning closes all listeners. No relay, synthesis, NAT traversal, or state on disk.
    pub(crate) async fn run(
        &self,
        sockets: Listeners,
        progress: &crate::Progress,
    ) -> ResultType<()> {
        let Listeners { udp, tcp } = sockets;
        let mut registration: Option<Registration> = None;
        let mut waiting: Option<(SocketAddrV4, FramedStream)> = None;
        let mut buf = [0u8; 4097];
        loop {
            select! {
                incoming = udp.recv_from(&mut buf) => {
                    let (n, from) = incoming?;
                    if !matches!(from, SocketAddr::V4(a) if a.ip() == self.local.ip()) || n >= buf.len() {
                        continue;
                    }
                    let Ok(msg) = RendezvousMessage::parse_from_bytes(&buf[..n]) else { continue; };
                    let mut response = RendezvousMessage::new();
                    match msg.union {
                        Some(rendezvous_message::Union::RegisterPk(r)) if r.id == self.id
                            && registration.is_none() && r.pk.len() == sign::PUBLICKEYBYTES
                            && r.uuid.len() == 16 => {
                            registration = Some(Registration { source: from, pk: r.pk });
                            progress.mark(17);
                            response.set_register_pk_response(RegisterPkResponse::new());
                        }
                        Some(rendezvous_message::Union::RegisterPeer(r)) if r.id == self.id
                            && registration.as_ref().is_some_and(|p| p.source == from) => {
                            response.set_register_peer_response(RegisterPeerResponse::new());
                        }
                        _ => continue,
                    }
                    udp.send_to(&response.write_to_bytes()?, from).await?;
                }
                incoming = tcp.accept() => {
                    let (socket, SocketAddr::V4(from)) = incoming? else { continue; };
                    if from.ip() != self.local.ip() && *from.ip() != self.controller { continue; }
                    let mut stream = FramedStream::from(socket, self.local.into());
                    stream.codec_mut().set_max_packet_length(CONTROL_CAP);
                    stream.set_send_timeout(1500);
                    let Some(Ok(data)) = stream.next_timeout(1500).await else { continue; };
                    let Ok(msg) = RendezvousMessage::parse_from_bytes(&data) else { continue; };
                    match msg.union {
                        Some(rendezvous_message::Union::TestNatRequest(_)) if *from.ip() == self.controller => {
                            let mut response = RendezvousMessage::new();
                            response.set_test_nat_response(TestNatResponse { port: i32::from(from.port()), ..Default::default() });
                            let _ = stream.send(&response).await;
                        }
                        Some(rendezvous_message::Union::PunchHoleRequest(p)) if *from.ip() == self.controller
                            && p.id == self.id && p.licence_key == self.public_key && !p.force_relay
                            && p.conn_type.value() == 0 => {
                            let Some(r) = registration.as_ref() else {
                                continue;
                            };
                            let mut request = RendezvousMessage::new();
                            request.set_fetch_local_addr(FetchLocalAddr {
                                socket_addr: AddrMangle::encode(from.into()).into(), ..Default::default()
                            });
                            udp.send_to(&request.write_to_bytes()?, r.source).await?;
                            waiting = Some((from, stream));
                        }
                        Some(rendezvous_message::Union::PunchHoleRequest(_)) if *from.ip() == self.controller => {
                            progress.mark(18); // The invitation or requested mode did not match.
                        }
                        Some(rendezvous_message::Union::LocalAddr(l)) if from.ip() == self.local.ip()
                            && l.id == self.id => {
                            let Some((client_addr, _)) = waiting.as_ref() else { continue; };
                            if lan_route(&l.socket_addr, self.controller) != Some(*client_addr)
                                || lan_route(&l.local_addr, *self.local.ip()).is_none() { continue; }
                            let Some((_, mut controller)) = waiting.take() else { continue; };
                            let r = registration.as_ref().context("no test registration")?;
                            let identity = IdPk { id: self.id.clone(), pk: r.pk.clone(), ..Default::default() };
                            let signed = sign::sign(&identity.write_to_bytes()?, &self.signer);
                            let mut response = RendezvousMessage::new();
                            let mut local = PunchHoleResponse {
                                socket_addr: l.local_addr, pk: signed.into(), ..Default::default()
                            };
                            local.set_is_local(true);
                            response.set_punch_hole_response(local);
                            controller.send(&response).await?;
                            // No further requests. Keep this task parked until the attempt drops it.
                            drop(tcp);
                            drop(udp);
                            return timeout(Duration::from_secs(100), std::future::pending::<ResultType<()>>()).await?;
                        }
                        _ => {}
                    }
                }
            }
        }
    }
}

pub(crate) struct Listeners {
    udp: UdpSocket,
    tcp: TcpListener,
}
