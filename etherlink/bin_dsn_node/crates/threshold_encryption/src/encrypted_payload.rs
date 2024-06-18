// SPDX-FileCopyrightText: 2024 TriliTech <contact@trili.tech>
//
// SPDX-License-Identifier: MIT

//! Encrypted payload.
//!
//! Combines multiple transactions encrypted with the same key and the TE ciphertext
//! which contains the encrypted key and extra fields necessary for verification and
//! reconstruction.

use blstrs::G1Affine;
use primitive_types::{H160, H256, U256};
use rand::{rngs::OsRng, CryptoRng, RngCore};
use rlp::{RlpDecodable, RlpEncodable};
use tezos_ethereum::{
    transaction::TransactionType,
    tx_common::{EthereumTransactionCommon, SigError},
};

use crate::{
    ciphertext::Ciphertext,
    encrypted_transaction::EncryptedTransaction,
    error::{self, EncryptedPayloadError, ThresholdEncryptionError},
    helpers::{keccak_256, multi_keccak_256, Bytes32},
};

/// Encrypted envelope containing a common EVM transaction as inner payload.
/// NOTE: RLP encoding does not append tx type tag, use `to_bytes` method instead.
#[derive(Debug, Clone, PartialEq, Eq, RlpEncodable, RlpDecodable)]
pub struct EncryptedPayload {
    /// Encrypted transactions
    pub payload: Vec<EncryptedTransaction>,
    pub ciphertext: Ciphertext,
    pub original_tx_hashes: Vec<H256>,
}

/// Bundle is an encrypted payload without the original tx_hashes.
/// Its rlp-encoded content in bytes are used as the bundle
/// field of bundled transactions.
#[derive(Debug, Clone, PartialEq, Eq, RlpEncodable, RlpDecodable)]
struct Bundle {
    pub payload: Vec<EncryptedTransaction>,
    pub ciphertext: Ciphertext,
}

impl From<EncryptedPayload> for Bundle {
    fn from(value: EncryptedPayload) -> Self {
        Bundle {
            payload: value.payload,
            ciphertext: value.ciphertext,
        }
    }
}

impl TryFrom<EthereumTransactionCommon> for EncryptedPayload {
    type Error = EncryptedPayloadError;

    fn try_from(tx_common: EthereumTransactionCommon) -> Result<Self, Self::Error> {
        if tx_common.type_ != TransactionType::Bundled {
            Err(EncryptedPayloadError::WrongTransactionType(tx_common.type_))
        } else {
            let rlp_encoded_bundle = tx_common
                .bundle
                .ok_or(EncryptedPayloadError::BundleFieldNotSet)?;

            let Bundle {
                payload,
                ciphertext,
            } = rlp::decode(&rlp_encoded_bundle)?;

            let calldata_len = tx_common.data.len();
            if calldata_len % 32 != 0 {
                return Err(EncryptedPayloadError::UnexpectedCalldataLength(
                    calldata_len,
                ));
            }

            let original_tx_hashes: Vec<H256> = tx_common
                .data
                .chunks(32)
                .map(|chunk| H256::from_slice(chunk))
                .collect();

            Ok(EncryptedPayload {
                payload,
                ciphertext,
                original_tx_hashes,
            })
        }
    }
}

impl EncryptedPayload {
    /// Encrypt multiple transactions with a randomly (system RNG) generated key,
    /// and then encrypt that key using TE master public key
    pub fn encrypt<T, I>(transactions: I, mpk: &G1Affine) -> Result<Self, ThresholdEncryptionError>
    where
        I: IntoIterator<Item = T>,
        T: AsRef<[u8]>,
    {
        Self::encrypt_with_rng(transactions, mpk, &mut OsRng)
    }

    /// Encrypt multiple transactions with a randomly (specified RNG) generated key,
    /// and then encrypt that key using TE master public key
    pub fn encrypt_with_rng<R, T, I>(
        transactions: I,
        mpk: &G1Affine,
        rng: &mut R,
    ) -> Result<Self, ThresholdEncryptionError>
    where
        I: IntoIterator<Item = T>,
        T: AsRef<[u8]>,
        R: RngCore + CryptoRng,
    {
        // Encrypt transactions with the session symmetric key (ChaCha)
        let mut key = [0u8; 32];
        rng.fill_bytes(&mut key);

        let (payload, original_tx_hashes) = transactions
            .into_iter()
            .map(|tx| EncryptedTransaction::encrypt_with_key(tx.as_ref(), &key))
            .collect::<Result<Vec<(EncryptedTransaction, H256)>, ThresholdEncryptionError>>()?
            .into_iter()
            .unzip::<EncryptedTransaction, H256, Vec<_>, Vec<_>>();

        let calldata_hash = multi_keccak_256(original_tx_hashes.iter());

        let ciphertext = Ciphertext::encrypt_with_rng(&key, calldata_hash, mpk, rng)?;

        Ok(Self {
            payload,
            ciphertext,
            original_tx_hashes,
        })
    }

    /// Decrypt transactions using the result of combination of decryption shares
    pub fn decrypt_checked(
        &self,
        y_shared_key: &G1Affine,
    ) -> Result<Vec<Vec<u8>>, ThresholdEncryptionError> {
        let key = self.ciphertext.decrypt_checked(y_shared_key)?;

        self.payload
            .iter()
            .zip(&self.original_tx_hashes)
            .map(|(tx, tx_hash)| tx.decrypt_checked(&key, &tx_hash))
            .collect()
    }

    pub fn to_transaction_common(
        self,
        nonce: u64,
        // must be fetched from EVM state
        chain_id: Option<U256>,
        // determined by the user: should come from config?
        max_priority_fee_per_gas: U256,
        // determine by the user: should come from config?
        max_fee_per_gas: U256,
        // determined by the user: should come from config?
        gas_limit: u64,
        // precompile address, should come from config
        to: H160,
        bundler_sk: Option<String>,
    ) -> Result<EthereumTransactionCommon, SigError> {
        let value = U256::zero();
        //calldata is the concatenation of the hashes of Encrypted transactions
        let txs_hashes: Vec<Bytes32> = self
            .original_tx_hashes
            .iter()
            .map(|tx| tx.to_fixed_bytes())
            .collect();

        //It should be enough to concatenate the Tx hashes together, as we know each
        //item is 32 bytes long.
        let data = txs_hashes.concat();

        let bundle: Bundle = self.into();
        let bundle: Vec<u8> = rlp::encode(&bundle).into();
        let bundle_hash = primitive_types::H256(keccak_256(&bundle));
        let access_list = vec![];
        let unsigned_tx = EthereumTransactionCommon::make_bundled_transaction(
            chain_id,
            nonce,
            max_priority_fee_per_gas,
            max_fee_per_gas,
            gas_limit,
            to,
            value,
            data,
            Some(bundle),
            bundle_hash,
            access_list,
        );

        match bundler_sk {
            Some(bundler_sk) => unsigned_tx.sign_transaction(bundler_sk),
            None => Ok(unsigned_tx),
        }
    }
}

#[cfg(test)]
mod tests {
    use std::ops::Mul;

    use blstrs::{G1Affine, Scalar};
    use pairing_lib::group::prime::PrimeCurveAffine;
    use tezos_ethereum::{transaction::TransactionType, tx_common::EthereumTransactionCommon};

    use crate::{encrypted_payload::Bundle, error::EncryptedPayloadError};

    use super::EncryptedPayload;
    use primitive_types::{H160, H256, U256};

    #[test]
    fn test_encrypted_payload_coded() {
        let secret_key = Scalar::from(42u64);
        let mpk = G1Affine::generator().mul(&secret_key).into();

        let transactions = vec![vec![1u8; 100], vec![2u8; 200], vec![3u8; 300]];
        let payload = EncryptedPayload::encrypt(&transactions, &mpk).unwrap();
        let encoded = rlp::encode(&payload);
        let decoded = rlp::decode(&encoded).unwrap();
        assert_eq!(payload, decoded);
    }

    #[test]
    fn test_bundle_coded() {
        let secret_key = Scalar::from(42u64);
        let mpk = G1Affine::generator().mul(&secret_key).into();

        let transactions = vec![vec![1u8; 100], vec![2u8; 200], vec![3u8; 300]];
        let payload = EncryptedPayload::encrypt(&transactions, &mpk).unwrap();
        let bundle: Bundle = payload.into();
        let encoded = rlp::encode(&bundle);
        let decoded = rlp::decode(&encoded).unwrap();
        assert_eq!(bundle, decoded);
    }

    #[test]
    fn test_payload_encrypt() {
        let secret_key = Scalar::from(42u64);
        let mpk = G1Affine::generator().mul(&secret_key).into();

        let transactions = vec![vec![1u8; 100], vec![2u8; 200], vec![3u8; 300]];
        let payload = EncryptedPayload::encrypt(&transactions, &mpk).unwrap();

        let (u, _, _) = payload.ciphertext.verify_decode().unwrap();
        let y = u.mul(secret_key).into();
        let res = payload.decrypt_checked(&y).unwrap();

        assert_eq!(res, transactions);
    }

    #[test]
    fn test_bundle_ethereum_transaction_fields() {
        let secret_key = Scalar::from(42u64);
        let mpk = G1Affine::generator().mul(&secret_key).into();

        let transactions = vec![vec![1u8; 100], vec![2u8; 200], vec![3u8; 300]];
        let payload = EncryptedPayload::encrypt(&transactions, &mpk).unwrap();

        let tx_common = payload
            .clone()
            .to_transaction_common(
                0,
                Some(U256([0, 0, 0, 1337])),
                U256([0, 0, 0, 1]),
                U256::zero(),
                1_000_000u64,
                H160::zero(),
                None,
            )
            .unwrap();

        let calldata_hashes: Vec<H256> = tx_common
            .data
            .chunks(32)
            .map(|chunk| H256::from_slice(chunk))
            .collect();

        let bundle: Bundle = rlp::decode(tx_common.bundle.unwrap().as_slice()).unwrap();

        assert_eq!(payload.original_tx_hashes, calldata_hashes);
        assert_eq!(payload.ciphertext, bundle.ciphertext);
        assert_eq!(payload.payload, bundle.payload);
    }

    // Tests that we can recover the original transaction list from a bundled EthereumTransactionCommon
    // and the secret key corresponding to the master public key used to encrypt the ciphertext
    #[test]
    fn test_encryption_roundtrip() {
        let secret_key = Scalar::from(42u64);
        let mpk = G1Affine::generator().mul(&secret_key).into();

        let transactions = vec![vec![1u8; 100], vec![2u8; 200], vec![3u8; 300]];
        let payload = EncryptedPayload::encrypt(&transactions, &mpk).unwrap();

        let tx_common = payload
            .to_transaction_common(
                0,
                Some(U256([0, 0, 0, 1337])),
                U256([0, 0, 0, 1]),
                U256::zero(),
                1_000_000u64,
                H160::zero(),
                None,
            )
            .unwrap();

        let Ok(recovered_payload): Result<EncryptedPayload, _> = tx_common.try_into() else {
            panic!("Cannot recover encrypted payload")
        };

        let (u, _, _) = recovered_payload.ciphertext.verify_decode().unwrap();
        let y = u.mul(secret_key).into();
        let res = recovered_payload.decrypt_checked(&y).unwrap();

        assert_eq!(res, transactions);
    }

    // Tests that an [EthereumTransactionCommon] whose type is not bundled cannot be converted to
    // a value of type [EncryptedPayload]
    #[test]
    fn test_convert_eip_155_tx_to_encrypted_payload_fails() {
        //The unsigned raw transaction payload is copied from
        // https://gitlab.com/tezos/tezos/-/blob/949106bb2051f05eef3b30740357540e87c20a0b/etherlink/kernel_evm/ethereum/src/tx_common.rs#L803
        let hex_unsigned_tx = "ec098504a817c800825208943535353535353535353535353535353535353535880de0b6b3a764000080018080";
        let raw_unsigned_tx = hex::decode(hex_unsigned_tx).unwrap();
        let tx_common: EthereumTransactionCommon =
            EthereumTransactionCommon::from_bytes(&raw_unsigned_tx).unwrap();
        assert_eq!(tx_common.type_, TransactionType::Legacy);

        let Err(e): Result<EncryptedPayload, EncryptedPayloadError> = tx_common.try_into() else {
            panic!("Conversion of legacy transaction into encrypted payload cannot succeed");
        };
        assert_eq!(
            e,
            EncryptedPayloadError::WrongTransactionType(TransactionType::Legacy)
        )
    }

    // Tests that an [EthereumTransactionCommon] whose type is bundled, but with not bundle field set,
    // cannot be converted to a value of type [EncryptedPayload]
    #[test]
    fn test_convert_bundled_transactions_with_no_bundle_to_encrypted_payload_fails() {
        // The following transaction has been constructed artificially. However, we check in the
        // test that it is decoded to a bundled transaction with no bundle field.
        let hex_unsigned_tx = "7ef8d69a053900000000000000000000000000000000000000000000000080990100000000000000000000000000000000000000000000000080830f424094000000000000000000000000000000000000000080b86016d48a59a42432ba7675a4fbdae550bae15f7be99f5346dd21c12a424317230c1f7f535f15a2f9d22ede379911ec2f03cd97b1d03d555f1f722d86f06aad9807adb7c6cca2ff92e6fce12bc710f1d3cb2f8f24445296fc4204788b3fc0d91bdcc080a0c59550c0829c9a1ac345036e7736a41f3edb6c8c4bc32fe045ba3ac3a1f1aa43";
        let raw_unsigned_tx = hex::decode(hex_unsigned_tx).unwrap();
        let tx_common: EthereumTransactionCommon =
            EthereumTransactionCommon::from_bytes(&raw_unsigned_tx).unwrap();
        assert_eq!(tx_common.type_, TransactionType::Bundled);
        assert_eq!(tx_common.bundle, None);

        let Err(e): Result<EncryptedPayload, EncryptedPayloadError> = tx_common.try_into() else {
            panic!("Conversion of bundled transaction with no bundle field into encrypted payload cannot succeed");
        };
        assert_eq!(e, EncryptedPayloadError::BundleFieldNotSet)
    }

    // Tests that an [EthereumTransactionCommon] whose type is bundled, but with a corrupted bundle field,
    // cannot be converted to a value of type [EncryptedPayload]
    #[test]
    fn test_convert_bundled_transactions_with_wrong_bundle_to_encrypted_payload_fails() {
        // The following transaction has been constructed artificially. It represents a bundled
        // transaction where the hex_encoded bundle field is "00000000". We check the transaction
        // type and content of the bundle field in the test.
        let hex_unsigned_tx = "7ef8da9a053900000000000000000000000000000000000000000000000080990100000000000000000000000000000000000000000000000080830f424094000000000000000000000000000000000000000080b86016d48a59a42432ba7675a4fbdae550bae15f7be99f5346dd21c12a424317230c1f7f535f15a2f9d22ede379911ec2f03cd97b1d03d555f1f722d86f06aad9807adb7c6cca2ff92e6fce12bc710f1d3cb2f8f24445296fc4204788b3fc0d91bdcc08400000000a012e901e4853486002693ffd8ae10b48f0c58a6637ec972400b32428f5ee7e360";
        let raw_unsigned_tx = hex::decode(hex_unsigned_tx).unwrap();
        let tx_common: EthereumTransactionCommon =
            EthereumTransactionCommon::from_bytes(&raw_unsigned_tx).unwrap();
        assert_eq!(tx_common.type_, TransactionType::Bundled);
        assert_eq!(tx_common.bundle, Some(vec![0, 0, 0, 0]));

        let Err(e): Result<EncryptedPayload, EncryptedPayloadError> = tx_common.try_into() else {
            panic!("Conversion of bundled transaction with corrupted bundle field cannot succeed");
        };
        assert_eq!(
            e,
            EncryptedPayloadError::BundleFieldDecodingError(rlp::DecoderError::RlpExpectedToBeList)
        );
    }
}
