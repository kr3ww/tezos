//! Outbox messages

#[doc(inline)]
pub use tezos_smart_rollup_encoding::outbox::*;

use tezos_data_encoding::enc::BinWriter;
use tezos_smart_rollup_core::{MAX_FILE_CHUNK_SIZE, MAX_OUTPUT_SIZE};
use tezos_smart_rollup_encoding::michelson::Michelson;
use tezos_smart_rollup_host::Error;

use tezos_smart_rollup_host::{
    path::{self, OwnedPath, RefPath},
    runtime::{Runtime, RuntimeError},
};

const OUTBOX_QUEUE_ROOT: RefPath = RefPath::assert_from(b"/__sdk/outbox");
const OUTBOX_QUEUE_META: RefPath = RefPath::assert_from(b"/__sdk/outbox/meta");

// TODO: <issue>
//       if we had a 'path::append_hex_into' method, we could have an alloc free
//       version of this.
//       'concat_into' would be useful also.
fn message_path(idx: u16) -> OwnedPath {
    let mut path = [b'/'; 1 + 2 * core::mem::size_of::<u16>()];
    let idx = idx.to_le_bytes();

    let _ = hex::encode_to_slice(idx.as_slice(), &mut path[1..]);

    let path = RefPath::assert_from(path.as_slice());

    path::concat(&OUTBOX_QUEUE_ROOT, &path).unwrap()
}

// Returns the starting index, and length, of the queue.
fn read_meta(host: &impl Runtime) -> (u16, u16) {
    const BUFF_SIZE: usize = 2 * core::mem::size_of::<u16>();
    let mut buffer = [0; BUFF_SIZE];

    let Ok(BUFF_SIZE) = host.store_read_slice(&OUTBOX_QUEUE_META, 0, buffer.as_mut_slice()) else {
        return (0, 0);
    };

    let start = u16::from_le_bytes([buffer[0], buffer[1]]);
    let len = u16::from_le_bytes([buffer[2], buffer[3]]);

    (start, len)
}

fn save_meta(host: &mut impl Runtime, start: u16, len: u16) {
    let [s0, s1] = start.to_le_bytes();
    let [l0, l1] = len.to_le_bytes();

    let buffer = [s0, s1, l0, l1];
    host.store_write(&OUTBOX_QUEUE_META, buffer.as_slice(), 0)
        .unwrap();
}

/// Queue's a message into the outbox queue. See [flush_queue] to actually produce the messages in
/// the outbox.
pub fn queue_message<Expr: Michelson>(
    host: &mut impl Runtime,
    message: impl Into<OutboxMessage<Expr>>,
) -> Result<usize, RuntimeError> {
    let (start, len) = read_meta(host);
    if len == u16::MAX {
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

    let path = message_path(end);

    host.store_write_all(&path, buffer.as_slice())?;
    save_meta(host, start, len);

    Ok(len as usize)
}

/// Flush queue
///
/// # SAFETY
/// This function *must never* be called from a re-tryable context. If it is possible to trigger
/// `flush_queue` twice, on the same *durable storage state*, then a single message could be
/// executed twice - leading to double spending of an L2 account's funds on L1 - this would result
/// later in some accounts being unable to execute otherwise valid withdrawals on L1.
pub fn flush_outbox(host: &mut impl Runtime) -> usize {
    debug_assert!(MAX_OUTPUT_SIZE == 2 * MAX_FILE_CHUNK_SIZE);

    let num_flushed = 0;
    let mut buffer = [0; MAX_OUTPUT_SIZE];
    let (mut start, mut len) = read_meta(host);

    while len > 0 {
        let next = message_path(start);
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

        start = start.wrapping_add(1);
        len = len.saturating_sub(1);
        save_meta(host, start, len);

        if let Err(_) = host.write_output(&buffer[..read]) {
            // Outbox is full
            break;
        };
    }

    return num_flushed;
}
