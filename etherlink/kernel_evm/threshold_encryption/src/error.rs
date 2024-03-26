// SPDX-FileCopyrightText: 2023-2024 TriliTech <contact@trili.tech>
//
// SPDX-License-Identifier: MIT

use evm_execution::{
    account_storage::AccountStorageError, DurableStorageError, EthereumError,
};
use rlp::DecoderError;
use tezos_smart_rollup_host::{path::PathError, runtime::RuntimeError};
use tezos_smart_rollup_storage::StorageError;

#[derive(Debug, thiserror::Error)]
pub enum TpkeFatalError {
    #[error(transparent)]
    Runtime(#[from] RuntimeError),
    #[error(transparent)]
    Ethereum(#[from] EthereumError),
    #[error(transparent)]
    StorePath(#[from] PathError),
    #[error(transparent)]
    DurableStorage(#[from] DurableStorageError),
    #[error(transparent)]
    Storage(#[from] StorageError),
    #[error(transparent)]
    AccountStorage(#[from] AccountStorageError),
    #[error("Failed to decode committee: {0}")]
    CommitteeDecode(#[source] DecoderError),
    #[error("Key holders committee is not initialized for epoch {0}")]
    CommitteeNotInitialized(u32),
    #[error("Bundler cannot pay for the fees")]
    NotEnoughFunds,
}
