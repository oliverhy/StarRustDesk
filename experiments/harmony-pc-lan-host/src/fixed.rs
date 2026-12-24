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

// V2 preserves the original 186-byte identity prefix. Five slots hold
// verifier, expiry, bound IP and a display-only peer suffix. A v1 record
// migrates on the next write, without changing its original trust binding.
const ID: Range<usize> = 1..10;
const UUID: Range<usize> = 10..26;
const SIGN: Range<usize> = 26..90;
const SALT: Range<usize> = 90..114;
const VERIFIER: Range<usize> = 114..146;
const SLOT: usize = 48;
const SLOTS: usize = 5;
const FIRST: usize = 146;
const OPTIONS: usize = FIRST + SLOT * SLOTS;
const LEN: usize = OPTIONS + 2;
// v3 keeps the old record size and all trust slots. Older apps reject
// unknown versions instead of silently ignoring an approval/scope choice.
const POLICY: usize = OPTIONS + 1;
const LAN: u8 = 1;
const MODE: u8 = 0b110;
const LIMIT: u8 = 0b111000;
const RESUME: u8 = 0b1000000;
// Only an explicit, local opt-in writes v4. Never interpret a reserved bit
// in a v1-v3 record as consent. The identity and all five slots stay in place.
const TRUSTED_CONTROL: u8 = 0x80;
const MINUTES: [u64; 6] = [0, 10, 30, 60, 120, 240];

#[derive(Debug, Copy, Clone, Eq, PartialEq, Default)]
pub(super) enum Approval {
    #[default]
    PasswordAndClick, // Existing installations retain the stricter default.
    Password,
    Click,
    Either,
}

fn valid_policy(version: u8, bits: u8) -> bool {
    (version == 4) == (bits & TRUSTED_CONTROL != 0)
        && (version != 4 || (bits & MODE) != (2 << 1))
        && ((bits & LIMIT) >> 3) < MINUTES.len() as u8
}
#[cfg(test)]
const UNTIL: Range<usize> = 178..186;
static STORAGE: std::sync::Mutex<()> = std::sync::Mutex::new(());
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
    pub temporary: Option<super::PairingCode>,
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
                raw[0] = 2;
                raw[OPTIONS] = 8;
                raw[SALT].copy_from_slice(super::random_text(16).as_bytes());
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
                matches!(raw[0], 1..=4)
                    && raw[ID].iter().all(u8::is_ascii_digit)
                    && raw[1] != b'0'
                    && std::str::from_utf8(&raw[SALT])?.is_ascii()
                    && (raw[VERIFIER].iter().any(|b| *b != 0) || raw[0] >= 2)
                    && (raw[0] != 1 || raw[186..].iter().all(|b| *b == 0))
                    && (raw[0] == 1 || (matches!(raw[OPTIONS], 0 | 6 | 8 | 10) &&
                        (if raw[0] == 2 { raw[POLICY] <= 1 } else { valid_policy(raw[0], raw[POLICY]) })
                        && (raw[OPTIONS] > 0 || raw[VERIFIER].iter().any(|b| *b != 0)))),
                "invalid host record"
            ),
            _ => hbb_common::anyhow::bail!("secure storage unavailable"),
        }
        // Keep the persisted bytes unchanged until an explicit write: enrollment
        // compares them against the vault before accepting a late capture.
        Ok(Some(Self { server, raw }))
    }

    fn save(&mut self) -> ResultType<()> {
        if self.raw[0] == 1 {
            self.raw[OPTIONS] = 8;
            self.raw[0] = 2;
        }
        if self.raw[0] == 4 && (!self.enrolled() || self.mode() == Approval::Click) {
            self.clear_trusted_control();
        }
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
        self.raw[FIRST..OPTIONS].zeroize();
        self.save()
    }
    pub fn permanent(&self) -> bool {
        self.raw[VERIFIER].iter().any(|v| *v != 0)
    }
    pub fn otp_len(&self) -> usize {
        if self.raw[0] == 1 { 8 } else { self.raw[OPTIONS] as usize }
    }
    pub fn lan_only(&self) -> bool { self.raw[POLICY] & LAN != 0 }
    pub(super) fn trusted_policy(&self) -> bool {
        self.raw[0] == 4 && self.raw[POLICY] & TRUSTED_CONTROL != 0
    }
    pub(super) fn trusted_control(&self) -> bool {
        self.trusted_policy() && self.mode() != Approval::Click && self.enrolled()
    }
    fn clear_trusted_control(&mut self) {
        self.raw[POLICY] &= !TRUSTED_CONTROL;
        if self.raw[0] == 4 { self.raw[0] = 3; }
    }
    pub(super) fn mode(&self) -> Approval {
        match (self.raw[POLICY] & MODE) >> 1 {
            1 => Approval::Password,
            2 => Approval::Click,
            3 => Approval::Either,
            _ => Approval::PasswordAndClick,
        }
    }
    pub(super) fn duration(&self) -> Option<super::Duration> {
        let minutes = MINUTES[((self.raw[POLICY] & LIMIT) >> 3) as usize];
        (minutes > 0).then(|| super::Duration::from_secs(60 * minutes))
    }
    fn set_policy(&mut self, mask: u8, value: u8) -> ResultType<()> {
        if self.raw[0] == 1 { self.raw[OPTIONS] = 8; }
        self.raw[POLICY] = (self.raw[POLICY] & !mask) | value;
        if self.mode() == Approval::Click { self.clear_trusted_control(); }
        self.raw[0] = if self.raw[POLICY] & TRUSTED_CONTROL != 0 { 4 } else { 3 };
        ensure!(valid_policy(self.raw[0], self.raw[POLICY]), "invalid host policy");
        self.save()
    }
    fn slot(&self, i: usize) -> &[u8] {
        &self.raw[FIRST+i*SLOT..FIRST+(i+1)*SLOT]
    }
    fn remaining(&self, index: usize) -> u64 {
        let record = self.slot(index);
        let clock = now();
        let expiry = u64::from_be_bytes(record[32..40].try_into().unwrap_or_default());
        let left = expiry.saturating_sub(clock);
        if self.permanent() && clock > 0 && left <= TRUST_SECONDS && record[..32].iter().any(|x| *x != 0) {
            left
        } else { 0 }
    }
    pub(super) fn enrolled(&self) -> bool { self.remaining_trust() > 0 }
    pub(super) fn has_space(&self) -> bool { (0..SLOTS).any(|i| self.remaining(i) == 0) }
    pub(super) fn remaining_trust(&self) -> u64 {
        (0..SLOTS).map(|i| self.remaining(i)).max().unwrap_or(0)
    }
    pub(super) fn known_address(&self, ip: Ipv4Addr) -> bool {
        (0..SLOTS).any(|i| self.remaining(i) > 0 && self.slot(i)[40..44] == ip.octets())
    }
    pub(super) fn trust_deadline(&self, index: usize) -> Option<TrustDeadline> {
        if self.remaining(index) == 0 { return None; }
        let end = u64::from_be_bytes(self.slot(index)[32..40].try_into().ok()?);
        let expires = UNIX_EPOCH.checked_add(super::Duration::from_secs(end))?;
        let until = super::Instant::now().checked_add(expires.duration_since(SystemTime::now()).ok()?)?;
        let limit = TrustDeadline { until, expires };
        limit.valid().then_some(limit)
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
    pub fn matched(&self, token: &[u8], peer: &str, ip: Ipv4Addr) -> Option<usize> {
        if token.len() != 32 || !valid_trusted_peer(peer) { return None; }
        let tag = self.binding(token, peer, ip);
        (0..SLOTS).find(|&i| self.remaining(i) > 0 && bool::from(tag.ct_eq(&self.slot(i)[..32])))
    }
    #[cfg(test)]
    fn trusts(&self, token: &[u8], peer: &str, ip: Ipv4Addr) -> bool {
        self.matched(token, peer, ip).is_some()
    }
}

pub(crate) fn valid_peer(peer: &str) -> bool {
    !peer.is_empty()
        && peer.len() <= 64
        && peer
            .bytes()
            .all(|b| b.is_ascii_alphanumeric() || matches!(b, b'-' | b'_'))
}

// Official RustDesk can qualify the controller ID with its home server.
// The suffix is opaque identity data, NOT a destination or an alias. Keep it
// byte-for-byte in the existing credential binding; never match by prefix.
pub(crate) fn valid_trusted_peer(peer: &str) -> bool {
    let Some((id, suffix)) = peer.split_once('@') else { return valid_peer(peer) };
    if !valid_peer(id) || suffix.len() > 259 { return false; }
    let name = match suffix.split_once(':') {
        Some((name, port)) if port.len() <= 5 && port.bytes().all(|b| b.is_ascii_digit())
            && port.parse::<u16>().is_ok_and(|n| n > 0) => name,
        Some(_) => return false,
        None => suffix,
    };
    !name.is_empty() && name.len() <= 253 && name.split('.').all(|label|
        !label.is_empty() && label.len() <= 63 && !label.starts_with('-') &&
        !label.ends_with('-') && label.bytes().all(|b| b.is_ascii_alphanumeric() || b == b'-'))
}

// Used only by the local confirmation screen and the display field of a slot.
// Plain IDs keep their original encoding. 20000 marks a qualified ID; don't
// expose the server name or persist anything except the flag and last digits.
pub(crate) fn display_peer(peer: &str) -> u32 {
    if !valid_trusted_peer(peer) { return 0; }
    let (id, marker) = peer.split_once('@').map_or((peer, 0), |(id, _)| (id, 20_000));
    marker + id.parse::<u64>().map(|n| (n % 10_000) as u32 + 1).unwrap_or(0)
}

pub(crate) struct Enrollment {
    pub account: Account,
    pub peer: String,
    pub ip: Ipv4Addr,
}

impl Enrollment {
    // Called once, only when both local consent and OS capture have succeeded.
    pub fn issue(mut self) -> ResultType<Zeroizing<Vec<u8>>> {
        ensure!(valid_trusted_peer(&self.peer) && now() > 0, "invalid enrollment");
        let mut token = Zeroizing::new(vec![0; 32]);
        OsRng.fill_bytes(&mut token);
        let tag = self.account.binding(&token, &self.peer, self.ip);
        // A late capture callback must never resurrect a revoked password or token.
        let _guard = STORAGE.lock().map_err(|_| hbb_common::anyhow::anyhow!("storage lock"))?;
        let mut latest = Zeroizing::new([0; LEN]);
        ensure!(vault(&self.account.server.scope, &mut latest, false) == 0 &&
            bool::from(latest[..].ct_eq(&self.account.raw[..])) && self.account.permanent(), "profile changed");
        // A new first pairing must not revive a policy from expired slots.
        if !self.account.enrolled() { self.account.clear_trusted_control(); }
        let index = (0..SLOTS).find(|i| self.account.remaining(*i) == 0).context("trust list full")?;
        let start = FIRST + index * SLOT;
        let record = &mut self.account.raw[start..start+SLOT];
        record[..32].copy_from_slice(&tag);
        record[32..40].copy_from_slice(&(now() + TRUST_SECONDS).to_be_bytes());
        record[40..44].copy_from_slice(&self.ip.octets());
        let tail = display_peer(&self.peer);
        record[44..].copy_from_slice(&tail.to_be_bytes());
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

// UI sees an ID, policy and limited trust metadata, never the verifier, key or token.
pub fn profile(server: Server, action: u32, password: &[u8]) -> ResultType<i64> {
    if action == 4 {
        return Ok(i64::from(u32::from_be_bytes(server.scope[..4].try_into()?)));
    }
    if action == 1 && !valid_password(password) {
        return Ok(-3);
    }
    let _guard = STORAGE.lock().map_err(|_| hbb_common::anyhow::anyhow!("storage lock"))?;
    let Some(mut a) = Account::load(server, action == 1 || action == 6)? else {
        return Ok(0);
    };
    match action {
        0 => (),
        1 => a.password(password)?,
        2 => a.forget()?,
        6 => {
            if !a.permanent() { a.save()?; }
        }
        7 => return Ok(a.otp_len() as i64 + 100 * i64::from(a.permanent()) + 1000 * i64::from(a.lan_only())),
        8 => return Ok(i64::from((a.raw[POLICY] & !TRUSTED_CONTROL) >> 1)
            + 64 * i64::from(a.trusted_control())),
        10..=14 => {
            let i = (action-10) as usize;
            let remaining = a.remaining(i);
            if remaining == 0 { return Ok(0); }
            return Ok((remaining.div_ceil(86400) * 100000 + u32::from_be_bytes(a.slot(i)[44..].try_into()?) as u64) as i64);
        }
        // Stable, non-secret enrollment details for the device list. Never
        // expose the stored address or a token-derived value to ArkUI.
        15..=19 => {
            let i = (action - 15) as usize;
            if a.remaining(i) == 0 { return Ok(0); }
            let slot = a.slot(i);
            let expiration = u64::from_be_bytes(slot[32..40].try_into()?);
            let ip = Ipv4Addr::from(<[u8; 4]>::try_from(&slot[40..44])?);
            let network = if ip.is_unspecified() { 0 } else if ip.is_private() { 1 } else { 2 };
            return Ok((expiration.saturating_sub(TRUST_SECONDS) * 10 + network) as i64);
        }
        20..=24 => {
            let start = FIRST + (action-20) as usize * SLOT;
            ensure!(a.remaining((action-20) as usize) > 0, "trust no longer active");
            a.raw[start..start+SLOT].zeroize();
            a.save()?;
        }
        41 => {
            ensure!(a.permanent() && a.otp_len() != 0, "no temporary login method");
            a.raw[POLICY] &= !RESUME;
            a.raw[VERIFIER].zeroize();
            a.raw[SALT].copy_from_slice(super::random_text(16).as_bytes());
            a.forget()?;
        }
        40 | 46 | 48 | 50 => {
            ensure!(action != 40 || a.permanent(), "no remaining login method");
            if a.raw[0] == 1 { a.raw[0] = 2; }
            a.raw[OPTIONS] = (action - 40) as u8;
            a.save()?;
        }
        51 | 52 => a.set_policy(LAN, (action - 51) as u8)?,
        60..=63 => a.set_policy(MODE, ((action - 60) as u8) << 1)?,
        70..=75 => a.set_policy(LIMIT, ((action - 70) as u8) << 3)?,
        80 | 81 => a.set_policy(RESUME, if action == 81 { RESUME } else { 0 })?,
        82 => a.set_policy(TRUSTED_CONTROL, 0)?,
        83 => {
            ensure!(a.permanent() && a.enrolled() && a.mode() != Approval::Click,
                "paired controller and password verification required");
            a.set_policy(TRUSTED_CONTROL, TRUSTED_CONTROL)?;
        }
        _ => hbb_common::anyhow::bail!("bad operation"),
    }
    Ok(a.id().parse::<i64>().context("invalid id")? * 10 + i64::from(a.enrolled()))
}

#[cfg(test)]
mod tests {
    #[test]
    fn migration_keeps_legacy_token_and_scopes_new_slots() {
        use super::*;
        let srv = || Server::parse("migration.example", &base64::encode([55; 32], base64::Variant::Original)).unwrap();
        let load = || Account::load(srv(), false).unwrap().unwrap();
        let op = |action| profile(srv(), action, b"").unwrap();
        let id = op(6);
        assert!(id > 0);
        assert_eq!(op(7), 8);
        assert!(profile(srv(), 40, b"").is_err());
        assert_eq!(profile(srv(), 1, b"fixture-code42").unwrap(), id);
        let ip = Ipv4Addr::new(192, 168, 1, 10);
        let issue = |peer: &str| Enrollment { account: load(), peer: peer.to_owned(), ip }.issue().unwrap();
        let first = issue("legacy");
        let mut old = load();
        old.raw[0] = 1;
        old.raw[186..].fill(0);
        assert_eq!(vault(&old.server.scope, &mut old.raw, true), 0);
        assert_eq!(op(7), 108);
        assert_eq!(op(50), id + 1);
        assert_eq!(op(7), 110);
        assert!(load().trusts(&first, "legacy", ip));
        let second = issue("123456789");
        assert_eq!(op(11) % 100000, 6790);
        assert_eq!(op(16) % 10, 1);
        assert!((op(16) / 10 - now() as i64).abs() < 10);
        op(83);
        let late = Enrollment { account: load(), peer: "late".into(), ip };
        assert_eq!(op(20), id + 1);
        assert!(load().trusted_control());
        assert!(late.issue().is_err());
        assert!(!load().trusts(&first, "legacy", ip));
        assert!(load().trusts(&second, "123456789", ip));
        assert_eq!(op(10), 0);
        op(52);
        op(40);
        assert_eq!(op(7), 1100);
        assert!(profile(srv(), 41, b"").is_err());
        assert!(load().trusts(&second, "123456789", ip));
        assert_eq!(op(21), id);
        assert_eq!(op(8) & 64, 0);
        assert_eq!(op(16), 0);
        let third = issue("test-device");
        assert!(!load().trusted_control());
        op(48);
        assert_eq!(op(41), id);
        assert_eq!(op(7), 1008);
        assert!(!load().permanent() && !load().enrolled());
        assert!(!load().trusts(&third, "test-device", ip));
        assert!(profile(srv(), 41, b"").is_err());
        assert_eq!(op(0), id);
    }

    #[test]
    fn v2_migration_and_policy_changes_preserve_identity_scope_and_verification() {
        use super::*;
        let srv = || Server::parse("policy.example", &base64::encode([57; 32], base64::Variant::Original)).unwrap();
        let load = || Account::load(srv(), false).unwrap().unwrap();
        let op = |action| profile(srv(), action, b"").unwrap();
        let identity = profile(srv(), 1, b"policy-fixture42").unwrap();
        let mut previous = load();
        previous.raw[POLICY] = LAN;
        previous.save().unwrap();
        let ip = Ipv4Addr::new(192,168,2,6);
        let token = Enrollment { account: load(), peer: "fixture".into(), ip }.issue().unwrap();
        assert_eq!(load().raw[0], 2);
        assert_eq!(op(8), 0);
        assert_eq!(load().mode(), Approval::PasswordAndClick);
        assert_eq!(load().duration(), None);
        for (n, mode) in [Approval::PasswordAndClick, Approval::Password, Approval::Click, Approval::Either].iter().enumerate() {
            assert_eq!(op(60 + n as u32), identity + 1);
            assert_eq!(load().mode(), *mode);
            for (m, minutes) in MINUTES.into_iter().enumerate() {
                op(70 + m as u32);
                op(81);
                let stored = load();
                assert_eq!(stored.raw[0], 3);
                assert_eq!(op(8), (32 + 4*m + n) as i64);
                assert_eq!(stored.duration().map_or(0, |d| d.as_secs()), minutes*60);
                assert_eq!(stored.uuid(), previous.uuid());
                assert_eq!(stored.expected("fresh"), previous.expected("fresh"));
                assert!(stored.trusts(&token, "fixture", ip));
                assert!(stored.lan_only());
                op(80);
                assert_eq!(op(8), (4*m + n) as i64);
            }
        }
        op(81);
        let settings = op(8);
        assert_eq!(op(83), identity + 1);
        assert_eq!(op(8), settings | 64);
        assert!(load().trusted_control() && load().trusts(&token, "fixture", ip));
        op(82);
        assert_eq!(op(8), settings);
        assert!(load().trusts(&token, "fixture", ip));
        op(83);
        op(62);
        assert!(!load().trusted_control() && load().trusts(&token, "fixture", ip));
        assert!(profile(srv(), 83, b"").is_err());
        op(60);
        assert_eq!(op(8) & 64, 0);
        op(83);
        op(41);
        assert_eq!(op(8) & 64, 0);
        assert!(profile(srv(), 83, b"").is_err());
        assert!(!load().permanent() && !load().enrolled());
        assert_eq!(op(8) & 32, 0);
        let mut broken = load();
        for invalid in [48, 56, 128, 255] {
            broken.raw[POLICY] = invalid;
            assert_eq!(vault(&broken.server.scope, &mut broken.raw, true), 0);
            assert!(Account::load(srv(), true).is_err());
        }
    }

    #[test]
    fn expiration_and_password_changes_do_not_regrant_control_on_pairing() {
        use super::*;
        let srv = || Server::parse("renew.example", &base64::encode([58; 32], base64::Variant::Original)).unwrap();
        let load = || Account::load(srv(), false).unwrap().unwrap();
        let enroll = || Enrollment { account: load(), peer: "fixture".into(), ip: [192,168,2,6].into() }.issue().unwrap();
        let id = profile(srv(), 1, b"before-test42").unwrap();
        let _first = enroll();
        assert_eq!(profile(srv(), 83, b"").unwrap(), id + 1);
        let mut old = load();
        old.raw[UNTIL].copy_from_slice(&now().saturating_sub(1).to_be_bytes());
        assert_eq!(vault(&old.server.scope, &mut old.raw, true), 0);
        assert!(!load().trusted_control());
        let _second = enroll();
        assert!(!load().trusted_policy());
        profile(srv(), 83, b"").unwrap();
        assert_eq!(profile(srv(), 1, b"after-test-42").unwrap(), id);
        let _third = enroll();
        assert!(!load().trusted_policy());
    }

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
