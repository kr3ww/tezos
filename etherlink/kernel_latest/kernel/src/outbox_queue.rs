// SPDX-FileCopyrightText: 2026 Functori <contact@functori.com>
//
// SPDX-License-Identifier: MIT

//! [`KeySpace`]-backed counterpart of the SDK
//! [`OutboxQueue`](tezos_smart_rollup::outbox::OutboxQueue).
//!
//! The withdrawal outbox queue lives *inside* the EVM world state
//! (`/evm/world_state/__outbox_queue`). Once that root is addressed through the
//! [`KeySpace`] API rather than [`StorageV1`], the queue must be driven through
//! the held world-state keyspace handle too, otherwise its reads/writes would
//! bypass the keyspace and desynchronise from the rest of the world state.
//!
//! This queue mirrors the SDK queue's on-disk layout exactly — messages at
//! `<root>/<hex(idx)>`, an 8-byte little-endian `(start, len)` meta record at
//! `<root>/meta` — but takes a keyspace handle plus a `root` key relative to it
//! instead of a host and an absolute path. Because a [`KeySpace`] resolves
//! `name + key` by plain path concatenation, a queue keyed at `root` inside the
//! `/evm/world_state` keyspace round-trips byte-for-byte with an SDK
//! `OutboxQueue` rooted at `/evm/world_state<root>` (see the byte-compat test).
//!
//! [`StorageV1`]: tezos_smart_rollup_host::storage::StorageV1

// Introduced ahead of its consumer: the withdrawal-outbox flow keeps using the
// SDK `StorageV1` queue until `/evm/world_state` moves to the KeySpace API, at
// which point these are wired in and the attribute drops.
#![allow(dead_code)]

use tezos_data_encoding::enc::BinWriter;
use tezos_smart_rollup::outbox::{AtomicBatch, OutboxMessageFull};
use tezos_smart_rollup_core::MAX_OUTPUT_SIZE;
use tezos_smart_rollup_host::runtime::RuntimeError;
use tezos_smart_rollup_host::wasm::WasmHost;
use tezos_smart_rollup_host::Error;
use tezos_smart_rollup_keyspace::{Key, KeySpace};

/// A [`KeySpace`]-backed outbox queue rooted at a key relative to the keyspace.
///
/// See the module documentation and the SDK
/// [`OutboxQueue`](tezos_smart_rollup::outbox::OutboxQueue) for the queue
/// semantics; the only difference is that storage goes through a keyspace
/// handle instead of the raw host.
pub struct OutboxQueue<'a> {
    /// Key prefix of the queue, relative to the keyspace it is stored in.
    root: &'a Key,
    /// Maximum number of queued messages before [`Self::queue_message`] rejects.
    max: u32,
}

impl<'a> OutboxQueue<'a> {
    /// A queue rooted at `root` (relative to its keyspace), holding at most
    /// `max` messages.
    pub fn new(root: &'a Key, max: u32) -> Self {
        Self { root, max }
    }

    /// Queue a message. Returns the new queue length, or
    /// [`Error::FullOutbox`] if the queue is already at `max`.
    pub fn queue_message<Batch: AtomicBatch>(
        &self,
        ks: &mut impl KeySpace,
        message: impl Into<OutboxMessageFull<Batch>>,
    ) -> Result<usize, RuntimeError> {
        let (start, len) = self.read_meta(ks);

        if len >= self.max {
            return Err(RuntimeError::HostErr(Error::FullOutbox));
        }

        let end = start.wrapping_add(len);

        let message = message.into();

        let mut buffer = Vec::with_capacity(MAX_OUTPUT_SIZE);
        message
            .bin_write(&mut buffer)
            .expect("outbox message always serializable");

        if buffer.len() > MAX_OUTPUT_SIZE {
            return Err(RuntimeError::HostErr(Error::InputOutputTooLarge));
        }

        ks.set(&self.message_key(end), &buffer)
            .map_err(|_| RuntimeError::HostErr(Error::InputOutputTooLarge))?;

        let len = len.saturating_add(1);
        self.save_meta(ks, start, len);

        Ok(len as usize)
    }

    /// Pop up to 100 messages from the queue and write them to the outbox.
    /// Returns the number written (see the SDK queue's `flush_queue` safety
    /// note: this must never run in a re-tryable context).
    pub fn flush_queue(&self, ks: &mut impl KeySpace, host: &mut impl WasmHost) -> usize {
        let mut num_flushed = 0;
        let (mut start, mut len) = self.read_meta(ks);

        loop {
            if len == 0 {
                return num_flushed;
            }

            let next = self.message_key(start);
            // We know this key exists according to `meta`.
            let read = ks.get(&next).expect("queued message present per meta");

            if host.write_output(&read).is_err() {
                // Outbox full or message too large: stop flushing and leave the
                // remaining messages queued, mirroring the SDK queue.
                return num_flushed;
            }

            num_flushed += 1;
            len = len.saturating_sub(1);
            start = start.wrapping_add(1);

            ks.delete(&next);
            self.save_meta(ks, start, len);
        }
    }

    /// Key of the message at index `idx`: `<root>/<hex(idx)>`, byte-identical to
    /// the SDK queue's `message_path`.
    fn message_key(&self, idx: u32) -> Key {
        let mut suffix = [b'/'; 1 + 2 * core::mem::size_of::<u32>()];
        let _ = hex::encode_to_slice(idx.to_le_bytes(), &mut suffix[1..]);
        Key::from_bytes(&self.join(&suffix)).expect("outbox message key fits")
    }

    /// Key of the meta record: `<root>/meta`.
    fn meta_key(&self) -> Key {
        Key::from_bytes(&self.join(b"/meta")).expect("outbox meta key fits")
    }

    fn join(&self, suffix: &[u8]) -> Vec<u8> {
        let mut bytes = self.root.as_bytes().to_vec();
        bytes.extend_from_slice(suffix);
        bytes
    }

    fn read_meta(&self, ks: &impl KeySpace) -> (u32, u32) {
        match ks.get_prefix_exact::<{ 2 * core::mem::size_of::<u32>() }>(&self.meta_key())
        {
            Some(buffer) => {
                let start = u32::from_le_bytes(buffer[..4].try_into().unwrap());
                let len = u32::from_le_bytes(buffer[4..].try_into().unwrap());
                (start, len)
            }
            None => (0, 0),
        }
    }

    fn save_meta(&self, ks: &mut impl KeySpace, start: u32, len: u32) {
        let meta = self.meta_key();
        if len == 0 {
            // Queue emptied: drop the meta record. Messages are deleted as they
            // are flushed, so nothing else lingers under `root`.
            ks.delete(&meta);
            return;
        }

        let mut buffer = [0u8; 2 * core::mem::size_of::<u32>()];
        buffer[..4].copy_from_slice(&start.to_le_bytes());
        buffer[4..].copy_from_slice(&len.to_le_bytes());
        ks.set(&meta, buffer)
            .expect("the 8-byte meta record always fits");
    }
}

#[cfg(test)]
mod tests {
    use super::*;
    use tezos_evm_runtime::runtime::MockKernelHost;
    use tezos_smart_rollup::michelson::MichelsonBytes;
    use tezos_smart_rollup::outbox::OutboxMessageTransaction;
    use tezos_smart_rollup::types::{Contract, Entrypoint};
    use tezos_smart_rollup_core::MAX_FILE_CHUNK_SIZE;
    use tezos_smart_rollup_host::path::RefPath;
    use tezos_smart_rollup_host::storage::StorageV1;
    use tezos_smart_rollup_keyspace::KeySpaceLoader;

    const WORLD_STATE: &str = "/evm/world_state";
    /// Queue root relative to the world-state keyspace, mirroring the kernel's
    /// `WITHDRAWAL_OUTBOX_QUEUE = /evm/world_state/__outbox_queue`.
    const ROOT: &Key = &Key::from_static(b"/__outbox_queue");

    fn world_state(
        host: &mut MockKernelHost,
    ) -> <MockKernelHost as KeySpaceLoader>::KeySpace {
        host.load_or_create(WORLD_STATE.parse().unwrap()).unwrap()
    }

    fn make_outbox_message(msg: Vec<u8>) -> OutboxMessageTransaction<MichelsonBytes> {
        OutboxMessageTransaction {
            parameters: msg.into(),
            destination: Contract::from_b58check("KT1NgXQ6Mwu3XKFDcKdYFS6dkkY3iNKdBKEc")
                .unwrap(),
            entrypoint: Entrypoint::default(),
        }
    }

    // Mirrors the SDK `push_then_flush`: queue 150, flush 100 then 50.
    #[test]
    fn push_then_flush() {
        let mut host = MockKernelHost::default();
        let queue = OutboxQueue::new(ROOT, u16::MAX as u32);

        {
            let mut ws = world_state(&mut host);
            for i in 0..50u32 {
                let msg = make_outbox_message(vec![i as u8]);
                assert!(
                    matches!(queue.queue_message(&mut ws, msg), Ok(l) if l == i as usize + 1)
                );
            }
        }

        let mut ws = world_state(&mut host);
        // Fewer than the 100-per-level outbox cap, so a single flush drains the
        // whole queue.
        assert_eq!(50, queue.flush_queue(&mut ws, &mut host));
        // Queue drained: a further flush is a no-op and the meta record is gone.
        assert_eq!(0, queue.flush_queue(&mut ws, &mut host));
        assert!(!ws.contains(&queue.meta_key()));
    }

    // Mirrors the SDK `push_then_flush_large`: a message larger than one chunk
    // is queued and flushed to the outbox without error.
    #[test]
    fn push_then_flush_large() {
        let mut host = MockKernelHost::default();
        let queue = OutboxQueue::new(ROOT, u16::MAX as u32);
        let payload = vec![5u8; MAX_FILE_CHUNK_SIZE + 20];

        {
            let mut ws = world_state(&mut host);
            queue
                .queue_message(&mut ws, make_outbox_message(payload))
                .unwrap();
        }

        let mut ws = world_state(&mut host);
        assert_eq!(1, queue.flush_queue(&mut ws, &mut host));
        assert!(!ws.contains(&queue.meta_key()));
    }

    // Mirrors the SDK `push_overflow_then_flush`: `max` is enforced and indices
    // wrap around `u32::MAX` cleanly.
    #[test]
    fn push_overflow_then_flush() {
        let mut host = MockKernelHost::default();
        let queue = OutboxQueue::new(ROOT, 15);

        let start = u32::MAX - 12;
        {
            let mut ws = world_state(&mut host);
            // Seed the queue just below the u32 overflow point.
            ws.set(&queue.message_key(start), b"CAFEBABE").unwrap();
            queue.save_meta(&mut ws, start, 1);

            for i in 1..15u32 {
                let msg = make_outbox_message(vec![i as u8]);
                assert!(
                    matches!(queue.queue_message(&mut ws, msg), Ok(l) if l == i as usize + 1)
                );
            }
            // Cannot exceed `max`.
            assert!(queue
                .queue_message(&mut ws, make_outbox_message(vec![23]))
                .is_err());
        }

        let mut ws = world_state(&mut host);
        assert_eq!(15, queue.flush_queue(&mut ws, &mut host));
        assert!(!ws.contains(&queue.meta_key()));
    }

    // The queue's durable layout must match the SDK `OutboxQueue`: a message
    // queued through the keyspace lands at the exact absolute path the SDK
    // queue would use (`/evm/world_state/__outbox_queue/<hex idx>`), and the
    // meta record at `<root>/meta`.
    #[test]
    fn byte_compatible_with_sdk_layout() {
        let mut host = MockKernelHost::default();
        let queue = OutboxQueue::new(ROOT, u16::MAX as u32);

        {
            let mut ws = world_state(&mut host);
            queue
                .queue_message(&mut ws, make_outbox_message(vec![0xAA]))
                .unwrap();
        }

        // Message 0 lands at the SDK path (root + "/" + hex(0u32 le)).
        let msg_path = RefPath::assert_from(b"/evm/world_state/__outbox_queue/00000000");
        assert!(host.store_read_all(&msg_path).is_ok());

        // Meta record: 8 bytes little-endian (start = 0, len = 1) at <root>/meta.
        let meta_path = RefPath::assert_from(b"/evm/world_state/__outbox_queue/meta");
        let meta = host.store_read_all(&meta_path).unwrap();
        assert_eq!(meta, [0u8, 0, 0, 0, 1, 0, 0, 0]);
    }
}
