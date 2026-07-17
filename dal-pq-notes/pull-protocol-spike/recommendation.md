# Pull-protocol spike — recommendation

Synthesis of the two dossiers ([prior-art-peerdas-shrex.md](prior-art-peerdas-shrex.md),
[octez-integration-paths.md](octez-integration-paths.md)) into a recommended
shape for the DAL repair pull protocol, the borrowed patterns, the decisions
that gate precise sizing, and next steps. **This is research output for a
human decision — not a final design.**

> ⚠️ **WIP — not yet detail-reviewed.** All four decisions are taken: D1/D2/D4
> (2026-06-04) and **D3 → bespoke (2026-06-05, by prototype)**. Propagated to
> `design.md` §6, the implementation plan, and the HLP. Still pending a detailed
> review of the whole repair shape.

## Headline

**Build the pull protocol as: a minimal request/response *arm* on the existing
DAL transport, driven by a dedicated fetch scheduler.** The spike's robust
result is the **two-plane split** — gossip stays the push plane, a *separate*
req/resp protocol is the targeted-pull plane, fed by discovery — reached
independently from the code (internals agent) and from PeerDAS/Celestia
(prior-art agent). Both agents' first instinct for the scheduler was *reuse
`lib_requester`*; on closer look (D3) it's an awkward fit, so the **engine
(bespoke vs `lib_requester`) is reopened** — but the transport-arm half stands
either way.

## The two pieces

**1. The transport arm (settled — D4 = wrapper).**
- Add `Request_*`/`Response_*` variants to the DAL transport message type. The
  type is `p2p_message`, *owned by the generic `lib_gossipsub`*
  (`gossipsub_intf.ml:1175`), so we **wrap** the transport `'msg` as
  `Gossip of p2p_message | Dal_pull of dal_pull_message` rather than pollute the
  shared automaton type.
- Encoding tags + pretty-printer in `transport_layer_interface.ml:52-142`. **No
  version-compat work** — brand-new network, pull baked in from day one (D4).
- **Demux** the new arms in the single inbound loop
  (`gs_transport_connection.ml:119-133`) *before* the gossipsub automaton (which
  must never see them): a `Request_*` is served from the local shard store; a
  `Response_*` is delivered to the fetch scheduler.
- Targeted send is already solved — `P2p.find_connection_by_peer_id` + `P2p.send`
  (`gs_callback_worker.ml:124,140`). What's missing is only the
  *request↔response correlation*, which the scheduler provides.

**2. The fetch scheduler (engine open — D3).**
- Needed: per-cell fetch, **custodian targeting** (D2), **"any `n` of `m`"
  completion** (over-request + cancel), validate-on-receipt against the
  commitment, concurrent same-key dedup, timeout, and cooldown/blacklist.
- `lib_requester` provides fan-out/backoff/timeout/dedup/cache/notify-probe with
  no L1/Distributed_db/p2p coupling (only `P2p_peer.Id` types) — *but* its
  fixed-key-retry-from-a-global-pool model fits poorly (D3), so the engine is
  **bespoke vs `lib_requester`, leaning bespoke**, to be settled by a small
  prototype. Bespoke would mirror Celestia's `shrex_getter` loop + borrow
  `lib_requester`'s dedup/read-through ideas; `lib_requester` would copy
  `distributed_db_requester.ml` as the adapter template.

## Patterns to borrow from PeerDAS / shrex

- **Deterministic custodian derivation — we already have it.** PeerDAS derives a
  peer's column set from public inputs (discv5 `cgc`); ZODA's **committee
  assignment** gives the same "who holds what" for free. Borrow PeerDAS's
  targeted-dial model over Celestia's announcement-driven pooling — but keep an
  announce/DHT-style pool as a *fallback* for unreachable custodians.
- **Granularity menu from shrex.** shrex exposes both `SampleID` (a cell
  `(row,col)`) and `RowID` (a whole line); PeerDAS only does whole columns. ZODA
  **must** fetch *cells of a column to rebuild a row* (the orthogonal dimension),
  so **cell granularity is mandatory** — take it from shrex.
- **Self-verifying chunks + verify-before-next.** Every served cell/line carries
  its Merkle opening against `row_root`/`col_root`; the requester never trusts
  the peer. Route a bad-proof peer to **blacklist**, a slow/missing/overloaded
  peer to **cooldown** (shrex's two outcomes).
- **Batched multiproofs** (shrex NMT *range* proof): a line's `n` cells return
  under *one* proof, not `n` proofs — this is how we beat the ~250×/cell overhead.
- **Rate-limit by *withholding*, not erroring** (PeerDAS), plus a **two-level
  token bucket (per-peer + global) + per-request memory reservation** (shrex).
  `lib_p2p` has none of this — net-new regardless of path.
- **Random-delayed reconstruction** (PeerDAS) — the concrete answer to the design
  §6 "dedup/backoff so followers don't all repair at once" open point: jitter the
  repair, let the line maybe arrive first, desynchronise CPU.

## Decisions (ZODA-side)

- ✅ **D1 — key granularity → CELL (2026-06-04).** Key = a cell; a line repair =
  `n` cell fetches. Batching is *not* lost: the fetcher groups the cells mapping
  to one custodian into a single request (whichever engine D3 picks) → one
  **batched multiproof** response, split into per-cell results on receipt (verify
  the batch once, then deliver each cell).
- ✅ **D2 — custodian discovery → SUBSCRIPTION TABLE + connect fallback
  (2026-06-04).** Resolve a target via the topic's subscriber set, taken from
  **`peers_per_topic_map` over *all* connected peers** (not the gossip mesh,
  which is too small). That set is the requester's `active`. **Fallback:**
  discover-then-connect (GS worker `Connect`) when no connected peer covers the
  topic — expected rare given the breadth of all-connections coverage.
  > **Updated:** with the topic key now keyed by line, not pkh (design §4), the
  > resolution path is direct — `cell (r,c) → column c → topic {slot_index,
  > Col_of_Z, c} → its subscribers` — dropping the original `column → pkh →
  > topic {slot_index, pkh′}` indirection. (With bucketing, `Col_of_Z, bucket(c)`.)
- **D3 — the fetch engine → BESPOKE (resolved 2026-06-05; reasoning below).**
  `lib_requester` turns out to be an awkward fit: it models *"fetch a fixed key,
  retrying across a global peer pool,"* but ZODA repair wants (a) **per-cell
  custodian targeting** (its `active` set is global-per-tick, not per key) and
  (b) **"any `n` of `m`" substitutability** (a dead custodian should make us
  fetch a *different* column's cell, not retry the same one). Driving it to fit
  (`?peer` + over-request-and-cancel) bypasses most of its retry/backoff
  machinery — i.e. we'd import the whole lib to use a slice. Options: (i) use it
  as-is + wrapper (uses little of it); (ii) modify the *shared* lib — risky, L1/
  Distributed_db-coupled — or a private fork (≈ same cost as bespoke); (iii) a
  **bespoke fetcher** modeled on Celestia's `shrex_getter` (round-robin
  custodians + cooldown/blacklist + split timeout) plus `lib_requester`'s two
  worth-keeping ideas (concurrent same-key dedup, read-through-from-store).
  *Lean:* **(iii) bespoke**, settled by a **small prototype** — keep it if it
  stays compact, fall back to `lib_requester` if it re-grows the lib's features.
  Either way the transport arm (D4) and the "any `n` of `m`" repair-layer policy
  are unchanged; only the engine differs.

  ✅ **Resolved → BESPOKE (2026-06-05, prototype).** The throwaway prototype
  (`_spike/d3_fetch_engine/`, scope in
  [d3-prototype-scope.md](d3-prototype-scope.md)) built the full bespoke
  engine — any-`n`-of-`m` with cancel-on-completion, per-custodian batching,
  per-request timeout, cooldown (slow/missing) vs drop (liar), concurrent
  same-cell dedup, read-through — in **~340 sloc** (404 with comments), plus a
  ~210-sloc driver whose six scenarios (happy path / missing+slow / liar /
  insufficient → clean failure / concurrent dedup / read-through) all pass.
  Split: roughly **60% generic scheduler machinery** (event loop,
  `nchoose_split` rendezvous, dedup ownership, in-flight bookkeeping, peer
  book) / **40% ZODA policy** (over-request window, custodian failover,
  batch-multiproof distrust, insufficiency detection). **No drift toward
  `lib_requester`**: the lib's core loop — fixed-key retry, ×1.5 backoff,
  random-active peer rotation — is exactly what custodian-targeted
  substitutable repair must *bypass*. Apples-to-apples (sketch in
  `_spike/d3_fetch_engine/requester_adapter_sketch.ml`, typed against
  `requester.mli`): the `lib_requester` path still costs **~275 new lines**
  (~135 for the five functor inputs + notify wiring, ~140 for the
  over-request/cancel + peer-book + custodian-failover wrapper the lib also
  needs) and re-implements the novel parts anyway — what the lib contributes
  after the workarounds (same-key dedup, read-through, fetch/notify
  rendezvous) is ~60 lines of the prototype. **Decision: bespoke.** Milestone
  MR sizing unblocked.
- ✅ **D4 — transport `'msg` widening → WRAPPER (2026-06-04).** Wrap the DAL
  transport `'msg` as `Gossip of p2p_message | Dal_pull of dal_pull_message`,
  leave the shared `lib_gossipsub` type untouched, and demux inbound (`Gossip` →
  the GS worker unchanged, `Dal_pull` → the repair subsystem). **No network-version
  concern** — it's a brand-new network, so pull is baked into the shownet protocol
  from day one (no mixed population to negotiate against).

## Rough sizing

Net-new, in rough order of effort: the **transport arm** (D4 = wrapper; medium,
threads the wrapped `'msg` through the DAL P2p instantiation; *no* version-compat
work, greenfield); a **request-server handler** (serve a cell from the store);
the **fetch scheduler** (D3 — bespoke ≈ a few hundred lines mirroring
`shrex_getter`, or the `lib_requester` adapter); **custodian discovery** wiring
(D2); the **repair logic** (any-`n`-of-`m` over-request/cancel + verify + decode
+ rebroadcast, random-delayed); and **rate-limiting / DoS** (net-new). No
iterative decoder. **Milestone-sized but de-risked** — D1/D2/D4 settled; the only
remaining variable is the D3 engine, which a small prototype resolves.

## Next steps

1. ~~**D3 prototype**~~ — ✅ done 2026-06-05; **bespoke** (see D3 entry). The
   prototype in `_spike/d3_fetch_engine/` is disposable.
2. Size and flesh out **milestone MR** (implementation plan Phase 10 / HLP) —
   now unblocked. Engine line item: bespoke fetcher ≈ 350–500 lines
   (prototype ~340 sloc + error-monad/events/`.mli` polish), no
   `lib_requester` dependency.
3. ~~Propagate D3 = bespoke to `design.md` §6, the plan, and the HLP.~~ ✅ done
   2026-06-05.
