use super::*;
use hbb_common::{
    message_proto::{LoginRequest, MouseEvent, OptionMessage, SupportedDecoding},
    tokio::{self, io::DuplexStream},
};

const ID: &str = "451902713";
pub(super) const GOOD_CODE: &str = "pairing-code-for-unit-test42";

// Real loopback sockets and the normal authenticated session pump. The payloads
// are framing markers, not screen content or decoder/throughput measurements.
pub(crate) async fn socket_session<S: TcpStreamTrait>(
    host: crate::routes::Link, peer: S, duration: Duration, route: &str,
) {
    let (pk, sk) = sign::gen_keypair();
    let (frames, video) = mpsc::channel(2);
    let (stop, stopped) = oneshot::channel();
    let status = std::sync::Arc::new(Progress::default());
    status.route.store(match route {
        "relay" => routes::RELAY, "udp-kcp" => routes::UDP, "tcp" => routes::TCP,
        _ => panic!("unknown socket fixture"),
    }, Ordering::Release);
    let progress = status.clone();
    let server = tokio::spawn(async move {
        let mut pending = authenticate(host, ID, &sk, PairingCode(GOOD_CODE.into()), &progress).await.unwrap();
        pending.duration = None;
        let pad = input_pad::InputPad::default();
        pending.serve_counted(1280, 852, video, stopped, Some(&progress), Some(&pad), None).await.unwrap();
    });
    let wire = Framed::new(peer, BytesCodec::new());
    let mut client = request(begin_id(wire, &pk, Some(1), ID).await, |_| {}).await;
    assert!(client.read().await.unwrap().login_response().has_peer_info());
    let start = Instant::now();
    let mut pulses = 0;
    let mut sent = 0;
    let mut received = 0;
    let mut ticks = interval(Duration::from_millis(50));
    ticks.set_missed_tick_behavior(MissedTickBehavior::Skip);
    while start.elapsed() < duration || received < sent {
        select! {
            _ = ticks.tick(), if start.elapsed() < duration && sent - received < 2 => {
                frames.send(AccessUnit {
                    annex_b: vec![0, 0, 1, 0x67, 1, 0, 0, 1, 0x68, 1, 0, 0, 1, 0x65, 1],
                    key: true, pts_ms: sent * 50,
                }).await.unwrap();
                sent += 1;
            }
            result = client.read() => {
                let msg = result.unwrap();
                if msg.has_test_delay() {
                    client.send(msg, CONTROL_CAP).await.unwrap();
                    pulses += 1;
                } else if msg.has_video_frame() {
                    assert_eq!(msg.video_frame().h264s().frames[0].pts, received * 50);
                    received += 1;
                }
            }
        }
    }
    stop.send(()).unwrap();
    server.await.unwrap();
    assert!(received > 0 && received == sent && pulses > 0);
    assert_eq!(status.delivery.sent.load(Ordering::Relaxed), received as u64);
    assert_eq!(status.delivery.failure.load(Ordering::Relaxed), 0);
    if route == "relay" {
        assert!(status.delivery.replies.load(Ordering::Relaxed) >= 1);
    }
    eprintln!("loopback route={route} elapsed_ms={} frames={received} pulses={pulses}", start.elapsed().as_millis());
}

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

pub(super) async fn begin_id<S: TcpStreamTrait>(
    mut wire: Framed<S, BytesCodec>,
    pk: &sign::PublicKey,
    version: Option<u32>,
    id: &str,
) -> Channel<S> {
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

pub(super) async fn request<S: TcpStreamTrait>(
    mut client: Channel<S>,
    edit: impl FnOnce(&mut LoginRequest),
) -> Channel<S> {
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
async fn foreground_modes_preserve_legacy_security_and_do_not_change_unattended_login() {
    let server = || fixed::Server::parse("choices.example",
        &base64::encode([81; 32], base64::Variant::Original)).unwrap();
    let id = fixed::profile(server(), 6, b"").unwrap();
    for (mode, empty, approve, expected) in [
        (60, false, false, Some(Admission::Confirm)),
        (61, false, false, Some(Admission::Password)),
        (62, true, false, Some(Admission::Click)),
        (62, false, false, Some(Admission::Click)),
        (63, true, true, Some(Admission::AcceptedClick)),
        (63, true, false, None),
        (63, false, false, Some(Admission::Password)),
    ] {
        assert_eq!(fixed::profile(server(), mode, b"").unwrap(), id);
        let account = fixed::Account::load(server(), false).unwrap().unwrap();
        let host_id = account.id().to_owned();
        let secret = account.signing_key();
        let pk = sign::PublicKey(secret.0[32..].try_into().unwrap());
        let (client, host) = tokio::io::duplex(32 * 1024);
        let progress = std::sync::Arc::new(Progress::default());
        progress.automatic.store(true, Ordering::SeqCst);
        let peer = progress.clone();
        let target = host_id.clone();
        let task = tokio::spawn(async move {
            authenticate_host(host, &target, &secret, PairingCode("123456".into()), &peer,
                Some(fixed::LoginProfile { account, controller: [192,168,1,4].into(), trusted_only: false,
                    temporary: Some(PairingCode(GOOD_CODE.into())) })).await
        });
        let wire = begin_id(Framed::new(client, BytesCodec::new()), &pk, Some(1), &host_id).await;
        let mut cl = request(wire, |r| {
            r.username = host_id.clone();
            r.my_id = "125555555".into();
            if empty { r.password.clear(); }
        }).await;
        if empty && mode == 63 {
            assert_eq!(cl.read().await.unwrap().login_response().error(), "Empty Password");
            assert!(progress.manual_offer.load(Ordering::Acquire));
            if approve {
                progress.accepted.notify_one();
            } else {
                let mut m = Message::new();
                m.set_login_request(LoginRequest { username:host_id, my_id:"125555555".into(),
                    password:vec![1;32].into(), ..Default::default() });
                cl.send(m, CONTROL_CAP).await.unwrap();
            }
        }
        let result = timeout(Duration::from_secs(2), task).await.unwrap().unwrap();
        assert!(!progress.manual_offer.load(Ordering::SeqCst));
        assert_eq!(result.as_ref().ok().map(|p| p.admission), expected);
        if let Ok(p) = result {
            assert!(p.duration.is_none() && p.enrollment.is_none() && !p.trusted && p.standby.is_none());
            if mode == 62 || approve {
                assert_eq!(cl.read().await.unwrap().login_response().error(), "No Password Access");
            }
            // Approval here has not granted a capture or sent any media.
            assert!(timeout(Duration::from_millis(5), cl.read()).await.is_err());
        } else {
            assert_eq!(progress.get(), 22);
        }
    }
}

#[tokio::test]
async fn encrypted_media_negotiation_requires_separate_permissions_and_respects_peer_mute() {
    use hbb_common::message_proto::{option_message::BoolOption, Clipboard, MultiClipboards};
    use std::sync::Arc;
    let (wire, pk, task) = fixture().await;
    let mut client = request(begin(wire, &pk, Some(1)).await, |_| {}).await;
    let pending = task.await.unwrap().unwrap();
    let (_tx, video) = mpsc::channel(1);
    let (revoke, stop) = oneshot::channel();
    let pad = Arc::new(input_pad::InputPad::default());
    let c = Arc::new(media::Channels::default());
    c.grant(media::TEXT | media::AUDIO);
    let (input, channels) = (pad.clone(), c.clone());
    let stream = tokio::spawn(async move {
        pending.serve_counted(1280, 852, video, stop, None, Some(&input), Some(&channels)).await
    });
    async fn next(cl: &mut Channel<DuplexStream>) -> Message {
        loop {
            let m = timeout(Duration::from_secs(2),cl.read()).await.unwrap().unwrap();
            if m.has_test_delay() && !m.test_delay().from_client {
                cl.send(m,CONTROL_CAP).await.unwrap();
            } else { return m; }
        }
    }
    let accepted = next(&mut client).await;
    assert!(accepted.login_response().has_peer_info());
    assert_eq!(accepted.login_response().peer_info().version, HOST_VERSION);
    for _ in 0..8 {
        assert!(!next(&mut client).await.misc().permission_info().enabled);
    }
    let m = next(&mut client).await;
    assert!(m.misc().permission_info().enabled);
    assert_eq!(m.misc().permission_info().permission.enum_value(),Ok(Permission::Audio));
    assert_eq!(next(&mut client).await.misc().audio_format().sample_rate,48000);
    assert!(!c.copy(b"no keyboard"));
    c.audio(c.audio_generation(), &[0xf8,0xff,0xfe]);
    assert_eq!(next(&mut client).await.audio_frame().data.as_ref(),&[0xf8,0xff,0xfe]);
    assert!(pad.enable(input_pad::Rect {left:0,top:0,right:100,bottom:100},|| true));
    for permission in [Permission::Keyboard, Permission::Clipboard] {
        let m = next(&mut client).await;
        let p = m.misc().permission_info();
        assert!(p.enabled && p.permission.enum_value()==Ok(permission));
    }
    assert!(c.copy(b"local"));
    assert_eq!(next(&mut client).await.clipboard().content.as_ref(),b"local");
    let mut msg=Message::new();
    msg.set_multi_clipboards(MultiClipboards {clipboards:vec![
        Clipboard { content: Bytes::from_static(b"remote"), ..Default::default() }
    ], ..Default::default()});
    client.send(msg,CONTROL_CAP).await.unwrap();
    let mut ping=Message::new();
    ping.set_test_delay(TestDelay { from_client:true, time:101, ..Default::default() });
    client.send(ping,CONTROL_CAP).await.unwrap();
    assert!(next(&mut client).await.has_test_delay());
    assert_eq!(c.take().unwrap().as_slice(), b"remote");
    let mut misc=Misc::new();
    misc.set_option(OptionMessage { disable_clipboard:BoolOption::Yes.into(), disable_audio:BoolOption::Yes.into(), ..Default::default() });
    let mut msg=Message::new();
    msg.set_misc(misc);
    client.send(msg,CONTROL_CAP).await.unwrap();
    for permission in [Permission::Clipboard,Permission::Audio] {
        let m = next(&mut client).await;
        let p = m.misc().permission_info();
        assert!(!p.enabled && p.permission.enum_value()==Ok(permission));
    }
    assert_eq!(c.mask(),0);
    assert!(!c.copy(b"blocked"));
    revoke.send(()).unwrap();
    stream.await.unwrap().unwrap();
}

#[tokio::test]
async fn file_login_needs_separate_foreground_consent_never_offers_a_screen() {
    use hbb_common::message_proto::{FileTransfer, FileTransferReceiveRequest, FileEntry, FileType, FileAction};
    let server = || fixed::Server::parse("file.example", &base64::encode([79;32], base64::Variant::Original)).unwrap();
    fixed::profile(server(),6,b"").unwrap();
    let account = fixed::Account::load(server(),false).unwrap().unwrap();
    let id = account.id().to_owned();
    let secret = account.signing_key();
    let pk = sign::PublicKey(secret.0[32..].try_into().unwrap());
    let (client,host) = tokio::io::duplex(64*1024);
    let target = id.clone();
    let task = tokio::spawn(async move {
        let progress = Progress::default();
        progress.automatic.store(true,Ordering::SeqCst);
        authenticate_host(host, &target, &secret, PairingCode("123456".into()), &progress,
            Some(fixed::LoginProfile {account,controller:[192,168,1,4].into(), trusted_only:false,
                temporary:Some(PairingCode(GOOD_CODE.into()))})).await.unwrap()
    });
    let wire = begin_id(Framed::new(client,BytesCodec::new()), &pk, Some(1), &id).await;
    let mut cl = request(wire, |r| {
        r.username = id;
        r.my_id = "125555555".into();
        r.option = MessageField::none(); // RustDesk 1.5.5 file-transfer omits display/codec options.
        r.set_file_transfer(FileTransfer { dir: "/private/path".into(), show_hidden: true, ..Default::default() });
    }).await;
    let pending = task.await.unwrap();
    assert!(pending.files && pending.enrollment.is_none() && pending.standby.is_none() && !pending.view_only);
    assert!(timeout(Duration::from_millis(10),cl.read()).await.is_err());
    let root = std::env::temp_dir().join(format!("sesame-transport-{:032x}", OsRng.gen::<u128>()));
    std::fs::create_dir(&root).unwrap();
    let grant = exchange::Grant::new(&root, 1024, vec![]).unwrap();
    let stream = tokio::spawn(async move {
        pending.serve_files(grant, &exchange::Stats::default(), || true).await
    });
    let login = cl.read().await.unwrap();
    assert!(login.login_response().has_peer_info());
    assert!(login.login_response().peer_info().displays.is_empty());
    assert_eq!(login.login_response().peer_info().version, HOST_VERSION);
    assert!(hbb_common::fs::can_enable_overwrite_detection(hbb_common::get_version_number(HOST_VERSION)));
    let listing = cl.read().await.unwrap();
    assert_eq!(listing.file_response().dir().path, "/");
    assert!(listing.file_response().dir().entries.is_empty());
    let mut msg = Message::new();
    let mut action = FileAction::new();
    action.set_receive(FileTransferReceiveRequest {
        id: 4, path: "/x".into(), total_size: 4, files: vec![FileEntry {
            entry_type: FileType::File.into(), size:4, ..Default::default()
        }], ..Default::default()
    });
    msg.set_file_action(action);
    cl.send(msg, CONTROL_CAP).await.unwrap();
    let mut resp = hbb_common::message_proto::FileResponse::new();
    resp.set_digest(hbb_common::message_proto::FileTransferDigest { id:4, file_size:4, ..Default::default() });
    let mut msg = Message::new();
    msg.set_file_response(resp);
    cl.send(msg,CONTROL_CAP).await.unwrap();
    loop {
        let received = cl.read().await.unwrap();
        if received.has_test_delay() { cl.send(received,CONTROL_CAP).await.unwrap(); continue; }
        assert!(received.file_action().has_send_confirm());
        break;
    }
    let mut misc=Misc::new();
    misc.set_close_reason("test".to_owned());
    let mut msg = Message::new();
    msg.set_misc(misc);
    cl.send(msg,CONTROL_CAP).await.unwrap();
    timeout(Duration::from_secs(3),stream).await.unwrap().unwrap().unwrap();
    let inbox = root.join("pc-inbox");
    assert_eq!(std::fs::read_dir(&inbox).unwrap().count(),0);
    std::fs::remove_dir(inbox).unwrap();
    std::fs::remove_dir(root).unwrap();
}

#[tokio::test]
async fn invitation_password_is_attended_and_cannot_authorize_standby() {
    let server = || fixed::Server::parse("temporary.example",
        &base64::encode([91; 32], base64::Variant::Original)).unwrap();
    fixed::profile(server(), 6, b"").unwrap();
    for (trusted_only, opted_in) in [(false, false), (true, false), (false, true), (true, true)] {
        let mut token = Bytes::from_static(&[1; 32]);
        if opted_in {
            fixed::profile(server(), 1, b"different-key-123").unwrap();
            let value = fixed::Enrollment {
                account: fixed::Account::load(server(), false).unwrap().unwrap(),
                peer: "123456789".into(), ip: [192,168,1,4].into()
            }.issue().unwrap();
            token = Bytes::copy_from_slice(value.as_slice());
            fixed::profile(server(), 61, b"").unwrap();
            fixed::profile(server(), 83, b"").unwrap();
        }
        let account = fixed::Account::load(server(), false).unwrap().unwrap();
        let id = account.id().to_owned();
        let secret = account.signing_key();
        let key = sign::PublicKey(secret.0[32..].try_into().unwrap());
        let (client, host) = tokio::io::duplex(32 * 1024);
        let host_id = id.clone();
        let task = tokio::spawn(async move {
            let progress = Progress::default();
            progress.automatic.store(true, Ordering::SeqCst);
            authenticate_host(host, &host_id, &secret, PairingCode("123456".into()), &progress,
                Some(fixed::LoginProfile { account, controller: [192,168,1,4].into(), trusted_only,
                    temporary: Some(PairingCode(GOOD_CODE.into())) })).await
        });
        let wire = begin_id(Framed::new(client, BytesCodec::new()), &key, Some(1), &id).await;
        let _client = request(wire, |req| {
            req.username = id;
            req.my_id = "123456789".into();
            req.trusted_device_v2_supported = true;
            req.trusted_device_v2_token = token;
        }).await;
        let result = task.await.unwrap();
        if trusted_only { assert!(result.is_err()); }
        else {
            let pending = result.unwrap();
            assert_eq!(pending.admission, Admission::Confirm);
            assert!(!pending.trusted && pending.standby.is_none() && pending.enrollment.is_none());
        }
    }
}

#[test]
fn qualified_identity_is_bounded_and_never_uses_an_alias() {
    assert_eq!(fixed::display_peer("123456789"), 6790);
    assert_eq!(fixed::display_peer("123456789@lab.invalid:21116"), 26790);
    assert_eq!(fixed::display_peer("123456789@other.invalid"), 26790);
    assert_eq!(fixed::display_peer("alice@lab.invalid"), 20000);
    assert_eq!(fixed::display_peer("123456789@host/private"), 0);
    assert_eq!(fixed::display_peer("123459999@host"), 30000);
    for id in ["client-1", "A_2@lab.invalid", "123@192.168.1.3:21116"] {
        assert!(fixed::valid_trusted_peer(id));
    }
    for id in ["", "user@", "@host", "a@b@c", "a@host:0", "a@host:65536", "a@host:443?key=1",
        "a@host/path", "a@-host", "a@a..b", "a@a:1:1", "a@a b", "a@host\n", "a@."] {
        assert!(!fixed::valid_trusted_peer(id));
    }
    assert!(!fixed::valid_peer("client-1@lab.invalid"));
    assert!(!fixed::valid_trusted_peer(&format!("a@{}.invalid", "b".repeat(64))));
}

#[tokio::test]
async fn fixed_id_requires_password_then_opt_in_then_local_capture_before_v2_enrollment() {
    check_v2("test-controller", 17).await;
    check_v2("test-controller@lab.invalid:21116", 18).await;
}

async fn check_v2(controller: &str, key: u8) {
    use hbb_common::message_proto::Auth2FA;
    let server = || {
        fixed::Server::parse(
            "lan-test.example",
            &base64::encode([key; 32], base64::Variant::Original),
        )
        .unwrap()
    };
    let initial = fixed::profile(server(), 1, GOOD_CODE.as_bytes()).unwrap();
    let mut token = Bytes::new();
    // 10: trusted, not opted in. 14: same token, foreground opt-in.
    // 2: background opt-in. 3/4: even password-only mode needs local consent
    // for other controllers when the trusted exception is active.
    for round in [0, 1, 10, 14, 2, 3, 4, 7, 8, 9, 11, 12, 13, 5, 6] {
        if round == 14 {
            for action in [61, 71, 83] { fixed::profile(server(), action, b"").unwrap(); }
        }
        let account = fixed::Account::load(server(), false).unwrap().unwrap();
        let id = account.id().to_string();
        let sk = account.signing_key();
        let pk = sign::PublicKey(sk.0[32..].try_into().unwrap());
        let (client, host) = tokio::io::duplex(32 * 1024);
        let peer_id = id.clone();
        let progress = std::sync::Arc::new(Progress::default());
        progress.automatic.store(matches!(round, 3 | 4 | 10 | 14), Ordering::SeqCst);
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
                    temporary: None,
                    trusted_only: matches!(round, 2 | 5 | 7..=9 | 11..=13),
                }),
            )
            .await
        });
        let wire = begin_id(Framed::new(client, BytesCodec::new()), &pk, Some(1), &id).await;
        let mut client = request(wire, |req| {
            req.username = id;
            req.my_id = match round {
                11 => "test-controller@other.invalid:21116".into(),
                12 => "bad@name/host".into(),
                13 => if controller.contains('@') { "test-controller".into() }
                      else { "test-controller@lab.invalid:21116".into() },
                _ => controller.into(),
            };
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
        if matches!(round, 7..=9 | 11..=13) {
            assert_eq!(
                client.read().await.unwrap().login_response().error(),
                "Connection not allowed"
            );
            assert!(task.await.unwrap().is_err());
            assert_eq!(progress.get(), 65);
            assert_eq!(progress.trust(), match round {
                7 => TrustCheck::Missing,
                9 => TrustCheck::Unsupported,
                12 => TrustCheck::InvalidPeer,
                _ => TrustCheck::Mismatch,
            } as i32);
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
        if !matches!(round, 2 | 10 | 14) {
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
            2 | 10 | 14 => TrustCheck::Verified,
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
        assert_eq!(pending.trusted, matches!(round, 2 | 10 | 14));
        assert_eq!(pending.standby.is_some(), matches!(round, 2 | 14));
        assert_eq!(pending.admission, if matches!(round, 2 | 14) {
            Admission::TrustedControl
        } else { Admission::Confirm });
        assert_eq!(pending.enrollment.is_some(), round == 1);
        if round < 2 {
            assert_eq!(fixed::profile(server(), 0, b"").unwrap(), initial);
        }
        let mut view = pending.approve_primary_capture(1280, 852).await.unwrap();
        if round == 2 {
            assert!(view.until.unwrap() > Instant::now() + ATTENDED_SESSION);
            let lease = view.standby.as_mut().unwrap();
            assert_eq!(Some(lease.until), view.until);
            lease.until = Instant::now();
            assert!(view.ensure_live().is_err());
        } else if round == 14 {
            assert!(view.until.unwrap() < view.standby.unwrap().until);
            assert!(view.until.unwrap() <= Instant::now() + ATTENDED_SESSION);
        } else if round == 10 {
            assert!(view.standby.is_none() && view.until.is_none());
        } else {
            assert!(view.standby.is_none());
            assert!(view.until.unwrap() <= Instant::now() + Duration::from_secs(600));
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
async fn viewer_option_is_retained_through_encrypted_approval() {
    use hbb_common::message_proto::option_message::BoolOption;
    for (value, view_only) in [(BoolOption::Yes, true), (BoolOption::No, false), (BoolOption::NotSet, false)] {
        let (wire, pk, host) = fixture().await;
        let _client = request(begin(wire, &pk, Some(1)).await, |r| {
            r.option.as_mut().unwrap().disable_keyboard = value.into();
        }).await;
        assert_eq!(host.await.unwrap().unwrap().view_only, view_only);
    }
}

#[tokio::test]
async fn a_password_prompt_cannot_switch_the_controller_identity() {
    let (wire, pk, host) = fixture().await;
    let mut second = LoginRequest::new();
    let mut client = request(begin(wire, &pk, Some(1)).await, |r| {
        r.my_id = "123456789@first.example".to_owned();
        second = r.clone();
        r.password = Bytes::new();
        second.my_id = "123456789@second.example".to_owned();
    }).await;
    assert_eq!(client.read().await.unwrap().login_response().error(), "Empty Password");
    let mut msg = Message::new();
    msg.set_login_request(second);
    client.send(msg, CONTROL_CAP).await.unwrap();
    let result = host.await.unwrap();
    assert!(matches!(result, Err(ref e) if e.to_string().contains("caller changed")));
}

#[tokio::test]
async fn password_prompt_cannot_clear_view_only_or_initial_channel_restrictions() {
    use hbb_common::message_proto::option_message::BoolOption;
    let (wire, pk, host) = fixture().await;
    let mut second = LoginRequest::new();
    let mut client = request(begin(wire, &pk, Some(1)).await, |r| {
        second = r.clone();
        r.password = Bytes::new();
        let opt = r.option.as_mut().unwrap();
        opt.disable_keyboard = BoolOption::Yes.into();
        opt.disable_clipboard = BoolOption::Yes.into();
        second.option.as_mut().unwrap().disable_audio = BoolOption::Yes.into();
    }).await;
    assert_eq!(client.read().await.unwrap().login_response().error(), "Empty Password");
    let mut msg = Message::new();
    msg.set_login_request(second);
    client.send(msg, CONTROL_CAP).await.unwrap();
    let pending = host.await.unwrap().unwrap();
    assert!(pending.view_only);
    assert_eq!(pending.peer_channels, 0);
}

#[tokio::test]
async fn viewer_never_routes_input_even_with_an_enabled_local_test_pad() {
    use hbb_common::message_proto::{option_message::BoolOption, ControlKey, KeyEvent, TestDelay};
    for watch in [true, false] {
        let (wire, pk, host) = fixture().await;
        let mut client = request(begin(wire, &pk, Some(1)).await, |r| {
            if watch {
                r.option.as_mut().unwrap().disable_keyboard = BoolOption::Yes.into();
            }
        }).await;
        let pending = host.await.unwrap().unwrap();
        let (_keep_video, video) = mpsc::channel(1);
        let (stop, stopped) = oneshot::channel();
        let pad = std::sync::Arc::new(input_pad::InputPad::default());
        let receiver = pad.clone();
        let stream = tokio::spawn(async move {
            pending.serve_counted(1280, 852, video, stopped, None, Some(&receiver), None).await
        });
        assert!(client.read().await.unwrap().login_response().has_peer_info());
        for _ in 0..8 {
            assert!(!client.read().await.unwrap().misc().permission_info().enabled);
        }
        // Memory only: no system sink. Both sessions get exactly the same events.
        assert!(pad.enable(input_pad::Rect { left: 0, top: 0, right: 200, bottom: 200 }, || true));
        let mut mouse = Message::new();
        mouse.set_mouse_event(MouseEvent { x: 72, y: 84, ..Default::default() });
        client.send(mouse, CONTROL_CAP).await.unwrap();
        for down in [true, false] {
            let mut event = KeyEvent { down, ..Default::default() };
            event.set_control_key(ControlKey::Shift);
            let mut msg = Message::new();
            msg.set_key_event(event);
            client.send(msg, CONTROL_CAP).await.unwrap();
        }
        // An echoed probe is an ordered barrier, not a timing assumption.
        let mut probe = Message::new();
        probe.set_test_delay(TestDelay { from_client: true, time: 37, ..Default::default() });
        client.send(probe, CONTROL_CAP).await.unwrap();
        timeout(Duration::from_secs(3), async {
            loop {
                let msg = client.read().await.unwrap();
                if watch { assert!(!msg.misc().permission_info().enabled); }
                if msg.test_delay().from_client && msg.test_delay().time == 37 { break; }
            }
        }).await.unwrap();
        let snapshot = pad.snapshot();
        let events = if watch { 0 } else { 1 };
        assert_eq!((snapshot.moves, snapshot.key_down, snapshot.key_up), (events, events, events));
        assert_eq!(snapshot.keys, 0);
        let _ = stop.send(());
        stream.await.unwrap().unwrap();
    }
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
async fn an_attended_limit_expires_even_when_the_peer_does_not_end_the_session() {
    let (wire, pk, host) = fixture().await;
    let mut client = request(begin(wire, &pk, Some(1)).await, |_| {}).await;
    let mut pending = host.await.unwrap().unwrap();
    // Exercise the real encrypted pump with a short test duration. Conversion
    // of every persisted duration in minutes is checked separately in fixed.
    let limit = Duration::from_millis(250);
    pending.duration = Some(limit);
    let (video_tx, video_rx) = mpsc::channel(1);
    let (revoke, revocation) = oneshot::channel();
    let start = Instant::now();
    let stream = tokio::spawn(pending.serve_primary_capture(1280, 852, video_rx, revocation));
    assert!(client.read().await.unwrap().login_response().has_peer_info());
    let result = timeout(Duration::from_secs(2), stream).await.unwrap().unwrap();
    assert!(result.is_err());
    assert!(start.elapsed() >= limit);
    assert!(video_tx.is_closed() && revoke.is_closed());
}

#[test]
fn relay_delivery_grows_on_measured_video_only_and_respects_ordered_echoes() {
    let progress = Progress::default();
    progress.route.store(routes::RELAY, Ordering::Relaxed);
    let mut f = delivery::Flow::new(&progress, true);
    assert!(!f.ready());
    for _ in 0..6 {
        f.probe();
        f.echo(Duration::from_millis(18));
    }
    assert!(f.ready());
    assert_eq!(progress.delivery.tier.load(Ordering::Relaxed),0);
    f.frame(1536);
    assert!(!f.ready());
    f.probe();
    f.echo(Duration::from_millis(70));
    assert!(f.ready());
    for _ in 0..2 {
        f.frame(1536);
        f.probe();
        f.echo(Duration::from_millis(70));
    }
    assert_eq!(progress.delivery.tier.load(Ordering::Relaxed),1);
    f.frame(2048);
    f.probe();
    f.frame(7000);
    assert!(!f.ready());
    // A slow echo covers only the 2048 bytes *before* its challenge.
    f.echo(Duration::from_millis(850));
    assert_eq!(progress.delivery.tier.load(Ordering::Relaxed),0);
    assert!(!f.ready());
    f.probe();
    f.echo(Duration::from_millis(50));
    assert!(f.ready());
    assert_eq!(progress.delivery.peak_ms.load(Ordering::Relaxed),850);
    for path in [routes::LAN, routes::TCP, routes::UDP] {
        progress.route.store(path, Ordering::Relaxed);
        let mut d = delivery::Flow::new(&progress, true);
        assert!(d.ready());
        d.frame(120000);
        assert!(d.ready());
    }
}

#[test]
fn late_echo_cannot_revive_an_expired_control_session() {
    let mut liveness = Liveness::default();
    let pulse = liveness.probe(Instant::now() - LIVENESS_MAX).unwrap();
    assert!(liveness.reply(&pulse).is_none());
    assert_eq!(liveness.last_delay_ms, 0);
    assert!(liveness.expired(Instant::now()));
}

#[tokio::test]
async fn relay_waits_for_matching_echo_before_and_after_the_first_frame() {
    let (wire, pk, host) = fixture().await;
    let mut client = request(begin(wire, &pk, Some(1)).await, |_| {}).await;
    let pending = host.await.unwrap().unwrap();
    let (tx, rx) = mpsc::channel(3);
    let (revoke, stop) = oneshot::channel();
    let stats = std::sync::Arc::new(Progress::default());
    stats.route.store(routes::RELAY, Ordering::Release);
    let progress = stats.clone();
    for pts_ms in 0..3 {
        let mut bytes = vec![0, 0, 1, 0x67, 1, 0, 0, 1, 0x68, 1, 0, 0, 1, 0x65, 1];
        bytes.resize(6 * 1024, 1);
        tx.send(AccessUnit { annex_b: bytes, key: true, pts_ms }).await.unwrap();
    }
    let run = tokio::spawn(async move {
        let pad = input_pad::InputPad::default();
        pending.serve_counted(768, 512, rx, stop, Some(&progress), Some(&pad), None).await
    });
    async fn read(c: &mut Channel<DuplexStream>) -> Message {
        timeout(Duration::from_secs(2), c.read()).await.unwrap().unwrap()
    }
    assert!(read(&mut client).await.login_response().has_peer_info());
    for _ in 0..8 {
        assert!(!read(&mut client).await.misc().permission_info().enabled);
    }
    let first = read(&mut client).await;
    assert!(first.has_test_delay() && !first.test_delay().from_client);
    assert_eq!(first.test_delay().last_delay, 0);
    let mut wrong = first.clone();
    wrong.mut_test_delay().time ^= 1;
    client.send(wrong, CONTROL_CAP).await.unwrap();
    assert!(timeout(Duration::from_millis(80),client.read()).await.is_err());
    assert_eq!(stats.delivery.sent.load(Ordering::Relaxed), 0);
    client.send(first, CONTROL_CAP).await.unwrap();
    assert!(read(&mut client).await.has_video_frame());
    let second = read(&mut client).await;
    assert!(second.has_test_delay());
    assert!((70..3000).contains(&second.test_delay().last_delay));
    // Holding this ack stops further enqueue, not the local revoke path.
    assert!(timeout(Duration::from_millis(180),client.read()).await.is_err());
    assert_eq!(stats.delivery.sent.load(Ordering::Relaxed), 1);
    assert_eq!(stats.delivery.first_bytes.load(Ordering::Relaxed), 6144);
    client.send(second, CONTROL_CAP).await.unwrap();
    assert!(read(&mut client).await.has_video_frame());
    assert!(read(&mut client).await.has_test_delay());
    revoke.send(()).unwrap();
    timeout(Duration::from_millis(750),run).await.unwrap().unwrap().unwrap();
    assert_eq!(stats.delivery.sent.load(Ordering::Relaxed), 2);
    assert_eq!(stats.delivery.replies.load(Ordering::Relaxed), 2);
    assert!(tx.is_closed());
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
