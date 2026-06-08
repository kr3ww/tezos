# C2 — `credit_upper_bound_harmonic` (`c < H(D)·S0`, unconditional)

> ## ⛔ C2 CLOSED — NOT PROVEN (cont. 111, 2026-06-08; user decision)
>
> `c < H(D)·S0` is TRUE (empirically validated: reachable lag ≤ 0.6·H(D), 0
> crossings) but is an **unprovable-by-our-means reachability conjecture** — every
> candidate invariant is reachability-only, NOT single-tick-local. Four routes
> exhausted (Φ potential A / static potentials / per-rank B / orbit charging —
> cont. 105–110), plus the "constrain the stakes" brainstorm (cont. 111, below):
> a stake cap does NOT make a realistic case tractable (the multi-scale hardness
> persists under `max_stake_third`; only the unrealistic `x ≤ ~1/D` restores
> locality). The genuine route is the full Adler-SPAA-2003 charging argument over
> traces — a heavy dedicated sub-project, not opened.
>
> **What is BANKED** (`theories/Harmonic.v`, 0 admits, carries only the 4 standard
> classical-Reals axioms): the reduction `credit_le_harmonic_of_Phi`, the base
> case `Phi_le_exp_harmonic_clean`, and `incr_term_bound`. **As of cont. 112,
> `Harmonic.v` is EXCLUDED from `_CoqProject`** (kept on disk as a reusable partial
> result; it was the only theory using `Stdlib.Reals`) so the BUILT project is
> strictly **0-axiom project-wide**. The **headline** (fairness=exact-period
> proportionality, `credit_bound` `(−S0,(D−1)·S0]`, P1/P2/P4) is fully axiom-free,
> INDEPENDENT of C2. C2 only ever tightened a CONSTANT (linear `(D−1)` → log
> `H(D)`) on an already-proven bound; closing it costs the headline nothing. To
> resume C2, re-add the `theories/Harmonic.v` line to `_CoqProject`.
>
> **Resumption note:** the only handle is the Adler trace charging. Do NOT re-walk
> the four static/single-state routes (refuted-routes table below). The rest of
> this file is the full design record, kept for that potential sub-project.

**Goal (directive):** tighten the banked unconditional ceiling
`credit_upper_bound_unconditional` (`c ≤ (D−1)·S0`, cont. 96/104) from LINEAR to
LOGARITHMIC: prove `max_d c_d < H(D)·S0` where `H(D) = Σ_{k=1}^{D} 1/k`,
UNCONDITIONALLY (no `max_stake_third` cap). `H(D)` does NOT recover the false
`2·S0` (F-02 RESOLVED-NEGATIVE) — `H(4)=2.08 > 2`, it is a genuinely different
(weaker-per-D-for-small-D, much-stronger-than-linear-for-large-D) target.

This is cont. 91's deferred "amortised potential — a DESIGN task with no cheap
screen", now SCREENED. Status after cont. 105: **bound VERIFIED true; the
obvious proof routes are screened-DEAD; no working amortised argument yet.**

## Verify-before-proving (cont. 105) — artifact `test/swrr_harmonic_screen.ml`

Runs the CERTIFIED extraction `SwrrModel.tick` (SCREEN-FIDELITY compliant,
[[feedback-screens-must-run-proto]]). `c_i(n) = n·s_i − w_i·S0 = S0·lag_i`, so
`c < H(D)·S0 ⟺ max lag < H(D)`. Sections A–J:

1. **The bound HOLDS, with margin.** Worst realised `sup_def/H(D) = 0.58` (at
   `7scales×2`, D=14). No row ≥ 1 across geometric ladders, pure powers, Adler
   harmonic-shape `s_i=round(C/i)`, homogeneous, ridge sweeps. The cont.100 CE
   `(1,10,100,1000,10000,100000)×5` (D=30, the `2.045·S0` witness that killed
   `c<2·S0`) sits at ratio 0.51 — comfortably under `H(30)=3.995`.

2. **The bound is LOOSE, not tight (for constructible inputs).** Base-4 ladders
   ×2 pushed to D=22 / S0=2.8M keep `ratio ≈ 0.45–0.53`; it does NOT climb
   toward 1. Adler's "tight at `H(D)`" needs pathological weights beyond compute
   range. So `H(D)·S0` is a SAFE ceiling (~2× headroom) for any realistic input.
   Curiously the Adler harmonic-shape `s_i = C/i` gives LOW deficit (ratio
   ~0.15–0.20); the worst constructible family is **geometric scales × small
   multiplicity** (mult=2 worst), the same multi-scale-cluster regime as the
   cont.100 CE.

3. **Geometric threshold-decay is the real phenomenon.** `#{c_i ≥ θ·S0}` decays
   ~geometrically: `(1..100000)×5` gives `15 → 8 → 4 → 1` as θ = `0.5 → 1.0 →
   1.5 → 2.0` (halving per 0.5·S0, i.e. ~÷4 per S0). This is what *should* drive
   a `max c ≲ S0·log D` bound — but proving the decay is the hard part (see
   below: conservation alone does NOT give it).

## Refuted proof routes (do NOT re-walk)

| Route | Why dead | Evidence |
|---|---|---|
| **conservation only** (`Σc=0`, `c>−S0`) | gives only `#{c≥kS0} < D/(k+1)` ⟹ `max < (D−1)·S0` — LINEAR. Beating linear REQUIRES the greedy dynamics, not just conservation. This is the F-02 wall restated. | algebra; cont. 96 `credit_upper_bound_unconditional` |
| **partial-sum invariant** `S_j := Σ(j largest credits) < (H_D − H_{j−1})·S0` | **FALSE for j≥2** — measured `sup S_j/S0` exceeds RHS by up to 6× (j=2 ratio 1.25, j=8 ratio 6.0). Only j=1 (= the goal itself) holds. The classical sorted-partial-sum harmonic proof does NOT transcribe to this rule in this shape. | screen §F |
| **exponential potential, as a LYAPUNOV fn** `Φ = Σ base^{c_i/S0}` | NOT Lyapunov for any base ∈ {2, e, 4}: single-tick `ΔΦ⁺ = +0.18 … +3.07 > 0` on every family. Oscillates. — BUT note: this only kills the *monotone* use; as a **bounded** (non-monotone) potential at base `e`, `Φ ≤ e^{H(D)}` is the WORKING invariant (see breakthrough section below). | screen §J/§K |
| **ℓ² / excess potential** | already screened non-Lyapunov in cont. 91/92 (`Φ=Σc²/s` clean drift but small-stake-dominated; excess `Σmax(0,(c+s)−S0)` oscillates `ΔΦ⁺≈0.3·S0`). | `P_CHARACTERIZATION.md §5`, `notes/verify_drift.v` |
| **ANY symmetric convex potential `Σg(c_i)` as Lyapunov** | a homogeneous tick increases credit-spread, so by Jensen every symmetric convex `Σg` rises — one-line proof that exp/ℓ²/excess are ALL dead for Lyapunov use. A closing `J` must be stake-aware/asymmetric or trajectory-level. | cont. 107, screen §M |
| **barrier via Φ alone** (`Φ_pre > T ⟹ ΔΦ ≤ 0`, then `sup ≤ T + maxJump`) | `T_rise ≈ supΦ` (they coincide; sup is reached BY a rising tick, `r@sup>1`), so the barrier does not decouple — bounding sup needs an independent bound on `T_rise`, = the original problem. | cont. 107, screen §M |
| **ANY static sum-potential `Σg(c_i)`** (route 2: stake-weighted, concave power, rank-weighted top-heavy) | ALL rise — concave too (greedy-max-drop raises low-credit/high-`g'` terms), so the convex/concave tension is moot. Static level-sets see only conservation = linear `(D−1)S0`; beating it needs the greedy trajectory. Route (2) exhausted. | cont. 108, screen §N + §L |
| **per-rank lag bound** `λ_(j) ≤ Σ_{i=j}^D 1/i` (route B, integer) | reachability-only, NOT single-tick-local — adversarial saturating states cross in one tick (a rank-`j+1` delegate with `x > 1/j` exceeds `RHS_j`). Dead UNCAPPED (whale x→1) AND under `max_stake_third` (targeted near-cap rank-4 cluster, x=1/3, 26% overshoot). Random capped screen's "0 viol" = sampling false-positive. | cont. 109, screen §O/§P |
| **orbit charging** (Adler-style trace argument) | structure REAL (peak delegate's window: each blocker wins once, `peak ≤ H(#blockers)`) but NOT a single-state inductive invariant — needs weighted trace bookkeeping; heavy dedicated sub-project, not a clean handle. | cont. 110, screen §Q |
| **constrain stakes / "no whales"** | does not help realistically: `max_stake_third` still reaches `2.045·S0` (multi-scale below cap); locality needs the unrealistic `x ≤ ~1/D`. Lag tracks `H(#scales)` indep of `D`. Only equal-stakes ⟹ `c<S0` is clean (narrow). | cont. 111, screen §R |

### The exponential-potential algebra (for the record)

With the secant bound `base^{x}−1 ≤ x(base−1)` (x∈[0,1]) and winner-maximality
(`base^{c_i/S0} ≤ base^{(c_w+s_w−s_i)/S0}`), the Lyapunov condition `ΔΦ ≤ 0`
reduces to `Σ_i x_i·base^{−x_i} ≤ 1/base` with `x_i = s_i/S0`, `Σx_i = 1`. This
is FALSE for many tinies (`x_i→0 ⟹ Σ x_i base^{−x_i} → Σ x_i = 1 > 1/base`).
BUT this is a LOSSY bound — it inflates every tiny's credit to the winner-max,
whereas tinies actually carry small credit (a tiny wins ~s_i times/orbit, its lag
stays small). So the secant+maximality combo is too weak; a working exponential
argument would need to COUPLE `c_i` to `s_i` (formalise "small stake ⟹ small
credit"), which is itself a lag bound — circular at face value. Not obviously
dead, but not closed.

## ★ THE WORKING SUFFICIENT INVARIANT (cont. 105 breakthrough) ★

**`Φ(st) := Σ_i e^{c_i/S0} ≤ e^{H(D)}`** is a TRUE invariant on all reachable
states, and it implies the goal EXACTLY:

    e^{max_d c_d / S0}  ≤  Σ_i e^{c_i/S0}  =  Φ  ≤  e^{H(D)}
    ⟹  max_d c_d / S0  ≤  H(D)  ⟹  max_d c_d ≤ H(D)·S0.    ∎ (modulo Φ ≤ e^{H(D)})

(The first ≤ is just "one term ≤ a sum of positive terms" — trivially valid,
loose-but-safe.) The base MUST be `e` (not 2): `log_2 D > H(D)` for all D, so a
base-2 potential cannot reach the harmonic target; `log_e D = ln D < H(D)` works.

**Screened (screen §K), ZERO crossings, every family:**

| family | D | e^H(D) | supΦ | crossings |
|---|---|---|---|---|
| (1,…,100000)×5 (the cont.100 CE) | 30 | 54.33 | 41.07 | 0 |
| 7scales×2 | 14 | 25.83 | 19.46 | 0 |
| base4 10scales×2 | 20 | 36.52 | 25.74 | 0 |
| many tinies 4×60+600 | 604 | 1076.7 | 683.4 | 0 |
| many tinies 6×100+1200 | 1206 | 2148.9 | 1364.4 | 0 |
| 30 / 100 equal | 30/100 | 54.3/179 | 33.9/113 | 0 |
| powers 3^0..8 | 9 | 16.93 | 10.60 | 0 |

Margin ~25–40% everywhere. The many-tinies regime (which kills every other
potential) is FINE here — tinies have small `c_i`, so their `e^{c_i/S0}≈1` terms
just sum to ~D, never blowing Φ up.

### The per-tick inequality (the proof core)

Let `x_i = s_i/S0` (Σx_i=1), `q_i = c_i/S0`, `p_i = q_i + x_i` (post-increment),
winner `w = argmax_i p_i`. A tick does: all `+x_i`, winner `−1`. Then

    ΔΦ = Σ_i e^{q_i}(e^{x_i} − 1) − (1 − 1/e)·e^{p_w}.

Using `e^{x_i} − 1 ≤ x_i·e^{x_i}` (exact, x≥0):

    ΔΦ ≤ Σ_i x_i·e^{p_i}  −  (1 − 1/e)·e^{p_w}.

`Σ_i x_i e^{p_i}` is a **stake-weighted average** of `e^{p_i}` (weights x_i sum
to 1), and `e^{p_w}` is its max. Lyapunov (`ΔΦ ≤ 0`) ⟺ weighted-avg ≤
(1−1/e)·max ≈ 0.632·max — **FALSE for homogeneous** (all p_i equal ⟹ avg = max),
which is why Φ is not Lyapunov (§J: 30-equal rises +0.36). BUT homogeneous has
tiny Φ (maxc < S0), nowhere near `e^{H(D)}`. So the rise is harmless; the bound
`Φ ≤ e^{H(D)}` holds via self-correction, not monotonicity.

### Landed in `theories/Harmonic.v` (cont. 106) — base case + per-element brick

Three new lemmas, GREEN, 0 Admitted, axiom profile UNCHANGED (the same 4
standard classical-Reals axioms as `credit_le_harmonic_of_Phi`; `Print
Assumptions` confirms NO new/SWRR-specific axiom):

- **`Rharmonic_exp_lower : ∀ n, INR n + 1 ≤ exp (Rharmonic n)`** — the
  number-theoretic base fact `D + 1 ≤ e^{H(D)}` (⟹ `D ≤ e^{H(D)}`), by induction
  using `exp_ineq1_le` (`1 + 1/(k+1) ≤ e^{1/(k+1)}`) and
  `(k+1)·(1 + 1/(k+1)) = k + 2`. The analytic shadow is `H(n) ≥ ln(n+1)`.
- **`Phi_clean_entry_eq` / `Phi_le_exp_harmonic_clean`** — the **BASE CASE of the
  C2 invariant**: a clean entry (all credits 0; `is_valid_cycle_entry`'s
  `clean_genesis`) has `Φ = INR D ≤ exp(H(D))`. Every term is `exp 0 = 1`, so
  `Φ = D`, then `Rharmonic_exp_lower`. This is the directive's "holds at clean
  entry" — **DONE**.
- **`incr_term_bound : ∀ q x, exp q·(exp x − 1) ≤ x·exp(q + x)`** — the directive's
  "Start from the per-tick bound … use `exp_minus1_le`": the POINTWISE core of the
  ΔΦ bound's LHS `Σ_i x_i e^{p_i}`. (The ΔΦ identity tying it to `tick` — winner
  deducts S0 — and the contraction/coupling are the still-open step, below.)

### What remains (the genuine multi-session core) — the [reach_step] case

`Φ ≤ e^{H(D)}` is a **reachability invariant**, NOT (yet) shown single-tick-local
([[feedback-invariant-reachability-vs-local]]): rises happen near supΦ, with
~35% margin absorbing them, but a *crafted* type-valid state with Φ = e^{H(D)}−ε
might cross under one tick. (Confirmed structurally: an induction on
`is_valid_cycle_entry` — whose `reach_step` constructor IS "closed under tick" —
would need exactly single-tick-local preservation in the step, which §J shows is
FALSE for homogeneous states. So naive induction does NOT close it; a stronger
single-tick-preserved `J ⟹ Φ ≤ e^{H(D)}` is required.) The proof needs ONE of:
- (a) the **locally-inductive strengthening** of `Φ ≤ e^{H(D)}` — a `J` that is
  single-tick-preserved AND `⟹ Φ ≤ e^{H(D)}`. The self-correction "Φ large ⟹
  ΔΦ < 0" must be made precise (a contraction `Φ_post ≤ F(Φ_pre)` with fixed
  point ≤ `e^{H(D)}`); OR
- (b) a direct bound on `Σ_i x_i e^{p_i}` via the **stake-credit coupling**
  (high stake ⟹ low credit — itself a lag fact; break the circularity by joint
  induction). The weighted avg is dominated by high-stake/low-credit delegates,
  so `Σ x_i e^{p_i} ≪ e^{p_w}` in reality — the lossy "replace p_i by p_w" step
  is what fails for tinies; a coupling-aware bound avoids it.

### cont. 107 — barrier/contraction probe (screen §M) sharpens the open core

Extended `test/swrr_harmonic_screen.ml` §M (certified `SwrrModel.tick`) to measure
the per-tick dynamics a barrier/contraction proof would rely on. Per tick compute
the identity `ΔΦ = Ψ − (1−1/e)·e^{p_w}` (`p_i=(c_i+s_i)/S0`, `Ψ=Σe^{p_i}`,
`w=argmax p_i`); track `T_rise = max{Φ_pre : ΔΦ>0}`, `maxJump = max ΔΦ`, and at the
global-sup state the Lyapunov ratio `r = Σx_i e^{p_i} / ((1−1/e)e^{p_w})`
(`ΔΦ≤0 ⟺ r≤1`). Findings (every family, D≤604):

| family | D | e^H(D) | supΦ | T_rise | maxJump | T+J | r@sup |
|---|---|---|---|---|---|---|---|
| (1..100000)×5 (CE) | 30 | 54.33 | 41.07 | 41.04 | 1.00 | 42.04 | 1.098 |
| 7scales×2 | 14 | 25.83 | 19.46 | 18.69 | 0.77 | 19.46 | 1.461 |
| base4 10scales×2 | 20 | 36.52 | 25.74 | 25.20 | 0.62 | 25.81 | 1.372 |
| many tinies 4×60+600 | 604 | 1076.7 | 683.4 | 683.2 | 0.35 | 683.6 | 1.122 |
| 100 equal | 100 | 179.0 | 113.1 | 113.1 | 0.37 | 113.5 | 1.012 |

Three conclusions, all NEGATIVE for the easy routes — they pin down WHY the
`reach_step` case is hard:

1. **`T_rise ≈ supΦ`** (they nearly coincide). The barrier "above `T`, Φ
   non-increasing" is real but does NOT decouple from the sup: `T ≈ sup`, so
   bounding sup via `sup ≤ T + maxJump` is **circular** (it's an identity, not a
   bound). The sup is reached BY a rising tick (`r@sup > 1` everywhere). A barrier
   argument needs an INDEPENDENT bound on `T_rise` — exactly the original problem.
2. **`maxJump` is small and bounded (≤ 1.0, =1.00 at the CE).** Candidate clean
   lemma `ΔΦ ≤ 1` (UNVERIFIED as a theorem; the value varies 0.15–1.0, the round
   1.00 may be coincidental). Even if true it does not close (no lower bound on
   the rise locus — a path starting/ending at `Φ=D` over the orbit with per-step
   rise ≤ 1 can still peak high).
3. **★ Symmetric-convex impossibility (NEW, definitive).** A homogeneous tick (all
   stakes/credits equal) sends credits `{c}^D → {c+S0/D}^{D−1} ∪ {c−S0(D−1)/D}`,
   which INCREASES spread. By Jensen, EVERY symmetric convex `Σ g(c_i)` strictly
   rises on it. So NO symmetric convex potential of the current credits — `exp`
   (this Φ), `ℓ²`, excess, ALL of them — can be single-tick Lyapunov. This is the
   structural reason the whole symmetric-potential family is dead (cont. 91/92/105
   screened them one-by-one; this is the one-line proof of why). ⟹ a closing `J`
   MUST be **stake-aware / asymmetric** (route (b) coupling, weighting terms by
   stake so the high-stake winner's drop outweighs the spread) OR **trajectory-
   level** (route over the whole orbit, not single-tick). The symmetric `Φ ≤
   e^{H(D)}` is a true REACHABILITY invariant but provably has NO symmetric
   single-tick-local strengthening.

Implication for the next phase: drop barrier-via-Φ-alone and symmetric potentials.
The live candidates are (b) the stake-weighted/asymmetric potential (note that
`Ψ=Σ(s_i/S0)e^{c_i/S0}` §L also rises — so a naive stake weight is not enough; the
winner-aware correction is the missing ingredient) and the orbit-level argument
(Φ periodic with period `S0/gcd`, returns to `D`; bound the excursion max).

### cont. 108 — route (2) static asymmetric potential SCREENED-DEAD (screen §N)

Tested the route-(b) "stake-aware/asymmetric potential" candidates head-on.
ALL rise (not single-tick Lyapunov), on the certified `SwrrModel.tick`:

| candidate | form | result |
|---|---|---|
| concave power | `Σ(c_i/S0+1)^α`, α∈{.3,.5,.7,.9} | **RISES** (maxΔ +0.03…+0.09) every α; AND useless bound `max ≤ S0(D^{1/α}−1)` = 43–84000·S0 vs `H(D)≈4` |
| rank-weighted top-heavy | `Σ_j (1/j)·e^{c_(j)/S0}` (sorted desc) | **RISES** (maxΔ +1.14 CE, +0.50 powers) |
| stake-weighted (cont.105 §L) | `Σ(s_i/S0)·e^{c_i/S0}` | RISES |
| convex exp (cont.105 §J) | `Σ e^{c_i/S0}` | RISES |

The expected convex/concave tension (convex→tight-extraction-but-rises;
concave→Lyapunov-but-loose) turned out MOOT: concave RISES too, because the
dynamics is greedy-**max**-drop, not the symmetric spread — dropping the single
max-credit delegate while raising the D−1 low-credit ones increases the sum for
concave `g` (low credits have high marginal `g'`) just as it does for convex.

**★ Deep reason (the structural wall).** A static sum-potential `Σ_i g(c_i)` is a
symmetric function of the current credit vector; its only state-invariant content
is **conservation** `Σc_i = 0` — and conservation ALONE gives exactly the linear
`(D−1)·S0` ceiling (cont. 96 `credit_upper_bound_unconditional`). Beating linear
to reach `H(D)` REQUIRES the greedy SELECTION history (which delegate is picked
when), which is a **trajectory** property, NOT a level set of any static function
of the current credits. This is the SAME wall that made F-02's `2·S0` a
reachability conjecture. ⟹ **route (2) is exhausted.** No static potential
(symmetric or weighted, convex or concave or rank-based) closes C2.

**Remaining route = trajectory/orbit-level ONLY:** either (i) the integer
threshold-count `N_k = #{c_i ≥ k·S0}` with a DYNAMIC count-invariant that uses the
greedy rule (conservation alone = linear; the rule-aware decay is the unfound
piece, notes §H + ARCHITECTURE FORK integer route), or (ii) an amortised
inter-win-gap argument over the orbit (cont. 92/95 explored this for the weaker
`2·S0` and hit the "average-not-peak" / restatement walls). Both are genuine
multi-session research with NO identified handle as of cont. 108. The base case
(`Phi_le_exp_harmonic_clean`) + reduction (`credit_le_harmonic_of_Phi`) remain the
banked, axiom-free-mod-Reals partial result; the `reach_step` invariant
`Phi ≤ exp(H(D))` stays an empirically-validated reachability conjecture
(screen: 0 crossings, margin ~0.4).

### cont. 109 — route B (integer per-rank lag bound) SCREENED-DEAD (screen §O/§P)

The trajectory/integer route's natural invariant is the **per-rank sorted-lag
bound** `λ_(j) ≤ RHS_j := Σ_{i=j}^{D} 1/i` (`λ_i = c_i/S0`; `j=1` IS the C2 goal
`λ_(1) ≤ H(D)`). §O: it HOLDS on all reachable trajectories (worst ratio 0.72) and
looks single-tick-local there. But §P (the DECISIVE adversarial test — construct
ARBITRARY type-valid saturating states `Σc=0`, `c>−S0`, per-rank-pre, near the
boundary, with whale stakes + random stake↔lag pairing, ONE `SwrrModel.tick`,
check post):

| regime | result |
|---|---|
| **UNCAPPED** (C2 unconditional) | **4 single-tick-local violations**, worst post `1.024·RHS`. Witness D=8, S0=1534, `(stake,credit)`=`[(130,−177);(34,1879);(4,−1400);(8,−1476);(32,−1481);(986,1056);(315,3132);(25,−1533)]` — whale stake 986 (x=0.64); tick clusters 3 delegates at λ≈1.247, rank 3 = 1.247 > RHS₃=1.218. |
| **`max_stake_third`** random | 0 violations in 136k feasible (worst 0.975) — **FALSE POSITIVE** (under-sampled the near-cap mid-rank saturating states). |
| **`max_stake_third`** TARGETED (whale tuned to x≈1/3 at a saturated mid-rank) | **185 829 violations**, worst post `1.26·RHS` (D=12, rank 4, x_whale=0.333). |

So the per-rank bound is **reachability-only, NOT single-tick-local — even under
`max_stake_third`.** Mechanism: a delegate at rank `j+1` (bound `RHS_{j+1}`) with
stake fraction `x` rises to `RHS_{j+1}+x`; since the harmonic gap
`RHS_j − RHS_{j+1} = 1/j`, any `x > 1/j` crosses `RHS_j`. Uncapped `x→1` breaks low
ranks; under the cap `x ≤ 1/3` breaks ranks `j ≥ 4` (where `1/j < 1/3`) via the
cluster effect (winner-drop + small-stake-rise + whale-rise landing together).
This is the SAME multi-scale-cluster flavor as the cont. 100 F-02 CE.

**Methodology note ([[feedback-test-hypothesis-sufficiency-first]] /
[[feedback-verify-property-before-proving]]):** the random capped screen's "0
violations" would have sent a Rocq induction down a wall; the TARGETED adversarial
construction (verify-before-proving) caught the non-locality first. The
`single-tick-local✓` on trajectories was the reachability illusion
([[feedback-invariant-reachability-vs-local]]).

### ★ CONCLUSION (cont. 109): every natural invariant for C2 is reachability-only

Route A (`Φ = Σe^{c_i/S0} ≤ e^{H(D)}`, cont. 105–108) and Route B (per-rank lag,
cont. 109), capped or not, are ALL reachability-invariants, NOT single-tick-local.
The harmonic ceiling is a property of the reachable set's distance-from-boundary
(reachable states sit at ratio ≤ 0.72), not a locally-inductive invariant — the
SAME wall as F-02's `2·S0`. No static-state invariant (potential OR per-rank)
closes C2; a genuine closure needs a multi-step / orbit-amortised argument that
encodes the selection history, for which no handle is identified. **Recommend
STOP C2** (headline unaffected, C2 optional); keep the banked reduction + base case
+ `incr_term_bound`; `c < H(D)·S0` stands as an empirically-validated reachability
conjecture (screen: reachable ratio ≤ 0.72, 0 trajectory crossings).

### cont. 110 — orbit/trajectory CHARGING argument probed (screen §Q)

Last route (per user): the orbit-amortised charging argument encoding the
selection history. Screen §Q finds, at the global-peak-lag state, the peak
delegate `m`'s starvation window `(t0,T]` (since `m`'s previous win) and the
winners therein. Structure across families:

| family | D | peak-lag | H(D) | window | distinct blockers | win-counts | H(#blk) |
|---|---|---|---|---|---|---|---|
| (1..100000)×5 CE | 30 | 2.046 | 3.99 | 7 | 6 | [1×6] | 2.45 |
| 7scales×2 | 14 | 1.894 | 3.25 | 3 | 2 | [1,1] | 1.50 |
| base4 10scales×2 | 20 | 1.772 | 3.60 | 3 | 2 | [1,1] | 1.50 |
| 30 equal | 30 | 0.967 | 3.99 | 30 | 29 | [1×29] | 3.96 |

**The harmonic signature IS real:** every blocker wins exactly ONCE in the peak
window, and `peak-lag ≤ H(#distinct-blockers) ≤ H(D−1) < H(D)` (Adler SPAA 2003).

**But it is NOT a clean inductive invariant — two blockers:**
1. "Each blocker wins once" is SPECIFIC to the peak delegate (high-stake, short
   window). For a TINY delegate (`x≈0.01`) starving, a whale blocker wins hundreds
   of times — so it is NOT a general selection invariant.
2. "Each blocker once" alone gives only `gap ≤ D−1` ⟹ the LINEAR `(D−1)x_m`, NOT
   harmonic. The harmonic gain needs the WEIGHTED charging (blockers' stakes +
   credit-comparison along the window), not raw counts.

⟹ the charging structure is the genuine (literature) route, but it is **intricate
trajectory bookkeeping over traces** (windows, blocker-climb, weighted charge),
NOT a single-state inductive invariant. Formalising it in Rocq is a substantial
multi-session effort with real risk — the same "average-not-peak / restatement"
walls cont. 92/95 hit for `2·S0`. No clean handle found. The empirically-validated
reachability conjecture (`c < H(D)·S0`, reachable ratio ≤ 0.72) stands; closing it
remains open. **Recommend STOP** unless committing to the full Adler-charging
trace formalisation as a dedicated multi-session sub-project.

### cont. 111 — "constrain the stakes / no whales" brainstorm (screen §R)

Tested whether bounding the stake distribution gives a tractable conditional C2.
Screen §R (geometric ladders, vary #scales `k`, multiplicity, base/ratio):

- **The max lag tracks `H(k)` (`k` = #distinct stake scales), INDEPENDENT of `D`.**
  Fix `k=4`, grow mult (`D:4→200`): peak `1.00→1.67→1.85→1.88` — SATURATES at
  `~0.9·H(4)`, never approaching `H(D)`. Grow `k` at fixed mult: peak `≈0.8·H(k)`.
  Small ratio (base 2: stakes 1,2,4,8) → peak `0.89 < 1`; base 100 → `1.87`.
- ⟹ a set "5 whales + 1000 dust" has lag `~H(2)`, NOT `H(1005)`. `H(D)` is loose;
  `H(k)` (or the log-spread) is the real governing quantity.

**But "no whales" does NOT yield a tractable REALISTIC conditional:**
1. Capping the max stake does not kill it: the cont.100 CE already satisfies
   `max_stake_third` and reaches `2.045·S0` (multi-scale structure BELOW the cap).
   The per-rank bound stays non-local under `max_stake_third` (cont. 109).
2. The cap that restores single-tick-locality is `x ≤ ~1/D` (no above-average
   delegate) — unrealistic AND it only yields `c < ~S0` (near-equal) anyway.
3. `max/min` is huge on mainnet (dust vs whales), and the high-lag delegates are
   the LARGE ones, not the dust — so "bounded ratio" is both unrealistic and not
   the right lever.

**Only clean conditional win = equal stakes ⟹ `c < S0`** (balanced-word /
Bresenham: greedy = round-robin keeps `|w_i − w_j| ≤ 1`, single-tick-local,
provable, axiom-free) — but it is a special case with no mainnet relevance. Not
pursued; recorded as the one tractable sub-result if a demonstrative conditional
is ever wanted.

### ⚠ ARCHITECTURE FORK — Reals vs integer/rational

The potential `e^{c/S0}` is **transcendental** (real-valued). The current
`SwrrSpec.v` is entirely over `Z`. Formalising the `Φ`-argument needs either:
- **Reals route** (`Stdlib.Reals` / Coquelicot): work with `exp`, convexity
  (`e^x−1 ≤ x e^x`), `ln`/`H(D)`. Cleanest match to the math above, but a NEW
  heavy dependency + skillset bolted onto a Z-based spec, and the `Z↔R`
  embedding of credits/stakes adds friction. The final theorem statement
  `max c ≤ H(D)·S0` can still be stated over `Q`/`Z` (H(D) rational) with the
  real `Φ` only INTERNAL to the proof.
- **Integer/rational route**: avoid `e` entirely. Either (i) a polynomial/
  rational surrogate potential `Σ (1 + c_i/(k·S0))^k`-style that → e^{c/S0} but
  stays in Q (messier inequalities), or (ii) the **integer threshold-count**
  argument on `N_k = #{c_i ≥ k·S0}` (§H geometric decay) — fully combinatorial,
  but conservation alone gives only the linear `N_k < D/(k+1)`; the decay needs
  an integer inductive invariant on the count-vector that I have NOT yet found.

**This fork is the first decision for the proof phase** — it determines the whole
formalisation. Recommend the Reals route (the math is clean and the breakthrough
invariant is native to it); the integer route trades a dependency for messier
algebra and an unfound count-invariant.

**RESOLVED (cont. 105): Reals route chosen + reduction landed — with an AXIOM
COST now made concrete.** `theories/Harmonic.v` (in `_CoqProject`, GREEN, 0
Admitted) proves the COMPLETE reduction half:
`credit_le_harmonic_of_Phi : (total_stake st > 0) → Phi st ≤ exp(H(D)) →
Forall (λ d, IZR (d_credit d) ≤ Rharmonic (length st) · S0R st) st`,
plus `exp_le_inv`, `Phi_denom_nonneg`, `Phi_denom_ge_term`. The C2 invariant
`Phi st ≤ exp(H(D))` is the caller-supplied premise (explicit ∀-arg, NOT an axiom
— discharging it on `reachable_in_cycle` is the open core).
⚠ **`Print Assumptions credit_le_harmonic_of_Phi` reports 4 axioms** —
`Classical_Prop.classic`, `functional_extensionality_dep`,
`ClassicalDedekindReals.{sig_not_dec, sig_forall_dec}` — inherent to Stdlib
`Reals` (classical real analysis). So C2 is NOT "Closed under the global
context"; it is the ONLY theory carrying axioms. The Z-based fairness/core
results are unaffected (still fully axiom-free). If strict project-wide
axiom-freeness is required, pivot to the QArith integer/rational route (keeps
0 axioms, costs the unfound count-invariant). **Pending user acceptability call.**

**cont. 106 (this session): base case + per-element brick LANDED** (see "Landed
in theories/Harmonic.v" above). The induction's BASE CASE is now fully proven;
the open core narrows to the `reach_step` (per-tick) case, which needs the
single-tick-preserved strengthening `J` of route (a) or (b) — NOT achievable by
induction on `is_valid_cycle_entry` alone.

Realistic estimate: ~2–4 sessions from here (the base case is closed; only the
contraction/coupling step `J` remains, which is the research-grade locus).
Per [[feedback-verify-property-before-proving]] / the cont. 83/86 precedent, NO
non-closing scaffolding has been added to the `.v` theories — `SwrrSpec.v` axiom
profile is unchanged pending the architecture decision.
