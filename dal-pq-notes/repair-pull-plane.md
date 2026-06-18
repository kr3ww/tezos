# DAL repair & the pull plane (for Octez devs)

> **Audience & scope.** You know the Octez **DAL node** (gossipsub topics,
> shards, attesters, amplification) and **`lib_p2p`**; you do **not** need to
> know ZODA. This file is self-contained: it explains *why* a ZODA-based DAL
> needs a **targeted peer-pull** protocol the node lacks today, *where* that
> protocol sits in the stack, and *why* two tempting shortcuts (reusing
> gossipsub's IHAVE/IWANT; a separate TCP server) don't fit. At most, skim the
> intro of [zoda-primer.md](zoda-primer.md) first; everything else is here.
>
> For the *decided* shape and its `file:line` scoping, see
> [design.md](design.md) §6 and the [pull-protocol-spike/](pull-protocol-spike/)
> (decisions D1–D4). This file is the conceptual "why".

## 1. The 30-second ZODA you need

ZODA lays a slot's bytes out as an **`n × n` data square** and
Reed–Solomon-encodes it **twice** — down every column and across every row —
giving an **`m × m` extended square `Z`** (at rate ½, `m = 2n`, so `Z` is 4× the
data). Throughout, **`n`** is the data side / RS dimension and **`m`** the
encoded side; a row or column of `Z` therefore has `m` cells, of which any `n`
suffice to RS-decode it. The consequences that matter here, and *only* these:

- **A "line" = a whole row or whole column of `Z`.** Lines replace today's
  *shards* as the unit of dissemination. Every row is an RS codeword; every
  column is an RS codeword.
- **A "cell" = one field element at a `(row, col)` crossing.** Cell `(r, c)` is
  simultaneously the `c`-th element of row `r` and the `r`-th element of column
  `c`. Cells are *not* gossiped (a cell's Merkle proof dwarfs its 4 bytes); they
  exist only for targeted repair.
- **Reconstruction is an OR.** Any ~half the rows **or** any ~half the columns
  rebuild the whole square. One dimension suffices.
- **Verification is an AND.** To certify the slot is *correctly encoded*, an
  attester must check **both** a sample of rows **and** a sample of columns —
  two **independent** checks, one per dimension (each line folded against its
  own proof vector; *not* a row-vs-column intersection check — Appendix E has
  none). Both dimensions, every time.

That OR/AND mismatch is the entire source of the repair problem — §2 turns it
into the need for cell fetch. (The proximity-test soundness behind "AND", and
why a line self-certifies, is [zoda-primer.md](zoda-primer.md); only the OR/AND
headline is needed here.)

## 2. The problem: why ZODA needs targeted repair

### Today (KZG): push, then whole-slot reconstruct

The DAL node is **push-only**: gossipsub disseminates shards over
`(slot_index, pkh)` topics, and that's the only peer-to-peer data path. The one
way a node *recovers* data it didn't receive is **amplification** — an observer
that has accumulated enough shards reconstructs the **whole slot** by erasure
decoding and re-publishes the missing shards. There is **no targeted pull**: a
node cannot ask a *specific* peer for a *specific* piece. (The only non-gossip
fetch is an operator-configured HTTP/file backup mirror in `slot_manager.ml`,
not a peer protocol — and `grep -r requester src/lib_dal_node*` is empty: the
node doesn't use `lib_requester` either.)

### Under ZODA: serve-one, but verify-both

Here the OR/AND mismatch bites. The committee assigns each delegate one index
set `S`, used for **both** its rows and its columns (design §4).

**Serve-one (availability).** An *honest* producer distributes both dimensions,
so in the happy path every delegate gets its assigned rows *and* columns and no
repair is needed. But the design can't bank on that. Reconstruction is the OR,
so **one** dimension already makes the slot recoverable — which means a faulty
or **malicious producer can serve only the columns** (enough to keep the slot
available and reconstructable) while **never putting the rows out as whole
lines**. The rows then exist **only implicitly**: every cell of row `r` sits
inside some column (cell `(r, c)` *is* the `r`-th entry of column `c`), but
row `r` is served as a line nowhere. (Benign gossip loss or peer churn causes
the same shortfall, just less deliberately.)

**Verify-both (correctness).** Yet the proximity test is the AND: to certify the
square is a genuine encoding, the delegate must fold-check its assigned **rows**
against `u` *and* its assigned **columns** against `u'` — two independent
checks, and a malformed square can satisfy one dimension while failing the
other, so the row check **cannot be skipped** just because the columns are in
hand. (This is *not* a check at row/column crossings — Appendix E has no
intersection step; each dimension is verified on its own, against its own proof
vector, zoda-primer "Sampling soundness".) And the row fold needs the **whole**
row — it's a dot product over all `m` of its cells.

**The gap, and the only bridge.** So the delegate must fold-check a dimension —
its rows — that the network may never deliver as whole lines; they're present
only as cells scattered across the served columns. It cannot attest without
them and cannot wait for a push that isn't coming. The one recourse is to
**rebuild each such line from the orthogonal dimension's cells** — which is
exactly why cell-granular fetch is mandatory:

> To rebuild missing **row** `r`: fetch cell `(r, c)` for `n` different columns
> `c`, then RS-decode the row. Cell `(r, c)` lives in **column `c`**, so it's
> served — with a Merkle proof against `col_root` — by a holder of column `c`.
> Symmetric for a missing column (fetch cells from rows, prove against
> `row_root`).

This is **single-hop**: it assumes the orthogonal dimension *is* available
(which the OR guarantees once the slot is reconstructable). The mixed-erasure
"no full line in either dimension" case is explicitly out of scope — no
iterative 2-D decoder is built.

### Why per-line, not whole-slot

We deliberately do **not** copy today's amplification (reconstruct the entire
square). Whole-slot reconstruction is heavy — it's why the current *attester*
profile opts out of it (`controller_profiles.mli`). Per-line repair is light
(rebuilding one line ≈ decoding half a row of cells), light enough that **every**
node, bakers included, can repair the handful of lines it actually follows and
rebroadcast them on their topics; gossip heals everyone else. (Two roles still
hold the full slot — the **producer** and a **rollup-serving observer** — but to
*produce/consume* the data, not for availability.)

### What the repair fetch actually is — four hard requirements

1. **Targeted, not broadcast.** Fetch cell `(r, c)` from a *known holder of
   column `c`*. Holders are deterministic: topics are keyed by line
   (design §4), so `column c → topic {slot, Col_of_Z, c} → its subscribers`
   are exactly the column's custodians — no `column → pkh` indirection. (The
   physical→topic map goes through a public per-level permutation `π` that keeps
   subscriptions stable; see design §4 "Topic stability". Ignored here.)
2. **Cell-granular and cross-topic.** The unit is a cell, addressed by
   `(slot, row, col)`, and the holder lives under a *different* topic than the
   line being repaired (column `c`'s holder vs. the row `r` we're rebuilding).
3. **Self-verifying.** Each returned cell carries its Merkle opening against the
   relevant root, so the requester never trusts the serving peer — and can
   blacklist a peer that lies (vs. cooldown a peer that's merely slow/missing).
4. **"Any `n` of `m`".** We need *any* `n` valid cells from *some* `n` reachable
   honest holders — not `n` specific ones. A dead custodian means fetch a
   *different* column's cell, not retry the same one.

None of (1)–(4) is expressible on a push/gossip path. (1)+(2) need
caller-chosen, cross-topic addressing; (3)+(4) need request↔response correlation
with per-peer outcomes — all absent from `lib_p2p` and from the gossip
automaton. Hence: a new **pull plane**.

## 3. Where a pull plane fits in the Octez stack

Three layers the DAL node already stands on, bottom to top:

| Layer | What it gives | What it lacks (for pull) |
|---|---|---|
| **`lib_p2p`** | authenticated connection pool, ACL/ban, framing, **targeted** `P2p.send conn msg`, `P2p.recv_any net` (`p2p.mli:274-284`) | no request↔response correlation; no rate-limit / memory reservation |
| **`lib_gossipsub`** | the gossip *automaton* + Worker; **defines** the DAL's wire message type `p2p_message` (Graft/Prune/IHave/IWant/Subscribe/Message_with_header/…, `gossipsub_intf.ml:1175`) | knows only gossip; the `'msg` is shared by all gossipsub users |
| **`lib_dal_node/gossipsub`** | wire encoding + network version (`transport_layer_interface.ml`); a **single inbound demux loop** feeding every message to the automaton (`gs_transport_connection.ml:119-133`); outbound `Out_message → P2p.send` (`gs_callback_worker.ml:122-145`) | one queue, one consumer (the automaton) |

The DAL's `P2p.net` is instantiated with **one** message type, `'msg =
p2p_message` (`gs_callback_worker.ml:56`). `lib_p2p` multiplexes by *that single
variant* per connection — it has **no** per-protocol-ID stream multiplexing.
That one fact shapes everything below.

**The decided shape rides the existing connections — it adds no socket and no
second network:**

- **Transport:** widen the single `'msg` to a wrapper
  `Gossip of p2p_message | Dal_pull of dal_pull_message`, and **split the one
  inbound loop**: `Gossip` → the automaton, untouched; `Dal_pull` → the repair
  subsystem. The shared `lib_gossipsub` type is left alone. Targeted send already
  exists; only request↔response *correlation* is new.
- **DAL-node:** a **bespoke fetch scheduler** + a request-server, both
  sitting *beside* the gossipsub Worker — **not inside the automaton**. The
  scheduler turns "I need these cells" into custodian-targeted requests with
  the "any `n` of `m`" / cooldown / blacklist / dedup logic of §2.

In one line: **beside gossipsub, above `lib_p2p`, sharing `lib_p2p`'s
connections.**

## 4. The proposed solution: a second plane on the same transport

Two planes, the architecture both **PeerDAS** (Ethereum's data-availability
sampling, [EIP-7594](https://eips.ethereum.org/EIPS/eip-7594)) and **Celestia
`shrex`** (its share-exchange [req/resp protocol family](https://github.com/celestiaorg/celestia-node/blob/b4738cb8df15ef04b0b2fe115e2587dc3902dc5f/share/shwap/p2p/shrex/doc.go))
converged on — the two production systems the spike studied
([prior-art-peerdas-shrex.md](pull-protocol-spike/prior-art-peerdas-shrex.md)):

- **Push plane = gossip, unchanged.** Bulk line dissemination + reseed: after a
  node repairs a line it rebroadcasts on that line's topic, so gossip heals the
  rest.
- **Pull plane = the new req/resp arm.** Targeted, correlated cell fetch, driven
  by the committee-derived "who holds what".

### The new message type

The intuition is clearest from the wire type. The transport now carries **two
logical channels over the same `P2p` connection**; we *wrap* rather than extend
`p2p_message`, so the shared `lib_gossipsub` automaton never sees the new arms
(illustrative — names bikeshed-able):

```ocaml
(* What the DAL P2p connection now carries. *)
type t =
  | Gossip   of p2p_message        (* the existing gossipsub messages, untouched *)
  | Dal_pull of dal_pull_message   (* the new repair plane *)

(* The fetch unit is a cell, addressed by (slot, row, col). *)
and cell_id = {slot_id : Types.slot_id; row : int; col : int}

and dal_pull_message =
  | Request of {request_id : int; cells : cell_id list}
      (* cells all held by ONE custodian → one round-trip *)
  | Response of {
      request_id : int;                    (* correlates back to the Request *)
      cells : (cell_id * bytes) list;       (* the field elements *)
      proof : multiproof;                   (* ONE proof covering the whole batch *)
    }
```

The inbound demux splits on the outer constructor: `Gossip` → the automaton
unchanged; `Dal_pull (Request _)` → served from the local store; `Dal_pull
(Response _)` → matched to its pending request by `request_id` and handed to the
fetch scheduler. `request_id` is the *only* genuinely new transport concept —
request↔response correlation — since targeted send (`P2p.send`) already exists.

Properties borrowed from the prior art (detail + sources in the spike):

- **Deterministic custodian discovery — we get it free.** Per-line topics
  (design §4) are our analog of PeerDAS's `cgc` trick — in PeerDAS, a peer
  advertises a single "custody group count" integer (`cgc`) in its discovery
  record, from which *anyone* can recompute exactly which columns that peer
  holds, no per-item announcement needed
  ([das-core spec](https://github.com/ethereum/consensus-specs/blob/v1.6.1/specs/fulu/das-core.md)).
  We dial the right holder directly instead of an announce-driven pool.
  Resolution path:
  `cell (r,c) → column c → topic {slot_index, Col_of_Z, c} → its subscribers`,
  taken from `peers_per_topic_map` over **all** connected peers (not the gossip
  mesh, which is too small), with connect-then-request as a rare fallback.
- **Self-verifying chunks, verify-before-next.** Each returned cell carries its
  Merkle proof against the row/column root, so the requester checks it locally
  and never trusts the serving peer; it verifies each response *before* sending
  that peer the next request, so a misbehaving peer is caught at once rather than
  after we've built on its data. The two failure modes get **opposite**
  responses: a **bad proof** is provable misbehaviour → **blacklist** (drop the
  peer); a **timeout / "I don't have it"** is not → **cooldown** (skip it for a
  while and try another custodian, but don't ban — it may recover, and the cell
  may be legitimately absent). Conflating them would either ban honest peers
  (shrinking the custodian set we can repair from) or keep trusting a liar.
- **Batched multiproofs:** a line's `n` cells return under *one* range proof, not
  `n` proofs — how we beat the ~250×/cell proof overhead.
- **Rate-limit by *withholding*, not erroring.** An overloaded responder
  *delays* serving until it has capacity, rather than returning an error or
  closing the stream — so to the requester a throttled peer is indistinguishable
  from a merely slow one, and its existing timeout→cooldown→failover path
  handles both with no separate "you're throttled" signalling. Backed by a
  two-level (per-peer + global) token bucket + per-request memory reservation
  (`lib_p2p` has neither — net-new).

One more pattern is borrowed but lives **one layer up**, in the repair logic that
*drives* the plane (not in the transport itself):

- **Random-delayed reconstruction.** When many nodes notice the same missing
  line they shouldn't all repair it at the same instant: each waits a random
  jitter first, so (a) the line may arrive on its own meanwhile, saving the pull
  entirely, and (b) the `n`-cell fan-out and the decode CPU are spread out
  instead of a synchronized thundering herd.

### The fetch engine: bespoke, but `lib_requester`-inspired

The scheduler that drives all this — turning "I need these cells" into requests
and applying the cooldown/blacklist/dedup logic above — is **bespoke**. The
obvious candidate was `lib_requester`, Octez's generic
fetch/notify/timeout/backoff service (the engine behind `Distributed_db`), and
it was the spike's first instinct. The bespoke engine keeps its two genuinely
reusable ideas — **concurrent same-key dedup** (many followers of one missing
cell issue a single in-flight request) and **read-through from the local store**
— but does not depend on the library.

The reason is that `lib_requester`'s core model is the *opposite* of what repair
needs. It fetches a **fixed key, retried against a global peer pool** (its
`active` set is recomputed per tick, not per key; on retry it rotates to a
*random* active peer). Repair instead wants:

- **(a) per-cell custodian targeting** — cell `(r,c)` must go to a holder of
  *column `c`*, not to any active peer;
- **(b) "any `n` of `m`" substitutability** — a dead custodian should make us
  fetch a *different* column's cell, not keep retrying the same one.

Bending `lib_requester` to do (a)+(b) — via `?peer` + over-request-and-cancel —
bypasses exactly the retry/backoff machinery that is its value: you'd import the
whole library to use a slice. The prototype confirmed it numerically: the
bespoke engine is ~340 sloc, whereas the `lib_requester` adapter still costs
~275 new lines *and* re-implements the custodian-targeting + substitutability
wrapper anyway, with the library contributing only ~60 lines net. So: **bespoke,
modeled on Celestia's
[`shrex_getter`](https://github.com/celestiaorg/celestia-node/blob/b4738cb8df15ef04b0b2fe115e2587dc3902dc5f/share/shwap/p2p/shrex/shrex_getter/shrex.go)
loop** (round-robin custodians + cooldown/blacklist + split timeout), borrowing
`lib_requester`'s dedup and read-through ideas rather than the library itself.

The same pull plane is the substrate a future light-DAS sampler reuses.

## 5. Alternatives considered & rejected

### A. Reuse gossipsub's IHAVE/IWANT

*Tempting because* gossipsub already has a "fill the gap" mechanism. But
IHAVE/IWANT is **lazy gossip internal to the automaton**: on its heartbeat the
automaton advertises recently-seen `message_id`s (IHAVE) to a random subset of a
*topic's* gossip peers, and a peer lacking them replies IWANT for the full
message. Three independent walls:

1. **Wrong addressing unit.** IHAVE/IWANT name **`message_id`s**, and a DAL
   `message_id` is a *whole line bound to a topic*. A cell has neither. Making
   cells first-class gossip messages would mean a **mesh per cell** — and there
   are `m²` cells per slot (~10⁹ at `m≈32k`). A gossipsub *mesh* (a stable
   GRAFT/PRUNE overlay with scoring + heartbeats) is maintained **per subscribed
   topic**; per-topic state is sized for `O(slots × committee)`, not `O(m²)`.
   Impossible.
2. **Wrong direction.** Even keeping cells under the line's topic, IWANT pulls
   only from *your gossip peers for that topic*. Repair needs cell `(r, c)` from
   the holder of **column `c`** — a *different* topic's custodian. IHAVE/IWANT
   can't cross topics; repair is inherently cross-dimension.
3. **Wrong control + no correlation.** IWANT is automaton-chosen and
   best-effort: no request id, timeout, retry, verify-before-next, memory
   reservation, "any `n` of `m`". And `p2p_message` lives in the shared
   `lib_gossipsub`, so adding repair arms there pollutes a library every
   gossipsub user shares.

In short: IHAVE/IWANT is *topic-scoped, automaton-driven, message_id gossip*;
repair is *cross-topic, caller-driven, cell-addressed, correlated
request/response*. Different on every axis.

### B. A separate plain-TCP req/resp server (the DAS "provider" model)

*Tempting because* DAS light clients often sample against a configured list of
provider URLs (DO_YOU_HAVE → index list, then REQ a random subset), with
reconstruction riding the sampling traffic. That's the right shape for a
*different* problem — light clients vs. a small, operator-curated set of
well-known servers — and it misfits ours on the two things it's built around:

1. **Discovery is already solved, deterministically.** The provider model needs
   a URL list + a DO_YOU_HAVE handshake *because it doesn't know who has what*.
   We do: holders are fixed by the on-chain committee assignment. A provider
   registry would throw that away and re-add a discovery round we don't need.
2. **A second socket re-implements `lib_p2p`.** Plain TCP means re-doing
   handshake, peer identity (needed to map a connection → pkh → committee
   membership), pooling, ACL/ban, encryption, NAT traversal — *and* the peers
   we'd repair from are **the same peers we already hold gossip connections
   to**. A parallel channel to those peers is pure waste and a second attack
   surface.

The subtlety: `shrex`/PeerDAS *do* run "a separate req/resp protocol" — but
that's a separate **libp2p protocol ID multiplexed over the same host /
connection**, not a separate socket to separate providers. Octez `lib_p2p` has
no per-protocol-ID multiplexing; its multiplexing unit is the single `'msg`
variant. So the faithful Octez translation of "another libp2p protocol on the
same host" *is* "another arm on `'msg`" — exactly the decided shape (§3). The
proposal **is** the two-plane `shrex`/PeerDAS design, expressed in Octez's
transport model. (Provider-style sampling can later layer on the *same* pull arm
— no separate socket needed now.)

## Pointers

- **[design.md](design.md) §6** — repair & reconstruction integrated into the
  full design (the OR/AND argument, cell-level trees in both dimensions, cost,
  the transport decisions in context).
- **[pull-protocol-spike/](pull-protocol-spike/)** — the decision record: prior
  art (PeerDAS / `shrex`), Octez `file:line` integration scoping, and decisions
  **D1** (fetch unit = cell), **D2** (subscription-table discovery), **D3**
  (bespoke fetch engine), **D4** (the `'msg` wrapper).
- **[zoda-primer.md](zoda-primer.md)** — the full ZODA construction, if §1 left
  you wanting the *why* behind self-certifying lines and the OR/AND split.
