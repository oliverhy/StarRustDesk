use super::*;
use hbb_common::{bytes::BytesMut, protobuf::UnknownValueRef, tcp::Encrypt};

#[test]
fn peer_kx_dtls_binds_the_signed_channel_only() {
    let mut id = offer([2; 32], Some(1));
    let fp = "sha-256 A1:22:55";
    assert!(peer_kx::verify_dtls(&id, Some(fp)).is_err());
    id.special_fields
        .mut_unknown_fields()
        .add_length_delimited(3, fp.as_bytes().to_vec());
    assert!(peer_kx::verify_dtls(&id, Some(fp)).is_ok());
    assert!(peer_kx::verify_dtls(&id, None).is_err());
    assert!(peer_kx::verify_dtls(&id, Some("sha-256 A1:22:54")).is_err());
    let prepared = peer_kx::Negotiation::default().prepare(&id, true).unwrap();
    assert!(prepared.cipher.is_none());
    assert_eq!(prepared.mode, "dtls");
    assert!(prepared
        .response
        .special_fields
        .unknown_fields()
        .iter()
        .next()
        .is_none());
    id.special_fields
        .mut_unknown_fields()
        .add_length_delimited(3, fp.as_bytes().to_vec());
    assert!(peer_kx::verify_dtls(&id, Some(fp)).is_err());
}

fn key(hex: &str) -> secretbox::Key {
    secretbox::Key(std::array::from_fn(|i| {
        u8::from_str_radix(&hex[2 * i..2 * i + 2], 16).unwrap()
    }))
}

fn nonce(index: u64) -> secretbox::Nonce {
    let mut value = [0; 24];
    value[..8].copy_from_slice(&index.to_le_bytes());
    secretbox::Nonce(value)
}

#[test]
fn peer_kx_known_answers_match_rustdesk_and_the_pc_host() {
    // Fixed public test vectors, independently checked in hbb_common tcp
    // and the PC host. No generated session values are printed on failure.
    for (root, a, b, offer, tx, rx) in [
        (
            0x11,
            0x22,
            0x33,
            1,
            "c189ec6e1935c0751cfc85a0f075405cae507d7925bb19687caf56cbb54e0ecf",
            "8a62648e9195cb10ea900c0a24d2a166c1e982347a2dc6833c3e756bf5715d36",
        ),
        (
            0x11,
            0x22,
            0x33,
            3,
            "25b0778ae600f9731c7fa457d1cc5d40071b0aa3d34c90b53e1d5344b0e7123a",
            "5bbde0ac6a708d4cd1ff807125d79cb6030bde62f7a66b6cc1a79e31bd657756",
        ),
        (
            0x41,
            0x12,
            0x23,
            1,
            "536a64c6bd6fb14d167b96f2ee81ede775fd4d05c41d6fcdb9f0270bdf25317c",
            "159c89920949972e4a9fa295036d1d6acb1bc59f2c5d1fc7e10b86f91e205e92",
        ),
    ] {
        let mut cipher =
            Encrypt::initiator_v1(secretbox::Key([root; 32]), &[a; 32], &[b; 32], offer).unwrap();
        for i in 1..=3 {
            let sent = cipher.enc(b"test frame").unwrap();
            assert!(sent == secretbox::seal(b"test frame", &nonce(i), &key(tx)));
            let inbound = secretbox::seal(b"test frame", &nonce(i), &key(rx));
            let mut data = BytesMut::from(inbound.as_slice());
            cipher.dec(&mut data).unwrap();
            assert_eq!(&data[..], b"test frame");
        }
    }
    let mut old = Encrypt::new(secretbox::Key([0x11; 32]));
    let first = old.enc(b"hello").unwrap();
    assert_eq!(
        first.iter().map(|b| format!("{b:02x}")).collect::<String>(),
        "3b768f827fdcc4af555b9e42533be6611e2c333481"
    );
}

#[test]
fn peer_kx_v1_never_retries_decryption_as_legacy_or_accepts_a_replay() {
    let root = secretbox::Key([0x41; 32]);
    let init = || Encrypt::initiator_v1(root.clone(), &[0x12; 32], &[0x23; 32], 1).unwrap();
    let rx = key("159c89920949972e4a9fa295036d1d6acb1bc59f2c5d1fc7e10b86f91e205e92");
    let inbound = secretbox::seal(b"local", &nonce(1), &rx);
    let mut receiver = init();
    receiver
        .dec(&mut BytesMut::from(inbound.as_slice()))
        .unwrap();
    assert!(receiver
        .dec(&mut BytesMut::from(inbound.as_slice()))
        .is_err());
    let mut altered = inbound;
    altered[0] ^= 1;
    for invalid in [
        vec![1],
        altered,
        secretbox::seal(b"local", &nonce(1), &root),
        init().enc(b"local").unwrap(),
    ] {
        assert!(init().dec(&mut BytesMut::from(invalid.as_slice())).is_err());
    }
    assert!(Encrypt::initiator_v1(root.clone(), &[1; 31], &[2; 32], 1).is_err());
    assert!(Encrypt::initiator_v1(root, &[1; 32], &[2; 32], 0).is_err());
}

fn offer(pk: [u8; 32], version: Option<u64>) -> IdPk {
    let mut identity = IdPk {
        id: "test-peer".into(),
        pk: pk.to_vec().into(),
        ..Default::default()
    };
    if let Some(n) = version {
        identity
            .special_fields
            .mut_unknown_fields()
            .add_varint(4, n);
    }
    identity
}

fn sign_offer(identity: &IdPk, secret: &sign::SecretKey) -> PeerMessage {
    let mut msg = PeerMessage::new();
    msg.set_signed_id(SignedId {
        id: sign::sign(&identity.write_to_bytes().unwrap(), secret).into(),
        ..Default::default()
    });
    msg
}

// Independent responder-side oracle. It never uses the controller's negotiated cipher.
fn direction(
    root: &secretbox::Key,
    label: u8,
    advertised: u32,
    client: &[u8],
    host: &[u8],
) -> secretbox::Key {
    use blake2::digest::{consts::U32, KeyInit, Mac};
    if advertised == 0 {
        return root.clone();
    }
    let mut hash = <blake2::Blake2bMac<U32> as KeyInit>::new_from_slice(&root.0).unwrap();
    let parts: &[&[u8]] = &[
        b"rdkx-spl",
        &[label],
        &advertised.to_le_bytes(),
        &1u32.to_le_bytes(),
        client,
        host,
    ];
    for part in parts {
        hash.update(part);
    }
    secretbox::Key(hash.finalize().into_bytes().into())
}

fn reply_keys(
    bytes: &[u8],
    host: &box_::PublicKey,
    secret: &box_::SecretKey,
    advertised: u32,
) -> (secretbox::Key, secretbox::Key) {
    let message = PeerMessage::parse_from_bytes(bytes).unwrap();
    assert!(message.has_public_key());
    let key = message.public_key();
    let mut extensions = key.special_fields.unknown_fields().iter();
    if advertised != 0 {
        assert!(matches!(
            extensions.next(),
            Some((3, UnknownValueRef::Varint(1)))
        ));
    }
    assert!(extensions.next().is_none());
    let root = Encrypt::decode(&key.symmetric_value, &key.asymmetric_value, secret).unwrap();
    let derive = |label| direction(&root, label, advertised, &key.asymmetric_value, &host.0);
    (derive(1), derive(2))
}

#[test]
fn peer_kx_tcp_login_accepts_legacy_and_negotiates_only_the_signed_offer() {
    runtime().block_on(async {
        for version in [None, Some(0), Some(1), Some(3)] {
            let (rs, authority) = sign::gen_keypair();
            let (peer, signer) = sign::gen_keypair();
            let encoded = base64::encode(&rs.0, Variant::Original);
            // Only the peer, not a field in the ID server's proof, selects the version.
            let signed = sign::sign(
                &offer(peer.0, Some(1)).write_to_bytes().unwrap(),
                &authority,
            );
            let (mut client, mut host) = stream_pair().await;
            let (pk, sk) = box_::gen_keypair();
            host.send(&sign_offer(&offer(pk.0, version), &signer))
                .await
                .unwrap();
            assert!(secure_peer_connection(
                "test-peer",
                &signed,
                &encoded,
                &mut client,
                INSECURE_NONE
            )
            .await
            .unwrap());
            let bytes = host.next_timeout(2000).await.unwrap().unwrap();
            let (tx, rx) = reply_keys(&bytes, &pk, &sk, version.unwrap_or(0) as u32);
            assert_eq!(tx.0 != rx.0, version.unwrap_or(0) > 0);
            let mut hello = PeerMessage::new();
            hello.set_hash(Hash {
                salt: "unit-test".into(),
                challenge: "test".into(),
                ..Default::default()
            });
            let id = advance_session();
            let trust = Arc::new(Mutex::new(trusted_device::Session::unavailable(id, false)));
            let previous = std::mem::replace(
                &mut *CURRENT_PEER_ID.lock().unwrap(),
                "test-peer".to_string(),
            );
            let auth = build_peer_login(id, &trust, vec![42; 32]).unwrap();
            *CURRENT_PEER_ID.lock().unwrap() = previous;
            for n in 1..=2 {
                host.send_raw(secretbox::seal(
                    &hello.write_to_bytes().unwrap(),
                    &nonce(n),
                    &rx,
                ))
                .await
                .unwrap();
                let frame = client.next_timeout(2000).await.unwrap().unwrap();
                assert!(PeerMessage::parse_from_bytes(&frame).unwrap().has_hash());
                client.send(&auth).await.unwrap();
                let frame = host.next_timeout(2000).await.unwrap().unwrap();
                let login = PeerMessage::parse_from_bytes(
                    &secretbox::open(&frame, &nonce(n), &tx).unwrap(),
                )
                .unwrap();
                assert!(login.has_login_request());
                assert!(login.login_request().os_login.is_none());
                assert_eq!(login.login_request().username, "test-peer");
                assert_eq!(login.login_request().password.len(), 32);
            }
        }
    });
}

#[test]
fn peer_kx_rejects_ambiguous_versions_bad_keys_and_retry_downgrades() {
    let (pk, _) = box_::gen_keypair();
    let mut state = peer_kx::Negotiation::default();
    let mut duplicate = offer(pk.0, Some(1));
    duplicate
        .special_fields
        .mut_unknown_fields()
        .add_varint(4, 0);
    let mut wrong = offer(pk.0, None);
    wrong.special_fields.mut_unknown_fields().add_fixed32(4, 1);
    for bad in [
        duplicate,
        wrong,
        offer(pk.0, Some(1u64 << 32)),
        offer([0; 32], Some(1)),
        offer([0; 32], None),
    ] {
        assert!(peer_kx::Negotiation::default()
            .prepare(&bad, false)
            .is_err());
    }
    let good = offer(pk.0, Some(1));
    assert!(state.prepare(&good, false).is_ok());
    for downgrade in [None, Some(0)] {
        assert!(state.prepare(&offer(pk.0, downgrade), false).is_err());
    }
    assert!(state.prepare(&good, true).is_err());
    assert!(state.prepare(&good, false).is_ok());
    assert!(peer_kx::Negotiation::default()
        .prepare(&offer(pk.0, None), false)
        .is_ok());
}

#[test]
fn peer_kx_rejects_invalid_offers_before_writing_anything() {
    runtime().block_on(async {
        let (server, authority) = sign::gen_keypair();
        let (peer, signer) = sign::gen_keypair();
        let (pk, _) = box_::gen_keypair();
        let encoded = base64::encode(&server.0, Variant::Original);
        let proof = signed_identity("test-peer", peer.0, &authority);
        for n in 0..4 {
            let (mut client, mut host) = stream_pair().await;
            let mut id = offer(pk.0, Some(1));
            match n {
                0 => id.special_fields.mut_unknown_fields().add_varint(4, 1),
                1 => id.pk = vec![0; 32].into(),
                2 => id.id = "different-peer".into(),
                _ => (),
            }
            let msg = sign_offer(&id, if n == 3 { &authority } else { &signer });
            host.send(&msg).await.unwrap();
            let error =
                secure_peer_connection("test-peer", &proof, &encoded, &mut client, INSECURE_NONE)
                    .await
                    .unwrap_err();
            assert!(error
                .downcast_ref::<PeerHandshakeTransportError>()
                .is_none());
            assert!(!client.is_secured());
            drop(client);
            assert!(host.next_timeout(500).await.is_none());
        }
    });
}

#[test]
fn peer_kx_udp_punch_with_a_real_kcp_stream_carries_a_challenge_and_reply() {
    use hbb_common::{
        bytes_codec::BytesCodec,
        tcp::{DynTcpStream, FramedStream},
        tokio_util::codec::Framed,
    };
    runtime().block_on(async {
        let (server, authority) = sign::gen_keypair();
        let (peer, signer) = sign::gen_keypair();
        let encoded = base64::encode(&server.0, Variant::Original);
        let proof = signed_identity("test-peer", peer.0, &authority);
        let socket = UdpSocket::bind("127.0.0.1:0").await.unwrap();
        let udp = UdpSocket::bind("127.0.0.1:0").await.unwrap();
        udp.connect(socket.local_addr().unwrap()).await.unwrap();
        let host = async {
            let mut buf = [0u8; 1500];
            let (n, addr) = socket.recv_from(&mut buf).await.unwrap();
            let transaction = punch_transaction(&buf[..n], &PUNCH_PROBE).unwrap();
            socket.connect(addr).await.unwrap();
            socket.send(&punch_packet(&PUNCH_ACK, transaction)).await.unwrap();
            let mut ep = kcp_sys::endpoint::KcpEndpoint::new();
            ep.run().await;
            let input = ep.input_sender();
            let mut output = ep.output_receiver().unwrap();
            let pump = async {
                loop {
                    tokio::select! {
                        packet = socket.recv(&mut buf) => {
                            let count = packet.unwrap();
                            if count >= std::mem::size_of::<kcp_sys::packet_def::KcpPacketHeader>() {
                                input.send(BytesMut::from(&buf[..count]).into()).await.unwrap();
                            }
                        }
                        Some(packet) = output.recv() => {
                            socket.send(&packet.inner()).await.unwrap();
                        }
                    }
                }
            };
            let session = async {
                let id = ep.accept().await.unwrap();
                let wire = kcp_sys::stream::KcpStream::new(&ep, id).unwrap();
                let mut channel = Stream::Tcp(FramedStream(
                    Framed::new(DynTcpStream(Box::new(wire)), BytesCodec::new()), addr, None, 0,
                ));
                let (pk, sk) = box_::gen_keypair();
                channel.send(&sign_offer(&offer(pk.0, Some(1)), &signer)).await.unwrap();
                let frame = channel.next_timeout(2000).await.unwrap().unwrap();
                let (tx, rx) = reply_keys(&frame, &pk, &sk, 1);
                let mut hello = PeerMessage::new();
                hello.set_hash(Hash { salt: "local".into(), challenge: "test".into(), ..Default::default() });
                channel.send_raw(secretbox::seal(&hello.write_to_bytes().unwrap(), &nonce(1), &rx)).await.unwrap();
                let reply = channel.next_timeout(2000).await.unwrap().unwrap();
                let opened = secretbox::open(&reply, &nonce(1), &tx).unwrap();
                assert!(PeerMessage::parse_from_bytes(&opened).unwrap().has_login_request());
            };
            tokio::select! { _ = pump => panic!("KCP stopped"), _ = session => () }
        };
        let client = async {
            let mut selected = connect_direct_transports(None, "127.0.0.1:0".parse().unwrap(),
                2000, Some(Arc::new(udp)), None, None, 1, GameTransportPolicy::UdpPreferred).await.unwrap();
            assert_eq!(selected.transport, TRANSPORT_UDP_KCP);
            assert_eq!(selected.route, 1);
            let stream = &mut selected.stream;
            assert!(secure_peer_connection_with_timeout("test-peer", &proof, &encoded, stream, INSECURE_NONE, 2000).await.unwrap());
            let frame = stream.next_timeout(2000).await.unwrap().unwrap();
            assert!(PeerMessage::parse_from_bytes(&frame).unwrap().has_hash());
            let mut login = PeerMessage::new();
            login.set_login_request(LoginRequest { username: "test-peer".into(), ..Default::default() });
            stream.send(&login).await.unwrap();
            selected
        };
        // Keep the KCP guard alive while the final write drains to the peer.
        let _guard = tokio::time::timeout(Duration::from_secs(8), async {
            tokio::join!(host, client)
        }).await.unwrap();
    });
}

pub(super) fn relay_offer(pk: &box_::PublicKey, signer: &sign::SecretKey) -> Vec<u8> {
    sign_offer(&offer(pk.0, Some(1)), signer)
        .signed_id()
        .id
        .to_vec()
}

pub(super) async fn relay_challenge(
    stream: &mut Stream,
    bytes: &[u8],
    pk: &box_::PublicKey,
    sk: &box_::SecretKey,
) {
    let (tx, rx) = reply_keys(bytes, pk, sk, 1);
    stream
        .send_raw(secretbox::seal(b"relay challenge", &nonce(1), &rx))
        .await
        .unwrap();
    let frame = stream.next_timeout(2000).await.unwrap().unwrap();
    assert!(secretbox::open(&frame, &nonce(1), &tx).unwrap() == b"relay proof");
}

#[test]
fn peer_kx_websocket_requires_binary_authenticated_frames() {
    use hbb_common::futures::{SinkExt, StreamExt};
    use tokio_tungstenite::tungstenite::Message as Ws;
    runtime().block_on(async {
        let listener = tokio::net::TcpListener::bind("127.0.0.1:0").await.unwrap();
        let addr = listener.local_addr().unwrap();
        let (server, authority) = sign::gen_keypair();
        let (peer, signer) = sign::gen_keypair();
        let encoded = base64::encode(&server.0, Variant::Original);
        let proof = signed_identity("test-peer", peer.0, &authority);
        let remote = tokio::spawn(async move {
            let (stream, _) = listener.accept().await.unwrap();
            let mut ws = tokio_tungstenite::accept_async(stream).await.unwrap();
            let (pk, sk) = box_::gen_keypair();
            let msg = sign_offer(&offer(pk.0, Some(1)), &signer);
            ws.send(Ws::binary(msg.write_to_bytes().unwrap()))
                .await
                .unwrap();
            let reply = ws.next().await.unwrap().unwrap().into_data();
            let (tx, rx) = reply_keys(&reply, &pk, &sk, 1);
            let bytes = ws.next().await.unwrap().unwrap().into_data();
            assert!(secretbox::open(&bytes, &nonce(1), &tx).unwrap() == b"request");
            ws.send(Ws::binary(secretbox::seal(b"response", &nonce(1), &rx)))
                .await
                .unwrap();
            ws.send(Ws::text("not a ciphertext")).await.unwrap();
        });
        let mut client =
            Stream::connect_websocket(format!("ws://{addr}/ws/relay"), None, None, 2000)
                .await
                .unwrap();
        assert!(secure_peer_connection_with_timeout(
            "test-peer",
            &proof,
            &encoded,
            &mut client,
            INSECURE_NONE,
            2000
        )
        .await
        .unwrap());
        client.send_raw(b"request".to_vec()).await.unwrap();
        assert!(&client.next_timeout(2000).await.unwrap().unwrap()[..] == b"response");
        assert!(client.next_timeout(2000).await.unwrap().is_err());
        tokio::time::timeout(Duration::from_secs(3), remote)
            .await
            .unwrap()
            .unwrap();
    });
}
