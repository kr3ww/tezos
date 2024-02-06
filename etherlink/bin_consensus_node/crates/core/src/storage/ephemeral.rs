// SPDX-FileCopyrightText: 2024 TriliTech <contact@trili.tech>
//
// SPDX-License-Identifier: MIT

//! Non-presistent in-memory storage backend.
//!
//! Uses `flashmap` crate to implement an eventually consistent hashmap
//! with multiple non-blocking readers and a single writer thread.
//!
//! Additionally enables multiple blocking writers allowing to use the
//! backend across multiple threads. But it's still very inefficient
//! and generally not recommended to have more than one writer thread.

use flashmap::{self, ReadGuard, ReadHandle, View, WriteHandle};
use std::sync::{Arc, Mutex};

use super::{Snapshot, StorageBackend, StorageError, WriteBatch};

#[derive(Debug, thiserror::Error)]
pub enum EphemeralStorageError {
    #[error("Failed to acquire write lock")]
    AcquireWriteLock,
}

impl From<EphemeralStorageError> for StorageError {
    fn from(value: EphemeralStorageError) -> Self {
        Self::Internal(Box::new(value))
    }
}

/// Composite key type (scope, raw scoped key)
type KeyT = (&'static str, Vec<u8>);

/// Values are raw bytes
type ValT = Vec<u8>;

#[derive(Clone)]
pub struct EphemeralStorage {
    rh: ReadHandle<KeyT, ValT>,
    wh: Arc<Mutex<WriteHandle<KeyT, ValT>>>,
}

impl Default for EphemeralStorage {
    fn default() -> Self {
        let (wh, rh) = flashmap::new();
        Self {
            rh,
            wh: Arc::new(Mutex::new(wh)),
        }
    }
}
pub struct EphemeralSnapshot<'a> {
    pub(super) rh: View<ReadGuard<'a, KeyT, ValT>>,
}

#[derive(Debug, Default)]
pub struct EphemeralWriteBatch {
    pub data: Vec<(KeyT, Option<ValT>)>,
}

impl StorageBackend for EphemeralStorage {
    type Snapshot<'a> = EphemeralSnapshot<'a>;
    type WriteBatch = EphemeralWriteBatch;

    fn snapshot<'b>(&'b self) -> Result<Self::Snapshot<'_>, StorageError> {
        Ok(EphemeralSnapshot {
            rh: self.rh.guard(),
        })
    }

    fn write(&mut self, batch: Self::WriteBatch) -> Result<(), StorageError> {
        let mut wh = self
            .wh
            .lock()
            .map_err(|_| EphemeralStorageError::AcquireWriteLock)?;

        let mut view = wh.guard();

        batch.data.into_iter().for_each(|(k, v)| {
            if let Some(v) = v {
                view.insert(k, v);
            } else {
                view.remove(k);
            }
        });

        view.publish();

        Ok(())
    }
}

impl std::fmt::Debug for EphemeralStorage {
    fn fmt(&self, f: &mut std::fmt::Formatter<'_>) -> std::fmt::Result {
        write!(f, "EphemeralStorage")
    }
}

impl<'a> Snapshot for EphemeralSnapshot<'a> {
    fn get(&self, scope: &'static str, key: &[u8]) -> Result<Option<Vec<u8>>, StorageError> {
        Ok(self.rh.get(&(scope, key.to_vec())).cloned())
    }
}

impl WriteBatch for EphemeralWriteBatch {
    fn insert(
        &mut self,
        scope: &'static str,
        key: &[u8],
        value: Vec<u8>,
    ) -> Result<(), StorageError> {
        self.data.push(((scope, key.to_vec()), Some(value)));
        Ok(())
    }

    fn remove(&mut self, scope: &'static str, key: &[u8]) -> Result<(), StorageError> {
        self.data.push(((scope, key.to_vec()), None));
        Ok(())
    }
}

#[cfg(test)]
mod tests {
    use std::sync::mpsc;

    use crate::storage::{Snapshot, StorageBackend, WriteBatch};

    use super::{EphemeralStorage, EphemeralWriteBatch};

    #[test]
    fn opened_snapshot_does_not_block_write() {
        let mut storage = EphemeralStorage::default();

        let batch = EphemeralWriteBatch::default();
        let _ = storage.snapshot().unwrap();
        storage.write(batch).unwrap();
    }

    #[test]
    fn opened_snapshot_is_consistent() {
        let mut es = EphemeralStorage::default();
        let es1 = es.clone();

        let (tx1, rx1) = mpsc::sync_channel(1);
        let (tx2, rx2) = mpsc::sync_channel(1);

        let reader = std::thread::spawn(move || {
            let s = es1.snapshot().unwrap();
            // Signal the writer than we have obtained a snapshot
            tx1.send(()).unwrap();
            assert_eq!(s.get("", &[0u8]).unwrap(), None);
            // Wait till the writer finish
            rx2.recv().unwrap();
            assert_eq!(s.get("", &[0u8]).unwrap(), None);
        });

        let writer = std::thread::spawn(move || {
            let mut b = EphemeralWriteBatch::default();
            b.insert("", &[0u8], vec![0u8]).unwrap();
            // Wait till the snapshot is done
            rx1.recv().unwrap();
            es.write(b).unwrap();
            // Notify the reader that the batch is written
            tx2.send(()).unwrap();
        });

        reader.join().unwrap();
        writer.join().unwrap();
    }

    #[test]
    fn multiple_non_blocking_readers() {
        let mut es = EphemeralStorage::default();
        let es1 = es.clone();
        let es2 = es.clone();

        let (tx, mut rx1) = tokio::sync::broadcast::channel(1);
        let mut rx2 = tx.subscribe();

        let reader1 = std::thread::spawn(move || {
            let s = es1.snapshot().unwrap();
            let _ = s.get("", &[0u8]);
            rx1.blocking_recv().unwrap();
        });

        let reader2 = std::thread::spawn(move || {
            let s = es2.snapshot().unwrap();
            let _ = s.get("", &[0u8]);
            rx2.blocking_recv().unwrap();
        });

        let writer = std::thread::spawn(move || {
            es.write(EphemeralWriteBatch::default()).unwrap();
            tx.send(()).unwrap();
        });

        writer.join().unwrap();
        reader1.join().unwrap();
        reader2.join().unwrap();
    }

    #[test]
    fn single_writer_is_always_up_to_date() {
        let mut es = EphemeralStorage::default();

        {
            let s = es.snapshot().unwrap();
            assert_eq!(s.get("", &[0u8]).unwrap(), None);
        }

        let mut b = EphemeralWriteBatch::default();
        b.insert("", &[0u8], vec![0u8]).unwrap();
        es.write(b).unwrap();

        {
            let s = es.snapshot().unwrap();
            assert_eq!(s.get("", &[0u8]).unwrap(), Some(vec![0u8]));
        }
    }
}
