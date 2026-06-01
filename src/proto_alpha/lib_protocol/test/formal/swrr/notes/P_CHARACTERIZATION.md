# P — proof-backed characterization of the SWRR credit-bound phantom

**Read this BEFORE any further work on the F-02 credit bound.  Everything
below is machine-checked (an axiom-free Rocq lemma in `theories/`, or a
`Compute`/`reflexivity` witness on the real model).  Do NOT re-derive any of
it, and do NOT re-walk the dead routes in §5.**

> **For the consolidated bilan (master table of every attempt + formula + CE),
> the refined P API, and the confidence argument, see `F02_SYNTHESIS.md`** — the
> single authoritative synthesis (cont. 96).  This file remains the detailed
> working map / chronicle of P; `F02_SYNTHESIS.md` is the one-stop summary.

Build: `PATH=$HOME/.opam/rocq/bin:$PATH make` (5 theories, all GREEN).
Verify a result is axiom-free: `rocq compile -R theories SwrrSpec /tmp/x.v`
with `Print Assumptions <name>.` → "Closed under the global context"; the
discharged type (`Check`) should carry only `order` (NOT
`at_most_one_near2S0_inv`).

---

## 1. The goal and the single open obligation

`credit_bound` (`c ∈ (−S₀, 2·S₀)`) is fully proven EXCEPT the upper half
`c < 2·S₀`, which is `credit_upper_bound`, DERIVED from the sole Section
Hypothesis

> `at_most_one_near2S0_inv : ∀ st, is_valid_cycle_entry st → at_most_one_near2S0 st`

i.e. **at most one delegate ever has `c + s ≥ 2·S₀`** on reachable states.
This is **P**.  Proven FREE for `D ≤ 5` (`at_most_one_near2S0_at_D5`); the open
case is `D ≥ 6`, **abstract order** (the spec keeps the tie-break an abstract
static total order, so the bound must hold for all of them — this is a spec
CHOICE, cont. 84; the proto's real order is move-to-front, see §6).

The lower half `−S₀ < c` (`credit_lower_bound`) is proven unconditionally — P
is its upper companion ("never > 2 wins behind", vs proven "never > 1 ahead").

## 2. P stated exactly — three PROVEN-equivalent forms (cont. 84)

Let `M = max_d c_d`, and `P¹ ≥ P²` the top two augmented credits `c+s`.

- **`at_most_one_near2S0`** — ≤ 1 delegate with `c+s ≥ 2·S₀`.
- **`P² < 2·S₀`** — the *second-highest* `c+s` stays below `2·S₀`
  (`losers_below_iff_at_most_one`).
- **per-tick closure** — from any `M < 2·S₀` state under the cap, one tick
  keeps `M < 2·S₀` **iff** P (`max_credit_step_iff_at_most_one`).

The dynamics are pinned by the sharp recurrence
`M' = max(P¹ − S₀, P²)` (`tick_max_credit_recurrence`).  The **winner branch**
`P¹ − S₀ < 2·S₀` is UNCONDITIONALLY free under `max_stake_third`
(`max_credit_step_winner_free`, via `max_credit_inc_3x`: `3·P¹ ≤ 3·M + S₀`).
**So the entire residual difficulty is the one inequality `P²(n) < 2·S₀`.**

## 3. The modular-closure interface — discharge + fallback (cont. 85, transition-parametric cont. 88, merged cont. 90)

Use this; do not re-prove closure.  In `theories/SwrrSpec.v` there is now ONE
closure primitive with several faces (cont. 90 merge):

- **`credit_upper_bound_via_transition`** (cont. 88) — the PRIMITIVE, proven ONCE,
  generic over a "tick-like" transition `T` (preserves `wf` + cap + a per-step
  preservation of `c<2·S₀` given `at_most_one_near2S0`).  Instantiated for the
  abstract `tick` (`credit_upper_bound_tick_via_transition`) and the proto
  move-to-front `tick_mtf` (`credit_upper_bound_mtf_via_transition`, `SwrrMtf.v`
  §E; carries not even `order`).  Parametrised on the TRANSITION, not the static
  order — `tick_mtf` is dynamic.  Compute-verified the substrate transfers (winner
  = argmax `c+s`, recurrence) before refactoring.
- **`credit_upper_bound_via_abstract_P`** — the single-state face, now a thin
  COROLLARY of `credit_upper_bound_tick_via_transition` (cont. 90 merge; was a
  standalone induction in cont. 85).  `P_inv` universally quantified (no axiom).
  From a clean entry, any `P_inv` that is **(a) sufficient**
  (`is_valid_cycle_entry s → P_inv s → at_most_one_near2S0 s`) and
  **(b) discharged** (`reachable_in_cycle st_entry s → P_inv s`) gives `c < 2·S₀`
  on every reachable state.  Bridges `reachable_in_cycle ↔ reachable_via tick`
  (same inductive); sufficiency over `is_valid_cycle_entry` (any valid entry)
  ⊇ the `reachable_via tick`-relative form the primitive needs.
- **`credit_upper_bound_via_competitive`** (cont. 89) — the TRAJECTORY face:
  discharges from achievability `opt ≤ S₀` (= `optimal_le_S0`) + competitive
  `c < S₀ + opt`, NOT a single-state `P_inv`.  Exposes the obstruction in its §7.2
  competitive-analysis form; trivial at `opt=S₀`, harder-than-goal at tight `opt`
  (mapping interface, not a discharge).
- **`credit_upper_bound_phantom_exists`** — the FALLBACK: if SOME interface-`P`
  exists, the bound holds.  One provably does — `P_inv := at_most_one_near2S0`
  (sufficiency trivial, discharge = the empirical Hypothesis).  So the bound
  rests on the EXISTENCE of an interface-`P`; the open task is to EXHIBIT one
  constructively for `D ≥ 6`.
- **`credit_upper_bound_at_D5`** — worked instance: `P_inv := (length ≤ 5)`
  (sufficiency = `at_most_one_near2S0_at_D5`, discharge = length preservation).
  UNCONDITIONAL (Hypothesis-free) bound for ≤5-delegate cycles.

**The open task, precisely:** exhibit a `P_inv` that is BOTH sufficient AND
trajectory-dischargeable for `D ≥ 6`.  Plug it into any face of the primitive
(`credit_upper_bound_via_abstract_P` for the abstract order, or directly
`credit_upper_bound_mtf_via_transition` for the proto `tick_mtf`); closure is
then automatic.  Difficulty is unchanged across faces — see §7.1/§7.2.

## 4. PROVEN-SUFFICIENT axiomatizations of P (each `axiom → bound` is a theorem)

| axiom (`P_inv`) | theorem | status of DISCHARGE |
|---|---|---|
| `at_most_one_near2S0` | `credit_bound` / `..._via_abstract_P` | open for D≥6 (= the Hypothesis) |
| `at_most_one_near2S0_2s` (`c+2·s` rung) | `credit_upper_bound_via_phantom` | HARDER than goal (cont. 79) |
| `bounded_gap G` + cap `G·s ≤ S₀` | `bounded_gap_credit_upper` | NO true reachable instance (cont. 82) |
| `length ≤ 5` | `credit_upper_bound_at_D5` | PROVEN ✓ (D≤5 only) |
| `P¹ + P² < 3·S₀` (top-two augmented `c+s`) | sufficiency: `2·P²≤P¹+P² ⟹ P²<1.5·S₀<2·S₀` | **TRUE on reachable** (sup `2.27·S₀`, D≥6, both orders, `notes/p1p2_screen.v` cont. 86) but **NOT closed in `(P¹,P²)`** — see §5.1 |

**§4.1 — the `P¹+P² < 3·S₀` candidate, in full (cont. 86).** This is the
first sufficient `P_inv` found that is genuinely TRUE on reachable states with
margin (unlike `c+2s` = harder than goal, and `bounded_gap` = no true
instance).  Sufficiency is elementary and provable (`P² ≤ P¹` ⟹ `2·P² ≤ P¹+P²
< 3·S₀` ⟹ `P² < 1.5·S₀ < 2·S₀`, then `losers_below_iff_at_most_one`).
Verify-before-proving screen on the REAL model (`tick order`, concrete
`ord_lt`/`ord_gt`, full S₀-orbit, D=6..14, near-cap pairs/triples + many tiny):
`sup (P¹+P²)/S₀ ≈ 2.266`, `sup P²/S₀ ≈ 1.133`.  **But it does NOT close** (see
§5.1) — recorded here so the candidate is mapped (true + sufficient) and the
exact obstruction documented, not re-discovered.

### 5.1 Why `P¹+P² < 3·S₀` does not close (cont. 86) — NOT closed in `(P¹,P²)`

The one-tick map (from `tick_max_credit_recurrence`): the winner's augmented
credit becomes `P¹ − S₀ + s_w`; every loser's augmented grows by `s_d` (`≤
S₀/3`).  So `P¹′ = max(P¹ − S₀ + s_w, P² + s_topLoser)` and `P²′` is the SECOND
entry of the **whole** new profile — as the winner collapses by `S₀`, the
third-, fourth-, … highest old augmenteds rotate up into the top two.  Hence
`P¹′ + P²′` is **not a function of `(P¹,P²)`** alone; an inductive proof of
`P¹+P² < 3·S₀` requires tracking the full sorted profile = a whole-profile
potential = the **same O(D) wall** that killed the sum-counting routes (cont.
69/83).  So this candidate lands exactly in the §8 gap ("sufficient forms are
harder-than-goal, false, or not closed"): it is the one that is *true with
margin* yet still not closed.  This neither advances nor refutes the prize — it
is the tightest TRUE sufficient invariant mapped, and a fresh empirical bound
(`sup(P¹+P²) ≈ 2.27·S₀`, a new quantity).  No theory scaffolding added (cont.
83 precedent: a genuine investigation that does not close stays notes-only).

## 5. DEAD / FALSE candidate forms of P — DO NOT RE-WALK

| candidate | status | witness |
|---|---|---|
| single-state tick-inductive | insufficient | `at_most_one_near2S0_not_tick_inductive` (CE3, D≥10) |
| win-COUNT (Nemkovych) summary | insufficient | `nemkovych_consistency_insufficient` (CE2) |
| strict `c < S₀` threshold | FALSE on reachable | `credit_exceeds_S0_reachable` (CE-OVER) |
| per-delegate inter-win-gap induction | yields only `c < 2·S₀ + s` | cont. 84 (residual = P itself) |
| uniform gap `⌊S₀/s⌋` or `⌈S₀/s⌉` | FALSE (max gap exceeds both) | cont. 82 + cont. 85 `Compute` (s=3 gap 5 > 4) |
| pairwise `c_top + c_2nd ≤ S₀` | FALSE | cont. 82 `Compute` |
| move-to-front credit-sorted list | FALSE | `mtf_list_not_credit_sorted` (SwrrMtf, cont. 85) |
| tighten the stake cap to `S₀/k` | NO help — static reach is `D ≤ 6 − 2/k`, asymptotes at 6, **never crosses**; `S₀/4` gives the same `D≤5` as `S₀/3` | analytic (cont. 86) |
| MTF "front (last winner) `c+s < S₀`" (J1) | true-on-orbit, NOT tick-inductive | `ceJ1` (cont. 86 Compute: front `−16 → 31`) |
| MTF "`P² < 4·S₀/3`" (J2) | true-on-orbit, NOT tick-inductive | `ceJ2` (cont. 86 Compute: `P² 38 → 47`) |
| MTF recency envelope `c+s ≤ B(depth)`, B↑ (J3) | FALSE — `B` is NON-monotone (peaks `~1.4·S₀` in front-third, low at back) | cont. 86 Compute |
| stratify by stake ("small `s≤S₀/4` are safe") | reduces to the gap wall — "small `c ≲ S₀`" is the AVERAGE gap; worst-case gap `~2·S₀` | cont. 86 (= cont. 82/84) |
| absolute stake floor `s_min` | INERT (scale-invariant) | cont. 85 `Compute` (`[1,1,3,3,3]` ≡ `[100,…]`) |
| per-D stratification ladder | non-converging | `feedback-d-stratification-non-converging` |
| augmented-excess potential `Φ = Σ max(0,(c+s)−S₀)` | SUFFICIENT (`Φ<2S₀ ⟹ at_most_one`) + true-on-reachable (`maxΦ ≈ 0.33·S₀`, 6× margin) but **NOT Lyapunov** — oscillates, single-tick `ΔΦ⁺ ≈ 0.3·S₀` | cont. 91 `Compute` on `tick_mtf` (`/tmp/swrr_phi_screen.v`) |
| top-two gap `P¹ − P² ≤ S₀` | true-on-reachable (max gap `= S₀` exactly, needs the cap; cap-violating → 37) but **NOT admissible-inductive** | cont. 91 `Compute` (`[1;1;1;8;8;8]`: gap `27 → 31` on an admissible Σc=0 state) |
| stake-distribution precondition (multiplicity / "33% by ≥4 delegates") | NO help — separator is **max-stake magnitude** (`s≤7` inductive, `s≥8` not, S₀=27), a single big delegate breaks it (`[9;4;4;4;3;3]→29`); = the cap-tightening dead end above (multiplicity refuted) | cont. 91 stake-sweep `Compute` (`/tmp/swrr_stake_sweep.v`) |
| **unweighted energy** `E = Σc²` (= ℓ²-discrepancy of the lag vector) | clean VALIDATED drift `ΔE = 2Σcᵢsᵢ − 2S₀·P¹ + Σsᵢ² + S₀²` (winner-correction `−2S₀P¹` real) but `√E ≈ 2.1·S₀` and **GROWS with D** (`Σc²/S₀²`: 2.9→3.3→3.8→4.6 for D=6,10,12,14); ℓ²→ℓ∞ is lossy | cont. 92 `notes/amortised_screen.v` + `notes/verify_drift.v` (identity true every step, all orbits) |
| **weighted energy** `Φ = Σc²/s` | clean VALIDATED drift `ΔΦ = (S₀/s_w)(S₀ − s_w − 2c_w)` — DECREASES iff winner credit `c_w ≥ (S₀−s_w)/2` (real self-correction) — but **small-stake-dominated**: the `1/s` weight that makes the linear term cancel (`Σ2cᵢ = 0`) is exactly what blows the bound up for `s→1`. Fundamental tension; no clean-drift potential avoids it | cont. 92 `notes/verify_drift.v` (equal-stake integer form `Δ(Σc²) = S₀(S₀−s−2c_w)` true every step) |
| uniform sub-2 bound `max aug ≤ 3·S₀/2` (margin route) | **FALSE** — proto/`tick_mtf` reach `A¹ = 1.77·S₀` (the `1.50` is a cap-exactly-`S₀/3` symmetry artifact) | cont. 92 (`cfg 3 100 30`/proto probe) |
| **cap-aware H(D) reduction `< 2·S₀ with margin` (directive lead #1)** | **REFUTED for the abstract order** — cap collapses `H(D)→∞` to a finite asymptote AT 2·S₀ (no margin); the near-2 climb is a tied-cluster + static-tie-break artifact (`k` equal bigs → `sup_def 1.59→1.89` for `k=3→60`, never crossing 2); distinct-stake ≈1.68; comfortable sub-2 is a move-to-front (anti-starvation) phenomenon ONLY | cont. 93 §5.4, `test/swrr_cap_scaling_screen.ml` |
| **MTF equal-stake-cluster band `max−min ≤ S₀` (directive lead #2 / cont. 94)** | TRUE-AND-TIGHT on reachable (`= S₀` EXACTLY, every config) — quantifies the MTF anti-starvation sharply — but **INSUFFICIENT**: (i) VACUOUS for singleton/distinct-stake delegates (spread 0), which are the ones reaching the highest `c+s` (1.21·S₀ singleton vs 0.92·S₀ multi-class); (ii) bounds the class spread but NOT the class MEAN (whole cluster could sit near 1.5·S₀), and the mean bound is the SAME problem recursed onto a virtual delegate of total class stake. So the MTF advantage is per-cluster and does NOT transfer to the singletons that drive the bound | cont. 94 §5.5, `notes/mtf_cluster_band.v` |
| **credit-sorted (recency order = credit order) restricted to ALL-DISTINCT stakes** (the singleton regime; the credit-sorted CE was clustered, so untested here) | **REFUTED — and WORSE for singletons**: distinct-stake configs show MORE list↔credit descents (4–8/state, mag up to `1.12·S₀`) than the clustered control (1); list order tracks win-recency, decorrelated from credit magnitude under heterogeneous stakes. Closes the recency/sorted family in BOTH regimes | cont. 94 §5.5 follow-up, `notes/mtf_recency_distinct.v` |
| **single-delegate inter-win-gap bound `gᵢ < 2·S₀/sᵢ` (deficit via orbit periodicity; the residual locus from §5.5)** | a clean RESTATEMENT, not a reduction: `gᵢ < 2·S₀/sᵢ` ⟺ `cᵢ < 2·S₀` (the cont. 84 IFF); the proxy `gᵢ·sᵢ/S₀` itself asymptotes at 2 (pure cluster `g=2·mean−1`), so the MTF margin lives in the trough not the gap; periodicity gives the average (`Σgaps=S₀`) not the peak — the cont. 92 average→peak wall; circularity (bounding others' credit while `i` waits = `at_most_one`) persists. New exact sub-case: pure equal cluster ⟹ `c+s=S₀` | cont. 95 §5.6, `notes/mtf_interwin_gap.v` |

### 5.2 cont. 91 — augmented-credit geometry + stake preconditions exhausted; the live attempt is amortised-over-orbit

cont. 91 screened the augmented-credit geometry on the real `tick_mtf` and
parked F-02. Three negative results (rows above): the excess potential `Φ` is
sufficient but oscillates (not Lyapunov); the top-two gap `P¹−P² ≤ S₀` is
true-on-reachable but not admissible-inductive (CE3 sibling); and **no
stake-distribution precondition removes the obstruction** — a stake-class sweep
showed the inductive/non-inductive separator is **max-stake magnitude** (a
tighter cap), NOT holder-count: a single near-cap delegate breaks it, while
three mid-size ones (`[2;2;2;7;7;7]`) keep it. So the multiplicity framing
("33% shared by ≥4 delegates") is refuted, and the magnitude version it reduces
to is the cap-tightening dead end (asymptotes at D=6, §5 row). NB the
"BFT-by-attestation-count" justification for such a precondition is a category
slip — Tenderbake safety is stake-weighted, not head-counted; only the 33%
*stake* magnitude is BFT-aligned.

**Net (cont. 91): every single-state / static lever is exhausted** — confirmed
now on the proto MTF model, not just the abstract order. The ONLY non-dead
family is a genuine **amortised-over-the-S₀-period** argument (CE3-immune by
construction, since per-tick screens cannot refute it). Three design leads for
the next (fresh-session) attempt:
1. **orbit-telescoping** — exploit `orbit_periodic_at_total_stake` (over S₀
   ticks each delegate wins exactly `s_d` times, credits return to 0) to bound
   the max excursion of `P²` across one closed period rather than per-tick;
2. **a `P²` recurrence** — derive a second-highest analogue of
   `tick_max_credit_recurrence` (`M' = max(P¹−S₀, P²)`); the missing substrate;
3. **multi-dimensional discrepancy** — frame `c_i(n) = S₀·(fair-share − wins)`
   as simultaneous 1-D discrepancies and bound the joint sup (`optimal_le_S0`
   already gives the single-schedule `≤ S₀`; the proto rule's discrepancy is the
   open quantity).
This is a DESIGN task (construct the potential), not a `Compute` gate — no cheap
decisive screen exists, hence the fresh-session reset. Fallback unchanged:
the empirical `at_most_one_near2S0_inv` behind `credit_upper_bound_phantom_exists`.

### 5.3 cont. 92 — amortised attack: three leads CLOSED OFF + an empirical-ceiling CORRECTION

The fresh-session amortised attempt (directive leads #1–#3) was executed on the
real `tick_mtf` (faithful — see below) and the real proto `Swrr_sampler`.
**F-02 stays parked; no closure.** Each named lead now has a concrete negative
outcome (not just "untried"):

- **Lead #1 — orbit-telescoping.** The unweighted-energy drift identity
  `ΔE = 2Σcᵢsᵢ − 2S₀·P¹ + Σsᵢ² + S₀²` (VALIDATED on `tick_mtf` every step of every
  orbit, `notes/verify_drift.v`), summed over a CLOSED period (E returns to 0 by
  `orbit_periodic_at_total_stake`), telescopes to an identity for the orbit-
  **average** of `P¹`. But F-02 needs the pointwise **peak** (`P² < 2·S₀` at every
  `n`); the average→peak gap is not closed by the available per-step smoothness
  (`P¹` moves `≤ S₀/3` per step). Telescoping controls sums/averages, not peaks.
- **Lead #2 — `P²` recurrence (the "missing substrate").** Derived & screen-
  consistent: `P²(n+1) ≤ max(P²(n) + S₀/3, P¹(n) − 2S₀/3)`. It depends on `P³`
  (the second-grown-loser rotates up), so it is **not closed in `(P¹,P²)`** — the
  exact §5.1 obstruction, re-confirmed from the dynamics side. It bounds GROWTH
  (`+S₀/3`/step) but not the sup; no clean closed second-highest recurrence
  exists. (Both `P¹` and `P²` can grow by `S₀/3`; the drops are not local.)
- **Lead #3 — multi-dimensional discrepancy.** `cᵢ = S₀·Lᵢ`, `ΣLᵢ = 0`, target
  `max Lᵢ < 2`. The ℓ²-discrepancy `√(ΣLᵢ²) = √E/S₀ ≈ 2.1` and **grows with D**
  (Lead #1's energy); the ℓ∞ target (what F-02 needs) is not controlled by ℓ².
- **Bonus (weighted energy).** `Σc²/s` has the cleanest drift of all,
  `ΔΦ = (S₀/s_w)(S₀ − s_w − 2c_w)` (VALIDATED), with the correct self-correcting
  sign — but is intrinsically small-stake-dominated (see §5 table). The exact
  `1/s` weight that produces the clean cancellation is what kills the bound.

**Empirical-ceiling CORRECTION (important, propagated to STATUS/theories).** The
prior "proto ceiling `1.23·S₀`, `A¹ ≤ 1.55`, `A² ≤ 1.23`" claim (cont. 73–77,
`swrr_proto_probe.ml`) was **under-explored** — that sweep was capped at `D ≤ 8`,
`S₀ ≤ 252`, small stakes, and never reached the `k`-near-cap-bigs + **many-tinies**
family (the many tinies lengthen the orbit and let the bigs fall further behind).
Extending the REAL `Swrr_sampler` probe (cont. 92: `D` up to 33, `S₀` up to 330,
adversarial family) gives, with 0 reconstruction mismatches and periodicity 14/14:

| quantity | prior (D≤8) | **real proto (cont. 92 adversarial)** | `tick_mtf` (D≤103) |
|---|---|---|---|
| sup `max\|c\|/S₀` (ceiling) | 1.23 | **1.4615** | ~1.46 |
| sup `A¹/S₀` (winner branch, FREE) | 1.55 | **1.7692** | ~1.77 |
| sup `A²/S₀` (the RESIDUAL) | 1.23 | **1.4615** | ~1.50–1.56 |
| `#{c+s ≥ 2·S₀}` (= the F-02 gate) | 0 | **0** ✓ | 0 ✓ |
| `#{c+s ≥ S₀}` | 2 | **4** | 4 |

**`at_most_one_near2S0` STILL HOLDS** on the real proto across the extended family
(gate = 0) — F-02's empirical basis is INTACT. Only the *margin* is corrected: the
residual `A²` sup is ≈ `1.46–1.56·S₀` in the tested range (`D ≤ 103`), not the
`1.23·S₀` the old `D≤8` figure implied.

**Reconciliation with the cont. 77 `H(D)` literature result (IMPORTANT — do not
overclaim "bounded away from 2").** cont. 77 (`F02_explanation_fr.md`) already
identified the rule as proportionate-fair / emptiest-bucket-first scheduling
(Adler et al., SPAA 2003), whose TIGHT deficit bound is the **harmonic `H(D)·S₀`**,
which GROWS with D (`H(4)=2.08 > 2`, `H(216)≈5.95`); the uncapped worst case
exceeds `2·S₀` for `D ≥ 4`, and only `max_stake_third` (which forbids the extreme
weight ratio the `H(D)` worst case needs) holds the realized ceiling below `2`.
My 1.23→1.46 correction is exactly this picture in action: the ceiling **rises
with D** (it was never a flat 1.23 — that was a small-D artifact). So the screens
do NOT show "asymptotically bounded away from 2"; they show the cap-modulated
ceiling is `~1.5·S₀` for the D-range I could test, while the *uncapped* ceiling
grows. Whether the cap keeps the realized `A²` below `2·S₀` for ALL D is exactly
the unproven F-02 content (a `max_stake_third` phenomenon outside the general
`H(D)` theory — cont. 77). The `3·S₀/2` "comfortable-margin uniform bound" hope is
dead (`A¹` reaches `1.77`; the `1.50` was a cap-exactly-`S₀/3` symmetry artifact),
and there is no clean closed form for the residual ceiling, so a crude
uniform-bound proof cannot lean on a generous fixed margin.

**`tick_mtf` validated FAITHFUL** (resolves the screen-fidelity question): on the
proto probe's own ceiling witness `[1;1;1;1;62;62;62;62]`, `tick_mtf` reproduces
`max\|c\|/S₀ = 1.230` and `A²/S₀ = 1.230` EXACTLY (identical to the proto), i.e.
identical win sequences. So the `tick_mtf` `Compute` screens above are proto-
faithful triage, and the proto probe confirms their predictions (1.44/1.76 → 1.46/1.77).

**Net (cont. 92):** every amortised/global lever (energy ℓ², weighted energy,
`P²` recurrence, orbit-telescoping) reduces to a known wall (grows-with-D, small-
stake domination, whole-profile dependence, or average-not-peak). No theory
scaffolding added (cont. 83/86 precedent: a genuine investigation that does not
close stays notes-only). Reproducible artifacts: `notes/amortised_screen.v`,
`notes/sweep_supP1.v`, `notes/sweep_nearcap.v`, `notes/sweep_supP2.v`,
`notes/verify_drift.v`, `notes/faithful_check.v`, and the extended
`test/swrr_proto_probe.ml` (adversarial pass). Fallback unchanged.

### 5.4 cont. 93 — the cap-aware H(D) route (directive lead #1) RESOLVED: cap collapses H(D)→∞ to a finite asymptote AT 2·S₀ for the abstract order; NO sub-2 margin; "comfortable <2" is a move-to-front phenomenon only

Directive lead #1 ("show `max_stake_third` reduces the proportionate-fair
worst-case `H(D)·S₀` to `< 2·S₀` for all D") was executed verify-before-proving
on the CERTIFIED extraction `SwrrModel.tick` (the abstract-order max-deficit
rule), scanning adversarial CAPPED weight vectors from clean genesis over a full
`S₀`-orbit, `D` up to ~5000 / cluster size `k` up to 600 / `S₀` up to 65217.
Reproducible artifact: `test/swrr_cap_scaling_screen.ml` (runs the certified
extraction, NOT a reimpl — SCREEN-FIDELITY compliant; cross-validated: its
`adv big 3 80 20` row reproduces the cont. 92 proto-probe ceiling
`sup_def=1.4615, A¹=1.7692` exactly). **F-02 stays parked; no closure; the
directive lead is now a concrete negative, not "untried".**

**The decisive measurement.** Under the cap, the worst-case max-deficit
(`sup_n max_d c_d / S₀ = A²/S₀`, the residual) **climbs monotonically toward
2·S₀** as the equal-stake cluster size `k` grows — and **never crosses it** in
any tested configuration:

| `k` equal near-cap bigs (fine filler) | 3 | 4 | 6 | 8 | 12 | 16 | 24 | 40 | 60 |
|---|---|---|---|---|---|---|---|---|---|
| `sup_def = A²/S₀` | 1.587 | 1.671 | 1.747 | 1.786 | 1.823 | 1.845 | 1.862 | 1.879 | 1.890 |

Increments decelerate as `~2 − c/√k` — a clean asymptote AT 2 (k=60/D≈5000 gives
1.89, vs UNCAPPED `H(5000) ≈ 9.4`). So the cap's real effect is to **collapse
the H(D)→∞ growth down to a finite ceiling that asymptotes at exactly 2·S₀** —
NOT below it with margin. `#{c+s ≥ 2·S₀} = 0` and `A² < 1.89 < 2` on every
family (incl. all of (A)–(J) in the screen) → strong evidence
`credit_upper_bound` (`c < 2·S₀`, abstract order) is **TRUE but TIGHT** (the
asymptote is approached, apparently not attained → the strict `< 2` holds with
no improvable constant).

**Three structural facts the screen pins (all machine-measured):**
1. **Scale-invariance confirmed empirically** — `4×{600,1500,…,12000}` bigs +
   proportional unit tinies give `sup_def = 1.6800` IDENTICALLY across `S₀`
   2500→50000 (20×). Magnitude is not a lever; only the SHAPE (`k`,
   weight-ratios, filler granularity) is.
2. **The near-2 climb REQUIRES exact-tie clusters + the static tie-break.** With
   DISTINCT bigs (`g, g+1, …`; the mainnet `mult = 1` regime) `sup_def` saturates
   ~**1.68**, NOT climbing to 2. The abstract `≈ 2` is a tied-cluster artifact:
   the static order systematically starves the highest-id member of an
   equal-stake cluster. (Finer filler — higher big/tiny ratio — also pushes
   toward 2: `g = 1000` reaches 1.89 at k=60 where `g = 30` reaches only 1.63.)
3. **`max_stake_third` provides NO margin for the abstract order.** The cap only
   directly binds for `k ≤ 3` (3 bigs at weight 1/3); the climb toward 2 runs
   entirely through `k ≥ 4`, where the binding constraint is `k·w < 1` (the bigs
   must leave room for filler), NOT the `w ≤ 1/3` cap. So capping weights does
   not pull the abstract worst case below 2 — it only tames the `H(D)` GROWTH,
   leaving the asymptote sitting on the 2·S₀ boundary.

**Consequence — direction (1) reframed (the strategic payload).** The literal
claim "cap reduces worst-case `H(D)·S₀` to comfortably `< 2·S₀`" is **REFUTED for
the spec's abstract-order target**: the cap gives no sub-2 margin; the bound is
tight at 2. The comfortable sub-2 ceiling (~1.46–1.7) is a **proto move-to-front**
phenomenon — MTF's tie-break round-robins ties fairly and so AVOIDS exactly the
equal-cluster starvation that drives the abstract order to 2 (cont. 92 measured
MTF ~1.46–1.56; distinct-stake abstract ~1.68; equal-cluster abstract → 2). So a
cap-aware sub-2-WITH-MARGIN bound has hope ONLY for `tick_mtf`, and the lever is
the **MTF tie-break's anti-starvation property**, NOT the stake cap — a sharper,
genuinely different target than "port Adler's `H(D)` under a weight cap". This
does not re-open the dead local-invariant family (§5/§7.1): it tells future work
the abstract-order route to `< 2 + margin` is hopeless and the only opening is an
MTF-tie-break-specific argument (which still faces the §7/§8 trajectory wall).

**Corroboration of the fallback.** Across all families (`k ≤ 600`, `D ≤ ~5000`,
well beyond cont. 92's `D ≤ 103`): `#{c+s ≥ 2·S₀} = 0` and `A² < 1.89` — the
F-02 gate `at_most_one_near2S0` holds robustly at scale; the empirical basis of
`credit_upper_bound_phantom_exists` is strengthened, not weakened. No theory
scaffolding added (cont. 83/86/91/92 precedent: a genuine investigation that
does not close stays notes-only). Reproducible: `test/swrr_cap_scaling_screen.ml`.

### 5.5 cont. 94 — the MTF-recency opening (directive lead #2), instantiated as the equal-stake-cluster band: TRUE-AND-TIGHT but INSUFFICIENT; the MTF advantage is per-cluster and does not reach the singletons that drive the bound

cont. 93 reframed the only surviving opening as a `tick_mtf`-specific argument
that exploits move-to-front's **anti-starvation tie-break** — the property that
round-robins equal-stake clusters and so keeps the proto ceiling at ~1.46–1.56
instead of the abstract order's →2 (which is a tied-cluster + static-tie-break
starvation artifact). cont. 94 instantiated that opening as the most direct
NON-sorted recency invariant pointed at by cont. 93's diagnosis:

> **C94-A (cluster-band):** within any EQUAL-STAKE class, the credit spread
> `max_credit − min_credit` stays `≤ S₀`.

Screened verify-before-proving on the REAL `tick_mtf` (`notes/mtf_cluster_band.v`,
SCREEN-FIDELITY compliant — steps `SwrrMtf.tick_mtf`, not a reimpl), clean
genesis, full `S₀`-orbit, the cont. 93 near-2 family (equal clusters `k=3..12` +
filler, pure clusters, multi-class mixes, distinct-stake singletons, all-stake-1
round-robin up to D=24).

**The measurement is clean and sharp:**

| quantity (sup over orbit, ×S₀) | value |
|---|---|
| `max within-equal-stake-class credit spread` | **exactly 1.000·S₀**, EVERY config (never exceeds) |
| top `c+s` by a **multi-member-cluster** delegate | ≤ 1.50·S₀ (round-robined) |
| top `c+s` by a **singleton / distinct-stake** delegate | up to **1.21·S₀** — *higher*, band is VACUOUS for them |
| `#{c+s ≥ 2·S₀}` (the F-02 gate) | **0** ✓ |

So the cluster-band holds TRUE-AND-TIGHT on reachable states (`= S₀` exactly),
and it **quantifies the MTF anti-starvation precisely**: an equal-stake cluster
never lets its members drift more than `S₀` apart (the abstract static order
lets one member fall to a `2·S₀` deficit — that is the cont. 93 →2 starvation).
This is the sharpest direct evidence that MTF's tie-break is the lever.

**But C94-A is INSUFFICIENT as an interface-`P`, for two compounding reasons the
data pins (so it does not close F-02 — notes-only, no scaffolding):**
1. **Vacuous exactly where the bound is tight.** A singleton (class size 1 —
   any distinct-stake, in particular a single big delegate) has spread `0`
   trivially, yet the singletons reach the HIGHEST `c+s` (1.21·S₀ vs 0.92·S₀ for
   multi-class members). The band constrains the already-safe round-robined
   clusters and says NOTHING about the delegates that actually drive the ceiling.
   This is the structural reason MTF beats distinct-abstract (1.46 vs 1.68) only
   modestly: on the distinct/singleton regime MTF and the abstract order share
   the same structure; only the H(D)-style amortised content separates them.
2. **Bounds the spread, not the class MEAN.** `max − min ≤ S₀` permits a whole
   cluster sitting near `1.5·S₀` (spread 0) — i.e. several members each at
   `c+s ≥ 2·S₀`, violating `at_most_one`. Pinning the class mean `< S₀` is an
   AGGREGATE credit-bound: the class-sum increments by `(class size)·s`/tick and
   drops `S₀` per class-win, i.e. it is a credit process for a virtual delegate
   of stake = total class stake — the SAME `c < 2·S₀` problem recursed. For a
   singleton class the virtual delegate IS the original delegate (no reduction).

**Net (cont. 94):** the directive's MTF-recency opening, instantiated as the
cluster-band, is a NECESSARY structural fact (§8 shape) that does NOT close —
joining the recency-envelope `B(depth)` (J3, §5/§7.1) and the threshold/count
forms (J1/J2). It tightens the §8 characterization: **the MTF advantage is
localized to multi-member equal-stake clusters; the residual difficulty lives
entirely in the singleton/distinct-stake delegates, where the proto rule and the
abstract order coincide in structure and only the (open) H(D)/amortised content
separates 1.46 from 2.** Any closing `P_inv` must therefore control the singleton
delegates' deficit — which is the §7/§8 trajectory wall, not a recency invariant.
The fallback (`at_most_one_near2S0_inv` behind `credit_upper_bound_phantom_exists`)
stays endorsed; gate `= 0` reconfirmed on this family. Reproducible:
`notes/mtf_cluster_band.v`.

**Follow-up (cont. 94, same session) — the cluster⟸singleton REDUCTION + the
recency-order-on-distinct-stakes hypothesis REFUTED.** Two clarifications fell out
of the cont. 94 framing:

*(a) The cluster regime is a COROLLARY of the singleton regime — not an
independent proof.* For an equal-stake class `C` of `m ≥ 2` members, the
aggregate `A = Σ_{i∈C} cᵢ` is itself a single-delegate credit process of stake
`σ = Σsᵢ` (it rises by `σ`/tick, drops `S₀` exactly when a class member wins).
Given the band `maxᶜ − minᶜ ≤ S₀` and `minᶜ ≤ A/m ≤ maxᶜ`, we get
`maxᶜ ≤ A/m + S₀`, so `A < 2·S₀ ⟹ maxᶜ < 2S₀/m + S₀ ≤ 2·S₀` for `m ≥ 2`. Thus
`band + (aggregate bound) ⟹ pointwise cluster bound`, and the aggregate bound IS
`credit_upper_bound` at stake `σ`. **Consequence:** F-02 reduces to the
single-delegate (per-stake-class aggregate) credit bound `c < 2·S₀` at every
stake value — a 1-parameter family of single-process bounds rather than the
2-delegate `at_most_one`. This LOCALISES the difficulty entirely to the singleton
regime but does NOT make it 1-dimensional: a delegate's win-count `kᵢ(n)` is
coupled to the global competition (the H(D) deficit), so the single-process bound
is still the §7.2 wall.

*(b) Does credit-sorted (recency order = credit order) survive in the
all-distinct-stake / singleton regime?* The credit-sorted phantom's CE
(`mtf_list_not_credit_sorted`, `stA = [1;1;3;3;3]`) is CLUSTERED, so it was
genuinely untested whether sortedness holds when all stakes are distinct (the
hard regime). Screened on the real `tick_mtf` (`notes/mtf_recency_distinct.v`,
SCREEN-FIDELITY), 7 all-distinct configs, clean genesis, full orbit. **REFUTED —
and in the OPPOSITE direction:** distinct-stake configs show MORE list↔credit
descents (4–8 per state, descent magnitude up to `1.12·S₀`) than the clustered
control (1). Reason: with heterogeneous stakes the list order tracks win-RECENCY,
which is decorrelated from credit magnitude (big delegates churn at the front
with large credit swings; small delegates sediment at the back high). So the
recency↔credit-order relationship is WORSE for singletons, not better. This
closes the recency/sorted family in BOTH regimes (clustered + distinct), making
"the residual is irreducibly trajectory-level" definitive. Reproducible:
`notes/mtf_recency_distinct.v`.

### 5.6 cont. 95 — the single-delegate inter-win-gap angle (deficit via orbit periodicity): a clean RESTATEMENT, equivalent to the target, lands on the same average→peak wall

The cluster⟸singleton reduction (§5.5) pinned the residual to a single delegate's
deficit. The natural attack via `orbit_periodic_at_total_stake` (each `i` wins
exactly `sᵢ` times per `S₀`-orbit): the deficit peak is bounded by the longest
non-win run = the max inter-win gap `gᵢ`, giving `max_n cᵢ ≤ gᵢ·sᵢ`, so the
single-delegate bound `cᵢ < 2·S₀` ⟺ `gᵢ < 2·S₀/sᵢ` (NO delegate waits more than
2× its mean gap `S₀/sᵢ`). Screened on the real `tick_mtf`
(`notes/mtf_interwin_gap.v`, SCREEN-FIDELITY), recording the winner-id sequence
and per-delegate max cyclic gap, across all regimes + a pure-equal-cluster
size sweep.

**Two clean exact facts (machine-measured):**
1. **Pure equal cluster of size `k` ⟹ `gᵢ = 2·(mean) − 1 = 2k − 1` EXACTLY**
   (mean `= S₀/sᵢ = k`), so `gᵢ·sᵢ/S₀ = 2 − 1/k → 2` and the actual peak
   `cᵢ = gᵢ·sᵢ − S₀ = S₀ − sᵢ`, i.e. **`cᵢ+sᵢ = S₀` exactly**. The pure-cluster
   sub-case is SOLVED (bound `= S₀`, far below `2·S₀`).
2. **The gap-proxy `gᵢ·sᵢ/S₀` ALSO asymptotes at 2** (pure clusters: `1.75→1.96`
   for `k=4→24`, never crossing) — exactly like the abstract order's `A²`
   (cont. 93). The ACTUAL peak `cᵢ` stays ≤ ~1 (pure) to ~1.46 (with filler,
   cont. 92). **So the MTF advantage lives entirely in the TROUGH (the looseness
   of `peak ≤ gᵢ·sᵢ`), NOT in the gap.**

**Why this does NOT close (no progress over the wall):**
- **It is a RESTATEMENT, not a reduction to something easier.** `gᵢ < 2·S₀/sᵢ`
  is *exactly equivalent* to `cᵢ < 2·S₀` (via `peak ≈ gᵢ·sᵢ`), hence to
  `at_most_one` (the cont. 84 IFF). No leverage is gained by switching to gaps.
- **Orbit periodicity gives the AVERAGE, not the PEAK.** `Σ gaps = S₀` over `sᵢ`
  gaps ⟹ mean `= S₀/sᵢ`; bounding the *max* gap from the mean is the
  average→peak wall cont. 92 already identified (orbit-telescoping lead #1).
  Periodicity does not cross it.
- **The circularity persists.** Proving `i` never waits > 2× its mean requires
  bounding the OTHER delegates' max credit while `i` waits — i.e. `at_most_one`
  itself. Conservation alone (`Σc = 0`, `c > −S₀`) yields only the `D`-dependent
  `c < (D−1)·S₀`, not the constant `2·S₀`; the cap closing `(D−1) → 2` is the
  proportionate-fairness/`H(D)` content (cont. 77 Adler), tight at 2.

**Net (cont. 95):** the inter-win-gap framing — the last residual lever not
attacked head-on — is now mapped: it is the standard fair-queueing deficit
object, it is provably EQUIVALENT to the target (not easier), and it lands on the
same average→peak coupling. The one new closed sub-case (pure equal cluster:
`g = 2·mean − 1`, `c+s = S₀`) is exact but not reachable-general. Fallback gate
`#{c+s ≥ 2·S₀} = 0` reconfirmed (max real `c` ≤ ~1.3·S₀ on this family). No theory
scaffolding (cont. 83/86/91/92/93/94 precedent). Reproducible:
`notes/mtf_interwin_gap.v`.

## 6. The proven SUBSTRATE any P-proof inherits (build on these)

- `credit_lower_bound` — `−S₀ < c` (proven; the lower companion).
- `nemkovych_structural_relation` — `c_i(n) = n·s_i − k_i(n)·S₀` (credit ≡ deficit).
- `orbit_periodic_at_total_stake` — over `S₀` ticks each delegate wins exactly
  `s_d` times, credits return to 0 (P need only hold on ONE period).
- `tick_max_credit_recurrence` — `M' = max(P¹−S₀, P²)` (exact dynamics).
- M-drift: `winner_within_max_stake_of_max`, `max_credit`,
  `credit_tick_le_max_plus_stake`, `loss_run_credit_growth`.
- `tick_preserves_length`, `reachable_preserves_length` (cont. 85).

## 7. Move-to-front (parked candidate, `theories/SwrrMtf.v`, cont. 85)

The proto's REAL tie-break is move-to-front (dynamic), modeled axiom-free as
`tick_mtf` (= same credit dynamics; winner moved to list front; tie-break =
earliest in list).  Empirically tighter than the abstract `2·S₀` (ceiling
`≈ 1.46·S₀`, ZERO near `2·S₀`; **NB the older "1.23·S₀" figure was under-
explored — corrected in §5.3 cont. 92**).  BUT its natural phantom (the
credit-sorted list) is FALSE
(`mtf_list_not_credit_sorted`: at step 6 of `[1,1,3,3,3]` the recency-front
`−4` exceeds a later `−5`).  Parked — retriable under DIFFERENT hypotheses
(a tighter enforced cap, a recency/credit-drift relation, a discrepancy bound),
NOT under the credit-sorted invariant.  `min_stake_bound`/`min_stake_total`
also live here (s_min realism, inert per §5).

**cont. 88 — `tick_mtf` now instantiates the modular closure (axiom-free).**
The credit-upper-bound closure is now PARAMETRIC on the transition
(`SwrrSpec.credit_upper_bound_via_transition`), instantiated for both `tick`
and `tick_mtf` (`credit_upper_bound_mtf_via_transition`, SwrrMtf.v §E).  The
MTF substrate (winner = argmax `c+s`; state correspondence; wf/cap/total
preservation) transfers because `tick_mtf`'s output is a PERMUTATION of the
same per-tick credit map (`move_to_front_perm`); Compute-verified before
refactoring.  This CONCRETISES the target to the proto rule and shares all
infra — but the OPEN obligation is unchanged: a sufficient + trajectory-
dischargeable `P_inv` for `reachable_via tick_mtf` (the SAME §7.1/§7.2 wall —
no single-state invariant is tick_mtf-inductive).  So MTF is no longer "parked"
at the closure level; it is parked at the `P_inv`-discharge level, exactly like
`tick`.

### 7.1 cont. 86 — the recency route, exhausted by Compute (negative)

Pushed the MTF recency angle three ways on the real `tick_mtf`; ALL fail (see
§5 rows J1/J2/J3).  Findings:
- **High cluster is tiny but not local.** `#{c+s ≥ 1.2·S₀} ≤ 1` and
  `#{c+s ≥ S₀} ≤ 2` on every reachable state (D=6..12, both orders + MTF), and
  the most-recent winner (front) is never high.  So `at_most_one` holds with a
  huge margin — but the threshold/count invariants that express it (J1, J2) are
  **true-on-orbit and NOT tick-inductive** (`ceJ1`/`ceJ2` are structurally
  admissible — wf, cap, `Σc=0` — yet break under one `tick_mtf`; siblings of CE3).
- **Recency-depth is the WRONG coordinate.** The envelope `B(depth)` is
  non-monotone: it peaks `~1.4·S₀` in the front-third and is low at the back,
  because MTF mixes high-turnover BIG delegates (churn at the front, drive the
  peak just before winning) with low-turnover SMALL delegates (sediment at the
  back, plateau `~0.8·S₀`).  The peak is `stake`-driven, not depth-driven.
- **Stratify-by-stake collapses to the gap wall** (§5): "small delegates never
  reach `2·S₀`" rests on `c ≲ S₀`, which is the *average*-gap credit; the
  worst-case inter-win gap is `~2·S₀` (cont. 82/84), so it is not free.

CONCLUSION (cont. 86): **under MTF too, no single-state invariant (sorted,
threshold, count, recency-envelope) is tick-inductive, and the stake cap is not
a lever.**  This confirms on the *real proto order* what CE3 showed for the
abstract order: the property is irreducibly TRAJECTORY-level.  The only family
CE3/`ceJ` cannot kill is a **global trace/amortised** argument (non-local by
construction) — that is the next thing to try, not another local invariant.

### 7.2 cont. 86 — the non-local / optimality angle: HOLE, but two banked facts

Tried the one CE3-immune family — a global argument via scheduler **optimality**.
Idea: if max-deficit MINIMISES max-lag, then `sup c` = the *intrinsic
discrepancy of the density vector* (trajectory-free, hence CE3-immune), and
bounding it `< 2·S0` becomes a static density question.  **The angle has a HOLE,
caught by Compute before investing in a proof:**

- **`optimal ≤ S0` for ANY density — BANKED axiom-free (cont. 87,
  `optimal_le_S0` + state corollary `optimal_lag_le_total` in SwrrSpec.v §4.y†).**
  A schedule with `w_i(n) ≥ ⌈n·s_i/S0⌉ − 1` exists by EDF feasibility
  (`Σ_i ⌈n·s_i/S0⌉ < n + D` ⟹ `Σ_i(⌈⌉−1) ≤ n`, lemma `sum_tgt0_le_n`), and it
  gives `c_i ≤ S0` (lemma `deadline_lag_le_S0`).  So the achievable optimum is
  `≤ S0` — *with the right tie-break*.  Formalised as PER-HORIZON feasibility
  (for each n, a one-win-per-step assignment summing to n with all lags ≤ S0
  exists); cross-horizon schedule consistency is the standard EDF result, cited
  not re-formalised.  `Print Assumptions optimal_le_S0` = Closed; carries no
  `order`/Hypothesis (pure ceiling arithmetic).  This is a genuine sub-theorem
  (NOT dead scaffolding): it pins the hierarchy below and is design-relevant
  (an EDF tie-break gives a tight S0 bound).  It does NOT discharge the proto
  rule (next bullet) — neither closes nor weakens F-02.
- **max-deficit is NOT optimal.**  `Compute` on CE-OVER `[1,1,1,8,8,8]` S0=27:
  the real rule (MTF/max-deficit) reaches `c = 28 > 27 = S0`.  Since optimal
  `≤ S0`, max-deficit is strictly suboptimal.  (The early "7/7 MTF = brute
  optimal" was a small-`D` artifact: `S0 ≤ 9` coincides, `S0 = 27` does not.)
  So "optimal `< 2`" does NOT bound the proto rule — the reduction fails.

**Hierarchy established (the `2·S0` is a worst-tie-break artifact):**
`  optimal S0  <  proto max-deficit/MTF ~1.46·S0 (ceiling; A² sup ~1.5·S0)  <  abstract worst order 2·S0.`
(`~1.23` corrected to `~1.46` in §5.3 cont. 92 — prior probe was D≤8-limited.)

**Residual, reframed (cont. 86):** bounding `c(max-deficit) < 2·S0` ⟺ bounding
the **suboptimality** of max-deficit over the proven `optimal ≤ S0` by `< S0` —
a *competitive-analysis* shape (greedy-excess-over-optimal), genuinely different
from the dead local-invariant family, though it recurses back onto `P²` and is
not obviously easier.  `optimal ≤ S0` is provable and design-relevant (an EDF
tie-break would give a tight `S0` bound) but does NOT discharge the proto rule.

**cont. 89 — the competitive form is now a banked INTERFACE (not a closure).**
`credit_upper_bound_via_competitive` (SwrrSpec.v §4.y§) discharges `c < 2·S0`
from (i) achievability `opt s ≤ total_stake s` (= `optimal_le_S0`'s content) and
(ii) competitive `c < S0 + opt s`.  Axiom-free, transition-parametric.  It is a
SECOND modular interface (sibling of `credit_upper_bound_via_abstract_P`), the
trajectory/CE3-immune one — but it does NOT reduce difficulty: at `opt := S0`
premise (ii) IS the goal (circular), and at a tight `opt` (< S0) premise (ii) is
strictly stronger than the goal (and the proto credit really exceeds S0 — the
28>27 Compute above), recursing onto `P²`.  So §8's characterization stands: the
competitive form MAPS the residual into competitive-analysis shape (the live
research target) without closing it.  Lands in the "harder-than-goal" column of
§4, alongside the c+2s rung.

## 8. Net characterization

> **P is the weakest reachable-state predicate that is (i) trajectory-level,
> (ii) win-ORDER-sensitive, and (iii) forces `P²(n) < 2·S₀`.  Every strictly
> weaker structural form (single-state, win-count, per-delegate, uniform-gap,
> pairwise, credit-sorted, equal-stake-cluster-band) is proven insufficient or
> false; every sufficient form found so far (`c+2s`, `bounded_gap`) is harder
> than the goal or has no true reachable instance.**  Nothing proven lives in
> the gap between "sufficient (too strong/false)" and "necessary shape" — that
> gap is the unclosed research content.  The discharge difficulty is provably
> pinned to `at_most_one_near2S0` (cont. 84 IFF), so no axiomatization makes it
> easier; the only path is to EXHIBIT an interface-`P` (§3), likely from a NEW
> hypothesis or the move-to-front model under a non-sorted invariant (§7).
>
> **cont. 94 refinement of the residual locus.** The MTF anti-starvation is now
> measured sharply (equal-stake clusters stay within `S₀` exactly, §5.5) — but it
> is per-cluster and VACUOUS for singleton/distinct-stake delegates, which are
> exactly the ones driving the ceiling. So the residual difficulty is pinned to
> the **singleton/distinct-stake regime**, where `tick_mtf` and the abstract
> `tick` share structure and only the (open) H(D)/amortised content separates
> 1.46·S₀ from 2·S₀. A closing `P_inv` must control a single delegate's deficit
> across its inter-win gap — the trajectory wall (§7.2/cont. 92), not a recency
> invariant.
