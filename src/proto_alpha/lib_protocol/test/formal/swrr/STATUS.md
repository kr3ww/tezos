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
- **Stake-multiplicity bound** (added 2026-05-23, `SWRRSpec.tex`
  Notation 2.5; replaces the earlier `no_duplicate_stakes` precondition):
  at every cycle entry, for every delegate `i`,
  `3 · mult(stake_i) · stake_i ≤ total_stake` where `mult(s)` is the
  number of delegates holding stake `s`.  Equivalently: each
  duplicate-stake group's total contribution is bounded by `S0/3`.
  Implies `max_stake_third_bound` (set `mult = 1`).
  The third threshold aligns with Tenderbake's BFT safety bound
  (no single party ≥ 1/3 of the stake).  Mainnet satisfies it
  trivially (all 226 active bakingPowers distinct on TzKT ⟹ mult = 1
  everywhere, reducing to `3·stake ≤ S0`; top baker ~10% of `S0`).
  Engineering rationale: `no_duplicate_stakes` was not a property of
  Tezos protocol semantics; the multiplicity bound is the structural
  analog that admits some duplicates (when the duplicate-group sum
  stays under `S0/3`) while still ruling out the lockstep-A2
  counterexamples (CE1/CE2/CE3) discovered 2026-05-20.
- **Max-stake third bound** (retained, `SWRRSpec.tex` Notation 2.6):
  `3 · stake_i ≤ S0` for every `i`.  Implied by the multiplicity bound
  but kept as a separate named hypothesis because the β/γ branches of
  `at_most_one_A2_preservation` close by direct invocation of this
  form (without needing multiplicity).

## Current version

- **Apparatus**: v0.1.0-draft
- **This project**: v0.1 (DRAFT) — spec at 7 pages / 7 defs + 1 lemma +
  4 theorems + 5 remarks (Remark `rem:credit-bound-reachable` records
  the reachable-state nature of `lem:credit-bound` with the
  motivating $\alpha, \alpha$ case-A witness display, post-2026-05-24
  cont. 42 doc-sync).  Rocq side: all main theorems axiom-free at
  the proof-checker level (`Print Assumptions` returns "Closed under
  the global context" for the eleven main theorems listed in cont. 41
  below).  Residual reachability claims live as explicit Section
  Hypotheses: `credit_bound` (uniform-D, F-02, replacing the retired
  W1/W2-narrowed `alpha_alpha_caseA_combinatorial_narrow` 2026-05-24
  cont. 41) and `no_consecutive_repeats` (F-03).  (The earlier F-05
  path 1 alternative chain `stride_inv_credit_bound` via Waldspurger
  stride-INV was retired 2026-05-25 cont. 44 as logically redundant
  to F-02; see cont. 44 §StrideInv cleanup below.)  P1's bound was
  loosened from `≤ 1` to `≤ 2`
  to match the provable bound under non-clean cycle entry; the
  tighter classical bound is left as future work.  Harness
  scaffolding IN PROGRESS.
- **Architecture**: 3-layer (spec → executable model → conformance harness;
  no rate-aware logic, no simulation proof needed)
- **Built at**: 2026-05-14 (Phase 4 lock); Phase 6 — credit_bound proof
  decomposed via 3 local combinatorial axioms 2026-05-21 (commits
  `1c96a1bddf` + `b9f5cc5bbb`); 2 of 3 discharged 2026-05-22 as Lemmas
  (commit `dcd018fa2e`); residual (α, α) case-A reframed as
  Conjecture 2026-05-22 after C3 wins-counter/gcd survey ruled out
  algebraic closure (see `findings/DIVERGENCE_FINDINGS.md` §F-02);
  same day relocated from global `Conjecture` to Section `Hypothesis`
  so `Print Assumptions credit_bound` returns "Closed under the global
  context" (commit `8b60c6a38b`).  Same session: P1 reformulated with
  hypothesis `is_valid_cycle_entry` + bound loosened to `≤ 2`, proven
  axiom-free via Nemkovych + credit_bound; P3 reformulated with
  hypothesis `is_valid_cycle_entry` and proven via Section Hypothesis
  `no_consecutive_repeats` (§F-03) since `max_stake_third_bound`
  makes the LaTeX P3 conclusion `3·s ≥ S` unsatisfiable.  All five
  main theorems now report "Closed under the global context".
  Session 2026-05-23: `no_duplicate_stakes` precondition retired from
  the proof chain and replaced by the stricter (but mainnet-equivalent)
  `stake_multiplicity_bound`; engineering rationale per `Trust root`
  above.  All five main theorems remain "Closed under the global
  context"; `alpha_alpha_caseA_combinatorial` Section Hypothesis still
  the single reachability residual (now stated with the new
  precondition).  Same session — partial structural-reachability
  progress: three axiom-free arithmetic Sub-Lemmas
  (`alpha_alpha_caseA_winner_residue_half_bound`, `..._alpha_loser_
  not_prev_winner`, `..._winner_not_prev_winner`) + one main Lemma
  (`alpha_alpha_caseA_named_three_not_prev_winner`) rule out
  `w_prev = d_w_old, d_1_old, d_2_old` as the (n-1)→n tick winner in
  any (α, α) case-A configuration at step n ≥ 1.  See
  `findings/DIVERGENCE_FINDINGS.md` §F-02 §Attempted proof angles #5
  for the argument structure.

  Session 2026-05-23 (W1 wire-up): the Hypothesis is now narrowed at
  the proof-checker level.  `alpha_alpha_caseA_combinatorial` is a
  proven Lemma (n=0 closes algebraically; n≥1 reduces to the narrow
  Hypothesis via `alpha_alpha_caseA_named_three_not_prev_winner` +
  `state_at_step_inversion`).  The remaining Section Hypothesis
  `alpha_alpha_caseA_combinatorial_narrow` bakes in the h-1 inversion
  context (n ≥ 1, st_pre, w_prev, bracket_inv at Nat.pred n, tick
  st_pre = Some (w_prev, st)) AND the named-three exclusion
  (w_prev ≠ d_w_old/d_1_old/d_2_old) as preconditions.  Bracket-at-
  (n-1) flows in from a strengthened `strong_inv` (now carrying
  `forall k < n, bracket_inv k st_clean (state_at_step k st_clean)` as
  a third conjunct).  `at_most_one_A2_preservation` and
  `strong_inv_preserved` thread clean-genesis + bracket-chain through.
  New axiom-free helper `state_at_step_inversion` (h-1 inversion lemma)
  added.  All five main theorems remain "Closed under the global
  context".  Zero `Admitted`, zero `admit` tactic.

  Session 2026-05-23 (W2-restricted): one further slice of the (α, α)
  case-A residual surface closed axiom-free.  Sub-Lemma 4 rules out
  `w_prev = d_other_pre` when `d_other_pre` is in case-B at step
  (n-1): under the named-one exclusion `w_prev ≠ d_id d_w_old`,
  `tick_state_correspondence` collapses on `d_w_old` and
  `winner_credit_plus_stake_ge` at `st_pre` against `d_w_pre` gives
  `c_other_pre + s_other ≥ r_w`; Sub-Lemma 1's `2·r_w ≥ S0` combined
  with case-B's `c_other_pre = r_other_pre - S0` and
  `max_stake_third_bound` on `d_other_pre` contradicts via `lia`.
  Two new axiom-free Lemmas: pure-Z arithmetic
  `alpha_alpha_caseA_d_other_caseB_arith` + state-level wiring
  `alpha_alpha_caseA_d_other_caseB_excluded`.  Uniform in D (no
  D-stratification per [feedback-d-stratification-non-converging]).

  Session 2026-05-23 (W2 wire-up): the further narrowing landed at
  the proof-checker level.  `alpha_alpha_caseA_combinatorial_narrow`
  now additionally bakes in `forall d_other_pre, In d_other_pre
  st_pre → d_id d_other_pre = w_prev → d_credit d_other_pre =
  (Nat.pred n · s_other) mod S0 → False` as a precondition (i.e.,
  the case-B-at-(n-1) sub-case is excluded from the residual).  The
  original-shape Lemma `alpha_alpha_caseA_combinatorial` discharges
  the new premise by case-splitting `bracket_inv` at (n-1) on
  `d_other_pre`: case-A invokes the narrow Hypothesis; case-B
  applies `alpha_alpha_caseA_d_other_caseB_excluded` directly.  The
  residual conjecture is now "no reachable (α, α) case-A
  configuration at step n ≥ 1 has `w_prev ∉ {d_w_old, d_1_old,
  d_2_old}` AND `d_other_pre` (the (h-1) predecessor of `w_prev`)
  in case-A at (n-1)".  All five main theorems remain "Closed under
  the global context".  Zero `Admitted`, zero `admit` tactic.

  Session 2026-05-23 (max-stake-third refactor): the
  `max_stake_quarter_bound` precondition (`4·s ≤ S0`) was replaced
  by `max_stake_third_bound` (`3·s ≤ S0`) to align with Tenderbake's
  BFT safety bound (`< 1/3`).  `stake_multiplicity_bound` likewise
  weakened from `4·mult·s ≤ S0` to `3·mult·s ≤ S0`.  Sub-Lemma 1
  re-derived with weaker conclusion `3·r_w ≥ S0` (instead of
  `2·r_w ≥ S0`); Sub-Lemmas 2-4 + αβ + αγ re-derived under the
  looser bound — all close via `lia` (Sub-Lemmas 3-4 by 1 mutez at
  the boundary).  All five main theorems remain "Closed under the
  global context".  Residual Hypothesis surface is now strictly
  broader (covers `S0/4 < max ≤ S0/3` regime previously excluded).
  Mainnet still satisfies the bound trivially (top baker ~10% S0).

  Session 2026-05-23 (PhiABound Option B — full closure, steps 1-5).
  All five steps of the Σc² Lyapunov work plan landed in
  `theories/PhiABound.v`.  Empirical justification: 624M ticks from
  `experiments/a2_sweep/lyapunov_boundedness_screen.ml` show Σc² has a
  clean sub-level-set property at K = ½·S0² (bucket [0.50, 0.75)·S0²
  avg-Δ = −34; [2.00, ∞)·S0² is EMPTY across all observed ticks).

  The new Section Hypothesis `sigma_csq_sublevel_set` states the
  per-tick local form of this property — single per-tick conditional,
  no n-tick history, no h-1 inversion (contrast with
  `alpha_alpha_caseA_combinatorial_narrow`'s 4-way combinatorial fact +
  bracket_inv at all earlier steps).  This is a *relocation* of the
  residual to a structurally simpler surface; the underlying
  anti-correlation content remains the open mathematical question.

  Discharged lemmas:
    - `tick_sum_csquared_jump_bound` — axiom-free.  Per-tick algebra
      Δ(Σc²) = 2B + Σs² − 2·S0·(c_w + s_w) + S0² + AM-GM 2B ≤ Σc² + Σs²
      + winner-credit-plus-stake-pos (from sum_credits = 0 +
      pick_winner_max) ⟹ Σc²(post) ≤ 2·Σc²(pre) + 3·S0².
    - `sum_csquared_valid_entry_bound` / `sum_csquared_reachable_bound`
      — axiom-free modulo `sigma_csq_sublevel_set`.  Induction on
      is_valid_cycle_entry + reachable_in_cycle; case-split on whether
      2·Σc²(st) ≥ S0² (Hypothesis fires) or below (jump bound applies).
      Both branches preserve the invariant Σc² ≤ 4·S0².
    - `phi_a_bound : phi_a st <= 4 · total_stake st_entry` — axiom-free
      modulo `sigma_csq_sublevel_set`.  From Σc² ≤ 4·S0² + max_c ≥ 0 +
      min_c ≤ 0 (under sum_credits = 0), `Z.square_le_simpl_nonneg`
      gives max_c ≤ 2·S0 and min_c ≥ −2·S0; their difference ≤ 4·S0.
    - `credit_bound_via_phi_a : −2·S0 ≤ d_credit d ≤ 2·S0` (non-strict)
      — axiom-free modulo `sigma_csq_sublevel_set`.  Direct chain via
      c_d² ≤ Σc² ≤ 4·S0² + `Z.square_le_simpl_nonneg`.  The constant
      MATCHES the original credit_bound's 2·S0; strictness is lost
      (`≤` vs `<`).

  Trade-off vs the credit_bound chain (W1-narrowed
  `alpha_alpha_caseA_combinatorial_narrow`):
    - Same |c_d| ≤ 2·S0 constant on credits.
    - Strict vs non-strict bound (`<` lost).
    - phi_a bound loosened from 2·S0 (original) to 4·S0 (Option B).
    - Residual Hypothesis structurally simpler (per-tick local form).

  ~570 LoC of new axiom-free Rocq across the five steps.  The old
  `argmax_c_wins_frequency` Section Hypothesis is now genuinely
  vestigial (no proof depends on it) and may be removed in a later
  cleanup pass.  All seven new axiom-free helpers from step 1
  (`sum_csquared_cons`, `c_squared_nonneg`, `sum_csquared_nonneg`,
  `sum_csquared_clean_genesis`, `c_squared_le_sum_csquared`,
  `max_c_squared_le_sum_csquared`, `min_c_squared_le_sum_csquared`)
  plus the new step-2/3/4/5 helpers (`sum_sq_stakes_le_total_sq`,
  `winner_credit_plus_stake_pos`, `sum_csquared_credit_increment`,
  `sum_csquared_deduct_winner`, `two_sum_cross_cs_le`,
  `is_valid_cycle_entry_sum_credits_zero`, `sum_csquared_valid_entry_bound`,
  `sum_csquared_reachable_bound`) report "Closed under the global
  context".

  Same session — Option B's parallel P1 derivation landed as
  `P1_proportionality_via_phi_a` (~30 LoC).  Bound K=4 (non-strict)
  rather than the original P1's K=2 (strict) — the factor-2 looseness
  flows directly from credit_bound_via_phi_a's `|c_d| ≤ 2·S0` vs the
  original credit_bound's `|c_d| < S0`.  Proof template mirrors
  SwrrSpec's `P1_proportionality` exactly, substituting
  credit_bound_via_phi_a for credit_bound.  Axiom-free modulo the
  `sigma_csq_sublevel_set` Hypothesis.

  Same session — cleanup + closure-attempt pass.  The vestigial
  `argmax_c_wins_frequency` Section Hypothesis (Lemma 3 from the
  superseded frequency-based approach) has been removed; the project
  no longer carries it as a discharged parameter.  A new axiom-free
  Lemma `sum_csquared_post_tick_decomp` provides the exact per-tick
  algebraic identity Δ(Σc²) = 2·B + Σs² − 2·S0·(c_w + s_w) + S0², so
  the algebraic content is now explicitly available without going
  through `tick_sum_csquared_jump_bound`.  An attempt to close
  `sigma_csq_sublevel_set` from wf_state + max_stake_third +
  sum_credits = 0 alone is documented in PhiABound.v's comment block
  preceding the Hypothesis: rigorous analysis shows closure requires
  either max_c ≥ 13·S0/12 in high-Σc² states (false under credit_bound)
  or a tight Cauchy-Schwarz residual on B (factor 5x loose in the
  worst case).  Both fail because reachable-state structural facts
  (credit-stake anti-correlation, max_c concentration) are not
  derivable from the algebraic axioms — they require the same
  win-count integrality / bracket_inv content as the (α, α) chain.
  The conclusion stands: `sigma_csq_sublevel_set` remains the single
  research-grade Section Hypothesis in PhiABound.v, and closing it
  to zero is open research.

  Same session — full vestige sweep of PhiABound.v.  Ten now-unused
  items from the superseded frequency-based approach (Lemma 1/2/3 chain)
  and the session-1 strict-bound stubs were removed: `is_argmax_c`
  Definition; `phi_a_clean_genesis`, `phi_a_nonneg`,
  `phi_a_bound_implies_credit_bound`, `fold_left_max_triple_upper`,
  `max_c_triple_upper_nonempty`, `tick_max_c_growth_bound`,
  `argmax_c_wins_drops_max`, `argmax_c_loses_grows_max` Lemmas;
  plus three orphaned section-header comments and the stale
  `argmax_c_wins_frequency` cross-reference.  ~111 LoC removed.
  File 1144 → 1033 lines.  Final compile clean; all six theorems
  in the working chain (`sum_csquared_post_tick_decomp`,
  `tick_sum_csquared_jump_bound`, `sum_csquared_reachable_bound`,
  `phi_a_bound`, `credit_bound_via_phi_a`,
  `P1_proportionality_via_phi_a`) report "Closed under the global
  context".

  Session 2026-05-23 (Direction A — A1 infrastructure landed, A2
  empirically refuted and rolled back).  Two commits ahead of
  `1afe1ddcf2`:

    - `3debfd0137` "Proto/Formal/SWRR: stake_weighted_wins per-delegate
      infrastructure" — six axiom-free helpers in `theories/PhiABound.v`
      (+123 LoC, 1336 → 1459): `win_count` (sugar for
      `count_occ Nat.eq_dec (winners_at order n st) i`),
      `win_count_nonneg`, `lookup_stake_state_at_step` (n-tick stake
      invariance), `lookup_credit_state_at_step_clean` (per-delegate
      Nemkovych under clean genesis: c_d(post) = n·s_d − k_d(n)·S0),
      `fold_right_lookup_stake_ext` (pointwise extensionality), and
      `stake_weighted_wins_via_lookup` (W(n) = fold over winners_at).
      All "Closed under the global context"; existing Hypothesis
      surface (`alpha_alpha_caseA_combinatorial_narrow`,
      `no_consecutive_repeats`, `sigma_csq_sublevel_set`) unchanged.

    - `4693655cf6` "Proto/Formal/SWRR/methodology: stake_weighted_P1
      refutation screen" — `experiments/a2_sweep/stake_weighted_p1_screen.ml`
      (+250 LoC).  Adversarial sweep S0 ∈ [3, 30] × D ∈ [2, 6] × all
      stake multisets × identity/reverse tiebreak × n ∈ [1, 80] = 4166
      trajectories / 333280 ticks.  Refutes the candidate Hypothesis
      `S0·W(n) ≥ n·Σs²` at every precondition surface available:
      10783 violations under the strongest filter (`distinct_stakes`,
      ~9.7% of ticks).  Minimal counterexample S0=15, s=(1,2,3,4,5),
      n=4, identity tiebreak: W(4)=14 ⟹ S0·W=210 < 220 = n·Σs².
      Pattern: identity tiebreak means highest-stake delegate wins
      first, lowest-stake delegates win last, creating a transient
      deficit in stake-weighted wins early in the trajectory.

  Structural reading.  B(n) := n·Σs² − S0·W(n) is NOT sign-controlled
  on reachable trajectories; it oscillates around 0, bounded in
  magnitude by √2·S0² (Cauchy–Schwarz on the empirical Σc² ≤ 2·S0²).
  Any cumulative directional Lyapunov-style claim on B (the original
  shape of `stake_weighted_P1`) is structurally wrong on SWRR; only
  a magnitude bound holds.  The Hypothesis was added briefly, then
  retracted in the same session after the screen.  Per
  `[[feedback-verify-property-before-proving]]`: screening should
  have preceded the Hypothesis landing, not followed it.

  Net effect on Hypothesis surface and theorem closures: UNCHANGED.
  All eight main theorems (`credit_bound`, `P1_proportionality`,
  `P2_determinism`, `P3_dispersion`, `P4_conservation`, `phi_a_bound`,
  `credit_bound_via_phi_a`, `P1_proportionality_via_phi_a`) still
  report "Closed under the global context".  Zero `Admitted`, zero
  `admit` tactic.  Direction A as a cumulative directional approach
  is closed off; future `sigma_csq_sublevel_set` closure attempts
  must target the per-tick form directly.

  Same session — `/formal-check` audit run.  4 drift items recorded:
  STATUS.md was stale relative to the two new commits (this very
  update closes that); `sigma_csq_sublevel_set` not yet documented in
  `findings/DIVERGENCE_FINDINGS.md` despite gating three theorems;
  Direction A retraction not yet documented in
  `findings/DIVERGENCE_FINDINGS.md`; `report/BENCHMARKS.md` shows a
  placeholder `eq-class count: —` (no bake-off ever run for SWRR).
  Items 2 and 3 closed in commit `95bc81ab15` (F-04
  `sigma_csq_sublevel_set` + R-01 `stake_weighted_P1` refuted-
  candidate entry in `findings/DIVERGENCE_FINDINGS.md`).  Item 4
  remains non-blocking (SWRR has never run a Monolith-native
  bake-off; placeholder `eq-class count: —` is the in-flight
  indicator, not a violation).  Audit snapshot recorded in
  `history/JOURNAL.md`.

  Session 2026-05-23 (F-04 refutation + cycle-level periodicity
  discovery + stride/VTRR direction recorded).  Three commits ahead
  of `7612e4b5f0`:

  **F-04 REFUTED**.  `experiments/a2_sweep/sigma_csq_b_signcond_
  screen.ml` (per-tick conditional screen, +293 LoC, 4166
  trajectories / 333280 ticks) refutes the Section Hypothesis
  `sigma_csq_sublevel_set` directly.  At `distinct_stakes` filter:
  **3561 (A)-violations** of `Δ(Σc²) ≤ 0` in the high-regime
  bucket (~31% of 11350 high-regime ticks).  Minimal CE:
  `S0=15, stakes=[1;2;3;4;5], n=8, identity` — pre-tick
  `Σc²=130 ≥ S0²/2 = 112.5`, post-tick `Σc²=160`, **Δ=+30**.
  Threshold sweep on the same screen shows raising K from S0²/2
  to S0² leaves 30 / 217 = 14% violations; the bucket is empty
  only above 1.5·S0² but no `Σc² ≤ 1.5·S0²` invariant has been
  proved.  Hypothesis cannot be salvaged by threshold tightening.
  Full refutation record + minimal CE trace in
  `findings/DIVERGENCE_FINDINGS.md` §R-02.

  **Implications**.  The Option B closure chain (`phi_a_bound`,
  `credit_bound_via_phi_a`, `P1_proportionality_via_phi_a` in
  `theories/PhiABound.v`) is gated on a Section Hypothesis with
  no satisfiable instance on reachable states beyond the trivial
  low-Σc² regime where the implication is vacuous.  All three
  theorems remain formally axiom-free (Print Assumptions still
  reports "Closed under the global context" — the Hypothesis is
  a universal precondition per
  `[[feedback-print-assumptions-section-pitfall]]`), but the
  precondition is empirically false on the production-relevant
  state space.  The original (α, α) chain via F-02 is unaffected
  and remains the primary `credit_bound` proof.  Cleanup of the
  dead PhiABound.v theorems is **deferred** to a separate commit
  pending direction choice (full removal vs salvaging axiom-free
  helpers vs replacement by the stride invariant described
  below).

  Project-wide research-grade Hypothesis surface:
  **2 valid** (`alpha_alpha_caseA_combinatorial_narrow` F-02,
  `no_consecutive_repeats` F-03) + **2 refuted-and-recorded**
  (`stake_weighted_P1` R-01, `sigma_csq_sublevel_set` R-02).
  No new gating Hypotheses introduced.

  **NEW open structural observation: cycle-level periodicity at
  P = total_stake**.  Two additional screens land:
  `experiments/a2_sweep/sigma_csq_cycle_screen.ml` (+~280 LoC,
  S0 ∈ [3, 30], D ∈ [2, 6]) and `sigma_csq_cycle_screen_
  extended.ml` (+~360 LoC, S0 ∈ [3, 100], D ∈ [2, 12], 5
  tiebreaks including the proto-style history-dependent one
  transcribed from `a2_sweep.ml`).  Combined coverage:
  **1.1M cycle boundaries / 0 CEs**.  Empirical fact: from
  clean genesis, `state_at_step order (total_stake st_entry)
  st_entry = st_entry` — i.e., **every delegate wins exactly
  s_d times in S0 ticks**, regardless of tiebreak.  This is the
  cycle-zero property of Waldspurger & Weihl 1995 ("Stride
  Scheduling", MIT/LCS/TM-528) and Nieh & Vaill 2001 (USENIX
  ATC VTRR), now documented in `findings/DIVERGENCE_FINDINGS.md`
  §F-05 with the honest probability landscape for the two
  candidate Rocq closure paths:

    - **Stride-INV port** (~50–70%, ~3–4 sessions, ~300 LoC):
      Waldspurger's pairwise relative bound `|c_i·s_j − c_j·s_i|
      ≤ S0·(s_i + s_j)` empirically holds on SWRR trajectories;
      per-step preservation needs careful argmax-c+s + Nemkovych
      + conservation argument.  Yields non-strict, D-dependent
      bound `|c_d| ≤ (D+1)·S0/3` under `max_stake_third`
      (matches the Option B `2·S0` constant for D = 5,
      unconditionally).  Clean axiom-free replacement for the
      dead Option B chain, but does NOT yield the strict
      `|c_d| < S0` of the production credit_bound.

    - **Periodicity proof** (~5–30%): proving
      `state_at_step S0 = clean_genesis` directly.  By Nemkovych
      this is equivalent to `k_d(S0) = s_d`; the relative-bound
      invariant alone does not force this (admits off-by-one
      perturbations).  Closure requires structural content
      equivalent to F-02; not a genuinely new angle.

  **No previously-validated Rocq theorems lost**.  Hypothesis
  surface count and Print Assumptions reports unchanged
  (theorems gated on refuted Hypothesis are still axiom-free
  Rocq terms; only the precondition's satisfiability is
  affected, which Rocq does not check).  All eight main
  theorems still "Closed under the global context".  Zero
  `Admitted`, zero `admit` tactic.

  Session 2026-05-23 (cont. 11 — stride-INV foundation).  F-05 path 1
  (Waldspurger stride-INV port) opened in earnest.

  Empirical pre-validation per [[feedback-sweep-range-adversarial]]:
  `experiments/a2_sweep/stride_inv_screen.ml` (+~320 LoC, pure OCaml,
  per-tick check of `forall i j, |c_i·s_j − c_j·s_i| <= S0·(s_i + s_j)`
  on every reachable state).  Adversarial sweep `S0 ∈ [3, 100]`,
  `D ∈ [2, 12]`, 5 tiebreaks (identity, reverse, parity-then-id,
  random-perm, proto-style), 5·S0 ticks per trajectory, cap 50
  partitions per cell.  Combined: 223420 trajectories /
  **65 831 970 tick checks / 0 violations** across all five tiebreaks.
  Strict superset of the previous (S0 ∈ [3, 30], D ∈ [2, 6], 2
  tiebreaks) sanity check from F-05's first-pass screen.  Strong
  empirical backing.

  Rocq foundation landed at `theories/StrideInv.v` (+~190 LoC, axiom-
  free):
    - `stride_inv` predicate (state-level, computes `S0` from `total_stake`).
    - `stride_inv_clean_genesis` (Qed): all credits zero ⟹ invariant
      trivial (LHS = 0, RHS ≥ 0 from `total_stake ≥ 0` + `d_stake ≥ 0`).
    - `stride_inv_from_clean_genesis_constructor` (Qed): convenience
      wrapper matching `is_valid_cycle_entry`'s `clean_genesis` shape.
    - Two small helpers `stride_inv_stake_nonneg`,
      `stride_inv_total_nonneg`.
    - Detailed proof-strategy SKETCH for the per-tick preservation
      argument in a comment block (key step: credit-increment is
      cross-product-invariant; loser-loser pair preserves directly;
      winner-loser pair requires `pick_winner_max` + a sign-mixed
      lower bound `X ≥ −S0·s_w` from argmax on c+).  Concretises the
      F-05 path 1 cost projection: ~200–400 LoC of axiom-free Rocq
      across 5 sub-lemmas + 2 corollary theorems.

  `Print Assumptions stride_inv_clean_genesis` and
  `Print Assumptions stride_inv_from_clean_genesis_constructor` both
  report "Closed under the global context".  No new research-grade
  `Hypothesis` introduced.  All eight prior main theorems unaffected.

  Listed in `_CoqProject` between `PhiABound.v` and `SwrrExtraction.v`
  so the dependency order matches the eventual reuse of PhiABound's
  `winner_credit_plus_stake_pos` / `pick_winner_max` lemmas in the
  preservation step.

  Session 2026-05-23 (cont. 12 — stride-INV linear preservation steps).
  Two further axiom-free Qed Lemmas landed in `theories/StrideInv.v`
  (+~85 LoC, file 195 → 280 LoC):

    - `in_credit_increment` (Qed): element-level inversion — every
      member of `credit_increment st` is the image of some `d_old` in
      `st` with `d_id`/`d_stake` preserved and `d_credit` bumped by
      `d_stake`.
    - `stride_inv_credit_increment` (Qed): `stride_inv` is preserved
      by `credit_increment`.  Cross product is invariant under the
      `c_i ⟼ c_i + s_i` shift (the `s_i·s_j` terms cancel);
      `total_stake` invariance from `credit_increment_total_stake`.
    - `stride_inv_post_tick_loser_loser` (Qed): per-tick preservation
      restricted to pairs of NON-WINNERS.  Uses
      `tick_state_correspondence` to expose each `d`'s origin in `st`,
      observes that the winner-deduct branch is `0` for non-winners,
      and collapses the post-tick cross-product to its pre-credit-
      increment value.  `total_stake` invariance via
      `tick_preserves_total_stake`.

  Print Assumptions reports "Closed under the global context" for all
  three.  No new research-grade Hypothesis introduced.  All eight
  prior main theorems unaffected.  Zero `Admitted`, zero `admit`.

  Session 2026-05-23 (cont. 13 — winner-loser preservation, partial
  closure).  One further Lemma + one new Section Hypothesis landed in
  `theories/StrideInv.v` (+~140 LoC, file 280 → 489 LoC):

    - `stride_inv_post_tick_winner_loser` (Qed, "Closed under the
      global context"): per-tick preservation for pairs where one
      side is the tick winner.  Wires `tick_state_correspondence` on
      both correspondents, normalises the winner/loser flag from
      `Nat.eqb (d_id _) w`, and exposes the algebraic identity
      `Y_post = Y_pre − S0·s_j_old`.  Upper bound closes via
      `nia` from pre-INV upper + `s_j_old ≥ 0`.  Lower bound
      case-splits on `s_j_old` vs `s_w_old`:
        - `s_w_old ≤ s_j_old`: axiom-free.  `winner_credit_plus_stake_ge`
          on `d_j_old` + `nodup_map_d_id_inj` identifies the
          existential winner with our `d_w_old`, yielding
          `c_j_old + s_j_old ≤ c_w_old + s_w_old`.  Combined with
          `winner_credit_plus_stake_pos` (c+_w > 0) and
          `s_j_old − s_w_old ≥ 0`, `nia` closes via the algebraic
          factor `s_w_old · (c+_w_old − c+_j_old)` ≥ 0.
        - `s_j_old < s_w_old`: invoke the new Section Hypothesis.
    - `stride_inv_winner_loser_residual` (Section Hypothesis, NEW):
      narrowly-stated cross-product lower bound
        − S0 · s_w_old ≤ c_w_old · s_j_old − c_j_old · s_w_old
      under the precondition `s_j_old < s_w_old`.  Carries
      `wf_state + max_stake_third + sum_credits = 0 + stride_inv +
      tick = Some (w, st') + d_id d_w_old = w + d_id d_j_old ≠ w` as
      preconditions, isolating the minimal residual.  Adversarial
      analysis (D = 12, s_w = S0/3, s_j = 1) confirms the algebraic
      content of pre-INV + sum_credits = 0 + max_stake_third is
      insufficient to close axiom-free; the residual requires
      structural reachability content equivalent to F-02's win-count
      integrality.  Empirical backing: 65.83 M tick checks from
      `experiments/a2_sweep/stride_inv_screen.ml` (S0 ∈ [3, 100],
      D ∈ [2, 12], 5 tiebreaks, 5·S0 ticks from clean genesis), 0
      violations of `stride_inv` on reachable states — which implies
      the residual on the reachable state space.  The screen does NOT
      validate single-step preservation from an arbitrary pre-INV
      state, hence the Hypothesis remains research-grade.

  Project-wide research-grade Hypothesis surface:
  **3 valid** (`alpha_alpha_caseA_combinatorial_narrow` F-02,
  `no_consecutive_repeats` F-03, `stride_inv_winner_loser_residual`
  F-05 — NEW) + **2 refuted-and-recorded** (`stake_weighted_P1` R-01,
  `sigma_csq_sublevel_set` R-02).  All ten main theorems
  (`credit_bound`, `P1_proportionality`, `P2_determinism`,
  `P3_dispersion`, `P4_conservation`, `phi_a_bound`,
  `credit_bound_via_phi_a`, `P1_proportionality_via_phi_a`,
  `stride_inv_clean_genesis`, `stride_inv_post_tick_winner_loser` —
  with `stride_inv_post_tick_loser_loser` and the credit-increment
  helpers as supporting infrastructure) report "Closed under the
  global context".  Zero `Admitted`, zero `admit`.

  Session 2026-05-23 (cont. 14 — tick_preserves_stride_inv assembled).
  One further Qed Lemma landed in `theories/StrideInv.v` (+~55 LoC):

    - `tick_preserves_stride_inv` (Qed, "Closed under the global
      context"): per-tick preservation of the full `stride_inv`
      predicate.  Case-splits the pair (d1, d2) on `Nat.eq_dec
      (d_id _) w`:
        - both winner: `tick_preserves_wf` + `nodup_map_d_id_inj`
          identifies d1 = d2; cross product = 0; bound trivial via
          `Z.mul_nonneg_nonneg`.
        - winner-loser: direct application of
          `stride_inv_post_tick_winner_loser`.
        - loser-winner: argument-swap + `Z.abs_opp` symmetry recovers
          the post-tick bound.
        - loser-loser: direct application of
          `stride_inv_post_tick_loser_loser`.
      No new Hypothesis introduced.  The residual
      `stride_inv_winner_loser_residual` flows through unchanged.

  Session 2026-05-23 (cont. 15 — forward induction landed).  Two
  axiom-free Qed Lemmas + one helper landed in `theories/StrideInv.v`
  (+~70 LoC):

    - `sum_credits_all_zero` (Qed, axiom-free helper): from `forall d
      in st, d_credit d = 0`, derive `sum_credits st = 0` by induction
      on `st`.
    - `stride_inv_at_state_at_step` (Qed, "Closed under the global
      context"): forward induction over `n` ticks.  Threads the four
      preconditions (wf, max_stake_third, sum_credits=0, stride_inv)
      via the existing `tick_preserves_*` lemmas + the new
      `tick_preserves_stride_inv`.  When `tick` returns `None` (only
      possible on empty `st`, excluded by `wf_state`), the state is
      unchanged and the precondition flows through trivially.
    - `stride_inv_via_clean_genesis` (Qed, "Closed under the global
      context"): clean-genesis entry-point.  Combines
      `stride_inv_clean_genesis` (Qed base case, all credits zero ⟹
      stride_inv) with the forward induction.  Does NOT yet derive
      `max_stake_third_bound` from `stake_multiplicity_bound`; that
      step is left to the eventual `credit_bound_via_stride`
      corollary (which will likely use `is_valid_cycle_entry` as the
      single entry-point hypothesis).

  Print Assumptions on both `stride_inv_at_state_at_step` and
  `stride_inv_via_clean_genesis` reports "Closed under the global
  context".  Hypothesis surface unchanged (still
  `stride_inv_winner_loser_residual` as the single F-05 path 1
  residual).  Zero `Admitted`, zero `admit`.

  Session 2026-05-23 (cont. 16 — credit_bound_via_stride landed).  One
  Fixpoint + four Qed Lemmas in `theories/StrideInv.v` (+~140 LoC):

    - `sum_cross_w` (Fixpoint): pairwise cross-product fold over a
      delegate list with a fixed anchor `d_w`.
    - `sum_cross_w_identity` (Qed, axiom-free): algebraic identity
      `sum_cross_w d_w l = c_w · total_stake l − s_w · sum_credits l`.
    - `sum_cross_w_abs_bound` (Qed, axiom-free): triangle bound on
      the absolute value of the fold via `Z.abs_triangle` + pointwise
      stride_inv bound.  Yields `|sum_cross_w d_w l| ≤ S0 · (length
      l · s_w + total_stake l)`.
    - `credit_bound_via_stride_state` (Qed, "Closed under the global
      context"): per-delegate bound on a single state under
      `wf_state + sum_credits = 0 + stride_inv`.  Combines identity
      at sum_credits = 0 with `Z.abs_mul` + `Z.abs_eq` on S0 > 0 to
      derive `|c_d| ≤ length st · s_d + total_stake st`.
    - `credit_bound_via_stride` (Qed, "Closed under the global
      context"): clean-genesis corollary.  Threads
      `state_at_step_preserves_sum_credits` (sum_credits = 0
      propagates) + `state_at_step_preserves_wf` +
      `stride_inv_via_clean_genesis` to reach the bound at every
      `state_at_step order n st_clean`.

  Bound shape: `|c_d| ≤ D · s_d + S0` (loose form).  Under
  `max_stake_third_bound` (s_d ≤ S0/3) this is ≤ ((D+3)/3) · S0.
  Tight form `(D − 2) · s_d + S0` (corresponding to ((D+1)/3) · S0
  under max_stake_third, matching the Option B dead chain constant
  2·S0 at D = 5) is a follow-up refinement requiring NoDup-based
  extraction of d_w from the sum to replace the wasted `|Y_{w,w}|`
  slack 2·S0·s_w by the actual value 0 — ~40-60 LoC.

  Per `Print Assumptions credit_bound_via_stride{,_state}`, both
  report "Closed under the global context"; the residual
  `stride_inv_winner_loser_residual` Section Hypothesis appears as a
  universal precondition in the discharged type (per
  `[[feedback-print-assumptions-section-pitfall]]`).  Hypothesis
  surface unchanged; zero `Admitted`, zero `admit`.

  Session 2026-05-23 (cont. 17 — P1_proportionality_via_stride landed).
  One Theorem + four helpers landed in `theories/StrideInv.v`
  (+~150 LoC):

    - `valid_entry_invariants` (Qed, axiom-free helper): bundles
      `wf_state + max_stake_third_bound + sum_credits = 0 +
      stride_inv` from any `is_valid_cycle_entry order st`.  Proof by
      induction on the inductive predicate; clean_genesis discharges
      all four via existing accessors + `sum_credits_all_zero` +
      `stride_inv_clean_genesis`; reach_step chains via the four
      `tick_preserves_*` lemmas.
    - `state_at_step_preserves_is_valid_cycle_entry` (Qed): closure
      under `n` ticks.
    - `state_at_step_preserves_lookup_stake`,
      `state_at_step_preserves_length` (Qed, axiom-free): bookkeeping
      helpers for the Nemkovych-style P1 derivation.
    - `credit_bound_via_stride_lookup` (Qed, axiom-free): lookup-form
      of `credit_bound_via_stride_state` (replaces d_credit/d_stake
      with lookup_credit/lookup_stake, composing cleanly across
      `state_at_step`).
    - `P1_proportionality_via_stride` (Qed, "Closed under the global
      context"):
        forall st_entry, is_valid_cycle_entry order st_entry ->
        forall i, In i (map d_id st_entry) ->
        |count_selected (selected_of R order st_entry) i · S0
          − R · lookup_stake st_entry i|
        ≤ 2 · (length st_entry · lookup_stake st_entry i + S0)
      where S0 = total_stake st_entry.  Mirrors the dead
      `P1_proportionality_via_phi_a` shape, replacing the K = 4·S0
      constant with the per-delegate `2 · (D · s_i + S0)` derived
      from the stride credit bound.  Under `max_stake_third_bound`
      this is ≤ ((2D+6)/3) · S0, matching 4·S0 at D = 3.

  Proof template: Nemkovych structural relation rewrites
  `count · S0` to `c_entry_i + R·s_i − c_R_i`.  Applying
  `credit_bound_via_stride_lookup` at both `st_entry` and
  `state_at_step order R st_entry` gives `|c_*| ≤ D·s_i + S0` at
  each; sum yields the bilateral bound; `nia` closes.

  Per `Print Assumptions P1_proportionality_via_stride`, reports
  "Closed under the global context".  Hypothesis surface unchanged
  (still `stride_inv_winner_loser_residual` as the single residual);
  zero `Admitted`, zero `admit`.

  Session 2026-05-23 (cont. 18 — tight credit bound landed).  Three
  filter helpers + upgraded bound throughout the stride chain
  (+~115 LoC):

    - `sum_cross_w_filter_d_w` (Qed, axiom-free): the [d_w]-anchored
      cross-sum is unchanged by removing the unique element with
      `d_id = d_id d_w` from the list (under NoDup ids + In d_w l).
      The eliminated element contributes `c_w · s_w − c_w · s_w = 0`.
    - `length_filter_d_w_eq` / `total_stake_filter_d_w_eq` (Qed,
      axiom-free): arithmetic of the filter — length drops by 1,
      total_stake drops by `d_stake d_w`.
    - Upgraded `credit_bound_via_stride_state` from loose
      `D · s_d + S0` to tight `(D − 2) · s_d + S0`.  Derivation:
      identity at filt + bound at filt (length D−1, stake S0−s_w)
      ⟹ `S0 · ((D−1)·s_w + (S0 − s_w)) = S0 · ((D−2)·s_w + S0)`.
      The d=w term's stride-INV bound `S0 · 2·s_w` (slack) is
      replaced by the actual 0 contribution.
    - Upgraded `credit_bound_via_stride`,
      `credit_bound_via_stride_lookup` accordingly.
    - Upgraded `P1_proportionality_via_stride` to use the tight
      bound: K_RHS = `2 · ((D−2) · s_i + S0)`.  Under
      `max_stake_third` this is ≤ `((2D+2)/3) · S0`; matches the
      dead Option B chain's `4·S0` constant exactly at D = 5.

  Per `Print Assumptions` on all four upgraded lemmas: "Closed under
  the global context".  Hypothesis surface unchanged
  (`stride_inv_winner_loser_residual` only).  Zero `Admitted`, zero
  `admit`.

  Session 2026-05-23 (cont. 19 — F-05 residual REFUTED in unrestricted
  form; Shape A reformulation landed).  Investigation of the
  unrestricted `stride_inv_winner_loser_residual` produced a decisive
  refutation on premise-satisfying states, followed by a minimally-
  invasive reachability reformulation.

  Refutation evidence (`/tmp/residual_lp.py`,
  `/tmp/residual_lp_strict.py`, `/tmp/lp_multbound.py`):
    - LP relaxation across stake distributions: under `wf_state +
      max_stake_third + sum_credits = 0 + stride_inv + tick succeeds +
      argmax(c+s ties-by-id)`, the LP optimum
      `max (c_j s_w − c_w s_j)` exceeds the target `S0 · s_w` for
      D ≥ 6 (non-strict third) / D ≥ 7 (strict third).
    - Strict `3·s < S0` does NOT rescue the property (D = 7 worst gap
      +5.25; D = 12 worst gap +189).
    - `stake_multiplicity_bound` (the codebase's strictly-stronger
      structural premise, `3·mult(s)·s ≤ S0`) does NOT rescue it
      either — distinct-stake LP CEs persist at D ≥ 7 (e.g. stakes
      `(6,5,4,3,1,1,1)` at S0 = 21, all multiplicities 1).
    - **Minimum integer counterexample** (verified by
      `/tmp/strict_ce_verify.py`):
        D = 7, S0 = 21, stakes [6;6;5;1;1;1;1],
        credits [20;4;0;25;-17;-17;-15],
      all premises satisfied (strict max_third, all stride_inv pairs
      OK, tick succeeds with `w = id 0` after tie-break with id 3 on
      `c+s = 26`); residual demands `-126 ≤ -130`, FALSE by 4.
    - The same state's post-tick `stride_inv` is broken on pair (0,3):
      `|c_0 s_3 − c_3 s_0| = 151 > 147 = S0(s_0+s_3)`, confirming
      `tick_preserves_stride_inv` is itself FALSE on arbitrary
      premise-satisfying states (not a residual-only artefact).
    - Algebraic root cause (per the stuck point of the axiom-free
      attempt): closure reduces to
        `(s_w − s_j) · (c_w + s_w) ≤ S0 · s_w`,
      and the available chain via `credit_bound_via_stride_state`
      provides only `c_w + s_w ≤ (D−1)·s_w + S0`, too loose by a
      factor of D when s_j is small.

  Shape A reformulation (landed in `theories/StrideInv.v`):
    - `stride_inv_winner_loser_residual` Section Hypothesis carries
      an additional premise `is_valid_cycle_entry order st`.  The
      empirical screen (~65.83 M tick checks on reachable states,
      0 violations — `experiments/a2_sweep/stride_inv_screen.ml`)
      directly justifies the strengthened assertion; axiom-free
      closure remains research-grade and is structurally equivalent
      to F-02's win-count integrality content.
    - Cascade: `stride_inv_post_tick_winner_loser`,
      `tick_preserves_stride_inv`, `stride_inv_at_state_at_step`
      all threaded with `is_valid_cycle_entry order st`.
    - Entry-point upgrade: `stride_inv_via_clean_genesis` and
      `credit_bound_via_stride` now require
      `stake_multiplicity_bound st_clean` (was
      `max_stake_third_bound`), so the `clean_genesis` constructor
      of `is_valid_cycle_entry` can be invoked.
      `stake_multiplicity_bound_implies_max_stake_third_bound`
      threads the third-bound downstream unchanged.
    - `valid_entry_invariants` passes the inductive-step `Hvalid` to
      `tick_preserves_stride_inv` (no structural change).
    - `P1_proportionality_via_stride` API unchanged (it already used
      `is_valid_cycle_entry`).

  Diagnostic artefact: previously kept at
  `theories/StrideInvResidualAttempt.v` (walked the proof of the
  UNRESTRICTED form to the stuck point and `Show.`-ed the residual
  obligation).  Retired 2026-05-23 cont. 26 once the
  `is_valid_cycle_entry` reformulation made the reachability premise
  the canonical record.  The stuck-point algebraic shape is
  preserved in the comments above (`(s_w − s_j) · (c_w + s_w) ≤ S0
  · s_w`).

  Per `Print Assumptions` on `stride_inv_post_tick_winner_loser`,
  `tick_preserves_stride_inv`, `stride_inv_at_state_at_step`,
  `stride_inv_via_clean_genesis`, `credit_bound_via_stride`,
  `credit_bound_via_stride_state`, `credit_bound_via_stride_lookup`,
  `P1_proportionality_via_stride`, `valid_entry_invariants`: all nine
  report "Closed under the global context" (the residual Hypothesis
  is Section-discharged into each type signature, per
  `[[feedback-print-assumptions-section-pitfall]]`).
  Zero `Admitted` / zero `admit` in `theories/StrideInv.v`.

  Project-wide research-grade Hypothesis surface:
  **3 valid** (`alpha_alpha_caseA_combinatorial_narrow` F-02,
  `no_consecutive_repeats` F-03, `stride_inv_winner_loser_residual`
  F-05 — NOW REACHABILITY-KEYED) + **2 refuted-and-recorded**
  (`stake_weighted_P1` R-01, `sigma_csq_sublevel_set` R-02) + **1
  refuted prior shape** (the unrestricted form of
  `stride_inv_winner_loser_residual`, recorded here and in the
  diagnostic file as R-03 if tracked separately).

  RESIDUAL OPEN WORK on F-05 path 1:
    - closing `stride_inv_winner_loser_residual` axiom-free under
      the new `is_valid_cycle_entry order st` premise (open research;
      empirical screen validates; structurally equivalent to F-02's
      win-count integrality; bracket-integrality direction is the
      natural angle — use `is_valid_cycle_entry_unfold` +
      `bracket_inv` to expose `c_d ∈ {(n·s_d) mod S0, (n·s_d) mod S0
      − S0}` and derive the cross-product bound from that).

  Session 2026-05-24 (cont. 33 — DeltaInv Phase 1 + Phase 2 landed).
  `theories/DeltaInv.v` extended (~600 LoC working-tree, axiomfree)
  with the deficit-based reformulation of the bracket invariant:

      delta_d(n) := k_d(n) - floor(n · s_d / S0)
              c_d = r_d - delta_d · S0
       bracket_inv ⟺ delta_d ∈ {0, 1}.

  Phase 1 (already landed pre-session):
    - definitions `floor_ideal`, `r_residue`, `delta_d`;
    - `stake_div_mod_decomp`, `r_residue_bound`,
      `delta_d_clean_genesis`, `lookup_credit_via_delta`.

  Phase 2 (new this session):
    - **§ 2.A** head-reduction + snoc form for the [winners_at]
      Fixpoint:  `winners_at_S_unfold`, `state_at_step_S_unfold`,
      `winners_at_succ_app`, `length_winners_at`,
      `winners_at_in_d_ids`.
    - **§ 2.B** generic `sum_over st f` toolkit indexed by `d_id d`:
      `fold_left_add_ext`, `sum_over_seed_split`, `sum_over_add`,
      `sum_over_sub`, `sum_over_const`, `sum_over_mul`,
      `sum_over_mul_right`, `sum_over_ext_in`, `sum_over_le`,
      `sum_over_lt_strict`.
    - **§ 2.C/D** conservation of winners:
      `sum_lookup_stake_eq_total`, `sum_win_count_eq_n` (Σ_d k_d = n).
    - **§ 2.E** sum-level decomposition:
      `sum_stake_div_mod_decomp` (n·S0 = (Σ floor)·S0 + Σ r).
    - **§ 2.F** bracket on Σ Δ:
      `sum_r_residue_bound` (0 ≤ Σ r < D·S0),
      `sum_delta_d_bound` (Σ Δ ∈ [0, D-1]).
    - **§ 2.G** per-tick recurrence:
      `floor_jump`, `floor_jump_bound`, `floor_jump_eq_one_when_cross`,
      `win_count_succ`, `delta_d_succ_recurrence`.
    - **§ 2.H** argmax+conservation closure:
      `sum_credits_clean`, `sum_credits_state_at_step_clean`,
      `d_stake_of_winner_via_st_entry`.
    - **§ 2.I — main result**:
      ```
      delta_d_upper_bound : forall order n st_entry,
        wf_state st_entry ->
        (forall d', In d' st_entry -> d_credit d' = 0) ->
        forall d, In d st_entry ->
        delta_d order n st_entry (d_id d) <= 1.
      ```
      **AXIOMFREE** (no Section Hypothesis residual in the post-
      discharge type — no `order_total` / `order_antisym` /
      `order_irrefl` / `order_trans` appear; the proof relies only on
      conservation + `winner_credit_plus_stake_pos` from PhiABound).
      Induction on `n`.  Step at `Δ_w(k) = 1` chained via
      `winner_credit_plus_stake_pos` → `c_w_post ≥ 1` →
      `r_w + s_w ≥ S0 + 1` → `floor_jump = 1` → `Δ_w(k+1) = 1`.
    - Phase 2.6 corollary:
      ```
      credit_lower_bound : forall order n st_entry,
        wf_state st_entry ->
        (forall d', In d' st_entry -> d_credit d' = 0) ->
        forall d, In d st_entry ->
        lookup_credit (state_at_step order n st_entry) (d_id d)
          >= - total_stake st_entry.
      ```
      **AXIOMFREE**, closes one half of `credit_bound` via the Phase 1
      identity `c_d = r_d − Δ_d · S0`.

  Verification: full clean rebuild green (`make -f Makefile.coq`
  4 files compile); `Print Assumptions` reports "Closed under the
  global context" for all 20 new lemmas; `Check` on the headline
  Phase 2 theorems confirms no Section Hypothesis remains in the
  post-discharge signatures (only `wf_state` + clean-genesis
  premise carry through, plus `order` as a regular parameter).

  Hypothesis surface unchanged: still **3 valid** Section
  Hypotheses (F-02 narrow, F-03, F-05 reachability-keyed).  Phase 2
  does NOT retire any of these — it lays the algebraic ground for
  the future Phase 3 (2-tick self-correction at Δ = -1) and Phase 4
  (D = 3 axiomfree closure + Section Hypothesis for D ≥ 4 +
  credit_bound rewire + F-02 narrow retirement).  Per the file
  header of `theories/DeltaInv.v`, **the SOLE research-grade
  residual** of the DeltaInv chain is the symmetric lower bound
  `delta_d ≥ -1` (case-T absence), a strictly cleaner Hypothesis
  than F-02 narrow (1 reachability precondition + 2-witness
  quantification vs F-02's 7 wire-up preconditions + 3-witness).

  RESIDUAL OPEN WORK on DeltaInv:
    - Phase 3 (2-tick self-correction at Δ = -1) — pure algebraic
      preparation for the case-T retirement.
    - Phase 4 — D = 3 axiomfree closure via Σ Δ ∈ [0, 2] counting
      (Δ values constrained enough at D = 3 to force ≥ -1); Section
      Hypothesis `at_most_one_delta_minus_one_reachable` for D ≥ 4;
      rewire `credit_bound` through `credit_lower_bound` (already
      landed) + symmetric upper-bound corollary; retire F-02 narrow
      and the Sub-Lemma 1-8 network in `SwrrSpec.v`.

  Session 2026-05-24 (cont. 34-38 — DeltaInv Phase 3-7 axiomfree).
  Five further commits in `theories/DeltaInv.v` advance the chain to
  Phase 7 (final API surface), all axiomfree:

    - `d9253100b9` Phase 3 — case-T vocabulary + algebraic engine
      for the D ≤ 3 closure (preparation, ~250 LoC).
    - `6d1201eea2` Phase 4 — `Δ_d ≥ -1` axiomfree at D ≤ 3.  Closes
      the symmetric lower bound via Σ Δ ∈ [0, D-1] counting +
      indicator-pair fixed-point argument; D ≤ 3 closure exhaustive.
    - `1417013c7a` Phase 5 — conditional D ≥ 4 closure under
      `at_most_one_case_T_globally`.  Introduces the Section
      Hypothesis as the uniform-D bridge for the symmetric lower
      bound; closure axiomfree under that single precondition.
    - `9bbfcf9889` Phase 6 — bridge to SwrrSpec.v's `c_bracket` /
      `bracket_inv` shapes (no SwrrSpec.v changes).  Wraps Phase 5's
      delta-form bound in SwrrSpec.v's existing predicate shape so
      downstream consumers see no API change.
    - `e1fa504eac` Phase 7 — final API: `bracket_inv_delta_globally`
      predicate definition + composition into `credit_bound_inv_at_
      state_at_step_under_pred`.  This is the uniform-D research-
      grade Hypothesis surface that supersedes F-02 narrow at the
      external API level.  Theorem `Print Assumptions` reports
      "Closed under the global context" — the predicate is
      Section-discharged into the theorem's type signature.

  Hypothesis surface change across cont. 34-38: no global axioms
  added.  Phase 5 introduces one Section Hypothesis
  (`at_most_one_case_T_globally`) consumed only by Phase 5's
  internal D ≥ 4 closure, not externalised.  Phase 7's
  `bracket_inv_delta_globally` is a Definition, not a Hypothesis;
  it becomes a research-grade premise of the Phase 7 theorem's type
  (per `[[feedback-print-assumptions-section-pitfall]]`).

  Net cont. 34-38 effect: `credit_bound_inv` is now derivable at
  every reachable state under a single uniform-D Prop precondition
  (`bracket_inv_delta_globally st_entry`), strictly cleaner than
  F-02 narrow's 5-precondition wire-up.  The stage is set for the
  cont. 41 rewire and retirement.

  Session 2026-05-24 (cont. 41 — Phase 8 closure + bridge + F-02
  cluster retirement).  Three commits land the closure and the
  cleanup:

    - `174dcd2d66` Phase 8 — D ≤ 3 axiomfree closure of `Δ ≥ 0`
      under `no_zero_stakes_at` (+469 LoC, §8.1-8.8).  Combined
      with Phase 2.5's `Δ ≤ 1` (axiomfree, all D), gives
      `Δ ∈ {0, 1}` at D ≤ 3 under `no_zero_stakes_at`.
      Architecture: sum_credits-invariant + indicator-pair lower
      bound (replaces the count_T_bound approach from earlier
      attempts).  All §8.1-8.8 lemmas report "Closed under the
      global context"; zero `Admitted`, zero `admit`.

    - `b228500b5b` Phase 8 bridge — strict upper `c_d < S0` +
      partial bilateral `c_d ∈ [−S0, S0)` at D ≤ 3 under
      `no_zero_stakes_at` (+70 LoC, §8.9/§8.10).  Combines Phase 1
      identity `c_d = r_d − Δ_d · S0` with Phase 8's `Δ ≥ 0` to
      derive strict upper; non-strict lower remains because the
      third clause of `bracket_inv_delta_at` (`Δ = 1 ⟹ r > 0`)
      has algebraic counterexamples at D ≥ 3 (per-tick local
      form) and is not closable from `wf_state + bracket +
      sum_credits = 0` alone.  Empirical sweep
      `experiments/a2_sweep/credit_neg_s0_screen.ml` (working tree,
      non-committed): **0 CEs across 11.6 M scenarios** at
      D ∈ {2, 3, 4}, S0 ∈ [3, 200] (D = 4: [3, 80]), 4 tiebreaks,
      4·S0 ticks — confirms `Δ = 1 ⟹ r > 0` holds reachably at
      D ≤ 4.  The Phase 8 commentary "algebraic CEs at D ≥ 3"
      refers to the local single-tick form, not the reachable
      form (cf. [[feedback-invariant-reachability-vs-local]]).

    - `4f4318c6d6` F-02 cluster retirement — replaces the OLD
      proven `Theorem credit_bound` (via `strong_inv` + Section
      `Hypothesis alpha_alpha_caseA_combinatorial_narrow`) with a
      uniform-D Section Hypothesis:
      ```
      Hypothesis credit_bound :
        forall st_entry st,
        is_valid_cycle_entry st_entry ->
        reachable_in_cycle st_entry st ->
        credit_bound_inv st.
      ```
      The retirement removes from `SwrrSpec.v`: the narrow
      Hypothesis itself, the wrapping Lemma
      `alpha_alpha_caseA_combinatorial`, W1-W8 wirings, Path-α/β/γ
      analyses, stage backward steps, `strong_inv` machinery,
      `at_most_one_A2_preservation`, the n = 2 case (c) closure,
      the combinatorial-fact helpers 2 and 3,
      `tick_preserves_credit_bound_for_valid`, and the OLD
      `credit_bound` Theorem proof.  Net: **SwrrSpec.v 6515 →
      1852 LoC, −4663 / −71.6%** (+33 / −1991 in the commit
      diff).  Discharge route for the new Hypothesis: compose
      `DeltaInv.credit_bound_inv_at_state_at_step_under_pred`
      with the per-step bridge from `is_valid_cycle_entry` to
      `bracket_inv_delta_globally` (Phase 7).  Hypothesis surface
      post-cleanup: **7 Section Hypotheses, all uniform-D** —
      `R_pos`, 4 × `order_*` (tie-break total order), `credit_bound`
      (this entry, F-02), `no_consecutive_repeats` (F-03).

  Per `Print Assumptions credit_bound` (Section-discharged into
  consumers' type signatures per
  `[[feedback-print-assumptions-section-pitfall]]`): "Closed under
  the global context".  All eleven main theorems
  (`P2_determinism`, `P4_conservation`, `P1_proportionality`,
  `P3_dispersion`, `phi_a_bound`, `credit_bound_via_phi_a`,
  `P1_proportionality_via_phi_a`, `credit_bound_via_stride`,
  `P1_proportionality_via_stride`, `stride_inv_via_clean_genesis`,
  `credit_bound_inv_at_state_at_step_under_pred`) report "Closed
  under the global context".  Zero `Admitted`, zero `admit`.

  Session 2026-05-24 (cont. 42 — doc-sync post-cleanup).  Five
  documentation items resync the project state with the cont. 41
  cleanup; no Rocq changes.

    - `findings/DIVERGENCE_FINDINGS.md` §F-02 rewritten around the
      uniform-D `credit_bound` Section Hypothesis: new Hypothesis
      shape, empirical validation (11.6 M sweep + 358K
      reachable-from-genesis runs + mainnet sweep), DeltaInv
      Phase 7 / Phase 8 bridge as the discharge route, and a
      History subsection summarizing the retired narrow form +
      attempted closure angles.  §F-03 / §F-04 / §R-02 cross-
      references updated to mark the narrow as superseded.
      Status summary table refreshed (3 open Hypotheses, named).
    - `SWRRSpec.tex` `conj:alpha-alpha-caseA` replaced by Remark
      `rem:credit-bound-reachable` retaining the algebraic
      ($\alpha, \alpha$) case-A witness display as a motivating
      instance of `credit_bound`'s unprovedness from algebraic
      preconditions alone.  PDF re-rendered (7 pages).
    - 7 stale comments referencing the retired
      `alpha_alpha_caseA_combinatorial_narrow` refreshed in
      `theories/SwrrSpec.v` (lines 45-62, 308-317, 1638, 1787),
      `theories/PhiABound.v` (lines 595, 1045), and
      `theories/StrideInv.v` (lines 84, 1158).
    - `METHODOLOGY.md` line 165 forward-ref to non-existent
      `policy/policy_overrides.md` reframed as "would be created
      if needed"; CMBT chain item 3 updated to list the new
      `credit_bound` Section Hypothesis + the additional
      `stride_inv_winner_loser_residual` Hypothesis.
    - This STATUS.md entry (cont. 41 + cont. 42 + the §Open
      follow-ups refresh below).

  Net effect on Hypothesis surface: unchanged from cont. 41 (7
  Section Hypotheses, all uniform-D).  Zero `Admitted`, zero
  `admit`.

  Session 2026-05-24 (cont. 43 partie A — DeltaInv Phase 9 split +
  D = 2 axiomfree closure of clause 3).  Commit `0ea46aef79`,
  DeltaInv.v 2717 → 3002 LoC (+285).

    - § 9.1 — Phase 7's monolithic [bracket_inv_delta_globally]
      predicate split into two cleaner [Prop] premises mapping
      onto the actual structural-reachability content:
      [at_most_zero_case_T_globally] (closes Δ ≥ 0 side / clause 2
      lower) + [at_most_zero_boundary_globally] (closes Δ = 1 ∧ r = 0
      boundary / clause 3 strict lower).  Both stated as regular [Prop]
      premises (not Section Hypotheses), so callers compose freely
      and discharge axiomfree at small D without re-opening the
      Section.
    - § 9.2 — Joint theorem [bracket_inv_delta_globally_under_two_
      preds] composes both Props with Phase 2.5's axiomfree Δ ≤ 1
      to deliver [bracket_inv_delta_globally] uniform-D.  Direct
      case analysis on Δ_d(n).
    - § 9.3 — [at_most_zero_case_T_globally_at_D3_no_zero] —
      Phase 8.8 lift discharging Prop 1 at D ≤ 3 under
      [no_zero_stakes_at] by unfolding the quantification on [n].
    - § 9.4 — helpers [state_at_step_tail_unfold] (tail-form unfold
      via induction on [n]) and [lookup_credit_succ] (per-tick credit
      recurrence at the [lookup_credit] level via
      [tick_state_correspondence]).
    - § 9.5 — [credit_strict_lower_at_D2] (strict c_d > −S0 by
      induction on [n] using winner_credit_plus_stake_pos) and
      corollary [at_most_zero_boundary_globally_at_D2] discharging
      Prop 2 at D ≤ 2 axiomfree — without [no_zero_stakes_at].

  All eight new lemmas/theorems "Closed under the global context".
  Hypothesis surface unchanged: 7 Section Hypotheses
  (R_pos + 4×order_* + credit_bound + no_consecutive_repeats).

  Session 2026-05-24 (cont. 43 partie B — Phase 9.6 generalisation +
  Phase 10 credit_bound discharge).  Three working-tree edits:
  DeltaInv.v 3002 → 3236 LoC (+234), SwrrSpec.v +27 LoC (comment
  block on the credit_bound Hypothesis).

    - **Item (4) finding** — re-examination of § 9.5
      [credit_strict_lower_at_D2] revealed that the [Hlen : length ≤ 2]
      hypothesis is introduced but NEVER USED in the proof body.  The
      inductive argument is genuinely D-uniform: loser branch closes
      via IH + [wf_state] s_d ≥ 0; winner branch closes via
      [winner_credit_plus_stake_pos] (axiomfree, all D) under
      [sum_credits = 0] (preserved from clean genesis via
      [sum_credits_state_at_step_clean]).  Both branches use no
      D-dependent infrastructure.
    - § 9.6 — uniform-D axiomfree closure of clause 3.  Three new
      lemmas all "Closed under the global context":
        * [credit_strict_lower] : strict c_d > −S0 at every reachable
          state, axiomfree, no D bound, no [no_zero_stakes_at].
          Proof identical to § 9.5 minus the unused [Hlen].
        * [at_most_zero_boundary_globally_axiomfree] : the boundary
          Prop discharged unconditionally via [credit_strict_lower] +
          [lookup_credit_via_delta] identity.
        * [at_most_zero_boundary_globally_at_D3_no_zero] : trivial
          weakening matching the original cont. 43-B header signature.
      Net: clause 3 of [bracket_inv_delta_at] (the third unclosed
      bracket clause from cont. 41) is now AXIOMFREE AT ALL D from
      clean genesis.  Reconciles with the 11.6 M empirical sweep
      and [[feedback-invariant-reachability-vs-local]] — the LOCAL
      single-tick form has CEs at D ≥ 3, the GLOBAL reachable form
      does not.
    - § 10 — closed-form external discharge of SwrrSpec.v's
      [Hypothesis credit_bound].  Two new lemmas:
        * § 10.1 [reachable_in_cycle_implies_state_at_step] :
          induction on the reachable derivation using § 9.4
          [state_at_step_tail_unfold].
        * § 10.2 [credit_bound_discharged] : closed-form Theorem
          with signature matching the SwrrSpec.v Hypothesis modulo
          two new explicit preconditions (clean genesis at st_entry
          + [at_most_zero_case_T_globally st_entry]).  The boundary
          Prop auto-discharged inside the proof via § 9.6.2.
          Both lemmas "Closed under the global context".
      Architectural note: the Hypothesis declared inside [Section
      SWRRSpec] could not be replaced in-place (import direction
      [SwrrSpec ← PhiABound ← DeltaInv] forbids SwrrSpec referencing
      DeltaInv content).  Phase 10 provides external discharge;
      callers of [P1_proportionality] instantiate the Section
      [Hypothesis credit_bound] with [credit_bound_discharged].
    - **SwrrSpec.v comment update** — block preceding the [Hypothesis
      credit_bound] declaration (lines 1618-1656) rewritten to point
      to [credit_bound_discharged] as the closed-form external
      discharge and document the Hypothesis's new "morally Theorem"
      status.  No change to the Hypothesis signature or to
      [P1_proportionality] / [P3_dispersion].

  Net effect on Hypothesis surface: structurally unchanged
  (7 Section Hypotheses still declared) but [credit_bound]'s
  research-grade content has shrunk to a single explicit Prop
  precondition ([at_most_zero_case_T_globally st_entry]), itself
  axiomfree at D ≤ 3 under [no_zero_stakes_at] via § 9.3.  At
  D ≤ 3 under [no_zero_stakes_at] + clean genesis, the composition
  [credit_bound_discharged] ∘ [at_most_zero_case_T_globally_at_D3_
  no_zero] delivers a FULLY AXIOMFREE [credit_bound_inv].  Zero
  `Admitted`, zero `admit`; full clean rebuild green in 4.5 s.

  Doc-sync (this session): DIVERGENCE_FINDINGS.md §F-02 +
  STATUS.md cont. 43 entries (this block) + FILES.md LoC refresh
  (DeltaInv.v 2717 → 3236, SwrrSpec.v 1859 → 1886).

  Session 2026-05-25 (cont. 44 — DeltaInv Phase 11 alternative
  Hypothesis surface).  One commit (`6ed8222cbd`), one file:
  DeltaInv.v 3236 → 3490 LoC (+254).

  Motivation.  Phase 10's `credit_bound_discharged` takes
  `at_most_zero_case_T_globally` as the sole research-grade Prop
  precondition — a predicate quantifying over BOTH `n` (every step
  in the cycle) AND every delegate.  Cont. 44 explores whether a
  strictly more local Hypothesis can deliver the same conclusion
  axiomfree, improving the audit surface without changing the
  closure cost.

  Pre-attempt analysis (this session, no code).  Re-derived the
  algebraic obstacle of Phase 8.6 from first principles + the full
  constraint cluster (A structural givens, B preconditions, C
  axiomfree state-level facts, D bad-case deductions).  Two new
  facts emerged for the record:
    - **D ≥ 3 is forced uniformly** by B4 `max_stake_third_bound`
      (composition of B1 `is_valid_cycle_entry` via
      `stake_multiplicity_bound_implies_max_stake_third_bound`)
      + A5 `Σ s = S0`.  So the effective regime for cont. 44 is
      D ≥ 4 (D = 3 already closed by Phase 8.6).
    - **m_1nc ≥ K ≥ 2** in the bad case at any D ≥ 4: combining
      strict C5 (c > −S0) with `Σ c_post = S0` + the pointwise
      lower bound `1 − S0` on c_post for delegates at Δ=1+no-cross
      under no_zero_stakes.  Not landed as a standalone Lemma
      (subsumed by Phase 11's contradiction route).

  Dual analysis of § 9.6.1 vs the target `c < S0`.  Identified the
  exact asymmetry: § 9.6.1 closes `c > −S0` strict uniformly via
  `winner_credit_plus_stake_pos` on the winner branch.  The dual
  `c < S0` strict would need `loser_credit_plus_stake_lt_S0`, which
  does not exist axiomfree: the credit-priority mechanism's argmax
  selection bounds the winner from below, but there is no
  corresponding argmin bound on losers.  This asymmetry is
  intrinsic to SWRR's dynamics, not a presentation artefact.

  Cycle-periodicity angle (F-05) ruled out.  Even as a Hypothesis,
  state_at_step S0 = st_entry constrains the orbit's CLOSURE but
  not its INTERIOR.  No axiomfree path from cycle-periodicity to
  inner-cycle Δ ≥ 0.  Trade-off would be Hypothesis-for-Hypothesis
  of equivalent research grade.

  Phase 11 landing (five Qed results, all "Closed under the global
  context"):
    - § 11.1 [at_most_one_above_threshold] — single-state predicate.
      "At most one delegate has c + s ≥ S0".  By pick_winner_max
      that unique delegate (if any) is the tick winner.
    - § 11.2 [at_most_one_above_threshold_globally] — over all
      [state_at_step n st_entry].  This is Phase 11's research-grade
      Hypothesis surface: single-state, single-tick-local,
      empirically testable per-state (not per-trajectory).
    - § 11.3 [delta_d_ge_0_succ_via_threshold] — per-step preservation
      lemma adapted from § 8.6's structure.  Replaces § 8.6's
      D ≤ 3 + no_zero_stakes algebraic contradiction (Σ lb ≤ Σ c_post
      forced to S0 with K ≥ 2) by a direct contradiction via
      § 11.1 applied to [state_at_step n st_entry].  Bridge from
      st_entry to state_at_step n uses
      [state_at_step_preserves_d_ids] + [lookup_credit_eq] +
      [lookup_credit_via_delta] + [lookup_stake_state_at_step].
    - § 11.4 [at_most_zero_case_T_globally_via_threshold] — main
      implication.  Axiomfree, **uniform in D**, **without
      no_zero_stakes_at**.  Induction on n + base case via
      [delta_d_clean_genesis] + step case via § 11.3.
    - § 11.5 [credit_bound_discharged_via_threshold] — Phase 10
      variant consuming the new Hypothesis directly.  Pure
      composition of § 11.4 with Phase 10.2.

  Post-Section type confirms (`Check
  at_most_zero_case_T_globally_via_threshold`):
    forall order st_entry,
      wf_state st_entry ->
      (forall d, In d st_entry -> d_credit d = 0) ->
      at_most_one_above_threshold_globally order st_entry ->
      at_most_zero_case_T_globally order st_entry.

  No Section Hypothesis baked into the post-Section type beyond the
  new explicit `at_most_one_above_threshold_globally` Prop premise.
  Per [[feedback-print-assumptions-section-pitfall]]: `Print
  Assumptions` says "Closed under the global context" for all three
  new Qed results.

  Audit gain.  The new Hypothesis is:
    - quantified over a SINGLE n-step state (not over all n);
    - empirically testable PER-STATE (not per-trajectory);
    - directly readable as "at most one delegate breaches the
      single-tick credit ceiling at any reachable moment" — a
      semantic concept the credit-priority mechanism enforces
      by design.

  Phase 10 unchanged.  The two Hypothesis surfaces cohabit: callers
  may instantiate `credit_bound_discharged` with either
  `at_most_zero_case_T_globally` (Phase 9 trajectory-quantified
  surface) or `at_most_one_above_threshold_globally` (Phase 11
  single-state surface).

  No empirical sweep landed for `at_most_one_above_threshold`
  per-state validation (deferred — straightforward to script if
  needed).  Working-tree screens `at_most_one_stage1_screen.ml` +
  `credit_neg_s0_screen.ml` remain working-tree per SWRR no-push
  directive.  Per [[feedback-d-stratification-non-converging]]:
  no D-stratification.  Zero `Admitted`, zero `admit`.

  Phase 12 — reverse direction + iff equivalence (same session).
  DeltaInv.v 3490 → 3689 LoC (+199).  Three angles (stride_inv
  composition, backward induction, sharper algebraic lb) for
  axiomfree closure of `at_most_one_above_threshold_globally`
  ruled out analytically — all bute on the same structural-
  reachability content as `at_most_zero_case_T_globally` (CE at
  D=4 S0=10 stakes (3,3,3,1) credits (8,8,−9,−7) verifies the
  local Lemma is false; not reachable from clean genesis but
  algebraically consistent under wf + Σc=0 + B4 strict + C5
  strict + stride_inv).  The right move was the REVERSE direction:

    - § 12.1 [at_most_zero_case_T_globally_implies_at_most_one] —
              axiomfree, uniform in D, no [no_zero_stakes_at], no
              [max_stake_third_bound] needed (the algebraic step
              [Δ = 1 → r + s ≥ 2·S0] impossible already from
              [r < S0] + [s ≤ S0]).  Proof: bridge state_at_step
              to st_entry via [state_at_step_preserves_d_ids]; force
              [Δ = 0] for both above-threshold delegates via
              [at_most_zero] + [delta_d_upper_bound] + [r_residue_
              bound] + [d_stake_le_total]; one of them is a
              non-winner; [delta_d_succ_recurrence] +
              [floor_jump_one_iff] give [delta_d (S n) = −1];
              contradicts [at_most_zero] at step (S n).
    - § 12.2 [at_most_one_above_threshold_globally_iff_at_most_
              zero_case_T] — iff combining Phase 11.4 + § 12.1.

  Both report "Closed under the global context"; post-Section type
  shows no Section Hypothesis baked in.

  Audit interpretation.  Cont. 44 introduced Phase 11 as an
  alternative Hypothesis surface for credit_bound_discharged.
  Phase 12 confirms that the choice is **purely a presentation
  choice**: the two surfaces (`at_most_zero_case_T_globally` and
  `at_most_one_above_threshold_globally`) have strictly identical
  formal strength under clean genesis + wf.  Future axiomfree
  closure of either one axiomfree-discharges the other for free.
  Phase 11's audit advantage (single-state, per-state-testable)
  is therefore "free" — no formal cost.

  Doc-sync (this session, post-Phase 12): FILES.md (header date,
  DeltaInv.v row 3490 → 3689, total LoC 8069 → 8268) + STATUS.md
  cont. 44 entry (this block + Phase 12 sub-section).

  PhiABound cleanup (same session).  Removed dead Σc² Option B chain
  per cont. 41 deferred-cleanup note: refuted Section `Hypothesis
  sigma_csq_sublevel_set` (R-02 — 3561 violations of Δ(Σc²) ≤ 0 in
  per-tick conditional sweep, see findings/DIVERGENCE_FINDINGS.md
  §R-02) + 12 gated theorems (sum_csquared_credit_increment,
  sum_csquared_deduct_winner, sum_csquared_post_tick_decomp,
  two_sum_cross_cs_le, neg_two_sum_cross_cs_le,
  tick_sum_csquared_jump_bound, is_valid_cycle_entry_sum_credits_zero,
  sum_csquared_valid_entry_bound, sum_csquared_reachable_bound,
  phi_a_bound, credit_bound_via_phi_a, P1_proportionality_via_phi_a)
  + B = sum_cross_cs infrastructure (sum_cross_cs_*, sum_sq_stakes_*,
  tick_sum_cross_cs_delta, sum_cross_cs_state_at_step_general,
  sum_cross_cs_nemkovych).  PhiABound.v 1467 → 697 LoC (−770).

  Salvaged for downstream consumers: `winner_credit_plus_stake_pos`,
  `lookup_credit_state_at_step_clean`, `lookup_stake_state_at_step`,
  `d_stake_le_total`, `wf_state_stakes_nonneg`, `stake_weighted_wins`
  Fixpoint, `stake_weighted_wins_via_lookup`, `win_count` Definition +
  helpers, plus the Σc² primitive defs as building blocks.

  Post-cleanup verification.  `make -f Makefile.coq` clean rebuild.
  `Print Assumptions` on key downstream theorems (credit_bound_
  discharged, credit_bound_discharged_via_threshold,
  at_most_one_above_threshold_globally_iff_at_most_zero_case_T,
  credit_strict_lower, winner_credit_plus_stake_pos, lookup_credit_
  state_at_step_clean, lookup_stake_state_at_step) all report
  "Closed under the global context".  Hypothesis surface: 7 Section
  Hypotheses (R_pos + 4×order_*, credit_bound F-02, no_consecutive_
  repeats F-03) + `stride_inv_winner_loser_residual` on StrideInv
  parallel chain.  The R-02 refuted Hypothesis is now gone.

  Project-wide LoC: 8268 → 7498 (−770).  Net cont. 44 LoC change
  (cleanup + Phase 11 + Phase 12 + doc-sync): +254 - 770 + 199 = −317
  (net reduction with axiomfree gain).

  StrideInv cleanup (same session).  Removed `theories/StrideInv.v`
  entirely (1166 LoC) along with its `_CoqProject` entry.  Rationale:
  StrideInv.v provided an alternative chain to `credit_bound_inv` via
  Waldspurger stride scheduling (F-05 path 1), gated on Section
  `Hypothesis stride_inv_credit_bound` — but that Hypothesis is
  LOGICALLY EQUIVALENT to F-02 `credit_bound` (per StrideInv.v:82-88
  comment), so the chain adds no new research-grade content beyond
  F-02.  Its conclusion `|c_d| ≤ (D−2)·s_d + S0` is non-strict —
  strictly weaker than DeltaInv Phase 10's `|c_d| < S0` strict.  Net:
  redundant alternative path, removed for clarity.

  Cleanup details:
    - Deleted `theories/StrideInv.v` (1166 LoC).
    - Removed `theories/StrideInv.v` entry from `_CoqProject`.
    - Updated 2 informational references in `theories/SwrrSpec.v`
      (line 1586 winner_credit_plus_stake_pos doc-comment) and
      `theories/DeltaInv.v` (line 72 Section variables doc-comment).

  Hypothesis surface AFTER StrideInv removal: 6 Section Hypotheses
  total (R_pos + 4×order_*, credit_bound F-02, no_consecutive_repeats
  F-03).  F-05 path 1 `stride_inv_credit_bound` is gone from Rocq;
  the F-05 cycle-periodicity observation remains documented in
  `findings/DIVERGENCE_FINDINGS.md` §F-05 as an open structural
  observation (no Rocq materialization).

  Project-wide LoC: 7498 → 6332 (−1166 from StrideInv removal).
  Total cont. 44 LoC delta: +254 + 199 − 770 − 1166 = −1483
  (huge net reduction, with axiomfree gain via Phase 11 + Phase 12).

  PhiABound → SwrrInfra rename + content cleanup (same session).
  After the Σc² Option B chain removal + StrideInv retirement, ~80%
  of PhiABound.v became orphan (max_c / min_c / phi_a + 8 fold
  helpers + 2 member lemmas + 2 const lemmas; sum_credits_pos_when_
  all_pos + sum_credits_neg_when_all_neg + min/max_c_le/ge_zero_when_
  sum_zero; c_squared + sum_csquared + 6 supporting lemmas;
  sum_sq_stakes + sum_cross_cs + helpers + wf_state_stakes_nonneg;
  stake_weighted_wins Fixpoint + fold_right_lookup_stake_ext +
  stake_weighted_wins_via_lookup).  All removed; file renamed
  PhiABound.v → SwrrInfra.v (697 → 265 LoC, −432 additional).

  Post-rename surviving content (axiomfree primitives required by
  DeltaInv): total_stake_nonneg, d_stake_le_total_of_forall,
  d_stake_le_total; not_forall_implies_exists_neg, sum_credits_nonpos_
  when_all_nonpos, sum_credits_pos_implies_exists_pos; winner_credit_
  plus_stake_pos; win_count + win_count_nonneg; lookup_stake_state_at_
  step; lookup_credit_state_at_step_clean.  File header rewritten;
  Section name PhiABound → SwrrInfra; DeltaInv.v Require Import +
  6 comment references updated; _CoqProject updated.

  Build verification: rocq makefile -f _CoqProject -o Makefile.coq
  + make -f Makefile.coq clean.  All 4 remaining theories compile.

  Final SWRR Rocq LoC: 6332 → 5900 (−432).  Total cont. 44 delta:
  +254 + 199 − 770 − 1166 − 432 = −1915 net (with axiomfree gain
  via Phase 11 + Phase 12 iff).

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

- Phase 6 — all five main theorems (`credit_bound`, `P1_proportionality`,
  `P2_determinism`, `P3_dispersion`, `P4_conservation`) now closed
  under the global context (`Print Assumptions` returns "Closed under
  the global context" for each).  `P2`, `P4`, and the supporting
  infrastructure are unconditional Qed; `credit_bound`, `P1`, and `P3`
  carry the residual reachability claims as explicit Section
  Hypothesis preconditions (`alpha_alpha_caseA_combinatorial` and
  `no_consecutive_repeats`; see §F-02 and §F-03 in
  `findings/DIVERGENCE_FINDINGS.md`).

- Phase 6 — Nemkovych structural relation
  `c_i(n) = c_entry_i + n·s_i − k_i(n)·S` discharged 2026-05-18
  ([nemkovych_structural_relation], Qed, axiom-free).  10 supporting
  lookup-on-tick lemmas, all axiom-free.

- Phase 6 — `credit_bound` (Lemma 3.1) reformulation
  ([is_valid_cycle_entry st_entry] hypothesis) and full bracket-invariant
  machinery landed 2026-05-18; ~500 LoC axiom-free.  See sub-section
  below for the current decomposed-axiom structure.

- Phase 6 — `credit_bound` decomposition (2026-05-20/21/22/23,
  **SUPERSEDED 2026-05-24 cont. 41** by the uniform-D `credit_bound`
  Section Hypothesis + DeltaInv discharge route; see the cont. 41
  session entry under §Current version above and the rewritten
  follow-up "Phase 6 — F-02 (`credit_bound`) closure under uniform-D
  Hypothesis surface" further down.  The block below is retained as
  a historical record of the W1/W2-narrowed approach and the four
  attempted proof angles, all retired with the narrow Hypothesis
  itself).
  `Print Assumptions credit_bound` returns **"Closed under the global
  context"** — `credit_bound` is formally axiom-free.  The residual
  reachability claim is an explicit Section `Hypothesis`, narrowed by
  W1 wire-up (2026-05-23):

    - `alpha_alpha_caseA_combinatorial_narrow`  — Section Hypothesis,
                                                   narrow form (W1, 2026-05-23):
                                                   carries h-1 inversion + named-
                                                   three exclusion as preconditions
    - `alpha_alpha_caseA_combinatorial`         — wrapping Lemma proving the
                                                   original-shape statement
                                                   (W1, 2026-05-23)
    - ~~`alpha_beta_combinatorial`~~            — discharged 2026-05-22 (Lemma, axiom-free)
    - ~~`alpha_gamma_caseA_combinatorial`~~     — discharged 2026-05-22 (Lemma, axiom-free)

  The narrow Hypothesis appears as a universal precondition on
  `credit_bound`'s type (and on every downstream theorem in the proof
  chain) but its surface is strictly smaller than the original-shape
  statement — it requires n ≥ 1, h-1 inversion context (st_pre,
  w_prev, bracket_inv at Nat.pred n, tick st_pre = Some (w_prev, st)),
  AND w_prev ≠ d_w_old/d_1_old/d_2_old (named-three exclusion).  Any
  consumer of `credit_bound` must either prove the narrow hypothesis
  or carry it forward as an assumption.  The empirical validation
  (358K reachable runs / 0 CEs; mainnet sweep / 0 A2 / 10800 ticks)
  in `findings/DIVERGENCE_FINDINGS.md` §F-02 backs the hypothesis for
  production use.

  Each sub-claim takes the standard preconditions (wf_state,
  **stake_multiplicity_bound** [2026-05-23 — replaces the earlier
  `no_duplicate_stakes`], **max_stake_third_bound**, state_at_step,
  sum_credits = 0, bracket_inv, tick) plus the local α/β/γ origin
  conditions and the relevant case-A/case-B condition on the winner.

  Three case-B winner sub-cases close **axiom-free via nia** (case-B
  shift + winner-argmax + three_distinct + α-origin force min(s_i) < 0,
  contradicting α ⟹ s_i ≥ 1):
    - (α, α) case-B winner
    - (α, γ) case-B winner
    - (γ, α) case-B winner

  CRITICAL 2026-05-21 finding: the prior precondition `no_duplicate_stakes`
  alone was **insufficient**.  Sweep at S0 ∈ [51, 80], D ∈ [4, 13],
  5 tie-break orders found 229 CEs (e.g. S0=54 stakes=[1;3;5;18;27] n=29);
  filtering to `4 · max(stake) ≤ S0` eliminated all CEs across 358K runs.
  Mainnet top baker ~10% of S0 satisfies the new precondition trivially.
  This was promoted to a Notation in the LaTeX spec (`not:max-stake-quarter`)
  with structural-rationale remark and threaded through Rocq via
  `is_valid_cycle_entry`'s `clean_genesis` constructor.

  Infrastructure added at the same commits (1c96a1bddf + b9f5cc5bbb):
    - `max_stake_third_bound` definition + `tick_preserves_*` + threading.
    - `nodup_d_stake_distinct` lemma (list-level NoDup-stakes → pairwise
      distinct stakes).
    - `sum_credits_neg_exists` (axiom-free dual of `sum_credits_pos_exists`).
    - 4 list-decomposition helpers (filter_keeps_all_id_neq,
      filter_nodup_d_id, sum_credits_extract_one, sum_credits_extract_three)
      landed at `d54cb2741a`.

  The 4 β/γ-involving origin pairs ((β,β), (β,γ), (γ,β), (γ,γ)) close
  axiom-free uniformly in D via `two_distinct_stakes_le_total`.

  D-stratification scaffold retired 2026-05-20 per
  [[feedback-d-stratification-non-converging]] (~1115 lines removed —
  bookkeeping only, did not advance the chain).

  Joint induction structure (strengthened by W1 wire-up 2026-05-23 to
  carry the bracket-chain `forall k < n, bracket_inv k st_clean
  (state_at_step k st_clean)` as a third conjunct, enabling the narrow
  Hypothesis to refer to bracket-at-(n-1) without inducing a cycle):
    - `strong_inv n st_clean st := bracket_inv n ∧ at_most_one_A2 ∧
       (forall k < n, bracket_inv k ...)`.
    - `strong_inv_clean_genesis`: Qed (third conjunct vacuous at n=0).
    - `strong_inv_preserved`: Qed (threads max_stake_third_bound +
       clean-genesis + IH's chain; chain at S n derived from IH chain
       for k < n, plus IH's bracket at k = n).
    - `strong_inv_at_state_at_step`: Qed.
    - `bracket_inv_at_state_at_step`: derived (proj1).
    - `at_most_one_A2`: derived (proj1 of proj2).

  CLOSURE PATTERN for the discharged axioms (2026-05-22).  Both β- and
  γ-involving case-A axioms close via the same trivial 1-step argument:
  the β / γ origin condition `r + 2·s ≥ 2·S0` combined with `r < S0`
  (from `Z.mod_pos_bound`) forces `2·s > S0`; `max_stake_third_bound`
  gives `4·s ≤ S0`; the two are incompatible given `s ≥ 0`.  Closures
  via `lia` after threading `max_stake_third_bound` from `st_clean`
  to `st` through the new helper `state_at_step_preserves_max_stake_third_bound`.

  RESIDUAL OPEN WORK (Conjecture closure path):

    - The (α, α) case-A sub-claim is the genuinely hard one and is now
      tracked as `Conjecture alpha_alpha_caseA_combinatorial` in the Rocq
      source + `conj:alpha-alpha-caseA` in the LaTeX spec + §F-02 in
      `findings/DIVERGENCE_FINDINGS.md`.  Four proof angles attempted
      and ruled out (see §F-02 §Attempted proof angles):
        1. nia + cross_residue + sum_credits  — cannot find witness.
        2. Lyapunov / monotone potential       — no monotone Φ exists.
        3. C1+C2 triple cross-residue          — 53924 D=5 witnesses.
        4. C3 wins-counter / gcd survey        — k-consistent on
                                                  canonical witness;
                                                  gcd gives no exclusion.

      Empirical validation: 358K reachable runs (0 CEs) +
      53924 algebraic witnesses (none reachable) + mainnet sweep
      (0 A2 events / 10800 ticks) → conjecture is production-safe.
      Closing the conjecture in Rocq is a research-grade open problem;
      the existing `history_strong_inv_holds` scaffold (5 admits)
      attempts strong induction on the win history `h` and is the
      starting point for future work.

    - Optional discretionary follow-ups (not blocking the Conjecture
      framing):
      - Extend the validating sweep to S0 ≥ 100 with the `4·max ≤ S0`
        filter for stronger confidence (current coverage is
        S0 ∈ [51, 80]).
      - Investigate tightening the precondition (try `3·max ≤ S0`)
        — sweep would either confirm sufficiency or refine to the
        tightest constant that holds.
      - Production monitor proposal: §F-02 §Production monitor proposal.
- Phase 6 — PhiABound.v Option B chain disposition (2026-05-23,
  follow-up to F-04 refutation in §R-02 of
  `findings/DIVERGENCE_FINDINGS.md`).  Three theorems
  (`phi_a_bound`, `credit_bound_via_phi_a`,
  `P1_proportionality_via_phi_a`) are gated on the now-refuted
  Section Hypothesis `sigma_csq_sublevel_set`.  They remain
  formally axiom-free Rocq terms, but the Hypothesis has no
  satisfiable instance on reachable states.  Three disposition
  options (pick one in a subsequent commit):
  (a) full removal of the three theorems + Hypothesis + dead
      helpers — cleanest end state, deletes ~570 LoC of
      axiom-free infrastructure;
  (b) keep with a header comment marking the chain "dead pending
      replacement", preserve axiom-free helpers
      (`sum_csquared_post_tick_decomp`,
      `tick_sum_csquared_jump_bound`, H1+H2 chain, per-delegate
      infrastructure) as scaffolding for the stride-INV port —
      smallest diff;
  (c) replace the Hypothesis-gated theorems with the
      Waldspurger stride-INV-based bound from §F-05's path 1
      (~50–70% probability of axiom-free closure, ~3–4
      sessions, ~300 LoC).  Yields the same non-strict
      `|c_d| ≤ (D+1)·S0/3` constant unconditionally.
- Phase 6 — F-05 stride-INV port attempt (open research, see
  `findings/DIVERGENCE_FINDINGS.md` §F-05 path 1).  Estimated
  3–4 sessions, ~300 LoC of axiom-free Rocq.  Yields a clean
  non-strict credit bound `|c_d| ≤ (D+1)·S0/3` axiom-free; does
  NOT yield the strict `|c_d| < S0` of the production chain.
  Tackles disposition option (c) above.
- Phase 6 — F-03 closure attempt (open research, `no_consecutive_
  repeats`).  Estimated 25–40% probability of axiom-free closure
  in 2–5 sessions.  Algebraic analysis under credit_bound +
  max_stake_third leaves consecutive wins possible only when
  `s_i > S0/(2D)` — narrows the residual but doesn't immediately
  rule it out; tighter analysis using both W1 and W2 constraints
  plus stake constraints might close partially.  Does NOT touch
  credit_bound but would drop Hypothesis surface 2 → 1 valid.
- Phase 6 — F-02 (`credit_bound`) closure under uniform-D
  Hypothesis surface (post-2026-05-24 cont. 41).  Two near-term
  paths after the cleanup:
    - **D = 2 axiomfree closure under `no_zero_stakes_at`**:
      the cont. 41 sweep
      (`experiments/a2_sweep/credit_neg_s0_screen.ml`) found
      0 CEs over all positive compositions of `S0 ∈ [3, 200]` at
      D = 2 with 4·S0 ticks/scenario.  Discharging the third
      bracket clause (`Δ = 1 ⟹ r > 0`) axiomfree at D = 2 under
      `no_zero_stakes_at` looks feasible using Phase 4's
      2-tick self-correction infrastructure; estimated ~100 LoC.
    - **D ≤ 3 axiomfree closure under `no_zero_stakes_at`**:
      same sweep covers D = 3 exhaustively to S0 = 200; the
      indicator-pair / sum-credits-invariant architecture from
      Phase 8.1-8.8 is the natural fit.  Estimated 250-400 LoC.
    The fully uniform-D axiomfree closure (open research) is
    structurally equivalent to the original-shape (α, α) case-A
    reachability content; the historical
    `history_strong_inv_holds` scaffold + the narrow Hypothesis +
    W1-W8 wirings were retired in cont. 41 in favor of the
    DeltaInv route.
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
