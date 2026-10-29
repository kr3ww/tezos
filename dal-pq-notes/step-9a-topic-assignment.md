# Step 9-a — Per-cycle line-topic assignment (`Dal_committee`)

> Capability: **"The protocol assigns each delegate its per-cycle line-topic
> set, moving the minimum number of bindings between cycles."** The assignment is
> protocol **consensus state**: computed once per cycle at the cycle boundary by
> a stateful, minimal-churn rebalance, persisted, read back next cycle as the
> previous assignment, GC'd, and served by an RPC. No permutation `π`, no
> subscribe/unsubscribe — those are 9-b / 9-c.

## 1. Where 9-a sits

Step 9 is split into three independently shippable pieces:

| sub-step | concern | timescale | side | RPC |
|---|---|---|---|---|
| **9-a** | **topic assignment** — which virtual line-topics a delegate holds | **per cycle** (stake) | **protocol** | `topic_assignment` |
| 9-b | line assignment — which *physical* line flows through each topic; validation index check | per level (`π = H(commitment)`) | protocol | `line_assignment` |
| 9-c | (un)subscribe — `Join`/`Leave` the assigned topics | per cycle / level | node | — |

Subscription (9-c) depends only on 9-a, not on 9-b: a peer subscribes to its
per-cycle virtual topic set `T_A`; `π` (9-b) only decides which physical line
flows through each topic and gates message validation — it never changes what is
joined/left. **`T_A` need not be unpredictable** — sampling-soundness
unpredictability lives entirely in `π` (design.md §4), so `T_A` is allowed to be
public and derived deterministically from the (public) cycle stake distribution.

## 2. The chosen scheme — Option B: stateful minimal-churn rebalance

The committee for a cycle is a bipartite assignment between the `number_of_topics`
virtual line-topic indices and the delegates:

```
every index j ∈ {0 .. number_of_topics-1} is owned by exactly k distinct
delegates      (exact coverage — the hard invariant)
delegate d owns t_d indices                     (a stake-proportional size)
Σ_d t_d = k · number_of_topics
```

It is **stateful**: `rebalance_topics ~prev` derives the new assignment from the
previous cycle's and the new stake distribution, moving (close to) the **minimum**
number of `(index, delegate)` bindings. (`prev = []` seeds a cycle from scratch.)

Why exact coverage rather than the stateless top-`ceil` scheme it replaces (now
§6-A0): under independent per-delegate selection, per-index coverage is a *random*
`≈ Poisson(k)`, so at realistic `number_of_topics` some topics are covered by
**nobody** unless `k ≳ ln(number_of_topics)` — a line on an uncovered topic is
checked by no one (see the §6 Mainnet simulation: 100 uncovered topics at
`8192, k=4`). Exact coverage removes that failure mode for **any** `k`, so `k` is
chosen purely from the `f^k` soundness margin (design.md §4), not to plug holes.

Exact coverage `κ = k` is, moreover, not just about the `#zero` holes or the `f^k`
detection margin — it is the **availability-soundness** requirement of
[availability-accounting.md](availability-accounting.md) (§"Toward a theorem", the
deterministic corner). There the safe threshold window is `[ρ+β, f]` for the
*regular* assignment `κ = max_ℓ coverage(ℓ) = k`; under a coverage **skew**
`κ > k` it widens to `[β + ρ·κ/k, f]`, non-empty only while `κ/k ≤ (1−2β)/ρ`. At
rate ½ (`ρ = ½`) and the worst-case Byzantine stake `β = ¼` this collapses to
`κ/k ≤ 1` — i.e. **`κ = k` is *forced* at the maximal `β` the design tolerates**.
So the exact-coverage invariant is what keeps the availability predicate sound at
`β = 25 %`: a skewed assignment (any `κ > k`, as the stateless scheme produces,
§6-A0) raises the safety threshold above the honest stake and leaves no valid `T`.
Option B is the mechanism that delivers `κ = k` exactly.

### 2.1 Sizes — stake-proportional apportionment
`t_d` is a largest-remainder (Hamilton) apportionment of the `k · number_of_topics`
owner-slots by stake, with:
- **floor 1** — every positive-stake delegate gets at least one topic;
- **cap `number_of_topics`** — a delegate owns each index at most once.

Sizes sum to exactly `k · number_of_topics`. Since `Σ ceil(k·frac·m) ≠ k·m`,
exact size and exact coverage cannot both hold; coverage is the invariant and the
sizes are apportioned (they still equal `≈ k·frac·m`, matching the old ceil ±1).

**Coverage is clamped to `k' = min(k, v)`** (`v` = number of positive-stake
delegates): with fewer than `k` delegates, `k` distinct owners per topic is
impossible, so every topic is owned by all `v` delegates (coverage `v`). This is
what the stateless cap produced when `v < k`, and it keeps small committees
(a few-baker sandbox with fewer than `k` positive-stake delegates) from
degenerating to an empty assignment. It is a no-op at Mainnet scale (`v ≫ k`).

### 2.2 The rebalance — keep / greedy / min-cost flow
Each delegate ranks indices by `blake2b(delegate ‖ index)` (lowest = most
preferred). Then:
1. **Keep / shed.** Each delegate keeps its best-ranked `min(t_old, t_new)`
   previously-owned indices and sheds the rest; a riser keeps all of `t_old`.
2. **Greedy fill** of the freed owner-slots over free capacity (most-constrained
   delegate first, into the least-covered indices).
3. **Min-cost-flow repair** (successive shortest augmenting paths) for whatever
   the greedy strands: each stranded unit is routed to a free slot along a
   minimum-churn-cost path — passing through a full index displaces an owner
   (re-placed recursively) at cost 1 if that breaks a previous-cycle binding, 0
   otherwise. **Costs are integer churn counts**, so the whole computation is
   deterministic and bit-identical across nodes — required, since it is consensus
   state. (Index-keyed working state uses `FallbackArray`; the native `Array` is a
   restricted shim in the protocol environment.)

The bindings added (= removed) equal the lower bound `Σ_d max(0, t_new − t_old)`
when a lower-bound placement is realizable, and are **near-minimal** otherwise —
within a small overhead of the true min-cost optimum (empirically 0–4 on the
Mainnet fixture, §2.3). The result is *not* proved to be a global min-cost flow:
the keep/greedy warm-start commits placements that the successive-shortest-path
(SSP) repair only *partially* revisits (SSP is optimal when augmenting from an
already-min-cost flow, which the greedy fill is not), so a residual overhead is
possible in principle. The safeguard is the brute-force ground-truth test on small
instances (§4, "near-minimality against ground truth"): it pins the algorithm to
the *exact* min-cost optimum where the optimum is computable, and the Mainnet
churn-overhead guard bounds it at scale.

**Why min-cost flow is necessary** (cheaper schemes were built and rejected on
real Mainnet stake): pure greedy *strands* on real incremental cycles (can't even
produce a feasible assignment); greedy + a feasibility-only (DFS) augment is
feasible but moves **7663** bindings where the lower bound is 33 (~230×);
successive-shortest-path (min-cost) comes back to **near** the optimum (37 there,
overhead 4 — the lower bound of 33 being unrealizable — and the lower bound
*exactly* elsewhere). Minimal-churn stateful rebalancing simply *is* a
min-cost-flow problem; the greedy warm-start trades a proven global optimum for a
cheap, deterministic near-optimum.

**Complexity** (worst case; `v` = positive-stake delegates, `m = number_of_topics`,
`k` = coverage; owner-slots `= k·m`). Derived from the code, not the abstract flow
model:

- **`target_sizes`** — `O(v log v)`: a largest-remainder apportionment (two `O(v)`
  remainder/stake sorts). The over-cap redistribution loop that fires only when a
  delegate's stake fraction exceeds `1/k` (so its share overflows the `m` cap) adds
  up to `O(v·m)` in the pathological single-mega-whale corner; a no-op otherwise.
- **`rebalance_topics`**:
  - *keep / shed* — sorting each delegate's previous set by rank:
    `O(Σ_d t_d · log m) = O(k·m log m)`.
  - *greedy fill* — per riser, scan all `m` indices and sort the eligible set:
    `O(m log m)`; across risers **`O(v · m log m)`**. (The per-index eligibility
    check is a linear `List.mem` over the delegate's growing owned set, adding
    `O(m · t_d)` per riser — dominated at incremental scale, but a real cost for a
    whale that owns most of `m` on a from-scratch seed.)
  - *min-cost repair* — each `augment` is a heap-less Dijkstra over the `v`
    delegate-nodes: `O(v²)` for the repeated min-selection plus `O(v·m·k)` for edge
    relaxation (every settled node scans `m` indices, each full index has `≤ k`
    owners), i.e. **`O(v² + v·m·k)` per stranded owner-slot**. `augment` runs once
    per stranded unit; let `S` be their number.

  Two regimes, and they differ by orders of magnitude:

  - **Incremental** (quiet / drift cycle, `prev ≠ []`): *keep* absorbs almost
    everything, so `S` is small — on the order of the churn lower bound
    `Σ_d max(0, Δt_d)` (`0` on a quiet cycle, `≤ 725` on the fixture's high-drift
    transition, §2.3). The rebalance is dominated by the `O(v · m log m)` greedy
    scan; repair is `O(S·(v² + v·m·k))` on top.
  - **From-scratch / post-migration** (`prev = []`): *keep* is empty, so all `k·m`
    owner-slots are placed fresh. Greedy places the bulk in `O(v · m log m)`, but
    whatever it strands feeds the repair, so the worst-case bound is
    `O(k·m · (v² + v·m·k))`. Empirically the seed is dominated by greedy (§2.3).

- **Per-cycle budget concern.** This runs **synchronously inside
  `select_distribution_for_cycle`** — i.e. within a single block's *application* at
  every cycle boundary (and, at genesis, for the whole in-flight cycle window). The
  cost is therefore paid against block time, not amortised. At Mainnet scale
  (`v ≈ 219`, `m = 8192`, `k = 8`): `v·m·k ≈ 1.4×10⁷` per augment, `v² ≈ 4.8×10⁴`.
  The **from-scratch seed is the case to watch**; §2.3 records its measured
  wall-clock against the block interval.

### 2.3 Empirical — Mainnet simulation (cycles 1269–1273)
`test_dal_committee_rebalance_mainnet.ml` seeds cycle 1269 from scratch on the
real `selected_stake_distribution` (~219 bakers) then rebalances 1270..1273 at
`number_of_topics = 8192, k = 8`. Every cycle: exact coverage `k`, the floor,
exact apportioned sizes; per-transition churn:

| transition | lower bound | moved | overhead |
|---|---|---|---|
| 1269→1270 | 25  | 25  | 0 |
| 1270→1271 | 33  | 37  | 4 |
| 1271→1272 | 14  | 14  | 0 |
| 1272→1273 | 725 | 725 | 0 |

Churn tracks the stake-fraction change and stays at (or, when the lower bound is
unrealizable, a few above) the minimum.

**Cost** (the `ci_disabled` `topic_rebalance_mainnet: benchmark` test, same params;
CPU time, 5-rep average):

| case | prev | wall-clock |
|---|---|---|
| from-scratch seed | `[]` | **~267 ms** |
| quiet cycle | own assignment | ~41 ms |
| high-drift 1272→1273 | 1272 assignment | ~76 ms |

**Not a concern relative to block time.** The from-scratch seed is the worst case
(~267 ms) but only runs at genesis and in the post-migration in-flight window
(§3, "Migration"); *regular* cycle boundaries are incremental (~40–75 ms). Even
the seed is `< 4 %` of an ~8 s Mainnet block, and it is paid on top of the
cycle-boundary block's existing sampler/stake work — comfortably within budget,
with no batching or off-block precompute needed at these params. (The bound scales
with `k·m` and `v`; a much larger `m` or `k` would warrant re-measuring.)

## 3. Files

The computation lives in `lib_protocol` (it is deterministic block-application
logic) and the assignment is per-cycle protocol storage. Delegates are keyed by
`Implicit_account_repr.t` (matching `stake_info` and the step-10 accounting);
converted to `Signature.Public_key_hash.t` only at the RPC boundary.

- **Pure core** — `dal_committee_repr.ml`: `target_sizes` (apportionment +
  feasibility) and `rebalance_topics` (keep / greedy / SSP min-cost repair), the
  `Dal_topic_rebalance_infeasible` error, and `assignment_encoding`.
  `topic_permutation` (9-b) is unchanged; the stateless `assign_topics` /
  `topics_count` / `topics_of_delegate` remain (still exposed / unit-tested) but
  no longer drive the committee.
- **Constants** — `number_of_topics` is *derived*
  (`= number_of_rows / lines_per_topic`, from the cryptobox geometry), not a
  standalone constant; `lines_per_topic` (bucket size `B`, default 1) and
  `dal_topic_coverage` (`k`) are the parameters. The shipped default is
  **`k = 4`** — a shownet bandwidth trade-off (per-line fault-detection margin
  `β^k ≈ 0.39 %` at `β = ¼`); **`k = 8` is a suggested stronger value**
  (`β^k ≈ 0.0015 %`) and is what the Mainnet simulation (§2.3) uses. `k`'s
  *magnitude* tunes fault detection (design.md §4) and dissemination redundancy;
  it does **not** enter the availability tally, whose soundness needs only that
  coverage equal `k` *exactly* — which Option B delivers for any `k`
  ([availability-accounting.md](availability-accounting.md)).
- **Storage** — `Storage.Dal_committee_assignment`: per-cycle
  `Cycle.Indexed_context.Make_map`, value `(Implicit_account_repr.t * int list)
  list`.
- **Cycle boundary** — `Delegate_sampler.select_distribution_for_cycle` reads the
  previous cycle's stored assignment (or `[]`), clamps `k' = min(k, v)`, calls
  `rebalance_topics`, and stores the result. Covers genesis
  (`init_first_cycles`) and every cycle-end. Infeasible ⇒ store `[]` (never abort
  a block). GC in `clear_outdated_sampling_data`.
- **Consumers read the single stored source of truth** (no independent
  recompute): `Dal_committee_storage.{topic_assignment, line_assignment,
  delegate_to_line_count}`. (Step-10 availability accounting is *stake*-weighted,
  so it reads the cycle stake via `Dal_slot_storage.delegate_to_stake_for_levels`
  — a separate source, not the stored assignment; availability-accounting.md.)
  Exposed via `Alpha_context.Dal.Committee`.
- **RPC** — `dal/topic_assignment` (`lib_plugin`) reads the stored assignment;
  `shards` untouched.
- **Migration** — tolerate-empty: `prepare_first_block` does not recompute the
  in-flight cycles, so the assignment map is empty for the window right after a
  protocol migration until the next cycle-ends seed it; consumers treat absent as
  empty.

## 4. Tests

- **Unit** (`test_dal_committee_rebalance.ml`): exact coverage `k`, floor, exact
  sizes, well-formedness, determinism, from-scratch seeding, **zero churn on a
  quiet cycle**, **minimal churn on stake drift** (= `Σ max(0,Δ)`), leaver/joiner,
  infeasible-parameter errors, the **`k' = min(k, v)` clamp** (`v < k` ⇒ coverage
  `v`, every delegate owns every topic — §2.1), and **near-minimality against
  brute-force ground truth** on tiny instances (the safeguard behind §2.2: the
  algorithm's moved-binding count matches, or is a small bounded overhead above,
  the true min-cost optimum — observed max gap `2`).
- **Mainnet** (`test_dal_committee_rebalance_mainnet.ml`): the cycle sequence
  above (exact coverage / floor / sizes every cycle, churn `≥` and near the lower
  bound, guard tightened to the observed overhead; the fixture is
  `topic_assignment_mainnet_data.ml`); an **encoding round-trip + zero-churn
  re-seed** at Mainnet scale (`assignment_encoding` encode→decode is the identity,
  and re-seeding from the decoded assignment with unchanged stake moves `0`
  bindings — the consensus-fork hazard); and the `ci_disabled` **benchmark** (§2.3).
- **Consensus degradation** (`test_dal_committee_rebalance_consensus.ml`): a
  context test that both an **absent** assignment (migration in-flight window) and
  an explicitly stored **`[]`** (the infeasible fallback) leave the stored-
  assignment consumers (`topic_assignment`, `delegate_to_line_count`) returning
  empty — no crash, delegates get no topics.
- **Tezt** (`tezt/tests/zodal.ml`): the full committee / 9-c / attestation suite
  passes 20/20 under Option B. Two behavioural facts worth remembering when
  tuning tests: (i) small committees clamp coverage to `v` (§2.1); (ii) exact
  coverage gives slightly higher inter-delegate topic overlap than the stateless
  scheme (smaller union), so union-coverage margins are a touch tighter — the
  two-small-bakers availability threshold was lowered 58%→53% to keep a
  comfortable margin across the daemon run's cycle boundaries.

## 5. Out of scope / follow-up

- Node `Join`/`Leave` of the assigned topics (9-c) and `π` / per-level rotation /
  the `line_assignment` RPC (9-b) — both already present on `zodal-poc-publish`
  and unaffected (they consume `topic_assignment`, whose shape is preserved).
- Seeding the in-flight cycle window on protocol migration (currently
  tolerate-empty, §3).

## 6. Alternatives considered

Option B (§2) trades *exact size* for *exact coverage `k` + small-baker floor +
near-minimal cross-cycle churn (at the cost of protocol state)*.

### A0 — Stateless top-`ceil` ranking (the scheme Option B replaced)
Each delegate independently takes its `ceil(k·frac·m)` lowest-`blake2b(pkh‖·)`
indices. Stateless, exact size, floor, maximally stable — but per-index coverage
is only `≈ Poisson(k)`, so some topics are uncovered unless `k ≳ ln(m)`. The
Mainnet sweep (real `selected_stake_distribution`, `assign_topics`):

| number_of_topics | k | floored (=1) | count min/med/max | coverage mean / min / #zero |
|---|---|---|---|---|
| 256    | 4 | 67% | 1 / 1 / 101    | 4.61 / 0 / 1 |
| 8192   | 4 | 15% | 1 / 10 / 3216  | 4.01 / 0 / **100** |
| 32768  | 4 | 0%  | 2 / 37 / 12862 | 4.00 / 0 / **381** |
| 8192   | 8 | 2%  | 1 / 19 / 6431  | 8.01 / **1** / 0 |

The `#zero` column (uncovered topics) is the reason it was rejected: a line on an
uncovered topic is checked by no one. `k=8` only *masks* it at `8192`
(`ln 8192 ≈ 9`); the hole count is an artifact of the independent-`ceil`
selection, not a law of the mechanism — which is exactly what Option B's exact
coverage removes, letting a smaller `k` suffice at the same `f^k` soundness.

The holes are only half the cost. Poisson coverage is also **skewed** — the
maximum per-index coverage `κ = max_ℓ coverage(ℓ)` runs well above `k` (the same
sweep shows a heavy upper tail) — and per
[availability-accounting.md](availability-accounting.md) a skew `κ > k` *raises*
the availability safety threshold to `β + ρ·κ/k`, shrinking the tolerable
Byzantine stake independently of whether any topic is actually uncovered. So the
stateless scheme fails availability soundness on two counts (holes *and* skew);
Option B's exact `κ = k` fixes both.

### A1/A2 — Stateless sampler / contiguous partition
Sampler draws give only *expected* size/coverage (size is a random variable; a new
seed reshuffles everything). A stake-proportional ring partition gives near-exact
sizes and exact coverage but a single stake change shifts every downstream
delegate (mass churn). Both ✗ stability and/or floor.

### C — Stateless rendezvous + floor patch (C3)
Rendezvous (the `k` highest `u^(1/stake_d)` owners per index → **exactly `k`**)
plus an additive floor patch for small bakers. Same exact-`k` coverage + floor as
Option B, **without protocol state** — churn is bounded by construction (it
re-draws, churning at every margin a neighbour crosses, but never reshuffles).
The live *stateless* alternative to Option B; its cost is the determinism hazard
of the weighted score `u^(1/stake)` (floating-point / transcendental), needing an
integer-exact weighted-rendezvous comparison with a proven precision bound.

### Option B vs C3
Option B gives **minimal churn** (a stateful delegate keeps its set across quiet
cycles → ~0 churn, vs C3's re-draw churn at every margin) and trivially
deterministic integer arithmetic, at the price of consensus state + a
cycle-boundary recompute + migration/GC. The project chose Option B.

### Summary

| scheme | exact size | floor | coverage | cross-cycle churn | state |
|---|---|---|---|---|---|
| A0 top-`ceil` | ✓ | ✓ | ≈`k` (holes possible) | minimal | none |
| A1 sampler | ✗ | ✗ | expected `k` | high | none |
| A2 partition | ≈ | ✗ | exact `k` | high | none |
| C3 rendezvous+floor | `≥ ceil` | ✓ | exact `k` | bounded (re-draw) | none |
| **B stateful (chosen)** | apportioned | **✓** | **exact `k`** (clamped to `v`) | **near-minimal** | **protocol** |
