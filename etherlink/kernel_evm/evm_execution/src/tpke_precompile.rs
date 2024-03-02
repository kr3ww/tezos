// SPDX-FileCopyrightText: 2022-2024 TriliTech <contact@trili.tech>
//
// SPDX-License-Identifier: MIT

//! TPKE precompiled contract.
//!
//! Decrypts, validates, and yields bundled transactions.

use std::{
    borrow::Cow,
    collections::BTreeMap,
    ops::{AddAssign, Div, Mul, Sub},
    str::FromStr,
};

use crate::abi::{fixed_bytes_parameter, h256_parameter};
use ark_bls12_381::{Bls12_381, Fr, G1Projective as G1, G2Affine};
use ark_ec::pairing::Pairing;
use ark_ff::{BigInt, One, Zero};
use ark_serialize::{CanonicalDeserialize, CanonicalSerialize, SerializationError};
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
use tezos_evm_logging::Level::{Error, Info};

use crate::{
    abi::bytes_parameter, fail_if_too_much, handler::EvmHandler,
    precompiles::PrecompileOutcome, EthereumError,
};

pub const ENCRYPTED_KEY_LEN: usize = 96 + 192 + 32; // G1, G2, payload
pub const UNBUNDLE_SHORT_METHOD_SIG: [u8; 4] = [85, 61, 81, 177];
pub const TPKE_PRECOMPILE_ADDRESS: &str = "ff00000000000000000000000000000000000002";
pub const KEY_SHARES_PATH: RefPath = RefPath::assert_from(b"/tpke/key_shares");
pub const PRE_COMBINED_PATH: RefPath = RefPath::assert_from(b"/tpke/pre_combined");

// G2 generator, in serialized form
pub const G2_HEX: &str = "\
    1950d1ac4952852d6b2646c08ed0ca880267075139644fbb40231731019e1554\
    5ff436e151f13a55c765088c9c3b44f001323f212bb909e7eb1ea311c861042a\
    f0e5bcde86bf3597e52dc5b639298e84b068725ead48e507443296b9d487d095\
    11a40dd0e03dbc08d65ed7fc206bdef30795bb3c7ec9c01a9b85c97783438c9f\
    f84acb66b451d91dd3c2fff4cd596f0b10566dc7f2c2004828c486424b54f008\
    7a800e3ce2206acb4cdfa32a087c4316f97dbcca687e15a17b4ead3b9bcdffbc";

// Cached Lagrange coefficients
pub const LG_012: [[u64; 4]; 3] = [
    [
        25769803770,
        688531696190609414,
        14746174755580473312,
        5219131064341958734,
    ],
    [
        18446744043644780551,
        5345627712347472888,
        7391788216768849957,
        3134385795122490617,
    ],
    [
        8589934590,
        6378425256633387010,
        11064306276430008309,
        1739710354780652911,
    ],
];

#[derive(Debug, Clone, PartialEq, Eq, CanonicalSerialize, CanonicalDeserialize)]
pub struct KeyShares(pub BTreeMap<u8, G1>);

impl KeyShares {
    #[cfg(test)]
    pub fn to_bytes(&self) -> Vec<u8> {
        let mut output = Vec::new();
        self.serialize_uncompressed(&mut output)
            .expect("Failed to serialize key shares");
        output
    }
}

#[derive(Debug)]
pub struct BundledTransaction {
    pub bundle_hash: H256,
    pub encrypted_tx: Vec<u8>,
    pub encrypted_key: Vec<u8>,
    pub nonce: [u8; 12],
    pub key_hash: H256,
}

#[derive(Debug, thiserror::Error)]
pub enum TpkeError {
    #[error(transparent)]
    Runtime(#[from] RuntimeError),
    #[error(transparent)]
    RlpDecode(#[from] DecoderError),
    #[error(transparent)]
    StorePath(#[from] PathError),
    #[error(transparent)]
    Blake2b(#[from] Blake2bError),
    #[error("No key shares provided for the payload {0}")]
    NoSymKeyShares(H256),
    #[error("Failed to decode calldata: {0}")]
    AbiDecode(&'static str),
    #[error("Invalid encrypted key length: {0}")]
    InvalidEncryptedSymKeyLen(usize),
    #[error("Failed to decode public key: {0}")]
    TePublicKeyDecode(#[source] SerializationError),
    #[error("Failed to decode key shares: {0}")]
    SymKeySharesDecode(#[source] SerializationError),
    #[error("Failed to decode bundled (inner) tx: {0}")]
    BundledTransactionDecode(#[source] DecoderError),
    #[error("Failed to decrypt bundled (inner) tx: {0}")]
    BundledTransactionDecrypt(LoopError),
    #[error("Invalid pre-combined key length: {0}")]
    InvalidPreCombinedKeyLen(usize),
    #[error("No pre-combined key provided for bundle: {0}")]
    NoPreCombinedKey(H256),
}

impl TpkeError {
    pub fn is_bundler_fault(&self) -> bool {
        matches!(
            self,
            Self::AbiDecode(_)
                | Self::InvalidEncryptedSymKeyLen(_)
                | Self::BundledTransactionDecode(_)
                | Self::BundledTransactionDecrypt(_)
        )
    }

    pub fn is_sequencer_fault(&self) -> bool {
        matches!(
            self,
            Self::NoSymKeyShares(_)
                | Self::SymKeySharesDecode(_)
                | Self::NoPreCombinedKey(_)
                | Self::InvalidPreCombinedKeyLen(_)
        )
    }
}

/// Get the path corresponding to an index of H256
pub fn path_from_h256(index: &H256) -> Result<OwnedPath, PathError> {
    let path_string = format!("/{}", hex::encode(index.to_fixed_bytes()));
    OwnedPath::try_from(path_string)
}

/// Return the pre-combined key given the bundle hash (assuming sequencer has provided that)
pub(crate) fn read_pre_combined_key(
    host: &impl Runtime,
    bundle_hash: &H256,
) -> Result<Vec<u8>, TpkeError> {
    if cfg!(feature = "benchmark") {
        const PCK: &str = include_str!("./tpke_mock_data/pre_combined");
        log!(host, Info, "[BENCHMARK] Using mocked pre-combined key");
        return Ok(hex::decode(PCK).unwrap());
    }

    let path = concat(&PRE_COMBINED_PATH, &path_from_h256(bundle_hash)?)?;
    match host.store_read_all(&path) {
        Ok(bytes) => {
            if bytes.len() != 32 {
                Err(TpkeError::InvalidPreCombinedKeyLen(bytes.len()))
            } else {
                Ok(bytes)
            }
        }
        Err(RuntimeError::PathNotFound) => Err(TpkeError::NoPreCombinedKey(*bundle_hash)),
        Err(err) => Err(err.into()),
    }
}

/// Return key shares for a particular bundled transaction (specified by its hash)
pub(crate) fn read_key_shares(
    host: &impl Runtime,
    bundle_hash: &H256,
) -> Result<KeyShares, TpkeError> {
    if cfg!(feature = "benchmark") {
        const HASH: &str = include_str!("./tpke_mock_data/payload_hash");
        if *bundle_hash != H256::from_str(HASH).unwrap() {
            panic!("[BENCHMARK] Expected mocked payload hash {}", HASH);
        }
        const KEY_SHARES: &str = include_str!("./tpke_mock_data/key_shares");
        log!(host, Info, "[BENCHMARK] Using mocked key shares");
        return Ok(KeyShares::deserialize_uncompressed_unchecked(
            hex::decode(KEY_SHARES).unwrap().as_slice(),
        )
        .unwrap());
    }

    let path = concat(&KEY_SHARES_PATH, &path_from_h256(bundle_hash)?)?;
    match host.store_read_all(&path) {
        Ok(bytes) => KeyShares::deserialize_uncompressed_unchecked(&bytes[..])
            .map_err(TpkeError::SymKeySharesDecode),
        Err(RuntimeError::PathNotFound) => Err(TpkeError::NoSymKeyShares(*bundle_hash)),
        Err(err) => Err(err.into()),
    }
}

/// Encrypt or decrypt raw input using ChaCha20 stream cipher
pub(crate) fn chacha20_apply(
    input: &[u8],
    key: &[u8],
    nonce: &[u8],
) -> Result<Vec<u8>, TpkeError> {
    // 12 bytes nonce
    let nonce = Nonce::from_slice(nonce);
    // Key is expected to be 32 bytes
    let mut cipher = ChaCha20::new(Key::from_slice(key), nonce);
    let mut output = input.to_vec();
    cipher
        .try_apply_keystream(&mut output)
        .map_err(TpkeError::BundledTransactionDecrypt)?;
    Ok(output)
}

pub fn keccak256(bytes: &[u8]) -> H256 {
    H256(Keccak256::digest(bytes).into())
}

pub fn sha256(bytes: &[u8]) -> Vec<u8> {
    let mut hasher = sha2::Sha256::new();
    hasher.update(bytes);
    hasher.finalize().to_vec()
}

/// Calculate Lagrange coefficient
pub(crate) fn lagrange_coefficient(indices: &[u8], j: u8) -> Fr {
    if indices == &[0, 1, 2] {
        // Simple "from" cast does not work for some reason
        return Fr {
            0: BigInt::new(LG_012[j as usize]),
            1: Default::default(),
        };
    }

    let num = indices
        .iter()
        .map(|x| {
            if *x == j {
                Fr::one()
            } else {
                Fr::zero().sub(Fr::from(*x as u128)).sub(Fr::one())
            }
        })
        .fold(Fr::one(), |acc, x| acc.mul(x));

    let den = indices
        .iter()
        .map(|x| {
            if *x == j {
                Fr::one()
            } else {
                Fr::from(j).sub(Fr::from(*x as u128))
            }
        })
        .fold(Fr::one(), |acc, x| acc.mul(x));

    num.div(den)
}

/// Get threshold decryption result using key shares.
///
/// Assuming key shares are already validated.
pub(crate) fn combine_key_shares(
    host: &impl Runtime,
    key_shares: KeyShares,
    encrypted_key: &[u8],
) -> Result<Vec<u8>, TpkeError> {
    log!(host, Info, "[BZTE] loading G2 generator point ...");
    let g2 = G2Affine::deserialize_uncompressed_unchecked(
        hex::decode(G2_HEX).unwrap().as_slice(),
    )
    .unwrap();

    log!(host, Info, "[BZTE] evaluating polynomial ...");
    let indices: Vec<u8> = key_shares.0.keys().cloned().collect();

    let mut p = G1::zero();
    for (j, share) in key_shares.0.into_iter() {
        log!(host, Info, "[BZTE] calc langrange coeff ...");
        let coef = lagrange_coefficient(&indices, j);
        // log!(
        //     host,
        //     Info,
        //     "[CACHE] Langrange coeff for {:?} / {} is {:?}",
        //     indices,
        //     j,
        //     coef.0.0
        // );

        log!(host, Info, "[BZTE] mult key share ...");
        let prod = share.mul(coef);

        log!(host, Info, "[BZTE] sum prod...");
        p.add_assign(prod);
    }

    log!(host, Info, "[BZTE] pairing ...");
    let r = Bls12_381::pairing(p, g2);

    log!(host, Info, "[BZTE] decrypting ...");
    let mut ret = Vec::new();
    r.serialize_compressed(&mut ret).unwrap();
    ret = sha256(&ret);

    // Encrypted key payload only (skip u,w)
    let v = &encrypted_key[encrypted_key.len() - 32..];
    for (i, ri) in ret.iter_mut().enumerate().take(32) {
        *ri ^= v[i];
    }

    log!(host, Info, "[BZTE] done");
    Ok(ret)
}

/// ABI decode precompile call: unbundle(bytes,bytes,bytes<12>,u256)
pub(crate) fn abi_decode_bundled_tx(
    input: &[u8],
) -> Result<BundledTransaction, TpkeError> {
    if input.len() < 4 {
        return Err(TpkeError::AbiDecode("method sig"));
    }

    let bundle_hash = keccak256(input);
    let (method_sig, input_data) = input.split_at(4);

    match method_sig {
        _ if method_sig == &UNBUNDLE_SHORT_METHOD_SIG => {
            let encrypted_tx =
                bytes_parameter(input_data, 0).ok_or(TpkeError::AbiDecode("encrypted tx"))?;
            let encrypted_key =
                bytes_parameter(input_data, 1).ok_or(TpkeError::AbiDecode("encrypted key"))?;
            // Ensure encrypted key len (G1+G2 compressed/uncompressed + 32 bytes payload)
            if encrypted_key.len() != ENCRYPTED_KEY_LEN {
                return Err(TpkeError::InvalidEncryptedSymKeyLen(encrypted_key.len()));
            }
            let nonce =
                fixed_bytes_parameter(input_data, 2).ok_or(TpkeError::AbiDecode("nonce"))?;
            let key_hash = h256_parameter(input_data, 3).ok_or(TpkeError::AbiDecode("key hash"))?;
            Ok(BundledTransaction {
                bundle_hash,
                encrypted_tx: encrypted_tx.to_vec(),
                encrypted_key: encrypted_key.to_vec(),
                nonce,
                key_hash,
            })
        }
        _ => Err(TpkeError::AbiDecode("unsupported")),
    }
}

/// Precompile business logic
pub(crate) fn unbundle_transaction(
    host: &impl Runtime,
    input: &[u8],
) -> Result<Vec<u8>, TpkeError> {
    log!(
        host,
        Info,
        "1. ABI decode bundled transaction from calldata ..."
    );
    let BundledTransaction {
        bundle_hash,
        encrypted_tx,
        encrypted_key,
        nonce,
        key_hash,
    } = abi_decode_bundled_tx(input)?;

    log!(host, Info, "2. Try to get a pre-combined key ...");
    let sym_key = match read_pre_combined_key(host, &bundle_hash) {
        Ok(pre_combined_key) => {
            if keccak256(&pre_combined_key) == key_hash {
                log!(host, Info, "3a. Key hash matches pre-combined key!");
                pre_combined_key
            } else {
                log!(
                    host,
                    Info,
                    "3b. Key hash mismatch, re-combining to decide who's gonna pay ..."
                );
                let key_shares = read_key_shares(host, &bundle_hash)?;
                let combined_key = combine_key_shares(host, key_shares, &encrypted_key)?;
                if pre_combined_key == combined_key {
                    log!(host, Info, "Sequencer provided valid key, bundler pays");
                    // handler.record_cost(combine cost)
                } else if keccak256(&combined_key) == key_hash {
                    log!(
                        host,
                        Info,
                        "Bundler provided valid key hash, sequencer pays"
                    );
                } else {
                    log!(
                        host,
                        Info,
                        "Neither party provided valid data (?), both pay"
                    );
                    // handler.record_cost(combine / 2)
                }
                combined_key
            }
        }
        Err(TpkeError::NoPreCombinedKey(_)) => {
            log!(
                host,
                Info,
                "3c. No pre-combined key provided, combining (sequencer pays) ..."
            );
            let key_shares = read_key_shares(host, &bundle_hash)?;
            combine_key_shares(host, key_shares, &encrypted_key)?
        }
        Err(err) => return Err(err),
    };

    log!(
        host,
        Info,
        "4. Decrypt transaction using combined key and user-provided nonce ..."
    );
    let tx_bytes = chacha20_apply(&encrypted_tx, &sym_key, &nonce)?;

    log!(
        host,
        Info,
        "5. Ensure we can parse Ethereum transaction from the decrypted bytes ..."
    );
    let _ = EthereumTransactionCommon::from_bytes(&tx_bytes)
        .map_err(TpkeError::BundledTransactionDecode)?;

    Ok(tx_bytes)
}

pub(crate) fn estimate_ticks(_input_len: usize) -> u64 {
    // TODO(benchmark)
    1_100_000_000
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
        // TODO(benchmark): handler.record_cost(general cost)
        Ok(output) => Ok(PrecompileOutcome {
            estimated_ticks,
            exit_status: ExitReason::Succeed(ExitSucceed::Returned),
            output,
            withdrawals: vec![],
        }),
        Err(err) => {
            if err.is_bundler_fault() {
                // TODO(benchmark): handler.record_cost(general cost)
                log!(
                    handler.borrow_host(),
                    Info,
                    "TPKE execution failed (bundler's fault): {}",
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
