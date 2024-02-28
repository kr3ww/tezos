// SPDX-FileCopyrightText: 2022-2024 TriliTech <contact@trili.tech>
//
// SPDX-License-Identifier: MIT

//! TPKE precompiled contract.
//!
//! Decrypts, validates, and yields bundled transactions.

use std::{
    borrow::Cow,
    collections::{BTreeMap, HashMap},
    str::FromStr,
};

use ark_bls12_381::G1Projective as G1;
use ark_serialize::{CanonicalDeserialize, CanonicalSerialize, SerializationError};
use crate::bzte::{TPKECipherText, TPKEError, TPKEPublicKey};
use chacha20::{
    cipher::{errors::LoopError, NewCipher, StreamCipher},
    ChaCha20, Key, Nonce,
};
use evm::{
    executor::stack::PrecompileFailure, Context, ExitError, ExitFatal, ExitReason,
    ExitRevert, ExitSucceed, Transfer,
};
use host::{
    path::{concat, OwnedPath, PathError, RefPath},
    runtime::{Runtime, RuntimeError},
};
use primitive_types::H256;
use rlp::DecoderError;
use sha3::{Digest, Keccak256};
use tezos_crypto_rs::blake2b::Blake2bError;
use tezos_ethereum::tx_common::EthereumTransactionCommon;
use tezos_evm_logging::log;
use tezos_evm_logging::Level::{Debug, Error, Info};

use crate::{
    abi::bytes_parameter, fail_if_too_much, handler::EvmHandler,
    precompiles::PrecompileOutcome, EthereumError,
};

pub const MIN_INPUT_DATA_LEN: usize = 4 + 4 * 32;
pub const UNBUNDLE_SHORT_METHOD_SIG: [u8; 4] = [0xc4, 0x59, 0xe5, 0x3c];
pub const TPKE_PRECOMPILE_ADDRESS: &str = "ff00000000000000000000000000000000000002";
pub const KEY_SHARES_PATH: RefPath = RefPath::assert_from(b"/tpke/key_shares");
pub const PUBLIC_KEY_PATH: RefPath = RefPath::assert_from(b"/tpke/public_key");

#[derive(Debug, Clone, PartialEq, Eq, CanonicalSerialize, CanonicalDeserialize)]
pub struct KeyShares(pub BTreeMap<u8, G1>);

impl From<KeyShares> for HashMap<usize, G1> {
    fn from(val: KeyShares) -> Self {
        val.0.into_iter().map(|(k, v)| (k as usize, v)).collect()
    }
}

impl KeyShares {
    #[cfg(test)]
    pub fn to_bytes(&self) -> Vec<u8> {
        let mut output = Vec::new();
        self.serialize_compressed(&mut output)
            .expect("Failed to serialize key shares");
        output
    }
}

#[derive(Debug)]
pub struct BundledTransaction {
    pub payload_hash: H256,
    pub encrypted_tx: Vec<u8>,
    pub encrypted_key: TPKECipherText,
}

#[derive(Debug)]
pub struct PublicKey(TPKEPublicKey);

#[derive(Debug, thiserror::Error)]
pub enum TpkeError {
    #[error(transparent)]
    Runtime(#[from] RuntimeError),
    #[error(transparent)]
    RlpDecode(#[from] DecoderError),
    #[error(transparent)]
    StorePath(#[from] PathError),
    #[error(transparent)]
    Tpke(#[from] TPKEError),
    #[error(transparent)]
    Blake2b(#[from] Blake2bError),
    #[error("No key shares provided for the payload {0}")]
    NoSymKeyShares(H256),
    #[error("No TE public key found")]
    NoTePublicKey,
    #[error("Failed to decode calldata")]
    AbiDecode,
    #[error("Failed to decode encrypted key: {0}")]
    EncryptedSymKeyDecode(#[source] SerializationError),
    #[error("Failed to decode public key: {0}")]
    TePublicKeyDecode(#[source] SerializationError),
    #[error("Failed to decode key shares: {0}")]
    SymKeySharesDecode(#[source] SerializationError),
    #[error("Failed to decode bundled (inner) tx: {0}")]
    BundledTransactionDecode(#[source] DecoderError),
    #[error("Failed to decrypt bundled (inner) tx: {0}")]
    BundledTransactionDecrypt(LoopError),
    #[error("Invalid symmetric key length: {0}")]
    InvalidSymKeyLen(usize),
}

impl TpkeError {
    pub fn is_user_fault(&self) -> bool {
        matches!(
            self,
            Self::AbiDecode
                | Self::EncryptedSymKeyDecode(_)
                | Self::BundledTransactionDecode(_)
                | Self::BundledTransactionDecrypt(_)
                | Self::InvalidSymKeyLen(_)
                | Self::Tpke(TPKEError::InvalidCiphertext)
        )
    }

    pub fn is_sequencer_fault(&self) -> bool {
        matches!(
            self,
            Self::NoSymKeyShares(_)
                | Self::NoTePublicKey
                | Self::SymKeySharesDecode(_)
                | Self::Tpke(TPKEError::InvalidShare)
        )
    }
}

/// Get the path corresponding to an index of H256
pub fn path_from_h256(index: &H256) -> Result<OwnedPath, PathError> {
    let path_string = format!("/{}", hex::encode(index.to_fixed_bytes()));
    OwnedPath::try_from(path_string)
}

/// Return TE master public key + public keys of all participants
pub(crate) fn read_te_public_key(
    host: &impl Runtime,
) -> Result<TPKEPublicKey, TpkeError> {
    if cfg!(feature = "benchmark") {
        const PK: &str = include_str!("./tpke_mock_data/public_key");
        log!(host, Info, "[BENCHMARK] Using mocked TE public keys");
        return Ok(TPKEPublicKey::from_bytes(&hex::decode(PK).unwrap()).unwrap());
    }

    match host.store_read_all(&PUBLIC_KEY_PATH) {
        Ok(bytes) => {
            TPKEPublicKey::from_bytes(&bytes).map_err(TpkeError::TePublicKeyDecode)
        }
        Err(RuntimeError::PathNotFound) => Err(TpkeError::NoTePublicKey),
        Err(err) => Err(err.into()),
    }
}

/// Return TE master public key + public keys of all participants
pub(crate) fn read_sym_key_shares(
    host: &impl Runtime,
    payload_hash: &H256,
) -> Result<KeyShares, TpkeError> {
    if cfg!(feature = "benchmark") {
        const HASH: &str = include_str!("./tpke_mock_data/payload_hash");
        if *payload_hash != H256::from_str(HASH).unwrap() {
            panic!("[BENCHMARK] Expected mocked payload hash {}", HASH);
        }
        const KEY_SHARES: &str = include_str!("./tpke_mock_data/key_shares");
        log!(host, Info, "[BENCHMARK] Using mocked key shares");
        return Ok(KeyShares::deserialize_compressed_unchecked(
            hex::decode(KEY_SHARES).unwrap().as_slice(),
        )
        .unwrap());
    }

    let path = concat(&KEY_SHARES_PATH, &path_from_h256(payload_hash)?)?;
    match host.store_read_all(&path) {
        Ok(bytes) => KeyShares::deserialize_compressed(&bytes[..])
            .map_err(TpkeError::SymKeySharesDecode),
        Err(RuntimeError::PathNotFound) => Err(TpkeError::NoSymKeyShares(*payload_hash)),
        Err(err) => Err(err.into()),
    }
}

/// Encrypt or decrypt raw input using ChaCha20 stream cipher
pub(crate) fn chacha20_apply(input: &[u8], key: &[u8]) -> Result<Vec<u8>, TpkeError> {
    // 12 bytes nonce (FIXME)
    let nonce = Nonce::from_slice(b"secret nonce");
    // Key is expected to be 32 bytes
    let mut cipher = ChaCha20::new(Key::from_slice(key), nonce);
    let mut output = input.to_vec();
    cipher
        .try_apply_keystream(&mut output)
        .map_err(TpkeError::BundledTransactionDecrypt)?;
    Ok(output)
}

/// Compute Keccak 256 for some bytes
pub fn bytes_hash(bytes: &[u8]) -> H256 {
    H256(Keccak256::digest(bytes).into())
}

/// Combine (threshold) decrypted key shares and apply ChaCha20 stream cipher
pub(crate) fn combine_and_decrypt(
    host: &impl Runtime,
    encrypted_tx: &[u8],
    encrypted_sym_key: TPKECipherText,
    te_public_key: TPKEPublicKey,
    sym_key_shares: &HashMap<usize, G1>,
) -> Result<Vec<u8>, TpkeError> {
    let sym_key = te_public_key.combine_shares(host, &encrypted_sym_key, sym_key_shares)?;

    if sym_key.len() != 32 {
        return Err(TpkeError::InvalidSymKeyLen(sym_key.len()));
    }

    chacha20_apply(encrypted_tx, &sym_key)
}

/// ABI decode precompile call: unbundle(bytes,bytes) | 0xc459e53c
pub(crate) fn abi_decode_bundled_tx(
    input: &[u8],
) -> Result<BundledTransaction, TpkeError> {
    if input.len() < MIN_INPUT_DATA_LEN {
        return Err(TpkeError::AbiDecode);
    }

    let payload_hash = bytes_hash(input);
    let (method_sig, input_data) = input.split_at(4);

    match method_sig {
        _ if method_sig == &UNBUNDLE_SHORT_METHOD_SIG => {
            let encrypted_tx =
                bytes_parameter(input_data, 0).ok_or(TpkeError::AbiDecode)?;
            let encrypted_key = TPKECipherText::from_bytes(
                bytes_parameter(input_data, 1).ok_or(TpkeError::AbiDecode)?,
            )
            .map_err(TpkeError::EncryptedSymKeyDecode)?;
            Ok(BundledTransaction {
                payload_hash,
                encrypted_tx: encrypted_tx.to_vec(),
                encrypted_key,
            })
        }
        _ => Err(TpkeError::AbiDecode),
    }
}

/// Precompile business logic
pub(crate) fn unbundle_transaction(
    host: &impl Runtime,
    input: &[u8],
) -> Result<Vec<u8>, TpkeError> {
    log!(host, Debug, "1. ABI decode encrypted transaction and ChaCha key from calldata ...");
    let BundledTransaction {
        payload_hash,
        encrypted_tx,
        encrypted_key,
    } = abi_decode_bundled_tx(input)?;

    log!(host, Debug, "2. Load TPKE keys and decrypted shares from the store ...");
    let te_public_key = read_te_public_key(host)?;
    let sym_key_shares = read_sym_key_shares(host, &payload_hash)?;

    log!(host, Debug, "3. Combine decrypted shares and decrypt the bundled transaction ...");
    let tx_bytes = combine_and_decrypt(
        host,
        &encrypted_tx,
        encrypted_key,
        te_public_key,
        &sym_key_shares.into(),
    )?;

    log!(host, Debug, "4. Ensure we can parse Ethereum transaction from the decrypted bytes ...");
    let _ = EthereumTransactionCommon::from_bytes(&tx_bytes)
        .map_err(TpkeError::BundledTransactionDecode)?;

    // Should we also do the validation here? Or just charge for that anyways?

    Ok(tx_bytes)
}

pub(crate) fn estimate_ticks(_input_len: usize) -> u64 {
    // TODO(benchmark)
    100_000_000
}

pub fn tpke_precompile<Host: Runtime>(
    handler: &mut EvmHandler<Host>,
    input: &[u8],
    _context: &Context,
    _is_static: bool,
    _transfer: Option<Transfer>,
) -> Result<PrecompileOutcome, EthereumError> {
    log!(handler.borrow_host(), Info, "Calling TPKE precompile");
    let estimated_ticks = fail_if_too_much!(estimate_ticks(input.len()), handler);

    match unbundle_transaction(handler.borrow_host(), input) {
        // TODO(benchmark): handler.record_cost(cost)
        Ok(output) => Ok(PrecompileOutcome {
            estimated_ticks,
            exit_status: ExitReason::Succeed(ExitSucceed::Returned),
            output,
            withdrawals: vec![],
        }),
        Err(err) => {
            if err.is_user_fault() {
                // TODO(benchmark): handler.record_cost(cost)
                log!(
                    handler.borrow_host(),
                    Info,
                    "TPKE execution failed (user's fault): {}",
                    err
                );
                Ok(PrecompileOutcome {
                    estimated_ticks,
                    exit_status: ExitReason::Error(ExitError::Other(Cow::from(
                        err.to_string(),
                    ))),
                    output: vec![],
                    withdrawals: vec![],
                })
            } else if err.is_sequencer_fault() {
                log!(
                    handler.borrow_host(),
                    Info,
                    "TPKE execution reverted (sequencer's fault): {}",
                    err
                );
                Ok(PrecompileOutcome {
                    estimated_ticks,
                    exit_status: ExitReason::Revert(ExitRevert::Reverted),
                    output: vec![],
                    withdrawals: vec![],
                })
            } else {
                log!(
                    handler.borrow_host(),
                    Error,
                    "TPKE precompile failed: {}",
                    err
                );
                Err(EthereumError::PrecompileFailed(PrecompileFailure::Fatal {
                    exit_status: ExitFatal::Other(Cow::from(err.to_string())),
                }))
            }
        }
    }
}
