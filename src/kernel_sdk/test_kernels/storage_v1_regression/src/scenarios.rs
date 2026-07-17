// SPDX-FileCopyrightText: 2026 TriliTech <contact@trili.tech>
//
// SPDX-License-Identifier: MIT

//! Ordered scenarios exercising every `StorageV1` operation reachable
//! through the public API. Each scenario emits exactly one canonical
//! line via `crate::log` so the on-disk regression file is stable.

use alloc::vec;
use alloc::vec::Vec;
use tezos_smart_rollup::core_unsafe::MAX_FILE_CHUNK_SIZE;
use tezos_smart_rollup::core_unsafe::SmartRollupCore;
use tezos_smart_rollup::host::StorageV1;
use tezos_smart_rollup::storage::path::RefPath;

use crate::log;

// ---------------------------------------------------------------------------
// Path constants
// ---------------------------------------------------------------------------

/// Top of the test scratch area; freshly cleared at the start of each
/// run by `prepare`.
const ROOT: RefPath<'static> = RefPath::assert_from(b"/test");

const VAL_A: RefPath<'static> = RefPath::assert_from(b"/test/value/a");
const VAL_B: RefPath<'static> = RefPath::assert_from(b"/test/value/b");
const VAL_BIG: RefPath<'static> = RefPath::assert_from(b"/test/value/big");
const VAL_EXACT: RefPath<'static> = RefPath::assert_from(b"/test/value/exact");
const VAL_EMPTY: RefPath<'static> = RefPath::assert_from(b"/test/value/empty");
const VAL_TARGET_FRESH: RefPath<'static> =
    RefPath::assert_from(b"/test/value/fresh_target");
const VAL_TARGET_EXIST: RefPath<'static> =
    RefPath::assert_from(b"/test/value/existing_target");

const VWS_PATH: RefPath<'static> = RefPath::assert_from(b"/test/vws");
const VWS_CHILD: RefPath<'static> = RefPath::assert_from(b"/test/vws/child");

const SUBTREE_ROOT: RefPath<'static> = RefPath::assert_from(b"/test/sub");
const SUBTREE_LEAF_A: RefPath<'static> = RefPath::assert_from(b"/test/sub/a");
const SUBTREE_LEAF_B: RefPath<'static> = RefPath::assert_from(b"/test/sub/b");
const SUBTREE_LEAF_C: RefPath<'static> = RefPath::assert_from(b"/test/sub/c");

const MISSING: RefPath<'static> = RefPath::assert_from(b"/test/missing");
const MISSING_CHILD: RefPath<'static> = RefPath::assert_from(b"/test/missing/child");

// FINDING: there is no public path constructor that admits `/readonly/...`
// (`RefPath::assert_from_readonly` is `pub(crate)` in
// `tezos-smart-rollup-host`), so `HostError::StoreReadonlyValue` (-9) is
// not reachable through `StorageV1`. Calling code that wants to verify
// the readonly rejection has to drop down to `SmartRollupCore` directly.
// This regression therefore intentionally omits readonly scenarios — the
// fact they're unreachable is itself input to the `HostErr` cleanup.

// ---------------------------------------------------------------------------
// Entry point
// ---------------------------------------------------------------------------

pub fn run_all<R: SmartRollupCore>(host: &mut R) {
    log::reset_counter();

    log::section(host, "setup");
    prepare(host);

    log::section(host, "store_has");
    test_store_has(host);

    log::section(host, "store_value_size");
    test_store_value_size(host);

    log::section(host, "store_count_subkeys");
    test_store_count_subkeys(host);

    log::section(host, "store_read");
    test_store_read(host);

    log::section(host, "store_read_slice");
    test_store_read_slice(host);

    log::section(host, "store_read_all");
    test_store_read_all(host);

    log::section(host, "store_write");
    test_store_write(host);

    log::section(host, "store_write_all");
    test_store_write_all(host);

    log::section(host, "store_delete_value");
    test_store_delete_value(host);

    log::section(host, "store_delete");
    test_store_delete(host);

    log::section(host, "store_move");
    test_store_move(host);

    log::section(host, "store_copy");
    test_store_copy(host);

    log::section(host, "store_get_hash");
    test_store_get_hash(host);

    log::section(host, "end");
}

// ---------------------------------------------------------------------------
// Setup
// ---------------------------------------------------------------------------

/// Wipe the scratch area and seed the paths that later scenarios depend
/// on. Done as part of the regression so the setup itself contributes
/// lines to the log (and any divergence in setup also fails the test).
fn prepare<R: SmartRollupCore>(host: &mut R) {
    // Best-effort wipe of /test. If absent, we get PathNotFound — that's fine.
    let r = StorageV1::store_delete(host, &ROOT);
    log::unit_result(host, "store_delete", "/test (wipe)", r);

    // VAL_A: small payload
    let r = StorageV1::store_write_all(host, &VAL_A, b"hello");
    log::unit_result(host, "store_write_all", "/test/value/a, len=5", r);

    // VAL_B: another small payload, distinct content
    let r = StorageV1::store_write_all(host, &VAL_B, b"world!");
    log::unit_result(host, "store_write_all", "/test/value/b, len=6", r);

    // VAL_EMPTY: empty value (zero-length).
    let r = StorageV1::store_write_all(host, &VAL_EMPTY, &[]);
    log::unit_result(host, "store_write_all", "/test/value/empty, len=0", r);

    // VAL_EXACT: exactly MAX_FILE_CHUNK_SIZE bytes.
    let exact = repeating_payload(MAX_FILE_CHUNK_SIZE, 0x77);
    let r = StorageV1::store_write_all(host, &VAL_EXACT, &exact);
    log::unit_result(
        host,
        "store_write_all",
        "/test/value/exact, len=MAX_FILE_CHUNK_SIZE",
        r,
    );

    // VAL_BIG: 2.5 chunks, exercises chunked write/read paths in the SDK.
    let big = repeating_payload(MAX_FILE_CHUNK_SIZE * 5 / 2, 0x42);
    let r = StorageV1::store_write_all(host, &VAL_BIG, &big);
    log::unit_result(
        host,
        "store_write_all",
        "/test/value/big, len=2.5*MAX_FILE_CHUNK_SIZE",
        r,
    );

    // VAL_TARGET_EXIST: pre-populated copy/move target.
    let r = StorageV1::store_write_all(host, &VAL_TARGET_EXIST, b"prior");
    log::unit_result(
        host,
        "store_write_all",
        "/test/value/existing_target, len=5",
        r,
    );

    // Value-with-subtree: write at /test/vws and at /test/vws/child.
    let r = StorageV1::store_write_all(host, &VWS_PATH, b"parent");
    log::unit_result(host, "store_write_all", "/test/vws, len=6", r);
    let r = StorageV1::store_write_all(host, &VWS_CHILD, b"kid");
    log::unit_result(host, "store_write_all", "/test/vws/child, len=3", r);

    // Subtree-only at /test/sub: three leaves, no value at the root.
    let r = StorageV1::store_write_all(host, &SUBTREE_LEAF_A, b"x");
    log::unit_result(host, "store_write_all", "/test/sub/a, len=1", r);
    let r = StorageV1::store_write_all(host, &SUBTREE_LEAF_B, b"y");
    log::unit_result(host, "store_write_all", "/test/sub/b, len=1", r);
    let r = StorageV1::store_write_all(host, &SUBTREE_LEAF_C, b"z");
    log::unit_result(host, "store_write_all", "/test/sub/c, len=1", r);
}

fn repeating_payload(len: usize, byte: u8) -> Vec<u8> {
    vec![byte; len]
}

// ---------------------------------------------------------------------------
// store_has
// ---------------------------------------------------------------------------

fn test_store_has<R: SmartRollupCore>(host: &mut R) {
    let r = StorageV1::store_has(host, &MISSING);
    log::has_result(host, "/test/missing", r);

    let r = StorageV1::store_has(host, &VAL_A);
    log::has_result(host, "/test/value/a", r);

    let r = StorageV1::store_has(host, &SUBTREE_ROOT);
    log::has_result(host, "/test/sub", r);

    let r = StorageV1::store_has(host, &VWS_PATH);
    log::has_result(host, "/test/vws", r);
}

// ---------------------------------------------------------------------------
// store_value_size
// ---------------------------------------------------------------------------

fn test_store_value_size<R: SmartRollupCore>(host: &mut R) {
    let r = StorageV1::store_value_size(host, &VAL_A);
    log::size_result(host, "/test/value/a", r);

    let r = StorageV1::store_value_size(host, &VAL_EMPTY);
    log::size_result(host, "/test/value/empty", r);

    let r = StorageV1::store_value_size(host, &MISSING);
    log::size_result(host, "/test/missing", r);

    // Subtree-only path: there's no *value*, just children.
    let r = StorageV1::store_value_size(host, &SUBTREE_ROOT);
    log::size_result(host, "/test/sub (subtree-only)", r);

    let r = StorageV1::store_value_size(host, &VWS_PATH);
    log::size_result(host, "/test/vws (value+subtree)", r);
}

// ---------------------------------------------------------------------------
// store_count_subkeys
// ---------------------------------------------------------------------------

fn test_store_count_subkeys<R: SmartRollupCore>(host: &mut R) {
    let r = StorageV1::store_count_subkeys(host, &SUBTREE_ROOT);
    log::count_result(host, "/test/sub", r);

    let r = StorageV1::store_count_subkeys(host, &VAL_A);
    log::count_result(host, "/test/value/a (leaf value)", r);

    let r = StorageV1::store_count_subkeys(host, &MISSING);
    log::count_result(host, "/test/missing", r);
}

// ---------------------------------------------------------------------------
// store_read
// ---------------------------------------------------------------------------

fn test_store_read<R: SmartRollupCore>(host: &mut R) {
    // Happy path, single chunk.
    let r = StorageV1::store_read(host, &VAL_A, 0, 16);
    log::read_result(host, "store_read", "/test/value/a, off=0, max=16", r);

    // max_bytes==0 against a present path. The SDK still issues the host
    // call so the path-presence check is exercised.
    let r = StorageV1::store_read(host, &VAL_A, 0, 0);
    log::read_result(host, "store_read", "/test/value/a, off=0, max=0", r);

    // Read into the middle.
    let r = StorageV1::store_read(host, &VAL_A, 2, 16);
    log::read_result(host, "store_read", "/test/value/a, off=2, max=16", r);

    // offset == len: invalid access.
    let r = StorageV1::store_read(host, &VAL_A, 5, 16);
    log::read_result(host, "store_read", "/test/value/a, off=5(=len), max=16", r);

    // offset > len: invalid access.
    let r = StorageV1::store_read(host, &VAL_A, 99, 16);
    log::read_result(host, "store_read", "/test/value/a, off=99, max=16", r);

    // Missing path.
    let r = StorageV1::store_read(host, &MISSING, 0, 16);
    log::read_result(host, "store_read", "/test/missing, off=0, max=16", r);

    // Empty value, offset 0.
    let r = StorageV1::store_read(host, &VAL_EMPTY, 0, 16);
    log::read_result(host, "store_read", "/test/value/empty, off=0, max=16", r);
}

// ---------------------------------------------------------------------------
// store_read_slice
// ---------------------------------------------------------------------------

fn test_store_read_slice<R: SmartRollupCore>(host: &mut R) {
    // Buffer larger than value: read fewer bytes than requested.
    let mut buf = vec![0u8; 16];
    let r = StorageV1::store_read_slice(host, &VAL_A, 0, &mut buf);
    log::read_slice_result(host, "/test/value/a, off=0, buf=16", &buf, r);

    // Buffer smaller than value.
    let mut buf = vec![0u8; 3];
    let r = StorageV1::store_read_slice(host, &VAL_A, 0, &mut buf);
    log::read_slice_result(host, "/test/value/a, off=0, buf=3", &buf, r);

    // Empty buffer against present path: the SDK explicitly issues the
    // host call so missing-path detection is reachable.
    let mut buf: [u8; 0] = [];
    let r = StorageV1::store_read_slice(host, &VAL_A, 0, &mut buf);
    log::read_slice_result(host, "/test/value/a, off=0, buf=0", &buf, r);

    // Empty buffer against missing path.
    let mut buf: [u8; 0] = [];
    let r = StorageV1::store_read_slice(host, &MISSING, 0, &mut buf);
    log::read_slice_result(host, "/test/missing, off=0, buf=0", &buf, r);

    // Multi-chunk read (buffer spans multiple MAX_FILE_CHUNK_SIZE
    // boundaries). VAL_BIG is 2.5 chunks.
    let mut buf = vec![0u8; MAX_FILE_CHUNK_SIZE * 5 / 2];
    let r = StorageV1::store_read_slice(host, &VAL_BIG, 0, &mut buf);
    log::read_slice_result(host, "/test/value/big, off=0, buf=2.5*chunk", &buf, r);

    // Read past end: starting offset already at len of small value.
    let mut buf = vec![0u8; 4];
    let r = StorageV1::store_read_slice(host, &VAL_A, 5, &mut buf);
    log::read_slice_result(host, "/test/value/a, off=5(=len), buf=4", &buf, r);
}

// ---------------------------------------------------------------------------
// store_read_all
// ---------------------------------------------------------------------------

fn test_store_read_all<R: SmartRollupCore>(host: &mut R) {
    let r = StorageV1::store_read_all(host, &VAL_A);
    log::read_result(host, "store_read_all", "/test/value/a", r);

    let r = StorageV1::store_read_all(host, &VAL_EMPTY);
    log::read_result(host, "store_read_all", "/test/value/empty", r);

    let r = StorageV1::store_read_all(host, &VAL_EXACT);
    log::read_result(host, "store_read_all", "/test/value/exact (=chunk)", r);

    let r = StorageV1::store_read_all(host, &VAL_BIG);
    log::read_result(host, "store_read_all", "/test/value/big (2.5 chunks)", r);

    let r = StorageV1::store_read_all(host, &MISSING);
    log::read_result(host, "store_read_all", "/test/missing", r);
}

// ---------------------------------------------------------------------------
// store_write
// ---------------------------------------------------------------------------

fn test_store_write<R: SmartRollupCore>(host: &mut R) {
    // Append at end of an existing value: VAL_A is 5 bytes ("hello").
    let r = StorageV1::store_write(host, &VAL_A, b"!!", 5);
    log::unit_result(host, "store_write", "/test/value/a, off=5(=len), bytes=2", r);
    let r = StorageV1::store_read_all(host, &VAL_A);
    log::read_result(host, "store_read_all", "/test/value/a (after append)", r);

    // Splice at offset 0.
    let r = StorageV1::store_write(host, &VAL_A, b"HI", 0);
    log::unit_result(host, "store_write", "/test/value/a, off=0, bytes=2", r);

    // Past end: offset > current value length. VAL_A is now 7 bytes.
    let r = StorageV1::store_write(host, &VAL_A, b"x", 100);
    log::unit_result(host, "store_write", "/test/value/a, off=100, bytes=1", r);

    // Multi-chunk write: write 2*chunk bytes in one call. SDK splits.
    let payload = repeating_payload(MAX_FILE_CHUNK_SIZE * 2, 0xAA);
    let r = StorageV1::store_write(host, &VAL_TARGET_FRESH, &payload, 0);
    log::unit_result(
        host,
        "store_write",
        "/test/value/fresh_target, off=0, bytes=2*chunk",
        r,
    );
}

// ---------------------------------------------------------------------------
// store_write_all
// ---------------------------------------------------------------------------

fn test_store_write_all<R: SmartRollupCore>(host: &mut R) {
    // Overwrite shorter (VAL_A currently at least 7 bytes after the
    // earlier mutations).
    let r = StorageV1::store_write_all(host, &VAL_A, b"x");
    log::unit_result(host, "store_write_all", "/test/value/a, len=1", r);
    let r = StorageV1::store_value_size(host, &VAL_A);
    log::size_result(host, "/test/value/a (after shorter overwrite)", r);

    // Overwrite longer.
    let r = StorageV1::store_write_all(host, &VAL_A, b"longer string");
    log::unit_result(host, "store_write_all", "/test/value/a, len=13", r);
    let r = StorageV1::store_value_size(host, &VAL_A);
    log::size_result(host, "/test/value/a (after longer overwrite)", r);

    // Fresh path (write_all to a never-seen path).
    let fresh = RefPath::assert_from(b"/test/value/fresh_wa");
    let r = StorageV1::store_write_all(host, &fresh, b"new");
    log::unit_result(host, "store_write_all", "/test/value/fresh_wa, len=3", r);
}

// ---------------------------------------------------------------------------
// store_delete_value
// ---------------------------------------------------------------------------

fn test_store_delete_value<R: SmartRollupCore>(host: &mut R) {
    // Delete a value that exists.
    let r = StorageV1::store_delete_value(host, &VAL_B);
    log::unit_result(host, "store_delete_value", "/test/value/b", r);
    let r = StorageV1::store_has(host, &VAL_B);
    log::has_result(host, "/test/value/b (after delete_value)", r);

    // Delete value of a value-with-subtree path: leaves the subtree.
    let r = StorageV1::store_delete_value(host, &VWS_PATH);
    log::unit_result(host, "store_delete_value", "/test/vws", r);
    let r = StorageV1::store_has(host, &VWS_PATH);
    log::has_result(host, "/test/vws (after delete_value)", r);

    // Delete value at a path that has no value (subtree-only).
    let r = StorageV1::store_delete_value(host, &SUBTREE_ROOT);
    log::unit_result(host, "store_delete_value", "/test/sub (subtree-only)", r);

    // Missing path.
    let r = StorageV1::store_delete_value(host, &MISSING);
    log::unit_result(host, "store_delete_value", "/test/missing", r);
}

// ---------------------------------------------------------------------------
// store_delete
// ---------------------------------------------------------------------------

fn test_store_delete<R: SmartRollupCore>(host: &mut R) {
    // Delete a leaf value. VAL_EMPTY exists.
    let r = StorageV1::store_delete(host, &VAL_EMPTY);
    log::unit_result(host, "store_delete", "/test/value/empty", r);
    let r = StorageV1::store_has(host, &VAL_EMPTY);
    log::has_result(host, "/test/value/empty (after delete)", r);

    // Delete a subtree (whole node + children).
    let r = StorageV1::store_delete(host, &SUBTREE_ROOT);
    log::unit_result(host, "store_delete", "/test/sub", r);
    let r = StorageV1::store_has(host, &SUBTREE_ROOT);
    log::has_result(host, "/test/sub (after delete)", r);

    // Missing path: SDK pre-checks via store_has and returns PathNotFound.
    let r = StorageV1::store_delete(host, &MISSING);
    log::unit_result(host, "store_delete", "/test/missing", r);

    // Missing nested path under an existing parent.
    let r = StorageV1::store_delete(host, &MISSING_CHILD);
    log::unit_result(host, "store_delete", "/test/missing/child", r);
}

// ---------------------------------------------------------------------------
// store_move
// ---------------------------------------------------------------------------

fn test_store_move<R: SmartRollupCore>(host: &mut R) {
    // Set up two source paths so we can exercise both happy and target-
    // overwrite cases without relying on earlier-test side effects.
    let src1 = RefPath::assert_from(b"/test/move/src1");
    let src2 = RefPath::assert_from(b"/test/move/src2");
    let dst_fresh = RefPath::assert_from(b"/test/move/dst_fresh");
    let dst_exist = RefPath::assert_from(b"/test/move/dst_exist");

    let _ = StorageV1::store_write_all(host, &src1, b"src1");
    let _ = StorageV1::store_write_all(host, &src2, b"src2");
    let _ = StorageV1::store_write_all(host, &dst_exist, b"prior");

    // Happy path: move to a fresh destination.
    let r = StorageV1::store_move(host, &src1, &dst_fresh);
    log::unit_result(host, "store_move", "src1 -> dst_fresh", r);
    let r = StorageV1::store_has(host, &src1);
    log::has_result(host, "src1 (after move)", r);
    let r = StorageV1::store_has(host, &dst_fresh);
    log::has_result(host, "dst_fresh (after move)", r);

    // Move overwriting an existing destination.
    let r = StorageV1::store_move(host, &src2, &dst_exist);
    log::unit_result(host, "store_move", "src2 -> dst_exist", r);
    let r = StorageV1::store_read_all(host, &dst_exist);
    log::read_result(host, "store_read_all", "dst_exist (after overwrite)", r);

    // Missing source: PathNotFound.
    let r = StorageV1::store_move(host, &MISSING, &dst_fresh);
    log::unit_result(host, "store_move", "/test/missing -> dst_fresh", r);
}

// ---------------------------------------------------------------------------
// store_copy
// ---------------------------------------------------------------------------

fn test_store_copy<R: SmartRollupCore>(host: &mut R) {
    let src = RefPath::assert_from(b"/test/copy/src");
    let dst_fresh = RefPath::assert_from(b"/test/copy/dst_fresh");
    let dst_exist = RefPath::assert_from(b"/test/copy/dst_exist");

    let _ = StorageV1::store_write_all(host, &src, b"copy-src");
    let _ = StorageV1::store_write_all(host, &dst_exist, b"prior");

    // Happy path.
    let r = StorageV1::store_copy(host, &src, &dst_fresh);
    log::unit_result(host, "store_copy", "src -> dst_fresh", r);
    let r = StorageV1::store_has(host, &src);
    log::has_result(host, "src (after copy)", r);
    let r = StorageV1::store_read_all(host, &dst_fresh);
    log::read_result(host, "store_read_all", "dst_fresh (after copy)", r);

    // Overwrite existing destination.
    let r = StorageV1::store_copy(host, &src, &dst_exist);
    log::unit_result(host, "store_copy", "src -> dst_exist", r);
    let r = StorageV1::store_read_all(host, &dst_exist);
    log::read_result(host, "store_read_all", "dst_exist (after copy overwrite)", r);

    // Missing source.
    let r = StorageV1::store_copy(host, &MISSING, &dst_fresh);
    log::unit_result(host, "store_copy", "/test/missing -> dst_fresh", r);
}

// ---------------------------------------------------------------------------
// store_get_hash
// ---------------------------------------------------------------------------

fn test_store_get_hash<R: SmartRollupCore>(host: &mut R) {
    // Value path.
    let r = StorageV1::store_get_hash(host, &VAL_A);
    log::hash_result(host, "/test/value/a", r);

    // Missing path.
    let r = StorageV1::store_get_hash(host, &MISSING);
    log::hash_result(host, "/test/missing", r);

    // Subtree-only path that still exists: fresh subtree under
    // /test/copy/dst_fresh's parent.
    let parent = RefPath::assert_from(b"/test/copy");
    let r = StorageV1::store_get_hash(host, &parent);
    log::hash_result(host, "/test/copy (subtree)", r);
}
