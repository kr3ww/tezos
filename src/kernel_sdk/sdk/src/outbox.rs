// SPDX-FileCopyrightText: 2024 TriliTech <contact@trili.tech>
//
// SPDX-License-Identifier: MIT

//! The *outbox* allows kernels to send messages from their rollup (Layer 2) to the Tezos layer 1.
//!
//! Messages are contract calls, and may contain *tickets*. For every Tezos level, the kernel may
//! produce _up to 100_ outbox messages.
//!
//! The most common use of outbox messages is to implement a _withdrawal-like_ flow. Typically,
//! a user may deposit funds or assets into a rollup by sending tickets from layer 1, to the rollup
//! using an [inbox message]. Outbox messages are the corollary, allowing tickets to be sent
//! from a user's layer 2 account, back to their layer 1 account.
//!
//! # The outbox queue
//!
//! Due to the limit of 100 outbox messages per level, there may be times when higher demand for
//! withdrawals causes bottlenecks. To avoid degraded user-experience, the SDK provides a mechanism
//! for managing temporary spikes in withdrawals (or other messages): the [outbox queue].
//!
//! The outbox queue allows for a larger number of messages to be 'queued' for sending to the outbox,
//! and the ability to flush the queue. It stores its messages through the [`KeySpace`] API; the
//! [default] instance lives in the keyspace named [`OUTBOX_KEYSPACE_NAME`].
//!
//! ## Example usage
//!
//! Say we wanted to send a message to the outbox, for every inbox message received. There may be more
//! than 100 inbox messages, so we need to use the outbox queue.
//!
//! We'll send this message to the contract *KT1NgXQ6Mwu3XKFDcKdYFS6dkkY3iNKdBKEc* on layer 1.
//!
//! *NB* the outbox queue does not allow an infinite number of messages to be queued, but rather a much
//! higher 'maximum'. Unlike below, you should still be cautious about allowing an unbounded number of
//! messages to be pushed to the queue.
//!
//! ```rust
//! use tezos_protocol::contract::Contract;
//! use tezos_smart_rollup::prelude::*;
//! use tezos_smart_rollup::host::WasmHost;
//! use tezos_smart_rollup::outbox::*;
//! use tezos_smart_rollup::inbox::InboxMessage;
//! use tezos_smart_rollup::michelson::MichelsonString;
//! use tezos_smart_rollup::types::Entrypoint;
//! use tezos_smart_rollup_keyspace::KeySpace;
//!
//! fn kernel_run<Host>(host: &mut Host, outbox: &mut impl KeySpace)
//! where
//!     Host: WasmHost
//! {
//!   while let Ok(Some(message)) = host.read_input() {
//!     debug_msg!("found {message:?}");
//!     let message = make_outbox_message(message.level, message.id);
//!
//!     OUTBOX_QUEUE.queue_message(outbox, message).expect("able to queue message");
//!   }
//!
//!   let num_flushed = OUTBOX_QUEUE.flush_queue(host, outbox);
//!   debug_msg!("wrote {num_flushed} messages to the outbox");
//! }
//!
//! fn make_outbox_message(level: u32, index: u32) -> OutboxMessageTransaction<MichelsonString> {
//!    let message = format!("message at level {level} and index {index}");
//!    OutboxMessageTransaction {
//!      parameters: message.into(),
//!      destination: Contract::from_b58check("KT1NgXQ6Mwu3XKFDcKdYFS6dkkY3iNKdBKEc").unwrap(),
//!      entrypoint: Entrypoint::default()
//!    }
//! }
//!
//! # use tezos_smart_rollup::testing::prelude::*;
//! # use tezos_smart_rollup_keyspace::irmin_ds::IrminKeySpaceRegistry;
//! # let mut host = MockHost::default();
//! # let mut registry = IrminKeySpaceRegistry::new();
//! # // SAFETY: this registry is the only one minting key spaces over `host`.
//! # let mut outbox = unsafe { registry.load_or_create(&mut host, OUTBOX_KEYSPACE_NAME) }.unwrap();
//! # for i in 0..3 {
//! #   OUTBOX_QUEUE.queue_message(&mut outbox, make_outbox_message(0, i)).unwrap();
//! # }
//! # assert_eq!(3, OUTBOX_QUEUE.flush_queue(&mut host, &mut outbox));
//! ```
//!
//! [inbox message]: crate::inbox
//! [outbox queue]: OutboxQueue
//! [default]: OUTBOX_QUEUE

use tezos_data_encoding::enc::BinWriter;
use tezos_smart_rollup_core::MAX_OUTPUT_SIZE;
#[doc(inline)]
pub use tezos_smart_rollup_encoding::outbox::*;
use tezos_smart_rollup_host::wasm::WasmHost;
use tezos_smart_rollup_keyspace::{Key, KeyError, KeySpace, KeySpaceWriteError, Name};

use alloc::vec::Vec;

/// Name of the keyspace holding the default outbox queue, for
/// [`OUTBOX_QUEUE`].
pub const OUTBOX_KEYSPACE_NAME: Name = Name::from_static("/__sdk");

/// The default outbox queue.
///
/// Unless you have good reason to, you should probably use this instance,
/// over a keyspace loaded at [`OUTBOX_KEYSPACE_NAME`].
///
/// It is configured with a maximum queue size of 65536. If you flush the queue every
/// tezos level, it will take roughly 2h45mins for a message to make its way through
/// the queue, and be written to the outbox.
pub const OUTBOX_QUEUE: OutboxQueue = OutboxQueue {
    prefix: Key::from_static(b"/outbox"),
    meta: Key::from_static(b"/outbox/meta"),
    max: u16::MAX as u32,
};

/// A message [`OutboxQueue::queue_message`] could not accept.
#[derive(Debug, PartialEq, Eq)]
pub enum OutboxQueueError {
    /// The queue already holds its configured maximum of messages.
    Full,
    /// The serialized message exceeds `MAX_OUTPUT_SIZE`.
    MessageTooLarge,
    /// The entry could not be written.
    Write(KeySpaceWriteError),
}

impl core::fmt::Display for OutboxQueueError {
    fn fmt(&self, f: &mut core::fmt::Formatter<'_>) -> core::fmt::Result {
        match self {
            Self::Full => write!(f, "the outbox queue is full"),
            Self::MessageTooLarge => {
                write!(f, "the serialized message exceeds the outbox capacity")
            }
            Self::Write(err) => write!(f, "cannot write the queue entry: {err}"),
        }
    }
}

impl core::error::Error for OutboxQueueError {}

impl From<KeySpaceWriteError> for OutboxQueueError {
    fn from(err: KeySpaceWriteError) -> Self {
        Self::Write(err)
    }
}

/// An outbox queue, allowing for messages to be queued and flushed separately.
///
/// The queue stores its messages through the [`KeySpace`] API, at entries
/// named `{prefix}/{hex of the little-endian ring index}` with the
/// `start`/`length` pair at `{prefix}/meta`.
///
/// See [`OUTBOX_QUEUE`] for more information.
#[derive(Debug)]
pub struct OutboxQueue {
    prefix: Key,
    meta: Key,
    max: u32,
}

impl OutboxQueue {
    /// Setup the outbox queue to operate over non-default parameters.
    ///
    /// `prefix` is the queue's subtree relative to the keyspace, `max` the
    /// queue length at which [`Self::queue_message`] refuses new messages.
    /// Fails when `prefix` leaves no room for an entry's key.
    pub fn new(prefix: Key, max: u32) -> Result<Self, KeyError> {
        // An entry suffix is 9 bytes ("/" plus 8 hex characters), longer
        // than "/meta": one probe validates both.
        prefix.concat("/00000000")?;
        let meta = prefix.concat("/meta")?;
        Ok(Self { prefix, meta, max })
    }

    /// Queues a message into the outbox queue.
    ///
    /// See [`Self::flush_queue`] to actually produce the messages in the
    /// outbox. Returns the current length of the queue.
    pub fn queue_message<Batch: AtomicBatch>(
        &self,
        outbox: &mut impl KeySpace,
        message: impl Into<OutboxMessageFull<Batch>>,
    ) -> Result<usize, OutboxQueueError> {
        let (start, len) = self.read_meta(outbox);

        if len >= self.max {
            return Err(OutboxQueueError::Full);
        }

        let end = start.wrapping_add(len);

        let message = message.into();

        let mut buffer = Vec::with_capacity(MAX_OUTPUT_SIZE);
        message
            .bin_write(&mut buffer)
            .expect("outbox message always serializable");

        if buffer.len() > MAX_OUTPUT_SIZE {
            return Err(OutboxQueueError::MessageTooLarge);
        }

        outbox.set(&self.message_key(end), buffer)?;

        let len = len.saturating_add(1);
        self.save_meta(outbox, start, len);

        Ok(len as usize)
    }

    /// Flush queue pops up to 100 messages from the queue, and writes them to the outbox proper.
    ///
    /// Returns the number of messages written. This may be less than 100, if messages have been
    /// written to the outbox at the current level before calling `flush_queue`.
    ///
    /// # SAFETY
    ///
    /// This function *must never* be called from a re-tryable context. If it is possible to trigger
    /// `flush_queue` twice, on the same *durable storage state*, then a single message could be
    /// executed twice - leading to double spending of an L2 account's funds on L1 - this would result
    /// later in some accounts being unable to execute otherwise valid withdrawals on L1.
    pub fn flush_queue(
        &self,
        host: &mut impl WasmHost,
        outbox: &mut impl KeySpace,
    ) -> usize {
        let mut num_flushed = 0;
        let (mut start, mut len) = self.read_meta(outbox);

        loop {
            if len == 0 {
                return num_flushed;
            }

            let key = self.message_key(start);
            // We know this key exists according to `meta`.
            let read = outbox.get(&key).expect("the queue meta counts this entry");

            if host.write_output(&read).is_err() {
                // Either:
                // - outbox is full (stop flushing)
                // - outbox message too large
                // We return at that point too. This condition is checked by 'queue_message'
                // and if it fails here, then a user's withdrawal could have been 'accepted'
                // but breaks here. We choose to block the outbox at this point, and require
                // a kernel upgrade to intervene/fix the issue. This could be relaxed in the
                // future.
                return num_flushed;
            };

            num_flushed += 1;
            len = len.saturating_sub(1);
            start = start.wrapping_add(1);

            // We just read from this key
            outbox.delete(&key);
            self.save_meta(outbox, start, len);
        }
    }

    fn message_key(&self, idx: u32) -> Key {
        let mut suffix = [b'/'; 1 + 2 * core::mem::size_of::<u32>()];
        let idx = idx.to_le_bytes();

        let _ = hex::encode_to_slice(idx.as_slice(), &mut suffix[1..]);

        // We know this key fits from `Self::new`
        self.prefix
            .concat(suffix)
            .expect("an entry key fits: checked at construction")
    }

    #[inline(always)]
    fn read_meta(&self, outbox: &impl KeySpace) -> (u32, u32) {
        const BUFF_SIZE: usize = 2 * core::mem::size_of::<u32>();

        let Some(buffer) = outbox.get_prefix_exact::<BUFF_SIZE>(&self.meta) else {
            return (0, 0);
        };

        let start = u32::from_le_bytes(buffer[..BUFF_SIZE / 2].try_into().unwrap());
        let len = u32::from_le_bytes(buffer[BUFF_SIZE / 2..].try_into().unwrap());

        (start, len)
    }

    #[inline(always)]
    fn save_meta(&self, outbox: &mut impl KeySpace, start: u32, len: u32) {
        if len == 0 {
            // We only call this when we've just emptied the queue: the flush
            // deleted each entry as it went out, the meta pair is all that
            // remains. (The queue may share its keyspace, so nothing beyond
            // its own bookkeeping goes.)
            outbox.delete(&self.meta);
            return;
        }

        let [s0, s1, s2, s3] = start.to_le_bytes();
        let [l0, l1, l2, l3] = len.to_le_bytes();

        let buffer = [s0, s1, s2, s3, l0, l1, l2, l3];

        outbox
            .set(&self.meta, buffer)
            .expect("the queue meta stays writable");
    }
}

#[cfg(test)]
mod test {
    use super::*;
    use crate::michelson::MichelsonBytes;
    use crate::testing::prelude::*;
    use crate::types::Entrypoint;
    use tezos_data_encoding::nom::NomReader;
    use tezos_protocol::contract::Contract;
    use tezos_smart_rollup_core::MAX_FILE_CHUNK_SIZE;
    use tezos_smart_rollup_host::path::RefPath;
    use tezos_smart_rollup_host::storage::StorageV1;
    use tezos_smart_rollup_keyspace::irmin_ds::IrminKeySpaceRegistry;

    fn load(registry: &mut IrminKeySpaceRegistry, host: &mut MockHost) -> impl KeySpace {
        // SAFETY: this registry is the only one minting key spaces over
        // `host`, and it rejects overlapping names.
        unsafe { registry.load_or_create(host, OUTBOX_KEYSPACE_NAME) }
            .expect("name does not overlap a loaded one")
    }

    #[test]
    fn flushing_empty_queue_no_op() {
        let mut host = MockHost::default();
        let mut registry = IrminKeySpaceRegistry::new();
        let mut outbox = load(&mut registry, &mut host);
        let level = host.level();

        let flushed = OUTBOX_QUEUE.flush_queue(&mut host, &mut outbox);

        assert_eq!(0, flushed);
        assert!(host.outbox_at(level).is_empty());
        assert!(matches!(
            host.store_has(&RefPath::assert_from(b"/__sdk/outbox")),
            Ok(None)
        ));
    }

    #[test]
    fn push_then_flush() {
        let mut host = MockHost::default();
        let mut registry = IrminKeySpaceRegistry::new();
        let mut outbox = load(&mut registry, &mut host);

        for i in 0..150 {
            let msg = make_outbox_message(vec![i as u8]);
            assert!(matches!(
                OUTBOX_QUEUE.queue_message(&mut outbox, msg),
                Ok(l) if l == i + 1
            ));
        }

        assert_eq!(100, OUTBOX_QUEUE.flush_queue(&mut host, &mut outbox));
        let level = host.run_level(|_| {});
        assert_eq!(100, host.outbox_at(level).len());

        assert_eq!(50, OUTBOX_QUEUE.flush_queue(&mut host, &mut outbox));
        let level = host.run_level(|_| {});
        assert_eq!(50, host.outbox_at(level).len());
        // The drained queue keeps no value: its meta pair is gone and a new
        // flush finds nothing.
        assert!(!outbox.contains(&Key::from_static(b"/outbox/meta")));
        assert_eq!(0, OUTBOX_QUEUE.flush_queue(&mut host, &mut outbox));
    }

    #[test]
    fn push_then_flush_large() {
        let mut host = MockHost::default();
        let mut registry = IrminKeySpaceRegistry::new();
        let mut outbox = load(&mut registry, &mut host);
        let msg = make_outbox_message(vec![5; MAX_FILE_CHUNK_SIZE + 20]);

        OUTBOX_QUEUE.queue_message(&mut outbox, msg).unwrap();
        OUTBOX_QUEUE.flush_queue(&mut host, &mut outbox);

        let level = host.run_level(|_| {});
        let messages = host.outbox_at(level);

        assert!(messages.len() == 1);

        let (_, message) = OutboxMessage::nom_read(&messages[0]).unwrap();

        let expected = make_outbox_message(vec![5; MAX_FILE_CHUNK_SIZE + 20]).into();
        assert_eq!(message, expected);
    }

    #[test]
    fn push_overflow_then_flush() {
        let mut host = MockHost::default();
        let mut registry = IrminKeySpaceRegistry::new();
        let mut outbox = load(&mut registry, &mut host);
        let queue = OutboxQueue::new(Key::from_static(b"/hello"), 15).unwrap();

        let start = u32::MAX - 12;

        // Start close to the overflow point of u32::MAX
        let message_key = queue.message_key(start);
        outbox.set(&message_key, b"CAFEBABE").unwrap();
        queue.save_meta(&mut outbox, start, 1);

        for i in 1..15 {
            let msg = make_outbox_message(vec![i as u8]);
            assert!(matches!(
                queue.queue_message(&mut outbox, msg),
                Ok(l) if l == i + 1
            ));
        }
        // Can't push more messages to the queue than the configured max
        assert_eq!(
            queue.queue_message(&mut outbox, make_outbox_message(vec![23])),
            Err(OutboxQueueError::Full)
        );

        assert_eq!(15, queue.flush_queue(&mut host, &mut outbox));
        let level = host.run_level(|_| {});
        assert_eq!(15, host.outbox_at(level).len());

        // The drained queue keeps no value and a new flush finds nothing.
        assert!(!outbox.contains(&Key::from_static(b"/hello/meta")));
        assert_eq!(0, queue.flush_queue(&mut host, &mut outbox));
    }

    // The keyspace-backed queue keeps the durable layout its raw-path
    // predecessor used: a queue seeded byte-by-byte at the historical
    // absolute paths flushes as if the queue had written it.
    #[test]
    fn flushes_the_historical_layout() {
        let mut host = MockHost::default();

        for i in 0..3u32 {
            let mut buffer = Vec::new();
            let msg: OutboxMessageFull<OutboxMessageTransactionBatch<MichelsonBytes>> =
                make_outbox_message(vec![i as u8]).into();
            msg.bin_write(&mut buffer).unwrap();
            let entry = alloc::format!("/__sdk/outbox/{}", hex::encode(i.to_le_bytes()));
            host.store_write_all(&RefPath::assert_from(entry.as_bytes()), &buffer)
                .unwrap();
        }
        let mut meta = 0u32.to_le_bytes().to_vec();
        meta.extend_from_slice(&3u32.to_le_bytes());
        host.store_write_all(&RefPath::assert_from(b"/__sdk/outbox/meta"), &meta)
            .unwrap();

        let mut registry = IrminKeySpaceRegistry::new();
        let mut outbox = load(&mut registry, &mut host);
        assert_eq!(3, OUTBOX_QUEUE.flush_queue(&mut host, &mut outbox));

        let level = host.run_level(|_| {});
        assert_eq!(3, host.outbox_at(level).len());
        assert_eq!(0, OUTBOX_QUEUE.flush_queue(&mut host, &mut outbox));
    }

    // Every durable location the queue writes, spelled out: the keyspace
    // name prepends to the keys, so entries and meta stay at the paths the
    // raw-path implementation used.
    #[test]
    fn queue_writes_land_at_the_historical_paths() {
        let mut host = MockHost::default();
        let mut registry = IrminKeySpaceRegistry::new();
        let mut outbox = load(&mut registry, &mut host);

        let msg = make_outbox_message(vec![7]);
        OUTBOX_QUEUE.queue_message(&mut outbox, msg).unwrap();

        let entry = host
            .store_read_all(&RefPath::assert_from(b"/__sdk/outbox/00000000"))
            .unwrap();
        let mut expected = Vec::new();
        let msg: OutboxMessageFull<OutboxMessageTransactionBatch<MichelsonBytes>> =
            make_outbox_message(vec![7]).into();
        msg.bin_write(&mut expected).unwrap();
        assert_eq!(entry, expected);

        let meta = host
            .store_read_all(&RefPath::assert_from(b"/__sdk/outbox/meta"))
            .unwrap();
        let mut expected_meta = 0u32.to_le_bytes().to_vec();
        expected_meta.extend_from_slice(&1u32.to_le_bytes());
        assert_eq!(meta, expected_meta);
    }

    fn make_outbox_message(msg: Vec<u8>) -> OutboxMessageTransaction<MichelsonBytes> {
        OutboxMessageTransaction {
            parameters: msg.into(),
            destination: Contract::from_b58check("KT1NgXQ6Mwu3XKFDcKdYFS6dkkY3iNKdBKEc")
                .unwrap(),
            entrypoint: Entrypoint::default(),
        }
    }
}
