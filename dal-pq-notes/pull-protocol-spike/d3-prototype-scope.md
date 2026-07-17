# D3 prototype — scope

A throwaway prototype to settle **D3** (the repair fetch engine: bespoke vs
`lib_requester`). This note specifies the experiment; it is **not** the
implementation. See [recommendation.md](recommendation.md) (D3) and
[design.md](../design.md) §6 "Repair transport" for context.

## The one question to retire

> **Does a purpose-built (bespoke) per-cell repair fetcher stay compact and
> clear — roughly a few hundred lines — or does it drift toward re-implementing
> what `lib_requester` already gives (fan-out, backoff, timeout, dedup,
> read-through cache)?**

If bespoke stays small → prefer it (exact fit, no `lib_requester` coupling, makes
the borrowed `shrex_getter` patterns first-class). If it balloons toward all of
`lib_requester`'s features → use `lib_requester` behind the adapter instead. The
prototype exists only to make that call on evidence, then is discarded.

## Why this is the gate

Everything else in milestone MR is settled in shape (D1 cell, D2
subscription-table discovery, D4 `Gossip | Dal_pull` wrapper); the fetch engine
is the only open variable, and it materially changes the MR estimate. We can't
size MR honestly until we know which engine and how big it is.

## What the prototype builds

A standalone OCaml module — the bespoke fetcher's **core loop** — exercised by a
small driver, with everything around it faked:

- **`fetch_line ~slot ~kind ~index : cells tzresult Lwt.t`** — reconstruct one
  missing line by pulling its `n` orthogonal cells:
  - issue `n + slack` cell requests, each steered to a chosen **custodian**
    (D2 set, supplied by the driver), batched per peer;
  - **complete on the first `n` valid cells**, then `cancel` the rest
    (the "any `n` of `m`" substitutability — the part `lib_requester` can't
    express directly);
  - per cell/peer: **timeout**, **cooldown** a slow/missing/overloaded peer
    (try another), **drop** (≈ blacklist) a peer that returns an invalid cell;
  - **dedup** concurrent requests for the same cell;
  - **read-through:** check the local store before requesting.
- A tiny **driver/test** that spins up `k` in-process fake peers with configurable
  behaviours (has-cell / missing / slow / liar) and asserts the fetcher
  reconstructs the line (or fails cleanly when < `n` cells are reachable).

That is the full surface of the bespoke engine — if it's all small, we have our
answer.

## What it deliberately stubs (out of scope for the prototype)

- **Real transport** — no `Gossip | Dal_pull` arm, no `P2p`. Peers are in-process
  with a `request : peer -> cell_id -> cell option Lwt.t` function. (The transport
  arm is D4, already decided and separately sized.)
- **Real crypto** — cells are opaque bytes; "verify" is a stub predicate; no real
  `col_root` Merkle check, no decode. (We're measuring the *fetcher*, not crypto.)
- **Real custodian discovery** — the driver hands the fetcher the custodian set
  per cell directly (D2's `peers_per_topic_map` lookup is separate plumbing).
- **Rate-limiting / DoS, reseed/rebroadcast, random-delay scheduling** — these are
  repair-subsystem concerns around the fetcher, not the engine question.

## Success criteria

The prototype answers the question, not "is it production-ready." Done when:

1. It **compiles and runs** the driver scenarios (happy path; some peers
   missing/slow; a liar; fewer than `n` reachable → clean failure).
2. We can **read off its size and complexity** — LOC and how much of it is
   "scheduler machinery" vs. ZODA-specific logic.
3. We can make the **bespoke-vs-`lib_requester` call** with that evidence, and
   record it as the D3 decision.

Explicitly **not** required: real networking, real proofs, performance numbers,
error-monad polish, or any integration into the DAL node.

## Logistics

- **Where:** a scratch location — a `_spike`/throwaway module or a short-lived
  branch — **not** wired into `src/lib_dal_node`. Discarded after the decision;
  only the *findings* are kept.
- **Comparison baseline:** alongside, sketch (don't fully build) the
  `lib_requester` adapter shape (the five functor inputs from
  [octez-integration-paths.md](octez-integration-paths.md) §"What a DAL adapter
  entails") so the LOC/complexity comparison is apples-to-apples — including the
  `?peer` + over-request/cancel wrapper `lib_requester` would *also* need for
  "any `n` of `m`".
- **Output:** a few lines appended to `recommendation.md` (D3) recording the
  verdict + rough LOC, which unblocks **sizing milestone MR**.

## Status

- **2026-06-05** — scope written; prototype not yet built.
- **2026-06-05** — prototype built (`_spike/d3_fetch_engine/`) and run: all
  six driver scenarios pass. **D3 resolved → bespoke** (engine ~340 sloc, no
  drift toward `lib_requester`); verdict + comparison recorded in
  [recommendation.md](recommendation.md) (D3).
