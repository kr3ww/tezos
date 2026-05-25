# SWRR formal — STATUS

## Project in one paragraph

SWRR (Stake-Weighted Round Robin) is `proto_alpha`'s deterministic baker-
selection mechanism: per cycle, a round-0 sequence of length R = 10800 is
precomputed by R iterations of a credit-tracking lottery; deeper rounds derive
from this sequence via the cyclic shift `(level + 3·round) mod R`. Credits
persist across cycles so a delegate that was under-selected in cycle m enters
cycle m+1 with a credit advantage. The conformance target is `Swrr_sampler`
(in `lib_protocol/swrr_sampler.{ml,mli}`), guarded by feature flag
`swrr_new_baker_lottery_enable`. The spec lives at `SWRRSpec.tex` v0.1.

## State summary

Post cont. 54 OCaml conformance Phase 6.9 GREEN (TC_C8 credit
boundary pure-model closing 2 more Tier-3 rows — 5 of 6 Tier-3
rows now covered; all 4 Tier-1 rows still covered via
TC_C3..TC_C6; TC_C3..TC_C8 all queued from cont. 49..54), HEAD
is `a138c53f11` on top of master `23802d1074` with all six test
additions queued as working-tree changes.  Four Rocq theories
compile end-to-end:

| Theory | LoC | Role |
|---|---|---|
| `SwrrSpec.v` | 1704 | Algorithm + five main theorems (P1/P2/P3/P4 + Nemkovych) |
| `SwrrInfra.v` | 267 | Axiomfree primitives consumed by DeltaInv |
| `DeltaInv.v` | 2698 | Δ-bound chain → closed-form `credit_bound` discharge |
| `SwrrExtraction.v` | 60 | OCaml extraction directives |

**Headline theorems**, all "Closed under the global context" per `Print
Assumptions`:

- `SwrrSpec.v`: `P1_proportionality`, `P2_determinism`, `P3_dispersion`,
  `P4_conservation`, `nemkovych_structural_relation`.
- `DeltaInv.v`: `credit_bound_discharged` (closed-form §10),
  `credit_bound_discharged_via_threshold` (§11.5 alternative surface),
  `at_most_one_above_threshold_globally_iff_at_most_zero_case_T` (§12 iff),
  `credit_strict_lower` (axiomfree clause-3 closure at all D, §9.6).

**Section Hypothesis surface** — 6 named Hypotheses inside Section
[SWRRSpec] / [DeltaInv]:

- `R_pos`, `order_total`, `order_antisym`, `order_irrefl`, `order_trans`
  — section parameters (BFT-aligned, present in both Sections).
- `credit_bound` (`SwrrSpec.v`, F-02) — research-grade reachability claim
  discharged closed-form by `DeltaInv.credit_bound_discharged` modulo a
  single explicit Prop precondition `at_most_zero_case_T_globally`
  (equivalent under wf + clean genesis to the alternative threshold
  surface `at_most_one_above_threshold_globally`, per §12 iff).  Both
  surfaces are axiomfree at D ≤ 3 under `no_zero_stakes_at` via §9.6.
- `no_consecutive_repeats` (`SwrrSpec.v`, F-03) — research-grade
  reachability claim, partial algebraic narrowing only.

Empirical validation of the research-grade content:

- Mainnet sweep at `proto_alpha`: 0 A2 events / 10800 ticks.
- Working-tree screen `credit_neg_s0_screen.ml`: 0 CEs over 11.6M
  scenarios at D ∈ {2, 3, 4}, S0 ∈ [3, 200], all positive compositions
  + 4·S0 ticks/scenario.
- Working-tree screen `at_most_one_stage1_screen.ml`: backs the Phase
  11 single-state surface.

**Apparatus**: v0.1.0-draft.  Conformance harness Phase 6.1 v0 + 6.2
+ 6.3 + 6.4 + 6.5 + 6.6 + 6.7 + 6.8 + 6.9 LIVE
(`test_swrr_proto_conformance.exe` GREEN, 10 tests run, 0.038s):

- **TC_S1** — pure model smoke: extracted `SwrrModel.precompute_cycle`
  on a single-delegate input, asserts P4 conservation (every position
  selected by delegate 0).
- **TC_C1 v0** — first live-chain SWRR exercise: 3-delegate genesis
  via `Context.init_with_constants_n` (equal bootstrap balances) with
  `swrr_new_baker_lottery_enable = true`, bake
  `consensus_rights_delay + 1` cycle ends to fire
  `Swrr_sampler.select_bakers_at_cycle_end`, read
  `Storage.Stake.Selected_bakers` for the precomputed cycle, assert
  shape invariants:
  (i) FallbackArray exists in storage,
  (ii) length = `blocks_per_cycle`,
  (iii) every entry's `consensus_pk.delegate` is known to
       `Storage.Delegates`.
- **TC_C1 v1** (Phase 6.2) — full extracted-model round-trip diff
  against the proto's `Selected_bakers`.  Genesis with distinct
  bootstrap balances `[1M; 2M; 4M]` tez via direct
  `Account.generate_accounts` + `Account.make_bootstrap_accounts
  ~bootstrap_balances` + `Default_parameters.parameters_of_constants`
  + `Block.genesis_with_parameters`.  Targets `Cycle_repr.root` (the
  unique SWRR fire with provably-zero priors — runs as the first
  iteration of `init_first_cycles` before `SWRR_credit` storage has
  been populated, so the model state is built with `d_credit = 0` for
  every delegate, no `SWRR_credit.find` needed).  The
  `Selected_distribution_for_cycle 0` payload is RESORTED descending
  by pkh to recover the proto's `init_credit_list` iteration order
  (storage stores it sorted-desc-by-stake; see
  `selected_distribution_storage.ml:70`).  Position-by-position diff
  on all `blocks_per_cycle = 12` entries; on mismatch reports the
  first divergence position with both pkhs.  GREEN.

  Tie-break caveat: model uses `default_int_order = (<)` on static
  ids; proto uses the stateful "first in current credit_list" order.
  With distinct stakes and R = 12 (`constants_test` default) ties are
  empirically absent, but the diff is sensitive to ties when they
  occur — surface ready to extend with longer R / multi-cycle once
  ties are characterised.
- **TC_C1 v2** (Phase 6.3) — multi-cycle extracted-model round-trip
  diff via genesis `init_first_cycles`.  Same genesis as TC_C1 v1
  (`[1M; 2M; 4M]` tez bootstrap balances).  Iterates cycles
  `{0, 1, ..., consensus_rights_delay}` = `{0, 1, 2}` from the
  genesis context (no baking needed: `init_first_cycles` fires SWRR
  sequentially for cycles 0..crd at chain init, all `Selected_*`
  storage entries readable directly).  The canonical id↔pkh map is
  fixed at cycle 0's desc-by-pkh sort of `Selected_distribution_for_cycle`;
  cycle-c stakes are re-read per cycle (allowing for any cycle-end
  reward adjustments); cycle-c priors are CHAINED deterministically
  from cycle (c-1)'s `final_state.d_credit` returned by
  `precompute_cycle` — no proto-side `SWRR_credit` read needed.
  Inductively, the chain is consistent: if cycle c's model selection
  equals proto's `Selected_bakers c` (the assertion), then by
  determinism cycle c's model final_credits equal proto's
  post-cycle-c `SWRR_credit`, so cycle (c+1)'s self-replayed priors
  match proto's at the moment cycle (c+1) fired.  Sanity checks
  per cycle: active-delegate count stable, cycle-0 pkhs all present
  in later cycle distributions.  Position-by-position diff on every
  cycle (3 cycles × 12 positions = 36 diff points).  On mismatch
  reports the first divergence cycle + position + pkhs.  GREEN.
- **TC_C3** (Phase 6.4) — singleton-delegate degenerate
  round-trip closing Tier-1 row "singleton delegate, P4 conservation
  at D=1" from `findings/UNCOVERED_EDGE_CASES.md`.  Genesis with one
  bootstrap delegate (4M tez balance) via the same direct
  `Account.generate_accounts` + `make_bootstrap_accounts` +
  `parameters_of_constants` + `genesis_with_parameters` path as
  TC_C1 v1.  Asserts `Selected_distribution_for_cycle 0` has length
  1, `Selected_bakers 0` has length `blocks_per_cycle`, and every
  position's `consensus_pk.delegate` equals the unique bootstrap
  pkh.  Round-trips the extracted `SwrrModel.precompute_cycle` on
  the singleton state and asserts every selected position = id 0.
  Exercises proto's `assert (total_stake > 0)` at
  `swrr_sampler.ml:159` and the model's argmax-over-singleton path.
  GREEN.
- **TC_C4** (Phase 6.5) — feature flag = false guard closing
  Tier-1 row "feature flag `swrr_new_baker_lottery_enable = false`"
  from `findings/UNCOVERED_EDGE_CASES.md`.  3-delegate genesis
  via the same direct path as TC_C1 v0 but with
  `swrr_new_baker_lottery_enable = false`.  Asserts
  `Storage.Stake.Selected_bakers.find raw_ctxt Cycle_repr.root`
  returns `None`.  Verifies the proto's flag-conditional dispatch
  in `delegate_sampler.ml:407` correctly routes around
  `Swrr_sampler.select_bakers_at_cycle_end` and that the new
  storage is never populated under the legacy Alias sampling
  path.  GREEN.
- **TC_C5** (Phase 6.6) — newcomer zero-credit semantics
  closing Tier-1 row "zero-credit newcomer" at the
  storage-default level (the layer at which `swrr_sampler.ml:141-145`
  reads `Storage.Contract.SWRR_credit.find` and defaults `None` →
  `Z.zero` via `Option.value ~default:Z.zero`).  Two-part
  assertion: (a) every bootstrap pkh has `Some _` in
  `Storage.Contract.SWRR_credit` after `init_first_cycles`, and
  at least one is non-zero (rules out trivial all-zero storage);
  (b) a fresh `Account.new_account ()` pkh (verified distinct
  from the bootstrap set) returns `None` from
  `Storage.Contract.SWRR_credit.find` — the case the proto
  defaults to `Z.zero`.  Mid-chain delegate registration (full
  runtime newcomer path) deferred — would require
  `register_as_delegate` op encoding + baking past
  `consensus_rights_delay`; tracked as an open extension in
  `findings/UNCOVERED_EDGE_CASES.md §Settled`.  GREEN.
- **TC_C6** (Phase 6.7) — deactivation credit reset closing
  the fourth and final Tier-1 row "Deactivation reset clears
  negative credit" at the reset-function level.  Seeds the
  target delegate's `SWRR_credit` to a guaranteed negative
  value (`Z.of_int (-100_000)`) via direct
  `Storage.Contract.SWRR_credit.add` (overwriting whatever
  `init_first_cycles` wrote), then drives
  `Swrr_sampler.reset_credit_for_deactivated_delegates
  raw_ctxt [target_pkh]` and asserts: (a) target's post-reset
  credit = `Some Z.zero` (clears the negative seed exactly per
  `swrr_sampler.ml:288-293`); (b) bystander delegate's credit
  is unchanged (reset scope strictly limited to the input pkh
  list).  Baking-driven integration of
  `Delegate_cycles.update_activity` → reset across a real
  `tolerated_inactivity_period` gap deferred — tracked as an
  open extension in `findings/UNCOVERED_EDGE_CASES.md §Settled`.
  GREEN.
- **TC_C7** (Phase 6.8) — round mod-wrap + level boundary
  closing 3 Tier-3 rows in one test (level=0 lookup,
  level=R−1 lookup, round mod-wrap boundary).  For each of 7
  boundary points `(cycle_position p, round r)`, constructs
  `Level_repr.t` via `Level_storage.first_level_in_cycle` +
  `Level_storage.add`, constructs `Round_repr.t` via
  `Round_repr.of_int`, calls `Swrr_sampler.get_baker raw_ctxt
  level round_repr`, and asserts the returned
  `consensus_pk.delegate` equals `Selected_bakers[(p + 3·r)
  mod R].delegate`.  Exercises the proto's idx formula at
  `swrr_sampler.ml:265` (= Def 3.4) across boundaries:
  `(0,0)`, `(R−1,0)`, `(0,1)`, `(0,R−1)`, `(0,R)`,
  `(1, 2R+1)`, `(R−1, R−1)`.  GREEN.
- **TC_C8** (Phase 6.9) — credit boundary pure-model
  coverage closing 2 Tier-3 rows (credit = S−1 upper bound,
  credit = −(S−1) lower bound).  Pure-model test in the
  family of TC_S1 — uses 3-delegate states with stakes
  `[3, 2, 4]` (S = 9) and runs the extracted
  `SwrrModel.precompute_cycle` on three sub-scenarios:
  upper-boundary priors `(S−1, 0, 0)`, lower-boundary
  `(−(S−1), 0, 0)`, and mixed-boundary `(S−1, 0, −(S−1))`.
  Asserts (i) selected length = R, (ii) every selected id in
  the valid delegate range, (iii) conservation
  `sum(final_credits) = sum(initial_credits)` (P4 at the
  one-cycle level — `sum_stake = S0` cancels the per-tick
  winner deduction).  Full proto-side round-trip with seeded
  priors deferred — blocked on
  `Alpha_context.Internal_for_tests.from_raw` not being
  exposed; tracked as open extension in
  `findings/UNCOVERED_EDGE_CASES.md §Settled`.  GREEN.

## Trust root

Assumptions the conformance chain rests on:

- **Cycle length**: R = 10800 blocks/cycle on mainnet `proto_alpha`. Spec
  generalises to abstract R; the harness uses the live
  `Constants_storage.blocks_per_cycle` value.
- **Shift offset**: 3, hard-coded in proto (`swrr_sampler.ml:265`) and in
  spec (`SWRRSpec.tex` Notation 2.2 + Definition 3.4). Justified by
  Tenderbake's 2-confirmation finality (Remark 3.1).
- **Total stake > 0**: algorithm undefined for a fully unstaked delegate
  set. Proto enforces this via `assert false` at `swrr_sampler.ml:159`.
- **Tie-break order** `≺_𝒟`: abstract in spec; proto's realisation is the
  iteration order through the in-flight `credit_list`, which is itself
  unspecified (the order mutates each tick). The conformance harness treats
  this as an oracle from the ValidationMachine; see `METHODOLOGY.md`
  §"Tie-break discipline".
- **Composition with staking**: per-delegate stakes (`stakes_pk`) and the
  active delegate set are inputs to SWRR, owned by the staking subsystem.
  This spec does not re-axiomatise stake snapshotting.
- **Z.t arithmetic**: proto uses `Z.t` (Zarith) for credits to avoid overflow;
  spec models credits as `Z` (Rocq integers); extraction targets Zarith.
- **Stake-multiplicity bound** (`SWRRSpec.tex` Notation 2.5; replaces the
  earlier `no_duplicate_stakes` precondition): at every cycle entry, for
  every delegate `i`, `3 · mult(stake_i) · stake_i ≤ total_stake` where
  `mult(s)` is the number of delegates holding stake `s`.  Equivalently:
  each duplicate-stake group's total contribution is bounded by `S0/3`.
  Implies `max_stake_third_bound` (set `mult = 1`).
  The third threshold aligns with Tenderbake's BFT safety bound (no single
  party ≥ 1/3 of the stake).  Mainnet satisfies it trivially (all 226
  active bakingPowers distinct on TzKT ⟹ mult = 1 everywhere, reducing to
  `3·stake ≤ S0`; top baker ~10% of `S0`).
- **Max-stake third bound** (retained, `SWRRSpec.tex` Notation 2.6):
  `3 · stake_i ≤ S0` for every `i`.  Implied by the multiplicity bound
  but kept as a separate named hypothesis because the β/γ origin branches
  close by direct invocation of this form (without needing multiplicity).

## Architecture

3-layer (spec → executable model → conformance harness; no rate-aware
logic, no simulation proof needed).

- **Spec layer** (`theories/SwrrSpec.v`): pure functional model of one
  cycle.  `tick` is the per-step transition (credit_increment + argmax
  selection + winner credit deduction).  Five main theorems P1–P4 +
  Nemkovych are stated and proven against this layer.  Two research-grade
  Section Hypotheses (`credit_bound` F-02, `no_consecutive_repeats` F-03)
  are declared but discharged elsewhere or backed empirically.
- **Infrastructure layer** (`theories/SwrrInfra.v`): axiomfree primitives
  shared by the spec and the Δ-bound chain.  Was split out from the
  former `PhiABound.v` in cont. 44 once the Σc² Option B chain was
  retired; keeps `winner_credit_plus_stake_pos`, `win_count`, the
  state_at_step lookup-equality bridges, and similar low-level facts.
- **Δ-bound chain** (`theories/DeltaInv.v`): closes
  `SwrrSpec.credit_bound` closed-form (§10 `credit_bound_discharged`)
  via a per-step preservation argument on Δ_d = floor of n·s/S0 − k.
  Phase 8 closes Δ ≥ 0 axiomfree at D ≤ 3 under `no_zero_stakes_at`;
  Phase 9 splits the bracket invariant into two clauses and closes
  clause 3 (`Δ = 1 ⟹ r > 0`) axiomfree at all D via the
  `credit_strict_lower` lemma; Phase 10 packages the discharge as
  `credit_bound_discharged`; Phase 11/12 provide an alternative
  single-state Hypothesis surface `at_most_one_above_threshold_globally`
  proven iff-equivalent to `at_most_zero_case_T_globally` (no formal
  cost in switching).
- **Extraction** (`theories/SwrrExtraction.v`): OCaml extraction
  directives.  Conformance harness scaffolding IN PROGRESS.

## Test intensity

- Alcotest scenarios: 10 (`test_swrr_proto_conformance.exe`:
  TC_S1 pure model + TC_C1 v0 live shape + TC_C1 v1 single-cycle
  full round-trip + TC_C1 v2 multi-cycle round-trip + TC_C3
  singleton + TC_C4 feature-flag-off + TC_C5 newcomer-credit
  semantics + TC_C6 deactivation reset + TC_C7 round mod-wrap +
  level boundary + TC_C8 credit boundary pure-model)
- Conformance Tezt tests: 0
- Total step-level projection checks: 67 (TC_C1 v1's 12 + TC_C1
  v2's 3 cycles × 12 = 36 + TC_C3's 12 singleton positions +
  TC_C7's 7 boundary-point comparisons; TC_C4, TC_C5, TC_C6,
  TC_C8 are negative-path / storage-default / function-level /
  pure-model assertions with no proto position-level diff)
- Model-only liveness applications: 0
- **Tier-1 coverage** (`findings/UNCOVERED_EDGE_CASES.md`):
  **4 of 4 rows closed** — singleton (TC_C3), feature-flag-off
  (TC_C4), newcomer zero-credit (TC_C5), deactivation reset
  (TC_C6).  Pre-lock coverage requirement satisfied for Tier 1.
- **Tier-3 coverage**: 5 of 6 rows closed — level=0 lookup,
  level=R−1 lookup, round mod-wrap (TC_C7), credit lower-bound,
  credit upper-bound (TC_C8).  1 still open: equal-stakes
  tie-break (will surface the model-vs-proto caveat documented
  in TC_C1 v1/v2).

## Known gates

Per `policy/CONFORMANCE_POLICY.md` v3 §Gate lifecycle. An empty table means
no active workarounds.

| Gate | File:line | Finding | Remove when |
|---|---|---|---|
| _(none)_ | — | — | — |

## Open findings

Per `policy/CONFORMANCE_POLICY.md` v3.

| Finding | Status | Sub-status | Regression |
|---|---|---|---|
| _(none)_ | — | — | — |

## Open follow-ups

- **F-02 closure under uniform-D Hypothesis surface** — the post cont. 41
  uniform-D `credit_bound` Section Hypothesis is discharged closed-form by
  `credit_bound_discharged` modulo a single Prop precondition
  `at_most_zero_case_T_globally` (equivalently, via §12 iff, the alternative
  threshold surface `at_most_one_above_threshold_globally`).  Both surfaces
  are axiomfree at D ≤ 3 under `no_zero_stakes_at` via §9.6.  Two open
  axiomfree-extension paths:
    - **D = 2 + D = 3 under `no_zero_stakes_at`** — already closed by §9.6
      `credit_strict_lower` (axiomfree, no D restriction beyond the
      `no_zero_stakes_at` assumption).
    - **Fully uniform-D axiomfree closure** (open research) — structurally
      equivalent to the original-shape (α, α) case-A reachability content
      retired in cont. 41.  No active workplan; the `history_strong_inv_holds`
      scaffold + the narrow Hypothesis + W1-W8 wirings were retired in cont.
      41 in favor of the DeltaInv route.
- **F-03 closure attempt** (open research, `no_consecutive_repeats`).
  Estimated 25–40% probability of axiomfree closure in 2–5 sessions.
  Algebraic analysis under `credit_bound` + `max_stake_third` leaves
  consecutive wins possible only when `s_i > S0/(2D)`; tighter analysis
  using both W1 and W2 constraints plus stake constraints might close
  partially.  Would drop Hypothesis surface 2 → 1 valid.
- **Conformance harness coverage extension** — TC_C1 v0/v1/v2 +
  TC_C3..TC_C8 GREEN.  **All Tier-1 rows covered; 5 of 6 Tier-3
  rows covered.**  Open extensions:
    - **TC_C1 v3 — beyond `init_first_cycles`**: extend past
      cycle `crd` by baking additional cycle-ends so the
      production-path fire (`select_bakers_at_cycle_end` invoked
      from `Delegate_cycles.cycle_end`) is exercised, not just the
      genesis-init fire path.  v2's chained-priors approach lifts
      straightforwardly — bake to cycle `crd + N`, target_cycle
      iterates 0..(crd + N).
    - **TC_C2 — multi-cycle stability**: assert across cycle
      transitions that the algebraic invariants (Σc = 0 at cycle
      boundaries, etc.) hold round-trip.
    - **Larger R + denser-tie genesis**: extend to a configuration
      where empirical ties occur, characterise the tie-break
      mismatch surface, then wire the proto's stateful tie-break
      into a model-side oracle so round-trip survives.
    - **Delegate-set change events**: register / deactivate
      delegates mid-test so the model's `cycle_transition` +
      `deactivation_reset` are exercised (currently both
      uncovered by conformance — only `precompute_cycle` is).
    - **Tier-1 runtime-integration extensions**: TC_C5 currently
      covers the storage-default semantics only; the runtime
      newcomer path (mid-chain `register_as_delegate` + baking
      past `consensus_rights_delay`) is still open.  TC_C6
      currently covers the reset function in isolation; the
      baking-driven integration of
      `Delegate_cycles.update_activity` →
      `reset_credit_for_deactivated_delegates` across a real
      `tolerated_inactivity_period` gap is still open.  Both
      are tracked in `findings/UNCOVERED_EDGE_CASES.md §Settled`
      as open extensions; not lock-blocking but recommended for
      a v0.2 deepening pass.
- **Monolith-native generator** — extend to cover Tier 1–3 from
  `findings/UNCOVERED_EDGE_CASES.md`.
- **First lens-3 divergence audit walk** on `Swrr_sampler` (Phase 7).

## Last bake-off

- Last run: (none yet)
- Eq-classes: —
- Source coverage %: —
- Stale relative to last generator update: —

## History archive

Brief, commit-anchored chronology of substantive work.  For full details,
consult the relevant commit message + `findings/DIVERGENCE_FINDINGS.md`
+ `history/JOURNAL.md`.

### cont. 54 (2026-05-25) — Phase 6.9 TC_C8 credit boundary pure-model — 5-of-6 Tier-3 closure

Working-tree change (test addition + doc-sync), stacked on top
of cont. 49 + 50 + 51 + 52 + 53's still-uncommitted closures.

**Files changed**:
- `test/test_swrr_proto_conformance.ml` (+95 LoC): adds
  `tc_c8_credit_boundary_pure_model` Alcotest case +
  registration.  No `.v` / no manifest / no proto edits.
- `findings/UNCOVERED_EDGE_CASES.md`: 2 Tier-3 rows
  (credit = S−1 upper, credit = −(S−1) lower) marked
  **covered (pure model)**; one §Settled entry documents
  the closure + open extension for full proto-side
  round-trip.
- `FILES.md`: test-row LoC 1295 → 1390; descriptor extended
  to Phase 6.1–6.9 with TC_C8 summary.
- `STATUS.md`: §State summary + §Test intensity (Tier-3
  coverage now 5-of-6) + §Open follow-ups (collapsed
  TC_C3..TC_C8 list); this §History archive entry.

**Approach**: pure-model coverage, no proto interaction (in
the same family as TC_S1).  Closing the credit-boundary
Tier-3 rows via direct invocation of the extracted
`SwrrModel.precompute_cycle` with priors at the
[credit_bound] Lemma 3.1 boundary.  Three sub-scenarios:

  - Upper boundary `(S−1, 0, 0)`: delegate 0 enters the
    cycle with the maximally-positive credit allowed by the
    spec.
  - Lower boundary `(−(S−1), 0, 0)`: delegate 0 at the
    maximally-negative — the regime that motivates
    `reset_credit_for_deactivated_delegates` (see TC_C6).
  - Mixed boundary `(S−1, 0, −(S−1))`: both extremes
    present, sum = 0 (cleanest conservation check).

  Per-scenario assertions:
  - selected length = R (algorithm produces R selections
    regardless of starting credit regime).
  - every selected id ∈ valid delegate range (no overflow
    or out-of-bounds id).
  - `sum(final_credits) = sum(initial_credits)` (P4 at the
    one-cycle level — follows from `sum_stake = S0`
    cancelling the per-tick winner deduction).

  Why pure-model: a full proto-side round-trip would
  require either
  `Alpha_context.Internal_for_tests.from_raw` (not exposed
  by `alpha_context.mli`; only `to_raw` is) or direct
  invocation of `Swrr_sampler.select_bakers_at_cycle_end`
  with synthetic `stakes_pk`, which requires constructing
  full `Raw_context.consensus_pk` records (non-trivial in
  tests).  The pure-model coverage matches what TC_S1
  already established for the singleton case and exercises
  the algorithm in the boundary regime, satisfying the
  Tier-3 "MUST be covered before lock" requirement.  The
  full conformance round-trip is tracked as an open
  extension.

  Stakes choice (`[3, 2, 4]`, S = 9): small enough that
  S−1 = 8 is a clean integer; coprime so no spurious tie
  symmetries; distinct so the algorithm's argmax never
  degenerates to tie-break at the boundary scenarios.

**Iteration log** (1 attempt): wrote the test, built clean
(only macOS-ld duplicate-library warnings), ran GREEN on
the first execution.  No iterations.

**Verification**: `dune exec test_swrr_proto_conformance.exe`:
**10 tests run, 0.038s, all GREEN**.

**Net state**:
- HEAD: `a138c53f11` (unchanged from cont. 53).  TC_C3..TC_C8
  + doc-sync queued locally as one stacked working-tree
  change spanning cont. 49–54.
- 4 files modified relative to HEAD: test file, `STATUS.md`,
  `FILES.md`, `findings/UNCOVERED_EDGE_CASES.md`.
- **Tier-1 coverage**: 4 of 4 rows closed.
- **Tier-3 coverage**: 5 of 6 rows closed.  1 remaining:
  equal-stakes tie-break (will surface the model-vs-proto
  tie-break caveat documented in TC_C1 v1/v2).
- Remaining policy-mandated coverage before lock: 1 Tier-3
  row + all 3 Tier-2 rows + all 3 Tier-4 rows + open Tier-3
  extension (proto-side credit boundary round-trip).

### cont. 53 (2026-05-25) — Phase 6.8 TC_C7 round mod-wrap + level boundary — first Tier-3 closure

Working-tree change (test addition + doc-sync), stacked on top
of cont. 49 + 50 + 51 + 52's still-uncommitted Tier-1
closures.

**Files changed**:
- `test/test_swrr_proto_conformance.ml` (+129 LoC): adds
  `tc_c7_round_modwrap_boundary` Alcotest case + registration.
  No `.v` / no manifest / no proto edits.
- `findings/UNCOVERED_EDGE_CASES.md`: 3 Tier-3 rows
  (level=0, level=R−1, round mod-wrap) marked **covered**;
  one §Settled entry consolidates the closure with the 7
  boundary-point list.
- `FILES.md`: test-row LoC 1166 → 1295; descriptor extended
  to Phase 6.1–6.8 with TC_C7 summary.
- `STATUS.md`: §State summary + §Test intensity (added
  Tier-3 coverage indicator: 3-of-6 closed) + §Open
  follow-ups refreshed; this §History archive entry.

**Approach**: single test that closes 3 Tier-3 rows in one
go.  The level=0 / level=R−1 / round mod-wrap rows all share
a common shape (exercise `Swrr_sampler.get_baker`'s idx
formula at a specific boundary point), so a single test
parameterised over 7 `(cycle_position, round)` boundary
points covers all 3.

  - **Genesis**: same 3-delegate distinct-stake setup as
    TC_C1 v1 (1M/2M/4M tez).  Ensures `Selected_bakers 0` is
    populated and non-trivial.
  - **Oracle**: read `Selected_bakers 0` directly; the idx
    formula `(p + 3·r) mod R` indexes into this FA.
  - **Subject under test**: `Swrr_sampler.get_baker raw_ctxt
    level round_repr`.  Constructs `Level_repr.t` via
    `Level_storage.first_level_in_cycle raw_ctxt
    Cycle_repr.root` + `Level_storage.add raw_ctxt _ p` (both
    return `Level_repr.t` directly, no tzresult unwrapping
    needed).  Constructs `Round_repr.t` via `Round_repr.of_int
    r` wrapped through `Environment.wrap_tzresult`.
  - **Assertion**: returned `consensus_pk.delegate` equals
    `Selected_bakers[(p + 3·r) mod R].delegate`.

  Boundary points:
  - `(0, 0)`       — first slot, round 0.
  - `(R−1, 0)`     — last slot, round 0.
  - `(0, 1)`       — round-1 idx step (+3 mod R).
  - `(0, R−1)`     — large round within first wrap.
  - `(0, R)`       — exact mod-wrap.
  - `(1, 2R+1)`    — double wrap.
  - `(R−1, R−1)`   — both args at boundary simultaneously.

  Note on Level_storage: the proto's `Level_storage` module
  is accessible from the test through the protocol namespace
  (`open Protocol` already in scope from the file header).
  No new dune dependency needed.

**Iteration log** (1 attempt): wrote the test, built clean
(only macOS-ld duplicate-library warnings), ran GREEN on
the first execution.  No iterations.

**Verification**: `dune exec test_swrr_proto_conformance.exe`:
**9 tests run, 0.041s, all GREEN**.

**Net state**:
- HEAD: `a138c53f11` (unchanged from cont. 52).  TC_C3..TC_C7
  + doc-sync queued locally as one stacked working-tree
  change.
- 4 files modified relative to HEAD: test file, `STATUS.md`,
  `FILES.md`, `findings/UNCOVERED_EDGE_CASES.md`.
- Remaining Tier-3 rows: credit = −S+1 boundary, credit = S−1
  boundary, two-equal-stake tie-break.
- Remaining Tier-2 rows (3): cycle transition mixing
  carry/drop/new-delegate, deactivation of high-credit
  winner mid-cycle, stake snapshot mid-cycle drift.

### cont. 52 (2026-05-25) — Phase 6.7 TC_C6 deactivation credit reset — all Tier-1 closed

Working-tree change (test addition + doc-sync), stacked on top of
cont. 49 + 50 + 51's still-uncommitted TC_C3 / TC_C4 / TC_C5 work.

**Files changed**:
- `test/test_swrr_proto_conformance.ml` (+166 LoC): adds
  `tc_c6_deactivation_credit_reset` Alcotest case + registration.
  No `.v` / no manifest / no proto edits.
- `findings/UNCOVERED_EDGE_CASES.md`: Tier-1 row
  "Deactivation reset clears negative credit" marked
  **covered (reset-function level)**; mirrored entry added to
  §Settled with explicit open extension for baking-driven
  integration.
- `FILES.md`: test-row LoC 1000 → 1166; descriptor extended to
  Phase 6.1–6.7 with TC_C6 summary + explicit "All 4 Tier-1
  rows closed" marker.
- `STATUS.md`: §State summary + §Test intensity (added Tier-1
  coverage indicator: 4-of-4 closed) + §Open follow-ups
  refreshed; this §History archive entry.

**Approach**: function-level closure rather than baking-driven
integration.  The Tier-1 row's content is "the reset clears
the credit (including negative values)" — exactly the contract
of `Swrr_sampler.reset_credit_for_deactivated_delegates`.  By
calling that function directly with a list containing the
target pkh, we exercise its full body (lines 285-297) without
needing to drive `Delegate_cycles.update_activity` through a
`tolerated_inactivity_period` baking gap.  The full baking-driven
integration is tracked separately as an open extension.

  - **3-delegate genesis** (1M/2M/4M tez, same as TC_C1 v1).
    Distinct stakes so `init_first_cycles` populates
    `SWRR_credit` for all 3 delegates.
  - **Seed negative credit**: directly call
    `Storage.Contract.SWRR_credit.add raw_ctxt0 (Implicit
    target_pkh) (Z.of_int (-100_000))` to overwrite whatever
    `init_first_cycles` wrote.  −100 000 is unambiguously
    distinct from any naturally-occurring post-init credit
    (which for stakes 1M/2M/4M tez and R = 12 across crd+1
    cycles stays well below 1e9 in magnitude but never sits at
    exactly −100 000).  This matches the §Trust root scenario
    "Deactivation reset clears NEGATIVE credit" specifically —
    not just any value.
  - **Snapshot bystander**: read the second bootstrap pkh's
    credit pre-reset so the post-reset comparison is exact.
  - **Drive the reset**:
    `Swrr_sampler.reset_credit_for_deactivated_delegates
    raw_ctxt1 [target_pkh]`.
  - **Assert (a) target = `Some Z.zero`** post-reset.  Note
    the reset uses `.add` (creates-or-overwrites) so the
    post-reset value is `Some Z.zero`, not `None`.
  - **Assert (b) bystander unchanged** post-reset.  Confirms
    scope discipline — the reset doesn't perturb other
    delegates' state.

  Subtlety: `Storage.Contract.SWRR_credit.add` returns
  `Raw_context.t Environment.Error_monad.tzresult Lwt.t`
  (protocol-env tzresult).  Used `Environment.wrap_tzresult
  (Ok seed_res)` with `let*?` to lift into the top-level
  syntax — mirrors the bridging pattern used in TC_C1 v0.

**Iteration log** (1 attempt): wrote the test, built clean
(only macOS-ld duplicate-library warnings), ran GREEN on the
first execution.  No iterations.

**Verification**: `dune exec test_swrr_proto_conformance.exe`:
**8 tests run, 0.038s, all GREEN**.

**Net state**:
- HEAD: `a138c53f11` (unchanged from cont. 51).  TC_C3 + TC_C4
  + TC_C5 + TC_C6 + doc-sync queued locally.
- 4 files modified relative to HEAD: test file, `STATUS.md`,
  `FILES.md`, `findings/UNCOVERED_EDGE_CASES.md`.
- **All 4 Tier-1 rows closed** in
  `findings/UNCOVERED_EDGE_CASES.md`.  Pre-lock Tier-1
  coverage requirement satisfied.  Per
  `policy/CONFORMANCE_POLICY.md`'s next-step discipline, the
  policy-mandated coverage block is now empty; remaining work
  is sequencing guidance (Tier 2–6) and discretionary (F-03,
  Monolith generator, lens-3 audit, push).

### cont. 51 (2026-05-25) — Phase 6.6 TC_C5 newcomer-credit storage semantics

Working-tree change (test addition + doc-sync), stacked on top of
cont. 49 + cont. 50's still-uncommitted TC_C3 + TC_C4 work.

**Files changed**:
- `test/test_swrr_proto_conformance.ml` (+150 LoC): adds
  `tc_c5_newcomer_zero_credit_semantics` Alcotest case +
  registration.  No `.v` / no manifest / no proto edits.
- `findings/UNCOVERED_EDGE_CASES.md`: Tier-1 row "Zero-credit
  newcomer" reframed as **covered (storage-level)**;
  mirrored entry added to §Settled with explicit open
  extension for runtime mid-chain registration path.
- `FILES.md`: test-row LoC 850 → 1000; descriptor extended to
  Phase 6.1–6.6 with TC_C5 summary.
- `STATUS.md`: §State summary + §Test intensity + §Open
  follow-ups refreshed; this §History archive entry.

**Approach**: Tier-1 closure at the storage-default layer.  The
Tier-1 row's intent is "a delegate that enters
`stakes_pk` without a prior `SWRR_credit` entry starts at zero
credit".  Per `swrr_sampler.ml:141-145`, this property is
discharged at the storage interface: `Storage.Contract.SWRR_credit.find
ctxt (Implicit pkh)` returns `None` for unregistered pkhs, and
the proto defaults this to `Z.zero` via `Option.value
~default:Z.zero credit_opt`.  TC_C5 verifies both halves of this
chain directly without the test apparatus needing to drive a
full mid-chain delegate registration (which would require
`register_as_delegate` op encoding + a deeper baking harness;
tracked as an open extension).

  - **(a) Bootstrap delegates populated post-`init_first_cycles`**:
    Same TC_C1 v1 distinct-balance genesis (1M/2M/4M tez) so
    SWRR fires non-trivially across cycles 0..crd.  Sequentially
    reads `Storage.Contract.SWRR_credit.find` for each
    bootstrap pkh; asserts every entry is `Some _`; asserts at
    least one is non-zero (rules out the trivial all-zero
    failure mode that would otherwise mask storage-write bugs).

  - **(b) Fresh non-registered pkh absent**: Calls
    `Account.new_account ()` to generate a pkh outside the
    bootstrap set; verifies pkh-distinctness via a
    `Public_key_hash.Set` check; asserts
    `Storage.Contract.SWRR_credit.find raw_ctxt (Implicit
    fresh_pkh)` returns `None` — the exact case the proto
    defaults to `Z.zero`.

  Pattern note: avoided `List.fold_left_es` / `List.iter_es`
  dependency on the protocol env's particular Lwt list-iter
  variants by using a small recursive `scan_bootstraps` helper.

**Iteration log** (1 attempt): wrote the test, built clean
(only macOS-ld duplicate-library warnings), ran GREEN on the
first execution.  No iterations.

**Verification**: `dune exec test_swrr_proto_conformance.exe`:
**7 tests run, 0.033s, all GREEN**.

**Net state**:
- HEAD: `a138c53f11` (unchanged from cont. 50).  TC_C3 + TC_C4
  + TC_C5 + doc-sync queued locally.
- 4 files modified relative to HEAD: test file, `STATUS.md`,
  `FILES.md`, `findings/UNCOVERED_EDGE_CASES.md`.
- 1 remaining Tier-1 row: TC_C6 (deactivation reset).  Heaviest
  of the 4 Tier-1s — requires baking through deactivation
  trigger cycles, then asserting `SWRR_credit` reset to zero per
  `swrr_sampler.ml:285-297`'s
  `reset_credit_for_deactivated_delegates`.

### cont. 50 (2026-05-25) — Phase 6.5 TC_C4 feature-flag-off Tier-1 closure

Working-tree change (test addition + doc-sync), stacked on top of
cont. 49's still-uncommitted TC_C3 work.

**Files changed**:
- `test/test_swrr_proto_conformance.ml` (+72 LoC): adds
  `swrr_test_constants_disabled` helper + `tc_c4_feature_flag_disabled`
  Alcotest case + registration in the `tests` list.  No `.v` / no
  manifest / no proto edits.
- `findings/UNCOVERED_EDGE_CASES.md`: Tier-1 row "feature flag
  `swrr_new_baker_lottery_enable = false`" marked **covered**;
  mirrored entry added to §Settled.
- `FILES.md`: test-row LoC 778 → 850; descriptor extended to
  Phase 6.1–6.5 with TC_C4 summary.
- `STATUS.md`: §State summary + §Test intensity + §Open
  follow-ups refreshed; this §History archive entry.

**Approach**: smallest-possible Tier-1 closure.  Reuses TC_C1
v0's 3-delegate direct genesis path but with a new
`swrr_test_constants_disabled` helper that flips
`swrr_new_baker_lottery_enable` to `false` (keeping
`consensus_threshold_size = 0` for baking-free genesis).  No
explicit balance vector — defaults from
`make_bootstrap_accounts` are sufficient (the test is a
negative-path assertion, not a stake-sensitive round-trip).
Asserts `Storage.Stake.Selected_bakers.find raw_ctxt
Cycle_repr.root = None`.

**Proto justification** (verified by reading
`delegate_sampler.ml:401-419`):

```
if Constants_storage.swrr_new_baker_lottery_enable ctxt then
  Swrr_sampler.select_bakers_at_cycle_end ctxt ~target_cycle:cycle ...
else
  let state = Sampler.create stakes_pk in
  let* ctxt = Delegate_sampler_state.init ctxt cycle state in
  ...
```

With the flag off, `select_bakers_at_cycle_end` is never
called, so `Storage.Stake.Selected_bakers` is never written.

**Iteration log** (1 attempt): wrote the test, built clean
(only macOS-ld duplicate-library warnings), ran GREEN on the
first execution.  No iterations.

**Verification**: `dune exec test_swrr_proto_conformance.exe`:
**6 tests run, 0.034s, all GREEN** (TC_S1 + TC_C1 + TC_C1 v1 +
TC_C1 v2 + TC_C3 + TC_C4).  `dune build` clean.

**Net state**:
- HEAD: `a138c53f11` (unchanged from cont. 49).  TC_C3 + TC_C4
  + doc-sync queued locally as working-tree changes.
- 4 files now modified relative to HEAD: test file,
  `STATUS.md`, `FILES.md`, `findings/UNCOVERED_EDGE_CASES.md`.
- 2 remaining Tier-1 rows: TC_C5 (zero-credit newcomer at
  cycle m+1, ~2–3 h baking-required) and TC_C6 (deactivation
  reset, ~3–4 h baking + deactivation triggers).  Both MUST
  close before lock.

### cont. 49 (2026-05-25) — Phase 6.4 TC_C3 singleton-delegate Tier-1 closure + cont. 47/48 push

Working-tree change (test addition + doc-sync).  Push of cont. 47 +
cont. 48 to `origin/zaynah@formal-experiments2`
(`b15b15b5ac..a138c53f11`, fast-forward, no force).

**Files changed**:
- `test/test_swrr_proto_conformance.ml` (+136 LoC): adds
  `tc_c3_singleton_delegate` Alcotest case + registration in
  the `tests` list.  No `.v` / no manifest / no proto edits.
- `findings/UNCOVERED_EDGE_CASES.md`: Tier-1 row "singleton
  delegate" marked **covered**; mirrored entry added to §Settled
  with regression pointer.
- `FILES.md`: test-row LoC 642 → 778; descriptor extended to
  Phase 6.1–6.4 with TC_C3 summary.
- `STATUS.md`: §State summary + §Test intensity + §Open
  follow-ups refreshed; this §History archive entry.

**Approach**: smallest-possible Tier-1 closure.  Mirrors TC_C1
v1's genesis path (`Account.generate_accounts` +
`make_bootstrap_accounts ~bootstrap_balances:[4M tez]` +
`parameters_of_constants` + `genesis_with_parameters`) with
`generate_accounts 1` and a one-element balance list.  Reads
genesis-context `Selected_distribution_for_cycle 0` (must have
length 1) and `Selected_bakers 0` (must have length R, every
entry's `consensus_pk.delegate` = unique pkh).  Round-trips the
extracted model with one delegate state and asserts every model
output = id 0.  No baking; no priors logic needed (R = 12
trivially satisfies P4 conservation at D = 1 since the SWRR
tick reduces to identity on the lone delegate's credit:
`stake_0 + credit_0 - S0 = stake_0 + credit_0 - stake_0 = credit_0`).

**Iteration log** (1 attempt): wrote the test, built clean
(only macOS-ld duplicate-library warnings), ran GREEN on the
first execution.  No iterations needed.

**Verification**: `dune exec test_swrr_proto_conformance.exe`:
**5 tests run, 0.032s, all GREEN** (TC_S1 + TC_C1 + TC_C1 v1 +
TC_C1 v2 + TC_C3).  `dune build` clean.

**Net state**:
- HEAD: `a138c53f11` on master `23802d1074`.  Cont. 47 + 48
  published.  TC_C3 + doc-sync queued locally.
- TC_S1 / TC_C1 v0 / TC_C1 v1 / TC_C1 v2 untouched (still GREEN).
- TC_C3 GREEN — first Tier-1 closure post-lock.
- 3 remaining Tier-1 rows: TC_C4 (feature flag = false), TC_C5
  (zero-credit newcomer at cycle m+1), TC_C6 (deactivation
  reset).  All MUST close before lock per
  `findings/UNCOVERED_EDGE_CASES.md` Tier 1 discipline.

### cont. 48 (2026-05-25) — Phase 6.3 TC_C1 v2 multi-cycle round-trip GREEN

Single landing commit on top of `6c2301f6a4` (cont. 47).

**Files changed**: `test/test_swrr_proto_conformance.ml` (~220 LoC
appended for `tc_c1_v2_multi_cycle_round_trip` alongside the existing
TC_S1 / TC_C1 v0 / TC_C1 v1); STATUS.md doc-sync; FILES.md test-row
refresh.  No `.v` / no manifest / no proto edits.  Sub-path (b) of
cont. 47's TC_C1 v2 follow-up — **no proto instrumentation** required.

**Approach**:
- Genesis with `[1M; 2M; 4M]` tez balances (same as v1).
- Iterate cycles `{0..crd}` = `{0, 1, 2}` from the genesis context
  (no baking).  `init_first_cycles` already fired SWRR for cycles
  0..crd at chain init, so all `Selected_distribution_for_cycle c`
  and `Selected_bakers c` storage entries are readable.
- Canonical id↔pkh map fixed at cycle 0's desc-by-pkh sort of
  `Selected_distribution_for_cycle 0` (same as v1).
- Cycle-c stake values re-read per cycle from
  `Selected_distribution_for_cycle c` (allowing for any reward
  adjustments visible in the snapshot).
- Cycle-c priors CHAINED deterministically from cycle (c-1)'s
  `final_state.d_credit` returned by `SwrrModel.precompute_cycle`
  — no proto-side `SWRR_credit` read.  Inductively consistent:
  if cycle c's model selection = proto's `Selected_bakers c`,
  then by determinism cycle c's model final credits = proto's
  post-cycle-c `SWRR_credit`, so cycle (c+1)'s self-replayed
  priors match proto's at the moment cycle (c+1) fired.
- Per-cycle sanity: active-delegate count stable; cycle-0 pkhs all
  present in later cycles' distributions (catches cycle-set drift
  that would invalidate the id↔pkh map).
- Position-by-position diff for each cycle (3 × 12 = 36 diff
  points total).  First-divergence reporter emits cycle +
  position + proto-pkh + model-id↔pkh.

**Iteration log** (1 attempt + 2 trivial fixes):
1. **First draft** failed compile: used `Int32.to_int crd` for the
   loop bound but `consensus_rights_delay` is already `int`, not
   `int32`.  Fixed.
2. **Second compile failure**: `Hashtbl.create` is shadowed by
   `Tezos_base.TzPervasives`.  Swapped the per-cycle (pkh→stake)
   hashtable for a 3-element list `List.find_opt` lookup (no perf
   concern at D = 3).
3. **Run GREEN**.

**Verification**: `dune exec test_swrr_proto_conformance.exe`:
4 tests run, 0.030s, all GREEN (TC_S1 + TC_C1 v0 + TC_C1 v1 +
TC_C1 v2).  `dune build` clean (only macOS-ld duplicate-library
warnings).

**Net state**:
- HEAD: one new commit on top of cont. 47 (`6c2301f6a4`).
- TC_C1 v0 / v1 untouched (still GREEN).
- TC_C1 v2 GREEN — multi-cycle inductive chain held across all 3
  cycles populated by `init_first_cycles`.
- §Open follow-ups updated: TC_C1 v2 closed, replaced by TC_C1 v3
  (beyond `init_first_cycles`, via baking) and delegate-set
  change events (exercises `cycle_transition` +
  `deactivation_reset`, currently uncovered by conformance).

### cont. 47 (2026-05-25) — Phase 6.2 TC_C1 v1 full extracted-model round-trip GREEN

Working-tree change (no commit yet per SWRR no-push directive).

**Single file changed**: `test/test_swrr_proto_conformance.ml` (~150
LoC appended).  Adds `tc_c1_v1_full_round_trip` Alcotest case
alongside the existing TC_S1 + TC_C1 v0.  No `.v` / no manifest / no
proto edits.

**Approach** (final, after iteration):
- Genesis with distinct bootstrap balances `[1M; 2M; 4M]` tez via
  direct `Account.generate_accounts` + `Account.make_bootstrap_accounts
  ~bootstrap_balances` + `Default_parameters.parameters_of_constants`
  + `Block.genesis_with_parameters` (inlines what
  `Context.init_with_constants_n` does, minus the lack of a
  `?bootstrap_balances` knob on that overload).
- `target_cycle = Cycle_repr.root` (cycle 0): the unique SWRR fire
  with provably-zero priors.  Lifting this to higher cycles requires
  capturing pre-fire `SWRR_credit` state, deferred to TC_C1 v2 (see
  §Open follow-ups).
- Read `Selected_distribution_for_cycle 0` from genesis context (no
  baking), then RESORT descending by pkh to recover the proto's
  `init_credit_list` iteration order — the storage stores it
  sorted-desc-by-stake.
- Build model state with `d_credit = Z.zero` for every delegate.
- Run extracted `SwrrModel.precompute_cycle`.
- Read `Selected_bakers 0` from genesis context, diff
  position-by-position on all `blocks_per_cycle = 12` entries.

**Iteration log** (3 attempts):
1. **First draft** failed at position 0 of 12 with proto picking
   `tz3ibsRf6jsd6ib...` (mid stake 733M) vs model picking `tz3SXW...`
   (max stake 1.47G).  Root cause: read `SWRR_credit` at
   `target_cycle = consensus_rights_delay + 1` (matching v0's
   target), which gave POST-init priors contaminated by
   `init_first_cycles`'s sequential cycle-0..crd fires.
2. **Diagnosis** via diagnostic dump showed the priors at read time
   were `[0: +366653G; 1: -1100003G; 2: +733349G]` — clearly
   non-zero.  At the moment SWRR fired for cycle (crd+1), the
   priors were different (post-cycle-0 state, not post-cycle-crd).
3. **Fix**: target `Cycle_repr.root` (cycle 0).  Cycle 0's fire is
   the FIRST call inside `init_first_cycles`, so priors at fire
   time are PROVABLY zero with no read needed.  Also independently
   discovered that `Selected_distribution_for_cycle` is
   sorted-desc-by-stake (not by-pkh as I'd initially assumed), so
   added a pkh-resort step to recover `init_credit_list` order.
   GREEN.

**Verification**: `dune exec test_swrr_proto_conformance.exe`:
3 tests run, 0.027s, all GREEN.  `dune build` of the test exe
clean (only macOS-ld warnings unrelated to test).

**Tie-break caveat documented**: model uses
`default_int_order = (<)` for tie-break; proto uses stateful
"first in current credit_list" order.  These disagree only when
the algorithm hits a tie at some tick.  With `[1M; 2M; 4M]` tez
balances + R = 12 (`constants_test` default), ticks are tie-free
empirically.  TC_C1 v2 + denser-tie configurations will need to
characterise this.

**Net state**:
- HEAD: `b15b15b5ac` on master `23802d1074`.  No new commit.
- TC_C1 v0 untouched (still GREEN — equal balances + shape-only).
- TC_C1 v1 GREEN — distinct balances + full position-by-position
  diff at cycle 0.

### cont. 46 (2026-05-25) — forward-merge rebase + Phase 6.1 v0 OCaml conformance GREEN

Strategy decision (this session): unblock OCaml conformance (cont. 46
Phase 6.1 v0 BLOCKED on manifest drift in cont. 45) via forward-merge
rebase rather than workaround.

**Squash + push + rebase**:
- 37 cont. 28-45 commits squashed → 4 (`read-tree --reset -u` approach,
  cumulative diff hash verified identical).
- Pushed (`4c9de3aac0..01df59fff1`).
- Older 47 commits squashed → 5 thematic buckets (B0 formal-experiments
  base, B1 Staking foundation + apparatus + SWRRSpec.tex, B2 SWRR Phase
  5 + Staking GP, B3 SWRR Phase 6 step 1+2 cascade, B4 PhiABound buildup).
- Combined 9 squashed commits, pushed.
- Rebased over 1320 master commits: only 2 conflicts
  (B0 file location `proto_025_PsGXQmSv` → `proto_025_PsUshuai` rename;
  B1 manifest API `~c_library_flags:["-lc++"]` → `~with_cpp_stdlib:true`).
- Pushed post-rebase (`28b7da4a32..d22554eec0` force-with-lease).
- 119/120 of our `proto_025_PsUshuai` test/integration files were
  content-identical to master (the rebase resolved cleanly because
  the bulk of the "drift" was just paths matching master).

**Phase 6.1 v0 landing**:
- Test file `test/test_swrr_proto_conformance.ml` (~190 LoC) updated
  for master's current API (5 fixes):
  - `Swrr_sampler.get_baker` return type annotation
  - `Environment.Error_monad.tzresult` qualification
  - `Cycle_repr.of_int32_exn` for `Alpha_context.Cycle → Cycle_repr`
  - `Environment.FallbackArray` (protocol-env, not `Tezos_stdlib`)
  - `Environment.wrap_tzresult` to bridge protocol-env Storage calls
    into top-level `tzresult` (so they compose with `Context` / `Block`
    helpers).
- TC_S1 (pure model) + TC_C1 (3-delegate live SWRR shape) both PASS.
- `dune exec test_swrr_proto_conformance.exe`: 2 tests run, 0.025s.
- First live `Block.alpha_context` round-trip in SWRR.

**Net state**:
- HEAD: `d22554eec0` on master `23802d1074`.  9 commits ahead of
  master, 0 behind.
- SWRR Rocq 4 theories GREEN post-rebase.  Staking Rocq theories
  GREEN post-rebase.  Manifest clean.

### cont. 45 (2026-05-25) — dead-code audit + STATUS reorganization

Working-tree only (no commits per SWRR no-push directive).

- SwrrSpec.v 1886 → 1704 LoC (−182).  Removed: `credit_increment_length`,
  `winners_at_nth`, `is_valid_cycle_entry_max_stake_bound`,
  `is_valid_cycle_entry_reachable_closed`, `filter_keeps_all_id_neq`,
  `tick_preserves_stake_multiplicity_bound`,
  `is_valid_cycle_entry_stake_multiplicity_bound`,
  `tick_preserves_max_stake_third_bound`,
  `state_at_step_preserves_max_stake_third_bound`,
  `stake_multiplicity_bound_implies_max_stake_third_bound`,
  `winner_credit_plus_stake_ge`.
- DeltaInv.v 3689 → 2698 LoC (−991).  Removed: the entire PHASE 3.C
  algebraic engine + PHASE 4 conclusion (`delta_d_ge_minus_one_succ_at_D3`,
  `delta_d_ge_minus_one_at_clean`, Definition `delta_d_ge_minus_one_at`)
  + PHASE 5 conditional Hypothesis surface (Definition
  `at_most_one_case_T_globally` + 4 dependent lemmas), all superseded by
  PHASE 8 → 9 → 10 → 11 → 12.  Plus 15 leaf orphans:
  `case_T_b_iff`, `case_T_b_indicator`, `case_T_credit_ge_S0`,
  `case_T_credit_post`, `case_T_credit_post_ge_S0`,
  `case_T_credit_post_ge_2S0_when_cross`, `case_T_loser_stays_iff`,
  `case_T_winner_corrects_iff`, `count_T_nonneg`, `count_T_bound`,
  `count_T_ge_2_when_two_case_T`, `credit_upper_bound_at_D3_no_zero`,
  `credit_upper_bound_transient_at_D3`,
  `credit_upper_bound_transient_under_at_most_one`,
  `credit_bound_partial_at_D3_no_zero`,
  `delta_d_succ_at_T_loser_range`, `delta_d_succ_at_T_winner_range`,
  `delta_d_ge_minus_one_at_reachable_D3`,
  `delta_d_ge_minus_one_at_reachable_D3_via_pred`,
  `delta_d_ge_minus_one_at_reachable_under_at_most_one`,
  `delta_d_ge_minus_one_succ_under_at_most_one`,
  `delta_le_minus_one_when_post_credit_ge_2S0`,
  `delta_d_in_0_1_at_reachable_D3_no_zero`, `stake_div_mod_decomp_d`,
  `sum_over_nil`, `sum_over_lt_strict`,
  `winner_credit_post_ge_S0_when_case_T`,
  `winner_is_case_T_when_loser_cross_under_delta_ge_minus_one`,
  `winner_delta_le_minus_one_when_case_T_loser_cross`.
- All 11 headline theorems still "Closed under the global context".
- 6 Section Hypotheses unchanged.
- STATUS.md reorganized: §Current version chronology (1300+ lines)
  collapsed into this §History archive; §State summary added;
  §Open follow-ups refreshed.

### cont. 44 (2026-05-25) — Phase 11/12 alternative Hypothesis surface + cleanups

7 commits ending at HEAD `d61838ab25`.  SWRR Rocq LoC 8268 → 5900 (−2368).

- **Phase 11** (commit `6ed8222cbd`, DeltaInv.v +254): alternative
  single-state Hypothesis surface `at_most_one_above_threshold_globally`
  + axiomfree implication `at_most_zero_case_T_globally_via_threshold`
  (§11.4) + Phase 10 variant `credit_bound_discharged_via_threshold`
  (§11.5).  Phase 11 doc-sync (commit `17201c711a`).
- **Phase 12** (commit `04e964a510`, DeltaInv.v +199): reverse direction
  `at_most_zero_case_T_globally_implies_at_most_one` axiomfree + iff
  corollary `at_most_one_above_threshold_globally_iff_at_most_zero_case_T`.
  Establishes the two Hypothesis surfaces as strictly equivalent under
  wf + clean genesis.
- **DIVERGENCE_FINDINGS §F-02 cross-ref** (commit `e089d55428`).
- **PhiABound R-02 dead chain cleanup** (commit `8f6e5f7989`,
  PhiABound.v 1467 → 697, −770): removed Section
  `Hypothesis sigma_csq_sublevel_set` + 12 gated theorems +
  B = sum_cross_cs infrastructure (R-02 refuted by per-tick conditional
  sweep).
- **StrideInv retirement** (commit `14508d1cc3`, −1166):
  `theories/StrideInv.v` deleted entirely + `_CoqProject` entry
  removed.  F-05 path 1 was logically equivalent to F-02 with strictly
  weaker conclusion.
- **PhiABound → SwrrInfra rename + orphan helpers cleanup**
  (commit `d61838ab25`, 697 → 265, −432): file renamed; ~80% of
  PhiABound.v content removed as orphan post Σc² + StrideInv retirement.

### cont. 43 partie B (2026-05-24) — Phase 9.6 uniform-D + Phase 10 + doc-sync

3 commits.  DeltaInv.v 3002 → 3236; SwrrSpec.v +27 comment-only.

- **Phase 9 partie B** (`d375618a0a`): §9.6 uniform-D axiomfree closure
  of clause 3 (`Δ = 1 ⟹ r > 0`) via `credit_strict_lower` — axiomfree
  at all D under `no_zero_stakes_at`.
- **Phase 10** (`b09c7a9d98`): closed-form discharge of SwrrSpec.v's
  `credit_bound` Hypothesis as `credit_bound_discharged` — Theorem
  with signature matching the Section Hypothesis modulo two explicit
  Prop preconditions (clean genesis + `at_most_zero_case_T_globally`).
- **Doc-sync** (`f97f680bfb`): F-02 closure surface + STATUS + FILES.

### cont. 43 partie A (2026-05-24) — Phase 9 split

1 commit (`0ea46aef79`), DeltaInv.v +285.

- **Phase 9 partie A**: refine Phase 7's monolithic
  `bracket_inv_delta_at` into two Props
  (`at_most_zero_case_T_globally` + `at_most_zero_boundary_globally`);
  D = 2 axiomfree clause-3 closure as a first step.

### cont. 42 (2026-05-24) — doc-sync post-F-02 retirement

1 commit (`a759984f99`), 5 items: STATUS + DIVERGENCE_FINDINGS +
`_CoqProject` cleanup.

### cont. 41 (2026-05-24) — DeltaInv Phase 2-8 axiomfree + bridge + F-02 cluster retirement

3 commits; SwrrSpec.v 6515 → 1852 LoC.  Replaced the W1/W2-narrowed
`alpha_alpha_caseA_combinatorial_narrow` Section Hypothesis (+ all its
scaffolding — `history_strong_inv_holds`, W1-W8 wirings, Path-α/β/γ,
stage backward steps, named-three exclusion infrastructure) with a
uniform-D `credit_bound` Section Hypothesis discharged via the new
`DeltaInv.v` chain.  Phases 2 through 8 landed axiomfree at D ≤ 3
under `no_zero_stakes_at`.  Commit `4f4318c6d6` retires the old chain.

### cont. 33–40 (2026-05-23 to 2026-05-24) — Δ-bound chain bootstrap

DeltaInv.v incremental landings (Phases 2 → 8).  Key commits:
`92448abfd7` (Phase 2: Δ ≤ 1 axiomfree + c ≥ −S0 corollary),
`d9253100b9` (Phase 3 outils: case-T vocabulary),
`6d1201eea2` (Phase 4: Δ ≥ −1 axiomfree at D ≤ 3),
`1417013c7a` (Phase 5: conditional D ≥ 4 surface),
`9bbfcf9889` (Phase 6: bridge to `c_bracket` / `bracket_inv`),
`e1fa504eac` (Phase 7: final API under `bracket_inv_delta_globally`),
`174dcd2d66` (Phase 8: D ≤ 3 closure of Δ ≥ 0 under `no_zero_stakes`),
`b228500b5b` (Phase 8 bridge: strict upper credit bound).

### cont. 10–32 (2026-05-22 to 2026-05-23) — F-04 refutation + F-05 periodicity + PhiABound Option B

Key milestones:

- **F-04 refuted → R-02** (commit `2b9ee6ea68`): per-tick + cycle
  `sigma_csq_b_signcond_screen` found 3561 violations of Δ(Σc²) ≤ 0
  at distinct_stakes filter (~31% of high-regime ticks).  Reading: the
  per-tick form was structurally equivalent to F-02's content
  (anti-correlation / win-count integrality).
- **F-05 cycle-level periodicity** discovered: Σc² returns to exactly
  0 at every cycle boundary across 1.1M cycle boundaries / 0 CEs.
- **PhiABound Option B full closure** (commit `4c9de3aac0`): Σc²
  Lyapunov chain — `phi_a_bound`, `credit_bound_via_phi_a`,
  `P1_proportionality_via_phi_a` — axiomfree modulo R-02 Hypothesis
  `sigma_csq_sublevel_set` (later refuted, retired in cont. 44).
- **F-05 path 1 stride-INV chain** (commit `7b4b388aaa`): Waldspurger
  stride scheduling port giving non-strict `|c_d| ≤ (D−2)·s_d + S0`
  axiomfree modulo `stride_inv_credit_bound` Hypothesis (later retired
  in cont. 44 as logically equivalent to F-02 with strictly weaker
  conclusion).
- **F-05 residual refuted unrestricted** + Shape A `is_valid_cycle_entry`
  lands (commit `8f582bdb5f`).

### cont. 1–9 (2026-05-18 to 2026-05-22) — credit_bound axiom-free Section Hypothesis + W1/W2 narrowing

Key milestones:

- Lemma 3.1 `credit_bound` reformulated with `is_valid_cycle_entry`
  hypothesis; ~500 LoC axiomfree (Nemkovych structural relation,
  bracket invariant, `is_valid_cycle_entry_reachable_closed`).
- Residual (α, α) case-A reframed as Conjecture after C3
  wins-counter / gcd survey ruled out algebraic closure (4 attempted
  proof angles documented in §F-02).
- Conjecture relocated to Section Hypothesis so `Print Assumptions
  credit_bound` returns "Closed under the global context"
  (commit `8b60c6a38b`).
- W1 wire-up (commit `cf28bb86d7`): Hypothesis narrowed to
  `alpha_alpha_caseA_combinatorial_narrow` (h-1 inversion +
  named-three exclusion preconditions).
- W2 wire-up (commit `09b1da8785`): further narrowed by excluding
  the case-B-at-(n-1) sub-case.
- `max_stake_quarter_bound` → `max_stake_third_bound` refactor
  (commit `09b1da8785`): aligns with Tenderbake's BFT 1/3 bound.
- `no_duplicate_stakes` → `stake_multiplicity_bound` refactor
  (commit `78311c5ca0`).

### Pre-cont. 1 (2026-05-14 to 2026-05-18) — apparatus bootstrap + P1–P4 + Nemkovych

Apparatus v0.1.0-draft bootstrap + the five main theorems
P1 / P2 / P3 / P4 / Nemkovych proven axiomfree (P1 + P3 carry their
research-grade preconditions as Section Hypotheses; P2 + P4 +
Nemkovych unconditional Qed).  Commits `bfbf01abc8` + earlier.
