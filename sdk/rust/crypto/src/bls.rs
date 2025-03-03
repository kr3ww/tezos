// SPDX-FileCopyrightText: 2022-2023 TriliTech <contact@trili.tech>
// SPDX-FileCopyrightText: 2023 Nomadic Labs <contact@nomadic-labs.com>
//
// SPDX-License-Identifier: MIT

//! BLS support (min_pk).

use crate::hash::BlsSignature;
use crate::hash::ContractTz4Hash;
use crate::hash::PublicKeyBls;
use crate::hash::SecretKeyBls;
use crate::PublicKeyWithHash;
use crate::{CryptoError, PublicKeyDerivable, PublicKeySignatureVerifier, Signer};
use blst::min_pk;
use blst::BLST_ERROR;

impl From<BLST_ERROR> for CryptoError {
    fn from(err: BLST_ERROR) -> Self {
        CryptoError::AlgorithmError(format!("BLST_ERROR: {:?}", err))
    }
}

impl TryFrom<&PublicKeyBls> for min_pk::PublicKey {
    type Error = CryptoError;

    fn try_from(source: &PublicKeyBls) -> Result<Self, Self::Error> {
        min_pk::PublicKey::from_bytes(&source.0).map_err(|_| CryptoError::InvalidPublicKey)
    }
}

impl TryFrom<&min_pk::PublicKey> for PublicKeyBls {
    type Error = CryptoError;

    fn try_from(pk: &min_pk::PublicKey) -> Result<Self, Self::Error> {
        let raw_pk: &[u8] = &pk.to_bytes();
        raw_pk.try_into().map_err(|_| CryptoError::InvalidPublicKey)
    }
}

/// A message and a public key for this message.
///
/// This follows the `aggregate_verify` calling convention used for TORU.
/// Not currently being used, but the mode is available in the tezos protocol.
pub type Message<'a> = (&'a [u8], &'a PublicKeyBls);

/// Basic `dst` parameter for `blst`
///
/// Same constant as used for `Basic` in `bls12-381` ocaml package used in tezos.
#[allow(dead_code)]
const BASIC_CIPHER_SUITE: &str = "BLS_SIG_BLS12381G2_XMD:SHA-256_SSWU_RO_NUL_";

/// Aug `dst` parameter for `blst`
///
/// Same constant as used for `Basic` in `bls12-381` ocaml package used in tezos.
/// This is the mode used for TORU.
const AUG_CIPHER_SUITE: &str = "BLS_SIG_BLS12381G2_XMD:SHA-256_SSWU_RO_AUG_";

/// Pop signatures parameter value for `blst`
///
/// Same constant as used for verify `Pop` in `bls12-381` ocaml package used in tezos.
/// Not currently being used, but the mode is available in the tezos protocol.
#[allow(dead_code)]
const POP_CIPHER_SUITE: &str = "BLS_POP_BLS12381G2_XMD:SHA-256_SSWU_RO_POP_";

impl BlsSignature {
    /// Verify several messages with public keys and _one_ signature.
    ///
    /// Verify a signature for one or more messages. The signature must have been
    /// constructed by *only* the given messages.
    ///
    /// When verifying, we also check the public keys and group check. Like Tezos_crypto,
    /// this verification function uses the Aug suite.
    pub fn aggregate_verify<'a>(
        &self,
        messages: &mut impl Iterator<Item = Message<'a>>,
    ) -> Result<bool, CryptoError> {
        let signature: min_pk::Signature = self.try_into()?;

        let messages_with_pk = messages
            .map(|(message, public_key)| {
                // For saftey, we ensure that each message is unique by prepending the
                // public key.
                let message_with_pk = prepend_public_key(message, public_key);

                public_key
                    .try_into()
                    .map(move |public_key| (message_with_pk, public_key))
            })
            .collect::<Result<Vec<(Vec<u8>, min_pk::PublicKey)>, _>>()?;

        let messages = messages_with_pk
            .iter()
            .map(|(message, _)| message.as_slice())
            .collect::<Vec<_>>();

        let public_keys = messages_with_pk
            .iter()
            .map(|(_, pk)| pk)
            .collect::<Vec<_>>();

        // Tezos_crypto uses the Aug suite
        let dst = AUG_CIPHER_SUITE.as_bytes();

        match signature.aggregate_verify(true, &messages, dst, &public_keys, true) {
            BLST_ERROR::BLST_SUCCESS => Ok(true),
            BLST_ERROR::BLST_VERIFY_FAIL => Ok(false),
            err => Err(err.into()),
        }
    }

    /// Aggregate individual signatures into a single signature.
    pub fn aggregate_sigs(sigs: &[&Self]) -> Result<Self, CryptoError> {
        let sigs = sigs
            .iter()
            .map(|s| min_pk::Signature::try_from(*s))
            .collect::<Result<Vec<_>, _>>()?;

        let sigs = sigs.iter().collect::<Vec<_>>();

        let aggregate = min_pk::AggregateSignature::aggregate(sigs.as_slice(), true)?;

        aggregate.validate()?;

        Ok(Self(aggregate.to_signature().compress().to_vec()))
    }
}

impl TryFrom<&BlsSignature> for min_pk::Signature {
    type Error = CryptoError;

    fn try_from(value: &BlsSignature) -> Result<Self, Self::Error> {
        min_pk::Signature::from_bytes(&value.0).map_err(|_| CryptoError::InvalidSignature)
    }
}

impl TryFrom<&min_pk::Signature> for BlsSignature {
    type Error = CryptoError;

    fn try_from(sig: &min_pk::Signature) -> Result<Self, Self::Error> {
        let raw_sig: &[u8] = &sig.to_bytes();
        raw_sig
            .try_into()
            .map_err(|_| CryptoError::InvalidSignature)
    }
}

impl Signer for SecretKeyBls {
    type Signature = BlsSignature;
    type Error = CryptoError;

    fn sign(&self, message: impl AsRef<[u8]>) -> Result<BlsSignature, CryptoError> {
        let sk: min_pk::SecretKey = self.try_into()?;

        let pk = PublicKeyBls::try_from(&sk.sk_to_pk())?;
        let msg = prepend_public_key(message.as_ref(), &pk);
        let sig = sk.sign(&msg, AUG_CIPHER_SUITE.as_bytes(), &[]);
        BlsSignature::try_from(&sig)
    }
}

impl TryFrom<&SecretKeyBls> for min_pk::SecretKey {
    type Error = CryptoError;

    // Secret key are encoded as little-endian but the `blst::min_pk`
    // crate expected big-endian bytes
    fn try_from(sk: &SecretKeyBls) -> Result<Self, Self::Error> {
        let mut sk_out = blst::blst_scalar::default();
        let sk = sk.as_ref();
        if sk.len() != 32 {
            return Err(BLST_ERROR::BLST_BAD_ENCODING.into());
        }
        unsafe {
            // SAFETY: `sk_out` and `sk` are not NULL and `sk` has length 32.
            blst::blst_scalar_from_lendian(&mut sk_out, sk.as_ptr());
        }
        Ok((&sk_out).try_into().map(Clone::clone)?)
    }
}

impl TryFrom<min_pk::SecretKey> for SecretKeyBls {
    type Error = CryptoError;

    // Secret key are encoded as little-endian but the `blst::min_pk`
    // crate returns big-endian bytes
    fn try_from(sk: min_pk::SecretKey) -> Result<Self, Self::Error> {
        let sk: &blst::blst_scalar = (&sk).into();
        let mut sk_out = [0; 32];
        unsafe {
            // SAFETY: `sk_out` and `sk` are not NULL and `sk_out` has length 32.
            blst::blst_lendian_from_scalar(sk_out.as_mut_ptr(), sk);
        }
        SecretKeyBls::try_from(&sk_out as &[u8]).map_err(|e| CryptoError::InvalidKey {
            reason: format!("{:?}", e),
        })
    }
}

impl PublicKeyDerivable for SecretKeyBls {
    type PublicKey = PublicKeyBls;
    type Error = CryptoError;

    fn derive_pk(&self) -> Result<PublicKeyBls, CryptoError> {
        let sk: min_pk::SecretKey = self.try_into()?;

        let pk = sk.sk_to_pk();

        PublicKeyBls::try_from(&pk)
    }
}

#[cfg(feature = "bls")]
impl PublicKeySignatureVerifier for PublicKeyBls {
    type Signature = BlsSignature;
    type Error = CryptoError;

    /// Verifies the correctness of `bytes` signed by Ed25519 as the `signature`.
    fn verify_signature(
        &self,
        signature: &Self::Signature,
        bytes: &[u8],
    ) -> Result<bool, Self::Error> {
        signature.aggregate_verify(&mut ([(bytes, self)].into_iter()))
    }
}

// We prepend each message with the public key used to sign it.
fn prepend_public_key(msg: &[u8], pk: &PublicKeyBls) -> Vec<u8> {
    let mut message_with_pk =
        Vec::with_capacity(msg.len() + crate::hash::HashType::PublicKeyP256.size());
    message_with_pk.extend_from_slice(&pk.0);
    message_with_pk.extend_from_slice(msg);
    message_with_pk
}

/// Generate a keypair from initial key material.
pub fn keypair_from_ikm(ikm: [u8; 32]) -> Result<(SecretKeyBls, PublicKeyBls), CryptoError> {
    let sk = min_pk::SecretKey::key_gen(&ikm, &[])?;

    let pk = PublicKeyBls::try_from(&sk.sk_to_pk())?;
    let sk = SecretKeyBls::try_from(sk)?;

    Ok((sk, pk))
}

/// Generate a keypair, with tz4 hash, from initial key material.
pub fn keypair_with_hash_from_ikm(
    ikm: [u8; 32],
) -> Result<(SecretKeyBls, PublicKeyBls, ContractTz4Hash), CryptoError> {
    let (sk, pk) = keypair_from_ikm(ikm)?;

    let hash = pk.pk_hash();

    Ok((sk, pk, hash))
}

/// Generate arbitrary bls keypair for testing with [proptest].
///
/// [proptest]: <https://crates.io/crates/proptest>.
#[cfg(any(test, feature = "std"))]
pub fn bls_arb_keypair() -> proptest::prelude::BoxedStrategy<(SecretKeyBls, PublicKeyBls)> {
    use proptest::prelude::*;

    any::<[u8; 32]>()
        .prop_map(keypair_from_ikm)
        .prop_map(Result::unwrap)
        .boxed()
}

/// Generate arbitrary bls keypair for testing with [proptest].
///
/// [proptest]: <https://crates.io/crates/proptest>.
#[cfg(any(test, feature = "std"))]
pub fn bls_arb_keypair_with_hash(
) -> proptest::prelude::BoxedStrategy<(SecretKeyBls, PublicKeyBls, ContractTz4Hash)> {
    use proptest::prelude::*;

    any::<[u8; 32]>()
        .prop_map(keypair_with_hash_from_ikm)
        .prop_map(Result::unwrap)
        .boxed()
}

/// Generate random bls keypair.
#[cfg(any(test, feature = "std"))]
pub fn bls_generate_keypair() -> Result<(SecretKeyBls, PublicKeyBls), crate::CryptoError> {
    use rand::Rng;

    let ikm = rand::thread_rng().gen::<[u8; 32]>();
    keypair_from_ikm(ikm)
}

/// Generate random bls keypair, with tz4 hash.
#[cfg(any(test, feature = "std"))]
pub fn bls_generate_keypair_with_hash(
) -> Result<(SecretKeyBls, PublicKeyBls, ContractTz4Hash), crate::CryptoError> {
    use rand::Rng;

    let ikm = rand::thread_rng().gen::<[u8; 32]>();
    keypair_with_hash_from_ikm(ikm)
}

#[cfg(test)]
mod tests {
    use super::*;
    use crate::hash::HashTrait;
    use proptest::prelude::*;

    #[test]
    fn decoding_invalid_signature_gives_error() {
        let sig = BlsSignature::from_base58_check("BLsigCo6r969kviLbhPhDMRV1uGYanY34GLWcAdUchSzbbxoeDj1jk2Q1wY7aGBs1SAWYuQcaAuauQaxAehnceCjWtdyKBHouwtjoWoSAPkuWrZN67Z35UFHB4qhRpsrzd8En9Hdzc7XNV").unwrap();
        let sig = min_pk::Signature::try_from(&sig);

        assert!(matches!(sig, Err(CryptoError::InvalidSignature)));
    }

    #[test]
    fn decoding_valid_signature_is_ok() {
        let base_b58_sig = "BLsigAMmYeLFztYG2JgMArUojfv4k3JK5QXQiAHa2oyygEXTirW4u7RxNF84aKhYzsP3z6DR55HXmpRzG4gr79bsh2DacSt6RfUhqRx3FtyCQYqKv2XeDHnMZ9hqB9jm2ZMeygQ6M7ArN3";
        let base_sig = &BlsSignature::from_base58_check(base_b58_sig).unwrap();

        let blst_sig: min_pk::Signature = base_sig.try_into().expect("To convert to BLST SIG");
        let sig = BlsSignature::try_from(&blst_sig).expect("To convert back to our SIG");
        let b58_sig = sig.to_base58_check();
        assert_eq!(b58_sig, base_b58_sig);
    }

    #[test]
    fn decoding_invalid_public_key_gives_error() {
        let pk = PublicKeyBls::from_base58_check(
            "BLpk1iRHkSoyakoUtAuondto2PV19xdQnXpgQQxbkTDQKKxZDFoRwi3ojxuh3jHA72zBcXA1sthD",
        )
        .unwrap();
        let pk = min_pk::PublicKey::try_from(&pk);

        assert!(matches!(pk, Err(CryptoError::InvalidPublicKey)));
    }

    #[test]
    fn decode_valid_public_key_is_ok() {
        let base_b58_pk =
            "BLpk1ps9HEJAPc1V6aFpaSeu7SeJu3yE4efGwq21Wm8frTVni4Xcky5HxBbZ3n5c4oTpfgRDSzvW";
        let base_pk = &PublicKeyBls::from_base58_check(base_b58_pk).unwrap();

        let blst_pk: min_pk::PublicKey = base_pk.try_into().expect("To convert to BLST PK");
        let pk = PublicKeyBls::try_from(&blst_pk).expect("To convert back to our PK");
        let b58_pk = pk.to_base58_check();
        assert_eq!(b58_pk, base_b58_pk);
    }

    #[test]
    fn decoding_invalid_secret_key_gives_error() {
        let sk = SecretKeyBls::from_base58_check(
            "BLsk2PGhaq5FuhZyBP8tTo1HsJef9y8mARoRLFmZ4H9jsrkojRhPZ5",
        )
        .unwrap();
        let sk = min_pk::SecretKey::try_from(&sk);

        assert!(matches!(sk, Err(CryptoError::AlgorithmError(_))));
    }

    #[test]
    fn decode_valid_secret_key_is_ok() {
        let base_b58_sk = "BLsk2ZDHnJ3uJoK5knPmifTpewU6F2pQ3NDYPdcAzMKdvR8gTwnyhb";
        let base_sk = &SecretKeyBls::from_base58_check(base_b58_sk).unwrap();

        let blst_sk: min_pk::SecretKey = base_sk.try_into().expect("To convert to BLST SK");
        let sk = SecretKeyBls::try_from(blst_sk).expect("To convert back to our SK");
        let b58_sk = sk.to_base58_check();
        assert_eq!(b58_sk, base_b58_sk);
    }

    #[test]
    fn can_verify_signature_is_true() {
        let ikm: [u8; 32] = [
            206, 83, 215, 142, 19, 242, 183, 160, 92, 186, 87, 192, 89, 109, 82, 0, 17, 60, 248,
            194, 149, 144, 24, 238, 202, 18, 75, 107, 139, 241, 104, 198,
        ];

        let sk = min_pk::SecretKey::key_gen(&ikm, &[]).unwrap();
        let pk = PublicKeyBls::try_from(&sk.sk_to_pk()).expect("To convert PK");

        let dst = AUG_CIPHER_SUITE.as_bytes();

        let msg = b"blst is such a blast";
        let mut signed_bytes = Vec::new();
        signed_bytes.extend_from_slice(&pk.0);
        signed_bytes.extend_from_slice(msg);

        let sig = BlsSignature::try_from(&sk.sign(&signed_bytes, dst, &[])).unwrap();

        let msg_keys = [(&msg[..], &pk)];
        let res = sig.aggregate_verify(&mut msg_keys.into_iter());

        assert!(matches!(res, Ok(true)));
    }

    // Values taken from tezt test, that was failing due to public key not being
    // prepended to msg.
    #[test]
    fn bls_sign_with_public_key() {
        let ikm = [0; 32];
        let (sk, pk, pk_hash) = keypair_with_hash_from_ikm(ikm).expect("Valid ikm");

        assert_eq!(
            "tz4TpX5Qb3w7xnnnwSpjFs7Kq35GC4qr3uMg",
            &pk_hash.to_base58_check(),
            "expected addresses to match"
        );

        let expected_pk_bytes = &[
            166, 149, 173, 50, 93, 252, 126, 17, 145, 251, 201, 241, 134, 245, 142, 255, 66, 166,
            52, 2, 151, 49, 177, 131, 128, 255, 137, 191, 66, 196, 100, 164, 44, 184, 202, 85, 178,
            0, 240, 81, 245, 127, 30, 24, 147, 198, 135, 89,
        ];

        let actual_pk_bytes = pk.0.as_slice();
        assert_eq!(expected_pk_bytes, actual_pk_bytes, "expected pk to match");

        let msg_bytes = &[
            0, 0, 0, 141, 0, 166, 149, 173, 50, 93, 252, 126, 17, 145, 251, 201, 241, 134, 245,
            142, 255, 66, 166, 52, 2, 151, 49, 177, 131, 128, 255, 137, 191, 66, 196, 100, 164, 44,
            184, 202, 85, 178, 0, 240, 81, 245, 127, 30, 24, 147, 198, 135, 89, 0, 0, 0, 0, 0, 0,
            0, 0, 0, 0, 0, 80, 0, 241, 81, 248, 184, 241, 123, 33, 174, 242, 58, 123, 212, 112,
            246, 137, 34, 107, 182, 199, 80, 7, 7, 10, 0, 0, 0, 22, 1, 98, 180, 106, 212, 106, 51,
            26, 188, 121, 202, 100, 202, 43, 197, 198, 234, 211, 47, 205, 180, 0, 7, 7, 1, 0, 0, 0,
            1, 82, 0, 143, 6, 0, 0, 0, 15, 114, 101, 99, 101, 105, 118, 101, 95, 116, 105, 99, 107,
            101, 116, 115,
        ];

        let sig = sk.sign(msg_bytes).expect("Signing should succeed");

        let expected_sig = &[
            170, 60, 254, 35, 122, 181, 133, 165, 130, 161, 54, 157, 133, 39, 163, 49, 146, 56, 61,
            74, 35, 132, 225, 148, 164, 71, 198, 188, 66, 209, 192, 174, 163, 157, 81, 131, 94,
            154, 42, 8, 96, 122, 180, 162, 81, 68, 181, 240, 11, 73, 110, 14, 205, 72, 139, 77,
            134, 106, 133, 253, 138, 75, 56, 85, 188, 232, 58, 186, 100, 124, 234, 69, 200, 163,
            162, 173, 252, 147, 139, 60, 247, 86, 162, 6, 65, 142, 190, 178, 244, 190, 137, 30, 37,
            32, 238, 240,
        ];

        assert_eq!(
            expected_sig,
            sig.0.as_slice(),
            "expected signatures to match"
        );
    }

    #[test]
    fn can_verify_signature_is_false() {
        let ikm: [u8; 32] = [
            139, 238, 61, 128, 196, 109, 58, 44, 13, 240, 207, 148, 246, 216, 242, 161, 132, 197,
            169, 201, 120, 146, 252, 112, 92, 255, 57, 102, 202, 178, 210, 113,
        ];

        let signature_bytes: [u8; 96] = [
            149, 240, 234, 160, 166, 30, 18, 15, 229, 113, 68, 192, 204, 118, 169, 78, 252, 237,
            251, 111, 240, 127, 236, 68, 231, 114, 243, 76, 61, 156, 148, 34, 203, 153, 6, 255,
            159, 108, 21, 71, 163, 120, 87, 133, 239, 135, 225, 127, 14, 126, 215, 20, 107, 206,
            222, 198, 187, 11, 173, 56, 167, 119, 182, 55, 57, 102, 180, 194, 18, 91, 49, 59, 130,
            39, 33, 103, 243, 211, 156, 164, 53, 160, 255, 198, 58, 2, 124, 121, 201, 44, 139, 167,
            48, 52, 211, 178,
        ];

        let sk = min_pk::SecretKey::key_gen(&ikm, &[]).unwrap();
        let pk = PublicKeyBls::try_from(&sk.sk_to_pk()).expect("To convert PK");

        let msg = b"blst is such a blast";
        let sig = BlsSignature::try_from(signature_bytes.to_vec()).expect("To convert SIG");

        let msg_keys = [(&msg[..], &pk)];
        let res = sig.aggregate_verify(&mut msg_keys.into_iter());

        assert!(matches!(res, Ok(false)));
    }

    #[test]
    fn ensure_public_key_deriving_correct() {
        // Key pairs generated using `octez-client`
        let test_cases = [
            (
                "BLsk2ZDHnJ3uJoK5knPmifTpewU6F2pQ3NDYPdcAzMKdvR8gTwnyhb",
                "BLpk1xAmxnnAhA2FVsJktTQZima1swXn22TDGgBywT5buxuuqHyKvja9SBfsyrpWaM5m9EKxaxJ6",
            ),
            (
                "BLsk1WTwJFkLU2P57itDq1cgEUqJK7Fwygvtj49vT4HeLfNBXRgpDA",
                "BLpk1xKLj4548aKR3x7NRwjz5zUnW54MMJAbwTC2qy7owXHvhFomZsYwgAF7agLEzEgrjj5LDeBh",
            ),
            (
                "BLsk2Lj1hNfSkiBYrkvRYvLLJNpDEqafC3xwCBwbYzMNgaa5TcF5oB",
                "BLpk1kv2RVRmhBAcBKHSDbdej9o4yZKMt927AH2EpdxYaiyoyKBfWa5pQc2kcStBUhhwxnubK9tJ",
            ),
            (
                "BLsk1uRWxPgDKaHSnuKPs4gACNYpTs9LMMYiYuefqPdbbbb3oXYUs9",
                "BLpk1uuVQTVNTP9WrXeu9jQ8PDFem69ahW5aD6jnh13YYqUhRMWUmVx3onaoonMxGpiBxt65P2ya",
            ),
        ];

        let run_test = |(sk_b58, pk_b58): (&str, &str)| {
            let sk = &SecretKeyBls::from_base58_check(sk_b58).unwrap();
            let expected_pk = PublicKeyBls::from_b58check(pk_b58).unwrap();

            let pk = sk.derive_pk().expect("Derived PK");

            assert_eq!(pk, expected_pk);
        };

        test_cases.into_iter().for_each(run_test);
    }

    // Test to ensure that we use the correct hashing scheme to convert between
    // bls::PublicKey and ContractTz4Hash.
    //
    // Test cases generated using protocol unit tests for tx_rollup.
    #[test]
    fn ensure_public_key_hashing_correct() {
        let test_cases = [
            (
                "BLpk1mJXuRWVxRJRkUES7E16u4KeKMGibFtR995FxSFzeyMm8ckngdo4Cx4P3KWeRQ1NeY3iEWwq",
                "tz4NPp9xHJMgoRQwE2iL66NnfeBcnEoskeuj",
            ),
            (
                "BLpk1wEURk8sJBP2QvjNnjFiFbqJJfRYSKAjHJXbAD9rU1h4wpn8Q1wUAsVXGK3bRrLvhT8f5o3z",
                "tz492MCfwp9V961DhNGmKzD642uhU8j6H5nB",
            ),
            (
                "BLpk1pJuYBQjSb1JhnfNTkAr2AJ4BhcMdTfyQBK97EHLMukaCWkqpGNxP6fkpZcmLbux7UPNqJhP",
                "tz4Vc8F1uDc5vxppuWhAvu2HpjsFYS5x5qat",
            ),
            (
                "BLpk1rk1RFdkPgdv5V2PDmxnL3gDeUcQCmH241rGb8YeRqtpAHPnWeUGkvBmzurXCKJJZEsHrjL8",
                "tz4FJr811sHV649iKrFFgrFM7mvSYBQSKHsP",
            ),
        ];

        let run_test = |(pk_b58, tz4_b58): (&str, &str)| {
            let pk = &PublicKeyBls::from_base58_check(pk_b58).unwrap();
            let expected_tz4 = ContractTz4Hash::from_b58check(tz4_b58).unwrap();

            let tz4 = pk.pk_hash();

            assert_eq!(tz4, expected_tz4);
        };

        test_cases.into_iter().for_each(run_test);
    }

    proptest! {
      #[test]
      fn verify_signature_of_single_pk((sk, pk) in bls_arb_keypair(), msg in any::<Vec<u8>>()) {
          let sig = sk.sign(msg.as_slice()).unwrap();

          let msg_keys = [(msg.as_slice(), &pk)];

          let res = sig.aggregate_verify(&mut msg_keys.into_iter());

          assert!(matches!(res, Ok(true)));
      }

      #[test]
      fn verify_aggregate_signature(
          (fst_sk, fst_pk) in bls_arb_keypair(),
          (snd_sk, snd_pk) in bls_arb_keypair(),
          fst_msg in any::<Vec<u8>>(),
          snd_msg in any::<Vec<u8>>(),
      ) {
          let sig1 = fst_sk.sign(fst_msg.as_slice()).unwrap();
          let sig2 = fst_sk.sign(snd_msg.as_slice()).unwrap();
          let sig3 = snd_sk.sign(fst_msg.as_slice()).unwrap();
          let sig4 = snd_sk.sign(snd_msg.as_slice()).unwrap();

          let sig = BlsSignature::aggregate_sigs(&[&sig1, &sig2, &sig3, &sig4])
              .expect("aggregation should work");

          let msg_keys = [
              (fst_msg.as_slice(), &fst_pk),
              (snd_msg.as_slice(), &fst_pk),
              (fst_msg.as_slice(), &snd_pk),
              (snd_msg.as_slice(), &snd_pk),
          ];

          let res = sig.aggregate_verify(&mut msg_keys.into_iter());

          assert!(matches!(res, Ok(true)));
      }

      #[test]
      fn verify_signature_fails_with_wrong_pk(
          (signing_sk, _) in bls_arb_keypair(),
          (_, other_pk) in bls_arb_keypair(),
          msg in any::<Vec<u8>>()
      ) {
          let sig = signing_sk.sign(msg.as_slice()).unwrap();

          let msg_keys = [(msg.as_slice(), &other_pk)];

          let res = sig.aggregate_verify(&mut msg_keys.into_iter());

          assert!(matches!(res, Ok(false)));
      }
    }
}
