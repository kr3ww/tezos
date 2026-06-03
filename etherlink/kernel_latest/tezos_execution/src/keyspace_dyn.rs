// SPDX-FileCopyrightText: 2026 Functori <contact@functori.com>
//
// SPDX-License-Identifier: MIT

//! Object-safe shim over [`tezos_smart_rollup_keyspace::KeySpace`].
//!
//! [`KeySpace::set`] / [`KeySpace::write`] take `impl AsRef<[u8]>`, which makes
//! the trait not object-safe. Phase 3 of the KeySpace migration threads a single
//! `/tez/tez_accounts` keyspace handle through the whole Tezos execution engine
//! (`TcCtx` and the account/storage helpers). Carrying it as a trait object
//! (`&mut dyn KeySpaceDyn`) avoids adding a `KS` generic to every
//! `TcCtx`/`Ctx`-bearing signature; this shim restores object-safety by taking
//! `&[u8]` instead of `impl AsRef<[u8]>`.

use tezos_smart_rollup_keyspace::{Key, KeySpace, KeySpaceWriteError};

/// Object-safe counterpart of [`KeySpace`]. See the module docs.
pub trait KeySpaceDyn {
    /// See [`KeySpace::get`].
    fn get(&self, key: &Key) -> Option<Vec<u8>>;
    /// See [`KeySpace::read`].
    fn read(&self, key: &Key, offset: usize, buffer: &mut [u8]) -> Option<usize>;
    /// See [`KeySpace::set`].
    fn set(&mut self, key: &Key, value: &[u8]) -> Result<(), KeySpaceWriteError>;
    /// See [`KeySpace::write`].
    fn write(
        &mut self,
        key: &Key,
        offset: usize,
        data: &[u8],
    ) -> Result<usize, KeySpaceWriteError>;
    /// See [`KeySpace::value_length`].
    fn value_length(&self, key: &Key) -> Option<usize>;
    /// See [`KeySpace::contains`].
    fn contains(&self, key: &Key) -> bool;
    /// See [`KeySpace::delete`].
    fn delete(&mut self, key: &Key) -> bool;
}

impl<T: KeySpace> KeySpaceDyn for T {
    fn get(&self, key: &Key) -> Option<Vec<u8>> {
        KeySpace::get(self, key)
    }
    fn read(&self, key: &Key, offset: usize, buffer: &mut [u8]) -> Option<usize> {
        KeySpace::read(self, key, offset, buffer)
    }
    fn set(&mut self, key: &Key, value: &[u8]) -> Result<(), KeySpaceWriteError> {
        KeySpace::set(self, key, value)
    }
    fn write(
        &mut self,
        key: &Key,
        offset: usize,
        data: &[u8],
    ) -> Result<usize, KeySpaceWriteError> {
        KeySpace::write(self, key, offset, data)
    }
    fn value_length(&self, key: &Key) -> Option<usize> {
        KeySpace::value_length(self, key)
    }
    fn contains(&self, key: &Key) -> bool {
        KeySpace::contains(self, key)
    }
    fn delete(&mut self, key: &Key) -> bool {
        KeySpace::delete(self, key)
    }
}
