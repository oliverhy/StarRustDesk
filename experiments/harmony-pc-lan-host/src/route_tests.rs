#[tokio::test]
async fn udp_nat_probe_replies_until_single_kcp_syn_then_transports_bytes() {
    udp_session(Duration::ZERO).await;
}

#[tokio::test]
async fn encrypted_socket_udp_kcp() {
    udp_session(soak_duration()).await;
}

async fn udp_session(duration: Duration) {
    use hbb_common::{bytes::BytesMut, tokio::net::UdpSocket};
    use kcp_sys::{endpoint::KcpEndpoint, packet_def::KcpPacketHeader, stream::KcpStream};
    let broker = UdpSocket::bind((LOCAL, 0)).await.unwrap();
    let client = UdpSocket::bind((LOCAL, 0)).await.unwrap();
    let (id, pin) = server(broker.local_addr().unwrap().port());
    let relay = Relay::configured(&id, "", &pin).unwrap();
    let net = network(&id, &relay);
    let msg = Union::PunchHole(punch(client.local_addr().unwrap().port(), true, false));
    let req = net.validate(msg, &Progress::default()).unwrap().unwrap();
    assert_eq!(req.path(), UDP);
    timeout(duration + Duration::from_secs(10), async {
        let (host, (peer, _endpoint, io)) = tokio::join!(net.open(req), async {
            let mut buf=[0;1500];
            let (n,host)=broker.recv_from(&mut buf).await.unwrap();
            let msg=RendezvousMessage::parse_from_bytes(&buf[..n]).unwrap();
            assert_eq!(msg.punch_hole_sent().id,HOST);
            client.connect(host).await.unwrap();
            for _ in 0..2 {
                client.send(b"RDP?12345678").await.unwrap();
                while client.recv(&mut buf).await.unwrap()!=12 || &buf[..12]!=b"RDP!12345678" {}
            }
            let mut ep=KcpEndpoint::new();
            ep.run().await;
            let input=ep.input_sender();
            let mut output=ep.output_receiver().unwrap();
            let io=tokio::spawn(async move{
                loop {tokio::select!{
                    Some(packet)=output.recv()=>{client.send(&packet.inner()).await.unwrap();},
                    Ok(n)=client.recv(&mut buf)=>{
                        if n>=std::mem::size_of::<KcpPacketHeader>() &&
                            input.send(BytesMut::from(&buf[..n]).into()).await.is_err(){break;}
                    }
                }}
            });
            let cid=ep.connect(Duration::from_secs(2),0,0,Bytes::new()).await.unwrap();
            let peer = KcpStream::new(&ep, cid).unwrap();
            (peer, ep, io)
        });
        let mut host = host.unwrap();
        let mut peer = peer;
        if duration.is_zero() {
            peer.write_all(b"udp").await.unwrap();
            let mut data = [0; 3];
            host.read_exact(&mut data).await.unwrap();
            assert_eq!(data, *b"udp");
            host.write_all(b"ok").await.unwrap();
            peer.read_exact(&mut data[..2]).await.unwrap();
            assert_eq!(&data[..2], b"ok");
        } else {
            crate::tests::socket_session(host, peer, duration, "udp-kcp").await;
        }
        io.abort();
    }).await.unwrap();
}

use super::*;
use hbb_common::{
    futures::StreamExt,
    rendezvous_proto::{ControlPermissions, PunchHole},
    sodiumoxide::base64,
    tokio::{
        io::{AsyncReadExt, AsyncWriteExt},
        net::TcpListener,
    },
    AddrMangle,
};
const LOCAL: Ipv4Addr = Ipv4Addr::LOCALHOST;
const HOST: &str = "123456789";
fn server(port: u16) -> (Server, String) {
    let pin = base64::encode([42; 32], base64::Variant::Original);
    (
        Server::parse(&format!("127.0.0.1:{port}"), &pin).unwrap(),
        pin,
    )
}
fn network<'a>(id: &'a Server, relay: &'a Relay) -> Network<'a> {
    Network {
        local: LOCAL,
        peer: LOCAL,
        broker: SocketAddrV4::new(LOCAL, id.port),
        server: id,
        relay,
        device: HOST,
    }
}
fn encoded(port: u16) -> Bytes {
    AddrMangle::encode(SocketAddr::from((LOCAL, port))).into()
}
fn punch(port: u16, udp: bool, forced: bool) -> PunchHole {
    PunchHole {
        socket_addr: encoded(port),
        udp_port: if udp { port as i32 } else { 0 },
        force_relay: forced,
        ..Default::default()
    }
}
fn relay_msg(target: &Relay) -> RequestRelay {
    RequestRelay {
        socket_addr: encoded(43000),
        secure: true,
        id: HOST.to_owned(),
        uuid: Uuid::new_v4().to_string(),
        relay_server: target.name(),
        ..Default::default()
    }
}

#[test]
fn public_scope_excludes_local_special_and_lan_destinations() {
    for ip in [
        "0.0.0.0",
        "127.0.0.1",
        "10.8.8.8",
        "192.168.1.4",
        "172.22.6.7",
        "169.254.169.254",
        "100.64.0.1",
        "192.0.2.50",
        "198.18.0.1",
        "203.0.113.4",
        "224.0.0.1",
        "255.255.255.255",
    ] {
        assert!(!public_peer(ip.parse().unwrap()), "{ip}");
    }
    assert!(public_peer(Ipv4Addr::new(23, 1, 1, 1)));
    let (srv, pin) = server(21667);
    assert_eq!(Relay::configured(&srv, "", &pin).unwrap().port, 21668);
    assert_eq!(
        Relay::configured(&srv, "relay.example", &pin).unwrap().port,
        21117
    );
    for bad in [
        "http://invalid",
        ":",
        "test:0",
        "test:99999",
        "a/b:80",
        "127.0.0.1:21667",
    ] {
        assert!(Relay::configured(&srv, bad, &pin).is_err());
    }
}

#[test]
fn refuse_non_desktop_invalid_insecure_or_redirected_requests() {
    let (id, pin) = server(21116);
    let relay = Relay::configured(&id, "", &pin).unwrap();
    let net = network(&id, &relay);
    let p = Progress::default();
    for i in 0..7 {
        let mut request = relay_msg(&relay);
        match i {
            0 => request.secure = false,
            1 => request.uuid = "not-a-session".into(),
            2 => request.id = "wrong".into(),
            3 => request.relay_server = "external.invalid:21117".into(),
            4 => request.conn_type = ConnType::FILE_TRANSFER.into(),
            5 => request.control_permissions = Some(ControlPermissions::new()).into(),
            _ => request.switch_code = "switch".into(),
        }
        assert!(net.validate(Union::RequestRelay(request), &p).is_err());
    }
    let mut ph = punch(44123, false, false);
    ph.socket_addr = AddrMangle::encode("127.0.0.2:48000".parse().unwrap()).into();
    assert!(net.validate(Union::PunchHole(ph), &p).unwrap().is_none());
    let mut ph = punch(44123, false, false);
    ph.nat_type = NatType::SYMMETRIC.into();
    assert_eq!(
        net.validate(Union::PunchHole(ph), &p)
            .unwrap()
            .unwrap()
            .path(),
        RELAY
    );
}

async fn frame(socket: TcpStream) -> (RendezvousMessage, TcpStream) {
    let mut stream = Framed::new(socket, BytesCodec::new());
    let msg = RendezvousMessage::parse_from_bytes(&stream.next().await.unwrap().unwrap()).unwrap();
    (msg, stream.into_inner())
}
#[tokio::test]
async fn forced_and_requested_relay_use_official_framing_and_local_licence() {
    for forced in [false, true] {
        let hbbs = TcpListener::bind((LOCAL, 0)).await.unwrap();
        let hbbr = TcpListener::bind((LOCAL, 0)).await.unwrap();
        let (id, pin) = server(hbbs.local_addr().unwrap().port());
        let relay = Relay::configured(&id, &hbbr.local_addr().unwrap().to_string(), &pin).unwrap();
        let net = network(&id, &relay);
        let rr = relay_msg(&relay);
        let expected = rr.uuid.clone();
        let msg = if forced {
            Union::PunchHole(punch(43000, false, true))
        } else {
            Union::RequestRelay(rr)
        };
        let req = net.validate(msg, &Progress::default()).unwrap().unwrap();
        assert_eq!(req.path(), RELAY);
        timeout(Duration::from_secs(4), async {
            tokio::join!(
                async {
                    let mut stream = net.open(req).await.unwrap();
                    let mut data = [0; 2];
                    stream.read_exact(&mut data).await.unwrap();
                    assert_eq!(data, *b"ok");
                },
                async {
                    let (response, _) = frame(hbbs.accept().await.unwrap().0).await;
                    let sent = response.relay_response();
                    assert_eq!(
                        hbb_common::AddrMangle::decode(&sent.socket_addr),
                        SocketAddr::from((LOCAL, 43000))
                    );
                    let (packet, mut link) = frame(hbbr.accept().await.unwrap().0).await;
                    let join = packet.request_relay();
                    assert!(join.token.is_empty() && join.id.is_empty());
                    assert_eq!(join.licence_key, pin);
                    if forced {
                        assert_eq!(sent.id(), HOST);
                        assert_eq!(sent.relay_server, relay.name());
                        assert_eq!(sent.uuid, join.uuid);
                        assert!(Uuid::parse_str(&sent.uuid).is_ok());
                    } else {
                        assert!(sent.uuid.is_empty() && sent.relay_server.is_empty());
                        assert_eq!(join.uuid, expected);
                    }
                    link.write_all(b"ok").await.unwrap();
                }
            );
        })
        .await
        .unwrap();
    }
}

fn soak_duration() -> Duration {
    Duration::from_secs(std::env::var("SESAME_PC_SOAK_SECONDS")
        .ok().and_then(|s| s.parse().ok()).unwrap_or(1).clamp(1, 3600))
}

async fn session_route(via_relay: bool) {
    let duration = soak_duration();
    let hbbs = TcpListener::bind((LOCAL, 0)).await.unwrap();
    let client = TcpListener::bind((LOCAL, 0)).await.unwrap();
    let (id, pin) = server(hbbs.local_addr().unwrap().port());
    let relay = Relay::configured(&id, &client.local_addr().unwrap().to_string(), &pin).unwrap();
    let net = network(&id, &relay);
    let msg = if via_relay {
        Union::RequestRelay(relay_msg(&relay))
    } else {
        Union::PunchHole(punch(client.local_addr().unwrap().port(), false, false))
    };
    let req = net.validate(msg, &Progress::default()).unwrap().unwrap();
    assert_eq!(req.path(), if via_relay { RELAY } else { TCP });
    timeout(duration + Duration::from_secs(10), async {
        let (link, other) = tokio::join!(net.open(req), async {
            let (reply, _) = frame(hbbs.accept().await.unwrap().0).await;
            let (peer, _) = client.accept().await.unwrap();
            if via_relay {
                assert!(reply.has_relay_response());
                let (join, peer) = frame(peer).await;
                assert_eq!(join.request_relay().licence_key, pin);
                peer
            } else {
                assert!(reply.has_punch_hole_sent());
                peer
            }
        });
        crate::tests::socket_session(link.unwrap(), other, duration, if via_relay { "relay" } else { "tcp" }).await;
    }).await.unwrap();
}

#[tokio::test]
async fn encrypted_socket_direct() { session_route(false).await; }

#[tokio::test]
async fn encrypted_socket_relay() { session_route(true).await; }

#[tokio::test]
async fn tcp_punch_reuses_observed_endpoint() {
    let hbbs = TcpListener::bind((LOCAL, 0)).await.unwrap();
    let client = TcpListener::bind((LOCAL, 0)).await.unwrap();
    let (id, pin) = server(hbbs.local_addr().unwrap().port());
    let relay = Relay::configured(&id, "", &pin).unwrap();
    let net = network(&id, &relay);
    let msg = Union::PunchHole(punch(client.local_addr().unwrap().port(), false, false));
    let req = net.validate(msg, &Progress::default()).unwrap().unwrap();
    assert_eq!(req.path(), TCP);
    timeout(Duration::from_secs(4), async {
        tokio::join!(
            async {
                let mut s = net.open(req).await.unwrap();
                s.write_all(b"tcp").await.unwrap();
            },
            async {
                let (socket, seen) = hbbs.accept().await.unwrap();
                let (packet, _) = frame(socket).await;
                let p = packet.punch_hole_sent();
                assert_eq!(p.id, HOST);
                assert_eq!(p.relay_server, relay.name());
                let (mut stream, peer) = client.accept().await.unwrap();
                assert_eq!(seen, peer);
                let mut data = [0; 3];
                stream.read_exact(&mut data).await.unwrap();
                assert_eq!(data, *b"tcp");
            }
        );
    })
    .await
    .unwrap();
}
