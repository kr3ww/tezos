// SPDX-FileCopyrightText: 2026 TriliTech <contact@trili.tech>
//
// SPDX-License-Identifier: MIT

//! Canonical formatter for one-line-per-call regression entries.
//!
//! Format:
//!
//! ```text
//! [NNN] op(arg=…) -> Ok(<rendering>) | Err(<i32> <Variant>)
//! ```
//!
//! All formatting goes through this module so the on-disk format stays
//! stable as upstream `Debug` impls drift.

use alloc::format;
use alloc::string::String;
use alloc::vec::Vec;
use core::sync::atomic::AtomicU32;
use core::sync::atomic::Ordering;
use tezos_smart_rollup::core_unsafe::SmartRollupCore;
use tezos_smart_rollup::host::HostError;
use tezos_smart_rollup::host::RuntimeError;
use tezos_smart_rollup::host::ValueType;

// Single-threaded WASM and the native MockHost integration test both use
// only one thread, so a plain atomic with `Relaxed` is enough — and it
// works in `no_std`, unlike `thread_local!`.
static COUNTER: AtomicU32 = AtomicU32::new(0);

fn next_id() -> u32 {
    COUNTER.fetch_add(1, Ordering::Relaxed) + 1
}

/// Reset the line counter. Called once at the start of `run_all` so a
/// repeat run in the same process (e.g. integration tests) starts at
/// `[001]` again.
pub fn reset_counter() {
    COUNTER.store(0, Ordering::Relaxed);
}

/// Format the head of a line: `[NNN] op(args)`.
fn head(op: &str, args: &str) -> String {
    let id = next_id();
    format!("[{id:03}] {op}({args})")
}

/// Render a [`HostError`] as `<i32> <Variant>`.
fn host_error(e: HostError) -> String {
    let name = match e {
        HostError::StoreKeyTooLarge => "StoreKeyTooLarge",
        HostError::StoreInvalidKey => "StoreInvalidKey",
        HostError::StoreNotAValue => "StoreNotAValue",
        HostError::StoreInvalidAccess => "StoreInvalidAccess",
        HostError::StoreValueSizeExceeded => "StoreValueSizeExceeded",
        HostError::MemoryInvalidAccess => "MemoryInvalidAccess",
        HostError::InputOutputTooLarge => "InputOutputTooLarge",
        HostError::GenericInvalidAccess => "GenericInvalidAccess",
        HostError::StoreReadonlyValue => "StoreReadonlyValue",
        HostError::StoreNotANode => "StoreNotANode",
        HostError::FullOutbox => "FullOutbox",
    };
    format!("{} {}", e as i32, name)
}

/// Render a [`RuntimeError`] in canonical form.
pub fn runtime_error(e: RuntimeError) -> String {
    match e {
        RuntimeError::PathNotFound => String::from("PathNotFound"),
        RuntimeError::StoreListIndexOutOfBounds => {
            String::from("StoreListIndexOutOfBounds")
        }
        RuntimeError::DecodingError => String::from("DecodingError"),
        RuntimeError::HostErr(e) => format!("HostErr({})", host_error(e)),
    }
}

/// Render a [`ValueType`] in canonical form.
pub fn value_type(v: Option<ValueType>) -> &'static str {
    match v {
        None => "None",
        Some(ValueType::Value) => "Value",
        Some(ValueType::Subtree) => "Subtree",
        Some(ValueType::ValueWithSubtree) => "ValueWithSubtree",
    }
}

/// Sixteen-hex fingerprint of `bytes` (FNV-1a-64) — fixed width so log
/// lines diff cleanly while still detecting content drift. Not
/// cryptographic; collision-resistance is not required, only
/// deterministic structural change detection.
///
/// We use FNV instead of SHA-2 to avoid pulling a multi-hundred-KB hash
/// crate into a kernel that has to fit inside the L1 boot-sector limit.
pub fn fingerprint(bytes: &[u8]) -> String {
    const FNV_OFFSET: u64 = 0xcbf2_9ce4_8422_2325;
    const FNV_PRIME: u64 = 0x0000_0100_0000_01b3;
    let mut h: u64 = FNV_OFFSET;
    for &b in bytes {
        h ^= u64::from(b);
        h = h.wrapping_mul(FNV_PRIME);
    }
    let mut out = String::with_capacity(16);
    for byte in h.to_be_bytes() {
        out.push_str(&format!("{byte:02x}"));
    }
    out
}

/// Emit one fully-rendered line to the kernel debug log via
/// `SmartRollupCore::write_debug`. Lines are terminated with `\n`.
///
/// We deliberately bypass the `debug_str!` / `debug_msg!` macros here:
/// on non-WASM targets those route through `eprint!` rather than the
/// host's `write_debug`, which would skip the `MockHost` debug sink.
#[allow(unsafe_code)]
fn emit<R: SmartRollupCore>(host: &mut R, line: &str) {
    let mut buf = String::with_capacity(line.len() + 1);
    buf.push_str(line);
    buf.push('\n');
    // SAFETY: `buf` is a valid UTF-8 string allocated above; the pointer
    // and length describe a contiguous initialised slice for the
    // duration of the call.
    unsafe { host.write_debug(buf.as_ptr(), buf.len()) };
}

/// Emit a line for an operation that returned `Ok(())` / `Err(...)`.
pub fn unit_result<R: SmartRollupCore>(
    host: &mut R,
    op: &str,
    args: &str,
    result: Result<(), RuntimeError>,
) {
    let head = head(op, args);
    let line = match result {
        Ok(()) => format!("{head} -> Ok"),
        Err(e) => format!("{head} -> Err({})", runtime_error(e)),
    };
    emit(host, &line);
}

/// Emit a line for `store_has`.
pub fn has_result<R: SmartRollupCore>(
    host: &mut R,
    args: &str,
    result: Result<Option<ValueType>, RuntimeError>,
) {
    let head = head("store_has", args);
    let line = match result {
        Ok(v) => format!("{head} -> Ok({})", value_type(v)),
        Err(e) => format!("{head} -> Err({})", runtime_error(e)),
    };
    emit(host, &line);
}

/// Emit a line for read operations: `Ok(read=N, fnv64=...)`.
pub fn read_result<R: SmartRollupCore>(
    host: &mut R,
    op: &str,
    args: &str,
    result: Result<Vec<u8>, RuntimeError>,
) {
    let head = head(op, args);
    let line = match result {
        Ok(buf) => format!(
            "{head} -> Ok(read={}, fnv64={})",
            buf.len(),
            fingerprint(&buf)
        ),
        Err(e) => format!("{head} -> Err({})", runtime_error(e)),
    };
    emit(host, &line);
}

/// Emit a line for `store_read_slice`, which writes into an existing
/// buffer and reports the bytes-read count.
pub fn read_slice_result<R: SmartRollupCore>(
    host: &mut R,
    args: &str,
    buffer: &[u8],
    result: Result<usize, RuntimeError>,
) {
    let head = head("store_read_slice", args);
    let line = match result {
        Ok(n) => format!(
            "{head} -> Ok(read={}, fnv64={})",
            n,
            fingerprint(&buffer[..n])
        ),
        Err(e) => format!("{head} -> Err({})", runtime_error(e)),
    };
    emit(host, &line);
}

/// Emit a line for `store_count_subkeys`.
pub fn count_result<R: SmartRollupCore>(
    host: &mut R,
    args: &str,
    result: Result<u64, RuntimeError>,
) {
    let head = head("store_count_subkeys", args);
    let line = match result {
        Ok(n) => format!("{head} -> Ok({n})"),
        Err(e) => format!("{head} -> Err({})", runtime_error(e)),
    };
    emit(host, &line);
}

/// Emit a line for `store_value_size`.
pub fn size_result<R: SmartRollupCore>(
    host: &mut R,
    args: &str,
    result: Result<usize, RuntimeError>,
) {
    let head = head("store_value_size", args);
    let line = match result {
        Ok(n) => format!("{head} -> Ok({n})"),
        Err(e) => format!("{head} -> Err({})", runtime_error(e)),
    };
    emit(host, &line);
}

/// Emit a line for `store_get_hash`. Bytes are deliberately elided
/// because Mock returns dummy bytes while the WASM PVM returns a real
/// Irmin hash.
pub fn hash_result<R: SmartRollupCore>(
    host: &mut R,
    args: &str,
    result: Result<[u8; 32], RuntimeError>,
) {
    let head = head("store_get_hash", args);
    let line = match result {
        Ok(_) => format!("{head} -> Ok(32 bytes)"),
        Err(e) => format!("{head} -> Err({})", runtime_error(e)),
    };
    emit(host, &line);
}

/// Emit a free-form section header, prefixed by `--- ` for visual
/// separation in the log.
pub fn section<R: SmartRollupCore>(host: &mut R, name: &str) {
    let line = format!("--- {name}");
    emit(host, &line);
}
