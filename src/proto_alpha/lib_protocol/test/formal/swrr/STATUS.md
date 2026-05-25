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

Post cont. 48 OCaml conformance Phase 6.3 GREEN (TC_C1 v2 multi-cycle
extracted-model round-trip diff via genesis `init_first_cycles`), HEAD
is one commit ahead of cont. 47 (`6c2301f6a4`) on top of master
`23802d1074`.  Four Rocq theories compile end-to-end:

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
+ 6.3 LIVE (`test_swrr_proto_conformance.exe` GREEN, 4 tests run, 0.030s):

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

- Alcotest scenarios: 4 (`test_swrr_proto_conformance.exe`: TC_S1
  pure model + TC_C1 v0 live shape + TC_C1 v1 single-cycle full
  round-trip + TC_C1 v2 multi-cycle round-trip)
- Conformance Tezt tests: 0
- Total step-level projection checks: 48 (TC_C1 v1's 12 + TC_C1
  v2's 3 cycles × 12 = 36 position-by-position diffs at
  `blocks_per_cycle = 12`)
- Model-only liveness applications: 0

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
- **Conformance harness coverage extension** — TC_C1 v0 (shape) +
  v1 (round-trip diff at `Cycle_repr.root` with zero priors) + v2
  (multi-cycle round-trip via `init_first_cycles`, cycles
  `{0..crd}`) are GREEN.  Open extensions:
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
