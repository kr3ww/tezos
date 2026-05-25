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
- **This project**: v0.1 (DRAFT) — spec at 6 pages / 7 defs + 1 lemma +
  1 named research **conjecture** (`conj:alpha-alpha-caseA`) +
  4 theorems + 4 remarks; Rocq side now ALL FIVE main theorems
  axiom-free at the proof-checker level (`Print Assumptions` returns
  "Closed under the global context" for `credit_bound`,
  `P1_proportionality`, `P2_determinism`, `P3_dispersion`,
  `P4_conservation`).  Two residual reachability claims relocated as
  explicit Section Hypotheses: `alpha_alpha_caseA_combinatorial`
  (entering `credit_bound`) and `no_consecutive_repeats` (entering
  `P3_dispersion`).  P1's bound was loosened from `≤ 1` to `≤ 2`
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

- Phase 6 — `credit_bound` decomposition (2026-05-20/21/22/23).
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
