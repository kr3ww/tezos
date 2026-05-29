# SWRR credit-bound — opening the dynamical attack

**Update (2026-05-29, cont. 71) — LAG-COORDINATE REFRAMING (the new entry
point; read this first, it supersedes the raw-credit §2).**  No new screens
(the property is already validated D-uniform on proto code, TC_F02d).  This
session re-derived the obligation in *normalized lag coordinates*, which makes
the attack much sharper than the raw-credit `M_new = max(P2, P1−S0)` form.

**Coordinates.**  Let `w_d = s_d/S0` (so `Σ w_d = 1`, and `max_stake_third`
becomes `w_d ≤ 1/3`) and `L_d(n) = c_d(n)/S0`.  By Nemkovych,
`L_d(n) = f_d(n) − k_d(n)` = (fair share of wins by tick n) − (actual wins) =
the **service lag**.  Invariants: `Σ_d L_d(n) = 0` (= `total_credit_zero`),
`L_d(0) = 0` (clean genesis).  The priority is `c_d + s_d = S0·A_d` with
`A_d := L_d + w_d` the **augmented lag**, `Σ_d A_d = 1`.  Tick dynamics:
- winner `w = argmax_d A_d` (proto tie-break = **move-to-front-on-win**, see
  `swrr_sampler.ml:173-219`: among equal `c+s` the *first in the current
  credit_list* wins, and the winner is consed to the front);
- **losers** `L_d ← L_d + w_d = A_d`;  **winner** `L_w ← A_w − 1 = A^{(1)} − 1`.

The proto-order target `|c_d| < S0` is `−1 < L_d < 1`: *every delegate is
always within one win of its fair share*.  Lower half `L_d > −1` is the proven
`credit_lower_bound`.  Open prize = upper half `L_d < 1`.

**The crux recurrence (cleaner than §2).**  With `M(n) = max_d L_d(n)` and
sorted augmented lags `A^{(1)} ≥ A^{(2)} ≥ …`:

> `M(n+1) = max( A^{(2)}(n), A^{(1)}(n) − 1 )`.

Strong induction on `n` (IH: `M(t) < 1` for all `t ≤ n`):
- **Winner branch is FREE.**  `A^{(1)}(n) = max(L_d + w_d) < M(n) + 1/3 < 4/3`,
  so `A^{(1)} − 1 < 1/3 < 1`.  No work.
- **The whole problem collapses to `A^{(2)}(n) < 1`** = *at most one delegate
  with `L_d + w_d ≥ 1`* (i.e. `c_d + s_d ≥ S0`).  This is the proto-order
  at-most-one at the **`S0` threshold — exactly HALF the abstract `2·S0`
  Hypothesis** that CE2/CE3 killed statically.

**Static base case for the `S0` threshold: D ≤ 3.**  Two delegates with
`c+s ≥ S0` carry `c ≥ S0 − s ≥ 2S0/3` each (via `max_stake_third`), sum
`≥ 4S0/3`; with `Σc = 0` and the other `≤ D−2` delegates each `> −S0`
(`credit_lower_bound`), this forces `D − 2 > 4/3`, i.e. `D ≥ 4`.  So
`at_most_one (c+s ≥ S0)` — hence `|c| < S0` — is axiom-free for `D ≤ 3`.
(Smaller free-D reach than the `2·S0` lemma's `D ≤ 5`, as expected for the
tighter threshold.  A fresh `at_most_one_near1S0_at_D3` Rocq lemma is a cheap
in-repo record if wanted; the `D ≥ 4` tail is the dynamical core.)

**Why it is hard, pinned precisely.**  `#{d : A_d ≥ 1}` is **NOT** bounded by
`Σ A_d = 1`: the other delegates' `A_f` can each sit just above `−1`, so the
sum admits `Θ(D)` high-`A` delegates.  That is the O(D) wall — and exactly why
*static* fails (CE2/CE3 are such sum-admissible states) while the dynamics
save it.

**Move-to-front is load-bearing (cannot be abstracted away).**  `M(n+1)` is
NOT a function of the lag *multiset* alone: each `A_d` accrues its *own* `w_d`,
so the tie-break decides *which weight absorbs the `−1` reset*.  The proto
order and the lowest-id order differ *only on exact `c+s` ties*, yet:
- proto move-to-front on equal stakes ⇒ clean rotating round-robin ⇒ max lag
  `(D−1)/D < 1` (matches the observed ceiling);
- lowest-id on a tie-heavy non-equal-stake config drifts to `~1.25·S0 > S0`.

So the entire `S0`-vs-`1.25 S0` gap is a *tie-resolution* phenomenon ⇒ no
tie-break-agnostic proof of `|c| < S0` can exist; the proof must use the
move-to-front.

**The reframe that should unlock it: balanced words / scheduling deviation.**
`|c_d| < S0 ⟺ |k_d(n) − n·w_d| < 1` = *each letter's running count stays
within 1 of its ideal frequency* = the **deviation** of the winner sequence
viewed as a word over the alphabet of delegates with frequencies `w_d`.  The
selection rule `argmax (A_d) = argmax ((n+1)w_d − k_d)` is **max-deficit
sequential allocation** (apportionment / chairman-assignment / stride
scheduling).  The crisp, literature-connected sub-question:

> Does max-deficit sequential allocation with all frequencies `w_d ≤ 1/3`
> keep the per-agent deviation `< 1` at all times?

The `≤ 1/3` cap is precisely the lever the stride-theory verdict (§5 angle 3 /
cont. 70) said must be used — generic deviation is O(n), driven by a
near-weight-1 client, which `max_stake_third` forbids.  `no_consecutive_repeats`
(F-03) is the natural structural hook: it is the simplest *balancedness*
witness, and balanced ⇒ low-discrepancy ⇒ bounded lag.  Refs to chase next
session: Tijdeman "The chairman assignment problem"; Fraenkel / balanced
sequences; Waldspurger stride-scheduling deviation (MIT TR-667).

**Next-session entry point:** prove the deviation-`<1` lemma above (or find it
in the literature and port its invariant, which will be a trace/reachability
statement, not a static one).  The strong-induction skeleton + winner-branch
discharge are done on paper here; the single remaining obligation is
`A^{(2)} < 1` for `D ≥ 4`, i.e. the deviation bound.

---

**Update (2026-05-29, cont. 69).**  The dynamical attack was opened and
*stalled*; the §6 consolidation fallback was executed (in part).  What this
session established:
- **CE3 — `at_most_one_near2S0` is not statically tick-inductive**, proven
  AXIOM-FREE in `theories/StaticInsufficiency.v`
  (`at_most_one_near2S0_not_tick_inductive`, `Print Assumptions` = closed).
  Witness: `D=10, S0=30, stakes=[1;1;1;4×6;3], credits=[58;58;58;−24;−25×6]`
  satisfies wf + `Σc=0` + `max_stake_third` + window `(−S0,2S0)` + the
  at-most-one condition, yet one tick yields TWO delegates at `c+s=2S0`.  This
  is sharper than CE2: it kills the most direct discharge route (a one-step
  self-preservation induction on the Hypothesis), not just the stride-implies
  route.  CE2 (stride ⇏ at-most-one) is the complementary fact; CE3 did not
  need the stride machinery.
- **Every sum-potential is O(D).**  `Φ = Σ_d (c+s)_+` is non-increasing once
  max-priority `≥ S0` (the dangerous regime — 0 violations over the sweep) but
  its ceiling scales ≈`0.22·D`, so it cannot cap the max at `2S0`.  Threshold
  counts (`#(c≥S0)≤1`, `max(c+s)<1.3S0`) are uniform-in-D on *reachable*
  states but NOT statically inductive.  New screens:
  `experiments/a2_sweep/{phi_potential,topcount,static_induct}_screen.ml`.
- **The trace argument stalls on coupled circularity**: bounding one
  delegate's starvation gap needs a *lower* bound on the OTHER delegates'
  win-counts, which is the same goal (a global, not single-delegate, claim).
  The amortised-lag / `M_new=max(P2,P1−S0)` recurrence (§2) did not yield a
  provable uniform invariant this session.  Angles 2/3 (§5) remain open.
- **Discipline win**: a 200k *uniform* static-inductiveness screen reported 0
  CEs (false negative) — CE3 was found only by targeting the adversarial
  corner by hand.  See [[feedback-test-hypothesis-sufficiency-first]],
  [[feedback-sweep-range-adversarial]].

The remaining open prize is unchanged: a UNIFORM-D dynamical/trace proof.
The static walls are now doubly sealed (CE2 + CE3, both machine-checkable).

**cont. 69 research-direction refinement (read before the next attempt):**
1. *Angles 1 and 2 are EQUIVALENT to the core — do not re-derive them.*
   If `c_d(n) >= 2*S0` then at `n−1` delegate d was a loser, so the winner w
   had `p_w >= p_d >= 2*S0`, forcing BOTH `c_d(n−1) >= 5*S0/3` and
   `c_w(n−1) >= 5*S0/3` — i.e. two delegates near `2*S0` at `n−1` =
   `¬at_most_one_near2S0`.  So "prove `c < 2*S0`" ≡ "prove
   `at_most_one_near2S0`" (this is exactly the circularity `credit_upper_step`
   already encodes).  The single-delegate backward-induction (§5 angle 2)
   therefore yields nothing new; only a genuinely GLOBAL device can break it.
2. *Scheduling-theory verdict (§5 angle 3).*  This rule IS the basic stride
   scheduler (Waldspurger, pass = −credit, stride ∝ 1/s).  Its worst-case
   ABSOLUTE allocation error is **O(n)** — precisely the O(D) wall every
   sum-potential and counting argument hits here.  The O(n) worst case is
   driven by a single near-weight-1 client (extreme stride disparity).  Our
   setting FORBIDS that via `max_stake_third` (every weight ≤ 1/3).  *Hence
   the uniform-D bound is true only because of the BFT weight cap, and any
   proof MUST crucially use `max_stake_third`* — a Lyapunov/trace argument
   that ignores it cannot work (it would contradict the generic O(n) bound).
   Waldspurger's hierarchical-stride O(log n) error reduction reorganises the
   schedule and is not directly portable.  Margin to exploit: the spec needs
   only `c < 2*S0` while the reachable ceiling is `< 1.3*S0` (uniform,
   D∈[3,60]); a loose-but-uniform bound suffices.
   Refs: Waldspurger, "Lottery and Stride Scheduling" (MIT TR-667).
3. *Infrastructure is NOT the blocker — the building blocks already exist
   axiom-free.*  `tick_state_correspondence` (SwrrSpec.v) gives the exact
   post-tick credits (loser: `c+s`; winner: `p − S0`); `tick_winner_increment_ge`
   gives "winner = argmax priority".  Together they ARE the `M_new` recurrence
   (no need to formalise it separately).  The gap-counting attempt (bound the
   inter-win gap via "each intervening winner sheds ≥ 2*S0/3") was worked and
   confirmed to collapse into point 1's circularity.  What is missing is purely
   a GLOBAL device that caps the COUNT of simultaneously-high delegates across
   the whole trace — a Lyapunov/amortised statement that (a) is O(1) not O(D)
   (so not any `Σ_d`-potential) and (b) uses `max_stake_third` in the win
   SEQUENCE, not statically.  That is the entire remaining gap.

The original cont. 68 handoff follows verbatim.

---

**Status (2026-05-28, cont. 68).**  This note sets up a *fresh session* to
attack the one remaining proof obligation of the SWRR credit-bound layer —
discharging `at_most_one_near2S0_inv` for all D — via a **dynamical /
reachability** argument, after this session proved that *no static invariant
can close it*.  It is self-contained: a session opening it cold should be able
to act without re-deriving anything.

---

## 0. The obligation

`theories/SwrrSpec.v` carries exactly one Section Hypothesis in the
credit-bound chain:

```
Hypothesis at_most_one_near2S0_inv :
  forall st, is_valid_cycle_entry st -> at_most_one_near2S0 st.
```

where `at_most_one_near2S0 st` = at most one delegate has `c_d + s_d >= 2*S0`
(`S0 = total_stake`).  From it, `credit_upper_step` (proven) gives
`c < 2*S0` per tick, hence `credit_upper_bound`, `credit_bound`,
`P1_proportionality`.  Discharging it axiom-free closes the SWRR spec's last
assumption.

**Proven already (cont. 67, axiom-free):** `at_most_one_near2S0_at_D5` —
the Hypothesis holds for `length st <= 5`.  The residual is the **unbounded
D >= 6 tail**.

---

## 1. The decisive result of cont. 68: STATIC IS DEAD

**No static invariant of "stride strength" can close the bound.**  Proven by
explicit counterexample (verified, `experiments/a2_sweep` + a Python check):

> **CE2:** D=7, S0=30, stakes `[10,10,2,2,2,2,2]`, credits
> `[50,50,-20,-20,-20,-20,-20]`.
> Satisfies the **full Waldspurger stride invariant**
> `forall i j, |c_i*s_j - c_j*s_i| <= S0*(s_i+s_j)` (all pairs; tightest
> slack +60), **and** `Sum c = 0`, **and** `max_stake_third` (3*10=30=S0),
> **and** `credit_lower` (c=-20 > -S0=-30) — yet **two** delegates sit at
> `c+s = 60 = 2*S0`, so `at_most_one_near2S0` is **VIOLATED**.

(CE1, blunter: D=7, S0=9, stakes `[3,1,1,1,1,1,1]`, credits
`[24,-4,-4,-4,-4,-4,-4]` — satisfies stride but a single delegate has
`c = 24 = 2.67*S0`, violating even `c < 2*S0`.)

The stride invariant is the **strongest known static structural fact**
(empirically preserved on every tick: `stride_inv_screen` = 44684 partitions
x 5 orders x ~13.2M ticks, 0 CEs, S0 in [3,100], D in [2,12]).  It still
admits CE2 — because **CE2 is unreachable** from clean genesis (its credits
sit at 1.67*S0 / 2.67*S0; the empirical reachable ceiling is ~0.96*S0).

**Consequence:** the entire gap between "statically admissible" and "true" is
*reachability*.  Any static/algebraic invariant of comparable strength
(stride, Sigma c^2, sum bounds, bracket) admits unreachable violators and
therefore **cannot** discharge the Hypothesis.  This rules out, in one shot,
the whole family of static-augmentation attempts the project has cycled
through.  Closure **must** use the dynamics — how states are actually
produced.

### Methodology that produced this (reuse it)

Before investing in proving a hard auxiliary lemma (1) as a stepping stone to
goal (2): **assume (1), try to derive (2); invest in (1) only if it closes
(2).**  Cheaper still — search for a *static counterexample* satisfying (1)
but violating (2).  Finding CE2 cost minutes and saved the ~3-4 sessions a
Rocq proof of the stride invariant would have cost (it provably wouldn't have
closed anything).

---

## 2. The crux identity (the target of the dynamical argument)

Let `M = max_d c_d` and let `P1 >= P2 >= ...` be the priorities
`p_d = c_d + s_d` sorted.  After one tick (winner = argmax priority; winner
`c -= S0`, every delegate `c += s_d`):

> **`M_new = max(P2, P1 - S0)`.**

(Every loser's new credit *is* its old priority `p_d`; the winner's new
credit is `P1 - S0`.  Max over losers = `P2`.)  The winner branch `P1 - S0`
is strictly *decreasing*; the max-credit only grows through **`P2`, the
second-highest priority**.  So:

> `max credit < 2*S0` is preserved  <=>  `P2 < 2*S0`  =  `at_most_one_near2S0`.

And bounding `P2` one step needs `P3` bounded below it, which needs `P4`, …
— the bound **regresses through the order statistics**.  No fixed-threshold,
one-step invariant is preserved (a single winner-knockdown of ~S0 cannot
counter up to D-1 losers each rising by `s_d <= S0/3` past a threshold).
This is the precise shape of the obstruction; the dynamical argument must
break this regress with a trace-level / amortized device.

---

## 3. Empirical ground truth (from `at_most_one_near2s0_screen.ml`)

- **Uniform in D, no growth.**  Reachable `max c/S0` from clean genesis is
  *flat* across D = 4..40 (all 5 tie-break orders, 400 random multisets/D
  under `max_stake_third`, 1500 ticks): rises from 0.83 (D=4) to ~0.97 by
  D~10, then plateaus ~0.96.  **Never approaches 2.0.**  So a *uniform*
  (D-independent) bound exists — the target is uniform, not a D-relation.
- **near-count = 0 everywhere** (5200 trajectories): not one delegate ever
  reached `c+s >= 2*S0`.  The truth is even stronger than at_most_one
  ("zero near 2*S0"), with a 2x margin.
- **Scale-invariant in S0.**  Same multiset x1 vs x5 gives identical
  `max c/S0` (0.750000), while `D/S0` differs 5x.  So `D/S0` (and S0
  magnitude) is irrelevant — a units artifact.  The meaningful
  scale-invariant knobs are D and distribution shape; `max_stake/S0 ~ 0.10`
  and `avg/S0 = 1/D ~ 0.0046` on Mainnet (216 delegates).
- Documented worst case for an abstract (lowest-id) order is ~1.25*S0 (memory
  / RESUME note); the random screen topped at 0.97, i.e. under-covers the
  extreme — but flatness-in-D is robust and the ceiling is << 2*S0 either way.

---

## 4. What is proven and axiom-free (build on these)

In `theories/SwrrSpec.v`, all "Closed under the global context"
(modulo the section `order` param):

- `credit_lower_bound` : `-S0 < c_d` (over-service <= 1 win; the EASY
  direction, via winner_credit_plus_stake_pos + conservation).
- `tick_winner_increment_ge` : winner has max priority `c+s`.
- `total_credit_zero` : `Sum c = 0`, hence `Sum p = S0`.
- `credit_upper_step` : at_most_one_near2S0 + (c<2S0) preserved by one tick.
- `same_stake_credit_diff_bound` : `|c_i - c_j| <= S0` for EQUAL stakes.
- `at_most_one_near2S0_at_D5` : the Hypothesis for `length st <= 5`.
- Nemkovych (clean genesis): `c_d(n) = n*s_d - k_d*S0`, `k_d` = win count,
  `Sum k_d = n`.  So `c_d/S0 = (n*s_d/S0 - k_d)` = (fair share of wins) -
  (actual wins) = **service deficit**.  `credit_lower` = "never over-served
  by >1"; the open `c < 2*S0` = "never under-served by >=2".  The asymmetry
  is the point: selection picks argmax priority = the most under-served, a
  *restoring force* against under-service — but bounding the lag needs a
  counting argument over the win sequence.

---

## 5. Dynamical-attack starting points (for the fresh session)

The argument must be **trace-level / amortized**, uniform in D, capturing
that "always serve max priority" keeps every delegate's win-count within a
bounded lag of its fair share.  Candidate angles:

1. **Lag/potential over the win sequence.**  Define a potential on the sorted
   credit (or priority) vector that the "serve-max" rule provably does not
   increase beyond a D-independent constant.  Sigma c^2 was tried and failed
   *statically* (`PhiABound.v` `sigma_csq_sublevel_set`); the new framing is
   to make it a statement about *reachable* trajectories, not a static
   sub-level set.  The `M_new = max(P2, P1-S0)` identity is the natural
   recurrence to drive it.
2. **Backward induction on the winner trace.**  For a delegate at high credit
   c_d at step n, walk back to its last win; over that gap, bound how far its
   win-count fell behind using that *every* intervening winner had priority
   >= d's (growing) priority, and each winner dropped by >= 2*S0/3.  A
   counting/amortized bound on how long d can be starved.
3. **Scheduling-theory import.**  SWRR = deficit/stride WRR with max-priority
   selection.  Waldspurger gives the pairwise relative bound (preserved, but
   only O(D) absolute — see CE1/CE2).  Look for the *specific* result for
   "serve-most-behind" schedulers that bounds absolute lag better than O(D);
   if it exists, port its invariant (which will be a reachability/trace
   statement, not the static pairwise one).

**Do NOT** re-attempt: any *static* invariant (stride, Sigma c^2, sum bounds,
bracket) — proven insufficient in 1 above; per-D stratification
(`[[feedback-d-stratification-non-converging]]`); centralization
preconditions (`[[feedback-no-centralization-preconditions]]`); the sum bound
`c_i + c_j <= S0` (disproved on Mainnet); strict `c < S0` / threshold-S0
`at_most_one` (false for the abstract order, ~1.25*S0 overshoot).

---

## 6. Consolidation fallback (execute when we decide to stop trying)

If the dynamical attack stalls, stop cleanly with this package — it is a
genuinely stronger result than "we assume this":

- **Keep** `at_most_one_near2S0_inv` as the documented research core, with:
  - D<=5 PROVEN (`at_most_one_near2S0_at_D5`);
  - uniform-in-D + near-count=0 empirics (`at_most_one_near2s0_screen.ml`);
  - stride invariant validated (`stride_inv_screen`);
  - Mainnet-true with margin (max|c|/S0 ~ 0.90; `mainnet_sweep.ml`);
  - **the static-insufficiency theorem** (CE2): no static invariant of
    stride strength can close it — the residual is *exactly* a reachability
    statement.  Optionally formalise CE2 as a small Rocq lemma
    `stride_not_sufficient` (a concrete state satisfying the stride predicate
    but violating `at_most_one_near2S0`) for an axiom-free in-repo record.
- Write the above into `findings/DIVERGENCE_FINDINGS.md` §F-02 and
  `SWRRSpec.tex` (as a remark: the credit bound is a reachability property,
  provably not static).

---

## 7. Tools (all built, in `experiments/a2_sweep/`)

- `at_most_one_near2s0_screen.ml` — ceiling-vs-D + scale-invariance (§3).
- `stride_inv_screen.ml` — pairwise stride invariant adversarial screen (§1).
- `mainnet_sweep.ml` — live 216-delegate / 10800-tick sweep (max|c|/S0 ~ 0.90).
- Build via the ocamlfind recipe in `experiments/a2_sweep/dune`
  (workspace `dune build` is blocked by unrelated proto_025).
