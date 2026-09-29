# NDS vs Irmin storage benchmarks

Micro-benchmarks comparing the raw key-value throughput of the two on-disk
storage backends used (or usable) by the RISC-V PVM:

- **NDS** — the RISC-V *new durable storage*, on-disk RocksDB backend
  (`Octez_riscv_nds_disk`).
- **Irmin** — the irmin-pack context used by the smart-rollup / WASM PVMs
  (`Irmin_context`).

The intent is to grow this into a suite of scenarios; this first scenario
measures a read/write mix on a single database.

## Scenario 1: 50/50 read/write mix

Both backends run the **exact same** generated workload (same keys, same
values, same operation order) on a single database:

1. Populate a fresh database with `--populate` key/value pairs
   (32-byte keys, 32-byte values by default).
2. `commit` and `checkout` fresh, so the timed phase starts from a
   state that was just read back from disk.
3. Run `--ops` operations, split:
   - 50% **reads** of existing keys,
   - 25% **updates** of existing keys,
   - 25% **inserts** of brand new keys.
   A **root hash** is computed every `--hash-every` operations (default
   200000), plus a final one so the reported hash reflects the final state.

Read, update and insert times are accumulated separately, so the report
shows the throughput (ops/second) of each operation kind, plus a combined
write figure. Root hashes are reported as a count with the total and
average time spent hashing — hashing periodically (rather than once at the
end) is closer to how a rollup actually commits state, and it lets the
backends amortise/cache hashing of unchanged subtrees between checkpoints.

## Scenario 2: `erc20` — sustainable throughput vs context size

Models an Etherlink-style EVM chain running ERC-20 transfers, to answer:
*given a context (state) of N keys, how many ops/s (and tx/s) can each
backend sustain once the cost of hashing the state at every block is
included?*

Model / assumptions:

- ~20 storage operations per ERC-20 transfer (`--ops-per-tx`), so the
  10k tx/s target is **200k storage ops/s**.
- A block is cut every 0.5s and needs a root hash, so a block is
  `--block-ops` operations (default 100000 ≈ 0.5s of work at target) plus
  one root hash.
- Each transfer touches existing accounts, so the per-block workload is
  50% reads / 50% updates on a **fixed-size context** (no inserts). This
  isolates the variable we care about — context size — from the hash cost.

For each context size in `--context-sizes`, it populates that many keys,
commits, checks out, runs `--blocks` blocks (a root hash per block), and
reports:

- **raw ops/s** — throughput ignoring hashing,
- **hash avg** — average time of one root hash at that context size,
- **eff ops/s** — `total_ops / (op_time + hash_time)`, the sustainable rate
  *including* hashing overhead,
- **eff tx/s** — `eff ops/s / ops_per_tx`,
- **>=target** — whether eff tx/s meets the 10k tx/s target.

```bash
dune exec src/lib_riscv_nds/benchmarks/main.exe -- --scenario erc20
dune exec src/lib_riscv_nds/benchmarks/main.exe -- --scenario erc20 \
  --context-sizes 100000,1000000,5000000 --blocks 5 --block-ops 100000
```

Example output (one dev machine, seed 0):

```
context     backend                      raw ops/s    hash avg     eff ops/s    eff tx/s  >=target
------------------------------------------------------------------------------------------------
100000      NDS (on-disk / RocksDB)         436.1k      58.7ms        347.2k       17.4k  yes
100000      Irmin (irmin-pack)              398.0k     489.6ms        135.0k        6.7k  NO
500000      NDS (on-disk / RocksDB)         310.6k     554.7ms        114.1k        5.7k  NO
500000      Irmin (irmin-pack)              130.3k    1093.3ms         53.7k        2.7k  NO
1000000     NDS (on-disk / RocksDB)         233.5k     594.3ms         97.8k        4.9k  NO
1000000     Irmin (irmin-pack)               86.2k    1226.1ms         41.9k        2.1k  NO
```

Reading these numbers: root hashing is the binding constraint. Only NDS at a
small (100k) context clears 10k tx/s; once hashing a larger state is folded
in, effective throughput collapses for both backends, and Irmin's per-hash
cost (~2× NDS, and >1s past 500k keys) makes it the more constrained of the
two. **These are illustrative numbers from one machine — re-run on the
target hardware before drawing conclusions.**

### `--commit`: RPC nodes commit every block

An RPC node must **persist** a commit each block, not just compute a hash.
`--commit` replaces the per-block root hash with a full `commit` (persist to
disk + hash). By default it commits every block; pass
`--commit-every-block N` to commit every `N` blocks instead. Each ERC-20 block
is `--block-ops` database operations (default 100000, i.e. 5000 ERC-20
transactions at `--ops-per-tx 20`). This is much heavier and changes the
ranking:

```
context     backend         raw ops/s  commit avg     eff ops/s    eff tx/s  >=target
--------------------------------------------------------------------------------------
100000      NDS               409.5k     536.3ms        128.1k        6.4k  NO
100000      Irmin             179.7k     370.2ms        107.9k        5.4k  NO
500000      NDS               348.2k    1969.9ms         44.3k        2.2k  NO
500000      Irmin              78.3k     951.4ms         44.9k        2.2k  NO
1000000     NDS               224.0k    2937.6ms         29.6k        1.5k  NO
1000000     Irmin              55.6k    1236.3ms         32.9k        1.6k  NO
```

Findings with per-block commits:

- **Neither backend meets 10k tx/s at any context size** — commit cost
  dominates everything.
- **NDS's root-hash advantage does not carry over to commit.** Its RocksDB
  persistence is expensive and grows steeply with context (~0.5s → ~3s from
  100k → 1M keys), overtaking Irmin's commit cost past ~500k keys.
- **Irmin's raw op throughput drops** noticeably in commit mode (e.g. 333k →
  180k ops/s at 100k): after a commit the working tree is flushed, so
  subsequent tree operations lazily reload nodes from the pack store.
- Net effective throughput is roughly comparable between the two once
  committing is included, and both are ~1.5–6k tx/s — far below target.

### `--checkout`: check out the context before each block

A node replaying blocks from disk checks out the committed context before
applying the next block. `--checkout` adds that step (`checkout → ops →
commit` per block); it implies `--commit` since a checkout needs a commit to
target.

```
context     backend    raw ops/s  checkout avg   commit avg    eff ops/s   eff tx/s  >=target
---------------------------------------------------------------------------------------------
100000      NDS          452.7k        4.1ms       505.1ms       137.0k       6.8k  NO
100000      Irmin        185.7k        0.0ms       377.5ms       109.2k       5.5k  NO
500000      NDS          334.1k        4.8ms      2036.6ms        42.7k       2.1k  NO
500000      Irmin         73.9k        0.0ms       984.8ms        42.8k       2.1k  NO
1000000     NDS          217.8k        5.8ms      2934.7ms        29.4k       1.5k  NO
1000000     Irmin         56.2k        0.0ms      1263.8ms        32.9k       1.6k  NO
```

Finding: **checkout is cheap for both backends and does not change the
picture.** NDS checkout is ~4–6ms, Irmin's is effectively free (~microseconds
— a lazy tree from the commit with structural sharing). Both are negligible
next to the commit (~0.4–2.9s), so effective throughput is essentially
unchanged from commit-only mode. The commit remains the sole bottleneck.

(Note: this measures `Registry.checkout`/`Irmin_context.checkout`, which
return a lazy handle to the committed state — cheap. That is distinct from a
full PVM-state load/copy, which for the RISC-V layer2 context is expensive.)

### At scale: 10M keys (checkout + commit, 3 blocks)

```
context     backend    raw ops/s  checkout avg    commit avg    eff ops/s   eff tx/s  >=target
----------------------------------------------------------------------------------------------
10000000    NDS           25.2k       18.1ms     28596.8ms         3.1k        153  NO
10000000    Irmin          3.2k        0.0ms      3851.2ms         2.9k        144  NO
```

The bottleneck **flips** once the state (~10M keys) exceeds the RAM/cache
working set:

- **NDS becomes commit-bound.** Its commit explodes to ~28.6s (≈10× the 1M
  figure) — commit dominates ~88% of block time. Persisting the Merkle tree
  through RocksDB does not scale gracefully to this size.
- **Irmin becomes read/write-bound.** Its per-op throughput collapses to
  ~3.2k ops/s (from 56k at 1M) because operations lazily reload tree nodes
  from the pack store off disk; its commit stays comparatively cheap (~3.9s,
  only ~3× the 1M figure — it writes deltas).
- **Net: both land at ~150 tx/s — ~65× short of the 10k target**, but for
  opposite reasons (NDS: commit; Irmin: raw ops).

This is the regime where disk *does* start to matter (state no longer fits in
cache), unlike the ≤1M sizes. Numbers are from one machine with a bounded
3-block run; treat as indicative.

> Warning: large `--context-sizes` need RAM (keys/values are held in arrays
> and, for Irmin, the whole working tree is in memory). Expect ~hundreds of
> MB per million keys.

## Trace-driven ERC-20 scenario

`--scenario erc20-trace` replays a host-storage-operation trace shaped like an
ERC-20 benchmark block: setup once per block, the transaction trace
`--tx-per-block` times, then block creation once. It mimics Etherlink's
`SafeStorage` block lifecycle by deleting stale `/tmp`, copying
`/evm/world_state` to `/tmp/evm/world_state`, applying block writes under
`/tmp`, then promoting the successful block with a move back to
`/evm/world_state`. The transaction trace cycles through `--accounts` accounts
as senders/receivers and `--contracts` contracts, so large contexts exercise a
wider hot set instead of repeatedly touching the same few paths. The Irmin
backend uses the same durable value layout as the WASM host functions
(`path/@/length` and `path/@/contents/<chunk>` with 512-byte chunks). The NDS
backend maps `/evm/world_state` and `/tmp/evm/world_state` to two separate NDS
databases and implements the SafeStorage copy/promote steps with NDS
`copy_database`/`move_database`, not by iterating over all durable paths.

Example:

```bash
dune exec --profile release src/lib_riscv_nds/benchmarks/main.exe -- \
  --scenario erc20-trace \
  --context-sizes 1000000 \
  --blocks 5 \
  --tx-per-block 5000 \
  --accounts 100000 \
  --contracts 100 \
  --commit \
  --commit-every-block 1
```

## Running

Build and run in the **release** profile for meaningful numbers:

```bash
dune exec --profile release src/lib_riscv_nds/benchmarks/main.exe

# or with options
dune exec --profile release src/lib_riscv_nds/benchmarks/main.exe -- \
  --populate 100000 --ops 1000000 --hash-every 200000 --seed 0
```

### Reusing a large prepared context

To avoid repopulating a large context for every measurement, first prepare it
once in a stable data directory:

```bash
dune exec --profile release src/lib_riscv_nds/benchmarks/main.exe -- \
  --scenario erc20 \
  --context-sizes 1000000 \
  --base-dir /tmp/octez-nds-bench \
  --prepare-only
```

This creates one prepared context per backend under, for example:

```text
/tmp/octez-nds-bench/ctx_1000000/nds
/tmp/octez-nds-bench/ctx_1000000/irmin
```

Then reuse it for timed runs:

```bash
dune exec --profile release src/lib_riscv_nds/benchmarks/main.exe -- \
  --scenario erc20 \
  --context-sizes 1000000 \
  --blocks 5 \
  --block-ops 100000 \
  --commit \
  --commit-every-block 10 \
  --base-dir /tmp/octez-nds-bench \
  --reuse-prepared
```

The reuse metadata records and checks the context size, key size, value size,
and seed. Use the same values for preparation and reuse. Both
`--prepare-only` and `--reuse-prepared` imply `--keep`.

Notes on build profile:

- The NDS Rust core (RocksDB) is always built with `cargo --release`
  (`src/rollup_node_rust_deps/build.sh`), independent of the dune profile.
- The default opam switch has **flambda disabled**, so the release profile's
  `-O3` is a no-op; in practice `dev` and `release` measure within ~2% here.
  Still, prefer `--profile release` so OCaml `assert`s and debug info are off.

Options:

| Option              | Default                | Meaning                                          |
|---------------------|------------------------|--------------------------------------------------|
| `--scenario S`      | `mix`                  | `mix`, `erc20`, or `erc20-trace`                 |
| `--key-size N`      | `32`                   | key size in bytes                                |
| `--value-size N`    | `32`                   | value size in bytes                              |
| `--seed N`          | `0`                    | PRNG seed (reproducible workload)                |
| `--commit`          | off                    | finalize with full disk commits instead of in-memory root hashes |
| `--commit-every-block N` | `1`              | when `--commit` is set, commit every `N` blocks |
| `--checkout`        | off                    | check out the committed context before each commit interval (implies `--commit`) |
| `--base-dir DIR`    | fresh dir in `$TMPDIR` | where the on-disk data is written                |
| `--keep`            | off                    | keep the on-disk data after the run              |
| `--prepare-only`    | off                    | populate, commit, write prepared-context metadata, then stop |
| `--reuse-prepared`  | off                    | skip population and checkout a context prepared by `--prepare-only` |
| `--populate N`      | `100000`               | (`mix`) keys inserted before the commit          |
| `--ops N`           | `1000000`              | (`mix`) operations in the timed phase            |
| `--hash-every N`    | `200000`               | (`mix`) compute a root hash every N operations   |
| `--context-sizes L` | `100000,500000,1000000`| (`erc20`) comma-separated context sizes to sweep |
| `--blocks N`        | `5`                    | (`erc20`) blocks run per context size            |
| `--block-ops N`     | `100000`               | (`erc20`) storage ops per block (5000 ERC-20 tx at `--ops-per-tx 20`) |
| `--ops-per-tx N`    | `20`                   | (`erc20`) storage ops per ERC-20 transfer        |
| `--tx-per-block N`  | `5000`                 | (`erc20-trace`) transaction trace repetitions per block |
| `--accounts N`      | `100000`               | (`erc20-trace`) accounts cycled as senders/receivers |
| `--contracts N`     | `1`                    | (`erc20-trace`) contracts cycled by transactions |

## Caveats

These are first-cut measurements; keep the following in mind when reading
the numbers:

- **Per-operation clock overhead.** To split read vs write throughput out
  of a single interleaved run, each operation is bracketed by two
  `Unix.gettimeofday` calls. This adds a small, backend-independent overhead
  (tens of nanoseconds per op) that slightly deflates the reported rates of
  very fast operations. It is identical for both backends, so the *relative*
  comparison stays fair.
- **Different durability models.** NDS `set` goes through RocksDB, whereas
  Irmin tree operations mutate an in-memory tree and only touch disk on
  `commit`. This is an inherent backend difference, not a benchmark
  artefact — but it means "insert throughput" measures somewhat different
  work in each backend.
- **Hashes are not comparable.** NDS and Irmin use different Merkle schemes,
  so the printed root hashes differ. They are shown only to confirm each
  backend produces a stable hash across runs with the same seed.
