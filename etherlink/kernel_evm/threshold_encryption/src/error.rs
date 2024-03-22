// SPDX-FileCopyrightText: 2023-2024 TriliTech <contact@trili.tech>
//
// SPDX-License-Identifier: MIT

use rlp::DecoderError;
use tezos_smart_rollup_host::{path::PathError, runtime::RuntimeError};

#[derive(Debug, thiserror::Error)]
pub enum TpkeFatalError {
    #[error(transparent)]
    Runtime(#[from] RuntimeError),
    #[error(transparent)]
    StorePath(#[from] PathError),
    #[error("Failed to decode committee: {0}")]
    CommitteeDecode(#[source] DecoderError),
    #[error("Key holders committee is not initialized for epoch {0}")]
    CommitteeNotInitialized(u32),
    #[error("Failed to decode config: {0}")]
    ConfigDecode(#[source] DecoderError),
    #[error("Config is not initialized for epoch {0}")]
    ConfigNotInitialized(u32),
}
