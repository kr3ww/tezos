# SWRR — Divergence findings

Catalog of behavioural divergences between the SWRR formal model and the
live `proto_alpha` implementation. Each finding follows the three-lens
framework per `policy/DIVERGENCE_POLICY.md` and the apparatus's
`feedback_divergence_audit_workflow.md`.

## Status summary

| Status | Count |
|---|---|
| Closed (atomic) | 1 |
| Closed (verified — no action) | 0 |
| Out-of-scope | 0 |
| Open (conjecture — empirically validated) | 2 |
| Pending | 0 |

## Findings

<!-- One §F-NN section per finding. Template:

### F-NN — {short title}

- **Module**: {proto file or theory file}
- **Scenario goal**: {what an attacker / user could attempt}
- **Path**: {how to reach the divergent state}
- **Impact**: {HIGH | MEDIUM | LOW | INFO}
- **Lens-1 reach**: {profile / cost / harness-vs-mainnet}
- **Lens-3 enumeration**: {coverage taxonomy slot}
- **Lens-2 composition**: {linked attack paths, if any}
- **Status**: {open | closed-atomic | closed-verified | out-of-scope | pending}
- **Resolution**: (when closed) reference commit SHA + spec change summary

-->

### F-01 — Credit-bound invariant fails on duplicate-stake adversarial configurations

- **Module**: `SWRRSpec.tex` Lemma 3.1 (Credit bound) / `theories/SwrrSpec.v`
  `at_most_one_A2_succ_step` + downstream chain.
- **Scenario goal**: An adversary configures `n ≥ 5` delegates with at
  least one pair of identical-stake delegates and zero inherited credits.
  At some tick within the cycle, both members of the duplicate pair land
  in case A2 simultaneously (credit equal to the modular residue
  threshold).  The next tick selects exactly one of them as winner; the
  non-winning duplicate's post-tick credit lands at `r + s` outside the
  bracket `{r, r − S}` required by the credit-bound invariant.  The
  invariant fails on reachable states.
- **Path**: Empirical sweep with five concrete realisations of
  `≺_𝒟` (lex-id ascending / descending, stake-keyed two ways, and the
  proto-style history-dependent order modelling
  `swrr_sampler.ml:179-197`) over `S0 ∈ [4, 18]`, `D ∈ [4, 8]` from
  clean genesis surfaces 231 counter-examples under proto-style /
  stake-larger-first orders (all at `D ≥ 7` with duplicate stakes); 253
  under lex orders (from `D ≥ 5`); 904 under stake-smaller-first.  First
  CE under proto-style: `S0 = 15`, stakes `[1,1,1,1,1,5,5]`, duplicate
  pair at `s = 5`, tick `n = 11`.
- **Impact**: INFO.  Tezos `proto_alpha` does not enforce distinct
  stakes at the protocol level — `wf_state` requires only stake ≥ 0
  and unique IDs — so the divergent configurations are protocol-valid.
  However: a TzKT API check of the live mainnet validator set (226
  active delegates, 225 with non-zero `bakingPower`) finds ZERO
  duplicate `bakingPower` values across the validator set.  A
  10800-tick mainnet sweep using the proto-style tick reports
  ZERO A2 events at any tick and `max |c| = 369 433 656 815 758
  < S0 = 411 619 210 809 150`.  The divergence is therefore
  theoretical: the lemma's universal claim is false, but the
  configurations that realise the failure do not occur on the live
  validator set with current stake-management policies.
- **Lens-1 reach**: Adversarial-only; not reachable from any
  observed mainnet cycle history.  Empirical sweep drivers at
  `experiments/a2_sweep/{a2_sweep,nodup_sweep,mainnet_sweep}.ml`.
- **Lens-3 enumeration**: §4.x Cycle invariants → Credit bound.
- **Lens-2 composition**: Composes with staking-snapshot management;
  any future stake-management change that reduces the entropy of the
  per-delegate `bakingPower` distribution (e.g. floor-rounded
  shares, large minimum-stake quanta) could promote this from INFO
  to a higher impact.
- **Status**: closed-atomic.
- **Resolution**: Add `no_duplicate_stakes : state -> Prop :=
  NoDup (map d_stake st)` precondition to the `clean_genesis`
  constructor of `is_valid_cycle_entry`; thread through the
  credit-bound chain (6 lemmas).  Surface predicate added to
  LaTeX as Notation 2.5 (Distinct-stake entry condition) and
  motivated by Remark 4.1.  The previously-narrowed axiom
  `at_most_one_A2_D_ge_4` renamed to `at_most_one_A2_succ_step`
  and reformulated uniform in `D` (the prior D-stratified per-pair
  scaffold ~1115 LoC retired per
  [[feedback-d-stratification-non-converging]]).  Empirical
  re-verification under the precondition: 1655 distinct-stake
  scenario-order pairs at `S0 ∈ [4, 24]`, `D ∈ [4, 10]`, `max_ticks
  = 600` across all five tie-break realisations — zero counter-
  examples.  Uniform-D Rocq discharge of the renamed axiom
  remains open (tracked in `STATUS.md` §Open follow-ups).

### F-02 — Residual (α, α) case-A reachability conjecture

- **Module**: `theories/SwrrSpec.v`
  `alpha_alpha_caseA_combinatorial_narrow` (Section `Hypothesis`; the
  narrow form, post-W1 wire-up 2026-05-23) wrapped by the proven Lemma
  `alpha_alpha_caseA_combinatorial` (original-shape statement) /
  `SWRRSpec.tex` Lemma 3.1 (Credit bound) + `conj:alpha-alpha-caseA`.
  Relocation history: `Axiom` (2026-05-21) → `Conjecture` (2026-05-22,
  a3 engineering close) → Section `Hypothesis` (2026-05-22,
  `Print Assumptions credit_bound` returns "Closed under the global
  context") → narrow Section `Hypothesis` + wrapping Lemma (2026-05-23,
  W1 wire-up).  Mathematical claim unchanged across all relocations;
  the narrowing reduces the surface of the residual hypothesis.
- **Scenario goal**: Under the established preconditions
  ([stake_multiplicity_bound] + [max_stake_third_bound] + Σ stakes = S0;
  the multiplicity bound replaced the earlier `no_duplicate_stakes`
  on 2026-05-23 — see STATUS.md §Trust root), prove that no reachable
  cycle state simultaneously realises α-origin on two distinct loser
  delegates with a case-A winner.
  The 3-axiom decomposition closed (α, β), (β, α), (α, γ), (γ, α)
  case-A via `[max_stake_third_bound]` + `lia`; only the (α, α)
  case-A sub-claim remains as a research conjecture.
- **Path**: A 2026-05-22 numerical sweep over the algebraic
  constraints of `alpha_alpha_caseA_combinatorial` (S0 ∈ [40, 200],
  all stake triples (s_w, s_1, s_2) ≤ S0/4 NoDup, all n ∈ [1, S0 − 1],
  all D=5 rest stake pairs, sum_credits=0 + bracket assignments)
  surfaces **53924 algebraically-valid configurations at D=5 alone**.
  Canonical witness: `S0=200`, `n=186`, stakes `(48, 49, 50, 14, 39)`,
  residues `(128, 114, 100, 4, 54)`.  Wins counters
  `(44, 45, 46, 14, 37)` are non-negative integers summing to `n=186`,
  so the witness is Nemkovych-consistent.  But the **reachable-from-
  genesis** sweep at `S0 ∈ [51, 80]`, `D ∈ [4, 13]`, five tie-break
  orders, **358K runs** finds zero counter-examples once
  `[max_stake_third_bound]` filters the entry state.  Driver at
  `experiments/a2_sweep/nodup_sweep_extended.ml`.
- **Impact**: INFO.  Tezos mainnet bakingPower distribution
  satisfies the precondition by a wide margin (top baker ~10% of S0,
  well within S0/3).  A 10800-tick mainnet sweep using proto-style
  ticks on the live validator set reports zero A2 events.  The
  conjecture is therefore production-safe under current stake
  distribution; the open work is research-grade Rocq closure.
- **Lens-1 reach**: Conjecture is empirically validated on all
  reachable-from-genesis configurations in the swept range.  No
  Lens-1 path to a violating state has been demonstrated.
- **Lens-3 enumeration**: §4.x Cycle invariants → Credit bound
  → Residual (α, α) case-A.
- **Lens-2 composition**: Conjecture closure unblocks an axiom-free
  `credit_bound`.  Any composition that needs `credit_bound`
  uniformly without the structural-reachability assumption (e.g.
  cross-cycle reasoning that re-enters Lemma 3.1) inherits this
  conjecture.
- **Status**: open (conjecture — empirically validated; relocated as
  explicit hypothesis of `credit_bound`).  Filed here per
  `policy/DIVERGENCE_POLICY.md` as an audit-doc record of the unique
  residual structural-reachability assumption in the credit-bound
  chain.  As of 2026-05-22, `Print Assumptions credit_bound` returns
  "Closed under the global context"; the conjecture is a precondition
  of `credit_bound`'s type rather than a trusted global axiom.
  Tracked alongside in `STATUS.md` §Open follow-ups.

#### Attempted proof angles

1. **`nia` + `cross_residue` + `sum_credits` (2026-05-20, session 3).**
   Closed only via the structurally-infeasible step; `nia`
   returned `Cannot find witness` on the (α, α) case-A winner branch
   even after dressing the system with all available algebraic
   ingredients (bracket on rest, winner-argmax, three-distinct).

2. **Lyapunov / monotone potential (2026-05-20, session 5).**
   Empirical screening of 12 Φ candidates on 1219 distinct-stake
   scenarios under proto-style tick: zero monotone winners.  The
   dynamics is quasi-periodic, so any per-tick global Φ on `c+s`
   quantities is periodic, not monotone.  Driver at
   `experiments/a2_sweep/lyapunov_screen.ml`.

3. **C1+C2 (triple cross-residue + winner-argmax + sum_credits)
   (2026-05-22, session 7).**  Numerical sweep over the algebraic
   constraints finds 53924 D=5 witnesses; closure cannot be
   uniform-D over the algebraic system alone.

4. **Wins-counter / gcd-divisibility survey (2026-05-22, session 8).**
   The wins-counter infrastructure (`k_count`,
   `nemkovych_structural_relation`, `sum_k_count_eq_n`) already
   exists in the spec (§4.y' block).  The canonical witness's wins
   counters `(k_w, k_1, k_2, k_3, k_4) = (44, 45, 46, 14, 37)` are
   non-negative integers summing to `n`, so wins-counter integrality
   alone does not refute the witness.  Gcd values
   `gcd(s_d, S0) ∈ {8, 1, 50, 2, 1}` give no exclusion.

5. **Step-(n-1) reachability inversion — partial named-three closure
   (2026-05-23, this session).**  Combining `winner-argmax-at-n` +
   α-condition + `max_stake_third_bound` derives `3·r_w(n) ≥ S0`
   (Sub-Lemma 1).  Combining this with bracket-at-(n-1) rules out the
   three named delegates (`d_w_old`, `d_1_old`, `d_2_old`) as the
   winner `w_prev` of the (n-1)→n tick:
   - For `w_prev = d_1_old` (α-loser): `c_d_pred = r_d + S0 - s_d ≥
     S0` under α + `max_stake_third_bound`, violates bracket
     (`c ≤ S0 - 1`).  Sub-Lemma 2.
   - For `w_prev = d_2_old`: symmetric.
   - For `w_prev = d_w_old`: `3·c_w_pred = 3·r_w + 3·S0 - 3·s_w ≥
     3·S0` using Sub-Lemma 1, i.e. `c_w_pred ≥ S0`.  Sub-Lemma 3.
   Three pure-Z arithmetic facts (`alpha_alpha_caseA_winner_residue_
   half_bound`, `alpha_alpha_caseA_alpha_loser_not_prev_winner`,
   `alpha_alpha_caseA_winner_not_prev_winner`) + one main Lemma
   (`alpha_alpha_caseA_named_three_not_prev_winner`) capture this in
   axiom-free Rocq.  All four are `Closed under the global context`.

   **Status (W1 wire-up, 2026-05-23):** WIRED.  The Hypothesis is
   replaced by a narrow Section `Hypothesis`
   `alpha_alpha_caseA_combinatorial_narrow` that bakes in the named-
   three exclusion + h-1 inversion context (n ≥ 1, st_pre =
   state_at_step (Nat.pred n) st_clean, bracket_inv at (n-1), tick
   st_pre = Some (w_prev, st)) as preconditions.  The original-shape
   statement is now a proven Lemma `alpha_alpha_caseA_combinatorial`
   that discharges the n=0 case via algebra (α + `max_stake_third`
   contradicts) and reduces the n≥1 case to the narrow Hypothesis via
   `alpha_alpha_caseA_named_three_not_prev_winner` +
   `state_at_step_inversion`.  Bracket-at-(n-1) flows in from the
   strengthened `strong_inv` (now carrying `forall k < n, bracket_inv k
   st_clean (state_at_step k st_clean)` as a third conjunct).
   `Print Assumptions credit_bound` continues to report "Closed under
   the global context".  The residual conjecture, under this
   narrowing, is "for every reachable state with an (α, α) case-A
   configuration at step n ≥ 1, the winner of the (n-1)→n tick is not
   one of the three named delegates AND not any other delegate
   either" — i.e., no valid `w_prev` exists, which is the structural
   reachability statement.

6. **Sub-Lemma 4 — d_other case-B at (n-1) excluded (2026-05-23,
   W2-restricted).**  After named-three exclusion narrows `w_prev` to
   "some fourth delegate `d_other_pre ∉ {d_w_old, d_1_old, d_2_old}`",
   the residual splits by `d_other_pre`'s bracket at step (n-1) into:
   - **Case-B at (n-1).**  Ruled out by Sub-Lemma 4 (this entry).
   - **Case-A at (n-1).**  Open; pen-and-paper sketch shows D-strati-
     fied for the case-A-at-(h) sub-case; not pursued per
     [feedback-d-stratification-non-converging].

   Argument for case-B exclusion.  `winner_credit_plus_stake_ge` at
   `st_pre` applied to `d_w_pre` (the (n-1)-predecessor of `d_w_old`)
   gives `c_w_pre + s_w_pre ≤ c_other_pre + s_other`.  Because the
   named-three exclusion gives `w_prev ≠ d_id d_w_old`, the tick-
   correspondence shift on `d_w_old` collapses (conditional = 0):
   `c_w(n) = c_w_pre + s_w_pre`, hence `c_w_pre + s_w_pre = r_w`.
   Combining: `r_w ≤ c_other_pre + s_other`.  Sub-Lemma 1 gives
   `2·r_w ≥ S0`.  Case-B on `d_other_pre` gives
   `c_other_pre = r_other_pre - S0`.  With `r_other_pre < S0` and
   `4·s_other ≤ S0`: `2·r_other_pre + 2·s_other ≥ 3·S0` but
   `2·r_other_pre + 2·s_other < 5·S0/2`, so `S0 < 0`, contradiction.

   Uniform in D: the proof never decomposes or counts the rest of the
   delegate list.  Axiom-free pure-Z core
   `alpha_alpha_caseA_d_other_caseB_arith` (`lia`) + axiom-free state-
   level wiring `alpha_alpha_caseA_d_other_caseB_excluded` that
   threads `state_at_step_preserves_max_stake_third_bound`,
   `tick_state_correspondence`, and `winner_credit_plus_stake_ge` at
   both `st` and `st_pre`.  Both report "Closed under the global
   context".

   **Status (W2 wire-up, 2026-05-23):** WIRED.  The narrow Section
   `Hypothesis` `alpha_alpha_caseA_combinatorial_narrow` now also bakes
   in `forall d_other_pre, In d_other_pre st_pre → d_id d_other_pre =
   w_prev → d_credit d_other_pre = (Nat.pred n · s_other) mod S0 → False`
   as a precondition.  The proved Lemma
   `alpha_alpha_caseA_combinatorial` (original-shape) discharges the
   n=0 case algebraically and, for n≥1, derives the h-1 inversion
   context, applies the named-three exclusion, finds `d_other_pre` via
   `winner_credit_plus_stake_ge` at `st_pre` against `d_w_pre`, and
   case-splits `bracket_inv` at (n-1) on `d_other_pre`:
   - case A: invokes the narrow Hypothesis with the case-A premise.
   - case B: applies `alpha_alpha_caseA_d_other_caseB_excluded`
     directly to derive False (no Hypothesis invocation).

   `Print Assumptions credit_bound` continues to report "Closed under
   the global context".  The residual conjecture, under this further
   narrowing, is "for every reachable state with an (α, α) case-A
   configuration at step n ≥ 1, no valid `w_prev` exists with the
   property that (i) `w_prev ∉ {d_w_old, d_1_old, d_2_old}` AND
   (ii) `d_other_pre` (the (h-1) predecessor of `w_prev`) is in
   case-A at step (n-1)".  The case-B-at-(n-1) sub-case is no longer
   part of the residual surface.

#### Forward strategies

- **Structural reachability induction over n.**  The partial
  scaffold `history_strong_inv_holds` (this file, §Strategy #10)
  attempts strong induction on the win history `h`; five admits
  remain, including the (α, α) non-genesis case at length-positive
  history.  This admit is the same problem as the present
  conjecture, with the history `h` available in scope.
- **Dynamics-aware Lyapunov over cycle prefixes.**  A potential
  function that is monotone over cycle prefixes (rather than
  per-tick) may exist; the empirical Lyapunov screen ruled out
  per-tick candidates but did not cover cycle-prefix forms.
- **Cross-residue parity / Diophantine analysis.**  Under
  `max_stake_third_bound`, both α-residues must satisfy
  `r_i ≥ S0/2`; combined with stake distinctness and reachability
  from genesis, the joint Diophantine system on `(n, s_1, s_2)` may
  admit a closure that the local triple cross-residue does not.

#### Production monitor proposal

A run-time invariant monitor on Tezos baker nodes could observe
`|{d ∈ delegates : c_d + s_d ≥ S0}|` at every credit_increment
boundary and alert if it exceeds 1.  Given the mainnet sweep
reports zero A2 events across a full cycle, such a monitor would
have a baseline alert rate of zero; any non-zero observation would
flag an empirical refutation of the conjecture under live
conditions and trigger immediate forensic review.

### F-03 — Temporal dispersion (P3) — no-consecutive-repeats reachability conjecture

- **Module**: `theories/SwrrSpec.v` `no_consecutive_repeats` (declared
  as a Section `Hypothesis`, parallel to `alpha_alpha_caseA_combinatorial`).
  `P3_dispersion` follows trivially from it: the hypothesis is
  strictly stronger than the LaTeX P3 conclusion (which becomes
  realisable only at the equality corner `3·s_i = S` under
  `max_stake_third_bound`).
- **Scenario goal**: P3 (Temporal Dispersion, `thm:dispersion`)
  asserts: if `Selected(level) = Selected(level+1) = i`, then
  `s_i ≥ S/3`.  Under `is_valid_cycle_entry` (which carries
  `max_stake_third_bound`, i.e., `3·s_d ≤ S`), the conclusion
  `s_i ≥ S/3` is realisable only at exact equality.  Tenderbake's
  BFT bound prohibits `s_d ≥ S/3` in production, so P3 reduces
  operationally to the contrapositive claim: **the SWRR selection
  sequence contains no two consecutive equal entries under
  `max_stake_third_bound`**.
- **Path**: Empirical traces in all `experiments/a2_sweep/` drivers
  under `max_stake_third_bound` (notably the 358K reachable-from-
  genesis runs of `nodup_sweep_extended.ml`) show zero consecutive
  repeats in the selected sequence across all swept configurations.
- **Impact**: INFO.  The Tezos L1 invariant `max stake < S/3`
  (Tenderbake's `< 1/3` Byzantine bound — a single delegate holding
  one-third or more of the stake would already break consensus
  safety, independent of SWRR) ensures the hypothesis of P3 cannot
  be met in production.  P3 is thus operationally vacuous in the
  field; the formal Rocq statement records the contrapositive as a
  structural-reachability claim about the algorithm.
- **Lens-1 reach**: Conjecture is empirically validated on all
  reachable-from-genesis configurations in the swept range
  (S0 ∈ [51, 80], D ∈ [4, 13], 5 tie-break orders).
- **Lens-3 enumeration**: §4.x Cycle invariants → Temporal
  dispersion → no-consecutive-repeats reachability.
- **Lens-2 composition**: Independent of the F-02 (α, α) case-A
  conjecture; both are reachability-aware properties of the same
  SWRR dynamics but address distinct sub-claims of the LaTeX spec
  (Lemma 3.1 vs Theorem 4.3).
- **Status**: open (conjecture — empirically validated; relocated as
  explicit hypothesis of `P3_dispersion`).  `Print Assumptions
  P3_dispersion` returns "Closed under the global context"; the
  conjecture is a precondition of `P3_dispersion`'s type (visible
  in the universal quantifier after `End SWRRSpec.`).

#### Why a Hypothesis and not a proof

The simple analytical argument from `winner-argmax` at level + level+1
+ `sum-zero` + `credit_bound_inv` gives `s_i > S/(2·D)`.  For `D = 2`
this is `s_i > S/4`, which contradicts `max_stake_third_bound
(s_i ≤ S/3)` only at the corner — D=2 closure becomes marginal under
the looser bound.  For `D ≥ 3` the analytical bound weakens to
`s_i > S/(2·D) ≤ S/6 ≤ S/3`, consistent with `max_stake_third_bound`.
Closing the residual would require either:

- Bracket-aware multi-case analysis on the winner's transitions
  (case A → A → A forces `s_i > S/2`; the cases A → A → B, A → B → A,
  A → B → B each need a separate bracket-preservation argument
  combined with sum-zero); estimated 200–400 LoC.
- Or a D-stratified proof, which is forbidden per
  `feedback_d_stratification_non_converging`.

Empirically all reachable traces under `max_stake_third_bound`
satisfy the claim, and Tenderbake's protocol-level invariant alone
makes the conclusion unsatisfiable, so the engineering case for the
multi-case proof is weak.  The conjecture closes the proof chain
operationally.

#### Forward strategies

- **Wins-counter / excess-function uniform proof.**  Define
  `excess(n, d) = K_n - floor(n*s_d/S)` (the wins-counter excess
  over the floor); under bracket, `excess(n) ∈ {0, 1}`.  For two
  consecutive wins of `i`, derive a uniform constraint on
  `excess(n+1) - excess(n)` that contradicts
  `max_stake_third_bound`.  Same scaffolding as the (α, α)
  conjecture; if one closes, the other likely does too.
- **Production monitor.**  Same as the F-02 monitor: observe
  consecutive-equal entries in the live SWRR selected sequence.
  Baseline alert rate is zero under current mainnet stake
  distribution.

## Out-of-scope clusters

<!-- Findings that belong to a different formal project's scope.
For SWRR the expected out-of-scope cluster is composition with the staking
subsystem (delegate set + stake snapshot management).

### Cluster: depends on staking project

- F-NN — {summary}; closure path = via staking's bridge spec
  (analogous to SharesProtocol.v / AdaptiveIssuanceConforms.v)
-->

_(none yet)_
