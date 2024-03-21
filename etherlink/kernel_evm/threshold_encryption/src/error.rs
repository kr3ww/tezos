// SPDX-FileCopyrightText: 2023-2024 TriliTech <contact@trili.tech>
//
// SPDX-License-Identifier: MIT

use rlp::DecoderError;
use tezos_crypto_rs::blake2b::Blake2bError;
use tezos_smart_rollup_host::{path::PathError, runtime::RuntimeError};

#[derive(Debug, thiserror::Error)]
pub enum TpkeFatalError {
    #[error(transparent)]
    Runtime(#[from] RuntimeError),
    #[error(transparent)]
    RlpDecode(#[from] DecoderError),
    #[error(transparent)]
    StorePath(#[from] PathError),
    #[error(transparent)]
    Blake2b(#[from] Blake2bError),
    #[error("Failed to decode committee: {0}")]
    CommitteeDecode(#[source] DecoderError),
    #[error("Key holders committee is not initialized for epoch {0}")]
    CommitteeNotInitialized(u32),
}
