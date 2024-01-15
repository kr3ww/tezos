// SPDX-FileCopyrightText: 2024 TriliTech <contact@trili.tech>

//! Outbox messages

#[doc(inline)]
pub use tezos_smart_rollup_encoding::outbox::*;

use tezos_data_encoding::enc::BinWriter;
use tezos_smart_rollup_core::{MAX_FILE_CHUNK_SIZE, MAX_OUTPUT_SIZE};
use tezos_smart_rollup_encoding::michelson::Michelson;
use tezos_smart_rollup_host::path::{concat, Path, PathError};
use tezos_smart_rollup_host::Error;

use tezos_smart_rollup_host::{
    path::{self, OwnedPath, RefPath, PATH_MAX_SIZE},
    runtime::{Runtime, RuntimeError},
};

const OUTBOX_QUEUE_ROOT: RefPath = RefPath::assert_from(b"/__sdk/outbox");
const OUTBOX_QUEUE_META: RefPath = RefPath::assert_from(b"/__sdk/outbox/meta");
const META_SUFFIX: RefPath = RefPath::assert_from(b"/meta");

/// The default outbox queue.
pub const OUTBOX_QUEUE: OutboxQueue<'static, RefPath> = OutboxQueue {
    root: &OUTBOX_QUEUE_ROOT,
    meta: None,
    max: u16::MAX as u32,
};

///
#[derive(Debug)]
pub struct OutboxQueue<'a, P: Path> {
    root: &'a P,
    meta: Option<OwnedPath>,
    max: u32,
}

impl<'a, P: Path> OutboxQueue<'a, P> {
    /// Setup the outbox queue to operate over non-default parameters.
    ///
    /// By default, the outbox queue only allows up to `u16::MAX` messages to be queued,
    /// and operates over an internal sdk path.
    pub fn new(root: &'a P, max: u32) -> Result<Self, PathError> {
        // Ensure we have enough room for the hex-encoded u32 indexes
        if root.size() > PATH_MAX_SIZE - 2 * core::mem::size_of::<u32>() + 1 {
            return Err(PathError::PathTooLong);
        }

        // The meta suffix is less long than the index paths.
        let meta = concat(root, &META_SUFFIX).unwrap();

        Ok(Self {
            root,
            max,
            meta: Some(meta),
        })
    }

    /// Queues a message into the outbox queue.
    ///
    /// See [`flush_queue`] to actually produce the messages in the outbox.
    ///
    /// [`flush_queue`]: Self::flush_queue
    pub fn queue_message<Expr: Michelson>(
        &self,
        host: &mut impl Runtime,
        message: impl Into<OutboxMessage<Expr>>,
    ) -> Result<usize, RuntimeError> {
        let (start, len) = self.read_meta(host);
        if len == self.max {
            return Err(RuntimeError::HostErr(Error::FullOutbox));
        }

        let len = len.saturating_add(1);
        let end = start.wrapping_add(len);

        let message: OutboxMessage<Expr> = message.into();

        // could remove the allocation if bin_write supported encoding into a buffer directly.
        let mut buffer = Vec::with_capacity(MAX_OUTPUT_SIZE);
        message
            .bin_write(&mut buffer)
            .expect("outbox message always serializable");

        if buffer.len() > MAX_OUTPUT_SIZE {
            return Err(RuntimeError::HostErr(Error::InputOutputTooLarge));
        }

        let path = self.message_path(end);

        host.store_write_all(&path, buffer.as_slice())?;
        self.save_meta(host, start, len);

        Ok(len as usize)
    }

    /// Flush queue
    ///
    /// # SAFETY
    /// This function *must never* be called from a re-tryable context. If it is possible to trigger
    /// `flush_queue` twice, on the same *durable storage state*, then a single message could be
    /// executed twice - leading to double spending of an L2 account's funds on L1 - this would result
    /// later in some accounts being unable to execute otherwise valid withdrawals on L1.
    pub fn flush_queue(&self, host: &mut impl Runtime) -> usize {
        let num_flushed = 0;
        let mut buffer = [0; MAX_OUTPUT_SIZE];
        let (mut start, mut len) = self.read_meta(host);

        // store_read_slice should handle this loop
        while len > 0 {
            let next = self.message_path(start);
            let mut read = host
                .store_read_slice(&next, 0, buffer.as_mut_slice())
                .unwrap();
            if read == MAX_FILE_CHUNK_SIZE {
                read += host
                    .store_read_slice(
                        &next,
                        MAX_FILE_CHUNK_SIZE,
                        &mut buffer[MAX_FILE_CHUNK_SIZE..],
                    )
                    .unwrap();
            };

            len = len.saturating_sub(1);
            start = if len == 0 { 0 } else { start.wrapping_add(1) };
            self.save_meta(host, start, len);

            if host.write_output(&buffer[..read]).is_err() {
                // Outbox is full
                break;
            };
        }

        num_flushed
    }

    // if we had a 'path::append_hex_into' method, we could have an alloc free
    // version of this.
    // 'concat_into' would be useful also.
    fn message_path(&self, idx: u32) -> OwnedPath {
        let mut path = [b'/'; 1 + 2 * core::mem::size_of::<u32>()];
        let idx = idx.to_le_bytes();

        let _ = hex::encode_to_slice(idx.as_slice(), &mut path[1..]);

        let path = RefPath::assert_from(path.as_slice());

        path::concat(self.root, &path).unwrap()
    }

    #[inline(always)]
    fn read_meta(&self, host: &impl Runtime) -> (u32, u32) {
        const BUFF_SIZE: usize = 2 * core::mem::size_of::<u32>();
        let mut buffer = [0; BUFF_SIZE];

        let result = if let Some(meta) = &self.meta {
            host.store_read_slice(meta, 0, buffer.as_mut_slice())
        } else {
            host.store_read_slice(&OUTBOX_QUEUE_META, 0, buffer.as_mut_slice())
        };

        let Ok(BUFF_SIZE) = result else { return (0, 0) };

        let start = u32::from_le_bytes(buffer[..BUFF_SIZE / 2].try_into().unwrap());
        let len = u32::from_le_bytes(buffer[BUFF_SIZE / 2..].try_into().unwrap());

        (start, len)
    }

    #[inline(always)]
    fn save_meta(&self, host: &mut impl Runtime, start: u32, len: u32) {
        let [s0, s1, s2, s3] = start.to_le_bytes();
        let [l0, l1, l2, l3] = len.to_le_bytes();

        let buffer = [s0, s1, s2, s3, l0, l1, l2, l3];

        if let Some(meta) = &self.meta {
            host.store_write(meta, buffer.as_slice(), 0).unwrap();
        } else {
            host.store_write(&OUTBOX_QUEUE_META, buffer.as_slice(), 0)
                .unwrap();
        }
    }
}
