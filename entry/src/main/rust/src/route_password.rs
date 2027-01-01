//! Only a verified encrypted stream can unlock a saved credential from
//! another ID-server address. Neither the old address nor a display name is
//! evidence. Keep the ordinary per-server trust / 2FA namespace separate.
use hbb_common::sha2::{Digest, Sha256};

pub(super) type Identity = [u8; 32];

pub(super) fn identity(peer: &str, authority: &[u8; 32], device: &[u8; 32]) -> Identity {
    let mut digest = Sha256::new();
    digest.update(b"starrustdesk.saved-route.identity.v1\0");
    digest.update(authority);
    digest.update(device);
    digest.update(peer.as_bytes());
    digest.finalize().into()
}

// Stored as a separate, non-syncing Asset secret, never a preference or
// diagnostic. Bind the exact password as well: clearing, replacing or
// restoring an asset must not transfer its authorization to another secret.
pub(super) fn proof(identity: &Identity, password: &[u8]) -> [u8; 64] {
    let mut digest = Sha256::new();
    digest.update(b"starrustdesk.saved-route.proof.v1\0");
    digest.update(identity);
    digest.update(password);
    let mut result = [0; 64];
    const HEX: &[u8; 16] = b"0123456789abcdef";
    for (i, byte) in digest.finalize().iter().enumerate() {
        result[2 * i] = HEX[usize::from(byte >> 4)];
        result[2 * i + 1] = HEX[usize::from(byte & 15)];
    }
    result
}

pub(super) fn valid_alias(alias: &str) -> bool {
    !alias.trim().is_empty() && alias.len() <= 230 && !alias.contains('\0') &&
        !matches!(alias, "__cloud_sync_master_password__" | "__proto__")
}

#[cfg(target_env = "ohos")]
extern "C" {
    fn srd_read_route_assets(alias: *const u8, len: usize, pin: *mut u8, pin_len: usize,
        secret: *mut u8, capacity: usize) -> i32;
}

fn read_assets(alias: &str, pin: &mut [u8; 64], secret: &mut [u8; 512]) -> usize {
    #[cfg(target_env = "ohos")]
    unsafe {
        srd_read_route_assets(alias.as_ptr(), alias.len(), pin.as_mut_ptr(), pin.len(),
            secret.as_mut_ptr(), secret.len()).max(0) as usize
    }
    #[cfg(not(target_env = "ohos"))]
    { let _ = (alias, pin, secret); 0 }
}

fn resolve(alias: &str, identity: &Identity,
    read: impl FnOnce(&str, &mut [u8; 64], &mut [u8; 512]) -> usize) -> Option<Vec<u8>> {
    if !valid_alias(alias) { return None; }
    let mut pin = [0; 64];
    let mut bytes = [0; 512];
    let len = read(alias, &mut pin, &mut bytes);
    let matched = (1..bytes.len()).contains(&len) && !bytes[..len].contains(&0) &&
        proof(identity, &bytes[..len]) == pin;
    let result = matched.then(|| bytes[..len].to_vec());
    bytes.fill(0);
    pin.fill(0);
    result
}

pub(super) async fn load(alias: String, verified: Identity) -> Option<Vec<u8>> {
    tokio::task::spawn_blocking(move || resolve(&alias, &verified, read_assets)).await.ok().flatten()
}

#[cfg(test)]
mod tests {
    use super::*;

    #[test]
    fn routes_are_bound_to_the_authority_device_id_and_current_secret() {
        let id = identity("peer", &[7; 32], &[9; 32]);
        let read = |_: &str, pin: &mut [u8; 64], secret: &mut [u8; 512]| {
            *pin = proof(&id, b"example");
            secret[..7].copy_from_slice(b"example");
            7
        };
        assert_eq!(resolve("row", &id, read).unwrap(), b"example");
        for other in [identity("peer", &[6; 32], &[9; 32]), identity("peer", &[7; 32], &[0; 32]),
            identity("Peer", &[7; 32], &[9; 32])] {
            assert!(resolve("row", &other, read).is_none());
        }
        assert!(resolve("row", &id, |a, p, s| { read(a, p, s); s[0] ^= 1; 7 }).is_none());
        for invalid in ["", "__cloud_sync_master_password__", "a\0b", &"a".repeat(231)] {
            assert!(resolve(invalid, &id, |_, _, _| panic!("invalid alias reached store")).is_none());
        }
        for count in [0, 512, usize::MAX] {
            assert!(resolve("row", &id, |_, _, _| count).is_none());
        }
    }
}
