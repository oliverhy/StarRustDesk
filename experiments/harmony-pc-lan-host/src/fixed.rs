//! The controller never supplies an address for the ID service. Only the
//! explicitly configured self-hosted endpoint and pinned server key are used.
use super::{base64, ensure, sign, Digest, OsRng, ResultType, Sha256};
use hbb_common::{
    anyhow::Context,
    rand::{Rng, RngCore},
};
use std::{
    net::Ipv4Addr,
    ops::Range,
    time::{SystemTime, UNIX_EPOCH},
};
use subtle::ConstantTimeEq;
use zeroize::{Zeroize, Zeroizing};

pub(crate) struct Server {
    pub name: String,
    pub port: u16,
    scope: [u8; 32],
}

impl Server {
    pub fn parse(addr: &str, key: &str) -> ResultType<Self> {
        let (name, port) = match addr.split_once(':') {
            Some((n, p)) if p.bytes().all(|b| b.is_ascii_digit()) => (n, p.parse::<u16>()?),
            None => (addr, 21116),
            _ => hbb_common::anyhow::bail!("invalid configured host"),
        };
        ensure!(
            port > 0
                && !name.is_empty()
                && name.len() <= 253
                && name.split('.').all(|s| !s.is_empty()
                    && s.len() <= 63
                    && !s.starts_with('-')
                    && !s.ends_with('-')
                    && s.bytes().all(|b| b.is_ascii_alphanumeric() || b == b'-')),
            "invalid configured host"
        );
        let pk = base64::decode(key, base64::Variant::Original)
            .map_err(|_| hbb_common::anyhow::anyhow!("pin required"))?;
        ensure!(pk.len() == 32 && pk.iter().any(|v| *v != 0), "invalid pin");
        let name = name.to_ascii_lowercase();
        let mut hash = Sha256::new();
        hash.update(b"sesame.host.fixed.v1:");
        hash.update(format!("{name}:{port}"));
        hash.update(pk);
        Ok(Self {
            name,
            port,
            scope: hash.finalize().into(),
        })
    }
}

// Version, numeric id, UUID, signing key pair, password salt and RustDesk
// first-stage verifier, one trusted controller verifier and expiry. The
// verifier is a password equivalent and never leaves secure storage in UI.
const ID: Range<usize> = 1..10;
const UUID: Range<usize> = 10..26;
const SIGN: Range<usize> = 26..90;
const SALT: Range<usize> = 90..114;
const VERIFIER: Range<usize> = 114..146;
const TRUST: Range<usize> = 146..178;
const UNTIL: Range<usize> = 178..186;
const LEN: usize = 186;
const TRUST_SECONDS: u64 = 30 * 86400;

// Retain deadlines, not the password verifier or trust credential. Clock
// rollback cannot extend a live grant; a jump past expiration ends it.
#[derive(Clone, Copy)]
pub(super) struct TrustDeadline {
    pub(super) until: super::Instant,
    expires: SystemTime,
}

impl TrustDeadline {
    pub(super) fn valid(self) -> bool {
        self.until > super::Instant::now()
            && self.expires.duration_since(SystemTime::now()).is_ok_and(|left| {
                !left.is_zero() && left <= super::Duration::from_secs(TRUST_SECONDS)
            })
    }
}

pub(crate) struct Account {
    pub server: Server,
    raw: Zeroizing<[u8; LEN]>,
}

pub(crate) struct LoginProfile {
    pub account: Account,
    pub controller: Ipv4Addr,
    pub trusted_only: bool,
}

#[cfg(target_env = "ohos")]
fn vault(scope: &[u8; 32], raw: &mut [u8; LEN], save: bool) -> i32 {
    extern "C" {
        fn pc_host_record(scope: *const u8, data: *mut u8, size: usize, save: bool) -> i32;
    }
    unsafe { pc_host_record(scope.as_ptr(), raw.as_mut_ptr(), LEN, save) }
}

#[cfg(all(not(target_env = "ohos"), not(test)))]
fn vault(_: &[u8; 32], _: &mut [u8; LEN], _: bool) -> i32 {
    -1
}

#[cfg(all(not(target_env = "ohos"), test))]
fn vault(scope: &[u8; 32], raw: &mut [u8; LEN], save: bool) -> i32 {
    use std::{collections::BTreeMap, sync::Mutex};
    static RECORDS: Mutex<BTreeMap<[u8; 32], [u8; LEN]>> = Mutex::new(BTreeMap::new());
    let mut records = RECORDS.lock().unwrap();
    if save {
        records.insert(*scope, *raw);
        return 0;
    }
    if let Some(v) = records.get(scope) {
        *raw = *v;
        return 0;
    }
    1
}

fn now() -> u64 {
    SystemTime::now()
        .duration_since(UNIX_EPOCH)
        .map(|t| t.as_secs())
        .unwrap_or(0)
}

impl Account {
    pub fn load(server: Server, create: bool) -> ResultType<Option<Self>> {
        let mut raw = Zeroizing::new([0; LEN]);
        match vault(&server.scope, &mut raw, false) {
            1 if create => {
                raw[0] = 1;
                raw[ID].copy_from_slice(
                    OsRng
                        .gen_range(100_000_000u32..1_000_000_000)
                        .to_string()
                        .as_bytes(),
                );
                OsRng.fill_bytes(&mut raw[UUID]);
                let (_, mut secret) = sign::gen_keypair();
                raw[SIGN].copy_from_slice(&secret.0);
                secret.0.zeroize();
            }
            1 => return Ok(None),
            0 => ensure!(
                raw[0] == 1
                    && raw[ID].iter().all(u8::is_ascii_digit)
                    && raw[1] != b'0'
                    && std::str::from_utf8(&raw[SALT])?.is_ascii()
                    && raw[VERIFIER].iter().any(|b| *b != 0),
                "invalid host record"
            ),
            _ => hbb_common::anyhow::bail!("secure storage unavailable"),
        }
        Ok(Some(Self { server, raw }))
    }

    fn save(&mut self) -> ResultType<()> {
        ensure!(
            vault(&self.server.scope, &mut self.raw, true) == 0,
            "profile not saved"
        );
        Ok(())
    }

    pub fn id(&self) -> &str {
        std::str::from_utf8(&self.raw[ID]).unwrap_or_default()
    }
    pub fn uuid(&self) -> &[u8] {
        &self.raw[UUID]
    }
    pub fn signing_key(&self) -> sign::SecretKey {
        let mut key = sign::SecretKey([0; 64]);
        key.0.copy_from_slice(&self.raw[SIGN]);
        key
    }
    pub fn salt(&self) -> &str {
        std::str::from_utf8(&self.raw[SALT]).unwrap_or_default()
    }
    pub fn expected(&self, challenge: &str) -> Zeroizing<[u8; 32]> {
        let mut hash = Sha256::new();
        hash.update(&self.raw[VERIFIER]);
        hash.update(challenge.as_bytes());
        Zeroizing::new(hash.finalize().into())
    }
    fn password(&mut self, password: &[u8]) -> ResultType<()> {
        ensure!(valid_password(password), "weak password");
        let salt = super::random_text(16);
        let mut hash = Sha256::new();
        hash.update(password);
        hash.update(salt.as_bytes());
        let mut verifier = hash.finalize();
        self.raw[SALT].copy_from_slice(salt.as_bytes());
        self.raw[VERIFIER].copy_from_slice(&verifier);
        verifier.as_mut_slice().zeroize();
        self.forget()
    }
    fn forget(&mut self) -> ResultType<()> {
        self.raw[TRUST].zeroize();
        self.raw[UNTIL].zeroize();
        self.save()
    }
    pub(super) fn enrolled(&self) -> bool {
        self.remaining_trust() > 0
    }
    pub(super) fn trust_deadline(&self) -> Option<TrustDeadline> {
        if !self.enrolled() {
            return None;
        }
        let end = u64::from_be_bytes(self.raw[UNTIL].try_into().ok()?);
        let expires = UNIX_EPOCH.checked_add(super::Duration::from_secs(end))?;
        let start = super::Instant::now();
        let until = start.checked_add(expires.duration_since(SystemTime::now()).ok()?)?;
        let limit = TrustDeadline { until, expires };
        limit.valid().then_some(limit)
    }
    pub(super) fn remaining_trust(&self) -> u64 {
        let expires = u64::from_be_bytes(self.raw[UNTIL].try_into().unwrap_or_default());
        let clock = now();
        if clock > 0
            && expires > clock
            && expires - clock <= TRUST_SECONDS
            && self.raw[TRUST].iter().any(|b| *b != 0)
        {
            expires - clock
        } else {
            0
        }
    }
    fn binding(&self, token: &[u8], peer: &str, ip: Ipv4Addr) -> [u8; 32] {
        let mut hash = Sha256::new();
        hash.update(b"sesame.host.v2:");
        hash.update(self.server.scope);
        hash.update(&self.raw[ID]);
        hash.update(&self.raw[VERIFIER]);
        hash.update(ip.octets());
        hash.update(token);
        hash.update(peer.as_bytes());
        hash.finalize().into()
    }
    pub fn trusts(&self, token: &[u8], peer: &str, ip: Ipv4Addr) -> bool {
        self.enrolled()
            && token.len() == 32
            && valid_peer(peer)
            && bool::from(self.binding(token, peer, ip).ct_eq(&self.raw[TRUST]))
    }
}

pub(crate) fn valid_peer(peer: &str) -> bool {
    !peer.is_empty()
        && peer.len() <= 64
        && peer
            .bytes()
            .all(|b| b.is_ascii_alphanumeric() || matches!(b, b'-' | b'_'))
}

pub(crate) struct Enrollment {
    pub account: Account,
    pub peer: String,
    pub ip: Ipv4Addr,
}

impl Enrollment {
    // Called once, only when both local consent and OS capture have succeeded.
    pub fn issue(mut self) -> ResultType<Zeroizing<Vec<u8>>> {
        ensure!(valid_peer(&self.peer) && now() > 0, "invalid enrollment");
        let mut token = Zeroizing::new(vec![0; 32]);
        OsRng.fill_bytes(&mut token);
        let tag = self.account.binding(&token, &self.peer, self.ip);
        self.account.raw[TRUST].copy_from_slice(&tag);
        self.account.raw[UNTIL].copy_from_slice(&(now() + TRUST_SECONDS).to_be_bytes());
        self.account.save()?;
        Ok(token)
    }
}

fn valid_password(p: &[u8]) -> bool {
    (12..=64).contains(&p.len())
        && p.iter().all(u8::is_ascii_graphic)
        && p.iter().any(u8::is_ascii_alphabetic)
        && p.iter().any(u8::is_ascii_digit)
}

// UI sees only an id and an enrollment bit, never the verifier, key or token.
pub fn profile(server: Server, action: u32, password: &[u8]) -> ResultType<i64> {
    if action == 4 {
        return Ok(i64::from(u32::from_be_bytes(server.scope[..4].try_into()?)));
    }
    if action == 1 && !valid_password(password) {
        return Ok(-3);
    }
    let Some(mut a) = Account::load(server, action == 1)? else {
        return Ok(0);
    };
    match action {
        0 => (),
        1 => a.password(password)?,
        2 => a.forget()?,
        _ => hbb_common::anyhow::bail!("bad operation"),
    }
    Ok(a.id().parse::<i64>().context("invalid id")? * 10 + i64::from(a.enrolled()))
}

#[cfg(test)]
mod tests {
    #[test]
    fn standby_lease_requires_both_valid_clocks() {
        use super::*;
        let now = super::super::Instant::now();
        let future = now + std::time::Duration::from_secs(1200);
        let mut limit = TrustDeadline { until: future, expires: UNIX_EPOCH };
        assert!(!limit.valid());
        limit.expires = SystemTime::now() + std::time::Duration::from_secs(1200);
        assert!(limit.valid());
        limit.until = now;
        assert!(!limit.valid());
        limit.until = future;
        limit.expires = SystemTime::now() + std::time::Duration::from_secs(TRUST_SECONDS + 120);
        assert!(!limit.valid());
    }

    use super::*;
    fn server() -> Server {
        Server::parse(
            "example.test",
            &base64::encode([5; 32], base64::Variant::Original),
        )
        .unwrap()
    }
    #[test]
    fn stable_identity_secret_verification_and_revocation() {
        let load = || Account::load(server(), false).unwrap().unwrap();
        assert_eq!(profile(server(), 0, b"").unwrap(), 0);
        assert_eq!(profile(server(), 1, b"short").unwrap(), -3);
        let id = profile(server(), 1, b"fixture-one42").unwrap();
        let a = load();
        let uuid = a.uuid().to_vec();
        let pk = a.signing_key().0[32..].to_vec();
        let h = crate::Hash {
            salt: a.salt().to_owned(),
            challenge: "fresh".into(),
            ..Default::default()
        };
        assert!(bool::from(
            a.expected("fresh")
                .ct_eq(&crate::proof("fixture-one42", &h))
        ));
        assert!(a.expected("other").as_slice() != a.expected("fresh").as_slice());
        let ip = Ipv4Addr::new(192, 168, 2, 9);
        let peer = "fixture".to_owned();
        let token = Enrollment {
            account: a,
            peer: peer.clone(),
            ip,
        }
        .issue()
        .unwrap();
        assert_eq!(profile(server(), 0, b"").unwrap(), id + 1);
        assert!(load().trusts(&token, &peer, ip));
        assert!(!load().trusts(&token, "other", ip));
        assert!(!load().trusts(&token, &peer, Ipv4Addr::LOCALHOST));
        assert!(!load().trusts(&[0; 32], &peer, ip));
        let mut expired = load();
        expired.raw[UNTIL].fill(0);
        assert!(!expired.trusts(&token, &peer, ip));
        assert_eq!(profile(server(), 2, b"").unwrap(), id);
        assert!(!load().trusts(&token, &peer, ip));
        let next = Enrollment {
            account: load(),
            peer: peer.clone(),
            ip,
        }
        .issue()
        .unwrap();
        assert_eq!(profile(server(), 1, b"fixture-two43").unwrap(), id);
        assert!(!load().trusts(&next, &peer, ip));
        assert!(load().signing_key().0[32..] == pk && load().uuid() == uuid);
        let other = Server::parse(
            "example.test",
            &base64::encode([3; 32], base64::Variant::Original),
        )
        .unwrap();
        assert_eq!(profile(other, 0, b"").unwrap(), 0);
        assert!(Server::parse("example.test", "").is_err());
    }
}
