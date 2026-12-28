//! User-armed, single-display PC host. All paths require an encrypted session.
//! The only background mode is a revocable lease for an enrolled device.

use blake2::digest::{FixedOutput, KeyInit, Update};
use blake2::Blake2bMac;
use curve25519_dalek::montgomery::MontgomeryPoint;
use hbb_common::{
    anyhow::{bail, ensure, Context},
    bytes::Bytes,
    bytes_codec::BytesCodec,
    futures::{SinkExt, StreamExt},
    message_proto::{
        message, permission_info::Permission, DisplayInfo, EncodedVideoFrame, EncodedVideoFrames,
        Hash, IdPk, LoginResponse, Message, Misc, PeerInfo, PermissionInfo, PublicKey, SignedId,
        SupportedEncoding, TestDelay, VideoFrame,
    },
    protobuf::{Message as _, MessageField, UnknownValueRef},
    rand::{rngs::OsRng, Rng, RngCore},
    sha2::{Digest, Sha256},
    sodiumoxide::{
        base64,
        crypto::{box_, secretbox, sign},
    },
    tcp::{Encrypt, TcpStreamTrait},
    tokio::{
        select,
        sync::{mpsc, oneshot},
        time::{interval, timeout, Duration, Instant, MissedTickBehavior},
    },
    tokio_util::codec::Framed,
    ResultType,
};
use std::sync::atomic::{AtomicI32, AtomicU64, Ordering};
use subtle::ConstantTimeEq;
use zeroize::{Zeroize, Zeroizing};

mod avc;
mod delivery;
mod bridge;
mod fixed;
mod exchange;
mod input_pad;
mod lab_broker;
mod media;
pub mod lan;
mod routes;
mod udp_host;

// Fixed, non-sensitive milestones only. Never pass a protocol error, raw address,
// key material or user input through the diagnostic ABI.
#[derive(Default)]
struct Progress {
    automatic: std::sync::atomic::AtomicBool,
    admission: AtomicI32,
    trusted_until: std::sync::OnceLock<fixed::TrustDeadline>,
    manual_offer: std::sync::atomic::AtomicBool,
    accepted: hbb_common::tokio::sync::Notify,
    stage: AtomicI32,
    route: AtomicI32,
    relay_history: AtomicI32,
    last_relay_offer: AtomicI32,
    delivery: delivery::Stats,
    trust: AtomicI32,
    peer_tail: AtomicI32,
}

// Only categorical results, and only after the permanent password has passed.
#[repr(i32)]
#[derive(Clone, Copy, Debug, PartialEq)]
enum TrustCheck {
    Unsupported = 1,
    NotEnrolled = 2,
    Missing = 3,
    Mismatch = 4,
    Verified = 5,
    InvalidPeer = 6,
    Full = 7,
}

impl Progress {
    fn mark(&self, stage: i32) {
        self.stage.fetch_max(stage, Ordering::Relaxed);
    }
    // Only path selection can return to waiting. Never rewind a handshake
    // or a terminal policy/registration failure.
    fn route_idle(&self) {
        let _ = self.stage.compare_exchange(18, 17, Ordering::Relaxed, Ordering::Relaxed);
    }
    fn get(&self) -> i32 {
        self.stage.load(Ordering::Relaxed)
    }
    fn trust(&self) -> i32 {
        self.trust.load(Ordering::Relaxed)
    }
}

const KX_V1: u32 = 1;
const ID_PK_KX_FIELD: u32 = 4;
const PUBLIC_KEY_KX_FIELD: u32 = 3;
// The protocol peer is the application, not the internal helper crate.
const HOST_VERSION: &str = env!("SESAME_HOST_VERSION");
const CONTROL_CAP: usize = 16 * 1024;
const VIDEO_CAP: usize = 2 * 1024 * 1024;
const HANDSHAKE_TIMEOUT: Duration = Duration::from_secs(8);
const CODE_ENTRY_TIMEOUT: Duration = Duration::from_secs(75);
const IO_TIMEOUT: Duration = Duration::from_secs(2);
const APPROVAL_TIMEOUT: Duration = Duration::from_secs(60);
const ATTENDED_SESSION: Duration = Duration::from_secs(10 * 60);
const LIVENESS_PROBE: Duration = Duration::from_millis(750);
const LIVENESS_MAX: Duration = Duration::from_millis(3000);

#[derive(Default)]
struct Liveness {
    pending: Option<(i64, Instant)>,
    last_delay_ms: u32,
}
impl Liveness {
    fn probe(&mut self, now: Instant) -> Option<TestDelay> {
        if self.pending.is_some() {
            return None;
        }
        let stamp = OsRng.gen_range(1..i64::MAX);
        self.pending = Some((stamp, now));
        Some(TestDelay {
            time: stamp,
            from_client: false,
            last_delay: self.last_delay_ms,
            ..Default::default()
        })
    }
    fn reply(&mut self, delay: &TestDelay) -> Option<Duration> {
        let (stamp, sent) = self.pending?;
        let elapsed = sent.elapsed();
        if delay.from_client || stamp != delay.time || elapsed >= LIVENESS_MAX {
            return None;
        }
        self.pending = None;
        // Report only our own validated round trip on the next existing pulse.
        // A zero value on the wire means there is no previous sample yet.
        self.last_delay_ms = elapsed.as_millis().max(1) as u32;
        Some(elapsed)
    }
    fn expired(&self, now: Instant) -> bool {
        self.pending
            .is_some_and(|(_, sent)| now.duration_since(sent) >= LIVENESS_MAX)
    }
}

#[cfg(test)]
#[test]
fn liveness_requires_a_matching_encrypted_probe_echo() {
    let now = Instant::now();
    let mut lease = Liveness::default();
    let pulse = lease.probe(now).unwrap();
    assert_eq!(pulse.last_delay, 0);
    assert!(lease.probe(now + LIVENESS_PROBE).is_none());
    let mut wrong = pulse.clone();
    wrong.from_client = true;
    lease.reply(&wrong);
    assert!(lease.expired(now + LIVENESS_MAX));
    wrong.from_client = false;
    wrong.time ^= 1;
    lease.reply(&wrong);
    assert!(lease.expired(now + LIVENESS_MAX));
    assert_eq!(lease.last_delay_ms, 0);
    let mut echo = pulse;
    echo.last_delay = u32::MAX;
    let elapsed = lease.reply(&echo).unwrap();
    assert!(!lease.expired(now + LIVENESS_MAX));
    let next = lease.probe(Instant::now()).unwrap();
    assert_eq!(next.last_delay, elapsed.as_millis().max(1) as u32);
    assert_ne!(next.last_delay, echo.last_delay);
    assert_eq!(Liveness::default().probe(Instant::now()).unwrap().last_delay, 0);
}

type RootKey = secretbox::Key;

struct EphemeralSecret(box_::SecretKey);

impl Drop for EphemeralSecret {
    fn drop(&mut self) {
        self.0 .0.zeroize();
    }
}

/// An ephemeral, one-attempt code owned by the local UI. Never log or persist it.
pub struct PairingCode(String);

impl PairingCode {
    pub fn generate() -> Self {
        // Short code is limited to a single attempt over the pinned, encrypted
        // LAN session; the local operator must still separately grant capture.
        Self(format!("{:06}", OsRng.gen_range(0..1_000_000_u32)))
    }

    fn temporary(len: usize) -> Option<Self> {
        matches!(len, 6 | 8 | 10).then(|| Self((0..len)
            .map(|_| char::from(OsRng.gen_range(b'0'..=b'9'))).collect()))
    }

    pub fn for_local_display(&self) -> &str {
        &self.0
    }
}

impl Drop for PairingCode {
    fn drop(&mut self) {
        self.0.zeroize();
    }
}

fn random_text(n: usize) -> String {
    let mut buf = vec![0; n];
    OsRng.fill_bytes(&mut buf);
    let text = base64::encode(&buf, base64::Variant::Original);
    buf.zeroize();
    text
}

/// RustDesk challenge response: SHA256(SHA256(password + salt) + challenge).
fn proof(password: &str, challenge: &Hash) -> [u8; 32] {
    let mut first = Sha256::new();
    Digest::update(&mut first, password.as_bytes());
    Digest::update(&mut first, challenge.salt.as_bytes());
    let mut first = first.finalize();
    let mut second = Sha256::new();
    Digest::update(&mut second, first.as_slice());
    first.as_mut_slice().zeroize();
    Digest::update(&mut second, challenge.challenge.as_bytes());
    second.finalize().into()
}

struct Channel<S> {
    wire: Framed<S, BytesCodec>,
    send: Direction,
    recv: Direction,
}

struct Direction {
    key: RootKey,
    seq: u64,
}

impl Drop for Direction {
    fn drop(&mut self) {
        self.key.0.zeroize();
    }
}

impl Direction {
    fn new(root: &RootKey, label: u8, initiator: &[u8], responder: &[u8]) -> ResultType<Self> {
        ensure!(
            initiator.len() == 32 && responder.len() == 32,
            "invalid transcript"
        );
        // RustDesk 1.5.3 hbb_common fae47e0, v1 only. Differs per direction and binds the offer/pick.
        let mut mac = <Blake2bMac<blake2::digest::consts::U32> as KeyInit>::new_from_slice(&root.0)
            .map_err(|_| hbb_common::anyhow::anyhow!("key derivation failed"))?;
        for part in [
            b"rdkx-spl".as_slice(),
            &[label],
            &KX_V1.to_le_bytes(),
            &KX_V1.to_le_bytes(),
            initiator,
            responder,
        ] {
            mac.update(part);
        }
        let mut derived = mac.finalize_fixed();
        let direction = Self {
            key: secretbox::Key(derived.into()),
            seq: 0,
        };
        derived.as_mut_slice().zeroize();
        Ok(direction)
    }

    fn nonce(&mut self) -> ResultType<secretbox::Nonce> {
        self.seq = self.seq.checked_add(1).context("sequence exhausted")?;
        let mut nonce = [0u8; secretbox::NONCEBYTES];
        nonce[..8].copy_from_slice(&self.seq.to_le_bytes());
        Ok(secretbox::Nonce(nonce))
    }
}

impl<S: TcpStreamTrait> Channel<S> {
    async fn send(&mut self, msg: Message, cap: usize) -> ResultType<()> {
        let data = msg.write_to_bytes()?;
        ensure!(
            data.len() <= cap - secretbox::MACBYTES,
            "outbound frame too large"
        );
        let sealed = secretbox::seal(&data, &self.send.nonce()?, &self.send.key);
        ensure!(!sealed.is_empty(), "encryption failed");
        timeout(IO_TIMEOUT, self.wire.send(Bytes::from(sealed))).await??;
        Ok(())
    }

    async fn read(&mut self) -> ResultType<Message> {
        let encrypted = self.wire.next().await.context("peer disconnected")??;
        let nonce = self.recv.nonce()?;
        let plain = secretbox::open(&encrypted, &nonce, &self.recv.key)
            .map_err(|_| hbb_common::anyhow::anyhow!("encrypted frame authentication failed"))?;
        Ok(Message::parse_from_bytes(&plain)?)
    }

    async fn read_login(
        &mut self,
        host_id: &str,
        fixed: bool,
        files: bool,
    ) -> ResultType<hbb_common::message_proto::LoginRequest> {
        let Some(message::Union::LoginRequest(login)) = self.read().await?.union else {
            bail!("expected encrypted login request");
        };
        ensure!(
            (login.union.is_none() || (files && login.has_file_transfer()))
                && !login.os_login.is_some()
                && (login.trusted_device_v2_token.is_empty()
                    || (fixed
                        && login.trusted_device_v2_supported
                        && !login.password.is_empty()
                        && login.trusted_device_v2_token.len() == 32))
                && login.username == host_id,
            "unsupported login request"
        );
        Ok(login)
    }

    async fn login_notice(&mut self, text: &str) -> ResultType<()> {
        let mut login = LoginResponse::new();
        login.set_error(text.to_owned());
        let mut msg = Message::new();
        msg.set_login_response(login);
        self.send(msg, CONTROL_CAP).await
    }
}

fn exact_kx_v1(key: &PublicKey) -> bool {
    let mut versions = key
        .special_fields
        .unknown_fields()
        .iter()
        .filter(|(field, _)| *field == PUBLIC_KEY_KX_FIELD);
    matches!(versions.next(), Some((_, UnknownValueRef::Varint(n))) if n == KX_V1 as u64)
        && versions.next().is_none()
}

#[derive(Default, PartialEq, Eq, Copy, Clone, Debug)]
enum Admission {
    #[default]
    Confirm,
    Click,
    AcceptedClick,
    Password,
    TrustedControl,
}

/// A request awaiting local authorization. No access before consent.
/// Intentionally exposes neither the transport nor a method that reads input.
pub struct Pending<S> {
    channel: Channel<S>,
    until: Instant,
    duration: Option<Duration>,
    admission: Admission,
    peer_channels: u8,
    files: bool,
    trusted: bool,
    view_only: bool,
    standby: Option<fixed::TrustDeadline>,
    enrollment: Option<fixed::Enrollment>,
}

/// The adapter must supply an admitted LAN stream and the signing key for the ID registered with
/// the isolated rendezvous service. The client authenticates that ID via the rendezvous key.
async fn authenticate<S: TcpStreamTrait>(
    stream: S,
    host_id: &str,
    host_signing_key: &sign::SecretKey,
    code: PairingCode,
    progress: &Progress,
) -> ResultType<Pending<S>> {
    authenticate_host(stream, host_id, host_signing_key, code, progress, None).await
}

async fn authenticate_host<S: TcpStreamTrait>(
    stream: S,
    host_id: &str,
    host_signing_key: &sign::SecretKey,
    code: PairingCode,
    progress: &Progress,
    profile: Option<fixed::LoginProfile>,
) -> ResultType<Pending<S>> {
    progress.mark(20);
    ensure!(
        !host_id.is_empty()
            && host_id.len() <= 32
            && host_id
                .bytes()
                .all(|c| c.is_ascii_alphanumeric() || c == b'-' || c == b'_'),
        "invalid host id"
    );
    let mut channel = timeout(HANDSHAKE_TIMEOUT, async move {
        let mut codec = BytesCodec::new();
        codec.set_max_packet_length(CONTROL_CAP);
        let mut wire = Framed::new(stream, codec);
        let (public, secret) = box_::gen_keypair();
        let secret = EphemeralSecret(secret);
        let mut identity = IdPk {
            id: host_id.to_owned(),
            pk: Bytes::copy_from_slice(&public.0),
            ..Default::default()
        };
        identity
            .special_fields
            .mut_unknown_fields()
            .add_varint(ID_PK_KX_FIELD, KX_V1.into());
        let mut offer = Message::new();
        offer.set_signed_id(SignedId {
            id: sign::sign(&identity.write_to_bytes()?, host_signing_key).into(),
            ..Default::default()
        });
        wire.send(offer.write_to_bytes()?.into()).await?;
        let response = wire.next().await.context("no handshake response")??;
        let Some(message::Union::PublicKey(key)) = Message::parse_from_bytes(&response)?.union
        else {
            bail!("expected encrypted handshake");
        };
        ensure!(exact_kx_v1(&key), "encrypted handshake v1 required");
        ensure!(
            key.symmetric_value.len() == secretbox::KEYBYTES + secretbox::MACBYTES,
            "invalid session key envelope"
        );
        let peer_pk: [u8; 32] = key
            .asymmetric_value
            .as_ref()
            .try_into()
            .context("invalid ephemeral key length")?;
        // A fixed, public clamped scalar detects non-contributory Montgomery points before
        // passing them to the vendored SalsaBox provider.
        ensure!(
            !bool::from(
                MontgomeryPoint(peer_pk)
                    .mul_clamped([0x58; 32])
                    .to_bytes()
                    .ct_eq(&[0; 32])
            ),
            "invalid ephemeral key"
        );
        let mut root = Encrypt::decode(&key.symmetric_value, &key.asymmetric_value, &secret.0)?;
        let send = Direction::new(&root, 2, &key.asymmetric_value, &public.0);
        let recv = Direction::new(&root, 1, &key.asymmetric_value, &public.0);
        root.0.zeroize();
        Ok::<_, hbb_common::anyhow::Error>(Channel {
            wire,
            send: send?,
            recv: recv?,
        })
    })
    .await??;
    timeout(CODE_ENTRY_TIMEOUT, async move {
        let challenge = Hash {
            salt: profile
                .as_ref()
                .map(|p| p.account.salt().to_owned())
                .unwrap_or_else(|| random_text(16)),
            challenge: random_text(16),
            ..Default::default()
        };
        let expected = match profile.as_ref() {
            Some(p) => p.account.expected(&challenge.challenge),
            None => Zeroizing::new(proof(code.for_local_display(), &challenge)),
        };
        let temporary = profile.as_ref().filter(|p| !p.trusted_only)
            .and_then(|p| p.temporary.as_ref())
            .map(|otp| Zeroizing::new(proof(otp.for_local_display(), &challenge)));
        let mut hash = Message::new();
        hash.set_hash(challenge);
        channel.send(hash, CONTROL_CAP).await?;
        progress.mark(21);
        let automatic = progress.automatic.load(Ordering::Relaxed);
        let attended = profile.as_ref().filter(|p| automatic && !p.trusted_only);
        // A trusted exception never makes a different controller eligible for
        // password-only admission, even if the last token expired while listening.
        let trusted_policy = attended.is_some_and(|p| p.account.trusted_policy());
        let mut login = channel.read_login(host_id, profile.is_some(), attended.is_some()).await?;
        let files = login.has_file_transfer();
        // A password prompt can cause the client to resend LoginRequest with
        // only a subset of its options. Omission must never expand the grant.
        let first_view_only = media::view_only(&login.option);
        let first_channels = media::remote_mask(media::TEXT | media::AUDIO, &login.option);
        ensure!(!files || !first_view_only, "file session conflicts with view-only mode");
        let mode = attended.map(|p| p.account.mode()).unwrap_or_default();
        let mut duration = attended.map_or(Some(ATTENDED_SESSION), |p| p.account.duration());
        let mut admission = Admission::Confirm;
        // Only the foreground PC home exposes manual acceptance. A password
        // failure, the LAN demo and a minimized lease never offer this path.
        if mode == fixed::Approval::Click {
            ensure!(fixed::valid_peer(&login.my_id), "invalid caller");
            channel.login_notice("No Password Access").await?;
            admission = Admission::Click;
        } else if login.password.is_empty() {
            channel.login_notice("Empty Password").await?;
            if mode == fixed::Approval::Either && fixed::valid_peer(&login.my_id) {
                progress.peer_tail.store(fixed::display_peer(&login.my_id) as i32, Ordering::Relaxed);
                progress.manual_offer.store(true, Ordering::Release);
                let second = select! {
                    biased;
                    // A submitted credential takes precedence. Never turn a
                    // wrong password into a password-free login.
                    input = channel.read_login(host_id, true, files) => Some(input),
                    _ = progress.accepted.notified() => None,
                };
                progress.manual_offer.store(false, Ordering::Release);
                if let Some(second) = second {
                    let second = second?;
                    ensure!(second.my_id == login.my_id && second.has_file_transfer() == login.has_file_transfer(),
                        "caller changed during approval");
                    login = second;
                } else {
                    admission = Admission::AcceptedClick;
                    channel.login_notice("No Password Access").await?;
                }
            } else {
                let second = channel.read_login(host_id, profile.is_some(), files).await?;
                ensure!(second.has_file_transfer() == files, "session type changed");
                // The encrypted password retry belongs to the same controller.
                // Do not transfer a proof to another ID or another server suffix.
                ensure!(login.my_id.is_empty() || login.my_id == second.my_id,
                    "caller changed during password prompt");
                login = second;
            }
        }
        let manual = matches!(admission, Admission::Click | Admission::AcceptedClick);
        let primary_ok = !manual && bool::from(login.password.as_ref().ct_eq(expected.as_slice()))
            && profile.as_ref().is_none_or(|p| p.account.permanent());
        let temporary_ok = temporary.as_ref().is_some_and(|value|
            bool::from(login.password.as_ref().ct_eq(value.as_slice())));
        if !manual && !primary_ok && !temporary_ok {
            progress.mark(22);
            if profile.is_some() {
                channel.login_notice("Wrong Password").await?;
            }
            bail!("invalid code");
        }
        if !files && !login
            .option
            .supported_decoding
            .as_ref()
            .is_some_and(|codec| codec.ability_h264 > 0)
        {
            progress.mark(23);
            channel
                .login_notice("This host requires H.264 decoding.")
                .await?;
            bail!("H.264 not advertised");
        }
        let view_only = first_view_only || media::view_only(&login.option);
        ensure!(!files || !view_only, "file session conflicts with view-only mode");
        let mut trusted = false;
        let mut standby = None;
        let mut enrollment = None;
        // A temporary proof admits only an attended request. It can never
        // enroll, unlock standby, or stand in for the separate 2FA challenge.
        progress.peer_tail.store(fixed::display_peer(&login.my_id) as i32, Ordering::Relaxed);
        if let Some(fixed::LoginProfile { account, controller: ip, trusted_only, .. }) = profile.filter(|_| primary_ok) {
            let slot = account.matched(&login.trusted_device_v2_token, &login.my_id, ip);
            let valid_id = fixed::valid_trusted_peer(&login.my_id);
            let supports = login.trusted_device_v2_supported && valid_id;
            let check = if !login.trusted_device_v2_supported {
                TrustCheck::Unsupported
            } else if !valid_id {
                TrustCheck::InvalidPeer
            } else if !account.enrolled() {
                TrustCheck::NotEnrolled
            } else if slot.is_none() && !account.has_space() && !trusted_only && !files {
                TrustCheck::Full
            } else if login.trusted_device_v2_token.is_empty() {
                TrustCheck::Missing
            } else if slot.is_some() {
                TrustCheck::Verified
            } else {
                TrustCheck::Mismatch
            };
            progress.trust.store(check as i32, Ordering::Relaxed);
            trusted = check == TrustCheck::Verified;
            login.trusted_device_v2_token.clear();
            // Background mode never offers pairing or replacement of an existing trust.
            let auto_control = (trusted_only || automatic) && !files && trusted && account.trusted_control();
            if trusted_only && !auto_control {
                progress.mark(65);
                channel.login_notice("Connection not allowed").await?;
                bail!("trusted controller required");
            }
            if auto_control {
                admission = Admission::TrustedControl;
                // Only explicitly armed background sessions have no attended timer.
                if trusted_only { duration = None; }
                standby = Some(account.trust_deadline(slot.context("missing trust")?).context("trust expired")?);
            }
            if !trusted {
                let mut res = LoginResponse::new();
                res.set_error("2FA Required".to_owned());
                let supports = supports && !files && account.has_space();
                res.enable_trusted_devices = supports;
                res.trusted_device_v2_supported = supports;
                let mut msg = Message::new();
                msg.set_login_response(res);
                channel.send(msg, CONTROL_CAP).await?;
                progress.mark(25);
                let Some(message::Union::Auth2fa(mut auth)) = channel.read().await?.union else {
                    bail!("expected device verification");
                };
                let ok = bool::from(
                    auth.code
                        .as_bytes()
                        .ct_eq(code.for_local_display().as_bytes()),
                );
                auth.code.zeroize();
                if !ok {
                    progress.mark(26);
                    channel.login_notice("Wrong 2FA Code").await?;
                    bail!("invalid device verification");
                }
                if supports && auth.trust_this_device {
                    enrollment = Some(fixed::Enrollment {
                        account,
                        peer: login.my_id,
                        ip,
                    });
                }
            }
        }
        if !trusted_policy && !manual && enrollment.is_none() && matches!(mode, fixed::Approval::Password | fixed::Approval::Either) {
            admission = Admission::Password;
        }
        drop(code);
        Ok(Pending {
            admission,
            duration,
            files,
            peer_channels: first_channels & media::remote_mask(media::TEXT | media::AUDIO, &login.option),
            channel,
            until: Instant::now() + APPROVAL_TIMEOUT,
            trusted,
            view_only,
            standby,
            enrollment,
        })
    })
    .await
    .map_err(|elapsed| {
        progress.mark(if progress.get() == 25 { 27 } else { 24 });
        elapsed
    })?
}

/// RustDesk screen section after a separate, explicit host-side acceptance and a confirmed
/// capture grant. No automatic trust. The system callback must stop/drop this on revocation.
struct Viewing<S> {
    channel: Channel<S>,
    until: Option<Instant>,
    standby: Option<fixed::TrustDeadline>,
    needs_keyframe: bool,
}

/// One encoded access unit from the main-display capture pipeline.
pub struct AccessUnit {
    pub annex_b: Vec<u8>,
    pub key: bool,
    pub pts_ms: i64,
}

impl<S: TcpStreamTrait> Pending<S> {
    pub async fn deny(mut self) -> ResultType<()> {
        self.channel
            .login_notice("Connection cancelled by the remote user.")
            .await
    }

    /// Call only after local approval AND a real main-display capture callback.
    /// The UI owns the revocation sender and signals or drops it on background/stop/lock,
    /// OS grant revocation, or a change of capture geometry. This loop is view-only.
    pub async fn serve_primary_capture(
        self,
        width: i32,
        height: i32,
        video: mpsc::Receiver<AccessUnit>,
        revoked: oneshot::Receiver<()>,
    ) -> ResultType<()> {
        self.serve_counted(width, height, video, revoked, None, None, None)
            .await
    }

    async fn serve_counted(
        self,
        width: i32,
        height: i32,
        mut video: mpsc::Receiver<AccessUnit>,
        mut revoked: oneshot::Receiver<()>,
        progress: Option<&Progress>,
        pad: Option<&input_pad::InputPad>,
        channels: Option<&media::Channels>,
    ) -> ResultType<()> {
        select! {
            biased;
            _ = &mut revoked => Ok(()),
            result = async move {
                let view_only = self.view_only;
                let channels = channels.filter(|_| !view_only && self.standby.is_none());
                let mut remote = self.peer_channels;
                let mut announced = 0;
                let mut viewing = self.approve_primary_capture(width, height).await?;
                if let Some(c) = channels {
                    c.peer(remote);
                    viewing.channel.wire.codec_mut().set_max_packet_length(media::MEDIA_CAP);
                }
                within_session(viewing.until, async {
                    let mut input_permission = pad.filter(|_| !view_only).map(input_pad::InputPad::subscribe);
                    let mut next_probe = Instant::now();
                    let mut liveness = Liveness::default();
                    let local = Progress::default();
                    let mut flow = delivery::Flow::new(progress.unwrap_or(&local), pad.is_some());
                    for permission in [
                        Permission::Keyboard, Permission::Clipboard, Permission::Audio,
                        Permission::File, Permission::Restart, Permission::Recording,
                        Permission::BlockInput, Permission::PrivacyMode,
                    ] {
                        viewing.permission(permission, false).await?;
                    }
                    loop {
                        viewing.ensure_live()?;
                        let now = Instant::now();
                        if liveness.expired(now) {
                            flow.fail(delivery::LOST_ECHO);
                            if let Some(pad) = pad { pad.disable(59); }
                            bail!("encrypted transport liveness timed out");
                        }
                        let media_ready = flow.ready();
                        let wakeup = match liveness.pending {
                            Some((_, start)) => start + LIVENESS_MAX,
                            None if !media_ready => now,
                            None => next_probe,
                        };
                        select! {
                            // Fair selection: incoming messages and captured frames cannot starve
                            // one another. Incoming messages cannot grant capture or input.
                            // The pad queues accepted input for the locally gated UI pump.
                            frame = video.recv(), if media_ready => {
                                let Some(frame) = frame else { return Ok(()); };
                                if pad.is_some_and(input_pad::InputPad::blackholed) { continue; }
                                let bytes = frame.annex_b.len();
                                viewing.send_h264(frame.annex_b, frame.key, frame.pts_ms).await
                                    .inspect_err(|_| flow.fail(delivery::VIDEO_FAILED))?;
                                flow.frame(bytes);
                            }
                            enabled = input_permission_changed(&mut input_permission) => {
                                if let Some(c) = channels { c.keyboard(enabled); }
                                viewing.permission(Permission::Keyboard, enabled).await?;
                            }
                            Some(c) = async {
                                let c = channels?;
                                c.wake.notified().await;
                                Some(c)
                            }, if channels.is_some() => {
                                viewing.ensure_live()?;
                                if pad.is_some_and(input_pad::InputPad::blackholed) { continue; }
                                let bits = c.mask();
                                if (announced ^ bits) & media::TEXT != 0 {
                                    viewing.permission(Permission::Clipboard, bits & media::TEXT != 0).await?;
                                }
                                if (announced ^ bits) & media::AUDIO != 0 {
                                    let on = bits & media::AUDIO != 0;
                                    viewing.permission(Permission::Audio, on).await?;
                                    if on { viewing.channel.send(media::format(), CONTROL_CAP).await?; }
                                }
                                announced = bits;
                                if let Some((kind, msg)) = c.pop() {
                                    // Discard stale playback samples while the first echo or
                                    // a backed-up video window is outstanding. Never delay revocation.
                                    if kind == media::AUDIO && !media_ready { continue; }
                                    if kind & c.mask() & announced != 0 && (kind != media::TEXT ||
                                        pad.is_some_and(|p| p.snapshot().enabled != 0)) {
                                        viewing.channel.send(msg, media::MEDIA_CAP).await?;
                                    }
                                }
                            }
                            _ = hbb_common::tokio::time::sleep_until(wakeup), if pad.is_some() => {
                                let now = Instant::now();
                                if liveness.expired(now) {
                                    flow.fail(delivery::LOST_ECHO);
                                    if let Some(pad) = pad { pad.disable(59); }
                                    bail!("encrypted transport liveness timed out");
                                }
                                if let Some(pulse) = liveness.probe(now) {
                                    next_probe = now + LIVENESS_PROBE;
                                    flow.probe();
                                    if !pad.is_some_and(input_pad::InputPad::blackholed) {
                                        let mut msg = Message::new();
                                        msg.set_test_delay(pulse);
                                        viewing.channel.send(msg, CONTROL_CAP).await
                                            .inspect_err(|_| flow.fail(delivery::PROBE_FAILED))?;
                                    }
                                }
                            }
                            input = viewing.channel.read() => {
                                let input = input.inspect_err(|_| flow.fail(delivery::READ_FAILED))?;
                                if liveness.expired(Instant::now()) {
                                    flow.fail(delivery::LOST_ECHO);
                                    if let Some(pad) = pad { pad.disable(59); }
                                    bail!("encrypted transport liveness timed out");
                                }
                                viewing.ensure_live()?;
                                if pad.is_some_and(input_pad::InputPad::blackholed) { continue; }
                                match input.union {
                                    Some(message::Union::TestDelay(delay)) if delay.from_client => {
                                        let mut msg = Message::new();
                                        msg.set_test_delay(delay);
                                        viewing.channel.send(msg, CONTROL_CAP).await?;
                                    }
                                    Some(message::Union::TestDelay(delay)) => {
                                        if let Some(rtt) = liveness.reply(&delay) { flow.echo(rtt); }
                                    }
                                    Some(message::Union::Misc(m)) if m.has_close_reason() => return Ok(()),
                                    Some(message::Union::Misc(m)) if m.has_option() => {
                                        if let Some(c) = channels {
                                            remote = media::remote_mask(remote, m.option());
                                            c.peer(remote);
                                        }
                                    }
                                    Some(message::Union::Clipboard(clip)) if announced & media::TEXT != 0 => {
                                        if let Some(c) = channels { c.receive(clip); }
                                    }
                                    Some(message::Union::MultiClipboards(list)) if announced & media::TEXT != 0 => {
                                        if let Some(c) = channels {
                                            c.receive_list(list.clipboards);
                                        }
                                    }
                                    Some(message::Union::MouseEvent(e)) if !view_only => {
                                        if let Some(pad) = pad { pad.mouse(e); }
                                    }
                                    Some(message::Union::KeyEvent(e)) if !view_only => {
                                        if let Some(pad) = pad {
                                            let text = channels.and_then(media::Channels::clipboard_state);
                                            pad.authorized_key(e, text.map(|(revision, _)| revision));
                                        }
                                    }
                                    _ => {}
                                }
                            }
                        }
                    }
                }).await?
            } => result,
        }
    }

    async fn approve_primary_capture(mut self, width: i32, height: i32) -> ResultType<Viewing<S>> {
        ensure!(!self.files && Instant::now() < self.until, "invalid screen approval");
        if let Some(limit) = self.standby {
            ensure!(self.trusted && limit.valid(), "trusted session expired");
        }
        ensure!(
            (1..=4096).contains(&width) && (1..=4096).contains(&height),
            "invalid capture size"
        );
        let mut login = LoginResponse::new();
        login.set_peer_info(PeerInfo {
            username: "HarmonyOS PC".to_owned(),
            hostname: "芝麻远控 · 鸿蒙 PC".to_owned(),
            platform: "HarmonyOS".to_owned(),
            version: HOST_VERSION.to_owned(),
            displays: vec![DisplayInfo {
                width,
                height,
                name: "Primary".to_owned(),
                online: true,
                ..Default::default()
            }],
            encoding: MessageField::some(SupportedEncoding {
                h264: true,
                ..Default::default()
            }),
            ..Default::default()
        });
        if let Some(enrollment) = self.enrollment.take() {
            let token = enrollment.issue()?;
            login.trusted_device_v2_supported = true;
            login.trusted_device_v2_token = token.to_vec().into();
        }
        let mut msg = Message::new();
        msg.set_login_response(login);
        self.channel.send(msg, CONTROL_CAP).await?;
        Ok(Viewing {
            channel: self.channel,
            until: self.standby.map(|limit| limit.until).into_iter()
                .chain(self.duration.map(|duration| Instant::now() + duration)).min(),
            standby: self.standby,
            needs_keyframe: true,
        })
    }
}

async fn within_session<F: std::future::Future>(
    end: Option<Instant>, work: F,
) -> Result<F::Output, hbb_common::tokio::time::error::Elapsed> {
    match end {
        Some(end) => hbb_common::tokio::time::timeout_at(end, work).await,
        None => Ok(work.await),
    }
}

async fn input_permission_changed(
    rx: &mut Option<hbb_common::tokio::sync::watch::Receiver<bool>>,
) -> bool {
    if let Some(rx) = rx {
        if rx.changed().await.is_ok() {
            return *rx.borrow_and_update();
        }
    }
    std::future::pending().await
}

impl<S: TcpStreamTrait> Viewing<S> {
    async fn permission(&mut self, permission: Permission, enabled: bool) -> ResultType<()> {
        let mut misc = Misc::new();
        misc.set_permission_info(PermissionInfo {
            permission: permission.into(),
            enabled,
            ..Default::default()
        });
        let mut msg = Message::new();
        msg.set_misc(misc);
        self.channel.send(msg, CONTROL_CAP).await
    }
    fn ensure_live(&self) -> ResultType<()> {
        ensure!(self.until.is_none_or(|end| Instant::now() < end), "session expired");
        if let Some(limit) = self.standby {
            ensure!(limit.valid(), "trusted session expired");
        }
        Ok(())
    }
    /// Send one Annex-B access unit; the first IDR must include SPS and PPS.
    async fn send_h264(&mut self, data: Vec<u8>, key: bool, pts_ms: i64) -> ResultType<()> {
        self.ensure_live()?;
        ensure!(
            data.len() <= VIDEO_CAP - 128 && pts_ms >= 0,
            "invalid video access unit"
        );
        let (idr, sps, pps) = annex_b_markers(&data)?;
        ensure!(idr == key, "invalid keyframe flag");
        if self.needs_keyframe {
            ensure!(idr && sps && pps, "initial IDR needs SPS and PPS");
        }
        let mut video = VideoFrame::new();
        video.set_h264s(EncodedVideoFrames {
            frames: vec![EncodedVideoFrame {
                data: data.into(),
                key,
                pts: pts_ms,
                ..Default::default()
            }],
            ..Default::default()
        });
        let mut msg = Message::new();
        msg.set_video_frame(video);
        // Disarm before awaiting: abandoned/failed writes cannot retry a partial frame.
        let until = self.until;
        self.until = Some(Instant::now());
        within_session(
            until,
            self.channel.send(msg, VIDEO_CAP),
        )
        .await??;
        self.until = until;
        self.needs_keyframe = false;
        Ok(())
    }
}

fn annex_b_markers(data: &[u8]) -> ResultType<(bool, bool, bool)> {
    ensure!(
        data.starts_with(&[0, 0, 1]) || data.starts_with(&[0, 0, 0, 1]),
        "expected Annex-B video"
    );
    let mut flags = (false, false, false);
    for i in 0..data.len().saturating_sub(2) {
        if data[i..].starts_with(&[0, 0, 1]) {
            let nalu = *data.get(i + 3).context("empty NAL")?;
            ensure!(nalu & 0x80 == 0 && nalu & 31 != 0, "invalid NAL header");
            match nalu & 31 {
                5 => flags.0 = true,
                7 => flags.1 = true,
                8 => flags.2 = true,
                _ => {}
            }
        }
    }
    Ok(flags)
}

#[cfg(test)]
mod tests;
