use super::*;
use hbb_common::{
    message_proto::{LoginRequest, MouseEvent, OptionMessage, SupportedDecoding},
    tokio::{self, io::DuplexStream},
};

const ID: &str = "451902713";
const GOOD_CODE: &str = "pairing-code-for-unit-test42";

#[test]
fn pairing_code_is_six_ascii_digits() {
    for _ in 0..32 {
        let code = PairingCode::generate();
        assert_eq!(code.for_local_display().len(), 6);
        assert!(code.for_local_display().bytes().all(|b| b.is_ascii_digit()));
    }
}

async fn fixture() -> (
    Framed<DuplexStream, BytesCodec>,
    sign::PublicKey,
    tokio::task::JoinHandle<ResultType<Pending<DuplexStream>>>,
) {
    let (client, host) = tokio::io::duplex(32 * 1024);
    let (pk, sk) = sign::gen_keypair();
    let task = tokio::spawn(async move {
        authenticate(
            host,
            ID,
            &sk,
            PairingCode(GOOD_CODE.to_owned()),
            &Progress::default(),
        )
        .await
    });
    (Framed::new(client, BytesCodec::new()), pk, task)
}

async fn begin(
    wire: Framed<DuplexStream, BytesCodec>,
    pk: &sign::PublicKey,
    version: Option<u32>,
) -> Channel<DuplexStream> {
    begin_id(wire, pk, version, ID).await
}

async fn begin_id(
    mut wire: Framed<DuplexStream, BytesCodec>,
    pk: &sign::PublicKey,
    version: Option<u32>,
    id: &str,
) -> Channel<DuplexStream> {
    let offer = Message::parse_from_bytes(&wire.next().await.unwrap().unwrap()).unwrap();
    let identity_bytes = sign::verify(&offer.signed_id().id, pk).unwrap();
    let identity = IdPk::parse_from_bytes(&identity_bytes).unwrap();
    assert_eq!(identity.id, id);
    assert!(matches!(
        identity.special_fields.unknown_fields().get(4),
        Some(UnknownValueRef::Varint(1))
    ));
    let (cpk, csk) = box_::gen_keypair();
    let hpk = box_::PublicKey(identity.pk.as_ref().try_into().unwrap());
    let root = secretbox::gen_key();
    let sealed = box_::seal(&root.0, &box_::Nonce([0; 24]), &hpk, &csk);
    let mut reply = PublicKey {
        asymmetric_value: Bytes::copy_from_slice(&cpk.0),
        symmetric_value: sealed.into(),
        ..Default::default()
    };
    if let Some(n) = version {
        reply
            .special_fields
            .mut_unknown_fields()
            .add_varint(3, n.into());
    }
    let mut msg = Message::new();
    msg.set_public_key(reply);
    wire.send(msg.write_to_bytes().unwrap().into())
        .await
        .unwrap();
    Channel {
        wire,
        send: Direction::new(&root, 1, &cpk.0, &hpk.0).unwrap(),
        recv: Direction::new(&root, 2, &cpk.0, &hpk.0).unwrap(),
    }
}

async fn request(
    mut client: Channel<DuplexStream>,
    edit: impl FnOnce(&mut LoginRequest),
) -> Channel<DuplexStream> {
    let challenge = client.read().await.unwrap().hash().clone();
    assert!(!challenge.salt.is_empty() && !challenge.challenge.is_empty());
    let mut login = LoginRequest {
        username: ID.to_owned(),
        password: Bytes::copy_from_slice(&proof(GOOD_CODE, &challenge)),
        option: MessageField::some(OptionMessage {
            supported_decoding: MessageField::some(SupportedDecoding {
                ability_h264: 1,
                ..Default::default()
            }),
            ..Default::default()
        }),
        ..Default::default()
    };
    edit(&mut login);
    let mut msg = Message::new();
    msg.set_login_request(login);
    client.send(msg, CONTROL_CAP).await.unwrap();
    client
}

#[tokio::test]
async fn fixed_id_requires_password_then_opt_in_then_local_capture_before_v2_enrollment() {
    use hbb_common::message_proto::Auth2FA;
    let server = || {
        fixed::Server::parse(
            "lan-test.example",
            &base64::encode([17; 32], base64::Variant::Original),
        )
        .unwrap()
    };
    let initial = fixed::profile(server(), 1, GOOD_CODE.as_bytes()).unwrap();
    let mut token = Bytes::new();
    // 2: local standby opt-in. 10: same valid token, ordinary foreground.
    for round in [0, 1, 2, 10, 3, 4, 7, 8, 9, 5, 6] {
        let account = fixed::Account::load(server(), false).unwrap().unwrap();
        let id = account.id().to_string();
        let sk = account.signing_key();
        let pk = sign::PublicKey(sk.0[32..].try_into().unwrap());
        let (client, host) = tokio::io::duplex(32 * 1024);
        let peer_id = id.clone();
        let progress = std::sync::Arc::new(Progress::default());
        let tracked = progress.clone();
        let task = tokio::spawn(async move {
            authenticate_host(
                host,
                &peer_id,
                &sk,
                PairingCode("123456".to_owned()),
                &tracked,
                Some(fixed::LoginProfile {
                    account,
                    controller: [192, 168, 1, 4].into(),
                    trusted_only: matches!(round, 2 | 5 | 7..=9),
                }),
            )
            .await
        });
        let wire = begin_id(Framed::new(client, BytesCodec::new()), &pk, Some(1), &id).await;
        let mut client = request(wire, |req| {
            req.username = id;
            req.my_id = "test-controller".into();
            req.trusted_device_v2_supported = round != 9;
            req.trusted_device_v2_token = match round {
                3 | 7 | 9 => Bytes::new(),
                4 | 8 => Bytes::from_static(&[0x5a; 32]),
                _ => token.clone(),
            };
            if round == 5 {
                req.password = Bytes::copy_from_slice(&[0; 32]);
            }
        })
        .await;
        if (7..=9).contains(&round) {
            assert_eq!(
                client.read().await.unwrap().login_response().error(),
                "Connection not allowed"
            );
            assert!(task.await.unwrap().is_err());
            assert_eq!(progress.get(), 65);
            assert_eq!(fixed::profile(server(), 0, b"").unwrap(), initial + 1);
            continue;
        }
        if round == 5 {
            assert_eq!(
                client.read().await.unwrap().login_response().error(),
                "Wrong Password"
            );
            assert!(task.await.unwrap().is_err());
            assert_eq!(progress.trust(), 0);
            assert_eq!(fixed::profile(server(), 2, b"").unwrap(), initial);
            continue;
        }
        if !matches!(round, 2 | 10) {
            let reply = client.read().await.unwrap();
            assert_eq!(reply.login_response().error(), "2FA Required");
            assert!(reply.login_response().trusted_device_v2_supported);
            let mut msg = Message::new();
            msg.set_auth_2fa(Auth2FA {
                code: if round == 6 { "654321" } else { "123456" }.into(),
                trust_this_device: round == 1,
                ..Default::default()
            });
            client.send(msg, CONTROL_CAP).await.unwrap();
        }
        let result = task.await.unwrap();
        let expected = match round {
            2 | 10 => TrustCheck::Verified,
            3 => TrustCheck::Missing,
            4 => TrustCheck::Mismatch,
            _ => TrustCheck::NotEnrolled,
        };
        assert_eq!(progress.trust(), expected as i32);
        if round == 6 {
            assert!(result.is_err());
            continue;
        }
        let pending = result.unwrap();
        assert_eq!(pending.trusted, matches!(round, 2 | 10));
        assert_eq!(pending.standby.is_some(), round == 2);
        assert_eq!(pending.enrollment.is_some(), round == 1);
        if round < 2 {
            assert_eq!(fixed::profile(server(), 0, b"").unwrap(), initial);
        }
        let mut view = pending.approve_primary_capture(1280, 852).await.unwrap();
        if round == 2 {
            assert!(view.until > Instant::now() + ATTENDED_SESSION);
            let lease = view.standby.as_mut().unwrap();
            assert_eq!(lease.until, view.until);
            lease.until = Instant::now();
            assert!(view.ensure_live().is_err());
        } else {
            assert!(view.standby.is_none());
            assert!(view.until <= Instant::now() + Duration::from_secs(600));
        }
        let reply = client.read().await.unwrap();
        let issued = &reply.login_response().trusted_device_v2_token;
        if round == 1 {
            assert_eq!(issued.len(), 32);
            token = issued.clone();
        } else {
            assert!(issued.is_empty());
        }
    }
}

#[tokio::test]
async fn approved_capture_only_sends_after_valid_first_access_unit() {
    let (wire, pk, host) = fixture().await;
    let mut client = request(begin(wire, &pk, Some(1)).await, |_| {}).await;
    let pending = host.await.unwrap().unwrap();
    assert!(timeout(Duration::from_millis(10), client.read())
        .await
        .is_err());
    let mut viewing = pending.approve_primary_capture(1280, 852).await.unwrap();
    let info = client
        .read()
        .await
        .unwrap()
        .login_response()
        .peer_info()
        .clone();
    assert_eq!(info.displays.len(), 1);
    assert_eq!(
        (info.displays[0].width, info.displays[0].height),
        (1280, 852)
    );
    assert!(info.encoding.h264);
    assert!(viewing
        .send_h264(vec![0, 0, 1, 0x65], true, 0)
        .await
        .is_err());
    // Tiny synthetic markers test the transport only; not decodable video.
    let first = vec![0, 0, 0, 1, 0x67, 1, 0, 0, 1, 0x68, 1, 0, 0, 1, 0x65, 1];
    viewing.send_h264(first.clone(), true, 0).await.unwrap();
    let frame = client.read().await.unwrap().video_frame().h264s().frames[0].clone();
    assert!(frame.key);
    assert_eq!(&frame.data[..], &first[..]);
}

#[tokio::test]
async fn explicit_deny_and_expired_approval_send_no_video() {
    let (wire, pk, host) = fixture().await;
    let mut client = request(begin(wire, &pk, Some(1)).await, |_| {}).await;
    host.await.unwrap().unwrap().deny().await.unwrap();
    assert!(!client
        .read()
        .await
        .unwrap()
        .login_response()
        .error()
        .is_empty());
    assert!(client.read().await.is_err());
    let (wire, pk, host) = fixture().await;
    let mut client = request(begin(wire, &pk, Some(1)).await, |_| {}).await;
    let mut pending = host.await.unwrap().unwrap();
    pending.until = Instant::now();
    assert!(pending.approve_primary_capture(1280, 852).await.is_err());
    assert!(client.read().await.is_err());
}

#[tokio::test]
async fn missing_outdated_and_unknown_versions_do_not_fall_back() {
    for version in [None, Some(0), Some(2)] {
        let (wire, pk, host) = fixture().await;
        let mut client = begin(wire, &pk, version).await;
        assert!(host.await.unwrap().is_err());
        assert!(client.read().await.is_err());
    }
}

#[tokio::test]
async fn plaintext_or_corrupt_packets_do_not_advance_handshake() {
    let (mut wire, _, host) = fixture().await;
    wire.next().await.unwrap().unwrap();
    wire.send(Bytes::from_static(b"\x3a\x00")).await.unwrap(); // plaintext LoginRequest
    assert!(host.await.unwrap().is_err());
    assert!(wire.next().await.is_none());

    let (wire, pk, host) = fixture().await;
    let mut client = begin(wire, &pk, Some(1)).await;
    assert!(client.read().await.unwrap().has_hash());
    client.wire.send(Bytes::from_static(b"\0")).await.unwrap();
    assert!(host.await.unwrap().is_err());
    assert!(client.wire.next().await.is_none());
}

#[tokio::test]
async fn wrong_code_id_and_opt_out_features_are_denied() {
    type Mutation = fn(&mut LoginRequest);
    let changes: [Mutation; 5] = [
        |r| r.password = Bytes::from_static(b"wrong code"),
        |r| r.username = "wrong-host".to_owned(),
        |r| r.trusted_device_v2_token = Bytes::from_static(b"not a bypass"),
        |r| r.set_terminal(Default::default()),
        |r| r.os_login = MessageField::some(Default::default()),
    ];
    for change in changes {
        let (wire, pk, host) = fixture().await;
        let mut client = request(begin(wire, &pk, Some(1)).await, change).await;
        assert!(host.await.unwrap().is_err());
        assert!(client.read().await.is_err());
    }
}

#[tokio::test]
async fn encrypted_input_cannot_replace_login() {
    let (wire, pk, host) = fixture().await;
    let mut client = begin(wire, &pk, Some(1)).await;
    assert!(client.read().await.unwrap().has_hash());
    let mut mouse = Message::new();
    mouse.set_mouse_event(MouseEvent {
        x: 18,
        y: 12,
        ..Default::default()
    });
    client.send(mouse, CONTROL_CAP).await.unwrap();
    assert!(host.await.unwrap().is_err());
}

#[tokio::test]
async fn official_empty_password_prompt_with_one_retry_and_h264_gate() {
    let (wire, pk, host) = fixture().await;
    let mut client = begin(wire, &pk, Some(1)).await;
    let challenge = client.read().await.unwrap().hash().clone();
    let mut login = LoginRequest {
        username: ID.to_owned(),
        ..Default::default()
    };
    let mut msg = Message::new();
    msg.set_login_request(login.clone());
    client.send(msg, CONTROL_CAP).await.unwrap();
    assert_eq!(
        client.read().await.unwrap().login_response().error(),
        "Empty Password"
    );
    login.password = Bytes::copy_from_slice(&proof(GOOD_CODE, &challenge));
    let mut msg = Message::new();
    msg.set_login_request(login);
    client.send(msg, CONTROL_CAP).await.unwrap();
    assert!(client
        .read()
        .await
        .unwrap()
        .login_response()
        .error()
        .contains("H.264"));
    assert!(host.await.unwrap().is_err());
}

#[tokio::test]
async fn revoking_local_capture_closes_the_session_and_rejects_queued_video() {
    let (wire, pk, host) = fixture().await;
    let mut client = request(begin(wire, &pk, Some(1)).await, |_| {}).await;
    let pending = host.await.unwrap().unwrap();
    let (video_tx, video_rx) = mpsc::channel(1);
    let (revoke, revocation) = oneshot::channel();
    let stream = tokio::spawn(pending.serve_primary_capture(1280, 852, video_rx, revocation));
    assert!(client
        .read()
        .await
        .unwrap()
        .login_response()
        .has_peer_info());
    for _ in 0..8 {
        assert!(
            !client
                .read()
                .await
                .unwrap()
                .misc()
                .permission_info()
                .enabled
        );
    }
    let mut ping = Message::new();
    ping.set_test_delay(hbb_common::message_proto::TestDelay {
        from_client: true,
        time: 11,
        ..Default::default()
    });
    client.send(ping, CONTROL_CAP).await.unwrap();
    assert_eq!(client.read().await.unwrap().test_delay().time, 11);

    let _ = revoke.send(());
    let _ = video_tx.try_send(AccessUnit {
        annex_b: vec![0, 0, 1, 0x67, 1, 0, 0, 1, 0x68, 1, 0, 0, 1, 0x65, 1],
        key: true,
        pts_ms: 1,
    });
    assert!(client.wire.next().await.is_none());
    stream.await.unwrap().unwrap();
}

#[tokio::test]
async fn revocation_before_grant_does_not_advertise_a_screen() {
    let (wire, pk, host) = fixture().await;
    let mut client = request(begin(wire, &pk, Some(1)).await, |_| {}).await;
    let pending = host.await.unwrap().unwrap();
    let (_video_tx, video_rx) = mpsc::channel(1);
    let (revoke, revocation) = oneshot::channel();
    drop(revoke);
    pending
        .serve_primary_capture(1280, 852, video_rx, revocation)
        .await
        .unwrap();
    assert!(client.wire.next().await.is_none());
}

#[test]
fn v1_vectors_bind_the_transcript_and_separate_directions() {
    let key = secretbox::Key([0x41; 32]);
    let a = Direction::new(&key, 1, &[0x12; 32], &[0x23; 32]).unwrap();
    let b = Direction::new(&key, 2, &[0x12; 32], &[0x23; 32]).unwrap();
    let swapped = Direction::new(&key, 1, &[0x23; 32], &[0x12; 32]).unwrap();
    assert!(a.key.0 != b.key.0 && a.key.0 != swapped.key.0);
    let to_hex = |bytes: &[u8]| bytes.iter().map(|b| format!("{b:02x}")).collect::<String>();
    assert_eq!(
        to_hex(&a.key.0),
        "536a64c6bd6fb14d167b96f2ee81ede775fd4d05c41d6fcdb9f0270bdf25317c"
    );
    assert_eq!(
        to_hex(&b.key.0),
        "159c89920949972e4a9fa295036d1d6acb1bc59f2c5d1fc7e10b86f91e205e92"
    );
}
