// SPDX-FileCopyrightText: 2026 Functori <contact@functori.com>
//
// SPDX-License-Identifier: MIT

use tezos_indexable_storage::IndexableStorageError;
use tezos_smart_rollup_host::{path::PathError, runtime::RuntimeError};
use thiserror::Error;

/// Failures raised while the inspectors (call tracer, struct logger) persist
/// their output to durable storage.
///
/// This is intentionally separate from the kernel-wide [`EvmKernelError`] so the
/// inspectors module can be extracted into its own crate (a dependency of
/// `tezosx-journal`) without pulling in the rest of `revm-etherlink`. The
/// `From<InspectorError>` conversions into the kernel error types live in
/// `crate::error`.
///
/// [`EvmKernelError`]: crate::error::EvmKernelError
#[derive(Error, Debug, PartialEq, Eq, Clone)]
pub enum InspectorError {
    #[error("Runtime error: {0}")]
    Runtime(#[from] RuntimeError),
    #[error("Path error: {0}")]
    Path(#[from] PathError),
    #[error("Indexable storage push failed: {0}")]
    IndexableStorage(#[from] IndexableStorageError),
}
