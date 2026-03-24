cop# SQLite Compression for the EVM Node Store: Evaluation Report

## Database under test

Shadownet full snapshot, ~15.5 GB. Both benchmarks use **zstd compression level 3** and 10,000 read queries per RPC type.

---

## Approach 1: sqlite-zstd (column-level transparent compression)

**Library:** [phiresky/sqlite-zstd](https://github.com/phiresky/sqlite-zstd) (Rust, vendored in `src/lib_sqlite_zstd/`)

### How it works

The extension renames the original table to `_<table>_zstd`, adds a dictionary-marker column (`_<col>_dict`), and creates a decompressing view under the original table name with INSTEAD OF triggers for INSERT/UPDATE/DELETE. Compression is applied per-column, per-row. An incremental maintenance function (`zstd_incremental_maintenance`) compresses pending rows in configurable time slices, allowing compression to run alongside normal operation.

Only the targeted BLOB columns are compressed; indexes, metadata, and other columns remain untouched. Index lookups proceed on uncompressed B-tree pages, and decompression happens only when the compressed column is actually read.

### Compression results

#### By column

| Table | Column | Before | After | Ratio |
|-------|--------|-------:|------:|------:|
| transactions | receipt_fields | 2,101 MB | 200 MB | 10.48x |
| transactions | object_fields | 3,252 MB | 977 MB | 3.33x |
| blocks | block | 4,616 MB | 1,308 MB | 3.53x |
| blueprints | payload | 2,266 MB | 1,444 MB | 1.57x |

#### Overall

| Metric | Value |
|--------|-------|
| Compression level | 3 |
| Total time | 257 s |
| Peak RSS | 69 MB |
| DB size before | 15.57 GB |
| DB size after (post-VACUUM) | 5.02 GB |
| **Overall reduction** | **10.55 GB (67.8%)** |

### Read latency impact (cold cache, 10,000 queries each)

| RPC | Before p90 (us) | After p90 (us) | Overhead |
|-----|----------------:|---------------:|---------:|
| eth_getBlockByNumber | 250 | 42 | **-83.2%** |
| eth_getTransactionReceipt | 265 | 168 | **-36.6%** |
| eth_getTransactionByHash | 29 | 42 | +44.8% |
| eth_getBlockReceipts | 208 | 29 | **-86.1%** |
| get_blueprint | 231 | 193 | **-16.5%** |

With a cold cache, most RPCs are **substantially faster** after compression at the p90 level because compressed data occupies fewer disk pages, reducing I/O. `eth_getBlockReceipts` sees an 86% improvement. The only regression is `eth_getTransactionByHash` (+45%), which was already fast before compression (29 us at p90) — its index pages were likely already cached from prior `eth_getTransactionReceipt` calls on the same hashes.

---

## Approach 2: `sqlite_zstd_vfs` (page-level VFS compression)

**Library:** [mlin/sqlite_zstd_vfs](https://github.com/mlin/sqlite_zstd_vfs) (C++)

### How it works

A custom SQLite VFS intercepts all page I/O. Database pages are compressed with zstd and stored as rows in an "outer" SQLite database. Every page read (index nodes, B-tree internals, data pages, freelist pages) goes through decompression; every write goes through compression. The inner database is completely standard SQLite and is unaware of the compression layer.

Compression is performed in a single `VACUUM INTO 'file:output.db?vfs=zstd'` step that creates a new compressed copy of the database.

### Compression results

| Metric | Value |
|--------|-------|
| Compression level | 3 |
| Compression time | 85 s |
| Peak RSS | 108 MB |
| DB size before | 14.50 GB |
| DB size after | 4.93 GB |
| **Overall reduction** | **9.56 GB (66.0%)** |

### Read latency impact (1,000 queries each)

| RPC | Before p90 (us) | After p90 (us) | Overhead |
|-----|----------------:|---------------:|---------:|
| eth_getBlockByNumber | 251 | 958 | **+281.7%** |
| eth_getTransactionReceipt | 7 | 24 | **+242.9%** |
| eth_getTransactionByHash | 9 | 23 | **+155.6%** |
| eth_getBlockReceipts | 234 | 452 | **+93.2%** |
| get_blueprint | 243 | 803 | **+230.5%** |

All RPCs are significantly slower at the p90 level. Every B-tree traversal (index lookups, page splits) must decompress each page along the path. Random point lookups are the worst case because cache hit rates are low.

---

## Side-by-side comparison

All figures at compression level 3.

| | sqlite-zstd (column) | sqlite_zstd_vfs (page) |
|---|---|---|
| **DB size before** | 15.57 GB | 14.50 GB |
| **DB size after** | 5.02 GB | 4.93 GB |
| **Compression ratio** | 67.8% reduction | 66.0% reduction |
| **Compression time** | 257 s | 85 s |
| **Peak RSS** | 69 MB | 108 MB |
| **Read perf p90 (cold cache)** | **-17% to -86%** (faster) | +93% to +282% (slower) |
| **Schema migration** | Required (table rename + views) | None |
| **Query changes** | `CAST(col AS BLOB)` for old TEXT rows | None |
| **Revert to uncompressed** | Manual (decompress rows, drop dict columns, rename tables) | Dump/reload required |
| **WAL mode (read-while-writing)** | Supported | Not supported (EXCLUSIVE locking) |
| **Incremental compression** | Yes (time-sliced maintenance) | No (single VACUUM step) |
| **Platform** | Cross-platform (Rust) | claimed Unix x86-64 only but works on arm |
| **Maturity** | Stable (v0.3.5) | Experimental ("use at own risk") |

---

## Limitations

### `sqlite-zstd`

- **Schema migration**: Renames tables and creates views/triggers. Existing tools or queries that inspect `sqlite_master` may break. Requires switching Caqti types from `string` to `octets` and adding `CAST(col AS BLOB)` to SELECT queries for backward compatibility with pre-migration TEXT rows.
- **Write overhead**: INSERT/UPDATE go through INSTEAD OF triggers, adding latency on the write path.
- **Maintenance window**: Incremental compression must be scheduled. Until rows are compressed, the database is larger (uncompressed + metadata overhead).
- **Dictionary management**: Shared dictionaries are stored in-database;
  corruption of dictionary data makes compressed rows unrecoverable without the
  matching dictionary.
- **Reversibility**: Manual
- **Maturity**: Author states "not production ready", last commit 9 months ago

### `sqlite_zstd_vfs`

- **Read performance**: +111-178% overhead on random point lookups makes it unsuitable for serving live RPC traffic.
- **No WAL mode and EXCLUSIVE locking**: WAL mode allows readers and writers to operate concurrently, which the EVM node relies on (continuous block ingestion while serving RPC reads). sqlite_zstd_vfs cannot use WAL and enforces EXCLUSIVE locking — only one connection at a time, readers included. This is incompatible with the EVM node's connection pool and write-while-reading workload.
- **No incremental compression**: Requires a full `VACUUM INTO` to create the compressed database. Cannot compress new data written after the initial conversion without re-running the full vacuum.
- **Double disk space during compression**: `VACUUM INTO` creates a new copy of the database, so the original (14.5 GB) and the compressed output (4.9 GB) must coexist on disk during the operation — requiring ~19.4 GB of free space to compress a 14.5 GB database.
- **Platform restriction**: Claimed Unix x86-64 only but tested to work on ARM64. Octez supports ARM64 (Docker images, CI).
- **Reversibility**: No built-in conversion back. Requires the VFS extension to be loaded to read the database at all.
- **Maturity**: The author explicitly warns "USE AT YOUR OWN RISK.", last commit
  2 years ago

---

## Conclusion

**sqlite-zstd (column-level) is the better choice for the EVM node store.**

Both approaches achieve comparable space savings (~66-68%) at the same compression level, but they differ drastically in read performance:

1. **Read latency**: `sqlite-zstd` *improves* cold-cache p90 latency by 17-86% because smaller data means fewer disk pages to read. `sqlite_zstd_vfs` *degrades* p90 latency by 93-282% because every page in the I/O path — including index pages — must be decompressed. For a node serving live RPC traffic, this is the decisive factor.

2. **Concurrency**: The EVM node uses WAL mode to read while writing (block ingestion + RPC serving). `sqlite_zstd_vfs` enforces EXCLUSIVE locking and cannot use WAL, making it fundamentally incompatible with this workload.

3. **Incremental operation**: `sqlite-zstd` can compress rows incrementally during low-load periods without interrupting service. `sqlite_zstd_vfs` requires a full `VACUUM INTO` copy of the entire database, which is impractical for a 15 GB+ database that grows continuously and requires double the disk space during the operation.

4. **Portability**: `sqlite_zstd_vfs` is untested on other than x86-64 Unix, while Octez targets multiple platforms including ARM64.

The compression time is longer (257 s vs 85 s) but this is a one-time operation run incrementally in the background.
