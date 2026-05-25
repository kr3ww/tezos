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
| Cycle transition mixing carry / drop / new-delegate | Def 3.5 + P1 across boundary | uncovered |
| Deactivation of cycle m's high-credit winner before cycle m+1 | Def 3.6 + P1 cycle m+1 | uncovered |
| Stake snapshot changes mid-cycle (should NOT — composition boundary) | spec input assumption | uncovered |

## Tier 3 — boundary values

| Scenario | Property | Status |
|---|---|---|
| Level = 0 lookup, round 0 | Def 3.4 | **covered** (TC_C7) |
| Level = R-1 lookup, round 0 | Def 3.4 | **covered** (TC_C7) |
| Round = 0, 1, R-1, R (mod-wrap boundary) | Def 3.4 | **covered** (TC_C7) |
| Credit = -S+1 (just inside lower bound) | Lemma 3.1 | **covered (pure model)** — TC_C8 |
| Credit = S-1 (just inside upper bound) | Lemma 3.1 | **covered (pure model)** — TC_C8 |
| Two equal-stake delegates, zero prior credit (forces tie on tick 1) | tie-break discipline | uncovered |

## Tier 4 — multi-actor

| Scenario | Property | Status |
|---|---|---|
| 50+ delegates with power-law stake distribution | P1 bound | uncovered |
| Bimodal stake (one 49% delegate, rest equal small) | P3 dispersion | uncovered |
| Alternating deactivate/reactivate every cycle for 5 cycles | credit-bound invariant | uncovered |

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
