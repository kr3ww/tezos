# Prior art: REQUEST/RESPONSE pull of erasure-coded DA data

> ℹ️ **Point-in-time research input.** Background dossier for the spike; the
> conclusions it fed into are settled in [recommendation.md](recommendation.md)
> (decisions **D1–D4**). Where this doc weighs options or says "candidate /
> leaning," the decision record supersedes it.

How two production data-availability systems implement *targeted peer-pull*
(request/response) of erasure-coded data, as input to adding such a protocol to
the Octez Tezos DAL node. Today the DAL node disseminates only via gossipsub
push (+ amplification); there is no way to fetch a *specific* cell/line from a
*specific* peer. ZODA's per-line repair needs exactly that: the fetch unit is a
cell `(row,col)` or a whole row/column of the encoded square, and the holders of
each row/column are known from a committee assignment.

The two systems studied:

1. **[Ethereum PeerDAS](https://eips.ethereum.org/EIPS/eip-7594)** (EIP-7594,
   "Fulu" fork) — `DataColumnSidecarsByRoot` / `DataColumnSidecarsByRange` over
   libp2p req/resp, with deterministic custody advertised in discv5 ENRs.
2. **[Celestia `shrex`](https://github.com/celestiaorg/celestia-node/blob/b4738cb8df15ef04b0b2fe115e2587dc3902dc5f/share/shwap/p2p/shrex/doc.go)**
   (share exchange) — `shrex/eds`, `shrex/nd`, `shrex/sample`, `shrex/row`
   libp2p req/resp protocols, a `shrexsub` floodsub notification channel, and a
   DHT-rendezvous peer manager.

Both confirm the same high-level architecture we are missing: **gossip is the
push/notification plane; a separate libp2p request/response protocol is the
targeted pull plane; and a discovery layer maps "who holds what" so pulls go to
the right peer.**

---

## 1. Ethereum PeerDAS (EIP-7594 / Fulu)

PeerDAS extends each blob row with 1-D Reed–Solomon coding into a matrix of
`NUMBER_OF_COLUMNS = 128` columns. The data matrix has up to `MAX_BLOBS_PER_BLOCK`
rows; each **column** spans one cell from every row. The unit of custody,
gossip, and req/resp is the **whole column** (`DataColumnSidecar`), not the
individual cell. (Notably, PeerDAS deliberately does *not* assign row custody —
see the [FAQ in `das-core.md`](https://github.com/ethereum/consensus-specs/blob/v1.6.1/specs/fulu/das-core.md). This is the opposite of ZODA, where we must verify
the orthogonal dimension and therefore care about both rows and columns.)

### 1.1 Transport

- libp2p req/resp streams ([Fulu p2p-interface](https://github.com/ethereum/consensus-specs/blob/v1.6.1/specs/fulu/p2p-interface.md)),
  protocol IDs `/eth2/beacon_chain/req/data_column_sidecars_by_root/1/` and
  `.../data_column_sidecars_by_range/1/`.
- Encoding `ssz_snappy`. A response is a sequence of `response_chunk`s, each
  prefixed by a **single-byte result code** (`0` Success, `1` InvalidRequest,
  `2` ServerError, `3` ResourceUnavailable; `[4,127]` reserved; `>=128`
  app-specific). Only the **last** chunk may carry a non-zero error code — the
  stream terminates on first error.
- Gossip plane is separate: 128 `data_column_sidecar_{subnet_id}` gossipsub
  topics, one column → one subnet via `compute_subnet_for_data_column_sidecar`.

### 1.2 Request / response message formats

`DataColumnSidecarsByRoot` request — a list of (block root, column-set) pairs:

```python
class DataColumnsByRootIdentifier(Container):
    block_root: Root
    columns: List[ColumnIndex, NUMBER_OF_COLUMNS]     # which columns, for this root
# request = List[DataColumnsByRootIdentifier, MAX_REQUEST_BLOCKS_DENEB]
```

`DataColumnSidecarsByRange` request — a slot window + column-set:

```python
(start_slot: Slot, count: uint64, columns: List[ColumnIndex, NUMBER_OF_COLUMNS])
```

Both responses are `List[DataColumnSidecar, compute_max_request_data_column_sidecars()]`.
A `DataColumnSidecar` carries the whole column plus self-verifying proofs:

```python
class DataColumnSidecar(Container):
    index: ColumnIndex
    column: List[Cell, MAX_BLOB_COMMITMENTS_PER_BLOCK]       # one cell per blob/row
    kzg_commitments: List[KZGCommitment, ...]
    kzg_proofs: List[KZGProof, ...]                          # per-cell KZG proofs
    signed_block_header: SignedBeaconBlockHeader
    kzg_commitments_inclusion_proof: Vector[Bytes32, KZG_COMMITMENTS_INCLUSION_PROOF_DEPTH]
```

The receiver verifies each chunk *before consuming the next*:
`verify_data_column_sidecar` (well-formedness), the inclusion proof
(commitments are in the block header), and the per-cell KZG proofs against the
commitments. **The proofs make every served chunk independently verifiable — no
trust in the serving peer.** This is the key property we want for ZODA cells/lines.

### 1.3 Limits

- `compute_max_request_data_column_sidecars() = MAX_REQUEST_BLOCKS_DENEB *
  NUMBER_OF_COLUMNS` — the per-request item ceiling (request granularity is
  multi-block × multi-column in one shot).
- `MAX_PAYLOAD_SIZE = 10 MiB` per uncompressed RPC chunk.
- `MAX_CONCURRENT_REQUESTS = 2` concurrent streams per protocol ID per peer
  (requester-side); responders MAY penalise peers exceeding it.
- By-range response MUST be `<= count * NUMBER_OF_COLUMNS`; items MUST be sent
  in `(slot, column_index)` order; slots with no data are skipped.

### 1.4 Rate-limiting / DoS

- Recommended responder strategy (from [phase0 `p2p-interface.md`](https://github.com/ethereum/consensus-specs/blob/v1.6.1/specs/phase0/p2p-interface.md)): a **two-level
  token / leaky bucket — per-peer limit + global limit**, with a token cost both
  for the request itself *and* per response chunk (so you are protected against
  both many small requests and few huge ones). Per-chunk granularity is
  preferred over per-request.
- A rate-limiting responder **withholds chunks until capacity is available — it
  MUST NOT error or close the stream while rate-limiting**. To the requester,
  rate-limiting is indistinguishable from a slow peer, so the requester just
  applies its normal timeout/failover.
- Serve-range bound: peers only need to serve the recent epoch window
  (`MIN_EPOCHS_FOR_DATA_COLUMN_SIDECARS_REQUESTS`); out-of-range requests get
  `ResourceUnavailable` and MAY be descored.

### 1.5 Error / timeout handling

- Requester-side timeout-and-failover: send to a second peer if the first does
  not respond promptly; reset the first if the second answers faster; reward
  fast peers in peer scoring. (No fixed retry count in the spec — it is a
  client policy.)
- `ResourceUnavailable` (3) means "I don't have it / out of my range"; an empty
  response is legal.

### 1.6 Custodian discovery — the central mechanism

This is the part most relevant to "holders known from a committee assignment":

- Columns are bucketed into `NUMBER_OF_CUSTODY_GROUPS = 128` custody groups
  (here 1 column per group). A node custodies at least `CUSTODY_REQUIREMENT = 4`
  groups and serves every column in them.
- Each node advertises a single integer in its **discv5 ENR** under key
  **`cgc`** (custody group count). From `(node_id, cgc)` *anyone* can recompute
  exactly which columns that node holds — **no per-column advertisement needed**:

  ```python
  groups  = get_custody_groups(node_id, cgc)            # pseudo-random, public, deterministic
  columns = flatten(compute_columns_for_custody_group(g) for g in groups)
  ```

  `get_custody_groups` hashes `node_id`(+1, +2, …) mod 128 until it has `cgc`
  distinct groups. Increasing `cgc` *extends* the set (stable prefix), so a node
  that under-advertises is still correct for a subset.
- So discovery = "walk discv5, read each peer's `node_id` and `cgc`, locally
  derive its column set, dial peers that cover the columns you need." A
  super-full node sets `cgc = NUMBER_OF_CUSTODY_GROUPS` (custodies everything).
- Custody is currently **static** (not rotated per slot) to give a stable
  serving backbone; the ENR also carries `eth2`/`nfd` fork-digest fields for
  network/fork matching.

### 1.7 Reconstruct → re-seed / cross-seed

- Trigger: once a node holds **≥ 50% of columns** it SHOULD reconstruct the full
  matrix (`recover_matrix`, which runs 1-D RS recovery per row). Nodes MAY apply
  a **random delay** before reconstructing, both to let more columns arrive and
  to **desynchronise reconstruction across nodes** (CPU-load smoothing).
- After reconstructing a column the node MUST expose it "as if received over the
  network": if subscribed to that column's subnet it gossips the
  `DataColumnSidecar` to mesh neighbours; otherwise it still advertises
  availability. It MAY then drop columns outside its own custody.
- A node keeps a *matrix view* and can cross-seed in either direction (have rows
  → fill columns, and vice versa) — this is the row/column duality ZODA also has.

---

## 2. Celestia `shrex` (share exchange) + DAS networking

Celestia erasure-codes block data into a 2-D Reed–Solomon **Extended Data Square
(EDS)**: an `k×k` original square is extended to `2k×2k`; rows and columns are
independent codewords (true 2-D, like ZODA). Light nodes sample random cells;
bridge/full nodes store and serve. `shrex` runs on a **separate libp2p network**
("halo") from consensus.

### 2.1 The protocol family (req/resp + a notification pubsub)

From `share/shwap/p2p/shrex/doc.go`, recently **unified under one protocol
string `/shrex/v0.1.0/`** with a per-request-type suffix. The request registry
([`request.go`](https://github.com/celestiaorg/celestia-node/blob/b4738cb8df15ef04b0b2fe115e2587dc3902dc5f/share/shwap/p2p/shrex/request.go)) gives the granularity menu — this is the most instructive list
for us because it spans *every* granularity:

| Request type (`shwap.*ID`) | Fetch unit | Granularity |
|---|---|---|
| `SampleID` | one **cell `(row,col)`** | **single cell** — `SampleCoords{Row,Col}` |
| `RowID` | one **whole row** of the EDS | line |
| `EdsID` | the entire (original) data square | full block (server ships ODS, client re-extends) |
| `NamespaceDataID` | all shares in a namespace | app-level range |
| `RangeNamespaceDataID` | a share range within a namespace | app-level range |

- `shrexsub` is a **floodsub pubsub** that only broadcasts the *event* "new EDS
  available (datahash, height)" — it is the notification/discovery feeder, **not**
  a data-transfer channel. Mirrors PeerDAS's gossip-notify + req/resp-fetch split.
- Each request type is its own libp2p protocol ID:
  `ProtocolID(networkID, reqName)` → `/<net>/shrex/v0.1.0/<reqName>`.

### 2.2 Wire shape (request.go, [server.go](https://github.com/celestiaorg/celestia-node/blob/b4738cb8df15ef04b0b2fe115e2587dc3902dc5f/share/shwap/p2p/shrex/server.go), pb/shrex.proto)

Deliberately minimal and stream-oriented:

1. Client opens a stream, writes the request ID (each `*ID` implements
   `io.WriterTo`/`ReaderFrom` — a fixed-size binary key like
   [`SampleID = RowID(height+row) ++ col`](https://github.com/celestiaorg/celestia-node/blob/b4738cb8df15ef04b0b2fe115e2587dc3902dc5f/share/shwap/sample_id.go)).
2. Server reads+validates the ID, looks up the block by **height**
   (`store.GetByHeight`), and writes a one-field protobuf status:
   `Response{ Status: OK | NOT_FOUND | INTERNAL | INVALID }`.
3. On `OK` the **share data + proofs stream straight out as raw bytes**
   (`io.Copy(stream, ResponseReader(...))`) — no per-item framing; the response
   size is computed up front (`ResponseSize(edsSize)`) so memory can be reserved.

**Batched multiproofs:** the namespace/row paths return many shares under a
*single* NMT range proof — `tree.ProveRange(from, from+count)` produces one
inclusion proof covering a contiguous run of shares in a row, instead of one
proof per share ([`row_namespace_data.go`](https://github.com/celestiaorg/celestia-node/blob/b4738cb8df15ef04b0b2fe115e2587dc3902dc5f/share/shwap/row_namespace_data.go)). This is exactly the
"several `(r,·)` cells under shared paths" batching we want for ZODA lines.

### 2.3 Discovery — full-node discovery + peer manager

Two cooperating layers (`share/shwap/p2p/discovery/` and `.../shrex/peers/`):

- **DHT rendezvous discovery** ([`discovery/dht.go`](https://github.com/celestiaorg/celestia-node/blob/b4738cb8df15ef04b0b2fe115e2587dc3902dc5f/share/shwap/p2p/discovery/dht.go), [`discovery.go`](https://github.com/celestiaorg/celestia-node/blob/b4738cb8df15ef04b0b2fe115e2587dc3902dc5f/share/shwap/p2p/discovery/discovery.go)): full/bridge
  nodes **advertise** under a topic tag on a Kademlia DHT
  (`ProtocolPrefix("/celestia/<prefix>")`); light nodes `FindPeers` on that tag
  to get a pool of nodes that serve shares. `findPeersTimeout = 1 min`,
  `retryTimeout = 1 s` between advertise/discover attempts. A `limitedSet`
  caps how many discovered peers are retained.
- **Peer manager** ([`peers/doc.go`](https://github.com/celestiaorg/celestia-node/blob/b4738cb8df15ef04b0b2fe115e2587dc3902dc5f/share/shwap/p2p/shrex/peers/doc.go), `manager.go`): the smarter, height-aware
  layer. It listens to `shrexsub` (who just gossiped a valid EDS notification)
  *and* the header subscription, and **pools peers by datahash/height** — i.e.
  "these peers announced they have this block." `Peer(ctx, hash, height)`
  returns a peer via **round-robin** (different peer each call → spreads load
  and dedups). If no announce-derived peer is known, it **falls back to the
  DHT-discovered full-node pool**. It blacklists peers that gossip invalid
  shares and garbage-collects stale ones.

Note: unlike PeerDAS, Celestia does **not** have a deterministic "this node_id
holds these cells" function. Holder knowledge is *announcement-driven*
(shrexsub) + *DHT-advertised*, not derivable. **ZODA is closer to PeerDAS here:
the committee assignment makes holders deterministically known.**

### 2.4 Rate-limiting / DoS (rate_limit.go, limits.go, server.go)

A notably thorough two-mechanism model worth copying:

- **Per-IP token bucket** ([`rate_limit.go`](https://github.com/celestiaorg/celestia-node/blob/b4738cb8df15ef04b0b2fe115e2587dc3902dc5f/share/shwap/p2p/shrex/rate_limit.go), libp2p `x/rate`): sustained
  `85 req/s` per peer IP, burst `256` — sized to *one full DAS round* (16 DAS
  workers × 16 samples). Applied globally across all shrex types; on exceed the
  server does `stream.ResetWithError(StreamRateLimited)`. Cheap `SampleID`
  floods are the main threat the bucket targets; expensive `EdsID`/`RowID` are
  bounded more tightly by memory cost.
- **libp2p resource-manager limits** ([`limits.go`](https://github.com/celestiaorg/celestia-node/blob/b4738cb8df15ef04b0b2fe115e2587dc3902dc5f/share/shwap/p2p/shrex/limits.go)), two-tier:
  - *Protocol scope* — per request-type, per-peer **stream-count** caps
    (`SampleID:256`, `RowID/ND:16`, `EdsID:8`), enforced cheaply at stream
    creation before the handler runs.
  - *Service scope* — global stream + **memory** budget for the whole `shrex`
    service; `ReserveMemory(ResponseSize(edsSize))` inside the handler reserves
    exactly the response size before reading, rejecting if the budget is gone.
  - Global caps **autoscale with RAM**; per-peer caps are fixed (fairness).
    Per-peer service cap is capacity-derived so ≥ `minSimultaneousPeers = 4`
    peers can always be served in parallel.
- **Timeouts** ([`params.go`](https://github.com/celestiaorg/celestia-node/blob/b4738cb8df15ef04b0b2fe115e2587dc3902dc5f/share/shwap/p2p/shrex/params.go)): server read 5 s / write 1 min / handle 1 min;
  client read 2 min / write 5 s. A `RecoveryMiddleware` wraps every handler to
  catch panics.

### 2.5 Retry / failover / backoff ([shrex_getter/shrex.go](https://github.com/celestiaorg/celestia-node/blob/b4738cb8df15ef04b0b2fe115e2587dc3902dc5f/share/shwap/p2p/shrex/shrex_getter/shrex.go))

The getter loops over peers with explicit per-error feedback to the peer manager
— a clean dedup/backoff model:

- `defaultMinAttemptsCount = 3`, `defaultMinRequestTimeout = 1 min`;
  `CtxWithSplitTimeout` shrinks the per-attempt deadline as attempts run out.
- Each attempt gets a fresh peer from the manager and reports an outcome that
  controls whether/when the peer is reused:
  - success → `ResultNoop`;
  - `ErrInvalidResponse` (bad proof / bad data) → **`ResultBlacklistPeer`**
    (peer removed — it lied);
  - timeout / `ErrNotFound` / `ErrResourceExhausted` (overloaded) →
    **`ResultCooldownPeer`** (peer put on a cooldown so the manager won't hand
    it out again until it recovers, then immediately try the next peer).
- `discovery/backoff.go` provides a `backoffConnector` so the discovery layer
  doesn't hammer the same addresses.

### 2.6 Reconstruction roles

- **Light nodes**: sample only (random cells via `SampleID`); never reconstruct.
- **Full / bridge nodes**: store the EDS and **serve** all granularities; they
  reconstruct the full square from sampled/received shares when needed (2-D RS
  via `rsmt2d`) and re-seed. Bridge nodes additionally bridge from the consensus
  network into the halo network. (The `recovery.go` in the shrex package is just
  a panic-recovery middleware — actual square recovery lives in `share/eds` /
  `rsmt2d`, not in the wire protocol.)

---

## 3. Comparison dossier

| Dimension | PeerDAS (EIP-7594) | Celestia `shrex` |
|---|---|---|
| **Code dimensionality** | 1-D RS per row; matrix of 128 **columns** | 2-D RS (EDS); rows *and* columns independent |
| **Push plane** | gossipsub, 128 `data_column_sidecar_*` topics | `shrexsub` floodsub — *notification only* (datahash/height) |
| **Pull plane** | libp2p req/resp, 2 protocols (by-root, by-range) | libp2p req/resp, one protocol string, suffix per type |
| **Request granularity** | whole **column** (single or batched over roots/slots) | **cell** (`SampleID`), **row** (`RowID`), full square (`EdsID`), namespace / range |
| **Self-verifying chunks** | yes — per-cell KZG proof + commitments-inclusion proof in every sidecar | yes — NMT inclusion / range proofs travel with shares |
| **Multi-item batching** | list of column-sets across multiple block roots in one request; ordered chunk stream | minimal: 1 ID → status + raw byte stream; **batched NMT *range* proof** covers many shares under one proof |
| **Discovery: who holds what** | **deterministic** from discv5 ENR `cgc` + `node_id` (`get_custody_groups`) — recomputable by anyone, no per-item advertisement | **announcement-driven**: `shrexsub` + header sub pool peers by datahash/height; DHT-rendezvous full-node pool as fallback |
| **Peer selection** | dial peers whose derived custody covers needed columns; client-side timeout failover | peer-manager round-robin per datahash; blacklist / cooldown feedback |
| **Rate-limit / DoS** | two-level token bucket (per-peer + global), per-chunk cost; withhold-don't-error; serve-range bound; `MAX_CONCURRENT_REQUESTS=2` | per-IP token bucket (85 r/s, burst 256) + rcmgr two-tier (protocol stream caps + service memory reservation, RAM-autoscaled); per-type per-peer stream caps |
| **Errors** | 1-byte result code per chunk (`ResourceUnavailable` for missing/out-of-range) | one protobuf `Status` then raw stream; `Blacklist` vs `Cooldown` outcome routing |
| **Who reconstructs** | any node with ≥50% columns (random-delayed) | full / bridge nodes (2-D RS via rsmt2d); light nodes never |
| **Re-seed after reconstruct** | expose reconstructed column to gossip subnet / advertise availability; cross-seed row↔column | full/bridge re-serve via shrex; bridge re-gossips notification |
| **Custody rotation** | static (stable backbone); rotation deferred | n/a (announcement-based) |

---

## 4. Patterns to borrow / pitfalls for a Tezos DAL pull protocol

Mapping the above onto ZODA repair (fetch unit = cell `(row,col)` or whole
row/column; holders known from the committee assignment).

### Patterns to borrow

1. **Two planes, cleanly split.** Keep gossipsub as the push/notify plane and
   add a *separate* req/resp protocol as the pull plane (both systems do this).
   Do not try to bolt cell-pull onto the gossip mesh. This matches spike
   candidate-path #1 (new req/resp on the DAL transport) and #2 (`lib_requester`
   as the pull engine) — `lib_requester` already gives the per-key fetch + retry
   + timeout loop that PeerDAS leaves "to the client" and that shrex hand-rolls
   in `shrex_getter`.

2. **Deterministic custodian derivation — we already have it.** PeerDAS's `cgc`
   trick (anyone derives a peer's column set from public inputs) is exactly what
   the ZODA **committee assignment** gives us *for free*: the holders of each
   row/column are known, so we can dial the right peer directly instead of
   announcement-driven pooling (Celestia's weaker model). Borrow PeerDAS's
   model, not Celestia's — but keep Celestia's DHT/announce pool as a *fallback*
   when assigned holders are unreachable.

3. **Self-verifying response units.** Every served cell/line must carry its own
   proof so the requester never trusts the serving peer (PeerDAS per-cell KZG +
   inclusion proof; shrex NMT proofs). For ZODA this is the Merkle/commitment
   opening of the cell against the row/column commitment. **Verify each chunk
   before requesting the next**, and route a bad-proof peer to a *blacklist*
   outcome (shrex `ResultBlacklistPeer`) — distinct from a *cooldown* (slow /
   missing / overloaded).

4. **Batched multiproofs.** Borrow shrex's NMT *range* proof: when fetching many
   `(r,·)` cells of one line, return them under **one** range/multiproof rather
   than per-cell proofs. PeerDAS's per-request list-of-(root, index-set) also
   shows the request side: let one request name a *set* of cells/lines, and the
   response be an ordered, chunked stream. Size the response up front so memory
   can be reserved (shrex `ResponseSize` + `ReserveMemory`).

5. **Cooldown vs blacklist feedback, and round-robin dedup.** The
   `shrex_getter` loop (3 attempts, split timeout, per-error outcome) is a
   ready-made template for "stop every follower of a missing line from pulling
   the same peer at once": round-robin across the assigned holders, put
   timed-out/overloaded peers on **cooldown**, blacklist only proven liars.

6. **Rate-limit by withholding, not erroring (responder side).** PeerDAS's rule
   — a rate-limited responder delays chunks but does not close/error — keeps the
   requester logic simple (slow == rate-limited == handled identically). Pair
   with a **two-level token bucket (per-peer + global)** and a per-request memory
   reservation (shrex rcmgr). `lib_p2p` currently has neither, so this is
   net-new regardless of chosen path.

7. **Random-delayed reconstruction to desynchronise CPU.** PeerDAS's
   random-delay-before-reconstruct directly applies: when many DAL nodes detect
   the same missing line, a jittered delay both lets the line arrive on its own
   and prevents a thundering-herd of simultaneous reconstructions/pulls.

### Pitfalls / gaps specific to our setting

- **Request↔response correlation, timeouts, retries do not exist in
  `lib_p2p`** (noted in the spike README). Both reference systems rely on
  libp2p's stream multiplexing + per-stream deadlines for this; the Octez DAL
  transport will need an explicit request-id / per-peer pending-request table,
  or the `lib_requester` adapter, before any of the above patterns are usable.

- **Row/column duality is a *requirement* for us, not optional.** PeerDAS
  explicitly *declines* row custody (its FAQ: rollups can't predict their row;
  reconstruction needs only columns). ZODA must verify the *orthogonal*
  dimension (the AND of the proximity test, per design §3), so the pull protocol
  must support fetching **cells of a column to rebuild a row** (and vice-versa) —
  i.e. we need shrex-style `SampleID` *(cell)* granularity, which PeerDAS lacks.
  Take granularity design from shrex (cell + row), holder-discovery from PeerDAS.

- **Don't let "availability = serve one dimension" hide a verification gap.** A
  holder can satisfy availability by serving whole columns while never serving
  the rows a validator must verify; the pull protocol must therefore reliably
  fetch *individual cells from the orthogonal dimension* even when no peer offers
  the whole line. This is the precise reason cell-granularity pull is mandatory.

- **Dedup at the request layer, not just the peer layer.** Round-robin spreads
  load across holders but does not stop *one node* from issuing duplicate
  in-flight requests for the same cell/line; `lib_requester` already deduplicates
  concurrent fetches of the same key — a strong argument for path #2.

- **Static vs assignment-driven custody.** PeerDAS keeps custody static for a
  stable backbone and warns that rotation must be slow (≈ pruning period). The
  ZODA committee assignment rotates per level/epoch, so the "who holds what"
  table is *more* dynamic than either reference system — discovery/connection
  churn and backoff (Celestia `backoffConnector`) will matter more for us.

---

## Sources

### PeerDAS (Ethereum, EIP-7594 / Fulu)

- EIP-7594 (PeerDAS): <https://eips.ethereum.org/EIPS/eip-7594>
- Consensus specs, Fulu **p2p-interface** (req/resp `DataColumnSidecarsByRoot` /
  `ByRange`, `DataColumnsByRootIdentifier`, ENR `cgc`/`nfd`, limits):
  <https://github.com/ethereum/consensus-specs/blob/v1.6.1/specs/fulu/p2p-interface.md>
- Consensus specs, Fulu **das-core** (`DataColumnSidecar`, `get_custody_groups`,
  `compute_columns_for_custody_group`, custody, reconstruction & cross-seeding):
  <https://github.com/ethereum/consensus-specs/blob/v1.6.1/specs/fulu/das-core.md>
- Consensus specs, **phase0 p2p-interface** (result codes, `MAX_PAYLOAD_SIZE`,
  `MAX_CONCURRENT_REQUESTS`, two-level token-bucket rate-limiting strategy):
  <https://github.com/ethereum/consensus-specs/blob/v1.6.1/specs/phase0/p2p-interface.md>

### Celestia `shrex`

- Package overview:
  <https://github.com/celestiaorg/celestia-node/blob/b4738cb8df15ef04b0b2fe115e2587dc3902dc5f/share/shwap/p2p/shrex/doc.go>
- Request registry / granularities (`SampleID`, `RowID`, `EdsID`,
  `NamespaceDataID`, `RangeNamespaceDataID`):
  <https://github.com/celestiaorg/celestia-node/blob/b4738cb8df15ef04b0b2fe115e2587dc3902dc5f/share/shwap/p2p/shrex/request.go>
- Server (handler, status protobuf, memory reservation, panic recovery):
  <https://github.com/celestiaorg/celestia-node/blob/b4738cb8df15ef04b0b2fe115e2587dc3902dc5f/share/shwap/p2p/shrex/server.go>
- Rate limiter (per-IP token bucket, 85 r/s / burst 256):
  <https://github.com/celestiaorg/celestia-node/blob/b4738cb8df15ef04b0b2fe115e2587dc3902dc5f/share/shwap/p2p/shrex/rate_limit.go>
- Resource-manager limits (two-tier protocol/service caps, RAM autoscale):
  <https://github.com/celestiaorg/celestia-node/blob/b4738cb8df15ef04b0b2fe115e2587dc3902dc5f/share/shwap/p2p/shrex/limits.go>
- Params / timeouts:
  <https://github.com/celestiaorg/celestia-node/blob/b4738cb8df15ef04b0b2fe115e2587dc3902dc5f/share/shwap/p2p/shrex/params.go>
- `SampleID` = `(row,col)` cell coordinates:
  <https://github.com/celestiaorg/celestia-node/blob/b4738cb8df15ef04b0b2fe115e2587dc3902dc5f/share/shwap/sample_id.go>
- Batched NMT range proof for namespace shares (`ProveRange`):
  <https://github.com/celestiaorg/celestia-node/blob/b4738cb8df15ef04b0b2fe115e2587dc3902dc5f/share/shwap/row_namespace_data.go>
- Peer manager (announce-driven pool, round-robin, blacklist/GC):
  <https://github.com/celestiaorg/celestia-node/blob/b4738cb8df15ef04b0b2fe115e2587dc3902dc5f/share/shwap/p2p/shrex/peers/doc.go>
- Full-node discovery (DHT rendezvous, advertise/find):
  <https://github.com/celestiaorg/celestia-node/blob/b4738cb8df15ef04b0b2fe115e2587dc3902dc5f/share/shwap/p2p/discovery/discovery.go>,
  <https://github.com/celestiaorg/celestia-node/blob/b4738cb8df15ef04b0b2fe115e2587dc3902dc5f/share/shwap/p2p/discovery/dht.go>
- Getter retry/failover loop (attempts, split timeout, cooldown vs blacklist
  outcomes):
  <https://github.com/celestiaorg/celestia-node/blob/b4738cb8df15ef04b0b2fe115e2587dc3902dc5f/share/shwap/p2p/shrex/shrex_getter/shrex.go>
