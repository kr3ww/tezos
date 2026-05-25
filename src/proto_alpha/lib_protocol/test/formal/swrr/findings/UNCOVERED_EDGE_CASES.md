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
| Zero-credit newcomer delegate enters at cycle m+1 | P1 (proportionality) holds from cycle 1 | uncovered | Phase 6 generator: `new_delegate_at_cycle_boundary` |
| Deactivation reset clears negative credit | Def 3.6 + P1 over reactivation horizon | uncovered | Phase 6 generator: `deactivate_then_reactivate` |
| `total_stake = 1`, single delegate | P4 conservation trivially holds | uncovered | Phase 6 generator: `singleton_delegate` |
| Feature flag `swrr_new_baker_lottery_enable = false` (proto returns None) | Harness guard | uncovered | Phase 6 fixture: assert ValidationMachine refuses to run |

## Tier 2 — composition scenarios

| Scenario | Property | Status |
|---|---|---|
| Cycle transition mixing carry / drop / new-delegate | Def 3.5 + P1 across boundary | uncovered |
| Deactivation of cycle m's high-credit winner before cycle m+1 | Def 3.6 + P1 cycle m+1 | uncovered |
| Stake snapshot changes mid-cycle (should NOT — composition boundary) | spec input assumption | uncovered |

## Tier 3 — boundary values

| Scenario | Property | Status |
|---|---|---|
| Level = 0 lookup, round 0 | Def 3.4 | uncovered |
| Level = R-1 lookup, round 0 | Def 3.4 | uncovered |
| Round = 0, 1, R-1, R (mod-wrap boundary) | Def 3.4 | uncovered |
| Credit = -S+1 (just inside lower bound) | Lemma 3.1 | uncovered |
| Credit = S-1 (just inside upper bound) | Lemma 3.1 | uncovered |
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

_(none yet)_
