//! Loopback only. Exercise the same controller entry point as saved-ID connections.
use super::*;
use hbb_common::rendezvous_proto::RelayResponse;
use tokio::net::TcpListener;

#[derive(Clone, Copy, PartialEq, Debug)]
enum Registration {
    Updated,
    StillStale,
    Unsigned,
    Cancelled,
}

async fn accept(listener: &TcpListener) -> Stream {
    let (socket, addr) = tokio::time::timeout(PEER_REGISTRATION_WAIT + Duration::from_secs(5), listener.accept())
        .await.unwrap().unwrap();
    Stream::from(socket, addr)
}

async fn assert_closed(stream: &mut Stream) {
    let frame = tokio::time::timeout(Duration::from_secs(1), stream.next()).await.unwrap();
    assert!(!matches!(frame, Some(Ok(_))), "unexpected data on an unverified transport");
}

fn registration_round(case: Registration) {
    let (server_pk, server_sk) = sign::gen_keypair();
    let (old_pk, _) = sign::gen_keypair();
    let (new_pk, new_sk) = sign::gen_keypair();
    let (rv, relay) = runtime().block_on(signaling_test_listeners());
    let addr = std::ffi::CString::new(rv.local_addr().unwrap().to_string()).unwrap();
    let key = std::ffi::CString::new(base64::encode(&server_pk.0, Variant::Original)).unwrap();
    let fixture = runtime().spawn(async move {
        for round in 0..2 {
            let mut server = accept(&rv).await;
            let punch = server.next_timeout(2000).await.unwrap().unwrap();
            let request = RendezvousMessage::parse_from_bytes(&punch).unwrap();
            assert_eq!(request.punch_hole_request().id, "test-peer");
            assert!(request.punch_hole_request().force_relay);
            assert!(request.punch_hole_request().token.is_empty());
            let mut reply = RendezvousMessage::new();
            let mut slot = RelayResponse {
                uuid: format!("slot-{round}"), relay_server: relay.local_addr().unwrap().to_string(),
                ..Default::default()
            };
            let updated = round == 1 && case == Registration::Updated;
            if round == 0 || case != Registration::Unsigned {
                let registration = if updated { new_pk.0 } else { old_pk.0 };
                slot.set_pk(signed_identity("test-peer", registration, &server_sk).into());
            }
            reply.set_relay_response(slot);
            server.send(&reply).await.unwrap();
            drop(server);

            let mut remote = accept(&relay).await;
            let join = remote.next_timeout(2000).await.unwrap().unwrap();
            assert_eq!(RendezvousMessage::parse_from_bytes(&join).unwrap().request_relay().uuid,
                format!("slot-{round}"));
            if round == 1 && case == Registration::Unsigned {
                assert_closed(&mut remote).await;
                break;
            }
            let (ephemeral, _) = box_::gen_keypair();
            let mut offer = PeerMessage::new();
            offer.set_signed_id(SignedId {
                id: peer_kx_tests::relay_offer(&ephemeral, &new_sk).into(), ..Default::default()
            });
            remote.send(&offer).await.unwrap();
            if round == 0 {
                let hint = remote.next_timeout(1500).await.unwrap().unwrap();
                let mut expected = PeerMessage::new();
                expected.set_public_key(PublicKey::new());
                assert!(hint.as_ref() == expected.write_to_bytes().unwrap().as_slice());
                assert_closed(&mut remote).await;
                if case == Registration::Cancelled {
                    advance_session();
                    break;
                }
                tokio::time::sleep(Duration::from_millis(110)).await;
                assert_eq!(CONNECTION_ROUTE.load(Ordering::SeqCst), 0);
                assert!(!CONNECTION_ACTIVE.load(Ordering::SeqCst));
            } else if updated {
                let reply = remote.next_timeout(1500).await.unwrap().unwrap();
                let reply = PeerMessage::parse_from_bytes(&reply).unwrap();
                assert_eq!(reply.public_key().asymmetric_value.len(), 32);
                assert!(!reply.public_key().symmetric_value.is_empty());
                // Keep the verified socket alive until the controller is installed.
                return Some(remote);
            } else {
                assert_closed(&mut remote).await;
            }
        }
        assert!(tokio::time::timeout(Duration::from_millis(180), rv.accept()).await.is_err());
        None
    });
    let null = std::ptr::null();
    let code = rust_connect(c"test-peer".as_ptr(), c"fixture-password".as_ptr(), addr.as_ptr(), null,
        key.as_ptr(), null, null, 1, INSECURE_NONE, 0, 0, 0, null, 0);
    let remote = runtime().block_on(fixture).unwrap();
    assert_eq!(code, match case {
        Registration::Updated => 0,
        Registration::Cancelled => -19,
        _ => PEER_IDENTITY_UNVERIFIED,
    }, "{case:?}");
    assert_eq!(PEER_E2EE.load(Ordering::SeqCst), case == Registration::Updated);
    assert_eq!(CONNECTION_ACTIVE.load(Ordering::SeqCst), case == Registration::Updated);
    rust_disconnect();
    drop(remote);
}

#[test]
fn registration_hint_restarts_only_once_with_fresh_signaling() {
    for case in [Registration::Updated, Registration::StillStale, Registration::Unsigned,
        Registration::Cancelled] {
        registration_round(case);
    }
}

#[test]
fn registration_hint_ignores_untrusted_bindings_malformed_identity_and_downgrade() {
    runtime().block_on(async {
        let (server_pk, server_sk) = sign::gen_keypair();
        let (peer_pk, peer_sk) = sign::gen_keypair();
        let (_, other_sk) = sign::gen_keypair();
        let key = base64::encode(&server_pk.0, Variant::Original);
        let binding = signed_identity("test-peer", peer_pk.0, &server_sk);
        let stale_offer = signed_identity("test-peer", peer_pk.0, &other_sk);
        let mut invalid_binding = binding.clone();
        invalid_binding[0] ^= 1;
        let cases = [
            (invalid_binding, stale_offer.clone(), INSECURE_NONE, -24),
            (signed_identity("other", peer_pk.0, &server_sk), stale_offer.clone(), INSECURE_NONE, -24),
            (vec![], stale_offer.clone(), INSECURE_NONE, -34),
            (binding.clone(), signed_identity("other", peer_pk.0, &peer_sk), INSECURE_NONE, -16),
            (binding.clone(), signed_identity("other", peer_pk.0, &other_sk), INSECURE_NONE, -16),
            (binding.clone(), vec![1, 2], INSECURE_NONE, -16),
            (binding.clone(), sign::sign(&[0xff], &peer_sk), INSECURE_NONE, -16),
            (binding.clone(), sign::sign(&[0xff], &other_sk), INSECURE_NONE, -16),
            (binding.clone(), stale_offer.clone(), INSECURE_SERVER_KEY, -16),
            (binding, stale_offer, INSECURE_MISSING_SIGNATURE, -16),
        ];
        for (proof, offer, insecure_reason, expected) in cases {
            let (client, mut remote) = stream_pair().await;
            let mut packet = PeerMessage::new();
            packet.set_signed_id(SignedId { id: offer.into(), ..Default::default() });
            remote.send(&packet).await.unwrap();
            let selected = ConnectedTransport { stream: client, kcp: None, label: "TCP",
                route: 1, transport: TRANSPORT_TCP };
            let context = PeerSecurityRecoveryContext {
                peer: "test-peer", signed_id_pk: &proof, key: &key, relay_server: "",
                rendezvous_server: "", token: "", require_tls: false, insecure_reason,
                session_id: 1, current_session: &AtomicU64::new(1),
                attempt_route: &AtomicI32::new(0), attempt_transport: &AtomicI32::new(0),
            };
            assert_eq!(secure_transport_with_recovery(selected, &context, true).await.err(), Some(expected));
            assert_closed(&mut remote).await;
        }
    });
}
