//! Peer handshake only. The ID server has a distinct key-exchange protocol.
use super::{create_symmetric_key_msg, emit_event, secretbox, IdPk, PublicKey};
use curve25519_dalek::montgomery::MontgomeryPoint;
use hbb_common::{bail, protobuf::UnknownValueRef, tcp::Encrypt, ResultType};
use zeroize::Zeroize;

// The vendored schema predates KX. These fields are inside the signed IdPk
// and the peer PublicKey response, NOT the server's rendezvous KeyExchange.
const OFFER: u32 = 4;
const PICK: u32 = 3;
const V1: u32 = 1;

#[derive(Default)]
pub(super) struct Negotiation {
    // Survives the one permitted transport retry, never a different session.
    v1_required: bool,
}

pub(super) struct Prepared {
    pub response: PublicKey,
    pub cipher: Option<Encrypt>,
    pub mode: &'static str,
}

// RustDesk signs the data-channel DTLS certificate fingerprint in IdPk field 3.
// An authenticated identity must be bound to this channel before responding.
pub(super) fn verify_dtls(identity: &IdPk, actual: Option<&str>) -> ResultType<()> {
    let mut fields = identity
        .special_fields
        .unknown_fields()
        .iter()
        .filter(|(id, _)| *id == 3);
    if let (Some((_, UnknownValueRef::LengthDelimited(signed))), None, Some(fp)) =
        (fields.next(), fields.next(), actual)
    {
        if !fp.is_empty() && signed == fp.as_bytes() {
            return Ok(());
        }
    }
    emit_event("rv_diag phase=peer_kx outcome=rejected reason=dtls_binding");
    bail!("peer DTLS identity not verified")
}

fn version(identity: &IdPk) -> ResultType<u32> {
    let mut values = identity
        .special_fields
        .unknown_fields()
        .iter()
        .filter(|(field, _)| *field == OFFER);
    match (values.next(), values.next()) {
        (None, None) => Ok(0),
        (Some((_, UnknownValueRef::Varint(value))), None) if value <= u32::MAX as u64 => {
            Ok(value as u32)
        }
        _ => {
            emit_event("rv_diag phase=peer_kx outcome=rejected reason=malformed_offer");
            bail!("invalid signed key exchange version")
        }
    }
}

impl Negotiation {
    /// Only called after both signatures and the expected ID have been checked.
    pub fn prepare(&mut self, identity: &IdPk, dtls: bool) -> ResultType<Prepared> {
        let advertised = version(identity)?;
        if self.v1_required && (advertised == 0 || dtls) {
            emit_event("rv_diag phase=peer_kx outcome=rejected reason=version_changed");
            bail!("peer key exchange downgraded on retry");
        }
        let split = !dtls && advertised >= V1;
        self.v1_required |= split;
        let Some(peer_key) = super::get_pk(&identity.pk) else {
            emit_event("rv_diag phase=peer_kx outcome=rejected reason=invalid_key_length");
            bail!("invalid peer public key length");
        };
        // Match the host's public-key validation before using the SalsaBox provider.
        if MontgomeryPoint(peer_key).mul_clamped([0x58; 32]).to_bytes() == [0; 32] {
            emit_event("rv_diag phase=peer_kx outcome=rejected reason=invalid_key");
            bail!("invalid peer ephemeral key");
        }
        let (asymmetric_value, symmetric_value, mut root) = create_symmetric_key_msg(peer_key);
        if symmetric_value.len() != secretbox::KEYBYTES + secretbox::MACBYTES {
            root.0.zeroize();
            emit_event("rv_diag phase=peer_kx outcome=rejected reason=seal");
            bail!("session key envelope failed");
        }
        let mut response = PublicKey {
            asymmetric_value,
            symmetric_value,
            ..Default::default()
        };
        let (cipher, mode) = if split {
            response
                .special_fields
                .mut_unknown_fields()
                .add_varint(PICK, V1.into());
            let keys =
                Encrypt::initiator_v1(root, &response.asymmetric_value, &peer_key, advertised)?;
            (Some(keys), "v1")
        } else if dtls {
            // The official WebRTC path already has a DTLS record layer.
            root.0.zeroize();
            (None, "dtls")
        } else {
            (Some(Encrypt::new(root)), "legacy")
        };
        Ok(Prepared {
            response,
            cipher,
            mode,
        })
    }
}
