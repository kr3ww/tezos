# Bucketed address-registry — specification

Specification of the durable-storage layout and algorithm implementing
`INDEX_ADDRESS` / `GET_ADDRESS_INDEX` in the Tezos X Michelson runtime, as
contained in this branch. This document is the contract the implementation in
`mir_ctx.rs` (`CtxTrait::index_address` and `CtxTrait::get_address_index`)
satisfies; it is the reference an auditor checks the code against.

## Scope and intent

The address registry is a kernel-internal map `AddressHash → nat` reached
from Michelson code via the two opcodes `INDEX_ADDRESS` (writes, forbidden
in views) and `GET_ADDRESS_INDEX` (read-only, allowed in views). Its purpose
is to let downstream contracts compress addresses into compact integer
indices.

The registry is **global** (one shared instance per Michelson runtime
under `<context>/address_registry/...`) and **append-only** — addresses
are never removed. The receipt stream (`address_registry_diff`) is the
off-chain bridge for any reverse `index → address` need; the kernel
exposes no such direction on-chain by design.

This document specifies the **bucketed** layout introduced by this MR,
which replaces the flat `<context>/address_registry/<addr_hex>` layout of
!21592 with a packed hash-bucketed one to amortise the WASM PVM's 512-byte
chunk floor across many records.

## Storage layout

Two kinds of keys live under `<context>/address_registry/`:

- **Counter** at `.../counter` → `Narith(next_index)`. Shared, monotonic.
- **Bucket values** at `.../b/<bucket_id>` → a packed list of fixed-size
  records.

### Bucket addressing

```
bucket_id = top BUCKET_BITS bits of blake2b(AddressHash::to_bytes_vec(address))
```

with `BUCKET_BITS = 22`, so `NUM_BUCKETS = 2^22 = 4_194_304`.

The hash is over the 21- or 22-byte canonical address (raw
`to_bytes_vec()`), not over the hex-encoded form. The "top bits" choice
makes `bucket_id` uniform for any uniformly distributed address hash.

### Record encoding

Each bucket value is the concatenation of fixed-size **records**:

```
record = addr_bytes (22 bytes, zero-padded) ++ index (4 bytes, little-endian u32)
```

so `RECORD_SIZE = 26`. Records are stored **sorted by `addr_bytes`
ascending**, lexicographic byte order. This ordering is the canonical
serialisation; the bucket value is the byte concatenation of the sorted
records, with no per-record framing, no length prefix, and no padding
between records.

### Why these specific choices

- `BUCKET_BITS = 22` sizes the bucket count for the agreed scale
  hypothesis below (Tezos L1 today + the planned use case ≈ **56 M
  addresses**, so ~13.4 records/bucket at full load).
- 26-byte records are below the 512-byte chunk granularity but
  intentionally **not** a power of two dividing 512. The bucket is
  written/read as a single value, so per-record alignment to the chunk
  boundary is irrelevant — each bucket read is one `store_read_slice`,
  scan/binary-search happens in memory.
- The 22-byte `addr_bytes` field is the **full** canonical address (not a
  hash suffix). Storing the full address makes the disambiguation exact:
  hash-bucket collisions become extra records in the bucket's list, never
  silent wrong answers.

## Invariants

The implementation MUST preserve these guarantees, identical to the flat
layout's observable contract:

1. **Idempotency**: for any address `a`, calling `index_address(a)`
   multiple times returns the same value. Subsequent calls do not write
   storage and do not advance the counter.
2. **Uniqueness**: each `AddressHash` receives exactly one index. The
   entrypoint is stripped before hashing (registry tracks contract
   identity, not call paths), so `KT1…%do` and `KT1…%default` share one
   index.
3. **Dense / no-gaps**: indices are assigned sequentially from `0`. After
   `N` distinct addresses are registered, the set of assigned indices is
   exactly `{0, 1, …, N-1}`.
4. **Determinism**: two nodes seeing the same sequence of
   `index_address` calls produce byte-identical bucket values, because
   records are sorted before being serialised. Insertion order does not
   affect on-disk bytes.
5. **No silent catch of infrastructure failure**: a host I/O error in any
   storage primitive surfaces as `AddressRegistryError::HostError(_)` and
   propagates to the block-abort lane via the established classifier
   chain (`ContractInterpretError` → `TransferError::AddressRegistryAbort`
   → `CracError::BlockAbort`). It is never silently caught by a Solidity
   `try/catch`.
6. **`ForbiddenInView` for `INDEX_ADDRESS`** (writes storage);
   `GET_ADDRESS_INDEX` is allowed in views.

## Algorithm

### `index_address(addr) → nat`

```
1. compute bucket_id, derive the path /address_registry/b/<bucket_id>
2. load_bucket(host, path) → Vec<(addr_22, u32)>   (PathNotFound → empty)
3. binary-search records for addr_22:
     Found(pos): return records[pos].1 as nat       (no write, no counter advance)
     Err(_):     read counter (PathNotFound → 0)
                 attempt counter -> u32   (else fail: AddressRegistryError::HostError)
                 append (addr_22, counter)
                 re-sort by addr_22
                 store_write_all(path, encode_bucket(records))
                 store_bin(counter+1, counter_path)
                 return counter as nat
```

`store_write_all` is used (not `store_write` at offset 0) so a shrinking
or growing bucket replaces the whole value, leaving no stale trailing
bytes.

### `get_address_index(addr) → option nat`

```
1. compute bucket_id and path as above
2. load_bucket → records (PathNotFound → empty → None)
3. binary-search; Found → Some(index), Err → None
```

### `load_bucket`

```
size = store_value_size(path)
  PathNotFound → return empty Vec
  Err(e)       → return AddressRegistryError::HostError(e)
assert size ≤ MAX_BUCKET_BYTES = 2048   (single-host-call cap)
buf = vec![0; size]; store_read_slice(path, 0, &mut buf)
decode_bucket(&buf) → Vec<(addr_22, u32)>
```

The `MAX_BUCKET_BYTES = 2048` assertion is the **explicit failure
boundary** of this PoC; see scale-band §"Hard limit" below.

## Behaviour by scale band

Let `N` = total number of distinct addresses registered, `B = NUM_BUCKETS =
2^22`, `k = N/B` (average records per bucket once filled), `RECORD_SIZE =
26`.

Hash uniformity means each bucket's record count follows a Poisson
distribution with mean `k` once `N ≥ B`. The bands below describe
implementation behaviour, not invariants — invariants hold across all
bands until the hard limit.

### N ≤ B (load < 1) — pre-saturation

- Bucket occupancy: 0 or 1 record on average; per-bucket value ≤ 26 B.
- Each non-empty bucket still costs one 512-byte chunk + per-value tree
  overhead, so on-disk footprint per *non-empty bucket* ≈ flat-layout
  per-entry cost. Bucketing buys nothing in this regime.
- Per-op host calls: `index_address` performs **1** `store_read_slice` + (on
  miss) **2** `store_write` (bucket + counter). `get_address_index`: **1**
  `store_read_slice`.
- All invariants hold.

### B < N ≤ 16·B — sweet spot

- Buckets average `k = N/B` records, ≤ 16. Each bucket value is ≤ 416 B,
  fits in one 512-byte chunk on disk.
- Per-bucket value ≈ k · 26 B; almost all buckets non-empty for `k ≥ 3`
  (P(non-empty) = 1 − e^{−k}).
- Footprint plateaus around `B × (one chunk + tree overhead)` ≈ B × ~805 B,
  ≈ **3.4 GiB at any N in this band**, independent of N. This is the
  designed operating region for the agreed scale hypothesis (see below).
- Per-op cost unchanged in host calls; in-memory scan is `O(log k)` for
  binary-search.

### 16·B < N < ⌊2048 / 26⌋·B = 78·B — graceful degradation

- Bucket size exceeds 512 B; values span 2–4 chunks each.
- `load_bucket` still uses a single `store_read_slice` because bucket
  size ≤ 2048; per-op cost grows roughly linearly in `k` for both the
  Irmin tree node walk and the in-memory scan.
- Footprint grows roughly linearly with N (more chunks per bucket).
- All invariants still hold.

### N ≥ 78·B (≈ 327 M with B = 2^22) — **hard limit (PANIC)**

- A bucket whose size exceeds `MAX_BUCKET_BYTES = 2048` causes
  `load_bucket` to assert and the operation to abort. With the
  `AddressRegistryError` → block-abort routing, this manifests as a
  block-abort, not a silent catchable failure.
- This boundary is **explicit and intentional** for the PoC: it documents
  that the implementation does not handle buckets larger than a single
  host I/O cap. Production would replace this with either a multi-call
  read/write path or a resize (linear hashing / B doubling), neither of
  which this MR implements.

### Agreed scale hypothesis

Tezos L1 mainnet today has ≈ 5.76 M accounts (TzKT, 2026-05-28). The use
case driving this MR is unreleased and is expected to add up to ~50 M
addresses. The chosen `BUCKET_BITS = 22` targets **N ≈ 56 M**: average
~13.4 records/bucket, max ~5σ tail ≈ 32 records → ≈ 832 B/bucket,
comfortably under `MAX_BUCKET_BYTES = 2048`. The implementation is sized
for, and only for, this hypothesis.

## Per-op cost summary

For the sweet-spot band (the design target):

| op | host calls | bucket leaves touched | counter leaves | in-mem work |
|---|---|---|---|---|
| `get_address_index` (hit) | 1 read | 1 chunk + length leaf | 0 | O(log k) bsearch |
| `get_address_index` (miss) | 1 read | 1 chunk + length leaf | 0 | O(log k) bsearch |
| `index_address` (hit) | 1 read | 1 chunk + length leaf | 0 | O(log k) bsearch |
| `index_address` (miss) | 1 read + 2 writes | 1 chunk + length leaf | 1 chunk + length leaf | O(k) re-sort |

(`k` = records in the looked-up bucket; `length leaf` is the WASM PVM's
per-`Chunked_byte_vector` 8-byte length tree leaf.)

Wall-time benchmark in this MR observes ~126 k inserts/s on the real
`CtxTrait::index_address` path at N=56 M against a `MockKernelHost`.

## Error handling

Any host I/O error or decode error in `load_bucket`, `store_value_size`,
`store_read_slice`, `store_write_all`, or counter `store_bin`/read is
wrapped as `AddressRegistryError::HostError(String)`.  Path-encoding errors
from `bucket_path` / `counter_path` are wrapped identically. None of
these error variants is reachable from user input (the address is
typechecked upstream, the path layout uses only bucket ids and a fixed
prefix, `PathNotFound` is mapped to `None` / empty), so promoting them to
the block-abort lane creates no liveness griefing vector.

The kernel counter is read as a `Narith` and narrowed to `u32` for the
fixed record encoding. A counter that would overflow `u32` returns
`AddressRegistryError::HostError("address-registry index overflows u32")` —
also propagated to block-abort. With the hypothesis above (N ≤ 56 M),
`u32` is far from overflow; this is a defensive guard.

`AddressRegistryError` has a second variant, `OutOfGas`, distinct from
`HostError`: it carries an out-of-gas condition raised while a host
implementation charges storage-access gas, and the interpreter routes it
back to `InterpretError::OutOfGas` (a catchable out-of-gas failure) rather
than the block-abort lane. Invariant 5 above concerns `HostError` only —
`OutOfGas` is an ordinary metered failure, not a storage-consistency
abort. This bucketed PoC does not itself charge storage-access gas (see
non-goal 6), so it never constructs `OutOfGas`; the variant exists because
the shared `AddressRegistryError` type is defined by the flat layout.

## Non-goals and explicit divergences from production

The implementation is a PoC focused on validating the footprint
advantage of bucketing against the flat layout under the agreed scale.
The following points are explicitly **out of scope** and would have to be
resolved before merging:

1. **No resize / linear hashing.** `B` is hardcoded at compile time. If
   the global registry total exceeds the hypothesis range (≈ 16·B to
   78·B), per-op cost degrades or — past 78·B — the implementation
   panics. Production would add a resize strategy.
2. **No multi-call overflow path.** `load_bucket` asserts
   `size ≤ MAX_BUCKET_BYTES = 2048`. Production would either grow this
   bound (and adopt chunked reads/writes) or split buckets on overflow.
3. **No per-namespace registry.** A global shared 22-bit bucket space
   means other consumers of the registry contribute to bucket fill. The
   hypothesis assumes the use case dominates; multiple dense users would
   contend.
4. **The 512-byte chunk floor driving the win is WASM-PVM-specific.** On
   a non-chunked durable-storage backend (RISC-V), the flat layout's
   per-value cost collapses and the bucketing advantage shrinks
   accordingly — the optimisation is largely transient under that
   migration hypothesis.
5. **`SafeStorage` interaction was not re-validated** under the new
   read-modify-write pattern. The bucket write (`store_write_all`) and
   the counter write (`store_bin`) are two host operations; the
   batch-revert guarantee is assumed to apply identically to flat and
   bucketed paths.
6. **No storage-access gas metering.** The flat layout charges
   `consume_storage_read/write_milligas` around its per-entry accesses.
   The bucketed path does not: a bucketed op reads/modifies/writes a whole
   bucket (~13 records at the design scale), so the flat per-entry charge
   would understate it, and precise bucket-size metering is production
   work. The footprint benches also run millions of registrations through
   a single gas budget, which per-op metering would exhaust. The flat MIR
   instruction cost (`interpret_cost::INDEX_ADDRESS`) is still charged by
   the interpreter; only the additional durable-storage milligas is
   omitted. Production must meter by bucket read/write size.

## Files

- `etherlink/kernel_latest/tezos_execution/src/context.rs` — `mod
  address_registry` (constants, `bucket_id`, `bucket_path`,
  `counter_path`).
- `etherlink/kernel_latest/tezos_execution/src/mir_ctx.rs` — the
  `CtxTrait::index_address` / `get_address_index` implementation, and the
  `bucket_records` module (record encoding/decoding, `load_bucket`).
