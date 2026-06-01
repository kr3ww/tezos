// SPDX-FileCopyrightText: 2024 Nomadic Labs <contact@nomadic-labs.com>
//
// SPDX-License-Identifier: MIT

use tezos_smart_rollup_host::path::RefPath;

pub mod extensions;
pub mod keyspace;
pub mod runtime;
pub mod snapshot;

/// Durable-storage root of the Etherlink (EVM) world state.
pub const ETHERLINK_SAFE_STORAGE_ROOT_PATH: RefPath =
    RefPath::assert_from(b"/evm/world_state");
