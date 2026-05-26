# SWRR — Uncovered edge cases

Catalogue of scenarios NOT currently in the conformance coverage. Used by
coverage strengthening tasks and apparatus retrofit checks.

## Tier discipline

Tiers ranked by priority. Tier 1 = most critical / most likely to surface
real divergences.

| Tier | Category | Lock-eligibility |
|---|---|---|
| 1 | Operations that touch trust-root assumptions | MUST be covered before lock |
| 2 | Operations that compose with multiple state transitions | MUST be covered before lock |
| 3 | Boundary values (zero, max, off-by-one) | MUST be covered before lock |
| 4 | Multi-actor scenarios | SHOULD be covered before lock |
| 5 | Rare but reachable paths | MAY remain uncovered with rationale |
| 6 | Documentation-grade edge cases (UI / convention) | MAY remain uncovered with rationale |

## Tier 1 — trust-root scenarios

| Scenario | Property | Status | Coverage path |
|---|---|---|---|
| Zero-credit newcomer semantics | `SWRR_credit.find` default-zero per `swrr_sampler.ml:141-145` | **covered (storage-level)** | TC_C5 in `test/test_swrr_proto_conformance.ml`.  Mid-chain delegate registration deferred — see UNCOVERED_EDGE_CASES.md §Open extensions. |
| Deactivation reset clears negative credit | Def 3.6 + P1 over reactivation horizon | **covered (reset-function level)** | TC_C6 in `test/test_swrr_proto_conformance.ml`.  Baking-driven integration deferred — see §Settled open extension. |
| Singleton delegate, P4 conservation at D=1 | P4 conservation trivially holds | **covered** | TC_C3 in `test/test_swrr_proto_conformance.ml` |
| Feature flag `swrr_new_baker_lottery_enable = false` (proto returns None) | Harness guard | **covered** | TC_C4 in `test/test_swrr_proto_conformance.ml` |

## Tier 2 — composition scenarios

| Scenario | Property | Status |
|---|---|---|
| Cycle transition mixing carry / drop / new-delegate | Def 3.5 + P1 across boundary | **covered** — carry via TC_C1 v3 (production-path multi-cycle round-trip across 5 cycles, stable delegate set), drop via TC_C10a (two-phase bake + model round-trip across deactivation boundary), new-delegate via TC_C10b (mid-chain Register_as_delegate + stake + model round-trip on cycle 3 with D'=4) |
| Deactivation of cycle m's high-credit winner before cycle m+1 | Def 3.6 + P1 cycle m+1 | **covered** — TC_C11 (baking-driven natural inactivity) |
| Stake snapshot changes mid-cycle (should NOT — composition boundary) | spec input assumption | **covered** — TC_C12 |

## Tier 3 — boundary values

| Scenario | Property | Status |
|---|---|---|
| Level = 0 lookup, round 0 | Def 3.4 | **covered** (TC_C7) |
| Level = R-1 lookup, round 0 | Def 3.4 | **covered** (TC_C7) |
| Round = 0, 1, R-1, R (mod-wrap boundary) | Def 3.4 | **covered** (TC_C7) |
| Credit = -S+1 (just inside lower bound) | Lemma 3.1 | **covered (pure model)** — TC_C8 |
| Credit = S-1 (just inside upper bound) | Lemma 3.1 | **covered (pure model)** — TC_C8 |
| Equal-stake delegates, zero prior credit (forces tie on every tick) | P1 tie-break-invariant aggregate count | **covered** — TC_C9 |

## Tier 4 — multi-actor

| Scenario | Property | Status |
|---|---|---|
| 50+ delegates with power-law stake distribution | P1 bound | uncovered |
| Bimodal stake (one 49% delegate, rest equal small) | P3 dispersion | uncovered |
| Alternating deactivate/reactivate every cycle for 5 cycles | credit-bound invariant | **covered** — TC_C13 in `test/test_swrr_proto_conformance.ml`.  One round of [active → deactivate → reactivate → deactivate → reactivate] with bake-driven natural inactivity + `Op.delegation` self-delegate reactivation; F-02 + ratio probed at 5 cycle boundaries (cycles 2, 7, 8, 13, 14); GLOBAL_MAX ratio = 0.500 at the D=2 deactivation phase. |

## Tier 5 — rare paths

| Scenario | Property | Status |
|---|---|---|
| Round >> R (e.g., round = 10·R; must still wrap correctly) | Def 3.4 | uncovered |
| Same delegate selected at level L and L+1 with stake < S/3 (should NEVER, per P3) | P3 contrapositive | uncovered |

## Tier 6 — doc-grade

| Scenario | Property | Status |
|---|---|---|
| Storage-cleanup correctness (`remove_outdated_cycle` removes only the target cycle) | out of spec scope | uncovered |
| Cache invalidation on protocol migration | out of spec scope | uncovered |

## Settled

<!-- Move scenarios here once covered (with regression-test pointer + JOURNAL date). -->

| Scenario | Closure |
|---|---|
| Singleton delegate, P4 conservation at D=1 (Tier 1) | TC_C3 in `test/test_swrr_proto_conformance.ml` — genesis with one bootstrap delegate (4M tez), read `Selected_bakers 0` from genesis context, assert FA length = R and every entry's `consensus_pk.delegate` equals the unique pkh.  Round-trips extracted `SwrrModel.precompute_cycle` on the singleton state and asserts every position = 0.  Landed cont. 49 (2026-05-25). |
| Feature flag `swrr_new_baker_lottery_enable = false` (Tier 1) | TC_C4 in `test/test_swrr_proto_conformance.ml` — 3-delegate genesis with `swrr_new_baker_lottery_enable = false`; asserts `Storage.Stake.Selected_bakers.find raw_ctxt Cycle_repr.root` returns `None`.  Verifies the proto's flag-conditional dispatch in `delegate_sampler.ml:407` correctly routes around `Swrr_sampler.select_bakers_at_cycle_end`.  Landed cont. 50 (2026-05-25). |
| Newcomer zero-credit semantics (Tier 1, storage-level) | TC_C5 in `test/test_swrr_proto_conformance.ml` — verifies `Storage.Contract.SWRR_credit` post-init.  (a) every bootstrap pkh has `Some _` after `init_first_cycles`; at least one is non-zero (storage is being populated, rules out trivial all-zero failure mode).  (b) a fresh non-registered pkh (via `Account.new_account ()`) returns `None` — the exact case that `swrr_sampler.ml:145` defaults to `Z.zero` via `Option.value ~default:Z.zero`, so a future cycle including this pkh would observe it as a zero-credit newcomer.  Landed cont. 51 (2026-05-25).  Open extension: full mid-chain delegate registration (transfer + reveal + `register_as_delegate` + bake past `consensus_rights_delay`) to exercise the runtime newcomer path. |
| Deactivation credit reset (Tier 1, reset-function level) | TC_C6 in `test/test_swrr_proto_conformance.ml` — 3-delegate genesis (1M/2M/4M tez), seeds target delegate's `SWRR_credit` to a guaranteed negative value (−100 000) via direct `Storage.Contract.SWRR_credit.add`, then drives `Swrr_sampler.reset_credit_for_deactivated_delegates raw_ctxt [target_pkh]` and asserts (a) target's post-reset credit = `Some Z.zero` (clearing the negative), (b) bystander delegate's credit unchanged (reset scoped strictly to input pkh list).  Landed cont. 52 (2026-05-25).  Open extension: baking-driven integration that exercises `Delegate_cycles.update_activity` → `reset_credit_for_deactivated_delegates` across a real `tolerated_inactivity_period` gap. |
| Round + level boundary (Tier 3, 3 rows: level=0, level=R−1, round mod-wrap) | TC_C7 in `test/test_swrr_proto_conformance.ml` — 3-delegate genesis (1M/2M/4M tez); for each of 7 boundary points `(cycle_position p, round r)` ∈ `{(0,0), (R−1,0), (0,1), (0,R−1), (0,R), (1,2R+1), (R−1,R−1)}`, constructs `Level_repr.t` + `Round_repr.t`, calls `Swrr_sampler.get_baker raw_ctxt level round_repr`, and asserts the returned `consensus_pk.delegate` equals `Selected_bakers[(p + 3·r) mod R].delegate` — using proto's own `Selected_bakers` as oracle for Def 3.4's idx formula at `swrr_sampler.ml:265`.  Landed cont. 53 (2026-05-25). |
| Credit boundary (Tier 3, 2 rows: credit = S−1 and credit = −(S−1), pure-model coverage) | TC_C8 in `test/test_swrr_proto_conformance.ml` — pure-model coverage in the family of TC_S1.  3-delegate states with stakes [3, 2, 4] (S = 9); three sub-scenarios with priors `(S−1, 0, 0)`, `(−(S−1), 0, 0)`, and `(S−1, 0, −(S−1))`.  For each: runs `SwrrModel.precompute_cycle`, asserts (i) selected length = R, (ii) every selected id ∈ {0, 1, 2}, (iii) conservation `sum(final_credits) = sum(initial_credits)` (P4 at one-cycle level, follows from `sum_stake = S0` cancelling the per-tick winner deduction).  Landed cont. 54 (2026-05-25).  Open extension: proto-side full round-trip with seeded `SWRR_credit` priors and a real cycle-end fire — blocked on `Alpha_context.Internal_for_tests.from_raw` (not exposed) or direct invocation of `Swrr_sampler.select_bakers_at_cycle_end` with synthetic `stakes_pk` (consensus_pk construction non-trivial in tests). |
| Equal-stakes tie-break (Tier 3, last Tier-3 row) | TC_C9 in `test/test_swrr_proto_conformance.ml` — 3-delegate genesis with EQUAL bootstrap balances (4M tez each).  Closes the Tier-3 row at the **tie-break-invariant** layer per `STATUS.md §Trust root`: the spec declares `≺_𝒟` abstract, the proto realises it via stateful "first in credit_list" (strict `>` in the loop), the extracted model realises it via `default_int_order = (<)` on the static id; the two orders DISAGREE by design.  Conformance therefore lives at P1 (proportionality at the cycle level): with equal stakes, each delegate is selected exactly R/D = 12/3 = 4 times in a single cycle, on EITHER tie-break choice.  The test asserts (a) each bootstrap pkh appears exactly 4 times in proto `Selected_bakers 0`, (b) each id ∈ {0, 1, 2} appears exactly 4 times in `SwrrModel.precompute_cycle` output.  Pre-tests verify the staking-weight equality after init (no silent re-balancing) and R % D = 0 (the integer-cut precondition for the aggregate assertion).  Position-by-position equality is NOT asserted — the §Trust-root tie-break gap predicts disagreement and that is the expected outcome.  Landed cont. 55 (2026-05-25). |
| Cycle-transition carry (Tier 2 partial, carry half of "cycle transition mixing carry/drop/new-delegate") | TC_C1 v3 in `test/test_swrr_proto_conformance.ml` — extends TC_C1 v2's chained-priors round-trip past the `init_first_cycles` horizon.  Distinct-balance genesis (1M/2M/4M tez) — same as v1/v2 — followed by `Block.bake_until_n_cycle_end n_extra_cycles=2`, so SWRR fires via the production path (`Delegate_cycles.cycle_end` → `Stake_storage.snapshot_stake_distribution_and_compute_baking_rights` → `Swrr_sampler.select_bakers_at_cycle_end`) for cycles `crd+1`..`crd+n_extra_cycles` = 3..4.  Two-phase storage capture: cycles 0..crd read from the genesis ctxt (before baking, since `Selected_distribution_for_cycle` gets cleaned up outside the `blocks_preservation_cycles` retention window), cycles crd+1..crd+n_extra_cycles read from the post-bake ctxt.  Iterates the model chain across the full {0..crd+n_extra_cycles} = {0..4} range, position-by-position diff vs proto `Selected_bakers c` for every cycle (5 cycles × 12 positions = 60 diff points), priors chained from cycle (c-1)'s `final_state.d_credit`.  GREEN.  Open extension: TC_C10 will perturb the delegate set across the cycle boundary (drop deactivated delegate, register newcomer) to close the drop/new halves of the Tier-2 row.  Landed cont. 56 (2026-05-25). |
| Mid-cycle stake snapshot drift (Tier 2 row 3, composition-boundary negative test) | TC_C12 in `test/test_swrr_proto_conformance.ml` — 3-delegate genesis (1M/2M/4M tez); captures `Selected_distribution_for_cycle 0` (`dist_pre`) and `Selected_bakers 0` (`bakers_pre`) from the genesis ctxt for `target_cycle = Cycle_repr.root`; builds an `Op.transaction ~fee:Tez.zero` of 100 tez from bootstrap delegate 0's implicit contract to delegate 1's; bakes one block including the op (staying within cycle 0, guarded by an explicit `current_cycle = target_cycle` post-bake sanity check); re-reads `dist_post` + `bakers_post` from the post-bake ctxt.  Asserts (a) `bakers_post` is pkh-for-pkh identical to `bakers_pre` across all R = 12 positions (the load-bearing immutability check), and (b) `dist_post` matches `dist_pre` on `Stake_repr.staking_weight` per delegate.  Hand-rolled `walk_pairs` because `List.iter2` in the protocol-test scope is shadowed by TzPervasives (returns a result requiring `~when_different_lengths`).  Verifies SWRR's composition-boundary spec input assumption: a mid-cycle transfer changes delegate active balances but does NOT propagate into the in-flight SWRR storage entries for that cycle.  Landed cont. 57 (2026-05-25). |
| High-credit-winner deactivation (Tier 2 row 2, baking-driven natural inactivity) | TC_C11 in `test/test_swrr_proto_conformance.ml` — 3-delegate genesis (1M/2M/4M tez); target = SMALLEST-stake delegate (1M tez, avoiding the all-rounds-blocked risk that targeting the largest-stake delegate would create under the `Excluding` policy at D = 3 with stakes [1;2;4]).  Bakes `n_deact_cycles = crd + tip + 2 = 6` cycle-ends via `Block.bake_until_n_cycle_end ~policy:(Excluding [target_pkh])`, so target's `last_cycle_before_deactivation` (= `crd + tip = 4` for bootstrap delegates) elapses without bumping and `Delegate_cycles.update_activity` flips target to inactive at the cycle-4 cycle-end.  That cycle-end then feeds the freshly-deactivated pkh into `Swrr_sampler.reset_credit_for_deactivated_delegates` (Def 3.6, exercised through the production path rather than in isolation as TC_C6 does), and `Delegate_sampler.select_new_distribution_at_cycle_end` excludes target from the next fire's `stakes_pk` feed.  Asserts (a) `Delegate_activation_storage.is_inactive raw_ctxt target_pkh` = true post-bake, (b) `Storage.Contract.SWRR_credit.find raw_ctxt target_pkh` = `Some Z.zero` (Def 3.6 via natural cycle_end flow), (c) target_pkh absent from `Selected_distribution_for_cycle (n_deact_cycles + crd) = 8`, (d) no entry of `Selected_bakers 8` has `consensus_pk.delegate = target_pkh` (P1 selection-layer exclusion), (e) `FA.length (Selected_bakers 8)` = `R = 12` (algorithm still produces a full R-length selection over the remaining D-1 active delegates).  Landed cont. 58 (2026-05-25).  Open extension closed cont. 59 by TC_C10a (extracted-model round-trip for the post-deactivation cycle with target dropped). |
| Cycle-transition drop half (Tier 2 row 1) | TC_C10a in `test/test_swrr_proto_conformance.ml` — same 3-delegate distinct-stake genesis as TC_C11.  Two-phase bake to capture the priors at the right moment (cycle 7's initial credits = cycle 6's final, which exist between cycle 3's cycle_end and cycle 4's cycle_end and get overwritten by cycle 4's cycle_end's fire of cycle 7).  Phase 1: bake `crd + tip = 4` cycle-ends excluding target_pkh — target still active, SWRR has fired for cycles 3..6, SWRR_credit at this moment holds the cycle-7 initial priors for ALL 3 delegates.  Phase 1 reads SWRR_credit for the 2 non-target delegates.  Phase 2: bake 1 more cycle-end — cycle 4 ends, target deactivated (last_cycle_before_deactivation = 4 ≤ 4), reset_credit zeros target's SWRR_credit, select_new_distribution_at_cycle_end ~new_cycle:5 fires SWRR for cycle 7 with target EXCLUDED from the active set (Stake_storage.set_inactive removed them in update_activity).  Phase 2 reads `Selected_distribution_for_cycle 7` (verified to have exactly 2 entries, target absent) + `Selected_bakers 7`.  Model state built with 2 delegates: stakes from the post-phase-2 distribution, priors from phase 1's non-target SWRR_credit captures.  `SwrrModel.precompute_cycle` run on this 2-delegate state and diffed POSITION-BY-POSITION (12 positions) against proto's `Selected_bakers 7`.  GREEN.  Closes the drop half of the Tier-2 cycle-transition row at the strongest fidelity (full model round-trip, not just exclusion).  Landed cont. 59 (2026-05-25). |
| Cycle-transition new-delegate half (Tier 2 row 1) | TC_C10b in `test/test_swrr_proto_conformance.ml` — 3-delegate distinct-stake genesis.  Mid-cycle-0 registration of a fresh delegate via the natural production path: (1) `Op.transaction` 100 000 tez from the 4M-tez bootstrap to the fresh account, (2) `Op.delegation ~force_reveal:true` self-delegating (reveal pubkey + register as delegate in one packed op; internally calls `Stake_storage.set_active` which adds the new pkh to `Active_delegates_with_minimal_stake`), (3) `Op.transaction ~entrypoint:Alpha_context.Entrypoint.stake` of 50 000 tez (freezes own_frozen, satisfies both `has_minimal_frozen_stake` and `has_minimal_stake_to_participate`).  Cycle 0 then ends via `Block.bake_until_n_cycle_end 1`, firing SWRR for cycle 3 = (1 + crd) with all 4 delegates included.  Pre-cycle-end SWRR_credit is read from the genesis ctxt (manager ops don't modify SWRR_credit, so post-init-first-cycles values equal cycle-3 priors for the 3 bootstrap delegates).  New delegate's prior = `Z.zero` (no SWRR_credit entry, newcomer default per `swrr_sampler.ml:141-145`).  `SwrrModel.precompute_cycle` run on the 4-delegate state and diffed POSITION-BY-POSITION (12 positions) against proto's `Selected_bakers 3`.  GREEN.  Funding/stake amounts (100 000 tez funding + 50 000 tez stake) chosen to clear the combined inclusion check `own_frozen + weighted_delegated ≥ minimal_stake` where `weighted_delegated = delegated / edge_of_staking_over_delegation (= 3)`; at funding=100k / stake=50k, total = 50k + 16.6k ≈ 66.6k ≥ 6k.  Lower funding/stake (e.g. 10k/1k) silently fails this check despite passing both `has_minimal_stake_to_be_considered` (set_active's gate) and `has_minimal_frozen_stake`.  Closes the new-delegate half of the Tier-2 cycle-transition row.  Landed cont. 59 (2026-05-25). |
