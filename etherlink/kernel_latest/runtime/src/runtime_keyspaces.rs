// SPDX-FileCopyrightText: 2026 Nomadic Labs <contact@nomadic-labs.com>
//
// SPDX-License-Identifier: MIT

//! The kernel-host half of [`RuntimeKeyspaces`].
//!
//! The handle itself lives in `tezos-runtime-keyspaces`, a leaf crate, so that
//! `tezosx-interfaces` can name it in the `Registry` / `RuntimeInterface`
//! signatures without depending on [`KernelHost`] and the mock host it drags
//! along. What needs the kernel host stays here: [`init`], which is the only
//! keyspace load of a kernel invocation, and the mock aliases for the tests.
//! The host wrappers stay in this crate too — see
//! [`crate::safe_storage::ToSafeHost`].

use std::borrow::{Borrow, BorrowMut};

use tezos_smart_rollup_keyspace::{KeySpaceLoader, KeySpaceLoaderError};

use crate::runtime::{KernelHost, MockKernelHost};

pub use tezos_runtime_keyspaces::{
    read_logs_verbosity, RuntimeKeyspaces, BASE_KEYSPACE_NAME,
};

/// The handle a [`KernelHost`] over `H` mints.
pub type KernelRuntimeKeyspaces<R, H> =
    RuntimeKeyspaces<KernelHost<R, H>, <KernelHost<R, H> as KeySpaceLoader>::KeySpace>;

/// Build the kernel host over `host`, load the `/base` keyspace, and apply the
/// log verbosity it records.
///
/// The `Err` cannot fire: the `KernelHost` it builds starts from an empty
/// registry, so this first load has no name to collide with.
pub fn init<R, H>(host: H) -> Result<KernelRuntimeKeyspaces<R, H>, KeySpaceLoaderError>
where
    KernelHost<R, H>: KeySpaceLoader,
    H: BorrowMut<R> + Borrow<R>,
{
    RuntimeKeyspaces::load(KernelHost::init(host))
}

/// The `/base` keyspace a [`MockKernelHost`] mints, for the tests.
pub type MockKeySpace = <MockKernelHost as KeySpaceLoader>::KeySpace;

/// The handle a [`MockKernelHost`] mints, for the tests.
pub type MockRuntimeKeyspaces = RuntimeKeyspaces<MockKernelHost, MockKeySpace>;
