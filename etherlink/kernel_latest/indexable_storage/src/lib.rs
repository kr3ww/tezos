// SPDX-FileCopyrightText: 2023 Nomadic Labs <contact@nomadic-labs.com>
// SPDX-FileCopyrightText: 2024 Functori <contact@functori.com>
//
// SPDX-License-Identifier: MIT

use num_bigint::{BigUint, TryFromBigIntError};
use rlp::DecoderError;
use tezos_evm_logging::log;
use tezos_evm_logging::Level::Error;
use tezos_smart_rollup_host::path::{concat, OwnedPath, PathError, RefPath};
use tezos_smart_rollup_host::runtime::RuntimeError;
use tezos_smart_rollup_host::storage::StorageV1;
use tezos_smart_rollup_keyspace::{Key, KeySpace};
use tezos_smart_rollup_storage::StorageError;
use tezos_storage::{error::Error as GenStorageError, read_u64_le, write_u64_le};
use thiserror::Error;

const LENGTH: RefPath = RefPath::assert_from(b"/length");

/// An indexable storage is a push-only mapping between increasing integers to
/// bytes. It can serve as a replacement for the combination of the host
/// functions `store_get_nth` and `store_list_size` that are unsafe.
pub struct IndexableStorage {
    /// An indexable storage is stored at a given path and consists of:
    /// - `/length`: the number of keys
    /// - `/<key>` where keys are from `0` to `length - 1`
    pub path: OwnedPath,
}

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
    #[error("KeySpace key error: {0}")]
    KeySpaceKey(String),
    #[error("KeySpace write error: {0}")]
    KeySpaceWrite(String),
}

impl From<GenStorageError> for IndexableStorageError {
    fn from(e: GenStorageError) -> Self {
        match e {
            GenStorageError::Path(e) => IndexableStorageError::Path(e),
            GenStorageError::Runtime(e) => IndexableStorageError::Runtime(e),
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
        }
    }
}

impl IndexableStorage {
    pub fn new(path: &RefPath<'_>) -> Result<Self, StorageError> {
        Ok(Self { path: path.into() })
    }

    pub fn new_owned_path(path: OwnedPath) -> Self {
        Self { path }
    }

    fn value_path(&self, index: u64) -> Result<OwnedPath, PathError> {
        let index_as_path: Vec<u8> = format!("/{index}").into();
        // The key being an integer value, it will always be valid as a path,
        // `assert_from` cannot fail.
        let index_subkey = RefPath::assert_from(&index_as_path);
        concat(&self.path, &index_subkey)
    }

    fn store_index(
        &self,
        host: &mut impl StorageV1,
        index: u64,
        value_repr: &[u8],
    ) -> Result<(), IndexableStorageError> {
        let key_path = self.value_path(index)?;
        host.store_write_all(&key_path, value_repr)
            .map_err(IndexableStorageError::from)
    }

    fn get_length_and_increment(
        &self,
        host: &mut impl StorageV1,
    ) -> Result<u64, IndexableStorageError> {
        let path = concat(&self.path, &LENGTH)?;
        let length = read_u64_le(host, &path).unwrap_or(0);
        write_u64_le(host, &path, length + 1)?;
        Ok(length)
    }

    #[allow(dead_code)]
    /// `length` returns the number of keys in the storage. If `/length` does
    /// not exists, the storage is considered as empty and returns '0'.
    pub fn length<Host>(&self, host: &Host) -> Result<u64, IndexableStorageError>
    where
        Host: StorageV1,
    {
        let path = concat(&self.path, &LENGTH)?;
        match read_u64_le(host, &path) {
            Ok(l) => Ok(l),
            Err(
                GenStorageError::Runtime(
                    RuntimeError::PathNotFound
                    | RuntimeError::HostErr(tezos_smart_rollup_host::Error::StoreNotAValue)
                    | RuntimeError::HostErr(
                        tezos_smart_rollup_host::Error::StoreInvalidAccess,
                    ),
                ),
                // An InvalidAccess implies that the path does not exist at all
                // in the storage: store_read fails because reading is out of
                // bounds since the value has never been allocated before
            ) => Ok(0_u64),
            Err(e) => {
                log!(Error, "Error in indexable storage: {}", e);
                Err(e.into())
            }
        }
    }

    #[allow(dead_code)]
    /// Same as `get_value`, but doesn't check for bounds.
    pub fn unsafe_get_value(
        &self,
        host: &impl StorageV1,
        index: u64,
    ) -> Result<Vec<u8>, StorageError> {
        let key_path = self.value_path(index)?;
        host.store_read_all(&key_path).map_err(StorageError::from)
    }

    /// Returns the value a the given index. Fails if the index is greater or
    /// equal to the length.
    pub fn get_value<Host>(
        &self,
        host: &Host,
        index: u64,
    ) -> Result<Vec<u8>, IndexableStorageError>
    where
        Host: StorageV1,
    {
        let length = self.length(host)?;
        if index >= length {
            return Err(IndexableStorageError::IndexOutOfBounds);
        };
        self.unsafe_get_value(host, index)
            .map_err(IndexableStorageError::from)
    }

    /// Push a value at index `length`, and increments the length.
    pub fn push_value(
        &self,
        host: &mut impl StorageV1,
        value: &[u8],
    ) -> Result<(), IndexableStorageError> {
        let new_index = self.get_length_and_increment(host)?;
        self.store_index(host, new_index, value)
    }

    /// Push multiple values in batch, reading and writing the length only once.
    /// This reduces storage operations from 3*N to N+2 compared to calling
    /// `push_value` N times.
    pub fn push_values(
        &self,
        host: &mut impl StorageV1,
        values: &[Vec<u8>],
    ) -> Result<(), IndexableStorageError> {
        if values.is_empty() {
            return Ok(());
        }
        let length_path = concat(&self.path, &LENGTH)?;
        let base_index = read_u64_le(host, &length_path).unwrap_or(0);
        for (i, value) in values.iter().enumerate() {
            self.store_index(host, base_index + i as u64, value)?;
        }
        write_u64_le(host, &length_path, base_index + values.len() as u64)?;
        Ok(())
    }

    pub fn clear<Host>(&self, host: &mut Host) -> Result<(), IndexableStorageError>
    where
        Host: StorageV1,
    {
        let length = self.length(host)?;
        for index in 0..length {
            let key_path = self.value_path(index)?;
            host.store_delete(&key_path)?;
        }
        let length_path = concat(&self.path, &LENGTH)?;
        match host.store_delete(&length_path) {
            Ok(()) => Ok(()),
            Err(RuntimeError::PathNotFound) if length == 0 => Ok(()),
            Err(err) => Err(IndexableStorageError::Runtime(err)),
        }
    }
}

/// KeySpace-native counterpart of [`IndexableStorage`]: a push-only mapping
/// from increasing `u64` indices to byte values, addressed by a
/// keyspace-relative `prefix`. Used by consumers that have moved onto the
/// [`KeySpace`] API; the `StorageV1` [`IndexableStorage`] above is kept for
/// consumers still addressing storage by absolute `RefPath`.
///
/// Under `prefix` (e.g. `/rollup_events`, relative to the keyspace) it stores,
/// exactly like [`IndexableStorage`]:
/// - `{prefix}/length`: the `u64`-le count of values;
/// - `{prefix}/<index>`: the value at each index in `0..length`.
///
/// It relies only on `get` / `set` / `delete` — no subkey enumeration — so the
/// `KeySpace` trait (which has no listing primitive) expresses it fully.
pub struct KeyspaceIndexableStorage {
    /// Keyspace-relative prefix with a leading `/` and no trailing `/`.
    prefix: String,
}

impl KeyspaceIndexableStorage {
    /// `prefix` must be a keyspace-relative path with a leading `/` and no
    /// trailing `/` (e.g. `/rollup_events`).
    pub fn new(prefix: &str) -> Self {
        Self {
            prefix: prefix.to_owned(),
        }
    }

    fn key_err(e: impl core::fmt::Debug) -> IndexableStorageError {
        IndexableStorageError::KeySpaceKey(format!("{e:?}"))
    }

    fn write_err(e: impl core::fmt::Debug) -> IndexableStorageError {
        IndexableStorageError::KeySpaceWrite(format!("{e:?}"))
    }

    /// `{prefix}/length`.
    fn length_key_bytes(&self) -> Vec<u8> {
        format!("{}/length", self.prefix).into_bytes()
    }

    /// `{prefix}/<index>`.
    fn value_key_bytes(&self, index: u64) -> Vec<u8> {
        format!("{}/{index}", self.prefix).into_bytes()
    }

    fn read_u64(bytes: Vec<u8>) -> Result<u64, IndexableStorageError> {
        let arr: [u8; 8] = bytes.as_slice().try_into().map_err(|_| {
            IndexableStorageError::InvalidLoadValue {
                expected: 8,
                actual: bytes.len(),
            }
        })?;
        Ok(u64::from_le_bytes(arr))
    }

    /// Number of values; a missing `/length` key means an empty storage (`0`).
    pub fn length(&self, base: &impl KeySpace) -> Result<u64, IndexableStorageError> {
        let buf = self.length_key_bytes();
        let key = Key::from_bytes(&buf).map_err(Self::key_err)?;
        match base.get(key) {
            None => Ok(0),
            Some(bytes) => Self::read_u64(bytes),
        }
    }

    /// Returns the value at `index`, failing if `index >= length`.
    pub fn get_value(
        &self,
        base: &impl KeySpace,
        index: u64,
    ) -> Result<Vec<u8>, IndexableStorageError> {
        if index >= self.length(base)? {
            return Err(IndexableStorageError::IndexOutOfBounds);
        }
        let buf = self.value_key_bytes(index);
        let key = Key::from_bytes(&buf).map_err(Self::key_err)?;
        base.get(key).ok_or(IndexableStorageError::IndexOutOfBounds)
    }

    fn set_length(
        &self,
        base: &mut impl KeySpace,
        length: u64,
    ) -> Result<(), IndexableStorageError> {
        let buf = self.length_key_bytes();
        let key = Key::from_bytes(&buf).map_err(Self::key_err)?;
        base.set(key, length.to_le_bytes()).map_err(Self::write_err)
    }

    fn set_value(
        &self,
        base: &mut impl KeySpace,
        index: u64,
        value: &[u8],
    ) -> Result<(), IndexableStorageError> {
        let buf = self.value_key_bytes(index);
        let key = Key::from_bytes(&buf).map_err(Self::key_err)?;
        base.set(key, value).map_err(Self::write_err)
    }

    /// Push a value at index `length`, then increment the length.
    pub fn push_value(
        &self,
        base: &mut impl KeySpace,
        value: &[u8],
    ) -> Result<(), IndexableStorageError> {
        let index = self.length(base)?;
        self.set_value(base, index, value)?;
        self.set_length(base, index + 1)
    }

    /// Push multiple values in batch, reading and writing the length only once.
    pub fn push_values(
        &self,
        base: &mut impl KeySpace,
        values: &[Vec<u8>],
    ) -> Result<(), IndexableStorageError> {
        if values.is_empty() {
            return Ok(());
        }
        let base_index = self.length(base)?;
        for (i, value) in values.iter().enumerate() {
            self.set_value(base, base_index + i as u64, value)?;
        }
        self.set_length(base, base_index + values.len() as u64)
    }

    /// Remove every value and the length counter.
    pub fn clear(&self, base: &mut impl KeySpace) -> Result<(), IndexableStorageError> {
        let length = self.length(base)?;
        for index in 0..length {
            let buf = self.value_key_bytes(index);
            let key = Key::from_bytes(&buf).map_err(Self::key_err)?;
            base.delete(key);
        }
        let buf = self.length_key_bytes();
        let key = Key::from_bytes(&buf).map_err(Self::key_err)?;
        base.delete(key);
        Ok(())
    }
}

#[cfg(test)]
mod tests {
    use super::*;
    use tezos_evm_runtime::runtime::MockKernelHost;
    use tezos_smart_rollup_host::path::RefPath;
    use tezos_smart_rollup_keyspace::KeySpaceLoader;

    #[test]
    fn test_indexable_empty() {
        let host = MockKernelHost::default();
        let values = RefPath::assert_from(b"/values");
        let storage = IndexableStorage::new(&values).expect("Path to index is invalid");

        assert_eq!(storage.length(&host), Ok(0));
    }

    #[test]
    fn test_indexing_new_value() {
        let mut host = MockKernelHost::default();
        let values = RefPath::assert_from(b"/values");
        let storage = IndexableStorage::new(&values).expect("Path to index is invalid");

        let value = b"value";

        storage
            .push_value(&mut host, value)
            .expect("Value could not be indexed");

        assert_eq!(storage.length(&host), Ok(1));

        assert_eq!(storage.get_value(&host, 0), Ok(value.to_vec()))
    }

    #[test]
    fn test_get_out_of_bounds() {
        let mut host = MockKernelHost::default();
        let values = RefPath::assert_from(b"/values");
        let storage = IndexableStorage::new(&values).expect("Path to index is invalid");

        let value = b"value";

        storage
            .push_value(&mut host, value)
            .expect("Value could not be indexed");

        assert_eq!(storage.length(&host), Ok(1));

        assert_eq!(
            storage.get_value(&host, 1),
            Err(IndexableStorageError::IndexOutOfBounds)
        )
    }

    #[test]
    fn test_push_values_batch() {
        let mut host = MockKernelHost::default();
        let values = RefPath::assert_from(b"/values");
        let storage = IndexableStorage::new(&values).expect("Path to index is invalid");

        let batch = vec![b"first".to_vec(), b"second".to_vec(), b"third".to_vec()];
        storage
            .push_values(&mut host, &batch)
            .expect("Batch push failed");

        assert_eq!(storage.length(&host), Ok(3));
        assert_eq!(storage.get_value(&host, 0), Ok(b"first".to_vec()));
        assert_eq!(storage.get_value(&host, 1), Ok(b"second".to_vec()));
        assert_eq!(storage.get_value(&host, 2), Ok(b"third".to_vec()));
    }

    #[test]
    fn test_push_values_appends_to_existing() {
        let mut host = MockKernelHost::default();
        let values = RefPath::assert_from(b"/values");
        let storage = IndexableStorage::new(&values).expect("Path to index is invalid");

        storage
            .push_value(&mut host, b"existing")
            .expect("Push failed");

        let batch = vec![b"new1".to_vec(), b"new2".to_vec()];
        storage
            .push_values(&mut host, &batch)
            .expect("Batch push failed");

        assert_eq!(storage.length(&host), Ok(3));
        assert_eq!(storage.get_value(&host, 0), Ok(b"existing".to_vec()));
        assert_eq!(storage.get_value(&host, 1), Ok(b"new1".to_vec()));
        assert_eq!(storage.get_value(&host, 2), Ok(b"new2".to_vec()));
    }

    #[test]
    fn test_push_values_empty_is_noop() {
        let mut host = MockKernelHost::default();
        let values = RefPath::assert_from(b"/values");
        let storage = IndexableStorage::new(&values).expect("Path to index is invalid");

        storage
            .push_values(&mut host, &[])
            .expect("Empty batch push failed");

        assert_eq!(storage.length(&host), Ok(0));
    }

    // --- KeyspaceIndexableStorage (KeySpace-native variant) ---

    fn base(host: &mut MockKernelHost) -> impl KeySpace + use<'_> {
        host.load_or_create("/base".parse().unwrap()).unwrap()
    }

    #[test]
    fn ks_indexable_empty() {
        let mut host = MockKernelHost::default();
        let base = base(&mut host);
        let storage = KeyspaceIndexableStorage::new("/values");
        assert_eq!(storage.length(&base), Ok(0));
    }

    #[test]
    fn ks_indexing_new_value() {
        let mut host = MockKernelHost::default();
        let mut base = base(&mut host);
        let storage = KeyspaceIndexableStorage::new("/values");

        storage
            .push_value(&mut base, b"value")
            .expect("Value could not be indexed");

        assert_eq!(storage.length(&base), Ok(1));
        assert_eq!(storage.get_value(&base, 0), Ok(b"value".to_vec()));
    }

    #[test]
    fn ks_get_out_of_bounds() {
        let mut host = MockKernelHost::default();
        let mut base = base(&mut host);
        let storage = KeyspaceIndexableStorage::new("/values");

        storage.push_value(&mut base, b"value").unwrap();

        assert_eq!(
            storage.get_value(&base, 1),
            Err(IndexableStorageError::IndexOutOfBounds)
        );
    }

    #[test]
    fn ks_push_values_batch_and_append() {
        let mut host = MockKernelHost::default();
        let mut base = base(&mut host);
        let storage = KeyspaceIndexableStorage::new("/values");

        storage.push_value(&mut base, b"existing").unwrap();
        storage
            .push_values(&mut base, &[b"new1".to_vec(), b"new2".to_vec()])
            .expect("Batch push failed");

        assert_eq!(storage.length(&base), Ok(3));
        assert_eq!(storage.get_value(&base, 0), Ok(b"existing".to_vec()));
        assert_eq!(storage.get_value(&base, 1), Ok(b"new1".to_vec()));
        assert_eq!(storage.get_value(&base, 2), Ok(b"new2".to_vec()));
    }

    #[test]
    fn ks_push_values_empty_is_noop() {
        let mut host = MockKernelHost::default();
        let mut base = base(&mut host);
        let storage = KeyspaceIndexableStorage::new("/values");

        storage.push_values(&mut base, &[]).unwrap();
        assert_eq!(storage.length(&base), Ok(0));
    }

    #[test]
    fn ks_clear() {
        let mut host = MockKernelHost::default();
        let mut base = base(&mut host);
        let storage = KeyspaceIndexableStorage::new("/values");

        storage
            .push_values(&mut base, &[b"a".to_vec(), b"b".to_vec()])
            .unwrap();
        assert_eq!(storage.length(&base), Ok(2));

        storage.clear(&mut base).expect("clear failed");
        assert_eq!(storage.length(&base), Ok(0));
        assert_eq!(
            storage.get_value(&base, 0),
            Err(IndexableStorageError::IndexOutOfBounds)
        );
    }

    #[test]
    fn ks_matches_storagev1_layout() {
        // The KeySpace variant must read what the StorageV1 variant wrote at
        // the same resolved durable path (`/base/values/...`), proving the two
        // are byte-compatible during the migration.
        let mut host = MockKernelHost::default();
        let abs = RefPath::assert_from(b"/base/values");
        let v1 = IndexableStorage::new(&abs).unwrap();
        v1.push_value(&mut host, b"written-by-v1").unwrap();

        let base = base(&mut host);
        let ks = KeyspaceIndexableStorage::new("/values");
        assert_eq!(ks.length(&base), Ok(1));
        assert_eq!(ks.get_value(&base, 0), Ok(b"written-by-v1".to_vec()));
    }
}
