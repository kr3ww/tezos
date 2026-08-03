# ZODA DAL — spec.md (code-derived) vs. dal-pq-notes (design) comparison

Compares the reverse-engineered [spec.md](spec.md) against the original design
notes in `dal-pq-notes/`, for the two mechanisms: **line assignment** and **how a
slot is declared available**. Focus is on **properties and invariants**.

Design sources compared: `step-9a-topic-assignment.md`, `step-9b-line-assignment.md`,
`availability-predicate.md`, `availability-accounting.md`, `attestation-interface.md`,
`design.md` §3/§4.

## Verdict

**Strong agreement on the load-bearing invariants.** The two core properties —
(1) line assignment gives every topic **exactly `k` distinct owners** via the
stateful min-churn rebalance (Option B), and (2) a slot is available iff **both**
dimensions clear a **stake-weighted** threshold (the AND) — match the design
exactly, and the code implements the very anti-patterns the design warns against
(distinct-union whale forge, raw-line over-count) as passing/failing tests.

The discrepancies are: **one parameter-default mismatch** (`k`), **one
implementation divergence** (the `π` seed), **one imprecise soundness claim** in a
code comment (the `β ≤ 25%` tolerance at `T = 80%`), and a handful of **stale
doc / naming** lags. None overturns a core invariant, but A1, A2 and B2 are
property-level and worth resolving. **A2 has since been fixed** (π now hashes both
roots — see the A2 entry below).

---

## A. Line assignment

### A1 — ✅ RESOLVED (docs refreshed): `dal_topic_coverage` `k` = 8 (design) vs 4 (code) — property-level

> **Fixed (align docs to code; value kept at 4 per maintainer decision).** `step-9a`
> no longer asserts a "default 8": it states the shipped default is **`k = 4`** and
> reframes **`k = 8` as a suggested stronger value** (the Mainnet simulation's `k`),
> with the per-line detection numbers (`β⁴ ≈ 0.39%` vs `β⁸ ≈ 0.0015%` at `β = ¼`).
> **No false *security* statement was involved** — the availability-soundness window
> `[ρ+β, f]` (β ≤ 25%, T = 80%) is independent of `k`'s magnitude: it needs coverage
> to equal `k` *exactly* (Option B delivers that for any `k`), and `stake_sum` keeps
> `k` out of the tally. `k` tunes only fault detection (`β^k`) and dissemination
> redundancy, both stated by k-general formulas that remain correct at `k = 4`. The
> only literally-false statements were the two "default 8" lines, now corrected. The
> `k = 8`-anchored examples in `availability-*`/`design.md` are explicitly
> conditioned "at `k = 8`", so they stay valid (left as-is). Original analysis below.

- **Design:** `step-9a` §2.1 (line 78) and §3 (line 210) and the summary table
  (line 331) all state **default `k = 8`**. `availability-predicate`/`-accounting`
  and `design.md` §3/§4 pin their example numbers to `k = 8`: the **whale bar
  `1/k = 12.5 %`** and the detection margin `β^k` (`0.0015 %` at `β = ¼`).
- **Code:** `default_parameters.ml:197` `dal_topic_coverage = 4`. Its own comment
  justifies 4 as a *shownet trade-off* ("exercises `k > 1` while keeping attester
  bandwidth low; a production value would be set from a stricter `β^k` target").
- **Consequence (invariants shift):** at `k = 4` the **whale bar is `1/k = 25 %`**,
  not 12.5 %, and the detection/forge margin is `β^4` (`0.39 %` at `β = ¼`) not
  `β^8`. `traps_fraction` was retuned to `1/15000` for `k = 4, m = 1024`
  accordingly. The **mainnet rebalance test still uses `k = 8`**
  (`test_dal_committee_rebalance_mainnet.ml`), so the design's example numbers do
  survive in tests — but the *shipped default* is 4. The design docs were not
  updated to the shownet default.

### A2 — ✅ RESOLVED (was: `π` seeded by `row_root` only vs. the full commitment) — property-level

> **Fixed (option 2 — align code to docs).** `Dal_committee_repr.topic_permutation`
> and the node replica `lib_zodal_node/topic_permutation.permutation` now both seed
> `π` from `blake2b(row_root ‖ col_root ‖ index)` (both roots), matching every
> design doc and both `.mli`s. Two regression tests pin it — "topic_permutation
> depends on both roots" in `test_topic_assignment.ml` (protocol) and
> `test_topic_permutation.ml` (node) — each asserts that a `col_root`-only change
> flips `π`; both were confirmed to **fail** against the old `row_root`-only seed
> (mutation-checked) while the pre-existing "differs per commitment" test still
> passed, reproducing the exact blind spot. The `line_assignment` RPC cross-check
> tezt ("committee-driven subscription") confirms node↔protocol byte-equality at
> runtime. Original analysis below.

- **Design:** every doc says the per-slot permutation is a function of the **whole
  commitment**: `step-9b` line 49 (`π = rank by blake2b(commitment ‖ index)`) and
  line 109 (via `Commitment.to_bytes`), `design.md` §4 line 705 (`π = H(commitment)`),
  `availability-*` (`π = H(commitment)`). The stated property is "**differs per
  commitment** ⇒ per-publication unpredictability" (`step-9b` §4).
- **Code:** `dal_committee_repr.ml:87-90` seeds `π` from **`commitment.row_root`
  only** ("Seeded by the row-root only, matching the DAL node's permutation"). The
  module's *own* `.mli` still documents it as `blake2b(commitment ‖ index)`.
- **Consequence (invariant weakened):** the "differs per commitment" property is
  in fact "**differs per `row_root`**". Two publications sharing a `row_root` but
  differing `col_root` would draw the **same** `π` — practically impossible (the
  data determines `row_root`), but a formal weakening; and the producer's grinding
  surface is `row_root`, not both roots. Intentional (node parity) but diverges
  from *all* design docs and the `.mli`. (Note: `design.md` uses
  `expand(H(row_root ‖ col_root))` for the Fiat–Shamir challenge `E` — a *different*
  hash — so the "both roots" wording is genuinely about `π` here, not `E`.)

### A3 — ✅ RESOLVED (was: STALE DOC — `step-9b` lags `step-9a` and the code)

> **Fixed.** `step-9b` §2 now states `nb_topics` is *derived* from the cryptobox
> geometry (not a "standalone 8192 constant TODO"), and its §3 "Committee level"
> note now says `line_assignment` reads `T_A` at the committee level (matching the
> code), not at `~level`. The `topic_permutation` bullet also updated to the
> both-roots seed (A2). Original below.

Two claims in `step-9b` are contradicted by `step-9a` and by the code (code is
correct / ahead):

- **(i)** `step-9b` §2 "Placeholder decoupling" (lines 70-74): "`nb_topics` is
  currently a standalone constant (8192), *not yet* derived from a slot's actual
  `m` — the open 9-a TODO." But `step-9a` §3 (line 207) and the code both **derive**
  `number_of_topics = number_of_rows / lines_per_topic` from the cryptobox geometry
  (`dal_committee_storage.ml:28`). The TODO is resolved; `step-9b` is stale.
- **(ii)** `step-9b` §3 Notes (lines 123-126): "`line_assignment` uses the same
  `~level` for both the slot lookup and `T_A`. Aligning `T_A` to the slot's
  *committee* level … is an attestation (step 10) concern, **not needed** for the
  9-b/9-c plumbing." But the code's `line_assignment`
  (`dal_committee_storage.ml:90-96`) **does** read `T_A` at
  `committee_level = published_level + attestation_lag − 1`. The code implements the
  step-10 alignment that `step-9b` deferred — code ahead of doc, not a bug.

### A4 — ✅ RESOLVED (was: MINOR — naming / stale references)

> **Fixed.** `step-9a` §3 now lists the stored-assignment consumers as
> `{topic_assignment, line_assignment, delegate_to_line_count}` and notes the
> step-10 stake tally reads `delegate_to_stake_for_levels` (a separate source);
> the consensus-degradation test list dropped the stale
> `delegate_to_topics_for_levels`. The `dal_committee_storage.mli`
> `topic_assignment` docstring now credits the stored `rebalance_topics` output,
> not `assign_topics`. Original below.

- `step-9a` §3 (line 221) names the step-10 consumer
  `Dal_slot_storage.delegate_to_topics_for_levels`; after the stake-sum migration
  the code has `delegate_to_stake_for_levels` (+ `delegate_to_line_count`). Renamed
  topics→stake.
- `dal_committee_repr.mli`/`dal_committee_storage.mli` docstrings still credit the
  stateless `assign_topics` for `topic_assignment`, though production reads the
  stored **`rebalance_topics`** output (already flagged in spec.md §9 #1; `step-9a`
  §3 line 205 correctly says `assign_topics` "no longer drives the committee").

### A5 — CONSISTENT (confirmations)

All of the following match design ↔ code ↔ tests: Option B is the chosen scheme;
**exact coverage `κ = k`** (post-condition checked, asserted by all rebalance
tests); **floor 1 / cap `m`**; **largest-remainder apportionment** of `k·m`
owner-slots (and the design *explicitly* accepts apportioned-not-exact sizes,
`step-9a` §2.1 lines 70-72, so spec.md §9 #2 is a non-issue: it is by design);
**`k' = min(k, v)` clamp**; **near-minimal (not global-min) churn**, brute-force
optimality gap ≤ 2 (`step-9a` §2.2/§4); feasibility errors (`v < k`,
`v > k·m`); **empty-`[]` fallback** on infeasibility (never abort a block);
computed in `select_distribution_for_cycle`, stored per cycle, GC'd; determinism /
order-independence / bit-identical.

> Modeling note (not a discrepancy): the availability **theorem** hypotheses
> (`availability-accounting` §"Toward a theorem" (H-model), `availability-predicate`
> Setup) assume `|assigned(a)| = ⌈k·σ·m⌉` *exactly*. Option B uses largest-remainder
> sizes (`≈ ⌈k·σ·m⌉ ± 1`) but delivers `κ = k` **exactly** — which is the property
> the theorem's deterministic corner actually needs at `β = ¼` — so the conclusions
> hold a fortiori.

---

## B. How a slot is declared available

### B1 — CONSISTENT (the whole core predicate)

`design.md` §3, `availability-predicate.md`, `availability-accounting.md`,
`attestation-interface.md` all specify, and the code + tests confirm:

- **Two bits per slot**, row at `2·slot`, col at `2·slot+1`, set **independently**
  (`design.md` §3 line 325, `attestation-interface` §Seam 2 ↔
  `dal_attestations_repr.ml` `data_index`, `dimension_offset`).
- **Stake-weighted per-dimension tally** `count_dim = Σ_{a∈attesters(dim)} σ_a`,
  evaluated over `Z` (`stake_sum` / `stake_threshold_reached`).
- **Availability = the AND**: `rows ≥ T_row·Σσ AND cols ≥ T_col·Σσ` (`mk_status`
  `is_proto_attested`); denominator = total committee stake from
  `Delegate_sampler.stake_info`; default `T_row = T_col = 80`.
- The design's rejected alternatives are encoded as tests: **distinct-union is
  unsound** (whale forge) → `test_whale_cannot_forge`; **AND, not OR** →
  `test_dal_attestation_single_dimension`; boundary/positive → `test_split_threshold`.
- `availability-accounting` step 1 mandates using **direct stake weight, not
  `delegate_to_shard_count`** (to avoid the whale-cap distortion); the code's
  numerator/denominator use `stake_info` stake weights, and the line count is used
  only as the **committee-membership gate** (`record_number_of_attested_shards`
  gates on `line_count > 0`, then counts by stake). Exactly as specified.

### B2 — ✅ RESOLVED (comment); ⚠️ residual policy question — was: `T = 80%` tolerates `β ≤ 20%` for liveness, not `≤ 25%` — property-level

> **Comment fixed.** `default_parameters.ml`'s threshold comment now states the
> tolerance precisely: `β ≤ 25%` is the *window-existence* condition; at `T = 80%`
> safety holds for `β ≤ T−ρ = 30%` and liveness for `β ≤ 1−T = 20%` (binding), and
> `T = f` is the liveness edge (no honest-dropout headroom). No behavior change —
> `T = 80%` matches `design.md` §3.
>
> **Still open (policy, needs a decision — not a code/doc bug):** `T = 80%` leaves
> zero headroom for honest dropout/latency at the `β = 20%` operating point (every
> honest delegate must attest *both* dimensions for a slot to clear). If the
> shownet wants dropout tolerance or to survive `β` up to 25%, `T` must drop toward
> `ρ+β = 75%`, trading the 30pp safety margin over the reconstruction floor. This
> is a deliberate parameter choice, left to the maintainers. Original analysis
> below.

- **Code comment** (`default_parameters.ml:225-227`, now corrected): previously
  "80% at rate 1/2 … tolerates a Byzantine stake minority `beta ≤ 25%` (window
  `[rho+beta, f]`)."
- **Design (precise):** `availability-accounting` lines 167-169 and
  `availability-predicate` lines 171-176: any `T ∈ [ρ+β, f]` works; at `β = 25%`
  the window `[0.75, 0.75]` **collapses to the single point `T = 0.75`**;
  `T = 0.80` corresponds to `f = 0.80 ⇔ β = 0.20` and "**sits at the liveness edge
  `T = f`**".
- **Consequence:** `β ≤ 25 %` is the condition for a valid `T` to *exist at all*,
  **not** the tolerance *at the chosen `T = 80 %`*. At `T = 80 %` the actual
  tolerances are **liveness `β ≤ 20 %`** and safety `β ≤ 30 %`; the binding one is
  liveness. At `β = 25 %` a fully-attesting 75 %-honest committee yields
  `count_σ = 0.75 < 0.80`, so the slot is **never** declared available — liveness
  breaks. Moreover, sitting *at* `T = f` means **zero tolerance for honest dropout
  / latency** even at the design's `β = 20 %` operating point (every honest
  delegate must attest, in both dimensions, to reach the verdict). The design docs
  are internally correct; the **code comment conflates window-existence with
  at-`T` tolerance**.

### B3 — ✅ RESOLVED (was: STALE DOC — `availability-accounting` step 5 vs. `design.md` §3 & code)

> **Fixed.** `availability-accounting` migration step 5 now says the
> `attested_shards` / `total_shards` fields are kept by name and repurposed to a
> basis-point stake-coverage summary (matching the code and `design.md` §3), not
> renamed to raw `attested_stake` / `total_stake`. Original below.

- `availability-accounting` "Migrating…" **step 5** (lines 475-478): rename the
  skip-list cell's `attested_shards`/`total_shards` → `attested_stake`/`total_stake`,
  reinterpreting them as the **raw stake** numbers.
- **Code & `design.md` §3** (line 372-374, up to date): the names are **kept** and
  the fields **repurposed as a basis-point stake-coverage summary**
  (`attested_shards = coverage_bps(rows) + coverage_bps(cols) ∈ [0, 20000]`,
  `total_shards = 2·10000`), *not* raw stake.
- Informational only — the refutation consumer reads the `is_proto_attested`
  **bool**, not these fields (`zodal_slot_repr.ml:1483` `is_commitment_attested`),
  so no behavioral impact. `availability-accounting` step 5 simply lags `design.md`
  §3 and the code.

### B4 — ✅ RESOLVED (was: MINOR — plan vs. impl / naming)

> **Fixed.** `availability-accounting` step 3 now names the dedicated
> `stake_threshold_reached` (not a reuse of the line-count `is_threshold_reached`);
> `attestation-interface` now names the `is_proto_attested` verdict (via
> `stake_threshold_reached`) instead of `is_commitment_attested`. Original below.

- `availability-accounting` step 3 planned to *reuse* `is_threshold_reached` with
  `~number_of_shards:total_stake`; the code instead added a dedicated
  `stake_threshold_reached` (over `Z`) and left `is_threshold_reached` (line-count
  form) exported but **off** the availability path (spec.md §9 #4). Same behavior.
- `attestation-interface` line 121 names the predicate `is_commitment_attested`;
  the block-finalization verdict is `is_proto_attested`. `is_commitment_attested`
  exists but is the refutation-cell reader.

### B5 — CONSISTENT (legacy single threshold, resolving spec.md §9 #3)

The legacy single `attestation_threshold = 66` (`default_parameters.ml:219`) has
**no reader on the ZODA availability path** in `lib_protocol` (verified by grep);
it is retained in the constants record, plumbed through `raw_context`/`dal_storage`
and exposed to the plugin, where `dal_plugin_registration.ml:114` explicitly labels
it "the legacy single threshold, whereas ZODA [uses rows/cols]". So it is
**vestigial for availability but intentionally exposed** — matching `design.md` /
`availability-accounting` step 6, which speak only of `T_row`/`T_col`.

---

## Discrepancy table

| # | Area | Type | Design says | Code does | Property-level? |
|---|---|---|---|---|---|
| A1 ✅ | line asgn | param default (**docs fixed**) | `k` default **8** | `k = 4` (shownet); docs now say "4, 8 suggested" | yes — whale bar, `β^k` margin (no security claim false) |
| A2 ✅ | line asgn | impl divergence (**fixed**) | `π = H(commitment)` (both roots) | now `π = H(row_root ‖ col_root)` — matches | yes — per-publication unpredictability |
| A3 ✅ | line asgn | stale doc (**fixed**) | `step-9b`: `nb_topics` a constant TODO; `T_A` at same level | `step-9b` now says derived-from-geometry + `T_A` at committee level | no (code ahead) |
| A4 ✅ | line asgn | naming (**fixed**) | `delegate_to_topics_for_levels`; `assign_topics` drives | docs+`.mli` now name `delegate_to_stake_for_levels` / `rebalance_topics` | no |
| B2 ✅ | availability | imprecise claim (**comment fixed**) | window exists iff `β ≤ 25%`; `T=80%` at liveness edge `β=20%` | comment now states this precisely; value `T=80%` unchanged (policy Q open) | yes — liveness tolerance |
| B3 ✅ | availability | stale doc (**fixed**) | rename fields → raw `attested_stake` | `availability-accounting` step 5 now says names kept, basis-point coverage | no (informational) |
| B4 ✅ | availability | naming / plan (**fixed**) | reuse `is_threshold_reached`; `is_commitment_attested` | docs now say `stake_threshold_reached` / `is_proto_attested` | no |

**Consistent (no action):** exact `κ = k` coverage, floor/cap, apportionment,
`k'=min(k,v)` clamp, near-minimal churn (gap ≤ 2), feasibility/empty-fallback,
determinism (A5); the entire two-bit stake-weighted AND predicate and its rejected
alternatives (B1); the vestigial single threshold (B5).
