# NDS vs Irmin storage benchmarks

Benchmarks comparing two on-disk storage backends usable by the RISC-V PVM:

- **NDS** — the RISC-V new durable storage, on-disk RocksDB backend
  (`Octez_riscv_nds_disk`).
- **Irmin** — the irmin-pack context used by the smart-rollup / WASM PVMs
  (`Irmin_context`).

The benchmark binary supports three scenarios:

- `mix`: synthetic read/update/insert workload on one key-value database.
- `erc20`: synthetic fixed-size ERC-20-like workload.
- `erc20-trace`: trace-shaped Etherlink-style host storage workload.

Use `--profile release` for meaningful timings.

```bash
dune exec --profile release src/lib_riscv_nds/benchmarks/main.exe -- \
  --scenario erc20-trace
```

## Scenario: `mix`

`--scenario mix` generates a reproducible 50/50 read/write workload:

1. populate `--populate` keys;
2. commit and checkout the populated state;
3. run `--ops` operations:
   - reads of existing keys;
   - updates of existing keys;
   - inserts of fresh keys;
4. compute a root hash every `--hash-every` operations.

This is a low-level baseline. It does **not** model Etherlink block execution.

Example:

```bash
dune exec --profile release src/lib_riscv_nds/benchmarks/main.exe -- \
  --scenario mix \
  --populate 100000 \
  --ops 1000000 \
  --hash-every 200000
```

## Scenario: `erc20`

`--scenario erc20` is a synthetic fixed-size workload intended to answer:

> Given a context of N keys, how many ERC-20-like storage operations can each
> backend sustain once block finalization is included?

Assumptions:

- one ERC-20 transfer is modeled as `--ops-per-tx` storage operations;
- one benchmark block is `--block-ops` operations;
- the context size is fixed: transfers update existing keys, they do not grow
  the context;
- finalization is either an in-memory root hash, or a disk commit when
  `--commit` is set.

Example:

```bash
dune exec --profile release src/lib_riscv_nds/benchmarks/main.exe -- \
  --scenario erc20 \
  --context-sizes 100000,1000000 \
  --blocks 5 \
  --block-ops 100000 \
  --commit \
  --commit-every-block 10
```

## Scenario: `erc20-trace`

`--scenario erc20-trace` replays a host-storage-operation trace shaped like an
Etherlink ERC-20 block:

1. setup once per block;
2. transaction trace repeated `--tx-per-block` times;
3. block creation once;
4. block finalization.

The trace models Etherlink's `SafeStorage` lifecycle:

```text
store_delete /tmp
store_copy  /evm/world_state      -> /tmp/evm/world_state
... block execution writes under /tmp/evm/world_state ...
store_move  /tmp/evm/world_state  -> /evm/world_state
```

The transaction trace cycles through `--accounts` accounts as
senders/receivers and through `--contracts` contracts, so larger runs exercise
a configurable hot set instead of repeatedly touching the same few keys.

Backend-specific representation:

- **Irmin** uses the WASM host durable value layout:
  `path/@/length` and `path/@/contents/<chunk>` with 512-byte chunks.
- **NDS** maps `/evm/world_state` and `/tmp/evm/world_state` to two separate
  NDS databases. The SafeStorage copy/promote operations are modeled with
  high-level NDS `copy_database` and `move_database`, not by iterating over all
  durable paths.

Example:

```bash
dune exec --profile release src/lib_riscv_nds/benchmarks/main.exe -- \
  --scenario erc20-trace \
  --context-sizes 1000000 \
  --blocks 100 \
  --tx-per-block 5000 \
  --accounts 100000 \
  --contracts 100 \
  --commit \
  --commit-every-block 60
```

## Block finalization

By default, benchmark blocks are finalized by computing an in-memory root hash.
With `--commit`, finalization performs a full disk commit instead.

`--commit-every-block N` groups benchmark blocks into commit intervals. For
example, `--commit --commit-every-block 60` runs 60 benchmark blocks and then
commits once. Without `--commit`, the same interval controls root-hash
frequency.

`--checkout` checks out the last committed context before each commit interval;
it implies `--commit`.

## Prepared contexts

Large contexts can be prepared once and reused. Both `--prepare-only` and
`--reuse-prepared` imply `--keep`.

Prepare:

```bash
BASE=/tmp/octez-nds-bench

dune exec --profile release src/lib_riscv_nds/benchmarks/main.exe -- \
  --scenario erc20-trace \
  --context-sizes 1000000 \
  --base-dir "$BASE" \
  --prepare-only
```

Reuse:

```bash
dune exec --profile release src/lib_riscv_nds/benchmarks/main.exe -- \
  --scenario erc20-trace \
  --context-sizes 1000000 \
  --blocks 100 \
  --tx-per-block 5000 \
  --accounts 100000 \
  --contracts 100 \
  --commit \
  --commit-every-block 60 \
  --base-dir "$BASE" \
  --reuse-prepared
```

Prepared metadata records the workload parameters and root hash. Reuse fails if
those parameters do not match. The metadata version is bumped when the prepared
layout changes, so old prepared contexts must be regenerated.

## Options

| Option | Default | Meaning |
|--------|---------|---------|
| `--scenario S` | `mix` | `mix`, `erc20`, or `erc20-trace` |
| `--key-size N` | `32` | key size in bytes for synthetic scenarios |
| `--value-size N` | `32` | value size in bytes |
| `--seed N` | `0` | reproducible workload seed |
| `--commit` | off | finalize with disk commits instead of root hashes |
| `--commit-every-block N` | `1` | commit/hash every N benchmark blocks |
| `--checkout` | off | checkout before each commit interval; implies `--commit` |
| `--base-dir DIR` | fresh temp dir | where backend data is written |
| `--keep` | off | keep backend data after the run |
| `--prepare-only` | off | populate and commit initial context, then stop |
| `--reuse-prepared` | off | reuse a context prepared by `--prepare-only` |
| `--populate N` | `100000` | `mix`: keys inserted before timed phase |
| `--ops N` | `1000000` | `mix`: timed operations |
| `--hash-every N` | `200000` | `mix`: synthetic block size |
| `--context-sizes L` | `100000,500000,1000000` | `erc20`/`erc20-trace`: comma-separated context sizes |
| `--blocks N` | `5` | `erc20`/`erc20-trace`: benchmark blocks |
| `--block-ops N` | `100000` | `erc20`: storage ops per block |
| `--ops-per-tx N` | `20` | `erc20`: storage ops per synthetic transfer |
| `--tx-per-block N` | `5000` | `erc20-trace`: trace transactions per block |
| `--accounts N` | `100000` | `erc20-trace`: accounts cycled as senders/receivers |
| `--contracts N` | `1` | `erc20-trace`: contracts cycled by transactions |

## Caveats

- Results depend strongly on the scenario. In particular, `erc20-trace` with
  SafeStorage copy/promote measures different work from the synthetic `erc20`
  scenario.
- NDS and Irmin have different durability models. NDS writes go through
  RocksDB; Irmin tree updates are largely in-memory until commit.
- The NDS trace backend intentionally uses high-level database copy/move for
  `/evm/world_state` ↔ `/tmp/evm/world_state`. This reflects the benchmark's
  current intended NDS mapping; it is not equivalent to iterating over all
  durable paths.
- NDS and Irmin use different Merkle schemes. Printed root hashes are only for
  reproducibility checks, not cross-backend equality.
- Large contexts may need a higher file-descriptor limit, especially for NDS
  checkouts on very large RocksDB-backed contexts:

```bash
ulimit -n 65536
```
