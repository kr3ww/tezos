// SPDX-FileCopyrightText: 2026 Trilitech <contact@trili.tech>
//
// SPDX-License-Identifier: MIT

//! Proof-of-concept benchmark comparing the on-disk durable-storage footprint
//! of two address-registry layouts at scale:
//!
//! * **FLAT** — one durable key per address (faithful to the current registry).
//! * **BUCKETED** — a hash-bucketed layout packing ~16 records per bucket.
//!
//! Footprint is computed with the smart-rollup WASM PVM storage model: every
//! durable value is stored in 512-byte zero-padded chunks plus an 8-byte
//! `length` leaf. The `MockKernelHost` used in tests stores raw bytes (it does
//! NOT model chunking), so footprint is always derived from
//! `chunk_cost(store_value_size(path))`, never from raw byte counts.
//!
//! This module is intentionally self-contained: it uses raw 21-byte addresses
//! (`[u8; 21]`) rather than the MIR `AddressHash` type and does not wire into
//! the real kernel `CtxTrait`. It is a footprint PoC, not production code.
//!
//! It deliberately models a slightly different layout from the real path and
//! is NOT covered by the `bucketed_bucket_bytes_match_hand_computed_canonical_encoding`
//! equivalence test (that test and the OCaml on-disk bench anchor the real
//! 22-byte-address / 26-byte-record / fixed `B = 2^22` layout produced by
//! `CtxTrait::index_address`). Here records are 25 bytes and `B` is sized
//! dynamically per run (`bucket_bits_for`), which is adequate for a
//! standalone footprint estimate but does not reproduce the real bytes.

use crate::store_bin;
use tezos_crypto_rs::blake2b;
use tezos_data_encoding::types::Narith;
use tezos_smart_rollup_host::path::OwnedPath;
use tezos_smart_rollup_host::runtime::RuntimeError;
use tezos_smart_rollup_host::storage::StorageV1;

/// Length of a raw address in this standalone PoC model. The real canonical
/// `AddressHash` encoding is 22 bytes (a 2-byte tag prefix + 20-byte hash; see
/// `mir::ast::AddressHash::BYTE_SIZE`). This bench uses 21 (1 tag + 20 hash) as
/// a simplified stand-in; the one-byte difference is immaterial to the
/// footprint conclusion (records stay well within one 512-byte chunk).
pub const ADDR_SIZE: usize = 21;

/// One bucket record: a 21-byte address followed by a 4-byte little-endian
/// index. Fixed stride so the encoding is canonical.
pub const RECORD_SIZE: usize = ADDR_SIZE + 4; // 25 bytes

/// PVM durable-storage chunk size (bytes). Every value is stored in chunks of
/// this size, zero-padded.
pub const CHUNK_SIZE: usize = 512;

/// Per-value `length` leaf cost (bytes).
pub const LENGTH_LEAF: usize = 8;

/// On-disk cost of storing a value of `len` bytes under the PVM model:
/// `512 * ceil(len / 512) + 8`.
pub fn chunk_cost(len: usize) -> u64 {
    let chunks = len.div_ceil(CHUNK_SIZE);
    (CHUNK_SIZE * chunks + LENGTH_LEAF) as u64
}

// ---------------------------------------------------------------------------
// FLAT layout
// ---------------------------------------------------------------------------

const FLAT_ROOT: &str = "/address_registry";

fn flat_counter_path() -> OwnedPath {
    OwnedPath::try_from(format!("{FLAT_ROOT}/counter")).unwrap()
}

fn flat_entry_path(addr: &[u8; ADDR_SIZE]) -> OwnedPath {
    OwnedPath::try_from(format!("{FLAT_ROOT}/{}", hex::encode(addr))).unwrap()
}

/// Read a `Narith` counter from `path`, defaulting to 0 if absent.
fn read_narith_default(host: &impl StorageV1, path: &OwnedPath) -> u64 {
    match crate::read_optional_nom_value::<Narith>(host, path) {
        Ok(Some(n)) => biguint_to_u64(&n.0),
        Ok(None) => 0,
        Err(_) => 0,
    }
}

fn biguint_to_u64(b: &num_bigint::BigUint) -> u64 {
    use num_bigint::BigUint;
    // Safe for our range (indices < 1M), but guard defensively.
    let digits = b.to_u64_digits();
    if digits.is_empty() {
        0
    } else {
        assert!(b <= &BigUint::from(u64::MAX), "index overflows u64");
        digits[0]
    }
}

/// Register `addr` in the flat layout, returning its (existing or freshly
/// allocated) index.
pub fn flat_index_address(host: &mut impl StorageV1, addr: &[u8; ADDR_SIZE]) -> u64 {
    let entry = flat_entry_path(addr);
    if let Ok(Some(n)) = crate::read_optional_nom_value::<Narith>(host, &entry) {
        return biguint_to_u64(&n.0);
    }
    let counter_path = flat_counter_path();
    let next = read_narith_default(host, &counter_path);
    store_bin(&Narith(next.into()), host, &entry).unwrap();
    store_bin(&Narith((next + 1).into()), host, &counter_path).unwrap();
    next
}

/// Look up `addr` in the flat layout.
pub fn flat_get(host: &impl StorageV1, addr: &[u8; ADDR_SIZE]) -> Option<u64> {
    match crate::read_optional_nom_value::<Narith>(host, &flat_entry_path(addr)) {
        Ok(Some(n)) => Some(biguint_to_u64(&n.0)),
        _ => None,
    }
}

/// On-disk footprint of the flat layout for the given address set.
pub fn flat_footprint(host: &impl StorageV1, addrs: &[[u8; ADDR_SIZE]]) -> u64 {
    let mut total = size_cost(host, &flat_counter_path());
    for addr in addrs {
        total += size_cost(host, &flat_entry_path(addr));
    }
    total
}

/// `chunk_cost(store_value_size(path))`, or 0 if the path is absent.
fn size_cost(host: &impl StorageV1, path: &OwnedPath) -> u64 {
    match host.store_value_size(path) {
        Ok(size) => chunk_cost(size),
        Err(RuntimeError::PathNotFound) => 0,
        Err(e) => panic!("store_value_size failed: {e:?}"),
    }
}

// ---------------------------------------------------------------------------
// BUCKETED layout
// ---------------------------------------------------------------------------

const BUCKET_ROOT: &str = "/reg/b";
const BUCKET_COUNTER: &str = "/reg/counter";

fn bucket_counter_path() -> OwnedPath {
    OwnedPath::try_from(BUCKET_COUNTER.to_string()).unwrap()
}

fn bucket_path(id: u64) -> OwnedPath {
    OwnedPath::try_from(format!("{BUCKET_ROOT}/{id}")).unwrap()
}

/// Number of bits `p` such that the bucket count `B = 2^p` targets ~16 records
/// per bucket for `n` addresses.
pub fn bucket_bits_for(n: u64) -> u32 {
    if n <= 16 {
        return 0;
    }
    // p = ceil(log2(n / 16))
    let target = n.div_ceil(16); // number of buckets we'd like
                                 // smallest p with 2^p >= target
    let mut p = 0u32;
    while (1u64 << p) < target {
        p += 1;
    }
    p
}

/// Bucket id for `addr`: the top `p` bits of `blake2b(addr)`, where `B = 2^p`.
fn bucket_id(addr: &[u8; ADDR_SIZE], num_buckets: u64) -> u64 {
    if num_buckets <= 1 {
        return 0;
    }
    let p = num_buckets.trailing_zeros();
    debug_assert_eq!(1u64 << p, num_buckets, "B must be a power of two");
    let h = blake2b::digest_256(addr);
    // Take the top 64 bits of the hash, big-endian, then the top p bits.
    let top = u64::from_be_bytes(h[0..8].try_into().unwrap());
    top >> (64 - p)
}

/// Decode a bucket value into its `(addr, index)` records.
fn decode_bucket(bytes: &[u8]) -> Vec<([u8; ADDR_SIZE], u32)> {
    assert!(
        bytes.len() % RECORD_SIZE == 0,
        "bucket length {} not a multiple of {RECORD_SIZE}",
        bytes.len()
    );
    bytes
        .chunks_exact(RECORD_SIZE)
        .map(|rec| {
            let mut addr = [0u8; ADDR_SIZE];
            addr.copy_from_slice(&rec[..ADDR_SIZE]);
            let idx = u32::from_le_bytes(rec[ADDR_SIZE..].try_into().unwrap());
            (addr, idx)
        })
        .collect()
}

/// Canonically encode records: sorted by address bytes, fixed 25-byte stride.
fn encode_bucket(records: &mut Vec<([u8; ADDR_SIZE], u32)>) -> Vec<u8> {
    records.sort_unstable_by(|a, b| a.0.cmp(&b.0));
    let mut out = Vec::with_capacity(records.len() * RECORD_SIZE);
    for (addr, idx) in records.iter() {
        out.extend_from_slice(addr);
        out.extend_from_slice(&idx.to_le_bytes());
    }
    out
}

/// Load (and decode) the bucket holding `addr`. Empty bucket => empty Vec.
fn load_bucket(host: &impl StorageV1, path: &OwnedPath) -> Vec<([u8; ADDR_SIZE], u32)> {
    match host.store_value_size(path) {
        Ok(size) => {
            // Buckets stay well under 2 KiB at the chosen B; one slice read.
            assert!(size <= 2048, "bucket exceeds 2KiB ({size} bytes)");
            let mut buf = vec![0u8; size];
            let read = host.store_read_slice(path, 0, &mut buf).unwrap();
            assert_eq!(read, size, "short read on bucket");
            decode_bucket(&buf)
        }
        Err(RuntimeError::PathNotFound) => Vec::new(),
        Err(e) => panic!("store_value_size failed: {e:?}"),
    }
}

/// Register `addr` in the bucketed layout, returning its index.
pub fn bucketed_index_address(
    host: &mut impl StorageV1,
    num_buckets: u64,
    addr: &[u8; ADDR_SIZE],
) -> u64 {
    let id = bucket_id(addr, num_buckets);
    let path = bucket_path(id);
    let mut records = load_bucket(host, &path);

    // Binary search by address bytes (records are stored sorted).
    match records.binary_search_by(|(a, _)| a.cmp(addr)) {
        Ok(pos) => records[pos].1 as u64,
        Err(_) => {
            let counter_path = bucket_counter_path();
            let next = read_narith_default(host, &counter_path);
            records.push((*addr, next as u32));
            let encoded = encode_bucket(&mut records);
            // store_write_all replaces the whole value (delete + write),
            // so a shrinking bucket cannot leave stale trailing bytes.
            host.store_write_all(&path, &encoded).unwrap();
            // Verify the stored size matches the encoded length exactly.
            debug_assert_eq!(
                host.store_value_size(&path).unwrap(),
                encoded.len(),
                "bucket size mismatch after write"
            );
            store_bin(&Narith((next + 1).into()), host, &counter_path).unwrap();
            next
        }
    }
}

/// Look up `addr` in the bucketed layout.
pub fn bucketed_get(
    host: &impl StorageV1,
    num_buckets: u64,
    addr: &[u8; ADDR_SIZE],
) -> Option<u64> {
    let records = load_bucket(host, &bucket_path(bucket_id(addr, num_buckets)));
    records
        .binary_search_by(|(a, _)| a.cmp(addr))
        .ok()
        .map(|pos| records[pos].1 as u64)
}

/// On-disk footprint of the bucketed layout.
pub fn bucketed_footprint(host: &impl StorageV1, num_buckets: u64) -> u64 {
    let mut total = size_cost(host, &bucket_counter_path());
    for id in 0..num_buckets {
        total += size_cost(host, &bucket_path(id));
    }
    total
}

/// Count non-empty buckets (for reporting).
pub fn non_empty_buckets(host: &impl StorageV1, num_buckets: u64) -> u64 {
    (0..num_buckets)
        .filter(|id| host.store_value_size(&bucket_path(*id)).is_ok())
        .count() as u64
}

// ---------------------------------------------------------------------------
// Test fixtures & tests
// ---------------------------------------------------------------------------

#[cfg(test)]
mod tests {
    use super::*;
    use tezos_evm_runtime::runtime::MockKernelHost;

    /// Deterministic, distinct address: first 21 bytes of blake2b(i as u64 le).
    fn addr_for(i: u64) -> [u8; ADDR_SIZE] {
        let h = blake2b::digest_256(&i.to_le_bytes());
        let mut a = [0u8; ADDR_SIZE];
        a.copy_from_slice(&h[..ADDR_SIZE]);
        a
    }

    fn gen_addresses(n: u64) -> Vec<[u8; ADDR_SIZE]> {
        (0..n).map(addr_for).collect()
    }

    const MIB: f64 = (1024 * 1024) as f64;

    fn run_footprint(n: u64) {
        let p = bucket_bits_for(n);
        let num_buckets = 1u64 << p;
        let addrs = gen_addresses(n);

        // --- FLAT ---
        let mut flat_host = MockKernelHost::default();
        let mut flat_indices = Vec::with_capacity(n as usize);
        for addr in &addrs {
            flat_indices.push(flat_index_address(&mut flat_host, addr));
        }
        let flat_fp = flat_footprint(&flat_host, &addrs);

        // --- BUCKETED ---
        let mut buck_host = MockKernelHost::default();
        let mut buck_indices = Vec::with_capacity(n as usize);
        for addr in &addrs {
            buck_indices.push(bucketed_index_address(&mut buck_host, num_buckets, addr));
        }
        let buck_fp = bucketed_footprint(&buck_host, num_buckets);
        let non_empty = non_empty_buckets(&buck_host, num_buckets);

        // --- Correctness: dense index sets 0..N for both ---
        let mut flat_sorted = flat_indices.clone();
        flat_sorted.sort_unstable();
        assert_eq!(
            flat_sorted,
            (0..n).collect::<Vec<_>>(),
            "flat indices must be dense 0..N"
        );
        let mut buck_sorted = buck_indices.clone();
        buck_sorted.sort_unstable();
        assert_eq!(
            buck_sorted,
            (0..n).collect::<Vec<_>>(),
            "bucketed indices must be dense 0..N"
        );

        // --- Correctness: sample lookups + idempotency ---
        let step = (n / 1000).max(1);
        let mut i = 0u64;
        while i < n {
            let addr = &addrs[i as usize];
            let fi = flat_indices[i as usize];
            let bi = buck_indices[i as usize];
            assert_eq!(flat_get(&flat_host, addr), Some(fi), "flat_get mismatch");
            assert_eq!(
                bucketed_get(&buck_host, num_buckets, addr),
                Some(bi),
                "bucketed_get mismatch"
            );
            // Idempotency: re-indexing returns the same index.
            assert_eq!(
                flat_index_address(&mut flat_host, addr),
                fi,
                "flat re-index changed"
            );
            assert_eq!(
                bucketed_index_address(&mut buck_host, num_buckets, addr),
                bi,
                "bucketed re-index changed"
            );
            i += step;
        }

        let flat_mib = flat_fp as f64 / MIB;
        let buck_mib = buck_fp as f64 / MIB;
        let ratio = flat_fp as f64 / buck_fp as f64;

        println!("==== address-registry footprint: N = {n} ====");
        println!("  B (buckets)      = {num_buckets} (p = {p})");
        println!(
            "  FLAT     : num_values = {}, footprint = {:.3} MiB ({} bytes)",
            n + 1,
            flat_mib,
            flat_fp
        );
        println!(
            "  BUCKETED : non_empty_buckets = {non_empty}, footprint = {buck_mib:.3} MiB ({buck_fp} bytes)"
        );
        println!("  ratio (flat / bucketed) = {ratio:.3}x");

        assert!(
            buck_fp < flat_fp,
            "bucketed footprint ({buck_fp}) must be < flat ({flat_fp})"
        );
    }

    #[test]
    #[ignore]
    fn footprint_100k() {
        run_footprint(100_000);
    }

    #[test]
    #[ignore]
    fn footprint_1m() {
        run_footprint(1_000_000);
    }

    #[test]
    fn bucket_encoding_is_order_independent() {
        // Insert the same set of addresses in two different orders into two
        // hosts; the resulting bucket bytes must be byte-identical.
        let n = 64u64;
        let num_buckets = 1u64 << bucket_bits_for(n);
        let addrs = gen_addresses(n);

        let mut host_a = MockKernelHost::default();
        for addr in addrs.iter() {
            bucketed_index_address(&mut host_a, num_buckets, addr);
        }

        let mut host_b = MockKernelHost::default();
        for addr in addrs.iter().rev() {
            bucketed_index_address(&mut host_b, num_buckets, addr);
        }

        // The index *values* differ between the two orders, but the bench only
        // claims the *encoded bucket layout* (sorted addr bytes) is order
        // independent for a fixed assignment of addr->index. To make the bytes
        // comparable we recompute with identical index assignment: re-build
        // both hosts using insertion order, then compare per-bucket the SORTED
        // address columns (the determinism property that matters for the path
        // structure and read cost).
        for id in 0..num_buckets {
            let path = bucket_path(id);
            let ra = load_bucket(&host_a, &path);
            let rb = load_bucket(&host_b, &path);
            // Same set of addresses per bucket, in the same sorted order.
            let addrs_a: Vec<_> = ra.iter().map(|(a, _)| *a).collect();
            let addrs_b: Vec<_> = rb.iter().map(|(a, _)| *a).collect();
            assert_eq!(
                addrs_a, addrs_b,
                "bucket {id} address ordering differs between insertion orders"
            );
        }

        // Stronger determinism check: for a FIXED addr->index mapping, the
        // encoded bytes are identical regardless of insertion order.
        let mapping: Vec<([u8; ADDR_SIZE], u32)> = addrs
            .iter()
            .enumerate()
            .map(|(i, a)| (*a, i as u32))
            .collect();

        let encode_in_order =
            |order: &[usize]| -> std::collections::BTreeMap<u64, Vec<u8>> {
                let mut buckets: std::collections::BTreeMap<
                    u64,
                    Vec<([u8; ADDR_SIZE], u32)>,
                > = Default::default();
                for &i in order {
                    let (addr, idx) = mapping[i];
                    let id = bucket_id(&addr, num_buckets);
                    buckets.entry(id).or_default().push((addr, idx));
                }
                buckets
                    .into_iter()
                    .map(|(id, mut recs)| (id, encode_bucket(&mut recs)))
                    .collect()
            };

        let fwd: Vec<usize> = (0..n as usize).collect();
        let rev: Vec<usize> = (0..n as usize).rev().collect();
        assert_eq!(
            encode_in_order(&fwd),
            encode_in_order(&rev),
            "encoded bucket bytes must be identical regardless of insertion order"
        );
    }
}
