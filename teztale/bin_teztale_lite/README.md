# octez-teztale-lite

A minimal P2P observer that records Tezos consensus operations and block
headers in a teztale-compatible SQLite database. Designed for unattended
deployment on a small VPS or edge device — ~250–300 MB RSS in steady state,
single binary, no separate node required.

## What it does

- Joins the Tezos P2P swarm directly (using `lib_p2p`).
- Ingests **block headers**, **pass-0 (consensus) operations included in
  blocks**, and **mempool consensus operations** (the latter is the only
  path for preattestations, which never reach `Operations_for_block`).
  Manager / voting / anonymous operations are silently dropped before
  persistence.
- Persists observations into the same SQLite schema as
  [teztale-server](../bin_teztale_server/) and exposes the same JSON read
  API on `--listen-http`, so existing teztale-API clients work unchanged.
- Fetches baking and attestation rights per level on demand from a
  configured list of trusted L1 RPC endpoints, used to resolve
  `(level, round)` → baker pkh and `(level, slot)` → endorser pkh.
- Periodically scans for missing blocks (expected proposers that didn't
  produce) and populates the `missing_blocks` table.
- Prunes data older than `--retention-days` (default 3) once every 5 min.

## What it deliberately does NOT do

- Validate block, attestation, or any other signatures (see "Security
  model" below).
- Run a prevalidator, chain validator, or context store. None of
  `lib_shell`'s heavy state machinery is instantiated at runtime even
  though `lib_shell` is linked for the `Distributed_db_message` codec.
- Advertise mempool gossip or proactively broadcast operations.  We pull
  mempool ops on demand (see "Good-citizen behaviour") but never push
  unsolicited.
- Execute transactions or compute storage deltas.

## Quick start

```
octez-teztale-lite \
  --network shadownet \
  --data-dir ~/.octez-teztale-lite \
  --db sqlite3:./teztale-lite.sqlite \
  --retention-days 3 \
  --rights-source https://your-trusted-rpc.example
```

See `--help` for all flags. The `--network` argument accepts:
- a built-in network alias (`mainnet`, `shadownet`, etc. — same registry as
  `octez-node --network`),
- or a path to a custom-network JSON file.

`--rights-source` may be passed multiple times; sources are tried in order
on each fetch.

## Security model

**This binary does NOT verify signatures.** Every block header and every
consensus operation we receive is trusted as-is.

### Trust assumption

We trust that peers we exchange messages with have themselves validated the
data they're serving. In a healthy public Tezos network, where the vast
majority of peers are honest, this is reasonable. The chain is signed and
linked by predecessor hash, so a single honest peer is enough for us to
discover the canonical head.

### Attack surface

A coordinated set of dishonest peers could feed us fake block headers
and/or fake attestations. We would record them as if they were real. The
attacker would need to control a large enough share of our peer set to
prevent any honest peer from contradicting them.

### Mitigations

- Run with multiple peers (`--max-connections`, default 15; minimum
  `min_connections` 5).
- Cross-check observations against another monitor instance.
- The `--rights-source` endpoint(s) act as a second trust anchor for
  baker/endorser identities — if a hostile peer claims `(level, round)`
  was baked by some pkh, we look up the proposer from rights and use
  *that* pkh in the DB, so a peer cannot forge identity information.

### Why this trade-off

Full validation would require linking the protocol's `lib_protocol`,
loading a context store, and running block application — that's almost the
entire `octez-node` footprint. The whole point of this binary is to stay
well under 1 GB RSS, which is incompatible with full validation. We trade
signature verification for footprint.

## Memory budget

| Component | Target |
|---|---|
| OCaml runtime + bls12-381 + Caqti | ~150 MB |
| `lib_p2p` (15 peers) | ~30–50 MB |
| In-memory header ring (5 000 entries) + op LRU (10 000 entries) | ~30 MB |
| Rights caches (2 cycles) | ~10 MB |
| SQLite (page cache) | ~30 MB |
| Working set | ~20 MB |
| **Total** | **~250–300 MB RSS** |

This budget is bounded by the LRU/ring sizes (in `main.ml`) and by the
conservative `P2p_limits` overrides in `p2p_observer.ml`. Edit those if
you need to tune.

## Good-citizen behaviour

Although we never advertise gossip proactively, we *do* serve requests from
peers where it's free or cheap (see `router.ml`):

| Request | Behaviour |
|---|---|
| `Get_current_head` | Reply with our latest header + an empty mempool field. |
| `Get_current_branch` | Reply with a sparse locator built from our header ring. |
| `Get_block_headers` | Reply with the headers we have (silent for misses). |
| `Get_predecessor_header` | Reply by walking our header chain. |
| `Get_operations` | Reply from the consensus-op LRU (silent for misses). |
| `Get_operations_for_blocks` | Silent — see below. |
| Everything else | Silent — matches `octez-node`'s behaviour when a resource is absent. |

`Get_operations_for_blocks` is silently dropped because constructing
`Operations_for_block` requires the Merkle inclusion proof over **all four
passes' op-list hashes**, but we deliberately ingest only pass 0. A
silent drop matches the protocol-correct convention used by `octez-node`
when a block is outside its rolling window.

Tezos P2P peer scoring is presently a constant `1.0` (see
`src/lib_p2p_services/peer_metadata.ml:641`), so a leecher is treated
identically to a relayer. If that ever changes, our `Peer_metadata` is
already wired up the same way — we'd revisit our refusal-to-relay policy
then.

## Compatibility caveats vs teztale

The DB schema is byte-identical to teztale-server's. A few fields are
populated differently or left unset because of the P2P-only data source:

- **`nodes` table** always contains exactly one row, with
  `name = "octez-teztale-lite"`. Teztale's multi-source aggregation
  features will see all observations attributed to this single source.
- **`blocks_reception.application_timestamp`** and
  **`validation_timestamp`** are equal (= our local clock when the block
  arrived over P2P). We don't distinguish application from validation; we
  do neither.
- **`operations_reception.errors`** is always `NULL`. We don't validate
  operations.
- **`dal_shard_assignments`** is currently empty. Populating it requires
  pulling shard assignments from the `attestation_rights` RPC and persisting
  them; this is a follow-up.
- **`missing_blocks`** is populated by a periodic scanner that compares the
  in-memory baking-rights cache against the `blocks` table.  Rows are added
  for `(level, round, baker)` tuples where the level is at least 5 blocks
  below head and no block arrived.  When a block later arrives for such a
  level/round, `Router.persist_block` deletes the entry so missing rows
  self-heal.

These caveats do not change the schema or break read-side compatibility with
existing teztale JSON-API clients.

## Operational notes

### Rights-source dependency

The binary depends on at least one reachable `--rights-source` to know the
baker/endorser pkhs. If all sources are unreachable at startup, the binary
keeps running but **does not write to `blocks` or `operations`** until
rights are available (the in-memory caches stay empty, so the `Rights.proposer`
and `Rights.endorser` lookups in `router.ml` return `None` and the inserts
are skipped). It will recover as soon as a source comes back. Header
reception (and the in-memory ring) keeps working throughout.

### Protocol transitions

Round and consensus-op decoding in `decoder.ml` uses byte-level parsing of
the fitness and op-tag bytes, both of which have been stable across
Tenderbake protocols (Ithaca onwards). If a future protocol changes either,
`decoder.ml` must be updated. Symptom: rights are populated but `blocks`
and `operations` tables stop receiving new rows.

### Network identity

The P2P identity is generated once at first start and persisted in
`<data_dir>/identity.json` with proof-of-work 26 (same as `octez-node`).
Subsequent starts reuse it. Delete the file to force regeneration.

## Code map

| File | Purpose |
|---|---|
| `teztale_lite_main.ml` | CLI parsing, bootstrap orchestration. |
| `p2p_observer.ml` | `lib_p2p` wiring; `recv_any` delegate hook. |
| `router.ml` | Inbound message dispatch + good-citizen replies. |
| `header_store.ml` | Bounded ring of recent block headers. |
| `op_store.ml` | LRU of recent consensus operations (Aches). |
| `decoder.ml` | Byte-level fitness-round and consensus-op decoders. |
| `rights.ml` | HTTP rights bootstrap + in-memory caches + polling loop. |
| `db.ml` | SQLite schema setup + insert/prune statements. |
| `pruner.ml` | Periodic retention pruner. |

## JSON read API (optional)

Pass `--listen-http <PORT>` to expose a teztale-compatible JSON read API on
that TCP port, bound to all interfaces. Without the flag the binary runs
headless.

Routes:

| Route | Behaviour |
|---|---|
| `GET /ping` and `GET /health` | Liveness check, returns `200 ok`. |
| `GET /head.json` | Highest level recorded in the DB (`{ "level": N }` or `null`). |
| `GET /<level>.json` | Observations at a single level (`Data.encoding`). |
| `GET /<lo>-<hi>.json` | Observations across a level range (`Data.batch_encoding`). |
| `GET /<lo>-<hi>/available.json` | `[(level, round, has_successor)]` actually stored. |
| `GET /<lo>-<hi>/missing.json` | `[(level, round, baker_pkh, was_observed_later)]` marked missing. |
| `GET /timestamp/<unix_ts>` | Lower/upper levels bracketing a Unix-epoch timestamp. |
| `OPTIONS *` | CORS preflight. |

The serializers used are exactly the ones in `lib_teztale_base.Data`, so
existing teztale dashboards reading these same routes from teztale-server
will read from this binary unchanged.

POST routes (archiver feed, admin, import) from teztale-server are
deliberately not exposed: this binary is its own archiver and does not
accept third-party data feeds.
