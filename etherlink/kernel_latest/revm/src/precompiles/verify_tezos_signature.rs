// SPDX-FileCopyrightText: 2026 Nomadic Labs <contact@nomadic-labs.com>
//
// SPDX-License-Identifier: MIT

use alloy_sol_types::{sol, SolInterface, SolValue};
use evm_types::CustomPrecompileError;
use revm::{
    interpreter::{CallInputs, Gas, InterpreterResult},
    primitives::Bytes,
};
use tezos_crypto_rs::{
    public_key::PublicKey, signature::Signature, PublicKeySignatureVerifier,
};
use tezos_data_encoding::nom::NomReader;

use crate::precompiles::{
    constants::VERIFY_TEZOS_SIGNATURE_BASE_COST, guard::out_of_gas,
};

sol! {
    contract VerifyTezosSignature {
        function verifyTezosSignature(
            bytes publicKey,
            bytes32 hash,
            bytes signature
        ) external view returns (bool);
    }
}

// Half of the NIST P-256 subgroup order `n`, big-endian.
//
// Same bytes as `MODULUS_SHR1` in `p256-0.9.0/src/arithmetic/scalar.rs:58`,
// which stores `n/2` as little-endian u64 limbs (reverse the limbs to
// obtain the sequence below).
//
// The canonical value of `n` is specified in:
//   - FIPS 186-4, Appendix D.1.2.3
//     https://nvlpubs.nist.gov/nistpubs/FIPS/NIST.FIPS.186-4.pdf
//   - SEC 2 v2.0, §2.4.2
//     https://www.secg.org/sec2-v2.pdf
// `n/2` (floor) equals `(n-1)/2` since `n` is odd.
//
// A signature is high-S (malleable, rejected) when `s >= n/2`, matching
// the convention used by `libsecp256k1::Scalar::is_high` on the
// secp256k1 branch below.
//
// TODO: drop this constant once `tezos_crypto_rs` upgrades to
// `p256 >= 0.13` / `ecdsa >= 0.16` and use `Signature::normalize_s`.
const P256_HALF_ORDER: [u8; 32] = [
    0x7F, 0xFF, 0xFF, 0xFF, 0x80, 0x00, 0x00, 0x00, 0x7F, 0xFF, 0xFF, 0xFF, 0xFF, 0xFF,
    0xFF, 0xFF, 0xDE, 0x73, 0x7D, 0x56, 0xD3, 0x8B, 0xCF, 0x42, 0x79, 0xDC, 0xE5, 0x61,
    0x7E, 0x31, 0x92, 0xA8,
];

fn is_high_s(public_key: &PublicKey, signature: &Signature) -> bool {
    let bytes = signature.as_ref();
    if bytes.len() != 64 {
        return false;
    }
    match public_key {
        PublicKey::Secp256k1(_) => libsecp256k1::Signature::parse_standard_slice(bytes)
            .map(|sig| sig.s.is_high())
            .unwrap_or(false),
        PublicKey::P256(_) => &bytes[32..] >= &P256_HALF_ORDER[..],
        PublicKey::Ed25519(_) | PublicKey::Bls(_) => false,
    }
}

pub(crate) fn verify_tezos_signature_precompile(
    calldata: &[u8],
    inputs: &CallInputs,
) -> Result<InterpreterResult, CustomPrecompileError> {
    let mut gas = Gas::new(inputs.gas_limit);
    if !gas.record_cost(VERIFY_TEZOS_SIGNATURE_BASE_COST) {
        return Ok(out_of_gas(inputs.gas_limit));
    }

    let Ok(VerifyTezosSignature::VerifyTezosSignatureCalls::verifyTezosSignature(call)) =
        VerifyTezosSignature::VerifyTezosSignatureCalls::abi_decode(calldata)
    else {
        return Err(CustomPrecompileError::Revert(
            "invalid input encoding".to_string(),
        ));
    };

    let Ok(public_key) = PublicKey::nom_read_exact(&call.publicKey) else {
        return Err(CustomPrecompileError::Revert(
            "invalid public key encoding".to_string(),
        ));
    };

    let signature_bytes: &[u8] = &call.signature;
    let Ok(signature) = Signature::try_from(signature_bytes) else {
        return Err(CustomPrecompileError::Revert(
            "invalid signature encoding".to_string(),
        ));
    };

    let valid = !is_high_s(&public_key, &signature)
        && public_key
            .verify_signature(&signature, call.hash.as_ref())
            .unwrap_or(false);

    let output = valid.abi_encode();

    Ok(InterpreterResult::new(
        revm::interpreter::InstructionResult::Return,
        Bytes::from(output),
        gas,
    ))
}

#[cfg(test)]
mod tests {
    use super::*;

    const TZ1: &str = "edpkuDMUm7Y53wp4gxeLBXuiAhXZrLn8XB1R83ksvvesH8Lp8bmCfK";
    const TZ2: &str = "sppk7Zik17H7AxECMggqD1FyXUQdrGRFtz9X7aR8W2BhaJoWwSnPEGA";
    const TZ3: &str = "p2pk67VpBjWwoPULwXCpayec6rFxaAKv8VjJ8cVMHmLDCYARu31zx5Z";
    const TZ4: &str =
        "BLpk1yE462s3cPX5t2HhvGPg3HSEUgqLi9q9Knwx7mbN4VuhEsvBYFvEz5Eu9shR7vZRY1k5PCtV";

    // Low-S: top byte 0x01 is well below n/2 (whose top byte is 0x7F) for
    // both secp256k1 and P-256.
    const LOW_S: [u8; 32] = [0x01; 32];

    // High-S: top byte 0x80 sets the high bit, making the scalar strictly
    // greater than n/2 (top byte 0x7F) yet strictly less than n (top byte
    // 0xFF) for both secp256k1 and P-256. So this is a valid-but-malleable
    // `s` component on either curve.
    const HIGH_S: [u8; 32] = [0x80; 32];

    fn sig_with_s(s: [u8; 32]) -> Signature {
        let mut bytes = [0u8; 64];
        bytes[..32].copy_from_slice(&[0x01; 32]); // any non-zero r
        bytes[32..].copy_from_slice(&s);
        Signature::try_from(bytes.as_slice()).unwrap()
    }

    #[test]
    fn secp256k1_low_s_accepted() {
        let pk = PublicKey::from_b58check(TZ2).unwrap();
        assert!(!is_high_s(&pk, &sig_with_s(LOW_S)));
    }

    #[test]
    fn secp256k1_high_s_rejected() {
        let pk = PublicKey::from_b58check(TZ2).unwrap();
        assert!(is_high_s(&pk, &sig_with_s(HIGH_S)));
    }

    #[test]
    fn p256_low_s_accepted() {
        let pk = PublicKey::from_b58check(TZ3).unwrap();
        assert!(!is_high_s(&pk, &sig_with_s(LOW_S)));
    }

    #[test]
    fn p256_high_s_rejected() {
        let pk = PublicKey::from_b58check(TZ3).unwrap();
        assert!(is_high_s(&pk, &sig_with_s(HIGH_S)));
    }

    #[test]
    fn ed25519_never_flagged() {
        let pk = PublicKey::from_b58check(TZ1).unwrap();
        assert!(!is_high_s(&pk, &sig_with_s(HIGH_S)));
    }

    #[test]
    fn bls_never_flagged() {
        let pk = PublicKey::from_b58check(TZ4).unwrap();
        let bls_sig = Signature::try_from([0u8; 96].as_slice()).unwrap();
        assert!(!is_high_s(&pk, &bls_sig));
    }
}
