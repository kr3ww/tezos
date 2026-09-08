// SPDX-FileCopyrightText: 2023 Nomadic Labs <contact@nomadic-labs.com>
// SPDX-FileCopyrightText: 2024 Functori <contact@functori.com>
//
// SPDX-License-Identifier: MIT

use num_bigint::{BigUint, TryFromBigIntError};
use rlp::DecoderError;
use tezos_smart_rollup_host::path::PathError;
use tezos_smart_rollup_host::runtime::RuntimeError;
use tezos_smart_rollup_keyspace::{Key, KeyError, KeySpace, KeySpaceWriteError};
use tezos_smart_rollup_storage::StorageError;
use tezos_storage::error::Error as GenStorageError;
use thiserror::Error;

#[derive(Error, Debug, Eq, PartialEq, Clone)]
pub enum IndexableStorageError {
    #[error(transparent)]
    Path(#[from] PathError),
    #[error(transparent)]
    Runtime(#[from] RuntimeError),
    #[error(transparent)]
    Storage(#[from] StorageError),
    #[error("Failed to decode: {0}")]
    RlpDecoderError(DecoderError),
    #[error("Storage error: error while reading a value (incorrect size). Expected {expected} but got {actual}")]
    InvalidLoadValue { expected: usize, actual: usize },
    #[error("Storage error: index out of bound")]
    IndexOutOfBounds,
    #[error("Storage error: Failed to encode a value with BinWriter: {0}")]
    BinWriteError(String),
    #[error("Storage error: Failed to decode a value with NomReader: {0}")]
    NomReadError(String),
    #[error("Tried casting an Implicit account into an Originated account")]
    ImplicitToOriginated,
    #[error("Tried casting an Originated account into an Implicit account")]
    OriginatedToImplicit,
    #[error("Typechecking error: {0}")]
    TcError(String),
    #[error("BigInt conversion error: {0}")]
    TryFromBigIntError(TryFromBigIntError<BigUint>),
    #[error("Internal invariant violation: {0}")]
    Internal(String),
    #[error(transparent)]
    KeySpaceWrite(#[from] KeySpaceWriteError),
    #[error("Invalid keyspace key: {0}")]
    KeySpaceKey(#[from] KeyError),
}

impl From<GenStorageError> for IndexableStorageError {
    fn from(e: GenStorageError) -> Self {
        match e {
            GenStorageError::Path(e) => IndexableStorageError::Path(e),
            GenStorageError::Runtime(e) => IndexableStorageError::Runtime(e),
            GenStorageError::Key(e) => IndexableStorageError::KeySpaceKey(e),
            GenStorageError::Storage(e) => IndexableStorageError::Storage(e),
            GenStorageError::RlpDecoderError(e) => {
                IndexableStorageError::RlpDecoderError(e)
            }
            GenStorageError::InvalidLoadValue { expected, actual } => {
                IndexableStorageError::InvalidLoadValue { expected, actual }
            }
            GenStorageError::NomReadError(msg) => {
                IndexableStorageError::NomReadError(msg)
            }
            GenStorageError::KeySpaceNomReadError(error) => {
                IndexableStorageError::NomReadError(error.to_string())
            }
            GenStorageError::KeySpaceStoreBinError(error) => {
                IndexableStorageError::BinWriteError(error.to_string())
            }
            GenStorageError::BinWriteError(msg) => {
                IndexableStorageError::BinWriteError(msg)
            }
            GenStorageError::ImplicitToOriginated => {
                IndexableStorageError::ImplicitToOriginated
            }
            GenStorageError::OriginatedToImplicit => {
                IndexableStorageError::OriginatedToImplicit
            }
            GenStorageError::TcError(msg) => IndexableStorageError::TcError(msg),
            GenStorageError::TryFromBigIntError(msg) => {
                IndexableStorageError::TryFromBigIntError(msg)
            }
            GenStorageError::Internal(msg) => IndexableStorageError::Internal(msg),
        }
    }
}

/// A push-only mapping from increasing integers to bytes, addressed by a
/// relative key `prefix` inside a [`KeySpace`].
///
/// For a keyspace loaded under the name `/name` and a prefix `/p`, the
/// counter lives at `/name/p/length` and the values at `/name/p/<index>`.
pub struct KeyspaceIndexableStorage {
    prefix: Key,
}

impl KeyspaceIndexableStorage {
    pub fn new(prefix: Key) -> Self {
        Self { prefix }
    }

    fn value_key(&self, index: u64) -> Result<Key, IndexableStorageError> {
        // The index being an integer, it is always a valid key segment; the
        // construction can only fail if `prefix` plus the segment exceeds
        // the maximum key size.
        Key::try_from(format!("{}/{}", self.prefix, index)).map_err(Into::into)
    }

    fn length_key(&self) -> Result<Key, IndexableStorageError> {
        Key::try_from(format!("{}/length", self.prefix)).map_err(Into::into)
    }

    /// `length` returns the number of keys in the storage. If the length
    /// key does not exist, the storage is considered as empty and returns
    /// '0'.
    pub fn length(&self, ks: &impl KeySpace) -> Result<u64, IndexableStorageError> {
        // Mirrors the `StorageV1` variant: the buffer is zero-initialised
        // and the read size deliberately unchecked, so a missing key is an
        // empty storage and a short value is zero-extended.
        let mut bytes = [0u8; std::mem::size_of::<u64>()];
        match ks.read(&self.length_key()?, 0, &mut bytes) {
            Some(_) => Ok(u64::from_le_bytes(bytes)),
            None => Ok(0),
        }
    }

    fn store_length(
        &self,
        ks: &mut impl KeySpace,
        length: u64,
    ) -> Result<(), IndexableStorageError> {
        ks.set(&self.length_key()?, length.to_le_bytes())
            .map_err(Into::into)
    }

    /// Returns the value at the given index. Fails if the index is greater
    /// or equal to the length.
    pub fn get_value(
        &self,
        ks: &impl KeySpace,
        index: u64,
    ) -> Result<Vec<u8>, IndexableStorageError> {
        let length = self.length(ks)?;
        if index >= length {
            return Err(IndexableStorageError::IndexOutOfBounds);
        };
        ks.get(&self.value_key(index)?)
            .ok_or(IndexableStorageError::Runtime(RuntimeError::PathNotFound))
    }

    /// Push a value at index `length`, and increments the length.
    pub fn push_value(
        &self,
        ks: &mut impl KeySpace,
        value: &[u8],
    ) -> Result<(), IndexableStorageError> {
        let new_index = self.length(ks)?;
        self.store_length(ks, new_index + 1)?;
        ks.set(&self.value_key(new_index)?, value)
            .map_err(Into::into)
    }

    /// Push multiple values in batch, reading and writing the length only
    /// once.
    pub fn push_values(
        &self,
        ks: &mut impl KeySpace,
        values: &[Vec<u8>],
    ) -> Result<(), IndexableStorageError> {
        if values.is_empty() {
            return Ok(());
        }
        let base_index = self.length(ks)?;
        for (i, value) in values.iter().enumerate() {
            ks.set(&self.value_key(base_index + i as u64)?, value)?;
        }
        self.store_length(ks, base_index + values.len() as u64)
    }

    pub fn clear(&self, ks: &mut impl KeySpace) -> Result<(), IndexableStorageError> {
        let length = self.length(ks)?;
        for index in 0..length {
            ks.delete(&self.value_key(index)?);
        }
        ks.delete(&self.length_key()?);
        Ok(())
    }
}

#[cfg(test)]
mod tests {
    use super::*;
    use tezos_evm_runtime::runtime::MockKernelHost;
    use tezos_smart_rollup_host::path::RefPath;
    use tezos_smart_rollup_keyspace::KeySpaceLoader;

    fn keyspace_storage() -> KeyspaceIndexableStorage {
        KeyspaceIndexableStorage::new(Key::from_bytes(b"/values").unwrap())
    }

    #[test]
    fn test_keyspace_empty() {
        let mut host = MockKernelHost::default();
        let ks = host.load_or_create("/indexed".parse().unwrap()).unwrap();
        assert_eq!(keyspace_storage().length(&ks).unwrap(), 0);
    }

    #[test]
    fn test_keyspace_push_get_and_bounds() {
        let mut host = MockKernelHost::default();
        let mut ks = host.load_or_create("/indexed".parse().unwrap()).unwrap();
        let storage = keyspace_storage();

        storage.push_value(&mut ks, b"value").unwrap();

        assert_eq!(storage.length(&ks).unwrap(), 1);
        assert_eq!(storage.get_value(&ks, 0).unwrap(), b"value".to_vec());
        assert_eq!(
            storage.get_value(&ks, 1),
            Err(IndexableStorageError::IndexOutOfBounds)
        );
    }

    #[test]
    fn test_keyspace_push_values_batch_and_clear() {
        let mut host = MockKernelHost::default();
        let mut ks = host.load_or_create("/indexed".parse().unwrap()).unwrap();
        let storage = keyspace_storage();

        storage.push_value(&mut ks, b"existing").unwrap();
        storage
            .push_values(&mut ks, &[b"new1".to_vec(), b"new2".to_vec()])
            .unwrap();

        assert_eq!(storage.length(&ks).unwrap(), 3);
        assert_eq!(storage.get_value(&ks, 0).unwrap(), b"existing".to_vec());
        assert_eq!(storage.get_value(&ks, 1).unwrap(), b"new1".to_vec());
        assert_eq!(storage.get_value(&ks, 2).unwrap(), b"new2".to_vec());

        storage.clear(&mut ks).unwrap();
        assert_eq!(storage.length(&ks).unwrap(), 0);
        assert_eq!(
            storage.get_value(&ks, 0),
            Err(IndexableStorageError::IndexOutOfBounds)
        );
    }

    // The layout the readers rely on: the counter at `<prefix>/length`,
    // little-endian, and the values at `<prefix>/<index>`, at the absolute
    // paths the keyspace name resolves to.
    #[test]
    fn test_keyspace_variant_lands_at_the_absolute_paths() {
        use tezos_smart_rollup_host::storage::StorageV1;

        let mut host = MockKernelHost::default();
        let storage = keyspace_storage();
        {
            let mut ks = host.load_or_create("/indexed".parse().unwrap()).unwrap();
            storage.push_value(&mut ks, b"first").unwrap();
            storage.push_values(&mut ks, &[b"second".to_vec()]).unwrap();
        }

        let read =
            |path: &[u8]| host.store_read_all(&RefPath::assert_from(path)).unwrap();
        assert_eq!(read(b"/indexed/values/length"), 2u64.to_le_bytes());
        assert_eq!(read(b"/indexed/values/0"), b"first");
        assert_eq!(read(b"/indexed/values/1"), b"second");
    }
}
