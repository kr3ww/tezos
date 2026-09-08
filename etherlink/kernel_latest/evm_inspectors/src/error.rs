// SPDX-FileCopyrightText: 2026 Nomadic Labs <contact@nomadic-labs.com>
//
// SPDX-License-Identifier: MIT

use tezos_indexable_storage::IndexableStorageError;
use tezos_smart_rollup_keyspace::{KeyError, KeySpaceWriteError};
use thiserror::Error;

/// Failures raised while the inspectors persist their output to durable storage.
#[derive(Error, Debug, PartialEq, Eq, Clone)]
pub enum InspectorError {
    #[error("Invalid trace key: {0}")]
    Key(#[from] KeyError),
    #[error(transparent)]
    KeySpaceWrite(#[from] KeySpaceWriteError),
    #[error("Indexable storage push failed: {0}")]
    IndexableStorage(#[from] IndexableStorageError),
}
