use super::*;
use hbb_common::message_proto::SignedId;
use hbb_common::rendezvous_proto::{PunchHoleResponse, RelayResponse};
use hbb_common::tcp::Encrypt;
use tokio::net::TcpListener;

const PEER: &str = "test-peer";

fn signed(id: &str, pk: [u8; 32], signer: &sign::SecretKey) -> Vec<u8> {
    let payload = IdPk {
        id: id.into(),
        pk: pk.to_vec().into(),
        ..Default::default()
    };
    sign::sign(&payload.write_to_bytes().unwrap(), signer)
}

fn target(server: String, key: String) -> Target {
    Target {
        peer: PEER.into(),
        server,
        key,
        relay_only: false,
        account_required: false,
    }
}

async fn accept(listener: &TcpListener) -> Stream {
    let (socket, addr) = listener.accept().await.unwrap();
    Stream::from(socket, addr)
}

async fn assert_closed(peer: &mut Stream) {
    let read = tokio::time::timeout(Duration::from_secs(5), peer.next())
        .await
        .expect("socket left open");
    assert!(
        !matches!(read, Some(Ok(_))),
        "unexpected traffic after sample or cancellation"
    );
}

fn pulse(ms: u32) -> PeerMessage {
    let mut msg = PeerMessage::new();
    msg.set_test_delay(TestDelay {
        last_delay: ms,
        ..Default::default()
    });
    msg
}

async fn negotiate(peer: &mut Stream, signer: &sign::SecretKey) {
    let (pk, sk) = box_::gen_keypair();
    let mut msg = PeerMessage::new();
    msg.set_signed_id(SignedId {
        id: signed(PEER, pk.0, signer).into(),
        ..Default::default()
    });
    peer.send(&msg).await.unwrap();
    let bytes = peer.next_timeout(2000).await.unwrap().unwrap();
    let reply = PeerMessage::parse_from_bytes(&bytes).unwrap();
    assert!(reply.has_public_key());
    let key = reply.public_key();
    peer.set_key(Encrypt::decode(&key.symmetric_value, &key.asymmetric_value, &sk).unwrap());
}

#[derive(Clone, Copy, PartialEq)]
enum Mode {
    Direct,
    Relay,
    OfferedRelay,
    Fallback,
    WrongProof,
    BadPeer,
    NoSample,
    LoginOnly,
    Cancel,
}

async fn fixture(mode: Mode) -> Checked<Report> {
    let (authority, signer) = sign::gen_keypair();
    let (peer_key, peer_signer) = sign::gen_keypair();
    let rv = TcpListener::bind("127.0.0.1:0").await.unwrap();
    let listener = TcpListener::bind("127.0.0.1:0").await.unwrap();
    let endpoint = listener.local_addr().unwrap();
    let mut data = target(
        rv.local_addr().unwrap().to_string(),
        base64::encode(authority.0, Variant::Original),
    );
    data.relay_only = mode == Mode::Relay;
    let (tx, rx) = tokio::sync::oneshot::channel();
    let host = async {
        let mut socket = accept(&rv).await;
        let bytes = socket.next_timeout(2500).await.unwrap().unwrap();
        let request = RendezvousMessage::parse_from_bytes(&bytes).unwrap();
        let ask = request.punch_hole_request();
        assert_eq!(ask.id, PEER);
        assert_eq!(ask.force_relay, mode == Mode::Relay);
        assert!(ask.token.is_empty() && ask.udp_port == 0 && ask.webrtc_sdp_offer.is_empty());
        let mut response = RendezvousMessage::new();
        let mut offer = PunchHoleResponse::new();
        offer.pk = signed(
            if mode == Mode::WrongProof {
                "another"
            } else {
                PEER
            },
            peer_key.0,
            &signer,
        )
        .into();
        if matches!(mode, Mode::Relay | Mode::Fallback) {
            offer.relay_server = endpoint.to_string();
        }
        let unavailable = TcpListener::bind("127.0.0.1:0").await.unwrap();
        let closed = unavailable.local_addr().unwrap();
        drop(unavailable);
        offer.socket_addr = AddrMangle::encode(if mode == Mode::Fallback {
            closed
        } else {
            endpoint
        })
        .into();
        if mode == Mode::OfferedRelay {
            let mut immediate = RelayResponse::new();
            immediate.uuid = "assigned-slot".into();
            immediate.relay_server = endpoint.to_string();
            immediate.set_pk(offer.pk);
            response.set_relay_response(immediate);
        } else {
            response.set_punch_hole_response(offer);
        }
        socket.send(&response).await.unwrap();
        drop(socket);
        if mode == Mode::WrongProof {
            assert!(
                tokio::time::timeout(Duration::from_millis(100), listener.accept())
                    .await
                    .is_err()
            );
            return;
        }
        let uuid = if matches!(mode, Mode::Relay | Mode::Fallback) {
            let mut control = accept(&rv).await;
            let bytes = control.next_timeout(2500).await.unwrap().unwrap();
            let msg = RendezvousMessage::parse_from_bytes(&bytes).unwrap();
            let req = msg.request_relay();
            assert!(req.secure && req.id == PEER && !req.uuid.is_empty() && req.token.is_empty());
            let mut accepted = RendezvousMessage::new();
            accepted.set_relay_response(RelayResponse::default());
            control.send(&accepted).await.unwrap();
            Some(req.uuid.clone())
        } else if mode == Mode::OfferedRelay {
            Some("assigned-slot".into())
        } else {
            None
        };
        let mut remote = accept(&listener).await;
        if let Some(uuid) = uuid {
            let bytes = remote.next_timeout(2500).await.unwrap().unwrap();
            let msg = RendezvousMessage::parse_from_bytes(&bytes).unwrap();
            let join = msg.request_relay();
            assert!(join.id == PEER && join.token.is_empty() && join.uuid == uuid);
        }
        if mode == Mode::BadPeer {
            remote.send(&pulse(7)).await.unwrap();
            assert_closed(&mut remote).await;
            return;
        }
        negotiate(&mut remote, &peer_signer).await;
        let mut challenge = PeerMessage::new();
        challenge.set_hash(Hash::new());
        remote.send(&challenge).await.unwrap();
        if mode == Mode::LoginOnly {
            assert_closed(&mut remote).await;
            return;
        }
        remote.send(&pulse(999)).await.unwrap();
        let reply = remote.next_timeout(1500).await.unwrap().unwrap();
        assert_eq!(PeerMessage::parse_from_bytes(&reply).unwrap(), pulse(999));
        if mode == Mode::Cancel {
            tx.send(()).unwrap();
        } else {
            remote
                .send(&pulse(if mode == Mode::NoSample { 0 } else { 41 }))
                .await
                .unwrap();
        }
        assert_closed(&mut remote).await;
    };

    let client = async {
        let input = serde_json::json!({
            "peer": data.peer, "server":data.server, "key":data.key,
            "relay_only":data.relay_only, "account_required":false
        });
        assert!(rust_peer_preflight_reserve(12));
        let worker = tokio::task::spawn_blocking(move || {
            let json = CString::new(input.to_string()).unwrap();
            execute(12, json.as_ptr())
        });
        if mode == Mode::Cancel {
            rx.await.unwrap();
            assert!(!rust_peer_preflight_reserve(13));
            rust_peer_preflight_cancel(12);
        }
        worker.await.unwrap()
    };
    let (result, ()) =
        tokio::time::timeout(Duration::from_secs(8), async { tokio::join!(client, host) })
            .await
            .expect("preflight stuck");
    assert!(ACTIVE.lock().unwrap().is_none());
    result
}

#[test]
fn queued_cancel_and_malformed_request_cannot_dial_or_preempt_another_job() {
    assert!(!rust_peer_preflight_reserve(0));
    assert!(rust_peer_preflight_reserve(60));
    rust_peer_preflight_cancel(60);
    assert!(rust_peer_preflight_reserve(61));
    assert_eq!(execute(60, std::ptr::null()).unwrap_err(), "cancelled");
    assert!(!rust_peer_preflight_reserve(62));
    let input = CString::new(r#"{"peer":"test","server":"","key":"","relay_only":false,"account_required":false,"password":"example"}"#).unwrap();
    assert_eq!(execute(61, input.as_ptr()).unwrap_err(), "invalid");
    assert!(rust_peer_preflight_reserve(62));
    rust_peer_preflight_cancel(0);
    assert_eq!(execute(62, std::ptr::null()).unwrap_err(), "cancelled");
}

#[test]
fn literal_targets_and_custom_servers_without_keys_are_never_probed() {
    for peer in [
        "",
        "a:b",
        "192.0.2.1",
        "001.000.1.1",
        "[::1]",
        "host:21118",
        "x@host",
        "a/b",
    ] {
        let mut t = target(String::new(), String::new());
        t.peer = peer.into();
        assert_eq!(t.validate(), Err("invalid"));
    }
    for key in ["", "invalid"] {
        assert_eq!(target("id.test".into(), key.into()).validate(), Err("key"));
    }
    let mut public = target(String::new(), String::new());
    public.validate().unwrap();
    assert_eq!(public.key, RS_PUB_KEY);
}

#[test]
fn verified_direct_and_relay_only_ever_echo_one_heartbeat() {
    let before = CONNECTION_DELAY_SAMPLE.load(Ordering::SeqCst);
    let session = SESSION_ID.load(Ordering::SeqCst);
    runtime().block_on(async {
        for mode in [Mode::Direct, Mode::Relay, Mode::OfferedRelay, Mode::Fallback] {
            let report = fixture(mode).await.unwrap();
            assert_eq!(report.route, if mode == Mode::Direct { 1 } else { 2 });
            assert_eq!(report.ms, 41);
        }
    });
    assert_eq!(before, CONNECTION_DELAY_SAMPLE.load(Ordering::SeqCst));
    assert_eq!(session, SESSION_ID.load(Ordering::SeqCst));
}

#[test]
fn bad_proof_no_sample_login_only_and_inflight_cancel_fail_closed() {
    runtime().block_on(async {
        for (mode, expected) in [
            (Mode::WrongProof, "identity"),
            (Mode::BadPeer, "identity"),
            (Mode::NoSample, "no_sample"),
            (Mode::Cancel, "cancelled"),
            (Mode::LoginOnly, "unsupported"),
        ] {
            assert_eq!(fixture(mode).await.unwrap_err(), expected);
        }
    });
}
