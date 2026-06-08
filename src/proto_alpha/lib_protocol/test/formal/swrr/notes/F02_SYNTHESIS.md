# F-02 credit-upper-bound — consolidated bilan, P API, confidence argument

> **⚠️ CORRECTION (cont. 100, 2026-06-04) — the confidence argument below is
> WEAKENED: `at_most_one_near2S0` / `gate = 0` is FALSE under `max_stake_third`
> alone.** Counterexample, verified on the real `tick` AND proto `tick_mtf`
> from clean genesis (`Σc = 0`): the multi-cluster ladder
> `(1,10,100,1000,10000,100000) ×5` (`D = 30`, `3·s_max ≤ S₀`) reaches
> `c = 2.045·S₀` with two delegates at `c+s ≥ 2·S₀` (witness:
> `notes/witness6b.v`, ladder `notes/skew_check.v`/`ladder.v`; ratio climbs
> `1.47/1.67/1.85/2.05` over 3/4/5/6 strata). So the "5-layer + screens ⟹
> gate=0" rows below (esp. table row 1) held only because the sweep space
> excluded such clusters (the retired multiplicity bound did). The empirical
> fallback for `D≥6` is therefore NOT sound under the per-delegate cap alone;
> the correct precondition for `c<2·S₀` is reopened (the danger is multi-scale
> equal-stake clusters, not multiplicity per se). Axiom-free results
> (lower bound, `_at_D5`, periodicity, `optimal_le_S0`, `(D−1)·S₀`) stand.
> See `../STATUS.md` Trust root + `SwrrSpec.v:72`.

**Status:** F-02 PARKED behind the empirical Hypothesis (fallback endorsed,
**but see the cont. 100 correction above** — the empirical basis is refuted
under `max_stake_third` alone).
This document is the single authoritative synthesis of every closure attempt
(cont. 60–95), the modular P interface, and the confidence case for the fallback.
For the proof-backed working map see `P_CHARACTERIZATION.md`; for the
cont.-by-cont. chronicle see `DYNAMICAL_ATTACK.md`; for the live snapshot see
`../STATUS.md`. Build: `PATH=$HOME/.opam/rocq/bin:$PATH make` (5 theories GREEN).

---

## 0. The target, in one line

`credit_upper_bound` : on every reachable state, every delegate has
`c < 2·S₀` (abstract static tie-break order; `S₀ = total_stake`).

- The **lower** half `−S₀ < c` (`credit_lower_bound`) is PROVEN, axiom-free,
  from conservation. The **upper** half is the open content.
- By the cont. 84 equivalence (`max_credit_step_iff_at_most_one`,
  `losers_below_iff_at_most_one`) the upper half is provably EQUIVALENT to the
  single phantom predicate

  > **P := `at_most_one_near2S0`** — at most one delegate ever has `c + s ≥ 2·S₀`.

  via the sharp recurrence `M' = max(P¹ − S₀, P²)` (`tick_max_credit_recurrence`),
  where `P¹ ≥ P²` are the top two augmented credits `c+s`. The winner branch
  `P¹ − S₀ < 2·S₀` is FREE under the cap (`max_credit_step_winner_free`); the
  entire residual difficulty is the one inequality **`P²(n) < 2·S₀`**.
- PROVEN unconditional for `D ≤ 5` (`credit_upper_bound_at_D5`). Open for `D ≥ 6`.

**Reachability matters.** P is FALSE as a single-tick-local invariant (admissible
non-reachable states violate it — CE3 below); it holds only on the
reachable-from-clean-genesis set. So any proof must be trajectory-level. This is
the crux, established machine-checked, not conjectured.

---

## Part I — Bilan of every attempt

Two columns decide a candidate `Q`: **sufficient?** (`Q ⟹ P`, ideally provable)
and **true on reachable?** (does `Q` actually hold). A closing candidate needs
BOTH plus a trajectory-discharge of `Q`. The recurring failure mode: sufficient
forms are false / harder-than-goal / not-closed; true forms are insufficient.

### I.A — SUFFICIENT candidates (each `Q ⟹ P` is a theorem; discharge is the issue)

| # | candidate `Q` (formula) | `Q ⟹ P` | true on reachable? | why it does NOT close | ref |
|---|---|---|---|---|---|
| 1 | **P itself** `#{d : c_d + s_d ≥ 2·S₀} ≤ 1` | by def | YES (gate `=0`, 5-layer + `D≤5000` screens) | discharge for `D≥6` is the open Hypothesis | `at_most_one_near2S0_inv` |
| 2 | `P² < 2·S₀` (2nd-highest `c+s`) | `losers_below_iff_at_most_one` (IFF) | YES | identical to #1 (equivalent form) | cont. 84 |
| 3 | `c + 2s` rung: `#{d : c_d + 2·s_d ≥ ...} ≤ 1` | `credit_upper_bound_via_phantom` | — | **HARDER than the goal** (the `2s` margin is bigger than `s`) | §4, cont. 79 |
| 4 | `bounded_gap G` + cap `G·s ≤ S₀` (max inter-win gap ≤ `G`) | `bounded_gap_credit_upper` | **NO true reachable instance** (the needed `G` is violated) | gap reaches `~2S₀/s` | §4, cont. 82 |
| 5 | `length ≤ 5` | `at_most_one_near2S0_at_D5` | YES for `D≤5` | only covers `D≤5` (PROVEN there, unconditional) | `credit_upper_bound_at_D5` |
| 6 | `P¹ + P² < 3·S₀` (top-two `c+s`) | elementary (`2P² ≤ P¹+P² < 3S₀ ⟹ P² < 1.5S₀`) | **YES, with margin** (sup `≈ 2.27·S₀`) | **NOT closed in `(P¹,P²)`** — the new top-two depends on `P³,P⁴,…` (whole-profile) | §4.1/§5.1, cont. 86 |
| 7 | excess potential `Φ = Σ_d max(0, (c_d+s_d) − S₀) < 2·S₀` | `Φ<2S₀ ⟹ P` | YES (`maxΦ ≈ 0.33·S₀`, 6× margin) | **NOT Lyapunov** — oscillates, single-tick `ΔΦ⁺ ≈ +0.3·S₀` | §5 row, cont. 91 |
| 8 | achievability `opt ≤ S₀` + competitive `c < S₀ + opt` | `credit_upper_bound_via_competitive` | `opt≤S₀` PROVEN (`optimal_le_S0`) | premise (ii) is the goal at `opt=S₀` (circular) / **harder-than-goal** at tight `opt` | §7.2, cont. 89 |

### I.B — INSUFFICIENT or FALSE candidates (with the machine-checked counterexample)

| candidate `Q` (formula) | verdict | counterexample / witness | ref |
|---|---|---|---|
| single-tick-local `P` (assume `P(st)`, prove `P(tick st)`) | **insufficient** (not tick-inductive) | `ce3 = [1@58,1@58,1@58,4@−24,4@−25×5,3@−25]`, `S₀=30`, `D=10`: structurally admissible (wf, `Σc=0`, cap, in-window), three at `c+s=59`, breaks under one `tick` | `at_most_one_near2S0_not_tick_inductive` |
| win-COUNT summary (Nemkovych win-vector) | **insufficient** | `ce2 = [10@50,10@50,2@−20×5]`, `S₀=30`: win-counts `(0,0,1,1,1,1,1)` reproduce all credits at `n=5`, yet TWO delegates at `c+s=60=2·S₀` | `nemkovych_consistency_insufficient` |
| strict threshold `c < S₀` | **FALSE on reachable** | `ce_over_genesis = [1,1,1,8,8,8]`, `S₀=27`: reaches `c = 28 > 27` | `credit_exceeds_S0_reachable` |
| uniform gap `⌊S₀/s⌋` or `⌈S₀/s⌉` | **FALSE** | `s=3`, max gap `5 > ⌈27/3⌉−? = 4` (Compute) | cont. 82/85 |
| pairwise `c_top + c_2nd ≤ S₀` | **FALSE** | Compute | cont. 82 |
| move-to-front credit-SORTED list | **FALSE** | `stA=[1,1,3,3,3]` (clustered): at step 6 list-credits `[−4;−5;−5;7;7]` — front `−4 > −5` | `mtf_list_not_credit_sorted` |
| credit-sorted restricted to ALL-DISTINCT stakes | **REFUTED, worse** | distinct configs: 4–8 list↔credit descents/state (mag `≤1.12·S₀`) vs 1 for the clustered control | cont. 94, `mtf_recency_distinct.v` |
| MTF recency envelope `c+s ≤ B(depth)`, `B↑` (J3) | **FALSE** (`B` non-monotone, peaks `~1.4S₀` mid, low at back) | cont. 86 Compute | §5/§7.1 |
| MTF front `c+s < S₀` (J1) ; `P² < 4S₀/3` (J2) | true-on-orbit, **NOT tick-inductive** | `ceJ1` (front `−16→31`), `ceJ2` (`P² 38→47`) — CE3 siblings | §7.1, cont. 86 |
| MTF equal-stake-cluster band `maxᶜ−minᶜ ≤ S₀` | **INSUFFICIENT** (true-and-tight `=S₀`) | VACUOUS for singletons (spread 0, reach highest `c+s`); bounds spread not class-mean | cont. 94, `mtf_cluster_band.v` |
| single-delegate inter-win gap `g_i < 2S₀/s_i` | **RESTATEMENT** (≡ goal, no leverage) | proxy `g·s/S₀ → 2` (pure cluster `g=2k−1`); periodicity gives average not peak | cont. 95, `mtf_interwin_gap.v` |
| tighten the stake cap to `S₀/k` | **NO help** (static reach `D ≤ 6 − 2/k`, asymptotes at 6, never crosses) | analytic | §5, cont. 86 |
| stake-distribution / multiplicity precondition ("33 % by ≥4") | **NO help** (separator = max-stake MAGNITUDE not holder-count; one big delegate breaks it) | `[9;4;4;4;3;3]→29`, `S₀=27` | §5.2, cont. 91 |
| absolute stake floor `s_min` | **INERT** (scale-invariant) | `[1,1,3,3,3] ≡ [100,…]` (identical win seq) | §5, cont. 85 |
| per-D stratification ladder | **non-converging** (each stratum leaves a `D≥next` residual) | — | `feedback-d-stratification-non-converging` |
| unweighted energy `E = Σc²` | drift identity validated, but `√E ≈ 2.1·S₀` and **GROWS with D** (`Σc²/S₀²`: 2.9→4.6, D=6→14) | cont. 92, `verify_drift.v` | §5 |
| weighted energy `Φ = Σc²/s` | cleanest drift `ΔΦ = (S₀/s_w)(S₀−s_w−2c_w)`, but **small-stake-dominated** (the `1/s` weight that cancels the linear term blows up for `s→1`) | cont. 92, `verify_drift.v` | §5 |
| orbit-telescoping (sum over a closed period) | controls the **average** of `P¹`, not the **peak** `P²` (the average→peak gap is the wall) | cont. 92 | §5.3 |
| `P²` recurrence | `P²(n+1) ≤ max(P²(n)+S₀/3, P¹(n)−2S₀/3)` — **depends on `P³`**, not closed in `(P¹,P²)` | cont. 92 | §5.3 |
| multi-dimensional `ℓ²` discrepancy | `ℓ²` discrepancy `≈2.1` grows with D; the `ℓ∞` target (F-02) not controlled by `ℓ²` | cont. 92 | §5.3 |
| uniform sub-2 margin `max aug ≤ 3·S₀/2` | **FALSE** — proto/`tick_mtf` reach `A¹ = 1.77·S₀` | cont. 92 | §5.3 |
| cap-aware `H(D)` reduction `< 2·S₀ with margin` | **REFUTED (abstract)** — cap collapses `H(D)→∞` to an asymptote AT `2·S₀`, no margin; near-2 climb = tied-cluster + static-tie-break starvation | cont. 93, `swrr_cap_scaling_screen.ml` | §5.4 |

### I.C — The structural facts that ARE proven (banked truths, build on these)

- `credit_lower_bound` : `−S₀ < c` (conservation; the lower companion).
- `nemkovych_structural_relation` : `c_i(n) = n·s_i − k_i(n)·S₀` (credit ≡ deficit).
- `orbit_periodic_at_total_stake` : over `S₀` ticks each `i` wins exactly `s_i`
  times; credits return to 0 (P need only hold on ONE period).
- `tick_max_credit_recurrence` : `M' = max(P¹ − S₀, P²)` (exact dynamics).
- `max_credit_step_winner_free` / `max_credit_inc_3x` : winner branch FREE under cap.
- `optimal_le_S0` (+ `optimal_lag_le_total`) : the achievable optimum is `≤ S₀`
  (EDF feasibility). Pins the hierarchy `optimal S₀ < proto ~1.46·S₀ < abstract 2·S₀`.
- `tick_preserves_length`, `reachable_preserves_length`.
- **cluster⟸singleton reduction** (cont. 94, paper-proof in §5.5): an equal-stake
  class's aggregate `Σcᵢ` is a single-delegate credit process of stake `σ=Σsᵢ`;
  `band + (aggregate < 2S₀) ⟹` pointwise cluster bound. ⟹ F-02 reduces to the
  single-delegate per-stake bound; the cluster regime is a COROLLARY.
- **pure-cluster exact bound** (cont. 95): a pure equal cluster of size `k` has
  max gap `g = 2k − 1` exactly ⟹ `c + s = S₀` exactly (sub-case SOLVED).

### I.D — The one-sentence characterization (proven)

> **P is the weakest reachable-state predicate that is (i) trajectory-level,
> (ii) win-ORDER-sensitive, and (iii) forces `P²(n) < 2·S₀`. Every strictly
> weaker structural form (single-state, win-count, per-delegate, uniform-gap,
> pairwise, credit-sorted, cluster-band, inter-win-gap) is proven insufficient
> or false; every sufficient form found (`c+2s`, `bounded_gap`, `P¹+P²<3S₀`, `Φ`,
> competitive) is harder-than-goal, false, has no true instance, or is not closed
> in its own variables.** The discharge difficulty is provably pinned to P
> (cont. 84 IFF), so no re-axiomatization makes it easier; the residual is
> irreducibly the proportionate-fairness / `H(D)` deficit (cont. 77, Adler et al.
> SPAA 2003) under the BFT stake cap, which is TIGHT at `2·S₀` (cont. 93).

---

## Part II — The refined P API (the modular closure interface)

The design goal: any future trajectory argument plugs in with ZERO rework. There
is ONE primitive and a family of faces, all axiom-free, all in `theories/`. The
same map is reproduced in-source as the **`§ 4.P` reader's-map comment block** in
`SwrrSpec.v` (cont. 96) so the API is navigable from the code.

### II.A — The primitive (proven once, generic over the transition)

```
credit_upper_bound_via_transition
    (T : state -> option (delegate * state))      -- ANY tick-like transition
    (P_inv : state -> Prop) st_entry :
  (* T preserves wf / cap / the bound-given-P, per step *)
  (preserves wf) -> (preserves cap) -> (per-step: P(st) -> bound(st) -> bound(T st)) ->
  (* clean entry *)
  wf st_entry -> cap st_entry -> (all credits 0 at entry) ->
  (* the TWO obligations on P_inv along the T-trajectory *)
  (forall s, reachable_via T st_entry s -> P_inv s -> at_most_one_near2S0 s) ->  (* SUFFICIENCY *)
  (forall s, reachable_via T st_entry s -> P_inv s) ->                            (* DISCHARGE *)
  forall st, reachable_via T st_entry st -> Forall (c < 2·S₀) st.
```

The per-step preservation premise is DISCHARGED for the two transitions of
interest, so a prover only ever supplies `P_inv` + its two obligations:
- `credit_upper_bound_tick_via_transition` — abstract static order `tick`.
- `credit_upper_bound_mtf_via_transition` — proto move-to-front `tick_mtf`
  (`SwrrMtf.v` §E; transfers because `move_to_front` is a permutation of the same
  per-tick credit map — `move_to_front_perm`).

### II.B — The faces (pick by the shape of your `P_inv`)

| face | premise shape | use when |
|---|---|---|
| `credit_upper_bound_via_abstract_P` | single-state `P_inv`, sufficiency over `is_valid_cycle_entry` | you have a state predicate (thin corollary of the `tick` primitive) |
| `credit_upper_bound_mtf_via_transition` | single-state `P_inv` over `reachable_via tick_mtf` | targeting the proto rule directly |
| `credit_upper_bound_via_competitive` | trajectory premise: `opt≤S₀` + `c<S₀+opt` | you have a competitive-analysis bound (CE3-immune shape) |
| `credit_upper_bound_via_phantom` | the `c+2s` rung | (harder than goal; mapped, not recommended) |
| `bounded_gap_credit_upper` | `bounded_gap G` + `G·s≤S₀` | (no true reachable instance; mapped) |

### II.C — The fallback and the worked instance

- `credit_upper_bound_phantom_exists` — the bound holds if SOME interface-`P`
  EXISTS. One provably does (`P_inv := at_most_one_near2S0`, sufficiency trivial,
  discharge = the empirical Hypothesis). **This is the endorsed fallback.**
- `credit_upper_bound_at_D5` — worked instance, `P_inv := (length ≤ 5)`,
  UNCONDITIONAL for `D ≤ 5`.
- `credit_upper_bound_unconditional` (cont. 96) — the no-divergence backstop,
  `c ≤ (D−1)·S₀`, UNCONDITIONAL for all `D` (axiom-free; see Part III §6).

### II.D — The single open obligation (precise)

> Exhibit a `P_inv` that is BOTH **sufficient**
> (`reachable s → P_inv s → at_most_one_near2S0 s`) AND **trajectory-discharged**
> (`reachable s → P_inv s`) for `D ≥ 6`, for either `tick` or `tick_mtf`.

Part I proves no elementary `P_inv` works; per §I.D the only remaining shape is a
genuine trajectory/amortised argument for the single-delegate deficit (the
`H(D)`-under-cap content). A WEAKER uniform `M < c·S₀` for any `c < 2` would also
close it via the same primitive (the constant need not be sharp).

---

## Part III — Confidence argument for the fallback

F-02's bound is shipped behind the empirical Hypothesis `at_most_one_near2S0_inv`.
The case that this is morally certain (a justified axiom, not a gap):

1. **Difficulty is provably pinned, not vague.** cont. 84's IFF shows the bound
   is EQUIVALENT to P; there is no weaker sufficient re-axiomatization (Part I.A).
   We are not "missing a lemma"; we have proven the obstruction is intrinsic.

2. **Exhaustive elementary refutation.** Every single-state, win-count,
   per-delegate, gap, pairwise, sorted, recency, cluster, energy, and
   stake-precondition candidate is machine-checked false/insufficient/not-closed
   (Part I.B — 20+ entries, each with a Rocq witness or a real-model screen).

3. **Massive empirical validation of P.** The gate `#{c+s ≥ 2·S₀} = 0` holds on:
   the 5-layer validation (11.6 M model scenarios + mainnet + proto conformance);
   the abstract-order certified extraction up to `D ≤ ~5000`, cluster `k ≤ 600`,
   `S₀ ≤ 65217` (cont. 93); the proto `Swrr_sampler` adversarial family (cont. 92);
   and `tick_mtf` up to `D ≤ 103`. ZERO violations across all.

4. **Proven sub-cases bracket it.** `D ≤ 5` UNCONDITIONAL; pure-cluster `c+s=S₀`
   exact; `optimal ≤ S₀`; cluster⟸singleton reduction. The bound holds with
   margin everywhere the proof is complete.

5. **Literature anchor.** The rule is proportionate-fair / emptiest-bucket-first
   scheduling (Adler et al., SPAA 2003); the single-flow deficit is `H(D)·S₀`,
   and the BFT stake cap (`max_stake_third`) is exactly what bounds the realized
   ceiling — the bound is a known TIGHT phenomenon (cont. 93: asymptote at 2),
   consistent with all measurements (proto ceiling `≈1.46·S₀`).

6. **Conservative unconditional backstop — BANKED (cont. 96).**
   `credit_upper_bound_unconditional` (`SwrrSpec.v`): pure conservation (`Σc=0`,
   `total_credit_zero`) + `credit_lower_bound` (`c>−S₀`) give, with NO Hypothesis,
   `c ≤ (D−1)·S₀` for every delegate (strict for `D≥2`; equality only at `D=1`
   where `c=0`). `Print Assumptions` = Closed; carries only `order`, NOT
   `at_most_one_near2S0_inv`. This is the axiom-free guarantee that no credit
   diverges; the Hypothesis only SHARPENS the constant `(D−1) → 2`. Closes its
   own statement (not relocation theatre).

**Net:** F-02 is not an unverified assumption but a precisely-characterized,
exhaustively-screened, literature-anchored property whose proof obstruction is
itself proven intrinsic. Treating P as a documented empirical Hypothesis (with
the `D≤5` unconditional core and the optional `(D−1)·S₀` backstop) is the correct
engineering decision; the modular API (Part II) keeps the door open for a future
trajectory proof at zero integration cost.

---

## What would change this status

Only a genuine trajectory/amortised bound on the single-delegate deficit under
the cap (the `H(D)`-style argument) — or any uniform `M < c·S₀`, `c < 2`. No
elementary invariant remains untried (Part I is closed). The recommended next
move is therefore NOT a further closure attempt but to bank the fallback with
this synthesis as its justification and redirect to discretionary work, unless a
dedicated fair-queueing research effort is resourced.
