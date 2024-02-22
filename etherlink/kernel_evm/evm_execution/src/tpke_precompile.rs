// SPDX-FileCopyrightText: 2022-2024 TriliTech <contact@trili.tech>
//
// SPDX-License-Identifier: MIT

//! TPKE precompiled contract.
//!
//! Decrypts, validates, and executes bundled transactions.

use std::borrow::Cow;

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
use tezos_ethereum::tx_common::EthereumTransactionCommon;

use crate::{handler::EvmHandler, precompiles::PrecompileOutcome, EthereumError};

pub const TPKE_PRECOMPILE_ADDRESS: u64 = 64;
pub const KEY_SHARES_PATH: RefPath = RefPath::assert_from(b"/tpke/key_shares");
pub const PUB_KEYS_PATH: RefPath = RefPath::assert_from(b"/tpke/pub_keys");

#[derive(Debug, thiserror::Error)]
pub enum TpkeError {
    #[error(transparent)]
    Runtime(#[from] RuntimeError),
    #[error(transparent)]
    RlpDecode(#[from] DecoderError),
    #[error(transparent)]
    StorePath(#[from] PathError),
    #[error("No key shares provided for the transaction {0}")]
    NoKeyShares(H256),
    #[error("No public key found for key holder #{0}")]
    NoPublicKey(u8),
}

impl TpkeError {
    pub fn is_user_fault(&self) -> bool {
        false
    }

    pub fn is_sequencer_fault(&self) -> bool {
        false
    }
}

#[derive(Debug, rlp::RlpEncodable, rlp::RlpDecodable)]
pub struct BundledTransaction {
    /// Inner transaction encrypted using AES
    encrypted_tx: Vec<u8>,
    /// AES key, encrypted using master TPKE key
    encrypted_key: Vec<u8>,
}

impl BundledTransaction {
    pub fn from_bytes(bytes: &[u8]) -> Result<Self, TpkeError> {
        Ok(rlp::decode(bytes)?)
    }

    pub fn tx_hash(&self) -> H256 {
        bytes_hash(&self.encrypted_tx)
    }

    pub fn decrypt_and_decode(
        &self,
        key: &[u8],
    ) -> Result<EthereumTransactionCommon, TpkeError> {
        todo!()
    }
}

#[derive(Debug, rlp::RlpEncodable, rlp::RlpDecodable)]
pub struct KeyShare {
    /// Key holder index as per initial DKG setup
    key_holder: u8,
    /// A decrypted share of the AES key
    decrypted_share: Vec<u8>,
}

/// Wrapped array of key shares for a particular transaction.
/// Should be written to the store upon decoding the blueprint.
#[derive(Debug, rlp::RlpEncodable, rlp::RlpDecodable)]
pub struct KeyShares(Vec<KeyShare>);

impl KeyShares {
    /// Loads a list of key shares from store for a given bundled tx hash
    pub fn load(host: &impl Runtime, tx_hash: &H256) -> Result<Self, TpkeError> {
        let path = concat(&KEY_SHARES_PATH, &path_from_h256(tx_hash)?)?;
        match host.store_read_all(&path) {
            // Encoded by us (upon blueprint validation)
            Ok(bytes) => Ok(rlp::decode(&bytes)?),
            Err(RuntimeError::PathNotFound) => {
                Err(TpkeError::NoKeyShares(tx_hash.clone()))
            }
            Err(err) => Err(err.into()),
        }
    }

    pub fn verify_and_combine(&self, host: &impl Runtime) -> Result<Vec<u8>, TpkeError> {
        for key_share in self.0.iter() {
            let pk = get_public_key(host, &key_share.key_holder)?;
            // Verify share
        }
        Ok(vec![])
    }
}

/// Get the path corresponding to an index of H256
pub fn path_from_h256(index: &H256) -> Result<OwnedPath, PathError> {
    let path_string = format!("/{}", hex::encode(index.to_fixed_bytes()));
    OwnedPath::try_from(path_string)
}

/// Get the path corresponding to an index of u8
pub fn path_from_u8(index: &u8) -> Result<OwnedPath, PathError> {
    let path_string = format!("/{}", index);
    OwnedPath::try_from(path_string)
}

/// Return public key of the particular key holder specified by its index
fn get_public_key(host: &impl Runtime, key_holder: &u8) -> Result<Vec<u8>, TpkeError> {
    let path = concat(&PUB_KEYS_PATH, &path_from_u8(key_holder)?)?;
    match host.store_read_all(&path) {
        Ok(bytes) => Ok(rlp::decode(&bytes)?),
        Err(RuntimeError::PathNotFound) => Err(TpkeError::NoPublicKey(*key_holder)),
        Err(err) => Err(err.into()),
    }
}

/// Compute Keccak 256 for some bytes
pub fn bytes_hash(bytes: &[u8]) -> H256 {
    H256(Keccak256::digest(bytes).into())
}

fn unbundle_transaction(
    host: &impl Runtime,
    input: &[u8],
) -> Result<EthereumTransactionCommon, TpkeError> {
    let bundled_tx = BundledTransaction::from_bytes(input)?;
    let key_shares = KeyShares::load(host, &bundled_tx.tx_hash())?;
    let key = key_shares.verify_and_combine(host)?;
    bundled_tx.decrypt_and_decode(&key)
}

fn tpke_precompile<Host: Runtime>(
    handler: &mut EvmHandler<Host>,
    input: &[u8],
    _context: &Context,
    _is_static: bool,
    _transfer: Option<Transfer>,
) -> Result<PrecompileOutcome, EthereumError> {
    match unbundle_transaction(handler.borrow_host(), input) {
        Ok(tx) => Ok(PrecompileOutcome {
            estimated_ticks: 0,
            exit_status: ExitReason::Succeed(ExitSucceed::Returned),
            output: tx.to_bytes(),
            withdrawals: vec![],
        }),
        Err(err) => {
            if err.is_user_fault() {
                // charge fee anyways
                Ok(PrecompileOutcome {
                    estimated_ticks: 0,
                    exit_status: ExitReason::Error(ExitError::Other(Cow::from(
                        err.to_string(),
                    ))),
                    output: vec![],
                    withdrawals: vec![],
                })
            } else if err.is_sequencer_fault() {
                // make full refund
                Ok(PrecompileOutcome {
                    estimated_ticks: 0,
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
mod tests {}
