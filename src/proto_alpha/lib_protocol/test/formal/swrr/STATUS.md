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

## Current version

- **Apparatus**: v0.1.0-draft
- **This project**: v0.1 (DRAFT) — spec LOCKED at 5 pages / 323 LaTeX lines /
  6 defs + 1 lemma + 4 theorems; Rocq + harness scaffolding IN PROGRESS
- **Architecture**: 3-layer (spec → executable model → conformance harness;
  no rate-aware logic, no simulation proof needed)
- **Built at**: 2026-05-14 (Phase 4 lock); Phase 5 scaffold in progress

## Test intensity

- Alcotest scenarios: 0
- Conformance Tezt tests: 0
- Total step-level projection checks: 0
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

- Phase 6 — discharge remaining `Admitted` for P1 (proportionality),
  P3 (temporal dispersion), and Lemma 3.1 (credit bound).
  P2 (determinism) `Qed` axiom-free; P4 (conservation) `Qed` axiom-free
  (stdlib counting lemma `fold_count_eq_length` discharged 2026-05-14).
  P3 infrastructure landed 2026-05-14 (state_at_step + winners_at +
  selected/tick correspondence + sum_credits preservation, all axiom-free);
  the final P3 inequality argument still depends on `credit_bound`
  at the intermediate state.

- Phase 6 — Nemkovych structural relation
  `c_i(n) = c_entry_i + n·s_i − k_i(n)·S` discharged 2026-05-18
  ([nemkovych_structural_relation], Qed, axiom-free).  10 supporting
  lookup-on-tick lemmas, all axiom-free.

- Phase 6 — `credit_bound` (Lemma 3.1) was reformulated 2026-05-18
  with strengthened hypothesis [is_valid_cycle_entry st_entry] (the
  earlier draft's [credit_bound_inv st_entry] hypothesis was demonstrably
  insufficient — counterexample documented in SwrrSpec.v).  Full
  bracket-invariant machinery landed Qed:
    - `state_at_step_succ`, `is_valid_cycle_entry_unfold`
    - `c_bracket`, `bracket_inv`, `c_bracket_left`, `c_bracket_right`
    - `r_step` (modular arithmetic of credit transitions, handles s_l=S0)
    - `bracket_inv_clean_genesis`, `bracket_inv_implies_credit_bound`
    - `fold_left_add_ge_seed`, `total_stake_nonneg`, `in_le_total_stake`
    - `nodup_map_d_id_inj`, `sum_credits_pos_exists`, `sum_credits_clean`
    - `fold_pick_winner_seed_ge`, `fold_pick_winner_elem_ge`, `pick_winner_max`
    - `tick_state_correspondence`, `winner_credit_plus_stake_ge`,
      `winner_credit_plus_stake_pos`
    - `bracket_inv_at_state_at_step` (forward induction on n)
    - `tick_preserves_bracket_inv` — Qed, full 8-case enumeration
    - `tick_preserves_credit_bound_for_valid`
  All ~500 LoC axiom-free.

  `Print Assumptions credit_bound` shows EXACTLY ONE axiom:
  `at_most_one_A2_preservation` — the deep combinatorial sub-claim
  "given the joint invariant at step n (bracket_inv + at_most_one_A2),
  one tick preserves at_most_one_A2 at step n+1".  This is a SINGLE-TICK
  PRESERVATION form (reduced from the earlier "at_most_one_A2 for
  arbitrary state" Admitted via joint induction).

  Joint induction structure landed 2026-05-18:
    - `strong_inv n st_clean st := bracket_inv ∧ at_most_one_A2`.
    - `strong_inv_clean_genesis`: Qed (n=0 base case fully proven via
      [two_distinct_stakes_le_total] — two delegates with s ≥ S0 each
      contradict sum_stake = S0).
    - `strong_inv_preserved`: Qed (uses tick_preserves_bracket_inv +
      at_most_one_A2_preservation).
    - `strong_inv_at_state_at_step`: Qed.
    - `bracket_inv_at_state_at_step`: derived (proj1).
    - `at_most_one_A2`: derived (proj2, no longer an axiom).

  REMAINING WORK: prove at_most_one_A2_preservation by case analysis on
  the three origin categories (α, β, γ) of A2 candidates at n+1.  Proof
  estimate: 100+ lines of Rocq integer-arithmetic case work.
- Phase 6 — wire first live `Block.alpha_context` conformance round trip
  (currently the test/ stub only calls `lib_protocol` symbols sufficient to
  satisfy CONFORMANCE_POLICY's policy hook).
- Phase 6 — extend Monolith-native generator to cover Tier 1–3 from
  `findings/UNCOVERED_EDGE_CASES.md`.
- Phase 7 — first lens-3 divergence audit walk on `Swrr_sampler`.

## Last bake-off

- Last run: (none yet)
- Eq-classes: —
- Source coverage %: —
- Stale relative to last generator update: —
