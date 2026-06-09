# SWRR — Divergence findings

Catalog of behavioural divergences between the SWRR formal model and the
live `proto_alpha` implementation. Each finding follows the three-lens
framework per `policy/DIVERGENCE_POLICY.md` and the apparatus's
`feedback_divergence_audit_workflow.md`.

## Status summary

| Status | Count |
|---|---|
| Closed (atomic) | 2 |
| Closed (covered-by-theorem) | 1 |
| Resolved-negative (property false → reframed) | 2 |
| Triaged (terminal — INFO with documented rationale) | 2 |
| Deferred-with-rationale (terminal — closure prerequisite cited) | 1 |
| Out-of-scope | 0 |
| Open (research Hypothesis — empirically validated) | 0 |
| Open (structural observation) | 0 |
| Open (proto-side lens-3 abstraction-boundary, INFO) | 0 |
| Ruled-out route (recorded for future sessions) | 1 |
| Refuted candidate (recorded, not adopted) | 2 |
| Pending | 0 |

Closed-atomic: F-01 (`no_duplicate_stakes` distinct-stake precondition,
2026-05-22 cont. 41), F-09 (migration bridge — `SWRRSpec.tex §Scope`
activation-boundary bullet, 2026-05-26 cont. 65).
Resolved-negative (property false → reframed; framework deleted from
`SwrrSpec.v`): F-02 (`c < 2·S0` FALSE under `max_stake_third` — clean-entry
CE `2.045·S0`; reframed to the unconditional `(−S0, (D−1)·S0]` ceiling +
exact-period fairness, 2026-06-08 cont. 104), F-03 (`no_consecutive_repeats`
/ `s_i ≥ S/3` FALSE — consecutive wins reachable below the cap; reframed to
the axiom-free `selection_discrepancy_bound`, 2026-06-08 cont., F-03 branch (b)).
Closed (covered-by-theorem): F-05 (cycle-level periodicity at `P = total_stake`
— proven axiom-free by `orbit_periodic_at_total_stake` /
`orbit_periodic_at_reduced_period` / `orbit_returns_to_entry`, 2026-06-09).
Triaged: F-07 (cache layer at index 4 — performance-transparent at
protocol-state level; INFO; track-and-watch); F-10 (steady-state SWRR→alias
fallback target uninitialised — latent robustness, NOT reachable, proto-side,
out-of-spec-scope; surfaced + verified at the 2026-06-09 M5 pre-lock security
review).
Deferred-with-rationale: F-08 (mid-protocol flag-toggle credit
residue — governance-gated multi-amendment; INFO; `Remove when:` a
second SWRR toggle is contemplated).
Ruled-out route: F-06 (cycle-periodicity as a discharge surface for
`at_most_zero_case_T_globally`).

**Phase 7 lens-3-walk phase: FULLY SETTLED 2026-05-26 cont. 65.**
All lens-3 findings (F-07, F-08, F-09) in terminal state.  The former
research-grade cohort is now fully discharged: F-02 and F-03 are
RESOLVED-NEGATIVE (both properties FALSE; reframed and the dead frameworks
deleted from `SwrrSpec.v`), and the F-05 structural observation
(cycle-level periodicity at `P = total_stake`) is CLOSED covered-by-theorem
(2026-06-09; see §F-05).  No open research-grade audit surface remains;
F-07/F-08 stay terminal (INFO, track-and-watch / deferred-with-rationale).

**Pre-lock staleness re-walk: CLEAN 2026-06-09 (M5).** A lens-3 staleness
re-verification of `lib_protocol/swrr_sampler.ml` (the conformance target)
against current code — mandated before the v0.1 lock — re-mapped every branch
of the module and confirmed each lands on a spec-modelled transition or a
terminal out-of-scope finding (F-07/F-08/F-09). **No new abstraction-boundary
gap; all terminal verdicts current (not stale); the spec-modelled boundary
table is accurate.** See the 2026-06-09 row in §Modules walked.

## Coverage taxonomy

The SWRR project's audit surface is structurally narrower than a
monetary-asset project (e.g., staking).  SWRR does not transfer
funds; its conformance target is the **selected baker sequence per
cycle** (`Storage.Stake.Selected_bakers`) and the **persisted credit
state** (`Storage.Contract.SWRR_credit`).  Adversarial reach is
measured against fairness / liveness / determinism properties of
the selection sequence — not against monetary goals.

### Scenarios

| ID | Profile | Capability |
|---|---|---|
| VWS | Validator-with-stake (baker) | Inputs into `stakes_pk` of `select_bakers_at_cycle_end`; receives baking selections via `get_baker` |
| DEL | Delegator (no consensus key) | Indirect — influences a baker's `stake_weight` via delegation; no direct SWRR API surface |
| INA | Inactive-then-reactivated baker | Deactivated (`last_cycle_before_deactivation` elapsed) and then re-registers; SWRR_credit is reset at deactivation, defaults to zero on re-registration |
| OBS | External observer / API consumer | Reads `Selected_bakers` cycle output via RPC; no write surface |
| GOV | Governance / protocol-amendment author | Toggles `swrr_new_baker_lottery_enable` across protocol migrations |

### Consequence axes

| Axis | Spec property | Concrete failure mode |
|---|---|---|
| Fairness | P1 proportionality | A baker with stake `s` is selected materially more or fewer than `(s/S0)·R` times in a cycle |
| Dispersion | P3 contrapositive | Same baker selected at consecutive levels `L`, `L+1` with `s < S/3` |
| Determinism | P2 | Two honest nodes derive different `Selected_bakers` for the same cycle from the same inputs |
| Conservation | P4 | `Σ c_d` not preserved across a cycle |
| Liveness | well-definedness | `get_baker` returns `None` when the network expects a determined baker |
| Storage hygiene | encoding | Unbounded SWRR_credit accumulation, stale cache state, missed cleanup |

### Impact scale

| Level | Meaning |
|---|---|
| CRITICAL | Reachable from a realistic scenario AND consensus-breaking (fork, halt, double-block) |
| HIGH | Reachable AND breaks a P1–P4 property in observable production behaviour |
| MEDIUM | Reachable but requires unusual adversary capability OR breaks a property only at margins |
| LOW | Reachable only under adversarial state-machine inputs not produced by the rest of `proto_alpha` |
| INFO | Either out-of-reach in practice OR a structural observation with no current attack mapping |

## Spec coverage boundary

The SWRR spec (`SWRRSpec.tex` + `theories/SwrrSpec.v`) models the
following transitions and storage shapes; everything else is, by
construction, an abstraction-boundary gap.

### Spec-modelled

| Spec entity | Proto mapping |
|---|---|
| `tick` (Def 3.2-3.3) | One iteration of `loop` in `select_bakers_at_cycle_end` (credit_increment + argmax + winner deduction) |
| `precompute_cycle` | Full `select_bakers_at_cycle_end` body for one cycle |
| `is_valid_cycle_entry` | The state at which `select_bakers_at_cycle_end` is called for a new cycle |
| `do_swrr_step` reset (Def 3.6) | `reset_credit_for_deactivated_delegates` |
| `get_baker` (Def 3.4) | `get_baker`'s `idx = (cycle_position + 3·round) mod len` formula |
| Conservation P4 | `Σ d_credit` across one tick |
| Proportionality P1 | Per-cycle selection count vs `s/S0·R` |
| Dispersion P3 | Successive-level distinct-baker conclusion |

### Out-of-scope by design

| Surface | Where it lives | Pointer |
|---|---|---|
| Cache layer (`Swrr_selected_distribution`) | `swrr_sampler.ml:54-107` | F-07 |
| Feature-flag dispatch (cross-protocol-version) | `delegate_sampler.ml:407` + `delegate_cycles.ml:253` | F-08 |
| Migration-bridge fallback (SWRR-None → alias) | `delegate_sampler.ml:249-253` | F-09 |
| Composition with staking subsystem (delegate set, stake snapshot) | `Stake_storage`, delegation lifecycle | trust root §Composition with staking |
| Cache invalidation discipline at `remove_outdated_cycle` | `swrr_sampler.ml:101-106` | F-07 (cache subsection) |
| Storage cleanup atomicity (4-step orchestration) | `delegate_sampler.ml:475-488` | Atomic via transactional ctxt; not a finding |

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

### F-02 — Credit bound — RESOLVED-NEGATIVE (`c < 2·S0` is FALSE); shipped guarantee = unconditional `(−S0, (D−1)·S0]` + exact-period fairness

> **✅ RESOLVED-NEGATIVE (cont. 104, 2026-06-08).** `c < 2·S0` is FALSE
> (clean-entry CE `c = 2.045·S0` on the real `tick` AND `tick_mtf`,
> `notes/witness6b.v`), so the entire `c < 2·S0` framework was **DELETED
> OUTRIGHT** from the Rocq spec (per the user decision "abandon closing 2·S0").
> Removed: the `at_most_one_near2S0` Definition + its Section Hypothesis,
> `credit_upper_step`, `credit_upper_bound`, the D≤5 chain, the `§ 4.P` P-API
> (`credit_upper_bound_via_transition` / `_via_abstract_P` / `_via_competitive`
> / `_phantom_exists` / `_via_phantom`), the `bounded_gap` / `max_credit` /
> `optimal_le_S0` / EDF blocks, SwrrMtf `§ E`, and the whole
> `StaticInsufficiency.v` (≈ −2300 lines). **Shipped, AXIOM-FREE guarantees:**
> (1) exact-period fairness — `selected_count_exact_over_period` (deviation 0,
> unconditional) — THE fairness statement; (2) the unconditional credit window
> `−S0 < c ≤ (D−1)·S0` (`credit_lower_bound` + `credit_upper_bound_unconditional`,
> assembled in the now-axiom-free `credit_bound`); (3) `P1_proportionality` with
> the honest RHS `|Selected_i·S0 − B·s_i| ≤ D·S0`. `Print Assumptions` = "Closed
> under the global context" for all of these; the only remaining Section
> Hypothesis on the spec is `no_consecutive_repeats` (F-03). The harmonic
> `H(D)·S0` (Adler SPAA 2003) is the OPTIONAL future tightening (C2) of the kept
> `(D−1)·S0`, NOT a recovery of `2·S0`. **There is NO endorsed `gate=0` fallback
> — that framing is retired.** The historical record below (cont. 100 correction,
> cont. 102 characterization, and the pre-cont.-104 assembly) is kept as the
> chronicle of how the negative result was reached; the deleted lemmas have no
> compilable artifact (record is prose only).

> **⚠️ CORRECTION (cont. 100, 2026-06-04).** The empirical basis of the
> `at_most_one_near2S0` hypothesis below (the "gate = 0 / max|c|/S0 ≈ 0.90 on
> mainnet + sweeps" evidence) is REFUTED under `max_stake_third` alone. CE,
> verified on the real `tick` AND proto `tick_mtf` from clean genesis,
> `Σc = 0`: the multi-cluster ladder `(1,10,100,1000,10000,100000) ×5`
> (`D = 30`, `3·s_max = 300000 ≤ S0 = 555555`) reaches `c = 2.045·S0` with TWO
> delegates at `c+s ≥ 2·S0` (witness `notes/witness6b.v`: id 29, stake 100000,
> c = 1136440; ladder `notes/skew_check.v`/`ladder.v`, ratio 1.47/1.67/1.85/2.05
> for 3/4/5/6 strata). So `at_most_one_near2S0` (hence `credit_upper_bound`
> `c<2·S0`) does NOT hold under the per-delegate cap alone — it needs the
> multiplicity-style condition retired 2026-05-27, which was load-bearing.
> The correct precondition is reopened (danger = multi-scale equal-stake
> clusters; the multiplicity bound is itself mis-shaped — it excludes the safe
> homogeneous case). The `D≤5` unconditional result, the lower bound, and all
> axiom-free theorems are unaffected. See `../STATUS.md` Trust root +
> `SwrrSpec.v:72`.
>
> **Characterization (cont. 102):** NO simple stake precondition separates
> safe from unsafe (`notes/charac.v`/`charac2.v`): per-delegate cap too weak;
> per-class total non-predictive (`classtot/S0=0.9` for both safe `(1,10,100)×20`
> and the CE); distinctness fails (distinct geometric ladder reaches `1.334·S0`).
> The credit ceiling grows with the number of geometric stake-scales, tracking
> `H(D)` (Adler SPAA 2003); `2·S0` is not a ceiling. **Resolution: FAIRNESS =
> the exact period result** (`selected_count_exact_over_period`, unconditional,
> axiom-free); `c<2·S0` demoted to a secondary smoothing bound (unconditional
> `(D−1)·S0` / `H(D)·S0`). LaTeX reframed (cont. 102).

**Status as of 2026-05-27 (spec rewrite)**: `credit_bound` in
`theories/SwrrSpec.v` is no longer a single research-grade Hypothesis.
It is now an assembly of:

- **`credit_lower_bound`** (Theorem, PROVEN, axiom-free): for the
  ABSTRACT order, every valid cycle entry satisfies `−S0 < c_d`.  Proof
  = the colleague's contradiction argument by induction on
  `is_valid_cycle_entry` — the winner's pre-deduction credit `c + s` is
  positive by conservation (`total_credit_zero`: `sum_credits = 0`), so
  post-deduction it stays `> −S0`; losers stay `> −S0` by IH +
  `s_d ≥ 0`.  `Check credit_lower_bound` shows it depends only on
  `order` (no upper-bound hypothesis).
- **`credit_upper_step`** (Lemma, PROVEN, axiom-free): one tick preserves
  `c_d < 2·S0` GIVEN `at_most_one_near2S0` (at most one delegate with
  `c+s ≥ 2·S0`).  A loser with `c+s ≥ 2·S0` would force the selected
  delegate (max increment, via `tick_winner_increment_ge`) to be a second
  one.  Single-tick, no brackets.
- **`at_most_one_near2S0_inv`** (Section Hypothesis, the SOLE assumption):
  `∀ reachable st, at most one delegate has c+s ≥ 2·S0`.  It is the current
  form of the one structural assumption present at this spot since the
  scaffold (`at_most_one_A2` → the NoDupStake-era narrow Hypothesis →
  DeltaInv's `at_most_one_above_threshold`), now NoDupStake-free and at the
  slack `2·S0` ceiling.  SINGLE-STATE, per-tick checkable; Mainnet-true with
  margin (max|c|/S0 ≈ 0.90 → zero delegates near 2·S0;
  `experiments/a2_sweep/mainnet_sweep.ml`, 216 delegates, 10800 ticks);
  provably FREE for `D ≤ 5` (two delegates with `c+s ≥ 2·S0` need
  `c ≥ 5·S0/3` each, incompatible with `Σc=0` + lower bound below 6
  delegates).  `credit_upper_bound` (`c < 2·S0`) is DERIVED from it by
  induction via `credit_upper_step`.
- **`credit_bound`** (Lemma): assembles proven-lower + derived-upper into
  `credit_bound_inv st` (`−S0 < c_d < 2·S0`).
- **Proven tool**: `same_stake_credit_diff_bound` (`|c_i − c_j| ≤ S0` for
  EQUAL stakes, axiom-free) — for a future bracket-style discharge of the
  hypothesis (handling the duplicate-stake case the retired
  `no_duplicate_stakes` used to forbid).  Standalone the difference bound
  yields only `c < (D/K)·S0`, vacuous for distinct stakes.

**Static insufficiency — the discharge MUST be dynamical (cont. 68, 2026-05-28).**
The `D ≤ 5` fragment is proven (`at_most_one_near2S0_at_D5`); the residual
`D ≥ 6` tail is proven to be a *reachability* property that **no static
invariant can close**:
- *Empirics* (`experiments/a2_sweep/at_most_one_near2s0_screen.ml`): the
  reachable `max c/S0` is UNIFORM in D — flat ≈0.96·S0 from D=4 to D=40, all
  5 orders — and near-count = 0 across 5200 trajectories (never two near
  `2·S0`).  Scale-invariant: same multiset ×1 vs ×5 → identical `max c/S0`,
  so `D/S0` (S0 magnitude) is irrelevant.  A uniform bound exists; the target
  is uniform, not a D-relation or a Mainnet-distribution precondition.
- *The key theorem* — the strongest known static structural fact, the
  Waldspurger pairwise stride invariant
  `∀ i j, |c_i·s_j − c_j·s_i| ≤ S0·(s_i+s_j)` (validated by
  `stride_inv_screen`: 44684 partitions × 5 orders × 13.2M ticks, 0 CEs,
  S0∈[3,100], D∈[2,12]), does **NOT** imply `at_most_one_near2S0`.
  Counterexample **CE2**: `D=7, S0=30, stakes=[10,10,2,2,2,2,2],
  credits=[50,50,−20,−20,−20,−20,−20]` satisfies the full stride invariant
  `+ Σc=0 + max_stake_third + credit_lower`, yet two delegates have
  `c+s = 60 = 2·S0`.  CE2 is unreachable (its credits sit at 1.67/2.67·S0 vs
  the reachable ≈0.96), so any static invariant of comparable strength admits
  unreachable violators and cannot discharge the hypothesis.
- *Crux identity*: with `M = max c` and sorted priorities `P1 ≥ P2 ≥ …`, one
  tick gives `M_new = max(P2, P1 − S0)`; so `c < 2·S0` is preserved iff the
  second-highest priority `P2 < 2·S0` (= `at_most_one_near2S0`), and bounding
  `P2` regresses through all order statistics — no fixed-threshold one-step
  invariant works.
- *Consequence*: the discharge must be a **dynamical / trace-level** argument
  (amortised lag over the win sequence), not a static augmentation.  Full
  fresh-session plan, dead ends, and consolidation fallback in
  `notes/DYNAMICAL_ATTACK.md`.

**Static insufficiency, sharpened + machine-checked (cont. 69, 2026-05-29).**
cont. 68's CE2 shows no static invariant *implies* `at_most_one_near2S0`.
cont. 69 closes the most direct route of all — proving the Hypothesis
*self-preserving* (tick-inductive) — by an AXIOM-FREE Rocq counterexample,
**CE3** (`theories/StaticInsufficiency.v`,
`at_most_one_near2S0_not_tick_inductive`, `Print Assumptions` = closed):
- *Witness*: `D=10, S0=30, stakes=[1;1;1;4;4;4;4;4;4;3]`,
  `credits=[58;58;58;−24;−25,×6]`.  This state satisfies **every** structural
  invariant simultaneously — `wf_state`, `Σc=0`, `max_stake_third`, the full
  credit window `−S0 < c < 2·S0`, and `at_most_one_near2S0` itself (in fact
  NO delegate is near: max `c+s = 59 < 60`).  Yet one `tick` (lowest-id
  tie-break) drops the unique winner (id 0) by `S0` while ids 1 and 2 each
  rise by their stake to `c+s = 60 = 2·S0` → **two** near-`2·S0` delegates,
  violating `at_most_one_near2S0`.  Conservation forces `D ≥ 10` to absorb the
  compensating negative credit, which is why the bound is FREE for `D ≤ 5` but
  the general case is irreducibly dynamical.
- *Methodology footnote* ([[feedback-test-hypothesis-sufficiency-first]],
  [[feedback-sweep-range-adversarial]]): a 200k-trial *uniform* static-
  inductiveness screen reported **0** CEs — a false negative, because uniform
  credit sampling essentially never places three delegates at `c ≈ 2·S0`
  simultaneously.  CE3 was found by targeting that corner by hand; the
  apparent "inductive!" result was the trap the discipline warns about.
- *Lyapunov screens* (`experiments/a2_sweep/phi_potential_screen.ml`,
  `topcount_screen.ml`): every sum-over-delegates potential is O(D), not
  O(1) — e.g. `Φ = Σ_d (c+s)_+` is non-increasing once max-priority `≥ S0`
  (the dangerous regime; 0 monotonicity violations over the sweep) but its
  ceiling scales ≈ `0.22·D` so it cannot cap the max at `2·S0`.  Threshold
  counts `#(c ≥ S0) ≤ 1` and `max(c+s) < 1.3·S0` are uniform-in-D on
  *reachable* states but NOT statically inductive (CEs found).  No static or
  static-potential certificate closes the bound — consistent with CE2/CE3.
- *Status*: the uniform-D dynamical/trace argument (amortised lag driven by
  `M_new = max(P2, P1−S0)`) stalls on coupled circularity — bounding one
  delegate's starvation gap needs a *lower* bound on others' win-counts, which
  is the goal itself.  It remains open research.  CE3 is the consolidation
  record (`notes/DYNAMICAL_ATTACK.md` §6): the residual is provably reachability,
  now machine-checked, not merely assumed.

**Proto-order target + proto-code D-uniform validation (cont. 70, 2026-05-29).**
The abstract `∀-order` ceiling `2·S0` is a modeling artifact; the protocol only
runs the PROTO order (history-dependent tie-break, `swrr_sampler.ml` loop), under
which the bound is the tighter `|c| < S0` (Lemma 3.1).  The verify-before-prove
step now runs on PRODUCTION code: **TC_F02d** (`test/test_swrr_proto_conformance.ml`,
Alcotest `Slow`, GREEN) drives the real `Swrr_sampler.select_bakers_at_cycle_end`
via the cycle-end path over `D ∈ {3,4,6,8,12}` with an adversarial
"one-near-`S0/3`-cap + small" distribution, then reads
`Storage.Stake.Selected_distribution_for_cycle` + `Storage.Contract.SWRR_credit`
and asserts `|c| < S0`.  Result (max `|c|/S0`): D=3,4 → 0.000 (cap forces
round-robin), D=6 → 0.714, D=8 → 0.799, D=12 → 0.500; **GLOBAL 0.799 < 1**,
flat/decreasing in D — the proto-order bound holds D-uniformly on real code with
a wide margin.  This is the proto-code, proto-order companion to the model-side
cont. 69 screens, and confirms the proof target (proto-order D-uniform dynamic
bound) is sound.  See [[feedback-swrr-proto-order-target]].

`is_valid_cycle_entry`'s entry condition was simplified
`stake_multiplicity_bound → max_stake_third_bound`; the whole
multiplicity / `no_duplicate_stakes` / F-01 / bracket-invariant layer
(which existed only to push the *tight* S0 boundary) was excised, and
`theories/DeltaInv.v` (the old strict-bound discharge chain) was renamed
`DeltaInv_legacy.v` and dropped from `_CoqProject` (it was a build leaf —
nothing imports it).  Downstream: `P1_proportionality` narrowed to a
CLEAN cycle entry to keep its `≤ 2·S0` bound (over a general entry the
asymmetric bound only yields `≤ 3·S0`); see `SWRRSpec.tex`
thm:proportionality.  `P3_dispersion` unchanged (depends on
`no_consecutive_repeats` + `max_stake_third_bound`, not the credit bound).

Verification: `make -f Makefile.coq` green (SwrrSpec → SwrrInfra →
SwrrExtraction); `Check credit_bound` / `Check P1_proportionality` show
`at_most_one_near2S0_inv` as the sole explicit `forall`-bound premise
(besides the abstract `order`; the `order_total/antisym/...` and `R` section
variables do not even appear — the proofs never use them); `Print
Assumptions credit_bound` / `credit_lower_bound` / `credit_upper_step` /
`same_stake_credit_diff_bound` all report "Closed under the global context" —
no `Admitted`/`Axiom` (per [[feedback-print-assumptions-section-pitfall]],
the Section Hypothesis discharges into the type, not a global axiom).

The empirical-validation subsections below (11.6 M model scenarios,
358K reachable runs, mainnet 10800-tick, proto TC_F02/TC_F02b/TC_C13)
were gathered against the *strict* `−S0 < c < S0` boundary and remain
valid — a fortiori evidence for the looser `c < 2·S0` ceiling.

**[SUPERSEDED — retained as history]** Status as of 2026-05-24 cont. 43
partie B: the Section [Hypothesis credit_bound] in `theories/SwrrSpec.v`
is no longer research-grade in substance.  A CLOSED-FORM EXTERNAL
DISCHARGE lives in `theories/DeltaInv.v` § 10.2 [credit_bound_discharged]
(Phase 10), taking [at_most_zero_case_T_globally st_entry] as the SOLE
explicit Prop precondition (boundary clause auto-discharged via § 9.6.2,
axiomfree at all D).  The Hypothesis remains syntactically a
`Hypothesis` (import direction forbids in-place replacement) but
callers instantiate it with `credit_bound_discharged`.  At D ≤ 3 under
[no_zero_stakes_at] + clean genesis, the composition with § 9.3
[at_most_zero_case_T_globally_at_D3_no_zero] gives a FULLY AXIOMFREE
discharge.  See cont. 43 partie B in STATUS.md §Current version.

- **Module**: `theories/SwrrSpec.v` Section `Hypothesis`
  ```
  credit_bound :
    forall st_entry st,
    is_valid_cycle_entry st_entry ->
    reachable_in_cycle st_entry st ->
    credit_bound_inv st.
  ```
  Surface: 2 quantified witnesses (`st_entry`, `st`), 2 preconditions
  (`is_valid_cycle_entry`, `reachable_in_cycle`).  Uniform in D — no
  per-D stratification (per
  [[feedback-d-stratification-non-converging]]).  Cross-reference:
  `SWRRSpec.tex` Lemma 3.1 (Credit bound).  Closed-form external
  discharge: `theories/DeltaInv.v` § 10.2 `credit_bound_discharged`.
- **Scenario goal**: every state reachable inside a cycle from a
  valid entry state (clean genesis + `stake_multiplicity_bound` +
  `max_stake_third_bound`, per STATUS.md §Trust root) satisfies the
  strict bilateral credit bound `−S0 < c_d < S0` for every
  delegate `d`.
- **Path / empirical validation**:
  - **Reachable sweep — strict bilateral `c_d = −S0` boundary**
    (working tree, `experiments/a2_sweep/credit_neg_s0_screen.ml`,
    pure OCaml).  Adversarial enumeration of ALL positive integer
    compositions of `S0`, from clean genesis, four tiebreaks
    (identity, reverse, parity-then-id, proto-style):
    - `D = 2`, `S0 ∈ [3, 200]`, 4·S0 ticks/scenario: **0 CEs**.
    - `D = 3`, `S0 ∈ [3, 200]`, 4·S0 ticks/scenario: **0 CEs**.
    - `D = 4`, `S0 ∈ [3, 80]`, 4·S0 ticks/scenario: **0 CEs**.
    Combined: **~11.6 M scenarios / 0 CEs** of the boundary
    `c_d = −S0` (equivalently `Δ_d = 1 ∧ r_d = 0`, the only gap
    between Phase 8's partial bilateral `c ∈ [−S0, S0)` and the
    strict bilateral `c ∈ (−S0, S0)`).
  - **Reachable sweep — original credit-bound CE search**
    (`experiments/a2_sweep/nodup_sweep_extended.ml`, 358K runs at
    `S0 ∈ [51, 80]`, `D ∈ [4, 13]`, five tiebreaks): 0 CEs once
    `[max_stake_third_bound]` filters the entry state.
  - **Mainnet sweep**: 10800-tick proto-style sweep on the live
    validator set reports 0 A2 events and `max |c| < S0`.
  - **Proto-side cycle-boundary check** (cont. 60, 2026-05-25,
    `test/test_swrr_proto_conformance.ml` TC_F02): bakes
    [tc_f02_n_extra_cycles = 10] cycle-ends on a 3-delegate
    distinct-stake genesis ([1M;2M;4M] tez), reads
    [Storage.Stake.Selected_distribution_for_cycle (crd + k)] and
    [Storage.Contract.SWRR_credit] for every delegate at each of
    11 boundary points [k ∈ {0, 1, ..., 10}].  Asserts strict
    `-S0 < credit < S0` at each.  **0 violations / 33 (cycle,
    delegate) checks** at the live proto layer.  Complements the
    model-layer 11.6 M scenarios with direct PROTO-LAYER empirical
    validation, closing the inferential gap that previously
    transferred via TC_C1 v1/v2/v3 + TC_C10a/b position-by-
    position conformance.
  - **Proto-side under-perturbation cycle-boundary check**
    (cont. 62, 2026-05-26,
    `test/test_swrr_proto_conformance.ml` TC_C13): runs one round
    of [active → deactivate → reactivate → deactivate → reactivate]
    on a D=3 [1M;2M;4M] tez bootstrap with the smallest-stake
    delegate as target.  Two deactivation periods (5 cycle-ends
    each, `Excluding [target]`) drive natural inactivity → reset
    by `reset_credit_for_deactivated_delegates`; two `Op.delegation`
    self-delegate reactivations route through `set_self_delegate`'s
    `Stake_storage.set_active` branch.  At 5 cycle boundaries
    (cycles 2, 7, 8, 13, 14): for every delegate in
    `Selected_distribution_for_cycle`, asserts strict `-S0 < credit
    < S0` and records `max(|c|)/S0` ratio.  **0 violations / 5
    cycle-boundary probes** under the deactivation/reactivation
    perturbation regime.  Ratio data: GLOBAL_MAX = 0.500 at the
    D=2 deactivation phase (cycle 13).  The D=2 phase asymmetric
    ratio matches `(D−1)/D = 1/2` numerically but with non-equal
    stakes — distinct from cont. 61's equal-stakes saturation
    mechanism.  Suggests an asymmetric-stakes ratio ceiling that
    depends on stake dispersion + D.  F-02 robust under
    deactivation-reset perturbations confirmed at the proto layer.
  - **Model-side intra-cycle check + ratio instrumentation**
    (cont. 61, 2026-05-26,
    `test/test_swrr_proto_conformance.ml` TC_F02b): drives
    [SwrrModel.tick] per step across 5 scenarios at D ∈ {3, 4}
    ([1M;2M;4M], [1M;2M;4M;8M], [1M;1M;1M], [1M;1M;1M;1M],
    [3M;1M;1M;1M] tez) for [n_cycles = 10] × R = 12 ticks per
    scenario.  Asserts strict `-S0 < credit < S0` at every
    post-tick state (= every state in [reachable_in_cycle]'s
    reflexive-transitive closure from cycle entry).  **0
    violations / 600 (cycle, tick, delegate) post-tick checks**
    at the model layer; transfers to the proto layer via the
    existing TC_C1 v1/v2/v3 + TC_C10a/b position-by-position
    model↔proto conformance.  Closes the intra-cycle
    inferential gap that TC_F02's docstring flagged ("intra-
    cycle states aren't directly observable from the proto").
    **Ratio instrumentation surface** (per-tick
    [max(|c|) / S0] tracked as `Z.t / Z.t`): equal-stakes
    scenarios saturate at exactly `(D−1)/D` on the first tick
    from clean genesis (D=3 → 0.666, D=4 → 0.750); asymmetric
    scenarios stay ≤ 0.466 in this sweep horizon.  GLOBAL_MAX
    in the cont. 61 sweep = 0.750 (equal-stakes D=4 scenario).
    The `(D−1)/D` ceiling is a candidate inductive-hypothesis
    strengthening worth probing in a follow-up wider sweep
    (high-skew is expected to push the ratio higher; a global
    structural ceiling below 1.0 is not yet established).
- **Impact**: INFO.  No production behaviour change: the shipped
  guarantee is the unconditional credit window `−S0 < c ≤ (D−1)·S0`
  plus exact-period fairness.  The stronger `c < 2·S0` was an
  over-claim and is FALSE; see the RESOLVED-NEGATIVE banner at the top
  of this §F-02.
- **Lens-1 reach**: Empirically validated on all reachable-from-
  genesis configurations in the swept ranges (11.6 M scenarios for
  the boundary clause; 358K for the original-shape conjecture; 1
  mainnet cycle).  No Lens-1 path to a violating state demonstrated.
- **Lens-3 enumeration**: §4.x Cycle invariants → Credit bound →
  Residual strict bilateral.
- **Lens-2 composition**: `credit_bound` is now an axiom-free lemma
  (the `−S0 < c ≤ (D−1)·S0` window), so it gates nothing.
  `P1_proportionality` and the reframed P3 (`selection_discrepancy_bound`)
  derive from it unconditionally; there is no Section precondition to
  inherit.
- **Status**: **RESOLVED-NEGATIVE** (2026-06-08).  `c < 2·S0` is FALSE
  under `max_stake_third` alone, and the entire framework built to close
  it was deleted (no compilable artifact remains).  The shipped guarantee
  is the unconditional `credit_bound` (`−S0 < c ≤ (D−1)·S0`) + exact-period
  fairness.  `Print Assumptions credit_bound` = "Closed under the global
  context"; the spec carries zero research-grade Section Hypotheses.  See
  the RESOLVED-NEGATIVE banner at the top of this §F-02 for the full record.

#### Discharge route via DeltaInv (Phase 7 → Phase 10)

`theories/DeltaInv.v` provides the closed-form discharge under the
[[feedback-d-stratification-non-converging]] rule.  As of cont. 43
partie B (2026-05-24), the chain is COMPOSITIONALLY axiomfree at
D ≤ 3 under [no_zero_stakes_at] and reduces to a SINGLE explicit
Prop precondition uniform-D:

1. **Phase 7 (axiomfree)** — definition + composition:
   ```
   Definition bracket_inv_delta_globally (st_entry : state) : Prop :=
     forall n, bracket_inv_delta_at n st_entry.

   Theorem credit_bound_inv_at_state_at_step_under_pred :
     forall n st_entry,
       wf_state st_entry ->
       (forall d', In d' st_entry -> d_credit d' = 0) ->
       bracket_inv_delta_globally st_entry ->
       credit_bound_inv (state_at_step order n st_entry).
   ```
   Reduces `credit_bound_inv` at every reachable state to a single
   uniform-D predicate `bracket_inv_delta_globally`.  Composes
   cleanly with SwrrSpec.v's `bracket_inv_implies_credit_bound`.
2. **Phase 8 (axiomfree at D ≤ 3 under `no_zero_stakes_at`)** —
   discharges the `Δ ≥ 0` half of `bracket_inv_delta_at`.  Combined
   with Phase 2.5's `Δ ≤ 1` (axiomfree, all D), this gives
   `Δ ∈ {0, 1}` at D ≤ 3 under `no_zero_stakes_at`, which through
   Phase 1's identity `c_d = r_d − Δ_d · S0` yields the **partial
   bilateral** `c_d ∈ [−S0, S0)`: strict upper, non-strict lower.
   See DeltaInv.v §8.9 / §8.10 (commit `b228500b5b`).
3. **Phase 9 partie A (axiomfree, cont. 43 partie A, commit
   `0ea46aef79`)** — refines Phase 7's monolithic
   `bracket_inv_delta_globally` predicate into two cleaner
   compositional [Prop] premises:
   ```
   Definition at_most_zero_case_T_globally (st_entry : state) : Prop :=
     forall n d, In d st_entry -> delta_d n st_entry (d_id d) >= 0.

   Definition at_most_zero_boundary_globally (st_entry : state) : Prop :=
     forall n d, In d st_entry ->
       ~ (delta_d n st_entry (d_id d) = 1
          /\ r_residue n st_entry (d_id d) = 0).
   ```
   Joint theorem `bracket_inv_delta_globally_under_two_preds` (§ 9.2)
   recovers `bracket_inv_delta_globally` from both Props + Phase 2.5.
   Lift theorem `at_most_zero_case_T_globally_at_D3_no_zero` (§ 9.3)
   discharges Prop 1 axiomfree at D ≤ 3 under `no_zero_stakes_at`.
   D = 2 axiomfree closure of Prop 2 in § 9.5 (no `no_zero_stakes_at`
   needed).
4. **Phase 9 partie B (axiomfree at all D, cont. 43 partie B)** —
   uniform-D closure of clause 3.  Re-examination of § 9.5 revealed
   the `length ≤ 2` hypothesis was introduced but never used in the
   proof body; the inductive argument is genuinely D-uniform (loser:
   IH + `wf_state` s_d ≥ 0; winner: `winner_credit_plus_stake_pos`
   axiomfree all-D under `sum_credits = 0`).  § 9.6 packages this
   as three new lemmas, all "Closed under the global context":
     * `credit_strict_lower` : strict `c_d > −S0` at every reachable
       state, AXIOMFREE, no D bound, no `no_zero_stakes_at`.
     * `at_most_zero_boundary_globally_axiomfree` : the boundary Prop
       discharged unconditionally via `credit_strict_lower` +
       `lookup_credit_via_delta`.
     * `at_most_zero_boundary_globally_at_D3_no_zero` : trivial
       weakening matching the cont. 43-B header naming.
   **Reconciliation with the prior "algebraic CEs at D ≥ 3" framing**:
   per [[feedback-invariant-reachability-vs-local]], the LOCAL single-
   tick form of clause 3 has CEs at D ≥ 3, but the GLOBAL reachability
   form from clean genesis does not.  The 11.6 M empirical sweep
   confirmed this empirically; § 9.6 confirms it formally.
5. **Phase 10 (axiomfree, cont. 43 partie B)** — closed-form external
   discharge of SwrrSpec.v's `Hypothesis credit_bound`.  Two new
   lemmas, both "Closed under the global context":
   ```
   Lemma reachable_in_cycle_implies_state_at_step :
     forall st_entry st,
       wf_state st_entry ->
       reachable_in_cycle order st_entry st ->
       exists n, st = state_at_step order n st_entry.

   Theorem credit_bound_discharged :
     forall st_entry,
       is_valid_cycle_entry order st_entry ->
       (forall d, In d st_entry -> d_credit d = 0) ->
       at_most_zero_case_T_globally st_entry ->
       forall st,
         reachable_in_cycle order st_entry st ->
         credit_bound_inv st.
   ```
   `credit_bound_discharged` matches the SwrrSpec.v Hypothesis
   signature modulo two new explicit preconditions: clean genesis at
   `st_entry` and the SOLE residual Prop
   `at_most_zero_case_T_globally`.  Boundary Prop auto-discharged
   inside the proof via § 9.6.2.  Callers instantiate the Section
   `Hypothesis credit_bound` with `credit_bound_discharged` composed
   with their Prop discharge.

**Closure surface after cont. 43 partie B.**  The research-grade
content of F-02 has shrunk from the full `credit_bound_inv` claim
(cont. 41 framing) to a single explicit Prop precondition:
`at_most_zero_case_T_globally st_entry` (equivalently: "every reachable
state from clean genesis has Δ ≥ 0 for every delegate" — clause 2
lower bound).  This Prop is itself axiomfree at D ≤ 3 under
`no_zero_stakes_at` via § 9.3.  Composition with `credit_bound_
discharged` yields a fully axiomfree `credit_bound_inv` at small D
under the no-zero-stakes hypothesis.  The UNIFORM-D axiomfree closure
of `at_most_zero_case_T_globally` remains open research; the empirical
sweep (`experiments/a2_sweep/credit_neg_s0_screen.ml`, 11.6 M scenarios
at D ∈ {2, 3, 4} from clean genesis) supplies 0 CEs across all swept
configurations.

#### Alternative Hypothesis surface via DeltaInv Phase 11 + Phase 12 (cont. 44)

Phase 11 (commit `6ed8222cbd`, 2026-05-25) introduces an alternative
single-state Hypothesis surface for `credit_bound_discharged`:

```
Definition at_most_one_above_threshold (st : state) : Prop :=
  forall d1 d2,
    In d1 st -> In d2 st ->
    d_credit d1 + d_stake d1 >= total_stake st ->
    d_credit d2 + d_stake d2 >= total_stake st ->
    d_id d1 = d_id d2.

Definition at_most_one_above_threshold_globally (st_entry : state) : Prop :=
  forall n, at_most_one_above_threshold (state_at_step order n st_entry).
```

Semantic content: "at every reachable state from clean genesis, at
most one delegate has `c + s ≥ S0`".  By `pick_winner_max` that
unique delegate (if any) is necessarily the tick winner.  Phase 11.4
proves axiomfree:

```
Theorem at_most_zero_case_T_globally_via_threshold :
  forall st_entry,
    wf_state st_entry ->
    (forall d, In d st_entry -> d_credit d = 0) ->
    at_most_one_above_threshold_globally st_entry ->
    at_most_zero_case_T_globally st_entry.
```

Phase 11.5 packages `credit_bound_discharged_via_threshold` —
composition with Phase 10.2 yielding `credit_bound_inv` directly
from the new Hypothesis.

Phase 12 (commit `04e964a510`, same day) closes the REVERSE direction
axiomfree (uniform in D, no `no_zero_stakes_at`, no `max_stake_third_
bound`):

```
Theorem at_most_zero_case_T_globally_implies_at_most_one : ...
Theorem at_most_one_above_threshold_globally_iff_at_most_zero_case_T : ...
```

The iff establishes that the two Hypothesis surfaces (Phase 9's
`at_most_zero_case_T_globally` and Phase 11's
`at_most_one_above_threshold_globally`) are STRICTLY EQUIVALENT
axiomfree under clean genesis + wf.  **Audit consequence**: the
choice of which Hypothesis to instantiate `credit_bound_discharged`
with is a pure presentation choice — formal closure cost is
identical between the two.  A future axiomfree closure of either
one axiomfree-discharges the other for free.

**Three closure angles for `at_most_one_above_threshold_globally`
ruled out analytically (cont. 44)**:
  - (a) stride_inv composition: the stride bound is satisfied by
        algebraically-consistent CE states; doesn't force K ≤ 1.
  - (b) Backward induction on trace: loser ratchet propagates the
        above-threshold set across ticks; IH at_most_one ∧ c<S0
        doesn't preserve.
  - (c) Sharper algebraic lb (m_0 / m_1c / m_1nc decomposition):
        gives `K ≤ m_1nc + 1`; combined with conservation Σ Δ +
        Σ r identity, K=2 at D=4 remains admissible.

CE documenting local-Lemma falsity: D=4, S0=10, stakes (3,3,3,1),
credits (8,8,-9,-7).  Satisfies wf + Σc=0 + B4 strict (`3·3<10`) +
C5 strict (`-9 > -10`) + stride_inv but violates
`at_most_one_above_threshold` (d_1, d_2 distinct above threshold).
Not reachable from clean genesis (Nemkovych incompatibility:
n ≡ 6 (mod 9) and n ≡ 3 (mod 9) simultaneously impossible).

All three angles bute on the same structural-reachability obstacle
identified for the original `at_most_zero_case_T_globally`.  Closing
either Hypothesis axiomfree uniform-D requires reachability content
equivalent to F-02.  Phase 11's audit advantage (single-state,
per-state-testable, semantically interpretable) comes "free" — strict
gain in presentation, zero formal cost.

#### Production monitor proposal

A run-time invariant monitor on Tezos baker nodes could observe
`|{d ∈ delegates : c_d + s_d ≥ S0}|` at every credit_increment
boundary and alert if it exceeds 1.  Baseline alert rate is zero
under current mainnet stake distribution; any non-zero observation
would flag an empirical refutation of the conjecture under live
conditions and trigger immediate forensic review.

#### History — F-02 narrow form (RETIRED 2026-05-24, commit `4f4318c6d6`)

Prior to the 2026-05-24 cleanup, the F-02 residual lived as a
Section Hypothesis `alpha_alpha_caseA_combinatorial_narrow`
(SwrrSpec.v) wrapped by a proven Lemma
`alpha_alpha_caseA_combinatorial`.  Relocation lineage: `Axiom`
(2026-05-21) → `Conjecture` (2026-05-22) → Section `Hypothesis`
(2026-05-22) → narrow Section `Hypothesis` + wrapping Lemma
(2026-05-23, W1+W2 wire-ups).  The narrow form baked in five
preconditions (n ≥ 1, h-1 inversion context `st_pre = state_at_step
(Nat.pred n) st_clean`, `tick st_pre = Some (w_prev, st)`,
named-three exclusion `w_prev ∉ {d_w_old, d_1_old, d_2_old}`,
case-B-at-(n-1) exclusion on `d_other_pre`) carved out by four
axiomfree Sub-Lemmas (`alpha_alpha_caseA_winner_residue_half_
bound`, `..._alpha_loser_not_prev_winner`, `..._winner_not_prev_
winner`, `alpha_alpha_caseA_d_other_caseB_arith`), with the residual
strict-bilateral content concentrated on the (α, α) case-A
sub-claim of the four bracket-origin pairs.

**Why retired** (cont. 41, 2026-05-24).  The DeltaInv chain
(Phase 2-7 axiomfree, Phase 8 axiomfree D ≤ 3 closure of `Δ ≥ 0`)
delivered the same uniform-D `credit_bound_inv` output through a
strictly cleaner research-grade surface — a single uniform-D
`bracket_inv_delta_globally` predicate instead of the F-02 narrow's
5-precondition wire-up.  The cleanup removed the narrow Hypothesis +
W1-W8 wirings + Path-α/β/γ analyses + strong_inv + `at_most_one_A2_
preservation` + the n = 2 case (c) closure + the combinatorial-fact
helpers + `tick_preserves_credit_bound_for_valid` + the OLD
`credit_bound` Theorem proof (commit `4f4318c6d6`, SwrrSpec.v
6515 → 1852 LoC, −4663 / −71.6%).  Hypothesis surface
post-cleanup: 7 Section Hypotheses, all uniform-D — `R_pos`,
4 `order_*`, `credit_bound` (this entry, replacing the narrow),
`no_consecutive_repeats` (F-03).

**Attempted closure angles for the narrow form** (recorded in
commit history; superseded by DeltaInv but useful as a record of
algebraic dead ends).  (1) `nia` + cross-residue + sum_credits —
no witness.  (2) Per-tick monotone Lyapunov screen over 12
candidates / 1219 scenarios — zero monotone winners; dynamics
quasi-periodic.  (3) C1+C2 triple cross-residue + winner-argmax —
53924 algebraically-valid D = 5 configurations (none reachable).
(4) Wins-counter / gcd-divisibility — canonical witness
k-consistent; gcd no exclusion.  (5) Step-(n-1) reachability
inversion + named-three exclusion (W1 wire-up).  (6) Sub-Lemma 4
d_other case-B exclusion (W2 wire-up).  Pre-cleanup detail of (1)
through (6) is preserved in pre-`4f4318c6d6` revisions of this
file and in `history/JOURNAL.md`.

### F-03 — Temporal dispersion (P3) — no-consecutive-repeats reachability conjecture

> ✅ **RESOLVED-NEGATIVE — branch (b) (2026-06-08, verify-before-proving complete).**
> The team's report is CONFIRMED on both the certified extraction
> (`SwrrModel.tick`) AND the real `Swrr_sampler.select_bakers_at_cycle_end`
> (recon vs stored `SWRR_credit` matches exactly — 0 mismatches): a delegate CAN
> win twice in a row, **strictly mid-period, with stake fraction far BELOW
> `S/3`, under the cap `3·s_max ≤ S0`**. Therefore:
> - **LaTeX P3 (`thm:dispersion`: consecutive ⟹ `s_i ≥ S/3`) is FALSE.** The
>   `S/3` figure has no basis; the true necessary condition is only
>   `s_i > S/(2·D)`.
> - **The `no_consecutive_repeats` Section Hypothesis is FALSE under its own
>   stated hypothesis** (`is_valid_cycle_entry` ⟹ `max_stake_third_bound`).
> - **`P3_dispersion`'s vacuous proof is INVALID** (it rests on the false
>   hypothesis). Same pattern as F-02 (an empirically-"validated" claim
>   falsified by a wider, proto-faithful sweep).
>
> **Decisive witnesses (smallest INTERIOR / mid-period, no period-wrap
> ambiguity; period = `S0/gcd(stakes)`):**
> - `stakes=[1;4;4;4;6]`, `S0=19`, `D=5`: delegate 4 (`s=6 < S0/3 = 6.33`)
>   wins ticks 10 & 11. Hand-verified orbit: `4,1,2,3,4,0,1,2,3,4,4,…`.
> - `stakes=[3;10;10;10;10;10;10;12]`, `S0=75`, `D=8`: delegate 7 (`s=12`,
>   `f = 0.16·S0`, `3·s = 36 < 75`) wins consecutively mid-period — confirmed
>   on the REAL `Swrr_sampler` (P3-witness pass).
> - `stakes=[30;30;30;30;1×18]`, `S0=138`, `D=22`: delegate (`s=30`,
>   `f = 0.217·S0`) wins consecutively mid-period on the real sampler
>   (adversarial pass).
>
> **Scale:** the certified-extraction sweep (`test/swrr_p3_screen.ml`, D∈[2,8],
> stakes∈[1,12], 125 957 configs, 2 tie-break orders) found **8 708 interior**
> consecutive-repeat events (all cap-satisfying); the proto probe
> (`test/swrr_proto_probe.ml`, real `Swrr_sampler`) reproduced them with
> 0 recon mismatches. The min interior repeater fraction is `≈ 0.16·S0`.
>
> **The old "0 repeats in 358 K runs" claim was VOID anyway** — it came from the
> hand-reimplemented `experiments/a2_sweep` harnesses quarantined/deleted in
> cont. 75 for SCREEN-FIDELITY violations; do NOT cite it.
>
> **Disposition (mirrors F-02 RESOLVED-NEGATIVE):** delete the false
> `no_consecutive_repeats` Hypothesis and the vacuous `P3_dispersion`; reframe
> LaTeX P3. Removing it leaves the spec with NO Section Hypotheses at all (the
> headline is then fully axiom-free / "Closed under the global context"
> end-to-end). The honest dispersion guarantee that survives is the provable
> `consecutive ⟹ s_i > S/(2·D)` (winner-argmax + sum-zero + `credit_bound`); see
> §Disposition below. The historical conjecture record is kept as the chronicle.

- **Module**: `theories/SwrrSpec.v` `no_consecutive_repeats` (declared
  as a Section `Hypothesis`, parallel to `credit_bound`).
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
- **Path (refutation)**: certified-extraction sweep
  `test/swrr_p3_screen.ml` (`SwrrModel.tick`; D∈[2,8], stakes∈[1,12],
  125 957 configs, 2 tie-break orders) finds **8 708 strictly-interior
  (mid-period) consecutive-repeat events, all cap-satisfying**, min
  repeater fraction `≈ 0.16·S0`; corroborated on the **real
  `Swrr_sampler.select_bakers_at_cycle_end`** by `test/swrr_proto_probe.ml`
  (Pass 5 "F-03 P3 witnesses" + adversarial pass) with **0 recon
  mismatches** against stored `SWRR_credit`.  Smallest hand-verified
  interior witness: `[1;4;4;4;6]`, S0=19, delegate 4 (`s=6 < S0/3 = 6.33`)
  wins ticks 10 & 11 — orbit `4,1,2,3,4,0,1,2,3,4,4,…`.
- **Impact**: INFO (corrects a spec over-claim; no production behaviour
  change).  Consecutive selection of the same baker is a normal,
  expected behaviour of SWRR — never a guarantee it provides (see
  Nemkovych grounding below).  SWRR's mandatory guarantees
  (proportionality, controlled variance, determinism) are unaffected.
- **Lens-1 reach**: reachable from clean genesis under
  `max_stake_third_bound`, mid-period — not an adversarial corner.
- **Lens-3 enumeration**: §4.x Cycle invariants → selection discrepancy.
- **Lens-2 composition**: same over-claim pattern as F-02 — an
  empirically-"validated" constant (`S/3`) refuted by a wider
  proto-faithful sweep; the honest bound is D-dependent.
- **Status**: **RESOLVED-NEGATIVE** (2026-06-08).  LaTeX P3 (`s_i ≥ S/3`)
  and the `no_consecutive_repeats` Section Hypothesis are both FALSE and
  were **deleted**.  `P3_dispersion` (vacuously derived from the false
  hypothesis) replaced by the proven, axiom-free
  **`selection_discrepancy_bound`** (`SwrrSpec.v`):
  `|k_i(n)·S − n·s_i| ≤ D·S` for every prefix `n` — the per-prefix form
  of `P1_proportionality`.  `Print Assumptions selection_discrepancy_bound`
  = "Closed under the global context".  Removing `no_consecutive_repeats`
  leaves the spec with **zero research-grade Section Hypotheses**.

#### Why P3-as-`s_i ≥ S/3` was never a theorem (Nemkovych grounding)

The `S/3` figure is **not** a property of the SWRR algorithm; it is an
over-formalisation of a *desirable, conditional, empirical* observation in
the source report (Nemkovych 2025, `~/Downloads/report_nemkovych.pdf`):

- The report's §1.2 goal list classifies "good spacing of blocks … *no
  consecutive blocks … if no delegate holds more than 1/3 of the total
  stake*" as **Desirable (nice-to-have)**, *not* Required.  The Required
  goals are Proportionality, Controlled variance, Determinism,
  Remove-randomness.  ⟸ this conditional is the origin of `S/3`.
- The report's method-comparison table lists SWRR as **"Allows same baker
  in a row: Not often"** — it explicitly *allows* consecutive selection.
  The hard no-consecutive guarantee belongs to the separate **SSSA**
  (Sorted Stride-Based) post-processor (stride + random offset), which
  Tezos does **not** deploy.
- The spec sharpened the report's contrapositive ("some delegate ≥ 1/3")
  to "the *repeater* ≥ 1/3", a second error; and the SWRR section's "they
  do not appear consecutively" was an empirical note from one test config
  (10 large + 50 small), not a theorem.

The genuine necessary condition for a consecutive win, derivable from
winner-argmax + sum-zero + the (now axiom-free) `credit_bound`, is only
`s_i > S/(2·D)` (half the average stake, D-dependent).  But the *meaningful*
temporal guarantee SWRR actually delivers is the **bounded selection
discrepancy** `|k_i(n) − n·s_i/S| ≤ D` (= the report's "controlled
variance"), which is exactly `selection_discrepancy_bound` — strictly more
informative than the weak `S/(2·D)` adjacency statement, and proven
axiom-free as a corollary of `nemkovych_structural_relation` + `credit_bound`.

#### Decision record

The team confirmed (2026-06-08) that **anti-consecutiveness was never an
intent of SWRR — proportional fairness is the only goal**.  Disposition
chosen accordingly: delete the false machinery, reframe P3 as the
discrepancy/variance bound, mirror F-02's RESOLVED-NEGATIVE pattern.

### F-04 — Σc² sub-level-set monotonicity reachability conjecture

- **Module**: formerly `theories/PhiABound.v` `sigma_csq_sublevel_set`
  (declared as a Section `Hypothesis`); gated the Option B parallel
  proof chain (`phi_a_bound`, `credit_bound_via_phi_a`,
  `P1_proportionality_via_phi_a`).  **REMOVED 2026-05-25 cont. 44** as
  refuted (R-02); PhiABound.v renamed to `SwrrInfra.v` after the dead
  chain + ~80% of the original PhiABound content was deleted, see
  `STATUS.md §History archive cont. 44` and §R-02 §Disposition.
- **Scenario goal**: Σc² has a sub-level-set monotonicity property
  in the high-energy regime.  Per-tick statement: **if the pre-tick
  state has `2·Σc² ≥ S0²` and satisfies `wf_state` + `max_stake_
  third_bound` + `sum_credits = 0`, then `Δ(Σc²) ≤ 0` on that
  tick**.  Combined with the unconditional jump bound
  `Σc²(post) ≤ 2·Σc²(pre) + 3·S0²` (`tick_sum_csquared_jump_bound`,
  axiom-free) this gives a global invariant `Σc² ≤ 4·S0²` on all
  reachable states from any valid cycle entry.
- **Path**: Empirical screen
  `experiments/a2_sweep/lyapunov_boundedness_screen.ml` (~340 LoC,
  520K scenarios × ~1200 ticks each = 624M ticks total) tabulates
  `Σc²/S0²` distribution across the screened parameter range.  The
  bucket `[0.50, 0.75)·S0²` shows avg-Δ = −34 (monotone decrease in
  this regime); the bucket `[2.00, ∞)·S0²` is EMPTY across all
  observed ticks.  Four Lyapunov candidates pass the sign test on
  this screen (Σc², Σ|c|, Φ_A itself, Σs·|c|); Σc² has the cleanest
  sub-level-set structure, motivating its choice for the formal
  closure path.
- **Impact**: INFO.  The Hypothesis gates the Option B proof chain
  (parallel to the F-02 W1/W2-narrowed `alpha_alpha_caseA_
  combinatorial_narrow` path, itself superseded by the uniform-D
  `credit_bound` Section Hypothesis 2026-05-24 cont. 41 — see §F-02
  History).  Both chains yield the same |c_d| bound (≤ 2·S0);
  Option B trades strictness for a structurally simpler residual.
  Production-deployment-blocking only if the Σc² bound itself is
  empirically violated, which the 624M-tick screen rules out on the
  tested distributions.
- **Lens-1 reach**: 624M ticks across `S0 ∈ [10, 150]`, `D ∈ [4, 8]`,
  identity + reverse tie-break orders, all distinct-stake partitions
  capped at 1000 per (S0, D) cell.  Zero observed violations of
  `Σc² ≤ 4·S0²`.  The bucket-distribution data (sub-level-set
  monotonicity in `[0.50, 0.75)·S0²`) is the structural evidence;
  the bucket-emptiness data (`Σc² ≥ 2·S0²` never observed) is the
  outcome evidence.
- **Lens-3 enumeration**: §4.y PhiABound — Σc² Lyapunov analysis →
  sub-level-set monotonicity → per-tick high-energy decrease.
- **Lens-2 composition**: Mathematically equivalent on the
  clean-genesis domain to the F-02 (α, α) case-A reachability
  content via the structural-reachability bridge: both encode the
  same win-count integrality + credit-stake anti-correlation that
  the algebraic axioms cannot derive.  The 2026-05-23 closure
  attempt from `wf_state + max_stake_third_bound + sum_credits = 0`
  alone (documented in PhiABound.v's comment block preceding the
  Hypothesis) showed the algebraic gap is ~14× loose via Cauchy–
  Schwarz on B = Σ c_d·s_d; reachable-state structural content
  (max_c concentration ≈ S0, credit-stake anti-correlation
  `B < 0` in high-Σc² states) is required.  Closing either F-02
  or F-04 effectively closes the other.
- **Status**: **REFUTED 2026-05-23** — `experiments/a2_sweep/
  sigma_csq_b_signcond_screen.ml` (per-tick conditional sweep,
  4166 trajectories / 333280 ticks, S0 ∈ [3, 30], D ∈ [2, 6],
  identity + reverse tiebreaks) finds 3561 (A)-violations at
  the `distinct_stakes` filter (~31% of 11350 high-regime ticks).
  Minimal CE: `S0=15, stakes=[1;2;3;4;5], n=8, identity` —
  pre-tick `Σc²=130` (≥ S0²/2 = 112.5), post-tick `Σc²=160`,
  Δ=+30.  Hand-verified via 8-tick trace from clean genesis.
  Threshold sweep on the same screen: raising the threshold to
  `Σc² ≥ S0²` still leaves 30 / 217 = ~14% violations; only
  the bucket `Σc² ≥ 1.5·S0²` is empirically empty, but no
  separate `Σc² ≤ 1.5·S0²` invariant has been proved (max
  observed `Σc²/S0² = 1.287`).  Hypothesis cannot be salvaged
  by threshold tightening at this precondition surface.  See
  §R-02 below for the full refutation record.

  **Implications for the project**.  The Option B closure chain
  (`phi_a_bound`, `credit_bound_via_phi_a`,
  `P1_proportionality_via_phi_a`, originally in `theories/PhiABound.v`)
  was gated on a Section Hypothesis with no satisfiable instance on
  reachable states beyond the trivial low-`Σc²` regime where the
  implication is vacuous.  All three theorems remained formally
  axiom-free (the Hypothesis is a universal precondition per
  `[[feedback-print-assumptions-section-pitfall]]`), but the
  precondition was empirically false on the production-relevant
  state space.  The original (α, α) chain via F-02
  `alpha_alpha_caseA_combinatorial_narrow` was unaffected at the
  time of this refutation (2026-05-23) and remained the primary
  `credit_bound` proof until it was itself superseded by the
  uniform-D `credit_bound` Section Hypothesis (2026-05-24 cont. 41
  — see §F-02 History).  The full dead PhiABound chain (Hypothesis
  + 12 gated theorems + B = sum_cross_cs infrastructure, ~770 LoC)
  was REMOVED 2026-05-25 cont. 44 along with the StrideInv parallel
  chain (F-05 path 1); the surviving axiom-free primitives were
  renamed PhiABound.v → SwrrInfra.v (697 → 265 LoC).  Current
  surface: see STATUS.md §State summary.

  Why the existing empirical evidence didn't catch this:
  `lyapunov_boundedness_screen.ml` (624M ticks) measured **avg-Δ
  per Σc²/S0² bucket**, not **per-tick max-Δ**.  The cited
  `[0.50, 0.75)·S0²` bucket avg-Δ = −34 was an average, not a
  uniform ∀-tick bound.  A `∀-tick` Hypothesis is refuted by a
  single CE; averages can mask that.  The closing-attempt
  comment block in PhiABound.v at lines 540–583 actually
  predicted this in May — it noted that closing the Hypothesis
  would require either `max_c ≈ S0` (concentration) or `B < 0`
  (anti-correlation) on reachable states, neither derivable
  from `wf_state + max_stake_third + sum_credits = 0` alone.
  The screen this morning made the structural-content gap
  explicit by surfacing CEs.

#### Why a Hypothesis and not a proof

The algebraic per-tick decomposition (`sum_csquared_post_tick_decomp`,
axiom-free)

    Δ(Σc²) = 2·B + Σs² − 2·S0·(c_w + s_w) + S0²

with the loosest AM-GM bound `2·B ≤ Σc² + Σs²`, the wf-state bound
`Σs² ≤ S0²`, and `winner_credit_plus_stake_pos` (c_w + s_w > 0) gives

    Δ ≤ Σc² + 2·Σs² + S0²  ≤  Σc² + 3·S0².

To get `Δ ≤ 0` in the regime `Σc² ≥ S0²/2`, the gap is

    c_w + s_w  ≥  S0/2 + Σs²/(2·S0).

Under `max_stake_third_bound` (Σs² ≤ S0²/3), this is `c_w + s_w ≥
2·S0/3 ≈ 0.667·S0`.  Current floors: `winner_credit_plus_stake_pos`
gives 0; the max-CIed floor (≈ S0/D) gives `S0/2` only at `D = 2`.
For `D ≥ 3` the gap remains.  Closing it requires structural
content equivalent to F-02's `(α, α)` case-A combinatorial fact
(win-count integrality, credit-stake anti-correlation).

#### Forward strategies

- **Per-tick floor closure.**  Prove a concentration floor
  `c_w + s_w ≥ 2·S0/3` on the argmax-c+s winner in reachable
  high-Σc² states.  Estimated 200–400 LoC if a uniform-D Lyapunov
  / pigeonhole argument closes; otherwise reduces to F-02-style
  bracket multi-case analysis.
- **Bridge to F-02.**  Establish formally that F-02 and F-04 are
  equivalent on the clean-genesis domain, then close whichever has
  the more tractable structural form.  The 2026-05-23 closure
  attempt argued the equivalence informally via Cauchy–Schwarz;
  formalising it would tighten the audit doc to a single residual.
- **Production monitor.**  Same shape as F-02 / F-03 monitors:
  observe `Σc²/S0²` on the live SWRR selected sequence;
  baseline alert rate is zero under current mainnet stake
  distribution.

### F-05 — Cycle-level periodicity at P = total_stake — CLOSED (covered-by-theorem)

> ✅ **CLOSED — covered-by-theorem (2026-06-09).** The periodicity FACT is
> proven axiom-free in `theories/SwrrSpec.v`:
> - `orbit_periodic_at_total_stake` — from a clean valid entry, every credit
>   returns to 0 after `S0 = total_stake` ticks;
> - `orbit_periodic_at_reduced_period` — the sharper instance at the orbit
>   period `R = S0/gcd(stakes)` (with `R | S0`);
> - `selected_count_exact_over_period` — each delegate is selected EXACTLY
>   `s_d/gcd` times over `R` (deviation 0 — the win-count form);
> - `orbit_returns_to_entry` / `orbit_returns_to_entry_reduced` (added
>   2026-06-09) — the LITERAL strongest form `state_at_step P st_entry =
>   st_entry` as a full LIST equality (not merely credit-wise), at `P = S0`
>   and at `P = R`. Provable because `tick` rewrites only the credit field
>   (`credit_increment` and the winner deduction are both `map`s that
>   preserve `d_id`/`d_stake` positionally), so all-credits-0 + a clean entry
>   recovers the entire state.
>
> All "Closed under the global context"; 0 admits. This matches F-05's exact
> empirical statement below (`state_at_step order S0 st_entry = st_entry` and
> "every delegate wins exactly `s_d` times in `S0` ticks").
>
> The two "closure-candidate paths" recorded below (stride-INV port;
> periodicity-proof to derive a NEW *credit* bound) are now **MOOT**: they
> aimed to use periodicity to recover a strict `|c_d| < S0` / `< 2·S0` credit
> bound, but F-02 is RESOLVED-NEGATIVE (no such constant bound exists; the
> shipped ceiling is the unconditional `(−S0, (D−1)·S0]`). Periodicity is
> valuable on its own (it IS the exact-period fairness guarantee), not as a
> route to the abandoned credit bound. The material below is retained as the
> historical record of how the property was reached.

- **Module**: SWRR `tick` / `state_at_step` dynamics; observation, not
  yet formally stated as a Rocq theorem.  Discovered 2026-05-23 while
  empirically screening cycle-level Lyapunov candidates as a follow-up
  to the F-04 refutation (R-02).
- **Scenario goal**: cycle-level structural property that, if formalised,
  would close a non-strict variant of `credit_bound` axiom-free (no
  research-grade Section Hypothesis), and that is the unique structural
  fact distinguishing SWRR-style proportional-share schedulers from
  generic credit-tracking lotteries.
- **Empirical statement** (verified across 1.1M cycle boundaries / 5
  tiebreaks / 0 CEs):

  **From clean genesis, the SWRR algorithm is periodic with period
  exactly `P = total_stake st_entry`**, i.e.
  `state_at_step order S0 st_entry = st_entry` whenever
  `clean_genesis_at st_entry`.  Equivalently: every delegate `d`
  wins exactly `s_d` times in `S0` consecutive ticks from clean
  genesis, regardless of the tiebreak `order` (provided it is a
  consistent total ordering on the delegate ids).

- **Path**: deterministic empirical observation by running `tick` from
  clean genesis under multiple tiebreaks.  See `experiments/a2_sweep/
  sigma_csq_cycle_screen.ml` (S0 ∈ [3, 30], D ∈ [2, 6], 4166
  trajectories, 1500 ticks each = ~6.2M total ticks across 5 period
  candidates) and `experiments/a2_sweep/sigma_csq_cycle_screen_
  extended.ml` (S0 ∈ [3, 100], D ∈ [2, 12], 50 randomly-sampled
  partitions per cell, 5 tiebreak orderings including the
  history-dependent `proto-style` transcribed from
  `experiments/a2_sweep/a2_sweep.ml`, 5*S0 ticks per trajectory).

  Combined coverage: **1.1M cycle boundaries checked / 0 violations**.

- **Impact**: INFO (open structural observation; not gating any current
  proof chain).  Potential to provide a new axiom-free non-strict
  credit bound (~50–70% probability per agent assessment) but cannot
  on its own derive the strict `|c_d| < S0` content of the production
  `credit_bound` chain.
- **Lens-1 reach**: 1.1M cycle boundaries across 5 tiebreaks
  (identity, reverse, parity-then-id, random-perm, proto-style
  history-dependent), S0 up to 100, D up to 12.  Proto-style is
  particularly important: it confirms the property is a feature of
  the algorithm, not just an artifact of the spec's static-totalisation
  abstraction.  The spec ↔ proto bridge is not at risk for this
  property.
- **Lens-3 enumeration**: cycle-level / amortized Lyapunov (originally
  proposed under §4.y PhiABound; PhiABound.v retired cont. 44 along
  with the Σc² Option B chain — see §R-02 §Disposition).
- **Lens-2 composition (literature)**: this is essentially the
  cycle-zero property of **Waldspurger & Weihl 1995** ("Stride
  Scheduling", MIT/LCS/TM-528) and **Nieh & Vaill 2001** ("VTRR:
  Virtual-Time Round-Robin", USENIX ATC) which explicitly states
  "At the end of the cycle, every counter is zero, meaning that
  for each client A, the number of quanta received during the
  cycle is exactly S_A."  The Waldspurger paper proves the
  **pairwise relative error bound** `|k_i·t_j − k_j·t_i| ≤ t_i + t_j`,
  but the absolute single-client lag is explicitly `O(n_c)`, not
  strict.  No prior Coq / Lean / Isabelle / F* formalization of
  stride scheduling has been found; SWRR would be the first.
- **Status**: **CLOSED — covered-by-theorem (2026-06-09)** by
  `orbit_periodic_at_total_stake` / `orbit_periodic_at_reduced_period` /
  `selected_count_exact_over_period` / `orbit_returns_to_entry`(`_reduced`),
  all axiom-free.  See the closure banner at the top of this §F-05.  The two
  formal closure-candidate paths recorded below are now MOOT (they targeted
  the abandoned strict credit bound; F-02 RESOLVED-NEGATIVE) and are retained
  as historical record:

  1. **Stride-INV port (~50–70%, ~3–4 sessions)**: in SWRR
     coordinates the Waldspurger pairwise invariant becomes
     `INV(st) := ∀ i j ∈ st, |c_i·s_j − c_j·s_i| ≤ S0·(s_i + s_j)`.
     Empirically holds on SWRR trajectories (sanity-checked at
     S0 ∈ [3, 30], D ∈ [2, 6], identity + reverse / 0 CEs).
     Per-step preservation requires a careful argmax-c+s argument
     plus Nemkovych + conservation — estimated 200–400 LoC of
     axiom-free Rocq.  Yields the non-strict, D-dependent bound
     `|c_d| ≤ (D−2)·s_d + S0`; under `max_stake_third` this is
     `≤ (D+1)·S0/3` (for D = 5: `≤ 2·S0`, matching the dead
     Option B chain's `credit_bound_via_phi_a` constant).
     Effectively a clean axiom-free replacement for the
     R-02-refuted Option B chain.

  2. **Periodicity proof (~5–15% direct; ~15–30% with auxiliary
     content)**: prove
     `state_at_step order (Z.to_nat (total_stake st_entry)) st_entry
     = st_entry` under `clean_genesis_at`.  By Nemkovych
     `c_d(S0) = S0·(s_d − k_d(S0))`, this is equivalent to
     `k_d(S0) = s_d` for all d, which under the relative-bound
     invariant + sum constraint is satisfied by both the desired
     `δ_d = 0` and by off-by-one perturbations like `δ_i = 1,
     δ_j = -1` (`|δ_i·s_j − δ_j·s_i| = s_i + s_j ≤ s_i + s_j` ✓).
     Empirically the off-by-one perturbations DON'T occur (k_d
     hits s_d exactly), but the relative invariant alone doesn't
     force this — additional structural content equivalent to F-02
     is required.

  Neither closure path yields the **strict** `|c_d| < S0`
  unconditionally; the strict bound (load-bearing for the spec's
  `credit_bound` Lemma 3.1) still requires F-02 content.

- **What this observation does NOT do**:
  - Does NOT bypass F-02 closure.  The Rocq sketch on 2026-05-23
    confirmed: a `swrr_periodicity` Lemma proved via the simple
    `credit_bound + Nemkovych at n = S0` route inherits F-02
    transitively.  A genuinely independent closure path would
    need to prove periodicity without using `credit_bound` first.
  - Does NOT provide the strict credit bound needed by the spec
    theorems (P1, P2, P3, P4).  Best available bound from
    stride-INV is `(D+1)·S0/3`, far looser than `< S0` strict.
- **Production monitor proposal**: same shape as F-02 / F-03
  monitors — observe `state_at_step S0` on live SWRR selected
  sequences; baseline alert rate is zero under current mainnet
  stake distribution (the property is a structural feature, not
  a stake-distribution-dependent one).
- **Cross-references**:
  - Refutation that motivated this observation: §R-02 above
    (F-04 per-tick form empirically false)
  - Original gating Hypothesis F-02 still primary for strict bound
  - Literature: Waldspurger & Weihl 1995 (MIT/LCS/TM-528); Nieh
    & Vaill 2001 (USENIX ATC)

- **Path 1 progress (2026-05-23 cont. 11)**:
  - Adversarial screen at
    `experiments/a2_sweep/stride_inv_screen.ml` extended the F-05
    first-pass sanity check to S0 ∈ [3, 100], D ∈ [2, 12], 5
    tiebreaks (incl. proto-style), per-tick check, 5·S0 ticks per
    trajectory.  Combined coverage: 223420 trajectories /
    **65 831 970 tick checks / 0 violations**.  Strict superset of
    the earlier (S0 ∈ [3, 30], D ∈ [2, 6], 2 tiebreaks) screen.
  - Rocq foundation at `theories/StrideInv.v` (~190 LoC, axiom-free):
    `stride_inv` predicate, `stride_inv_clean_genesis` (Qed),
    `stride_inv_from_clean_genesis_constructor` (Qed), plus 2 small
    helpers.  Detailed proof-strategy comment block lays out the
    per-tick preservation argument: credit-increment is cross-
    product-invariant, loser-loser pair preserves directly, winner-
    loser pair requires `pick_winner_max` + a sign-mixed lower
    bound `X ≥ −S0·s_w` from argmax on (c+s); upper bound is
    automatic from pre-INV.  Estimated 200–400 LoC across 5 sub-
    lemmas + 2 corollary theorems to land the full F-05 path 1.

- **Path 1 Rocq materialization RETIRED (2026-05-25 cont. 44)**:
  `theories/StrideInv.v` was deleted in its entirety (1166 LoC).
  Rationale: the full chain landed cont. 11–17 (`stride_inv_credit_
  increment`, `stride_inv_post_tick_*`, `tick_preserves_stride_inv`,
  `stride_inv_at_state_at_step`, `credit_bound_via_stride`,
  `P1_proportionality_via_stride`) was gated on a Section
  Hypothesis `stride_inv_credit_bound : ∀ st, is_valid_cycle_entry
  order st → credit_bound_inv st` which is LOGICALLY EQUIVALENT
  to F-02 `credit_bound` (per the StrideInv.v:82-88 comment).  So
  the chain provided no new research-grade content beyond F-02,
  while its conclusion (`|c_d| ≤ (D−2)·s_d + S0` non-strict) is
  strictly looser than DeltaInv Phase 10's `|c_d| < S0` strict.
  Net: redundant alternative path, removed for clarity.  The F-05
  cycle-periodicity STRUCTURAL OBSERVATION (this entry above)
  remains valid as an open problem; the Waldspurger pairwise
  invariant `INV(st) := ∀ i j, |c_i·s_j − c_j·s_i| ≤ S0·(s_i + s_j)`
  is still empirically validated (65.83 M tick checks / 0 violations)
  and could be re-materialized in Rocq if needed by a future closure
  attempt.  See `STATUS.md` cont. 44 §StrideInv cleanup.

### F-06 — Cycle-periodicity ruled out as a direct route to inner-cycle Δ ≥ 0

- **UPDATE cont. 76 (2026-05-30) — the periodicity FACT is now PROVEN
  axiom-free** (`theories/SwrrSpec.v::orbit_periodic_at_total_stake`):
  from a clean entry, after `S0 = total_stake` ticks every delegate has
  won exactly `s_d` times and all credits return to 0.  `Print
  Assumptions` → Closed; `Check` shows the discharged type carries only
  `order` (NOT `at_most_one_near2S0_inv`, NOT `R`).  It is a FREE
  corollary of the proven `credit_lower_bound` + integrality + win-count
  conservation (Nemkovych at n=S0 ⟹ `c_i = S0·(s_i−k_i)`; lower bound +
  integers ⟹ `k_i ≤ s_i`; `Σk_i = S0 = Σs_i` ⟹ all `k_i = s_i`).  So the
  cont. 44 framing "F-05/F-06 = same research grade as F-02" was WRONG —
  periodicity is strictly weaker and provable.  **What is UNCHANGED**:
  the ruling below still stands — periodicity is a boundary fact and does
  NOT discharge the inner-cycle bound / 2·S0 prize.  Its new value is as
  the finite-cyclic-word substrate for the balanced-words / Tijdeman
  route (`notes/F02_explanation_fr.md` §6.10/§6.12, §2.3.4 cont. 76).
- **Module**: DeltaInv chain.  Cont. 44 pre-attempt analysis (no code
  landed); recorded here so future Claude sessions don't re-propose
  the same route.
- **Candidate route**: use the F-05 empirical observation (`state_at_step
  order S0 st_entry = st_entry` from clean genesis, P = total_stake) as
  a Hypothesis to axiomfree-close the `at_most_zero_case_T_globally`
  Prop precondition gating `credit_bound_discharged` (DeltaInv §10).
  Specifically: under cycle-periodicity, every delegate wins exactly
  `s_d` times in `S0` ticks, which forces `Δ_d(S0) = 0` everywhere
  (boundary case); the hope was that this would propagate backward to
  `Δ_d(n) ≥ 0` for `n ∈ [0, S0]` (the inner-cycle range required by
  the discharge).
- **Why it doesn't work**: cycle-periodicity constrains the orbit's
  CLOSURE (the n = S0 boundary state) but NOT its INTERIOR.  A
  Hypothesis of the form `state_at_step S0 st_entry = st_entry` is
  satisfied by trajectories that take large interior excursions (Δ_d
  arbitrarily negative for `0 < n < S0`) before returning to clean
  genesis.  The boundary-only constraint cannot rule out inner-cycle
  Δ ≥ -1 violations algebraically.  Trade-off would be Hypothesis-for-
  Hypothesis of equivalent research grade: F-05 cycle-periodicity has
  the same structural-reachability content as F-02 / `at_most_zero_
  case_T_globally`, transposed to a boundary surface that doesn't
  axiomfree-discharge the inner-cycle Prop.
- **Impact**: INFO.  This rules out a candidate route, not a proof
  obligation.  The F-05 cycle-periodicity observation remains valid
  as an open structural property of SWRR (see §F-05); only the
  proposal to use it as a Hypothesis-surface for the DeltaInv
  discharge is rejected.
- **Cross-references**:
  - F-02 / `at_most_zero_case_T_globally` (still the primary
    research-grade content).
  - F-05 (the observation itself).
  - §R-02 (analogous failure mode at a different precondition
    surface).
- **Lesson captured**: a boundary-only Hypothesis (constrains
  `state_at_step P` for fixed P) cannot replace an inner-trajectory
  Hypothesis (constrains every reachable state) without additional
  structural content.

### F-07 — Per-cycle cache layer (cache index 4) not modelled by spec

- **Module**: `lib_protocol/swrr_sampler.ml:54-107` (`Swrr_selected_distribution` module).
- **Spec coverage**: unmodelled.  The spec's `precompute_cycle` outputs a list / `FallbackArray`; storage is treated as a flat key-value map (`Storage.Stake.Selected_bakers`).  No cache layer in the spec at all.
- **Branch**: the proto wraps storage with a `Cache_repr` cache at index 4 (`cache_swrr_selected_distribution_cycles`-bounded TTL).  Three operations:
    1. `init` (L74-79): writes BOTH storage AND cache atomically (cache size = 1 symbolic).
    2. `find` (L81-92): cache-first; on miss, falls through to storage and caches the result.
    3. `remove` (L101-106): invalidates cache then removes from storage (uses `remove`, no-op on missing).
  Plus the cache-fault handler `Cache_client.value_of_identifier` (L62-65) re-reads from storage when the cache is evicted (e.g., LRU eviction, cache budget pressure, restart).
- **Lens**: 3 (abstraction-boundary).
- **Scenario reach** *(provisional)*: VWS / OBS / GOV.  An adversary controlling cache budgets (governance-gated via `cache_swrr_selected_distribution_cycles`) could induce repeated cache misses, forcing storage reads on every `get_baker` call.  Performance, not correctness.
- **Lens-1 reach** *(2026-05-26)*: no reachable scenario surfaces a consensus-state effect.  Per-scenario walk-through:
    - **VWS** — a baker observing the wrong `get_baker` result via cache: NOT REACHABLE.  Cache fall-through to storage on miss is unconditional; any cache-vs-storage divergence at the moment of fall-through self-corrects (storage is the source of truth, cache is overwritten from it).
    - **OBS** — an RPC observer: not exposed to the cache layer.  RPC reads go through the storage interface (`Storage.Stake.Selected_bakers.get`), which is Merkle-hashed and consensus-determined.
    - **GOV** — an amendment author setting `cache_swrr_selected_distribution_cycles` to an unusually low value: forces more storage reads at `get_baker` call sites.  Performance impact only (each storage read is O(1) under the storage's indexed-context encoding); no correctness impact.
  At the **network level**: two honest nodes with different cache contents but identical storage return the same `get_baker` answer.  Cache divergence alone CANNOT affect consensus output.
- **Impact**: INFO.  Cache is transparent: any divergence between cache and storage would be observed at the moment of fall-through and corrected by re-reading from storage.  The cache discipline is "write-through on init, invalidate-on-remove, fault-on-miss" — no stale-cache window exists at the protocol-state level.  At the network level, two nodes with different cache contents but identical storage will return the same `get_baker` answer.  No reachable scenario where cache state affects consensus.
- **Mitigation proposal**: out-of-scope justification.  The cache is a performance affordance, not a consensus-state element; modelling it in the spec would inflate the state record without changing any spec theorem.  Closure: keep out-of-scope; conformance is via storage-level diff (TC_C1 v1/v2/v3 + TC_C10a/b) which exercises the cache implicitly (any cache-vs-storage drift would surface as a position-level mismatch).
- **Status**: **triaged 2026-05-26** (INFO; lens-1 verified no reachable scenario; cache is performance-transparent at protocol-state level — rationale per §Status enum "track-and-watch — depends on future protocol change").  Re-open when: a future amendment changes the cache discipline (e.g., write-back instead of write-through) or introduces a path where cache state is consulted independently of storage.

### F-08 — Mid-protocol feature-flag toggle creates SWRR_credit residue

- **Module**: `lib_protocol/delegate_sampler.ml:407-418` + `lib_protocol/delegate_cycles.ml:252-258`.
- **Spec coverage**: unmodelled.  The spec assumes `swrr_new_baker_lottery_enable` is statically true: `is_valid_cycle_entry` describes the state at which SWRR begins, with the implicit assumption that SWRR ran for every prior cycle (or `clean_genesis` if not).  No spec transition models a flag toggle.
- **Branch**: the proto branches on `Constants_storage.swrr_new_baker_lottery_enable ctxt` at two sites — `select_distribution_for_cycle` (line 407, the cycle-end compute dispatch) and `delegate_cycles.ml:253` (the deactivation-reset dispatch).  If the flag is ON for cycles `m..m+k`, OFF for cycles `m+k+1..m+k+l`, then ON again at cycle `m+k+l+1` (via two governance amendments), delegates carry `SWRR_credit` values frozen at the end of cycle `m+k`.  These stale credits influence the cycle-`m+k+l+1` selection — which is the spec's `is_valid_cycle_entry` state — but the spec's "clean genesis" model assumes zero credits at SWRR re-entry.
- **Lens**: 3 (abstraction-boundary).
- **Scenario reach** *(provisional)*: GOV.  An adversary in the governance role authoring a protocol amendment that toggles `swrr_new_baker_lottery_enable` could intentionally leave behind a credit residue favoring or disfavoring specific delegates.  Realised only via the governance pathway; not reachable from ordinary baker / delegator capabilities.
- **Lens-1 reach** *(2026-05-26)*: requires a coordinated **multi-amendment** sequence.  Per-pathway walk-through:
    - **Single amendment toggling OFF then ON in one operation**: NOT REACHABLE.  Tezos amendments are atomic; the `swrr_new_baker_lottery_enable` constant takes a single boolean value per amendment.  An amendment can flip it ON or OFF, but not both in a sequence within one amendment.
    - **Two amendments separated by ≥ 1 cycle (the minimum amendment cadence on mainnet is multi-month)**: REACHABLE in principle via Tezos governance.  The first amendment toggles SWRR OFF (or this is the natural state if SWRR was never enabled).  The second amendment toggles SWRR ON.  During the OFF period, `SWRR_credit` entries from any prior SWRR-on era persist (no transition resets them; only deactivation reset clears entries).  Reactivation reads these stale credits.
    - **Adversary capability needed for biasing**: the governance role must (a) author the OFF amendment in a way that leaves credits in a specific shape, OR (b) author the second amendment without a migration step that zeros `SWRR_credit`.  Both are visible in the amendment diff and subject to social review.
  **Adversary realism**: governance amendments go through a mainnet voting cycle with public review; a credit-biasing pattern in the migration code would be detectable by any reviewer reading the migration.  No covert exploit path.
  **Mitigation (already available)**: amendment authors that re-enable SWRR can include a one-line migration step `Storage.Contract.SWRR_credit.clear ctxt` or equivalent before activating the flag.  This is amendment-author discipline, not a proto-side patch.
- **Impact**: INFO.  Governance is a coordinated process with social review; an amendment that toggles SWRR with the intent of biasing credit state would be visible in the amendment diff.  Mitigation: if a future amendment turns SWRR off, a same-amendment cleanup of `Storage.Contract.SWRR_credit` (or a guarded re-init to zero on re-activation) closes this surface.  Out-of-scope under current single-toggle-at-activation deployment assumption.
- **Mitigation proposal**: defer-with-rationale.  Closure path: amendment-author discipline (zero `SWRR_credit` at re-activation in the amendment migration code).  `Remove when:` a second toggle is contemplated by a future amendment; at that point the spec needs an explicit `do_swrr_reset_all` transition.
- **Status**: **deferred-with-rationale 2026-05-26** (INFO; lens-1 confirmed governance-gated multi-amendment reachability; current deployment is single-toggle-at-activation; closure path = amendment-author discipline).  Re-open when: a second SWRR toggle is contemplated by a future amendment.

### F-09 — Migration bridge: SWRR-None → alias sampler fallback chain

- **Module**: `lib_protocol/delegate_sampler.ml:241-256` (`baking_rights_owner`).
- **Spec coverage**: unmodelled.  The spec's `get_baker` is total over the cycle's precomputed `Selected_bakers`: it always returns the entry at index `(pos + 3·round) mod R`.  No spec transition handles "data not found for this cycle".
- **Branch**: when `swrr_new_baker_lottery_enable` is ON but `Swrr_sampler.get_baker` returns `None` (cache miss + storage miss — e.g., the cycle was created BEFORE SWRR was enabled, so no `Selected_bakers` entry exists), `baking_rights_owner` falls back to `Random.owner ctxt level (Slot_repr.to_int slot)` — the legacy alias sampler.  The fallback path is exercised during the **migration bridge**: the activation cycle of an SWRR-enabling amendment + the `consensus_rights_delay` of cycles whose distribution was computed under alias before activation.
- **Lens**: 3 (abstraction-boundary).
- **Scenario reach** *(provisional)*: VWS / OBS at the migration moment.  All bakers and observers see the bridge cycles' selections via the alias sampler, not via SWRR.  Determinism (P2) is preserved at every cycle (each cycle is internally consistent), but the cross-cycle algorithm changes mid-stream.
- **Lens-1 reach** *(2026-05-26)*: migration-only; non-adversarial.  Per-scenario walk-through:
    - **VWS** during the bridge: receives baking selections via `Random.owner` (alias sampler) for cycles whose distribution was computed pre-activation.  Identical pre-activation behaviour; no observable change.  Bakers don't need to know whether they were selected via SWRR or alias — the API surface (`get_baker` returning a `consensus_pk option`) is uniform.
    - **OBS** querying baking rights via RPC: receives the alias-sampled answer for bridge cycles, then SWRR answers for post-bridge cycles.  Cross-cycle algorithm change is observable in the RPC trace IF the observer compares answers across the activation boundary; expected behaviour per the activation announcement.
    - **No adversary capability**: every node hitting the bridge fallback hits it deterministically based on `Selected_bakers` storage emptiness for the cycle.  No state an adversary could mutate to force a different fallback outcome (the cycle's `Seed_storage` + `Stake_storage.get_selected_distribution` data is consensus-determined).
  **Bridge horizon**: bounded by `consensus_rights_delay = 2` cycles on mainnet.  After cycle `activation + 2`, all `Selected_bakers` storage entries are populated by post-activation SWRR fires; the fallback path is no longer exercised.
  **Why not reachable by other scenario profiles**: DEL and INA have no direct `get_baker` API surface.  GOV controls the activation cycle itself, but choosing the activation cycle is not an "exploit" — it's the standard governance pathway.
- **Impact**: INFO.  Migration is a one-time event tied to protocol activation; bridge cycles are bounded by `consensus_rights_delay` (~2 cycles).  Spec covers post-bridge state (clean genesis); pre-bridge state is the alias sampler's domain (a different spec, out of this project's scope).  No reachable adversary capability changes selections during the bridge.
- **Mitigation proposal**: out-of-scope justification.  The bridge is documented in the proto-side `delegate_sampler.ml` comment block (L230-240 "Fallback chain: SWRR → Alias sampling") and naturally absent from the SWRR spec since it precedes `is_valid_cycle_entry`.  Closure: add a one-paragraph note to `SWRRSpec.tex` §Trust root explaining that the spec applies starting from the first cycle where SWRR was enabled at `cycle_end`; bridge cycles are out of scope.
- **Status**: **CLOSED 2026-05-26** (atomic; cont. 65 — `SWRRSpec.tex §Scope` itemize gained a third bullet "Activation boundary" explaining that the spec governs cycles starting from the first cycle whose round-0 sequence was produced by `precompute` at the preceding cycle-end; cycles before SWRR activation + the bridging cycles bounded by `consensus_rights_delay` are explicitly outside the spec's scope; the cross-algorithm transition is a one-time activation event not modelled here).  PDF rebuilt cleanly (7 pages, 0 errors).

### F-10 — Steady-state SWRR→alias fallback target is uninitialised (latent robustness, INFO)

- **Module**: `lib_protocol/delegate_sampler.ml:248-256` (`baking_rights_owner`
  fallback) + `:406-418` (`select_distribution_for_cycle` dispatch) +
  `:475-488` (`clear_outdated_sampling_data`).
- **Spec coverage**: unmodelled (proto-side sampler-dispatch chain; the SWRR
  spec models the algorithm, not the SWRR-vs-alias dispatch).
- **Branch**: when SWRR is enabled, `select_distribution_for_cycle` calls
  `Swrr_sampler.select_bakers_at_cycle_end` and does **NOT** initialise
  `Delegate_sampler_state` (only the alias `else` branch does, `:415`; the
  `:460-466` comment states this intentionally). So in **steady-state SWRR**
  the alias sampler state does not exist for SWRR-computed cycles. The
  `baking_rights_owner` fallback `None → Random.owner` (`:253`) reads
  `Delegate_sampler_state.get` (`:208`), which would raise `Missing_key` if
  ever reached for such a cycle.
- **Lens**: 3 (abstraction-boundary, proto-side).
- **Reachability analysis (verify-before-reporting, 2026-06-09 M5 security
  review)**: **NOT a reachable consensus halt.** `Selected_bakers` for a cycle
  is precomputed `consensus_rights_delay` cycles ahead
  (`select_new_distribution_at_cycle_end`, `:453-456`: `for_cycle = new_cycle
  + crd`) and retained for the preserved-cycles window, so in steady-state
  SWRR `get_baker` always finds data and returns `Some` — the fallback is
  never entered. The fallback IS entered only during the activation bridge
  (cycles computed under alias before the flag flip), where
  `Delegate_sampler_state` DOES exist and `Random.owner` succeeds (this is
  exactly the F-09 bridge mechanism). There is no reachable cycle that is
  simultaneously flag-on, missing `Selected_bakers`, and missing alias state.
- **Impact**: INFO. The docstring's "SWRR can be toggled on/off … without
  breaking consensus" (`:239-240`) is precise only at the toggle/migration
  boundary; in steady state the `None → Random.owner` branch is a latent
  double-fault (it would crash on `Missing_key` rather than recover) but is
  unreachable. Were a FUTURE change or storage corruption to make
  `Selected_bakers` absent for an active SWRR cycle, this branch would not
  provide the graceful recovery its presence implies. Pure proto-side
  robustness observation; the SWRR spec's guarantees are unaffected.
- **Adjacent observations from the same review** (all INFO/LOW, non-blocking):
    - **Determinism (consensus safety) — CONFIRMED SAFE (positive result).**
      `stakes_pk` is built from `get_stakes`' `~order:\`Sorted` fold over
      `Active_delegates_with_minimal_stake` (`:341-343`), so its order is a
      deterministic function of the sorted pkh set. The credit-lottery
      tie-break is order-sensitive but is fed a deterministically-ordered
      list ⇒ `Selected_bakers` is bit-identical across honest nodes. This is
      the load-bearing leader-selection safety property and it holds; it
      backstops the spec's abstract `≺_𝒟` oracle with a deterministic proto
      realisation.
    - **Cycle-end ordering — SAFE.** `update_activity` removes deactivated
      delegates from the active set BEFORE the `get_stakes` snapshot
      (`delegate_cycles.ml`), and `reset_credit_for_deactivated_delegates` is
      scoped to that list, so a deactivated delegate cannot appear in the next
      cycle's `stakes_pk`, and a stale credit cannot be carried for a delegate
      dropped from the set.
    - **`get_baker` index bounds — SAFE.** `cycle_position ∈ [0, blocks_per_cycle)`,
      `idx = (pos + 3·round) mod len`, array never empty; the only overflow
      concern (`3·round_int`) is a 32-bit-OCaml non-issue on the 64-bit target.
    - **SWRR_credit storage retention — LOW.** `clear_outdated_sampling_data`
      (`:475-488`) removes per-cycle `Selected_bakers` / sampler / stake-info /
      seed but NOT `Storage.Contract.SWRR_credit` (keyed by delegate, reset to
      0 on deactivation, never deleted). Growth is O(distinct delegates ever
      active), NOT O(cycles) — a minor per-contract retention, not unbounded
      cycle-keyed growth. Optional cleanup could purge entries for delegates
      long outside the active set.
    - **Deactivation/reactivation credit reset — INFO (intended design).**
      Resetting `SWRR_credit` to 0 on deactivation is the intended fair
      restart (TC_C6/C11/C13). Shedding a bounded credit debt requires
      `tolerated_inactivity_period` of forgone rewards — economically
      irrational; not a profitable attack.
- **Mitigation proposal**: out-of-scope justification (proto-side dispatch
  robustness, outside the SWRR spec boundary). Optional proto hardening:
  replace the `None → Random.owner` fallback with an explicit
  `Selected_bakers`-absent error for flag-on cycles past the bridge horizon,
  so a future regression surfaces as a clear error rather than a `Missing_key`
  double-fault. NOT required for the v0.1 spec lock.
- **Status**: **triaged (INFO, proto-side robustness; not reachable;
  out-of-spec-scope).** Surfaced + verified during the 2026-06-09 (M5)
  pre-lock security review. Does not block the v0.1 lock.

## Out-of-scope clusters

<!-- Findings that belong to a different formal project's scope.
For SWRR the expected out-of-scope cluster is composition with the staking
subsystem (delegate set + stake snapshot management).

### Cluster: depends on staking project

- F-NN — {summary}; closure path = via staking's bridge spec
  (analogous to SharesProtocol.v / AdaptiveIssuanceConforms.v)
-->

_(none yet)_

## Lens-2 composition triage

Cross-module attack paths composing two or more F-NN findings.
Grouped by consequence axis.  Impact-only entries; full-finding
format reserved for lens-3.

### Fairness paths

_(none yet — composition surface is shallow because SWRR is a single-
module algorithm; the open Hypotheses F-02 / F-03 dominate the
fairness attack surface, and they admit no demonstrated lens-1
realisation on mainnet stake distributions.)_

### Determinism paths

| ID | Path | Composes | Impact | Reach |
|---|---|---|---|---|
| C-01 | Mid-protocol flag toggle creates a window where one node has cached SWRR data for cycle `c` and another node has cleared it, leading to divergent `baking_rights_owner` resolution | F-07 + F-08 + F-09 | INFO | Governance-gated; mitigated by protocol-amendment activation-cycle discipline |

### Liveness paths

_(none — `get_baker` falls back to `Random.owner` on any `None`
path; no observed cycle where both SWRR returns `None` AND the
alias sampler state is unavailable.)_

## Modules walked

Tracker for resumability.  Each entry: module path + walk date +
findings surfaced + notes.

| Module | Walk date | Findings | Notes |
|---|---|---|---|
| `lib_protocol/swrr_sampler.ml` (299 LoC) + `.mli` (142 LoC) | 2026-05-26 (cont. 63) | F-07, F-08 (partial), F-09 (partial), trust-root cross-references | Public API: `select_bakers_at_cycle_end`, `get_baker`, `reset_credit_for_deactivated_delegates`, `remove_outdated_cycle`.  Private: `Swrr_selected_distribution` cache module.  Most branches already conformance-covered (TC_C1..C13, TC_F02, TC_F02b); novel gaps are at the cache + migration boundary. |
| `lib_protocol/delegate_cycles.ml` lines 230-279 (cycle_end orchestration) | 2026-05-26 (cont. 63) | F-08 (mid-protocol toggle reset gap) | Calls `Swrr_sampler.reset_credit_for_deactivated_delegates` under the flag-on branch (`delegate_cycles.ml:252-258`); calls `Delegate_sampler.select_new_distribution_at_cycle_end` for the next cycle's compute (line 268). |
| `lib_protocol/delegate_sampler.ml` lines 241-256 + 371-456 + 475-488 | 2026-05-26 (cont. 63) | F-09 (migration bridge fallback) | `baking_rights_owner` SWRR-then-alias fallback chain (L241-256); `select_distribution_for_cycle` flag dispatch (L406-419); `clear_outdated_sampling_data` cleanup orchestration (L475-488). |
| `lib_protocol/storage.ml` `Contract.SWRR_credit` (L392-402) + `Stake.Selected_bakers` (L1326-1336) + `Storage.mli` interfaces | 2026-05-26 (cont. 63) | (none new) | Both are `Indexed_context.Make_map`; `SWRR_credit` keyed by `Contract_repr.t` with `Z.t` value, `Selected_bakers` keyed by `Cycle_repr.t` with `Raw_context.consensus_pk FallbackArray.t` value.  No encoding-tax / migration-edge gap beyond F-07 (cache invalidation). |
| `lib_protocol/swrr_sampler.ml` (300 LoC) — **pre-lock staleness re-walk** | 2026-06-09 (M5) | (none new; verdicts confirmed current) | Lens-3 staleness re-verification before the v0.1 lock (`feedback_divergence_audit_workflow.md` §Pre-closure verdict re-verification). Every branch of the current module re-mapped: cache module L54-107 → F-07 (current); credit load + newcomer default-zero L140-145 → `is_valid_cycle_entry`/TC_C5; `assert false` on empty `stakes_pk` L158 → trust-root total-stake>0; `loop` credit-increment + first-in-list argmax + winner−S0 L173-219 → `tick` (Def 3.2-3.3), tie-break = abstract `≺_𝒟`; store + credit `add` L224-245 → `precompute_cycle`; `get_baker` `(pos+3·round) mod len` L265 → Def 3.4 (shift=3, trust-root ref EXACT); `get_baker` `None` L262 → F-08/F-09; `reset_credit_for_deactivated_delegates` L285-297 → Def 3.6 (TC_C6/C11); `remove_outdated_cycle` L299 → F-07 cache subsection. **No new abstraction-boundary gap; F-07/F-08/F-09 verdicts not stale; spec-modelled boundary table accurate against current code.** Module structurally unchanged since the cont. 63 walk. |

**Modules deferred** (out-of-scope for this walk, recorded for future):

- `lib_protocol/raw_context.ml` `consensus_pk` representation — read-only consumer of SWRR; no SWRR-specific branches.
- `lib_protocol/cache_repr.ml` — generic protocol cache primitive; SWRR-specific cache discipline lives in `Swrr_selected_distribution`.
- `lib_protocol/level_repr.ml`, `round_repr.ml` — input shapes for `get_baker`; conversions covered by trust root.

## Lens 1 — scenario-model summary

Per `policy/DIVERGENCE_POLICY.md §Three-lens framework`, lens-1 is
policy-mandated as a sub-phase before audit settlement.  This
section captures the lens-1 walk verdicts for the cont. 63 lens-3
findings.

### Walk date

2026-05-26 (cont. 64), seeded by cont. 63's lens-3 enumeration.

### Per-finding verdicts

| Finding | Provisional lens-3 reach | Lens-1 verdict | Status flip |
|---|---|---|---|
| F-07 | VWS / OBS / GOV → cache divergence | NOT REACHABLE.  Cache is fall-through-on-miss; storage is the source of truth; no adversary capability surfaces a consensus-state effect | open → **triaged** |
| F-08 | GOV → multi-amendment toggle | REACHABLE in principle via 2 amendments with ≥ 1 cycle separation, but governance-gated + visible in amendment diff + mitigation available via amendment-author discipline | open → **deferred-with-rationale** |
| F-09 | VWS / OBS at migration | REACHABLE non-adversarially during the bridge window (≤ `consensus_rights_delay` cycles after activation), but no adversary capability changes outcome; behaviour matches alias sampler's domain | **closed-atomic** (cont. 65 — `SWRRSpec.tex §Scope` activation-boundary bullet) |

### Audit-wide observation

No lens-1 walk surfaced a scenario with positive adversary reach.
The SWRR audit's structural narrowness (single algorithm, no
monetary value exchange, deterministic output) means most
abstraction-boundary gaps are either:

- **Performance affordances** (F-07 cache) — transparent to the
  protocol-state-level conformance proof and conformance-covered
  implicitly by storage-level diff tests.
- **Governance surfaces** (F-08 flag toggle) — gated by Tezos's
  amendment process; mitigation lives in the migration code, not
  the spec.
- **Migration boundaries** (F-09 bridge) — one-time events at
  protocol activation, naturally outside the spec's
  `is_valid_cycle_entry` domain.

The **reachability-keyed** open findings (F-02 `credit_bound`, F-03
`no_consecutive_repeats`, F-05 cycle periodicity) dominate the
remaining audit surface.  Each has been empirically validated at
millions-of-scenarios scale and is unfalsified on the mainnet
validator distribution; closure is research-grade Rocq work, not a
spec defect.

### Settlement check

Per `policy/DIVERGENCE_POLICY.md §Settled milestone`, the audit phase
settles when every in-scope finding has reached a terminal state.
Post cont. 64:

- F-01 closed-atomic ✅ terminal
- F-02 open Hypothesis (empirically validated, axiomfree at D ≤ 3) — research-grade; deferred-with-rationale per `Re-open when:` axiomfree uniform-D closure is contemplated
- F-03 open Hypothesis (empirically validated) — research-grade; same rationale as F-02
- F-04 refuted (R-02) ✅ terminal
- F-05 open structural observation (empirically validated; 65.83 M tick checks / 0 violations) — research-grade
- F-06 ruled-out route ✅ terminal (recorded for future sessions; not a closure obligation)
- F-07 triaged ✅ terminal
- F-08 deferred-with-rationale ✅ terminal
- F-09 closed-atomic ✅ terminal (cont. 65 — `SWRRSpec.tex §Scope` activation-boundary bullet; PDF rebuilt cleanly)

**Phase 7 audit walk settlement**: **FULLY SETTLED 2026-05-26 cont. 65**.
All lens-3 findings (F-07 triaged, F-08 deferred-with-rationale, F-09
closed-atomic) are in terminal state.  The research-grade Hypotheses
(F-02 `credit_bound`, F-03 `no_consecutive_repeats`, F-05 cycle
periodicity) are tracked separately as long-running open problems with
empirical validation, per `policy/DIVERGENCE_POLICY.md §Status enum`
"deferred-with-rationale" treatment.

## Refuted candidate properties

Candidate Hypotheses that were proposed during proof-engineering,
screened empirically, and refuted before adoption.  Recorded here so
future Claude sessions don't re-propose the same shape without
re-deriving the obstruction.  Per
`[[feedback-verify-property-before-proving]]` discipline: screening
must precede Hypothesis landing whenever the algebraic shape is
uncertain.

### R-01 — `stake_weighted_P1` (cumulative directional B ≤ 0)

- **Module**: `theories/PhiABound.v` (briefly added, then rolled
  back in the same session 2026-05-23).
- **Candidate Hypothesis (REFUTED)**:

  ```
  Hypothesis stake_weighted_P1 :
    forall st_entry n,
      wf_state st_entry ->
      max_stake_third_bound st_entry ->
      (forall d, In d st_entry -> d_credit d = 0) ->
      total_stake st_entry * stake_weighted_wins n st_entry
      >= Z.of_nat n * sum_sq_stakes st_entry.
  ```

  Reading: `S0 · W(n) ≥ n · Σs²` on every reachable state from
  clean genesis under `max_stake_third_bound`, where
  `W(n) = stake_weighted_wins order n st_entry` (sum of winner
  stakes over `n` ticks).
- **Motivation at the time**: equivalent via `sum_cross_cs_nemkovych`
  to `B(state_at_step n st_entry) ≤ 0`, i.e., the cumulative form
  of the per-tick `sigma_csq_sublevel_set` (F-04).  If true, it
  would have provided a parallel closure path for the Σc² Lyapunov
  programme by stake-weighting the existing P1 bound.
- **Screening setup**:
  `experiments/a2_sweep/stake_weighted_p1_screen.ml` (250 LoC,
  pure OCaml — no extracted-model dependency).  Adversarial sweep
  `S0 ∈ [3, 30]` × `D ∈ [2, 6]` × all stake multisets summing to
  S0 × {identity, reverse} tiebreak × `n ∈ [1, 80]`.  Total 4166
  trajectories / 333280 ticks.
- **Result — refuted at every available precondition surface**:

  | Precondition | Partitions pass | Violations / 333280 ticks |
  |---|---|---|
  | `max_stake_third_bound` | 2083 | 172707 (~52%) |
  | `stake_multiplicity_bound` | 475 | 37307 (~22%) |
  | `distinct_stakes` | 137 | **10783 (~9.7%)** |

  Minimal counterexample at the strongest precondition:
  `S0 = 15`, `s = (1, 2, 3, 4, 5)`, `n = 4`, identity tiebreak.
  Trace from clean genesis `c = (0, 0, 0, 0, 0)`:

  ```
  tick 1:  CI → c = (1, 2, 3, 4, 5);   argmax = d_4 (s=5);  deduct: c = (1, 2, 3, 4, -10)
  tick 2:  CI → c = (2, 4, 6, 8, -5);  argmax = d_3 (s=4);  deduct: c = (2, 4, 6, -7, -5)
  tick 3:  CI → c = (3, 6, 9, -3, 0);  argmax = d_2 (s=3);  deduct: c = (3, 6, -6, -3, 0)
  tick 4:  CI → c = (4, 8, -3, 1, 5);  argmax = d_1 (s=2);  deduct: c = (4, -7, -3, 1, 5)
  ```

  Winners are `d_4, d_3, d_2, d_1` (descending-stake order under
  identity tiebreak from clean genesis).  `W(4) = 5 + 4 + 3 + 2 =
  14`, so `S0·W(4) = 210 < 220 = n·Σs²` (gap 10).  The
  lowest-stake delegate `d_0` (s=1) has not yet won by tick 4,
  creating the transient stake-weighted deficit.  By tick 5 `d_0`
  wins and the gap narrows but does not close uniformly.
- **Structural reading**: B(n) := n·Σs² − S0·W(n) is NOT
  sign-controlled on reachable trajectories.  It oscillates around
  0, bounded in MAGNITUDE by `√2·S0²` (Cauchy–Schwarz on the
  empirical Σc² ≤ 2·S0² bound from F-04's screen).  Any cumulative
  directional Lyapunov-style claim on B is structurally wrong on
  SWRR; only a magnitude bound holds.
- **Why this matters for F-04**: rules out a tempting closure
  path for `sigma_csq_sublevel_set`.  Future closure attempts
  must NOT route through "prove cumulative B ≤ 0".  Either attack
  the per-tick form directly (the F-04 statement itself) or find
  a different structural invariant.  Magnitude-bound formulations
  (e.g., `|B(n)| ≤ √2·S0²`) are EMPIRICALLY supported but do not
  by themselves close `sigma_csq_sublevel_set` since the per-tick
  decomposition needs sign-information on B, not magnitude.
- **Disposition**: rolled back in commits
  - `3debfd0137` Proto/Formal/SWRR: stake_weighted_wins per-delegate
    infrastructure (the A1 helpers retained — they're axiom-free
    and independently useful).
  - `4693655cf6` Proto/Formal/SWRR/methodology: stake_weighted_P1
    refutation screen (the screener kept as evidence artifact).
- **Lesson captured**: this entry exists because the Hypothesis
  was added BEFORE the screen, in violation of
  `[[feedback-verify-property-before-proving]]`.  Future Direction-A-
  shaped proposals (cumulative cross-term bounds with sign control)
  must be screened before being committed as Section Hypotheses.

### R-02 — `sigma_csq_sublevel_set` (per-tick Σc² monotonicity in high regime)

- **Module**: formerly `theories/PhiABound.v` Section Hypothesis
  `sigma_csq_sublevel_set` (originally landed 2026-05-23 PhiABound
  Option B; declared as the per-tick form to bypass the cumulative
  R-01 obstruction; empirically refuted same week 2026-05-23 by
  the per-tick screen).  **REMOVED 2026-05-25 cont. 44** along with
  the 12 gated theorems + B = sum_cross_cs infrastructure
  (commit `8f6e5f7989`).  See §Disposition below.
- **Candidate Hypothesis (REFUTED)**:

  ```
  Hypothesis sigma_csq_sublevel_set :
    forall (st : state) (w : delegate) (st' : state),
      wf_state st ->
      max_stake_third_bound st ->
      sum_credits st = 0 ->
      2 * sum_csquared st >= total_stake st * total_stake st ->
      tick order st = Some (w, st') ->
      sum_csquared st' <= sum_csquared st.
  ```

  Reading: at any reachable state with `Σc² ≥ S0²/2`, the next
  tick does not increase `Σc²`.
- **Motivation at the time**: deemed structurally simpler than the
  F-02 `alpha_alpha_caseA_combinatorial_narrow` Hypothesis (per-tick
  conditional vs h-1 inversion + 4-way combinatorial), and
  empirically supported by the `lyapunov_boundedness_screen.ml`
  bucket-distribution data (avg-Δ = −34 in `[0.50, 0.75)·S0²`,
  bucket `[2.00, ∞)·S0²` empty).  Provided the only known
  axiom-free-modulo-this-Hypothesis derivation of the Option B
  chain (`phi_a_bound ≤ 4·S0`, `credit_bound_via_phi_a |c_d| ≤
  2·S0`, `P1_proportionality_via_phi_a K=4`).
- **Screening setup**:
  `experiments/a2_sweep/sigma_csq_b_signcond_screen.ml` (293 LoC,
  pure OCaml).  Adversarial sweep S0 ∈ [3, 30] × D ∈ [2, 6] ×
  all stake multisets × identity/reverse tiebreak × n ∈ [1, 80] =
  4166 trajectories / 333280 ticks.  Two independent signals at
  every reachable pre-tick state where `2·Σc² ≥ S0²`:
  (A) F-04 itself — does `Δ(Σc²) ≤ 0` hold?
  (B) In-file closure-target intermediary — does `B(st) ≤ 0` hold?
- **Result — refuted at every available precondition surface**:

  | Precondition | High-regime ticks | (A) F-04 viol Δ>0 | (B) B>0 viol |
  |---|---|---|---|
  | `max_stake_third` | 223709 | 79440 (~36%) | 125064 (~56%) |
  | `multiplicity_bound` | 48736 | 17628 (~36%) | 25227 (~52%) |
  | `distinct_stakes` | 11350 | **3561 (~31%)** | 6006 (~53%) |

  Minimal CE at the strongest precondition (`distinct_stakes`):
  `S0=15, stakes=[1;2;3;4;5], n=8, identity tiebreak`.  Trace
  from clean genesis:

  ```
  tick 1:  CI → c = (1, 2, 3, 4, 5);   winner d_4;  c = (1, 2, 3, 4, -10)
  tick 2:  CI → c = (2, 4, 6, 8, -5);  winner d_3;  c = (2, 4, 6, -7, -5)
  tick 3:  CI → c = (3, 6, 9, -3, 0);  winner d_2;  c = (3, 6, -6, -3, 0)
  tick 4:  CI → c = (4, 8, -3, 1, 5);  winner d_1;  c = (4, -7, -3, 1, 5)
  tick 5:  CI → c = (5, -5, 0, 5, 10); winner d_4;  c = (5, -5, 0, 5, -5)
  tick 6:  CI → c = (6, -3, 3, 9, 0);  winner d_3;  c = (6, -3, 3, -6, 0)
  tick 7:  CI → c = (7, -1, 6, -2, 5); winner d_0;  c = (-8, -1, 6, -2, 5)
  ```

  At pre-tick-8 state `c = (-8, -1, 6, -2, 5)` (Σc² = 130 ≥ 112.5
  = S0²/2 ✓, B = +25), tick 8 fires: CI → `c = (-7, 1, 9, 2, 10)`,
  winner d_4 (max CIed = 10), deduct → `c = (-7, 1, 9, 2, -5)`,
  Σc²(post) = 49 + 1 + 81 + 4 + 25 = 160.  **Δ = +30**, refuting
  the Hypothesis.

  Threshold sweep (same screen, distinct_stakes filter, max Σc²
  observed `1082` ⟹ `Σc²/S0² = 1.287`):

  | Threshold K | High ticks | (A) viol | (B) viol |
  |---|---|---|---|
  | `Σc² ≥ 0.50 · S0²` (current) | 11350 | 3561 (~31%) | 6006 |
  | `Σc² ≥ 0.75 · S0²` | 909 | 86 (~9.5%) | 646 |
  | `Σc² ≥ 1.00 · S0²` | 217 | 30 (~14%) | 152 |
  | `Σc² ≥ 1.50 · S0²` | 0 | 0 | 0 |
  | `Σc² ≥ 2.00 · S0²` | 0 | 0 | 0 |

  Raising the threshold does not salvage F-04: violations persist
  at every threshold up to `Σc² ≥ S0²`.  The bucket becomes empty
  only at `K ≥ 1.5·S0²` but no separate `Σc² ≤ 1.5·S0²` invariant
  is available (max observed `Σc²/S0² = 1.287`).
- **Structural reading**: the algebraic per-tick decomposition
  `Δ(Σc²) = 2·B + Σs² − 2·S0·(c_w + s_w) + S0²`
  (axiom-free, `sum_csquared_post_tick_decomp` in PhiABound.v)
  needs **either** `B ≤ 0` (anti-correlation) **or** a
  concentration floor `c_w + s_w ≥ 2·S0/3` to give `Δ ≤ 0` under
  `max_stake_third`.  The screen's (B) signal shows the per-tick
  conditional `B ≤ 0 ⟸ 2·Σc² ≥ S0²` is empirically false (6006
  CEs at distinct_stakes).  The concentration floor under
  averaging alone gives only `c_w + s_w ≥ S0/D`, insufficient for
  D ≥ 3.  Closing F-04 requires structural content beyond
  `wf_state + max_stake_third + sum_credits = 0` — equivalent to
  the win-count integrality / credit-stake anti-correlation
  content of F-02.  The earlier informal claim that F-04 was a
  "structurally simpler relocation" of F-02's content was
  empirically falsified at this screen.
- **Why this matters for F-04**: definitive refutation.  Future
  closure attempts on `Σc²` Lyapunov should NOT route through
  per-tick monotonicity at this threshold.  The cycle-level
  framing is recorded as the open structural observation §F-05
  (state returns to clean genesis at `state_at_step S0` from
  clean-genesis entries — Waldspurger stride scheduling
  literature) with its own honest probability landscape.
- **Disposition (RESOLVED 2026-05-25 cont. 44, commit `8f6e5f7989`)**:
  full removal of the Section Hypothesis + 12 gated theorems +
  B = sum_cross_cs infrastructure (PhiABound.v 1467 → 697 LoC, −770).
  Surviving axiom-free primitives were preserved through the
  PhiABound.v → SwrrInfra.v rename (commit `d61838ab25`, 697 → 265,
  −432), keeping `winner_credit_plus_stake_pos`,
  `lookup_credit_state_at_step_clean`, `lookup_stake_state_at_step`,
  `d_stake_le_total`, `wf_state_stakes_nonneg`, `stake_weighted_wins`
  + `win_count` + helpers.  Total cont. 44 reduction across PhiABound
  + StrideInv cleanups: −1936 LoC (with axiomfree gain via DeltaInv
  Phase 11 + 12 iff).  See `STATUS.md §History archive cont. 44`.
- **Lesson captured**: avg-Δ in a Σc²/S0² bucket is NOT a
  sufficient signal for a `∀-tick` monotonicity Hypothesis — the
  Hypothesis statement is a universal claim, and even one CE
  refutes it.  Per-tick max-Δ (or `∃-tick` violation count) is
  the right empirical signal for `∀-tick` Hypotheses, and must
  be added to the screening template before any future
  Hypothesis of this shape is landed.
