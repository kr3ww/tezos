# Pull-protocol spike — DAL repair over request/response

A focused investigation that decided **how to add a request/response (pull)
protocol to the DAL node**, needed for ZODA per-line *repair*. It feeds
[`../design.md`](../design.md) §6 ("Repair & reconstruction") and milestone
**MR / Phase 10** in [`../implementation-plan.md`](../implementation-plan.md)
and [`../HLP-pq-dal-zoda.md`](../HLP-pq-dal-zoda.md).

> **New to the problem?** Read [`../repair-pull-plane.md`](../repair-pull-plane.md)
> first — a standalone explainer (problem + proposed solution + rejected
> alternatives) that needs no ZODA background and no planning context. This
> sub-dir is the *decision record* behind it.

## Outcome (TL;DR)

The DAL node is **gossipsub push-only** today; ZODA repair must *pull specific
cells from specific peers*. The spike settled the whole shape:

| | decision |
|---|---|
| **D1** key granularity | **cell** `(r,c)` (a line repair = `n` cell fetches) |
| **D2** custodian discovery | **subscription table** — `peers_per_topic_map` over all connected peers (not the mesh) + connect-fallback |
| **D3** fetch engine | **bespoke** (~340-sloc prototype; *not* `lib_requester`, which fits awkwardly) |
| **D4** transport | a **`Gossip \| Dal_pull` wrapper** on the DAL transport `'msg`; new network ⇒ no version bump |

Net shape: **keep gossip as the push plane; add a req/resp arm as the pull plane,
driven by a bespoke per-cell fetcher, with custodians derived from the committee
assignment.** All four decided; milestone MR is now sizeable (full per-item
estimate is the next step). Detail review of the whole shape still pending.

## The question it answered

How do we let a node repair a missing line by fetching its cells from the
*orthogonal* dimension's holders — given the node has no targeted peer-pull
today? (Why repair needs this: availability is satisfied by serving *one*
dimension (OR) but verification needs *both* (AND), so a node must obtain a
dimension that may never be served as whole lines — only its cells, from the
orthogonal holders. See design §3 OR/AND and §6.)

## Files (suggested reading order)

1. **[recommendation.md](recommendation.md)** — *start here.* The synthesis:
   the recommended shape, patterns borrowed from prior art, and the **D1–D4
   decisions** (with the D3 prototype verdict). Everything else is supporting
   detail.
2. **[prior-art-peerdas-shrex.md](prior-art-peerdas-shrex.md)** — how Ethereum
   **PeerDAS** and Celestia **`shrex`** implement req/resp DA fetch: transport
   split, cell-vs-line granularity, custodian discovery, batched multiproofs,
   rate-limiting/DoS, reconstruct-and-reseed. The "what to borrow" source.
3. **[octez-integration-paths.md](octez-integration-paths.md)** — the Octez code
   scoping (file:line): the transport arm, and `lib_requester` vs a bespoke
   engine, with what exists vs. net-new.
4. **[d3-prototype-scope.md](d3-prototype-scope.md)** — the spec for the
   throwaway prototype that settled D3.

## The prototype

Built per the scope note, in **`_spike/d3_fetch_engine/`** at the repo root —
**untracked / disposable** (only the *findings* are kept, in `recommendation.md`
D3). It implemented the full bespoke engine (~340 sloc) + a driver; all six
scenarios pass; no drift toward `lib_requester`.

## How this connects to the rest

- **Design:** [`../design.md`](../design.md) §6 "Repair transport — the pull
  protocol" carries the decided shape.
- **Plan / HLP:** milestone **MR / Phase 10** ("Repair / cell-exchange") — an
  *additional* workstream, off the ≈10-week M1–M6 critical path.

## Status log

- **2026-06-03** — spike opened; two research agents produced the two dossiers +
  `recommendation.md`. Result: the two-plane split (gossip push + req/resp pull).
- **2026-06-04** — **D1 = cell**, **D2 = subscription-table discovery**,
  **D4 = `Gossip | Dal_pull` wrapper** decided; **D3 reframed** to "bespoke vs
  `lib_requester`," to be settled by a prototype.
- **2026-06-05** — D3 prototype **scoped** then **built & run**: all six driver
  scenarios pass ⇒ **D3 = bespoke** (~340 sloc, no `lib_requester` drift).
  Decision propagated to design §6, plan, HLP. **All decisions closed**; pending
  a detail review + MR per-item sizing.
