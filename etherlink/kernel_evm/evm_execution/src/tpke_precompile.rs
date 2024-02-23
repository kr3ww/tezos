// SPDX-FileCopyrightText: 2022-2024 TriliTech <contact@trili.tech>
//
// SPDX-License-Identifier: MIT

//! TPKE precompiled contract.
//!
//! Decrypts, validates, and yields bundled transactions.

use std::{
    borrow::Cow,
    collections::{BTreeMap, HashMap},
};

use ark_bls12_381::G1Projective as G1;
use ark_serialize::{CanonicalDeserialize, CanonicalSerialize, SerializationError};
use bzte::{TPKECipherText, TPKEError, TPKEPublicKey};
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
use tezos_evm_logging::Level::Info;

use crate::{
    abi::bytes_parameter, fail_if_too_much, handler::EvmHandler,
    precompiles::PrecompileOutcome, EthereumError,
};

pub const TPKE_PRECOMPILE_ADDRESS: &'static str =
    "ff00000000000000000000000000000000000002";
pub const KEY_SHARES_PATH: RefPath = RefPath::assert_from(b"/tpke/key_shares");
pub const PUBLIC_KEY_PATH: RefPath = RefPath::assert_from(b"/tpke/public_key");

#[derive(Debug, CanonicalSerialize, CanonicalDeserialize)]
pub struct KeyShares(BTreeMap<u8, G1>);

impl Into<HashMap<usize, G1>> for KeyShares {
    fn into(self) -> HashMap<usize, G1> {
        self.0.into_iter().map(|(k, v)| (k as usize, v)).collect()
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
        match self {
            Self::AbiDecode => true,
            Self::EncryptedSymKeyDecode(_) => true,
            Self::BundledTransactionDecode(_) => true,
            Self::BundledTransactionDecrypt(_) => true,
            Self::InvalidSymKeyLen(_) => true,
            Self::Tpke(TPKEError::InvalidCiphertext) => true,
            _ => false,
        }
    }

    pub fn is_sequencer_fault(&self) -> bool {
        match self {
            Self::NoSymKeyShares(_) => true,
            Self::NoTePublicKey => true,
            Self::SymKeySharesDecode(_) => true,
            Self::Tpke(TPKEError::InvalidShare) => true,
            _ => false,
        }
    }
}

/// Get the path corresponding to an index of H256
pub fn path_from_h256(index: &H256) -> Result<OwnedPath, PathError> {
    let path_string = format!("/{}", hex::encode(index.to_fixed_bytes()));
    OwnedPath::try_from(path_string)
}

/// Return TE master public key + public keys of all participants
fn read_te_public_key(host: &impl Runtime) -> Result<TPKEPublicKey, TpkeError> {
    match host.store_read_all(&PUBLIC_KEY_PATH) {
        Ok(bytes) => {
            TPKEPublicKey::from_bytes(&bytes).map_err(|e| TpkeError::TePublicKeyDecode(e))
        }
        Err(RuntimeError::PathNotFound) => Err(TpkeError::NoTePublicKey),
        Err(err) => Err(err.into()),
    }
}

/// Return TE master public key + public keys of all participants
fn read_sym_key_shares(
    host: &impl Runtime,
    payload_hash: &H256,
) -> Result<KeyShares, TpkeError> {
    let path = concat(&KEY_SHARES_PATH, &path_from_h256(payload_hash)?)?;
    match host.store_read_all(&path) {
        Ok(bytes) => KeyShares::deserialize_compressed(&bytes[..])
            .map_err(|e| TpkeError::SymKeySharesDecode(e)),
        Err(RuntimeError::PathNotFound) => {
            Err(TpkeError::NoSymKeyShares(payload_hash.clone()))
        }
        Err(err) => Err(err.into()),
    }
}

/// Encrypt or decrypt raw input using ChaCha20 stream cipher
fn chacha20_apply(input: &[u8], key: &[u8]) -> Result<Vec<u8>, TpkeError> {
    // 12 bytes nonce (FIXME)
    let nonce = Nonce::from_slice(b"secret nonce");
    // Key is expected to be 32 bytes
    let mut cipher = ChaCha20::new(Key::from_slice(key), nonce);
    let mut output = input.to_vec();
    cipher
        .try_apply_keystream(&mut output)
        .map_err(|e| TpkeError::BundledTransactionDecrypt(e))?;
    Ok(output)
}

/// Compute Keccak 256 for some bytes
pub fn bytes_hash(bytes: &[u8]) -> H256 {
    H256(Keccak256::digest(bytes).into())
}

/// Combine (threshold) decrypted key shares and apply ChaCha20 stream cipher
fn combine_and_decrypt(
    encrypted_tx: &[u8],
    encrypted_sym_key: TPKECipherText,
    te_public_key: TPKEPublicKey,
    sym_key_shares: &HashMap<usize, G1>,
) -> Result<Vec<u8>, TpkeError> {
    let sym_key = te_public_key.combine_shares(&encrypted_sym_key, sym_key_shares)?;

    if sym_key.len() != 32 {
        return Err(TpkeError::InvalidSymKeyLen(sym_key.len()));
    }

    Ok(chacha20_apply(encrypted_tx, &sym_key)?)
}

/// ABI decode precompile call: unbundle(bytes,bytes) | 0xc459e53c
fn abi_decode_bundled_tx(input: &[u8]) -> Result<BundledTransaction, TpkeError> {
    let payload_hash = bytes_hash(input);
    match input {
        [0xc4, 0x59, 0xe5, 0x3c, input_data @ ..] => {
            let encrypted_tx =
                bytes_parameter(input_data, 0).ok_or(TpkeError::AbiDecode)?;
            let encrypted_key = TPKECipherText::from_bytes(
                bytes_parameter(input_data, 1).ok_or(TpkeError::AbiDecode)?,
            )
            .map_err(|e| TpkeError::EncryptedSymKeyDecode(e))?;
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
fn unbundle_transaction(host: &impl Runtime, input: &[u8]) -> Result<Vec<u8>, TpkeError> {
    // 1. ABI decode encrypted transaction and ChaCha key from calldata
    let bundled_tx = abi_decode_bundled_tx(input)?;

    // 2. Load TPKE keys and decrypted shares from the store
    let te_public_key = read_te_public_key(host)?;
    let sym_key_shares = read_sym_key_shares(host, &bundled_tx.payload_hash)?;

    // 3. Combine decrypted shares and decrypt the bundled transaction
    let tx_bytes = combine_and_decrypt(
        &bundled_tx.encrypted_tx,
        bundled_tx.encrypted_key,
        te_public_key,
        &sym_key_shares.into(),
    )?;

    // 4. Ensure we can parse Ethereum transaction from the decrypted bytes
    let _ = EthereumTransactionCommon::from_bytes(&tx_bytes)
        .map_err(|e| TpkeError::BundledTransactionDecode(e))?;

    Ok(tx_bytes)
}

fn estimate_ticks(_input_len: usize) -> u64 {
    // TODO
    100_000_000
}

pub fn tpke_precompile<Host: Runtime>(
    handler: &mut EvmHandler<Host>,
    input: &[u8],
    _context: &Context,
    _is_static: bool,
    _transfer: Option<Transfer>,
) -> Result<PrecompileOutcome, EthereumError> {
    log!(handler.borrow_host(), Info, "Calling identity precompile");
    let estimated_ticks = fail_if_too_much!(estimate_ticks(input.len()), handler);

    match unbundle_transaction(handler.borrow_host(), input) {
        Ok(output) => Ok(PrecompileOutcome {
            estimated_ticks,
            exit_status: ExitReason::Succeed(ExitSucceed::Returned),
            output,
            withdrawals: vec![],
        }),
        Err(err) => {
            if err.is_user_fault() {
                // Charge fee anyways
                Ok(PrecompileOutcome {
                    estimated_ticks,
                    exit_status: ExitReason::Error(ExitError::Other(Cow::from(
                        err.to_string(),
                    ))),
                    output: vec![],
                    withdrawals: vec![],
                })
            } else if err.is_sequencer_fault() {
                // Make full refund
                Ok(PrecompileOutcome {
                    estimated_ticks,
                    exit_status: ExitReason::Revert(ExitRevert::Reverted),
                    output: vec![],
                    withdrawals: vec![],
                })
            } else {
                Err(EthereumError::PrecompileFailed(PrecompileFailure::Fatal {
                    exit_status: ExitFatal::Other(Cow::from(err.to_string())),
                }))
            }
        }
    }
}

#[cfg(test)]
mod tests {
    use std::{collections::HashMap, str::FromStr};

    use ark_bls12_381::G1Projective as G1;
    use bzte::keygen;
    use evm::Config;
    use host::runtime::Runtime;
    use primitive_types::{H160, U256};
    use tezos_ethereum::block::{BlockConstants, BlockFees};
    use tezos_smart_rollup_mock::MockHost;

    use crate::{
        account_storage::init_account_storage,
        handler::{EvmHandler, ExecutionOutcome},
        precompiles::{self, PrecompileFn},
    };

    use super::{
        chacha20_apply, combine_and_decrypt, tpke_precompile, TPKE_PRECOMPILE_ADDRESS,
    };

    #[test]
    fn test_combine_and_decrypt() {
        // Bundled transaction
        let inner_tx = [1u8; 100];

        // Random sym key
        let chacha_key = [2u8; 32];

        // Encrypted transaction
        let encrypted_tx = chacha20_apply(&inner_tx, &chacha_key).unwrap();

        // DKG
        let (te_public_key, sks) = keygen(7, 3);

        // Sym key encryption
        let encrypted_sym_key = te_public_key.encrypt(&chacha_key).unwrap();

        // Decrypt shares
        let shares: Vec<G1> = sks
            .iter()
            .map(|sk| sk.decrypt_share(&encrypted_sym_key).unwrap())
            .collect();

        // Take 3
        let mut sym_key_shares: HashMap<usize, G1> = HashMap::new();
        for i in 0..3 {
            sym_key_shares.insert(i, shares[i]);
        }

        // Combine and decrypt
        let res = combine_and_decrypt(
            &encrypted_tx,
            encrypted_sym_key,
            te_public_key,
            &sym_key_shares,
        )
        .unwrap();

        // That's our bundled tx
        assert_eq!(res, inner_tx.to_vec());
    }

    fn execute_precompile<Host: Runtime>(
        host: &mut Host,
        input: Vec<u8>,
    ) -> ExecutionOutcome {
        let mut evm_account_storage = init_account_storage().unwrap();

        let block = BlockConstants::first_block(
            U256::zero(),
            U256::one(),
            BlockFees::new(U256::from(21000), U256::from(1000)),
        );
        let config = Config::shanghai();
        let callee = H160::from_str(TPKE_PRECOMPILE_ADDRESS).unwrap();
        let origin = H160::zero();

        let mut precompiles = precompiles::precompile_set::<Host>();
        precompiles.insert(callee, tpke_precompile as PrecompileFn<Host>);

        let mut handler = EvmHandler::new(
            host,
            &mut evm_account_storage,
            origin,
            &block,
            &config,
            &precompiles,
            1_000_000_000,
            U256::from(21000),
            false,
        );

        handler
            .call_contract(origin, callee, None, input, None, false)
            .expect("Failed to call precompile")
    }

    #[test]
    fn test_execute_precompile() {
        let mut host = MockHost::default();

        let res = execute_precompile(&mut host, vec![]);

        println!("{:#?}", res);
    }
}
