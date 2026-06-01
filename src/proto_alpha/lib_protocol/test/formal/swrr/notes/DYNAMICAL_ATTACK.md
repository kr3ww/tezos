# SWRR credit-bound — opening the dynamical attack

## Next session — proof directive (cont. 84): the EPDF/Pfair lag proof

**Goal:** prove `P1 < 2·S0` (`P1 = max_i (c_i + s_i)`) on all reachable
clean-entry states ⟹ `c < 2·S0` (then feed `credit_upper_step` /
`credit_upper_bound`, retiring the `at_most_one_near2S0_inv` Hypothesis).

**Build on (all PROVEN, axiom-free, in `theories/SwrrSpec.v`):**
- `nemkovych_structural_relation` — `c_i(n) = n·s_i − w_i(n)·S0` (deficit form).
- `orbit_periodic_at_total_stake` (cont. 76) — over `S0` ticks from a clean
  entry, delegate `i` wins EXACTLY `s_i` times (win-count conservation).
- `tick_winner_increment_ge` / `winner_within_max_stake_of_max` — the winner
  maximises `c+s`; winner within `max_stake (≤S0/3)` of the global max.
- `loss_run_credit_growth` — `g` consecutive losses grow credit by `g·s`.
- `max_credit` + `credit_tick_le_max_plus_stake`, `credit_lower_bound`,
  `total_credit_zero`, `is_valid_cycle_entry_max_stake`.

**Proof plan (the lag argument; multi-step):**
1. FIRST formalise the crux recurrence `M(n+1) = max(P1 − S0, P2)` as a Rocq
   lemma (`tick_max_credit_recurrence`): define top-two of `c+s`; winner→`P1−S0`,
   others→`a_j`.  This is the canonical substrate.  (Earlier turns built the
   weaker `credit_tick_le_max_plus_stake`; this is the sharp form.)
2. KEY lemma — bound the MAX inter-win gap `g_i`.  Delegate `i` wins `s_i`
   times per `S0` ticks (orbit_periodic).  Show via the max-deficit property
   (every winner while `i` waits had `c+s ≥ i`'s `c+s` at that tick) + the cap
   that `i` cannot be skipped for too long.  This is where `max_stake_third`
   must pull the worst case below `H(D)·S0` — the genuinely new content.
3. Combine: `c_i(n) = c_i(m) − S0 + g·s_i` (`m` = last win).  Bound `c_i(m)`
   (previous peak, by IH) AND `g·s_i` JOINTLY (the anti-correlation), not
   separately — a uniform `g` bound is FALSE (cont. 82 CE).

**Discipline (mandatory — these saved 2 dead routes already):**
- A uniform inter-win-gap bound is FALSE (cont. 82): the coupling `c_i(m) +
  g·s_i` must be handled jointly.  TEST any candidate lemma's truth+sufficiency
  via `Compute` on the real model defs (NOT a reimpl) BEFORE proving
  ([[feedback-verify-property-before-proving]],
  [[feedback-test-hypothesis-sufficiency-first]],
  [[feedback-screens-must-run-proto]]).
- The cluster-SIZE framing is refuted (cont. 83); aim at the gap/lag, not size.
- Literature gives only `H(D)·S0 > 2·S0` (cont. 77) — the `<2S0` is beyond the
  literature, conditional on `max_stake_third`.  This is hard (research-grade,
  ~25–40% closure odds); a WEAKER uniform `M < c·S0` for any `c < 2` still
  closes the prize, so do not over-aim for tightness.

**Fallback / resting position:** if the lag proof stalls, `bounded_gap_credit_upper`
(cont. 81) remains a sound conditional reduction and `at_most_one_near2S0_at_D5`
(cont. 67) covers `D ≤ 5`; the credit bound stays the empirically-validated
F-02 Hypothesis (sup `1.23·S0`).  Do NOT add Rocq scaffolding that does not
close (no relocation theatre).

---

**Update (2026-06-01, cont. 95) — the single-delegate inter-win-gap angle
(deficit via orbit periodicity, the last residual lever not attacked head-on):
a clean RESTATEMENT equivalent to the target, lands on the same average→peak
wall.  Notes-only; fallback unchanged.**  The cluster⟸singleton reduction
(cont. 94) pinned the residual to one delegate's deficit.  Attacked it via
`orbit_periodic_at_total_stake` (each `i` wins exactly `sᵢ`/orbit): the deficit
peak ≤ longest non-win run = max inter-win gap `gᵢ`, so `cᵢ < 2·S₀ ⟺ gᵢ < 2·S₀/sᵢ`
(no delegate waits > 2× its mean gap).  Screened on the real `tick_mtf`
(`notes/mtf_interwin_gap.v`, SCREEN-FIDELITY), winner-id sequence + per-delegate
max cyclic gap, all regimes + pure-cluster sweep.

- **Two exact facts:** (1) pure equal cluster size `k` ⟹ `gᵢ = 2·mean − 1 = 2k−1`
  EXACTLY, so `cᵢ = S₀ − sᵢ`, **`c+s = S₀`** — the pure-cluster sub-case is SOLVED
  (bound `= S₀`, far below 2·S₀).  (2) the proxy `gᵢ·sᵢ/S₀` ALSO asymptotes at 2
  (`1.75→1.96`, `k=4→24`, never crossing), exactly like the abstract `A²`
  (cont. 93), while the actual peak `cᵢ` stays ≤ ~1 (pure) to ~1.46 (filler).
  **The MTF advantage is in the TROUGH (looseness of `peak ≤ gᵢ·sᵢ`), NOT the gap.**
- **Why no closure:** (a) it is a RESTATEMENT — `gᵢ < 2·S₀/sᵢ` is *equivalent* to
  `cᵢ < 2·S₀` (cont. 84 IFF), no leverage; (b) periodicity gives the AVERAGE
  (`Σgaps = S₀`) not the PEAK — the cont. 92 average→peak wall; (c) the
  circularity persists — bounding why `i` waits ≤ 2× mean needs the others' max
  credit while `i` waits = `at_most_one`; conservation alone gives only
  `c < (D−1)·S₀`, the cap closing `(D−1)→2` is the `H(D)`/Adler content, tight at 2.
- **Net:** the gap framing is the standard fair-queueing deficit object, provably
  equivalent to the target, on the same wall.  One new exact sub-case (pure
  cluster `c+s=S₀`), not reachable-general.  Fallback gate `#{c+s ≥ 2·S₀}=0`
  reconfirmed.  Detail: `notes/P_CHARACTERIZATION.md` §5.6.

---

**Update (2026-06-01, cont. 94) — directive lead #2 (the MTF-recency opening)
instantiated as the equal-stake-cluster band: TRUE-AND-TIGHT but INSUFFICIENT;
the MTF anti-starvation is per-cluster and VACUOUS for the singleton/distinct
delegates that drive the ceiling.  Notes-only; fallback unchanged.**  cont. 93
left ONE opening: a `tick_mtf`-specific NON-sorted recency invariant exploiting
move-to-front's anti-starvation (the property that round-robins equal-stake
clusters and keeps the proto ceiling ~1.46 instead of →2).  cont. 94 tested the
most direct instantiation, verify-before-proving on the REAL `tick_mtf`
(`notes/mtf_cluster_band.v`, SCREEN-FIDELITY compliant), clean genesis, full
`S₀`-orbit, the cont. 93 near-2 family (equal clusters `k=3..12` + filler, pure
clusters, multi-class mixes, distinct singletons, all-stake-1 up to D=24):

- **Candidate C94-A (cluster-band):** within any equal-stake class,
  `max_credit − min_credit ≤ S₀`.
- **Result:** the band holds TRUE-AND-TIGHT (`= S₀` EXACTLY, every config) — it
  **quantifies the MTF anti-starvation sharply** (clusters never drift more than
  `S₀` apart; the abstract static order lets one member fall to a `2·S₀` deficit,
  cont. 93).  Best direct evidence yet that the tie-break is the lever.
- **But INSUFFICIENT** (so no closure, notes-only): (i) VACUOUS for singletons —
  a single big/distinct-stake delegate has spread 0 trivially, yet the singletons
  reach the HIGHEST `c+s` (1.21·S₀ vs 0.92·S₀ for multi-class members); the band
  constrains the already-safe round-robined clusters, not the delegates that
  drive the ceiling.  (ii) Bounds the class SPREAD, not the class MEAN — a whole
  cluster could sit near 1.5·S₀ (spread 0) → several members ≥ 2·S₀; pinning the
  mean is the SAME `c < 2·S₀` problem recursed onto a virtual delegate of total
  class stake (for a singleton, that virtual delegate IS the original — no
  reduction).
- **Strategic payload:** the MTF advantage is **localized to multi-member
  equal-stake clusters**; the residual difficulty lives entirely in the
  singleton/distinct-stake regime, where `tick_mtf` and the abstract `tick` share
  structure and only the (open) H(D)/amortised content separates 1.46 from 2.  So
  a closing `P_inv` must control a single delegate's deficit across its inter-win
  gap — the §7.2/cont. 92 trajectory wall, NOT a recency invariant.  Joins J1/J2/J3
  (§7.1) and credit-sorted as a mapped-but-non-closing structural form (§8).
- **Fallback corroborated:** `#{c+s ≥ 2·S₀} = 0` on the whole family.  Full detail
  + table: `notes/P_CHARACTERIZATION.md` §5.5 + §5 dead-routes row.
- **Follow-up (same session, two clarifications):** (a) the **cluster regime is a
  COROLLARY of the singleton regime**, not an independent proof — a class's
  aggregate `Σcᵢ` is a single-delegate credit process of stake `σ=Σsᵢ`, so
  `band + (aggregate < 2·S₀) ⟹ pointwise cluster bound` (`maxᶜ ≤ A/m + S₀`), and
  the aggregate bound IS `credit_upper_bound` at stake `σ`; F-02 thus reduces to
  the single-delegate per-stake bound (localises the difficulty to singletons,
  but the win-count coupling keeps it the §7.2 wall).  (b) the **recency=credit-
  order hypothesis is REFUTED for all-distinct stakes** (`notes/mtf_recency_distinct.v`):
  distinct configs show MORE list↔credit descents (4–8/state, mag up to 1.12·S₀)
  than the clustered control (1) — list order tracks win-recency, decorrelated
  from credit under heterogeneous stakes.  Closes the recency/sorted family in
  BOTH regimes; "residual is irreducibly trajectory-level" is now definitive.

---

**Update (2026-06-01, cont. 93) — directive lead #1 (cap-aware `H(D)`)
RESOLVED negative: the cap collapses `H(D)→∞` to a finite asymptote AT 2·S₀ for
the abstract order, with NO sub-2 margin; the comfortable sub-2 ceiling is a
move-to-front (anti-starvation tie-break) phenomenon, not a stake-cap one.
Notes-only; fallback unchanged.**  Executed verify-before-proving on the
CERTIFIED extraction `SwrrModel.tick` (abstract-order max-deficit), new
reproducible artifact `test/swrr_cap_scaling_screen.ml` (cross-validated: it
reproduces the cont. 92 proto ceiling `1.4615/1.7692` exactly).  Adversarial
capped scan, clean genesis, full `S₀`-orbit, `D ≤ ~5000`, cluster size `k ≤ 600`,
`S₀ ≤ 65217`.

- **The abstract-order residual `A²/S₀` climbs monotonically toward 2 with
  equal-stake cluster size `k`** (`1.587, 1.671, 1.747, 1.786, 1.823, 1.845,
  1.862, 1.879, 1.890` for `k = 3,4,6,8,12,16,24,40,60`), a `~2 − c/√k`
  asymptote, **never crossing 2** (`k=60/D≈5000` gives 1.89 vs uncapped
  `H(5000) ≈ 9.4`).  So `credit_upper_bound` (`c < 2·S₀`) is corroborated TRUE
  but TIGHT for the abstract order.
- **The near-2 climb requires exact-tie clusters + the static tie-break** (which
  systematically starves the highest-id cluster member).  DISTINCT stakes
  (mainnet `mult=1`) saturate ~**1.68**; finer filler (higher big/tiny ratio)
  pushes higher (`g=1000`→1.89 vs `g=30`→1.63 at `k=60`).  Scale-invariance
  confirmed empirically (`4×{600..12000}`+prop. tinies all give 1.6800).
- **`max_stake_third` gives NO margin for the abstract order**: it binds only at
  `k ≤ 3`; the climb runs through `k ≥ 4` where `k·w < 1` (filler room), not the
  `w ≤ 1/3` cap.  So "cap reduces `H(D)` below 2 with margin" is **REFUTED for
  the spec's abstract-order target**.  The comfortable sub-2 ceiling (~1.46–1.7,
  cont. 92) belongs to the proto move-to-front rule, whose fair tie-break AVOIDS
  the cluster starvation — so a cap-aware sub-2-with-margin proof has hope ONLY
  for `tick_mtf`, with the lever being MTF's anti-starvation, NOT the cap.
- **Fallback corroborated at scale**: `#{c+s ≥ 2·S₀} = 0`, `A² < 1.89` on every
  family (`k ≤ 600`, `D ≤ ~5000`, beyond cont. 92's `D ≤ 103`).  Full detail +
  table: `notes/P_CHARACTERIZATION.md` §5.4 + §5 dead-routes row.

---

**Update (2026-05-31, cont. 86) — NEW sufficient candidate `P¹+P² < 3·S₀`
screened TRUE-with-margin on the real model, but shown NOT closed in `(P¹,P²)`;
NOTES-ONLY (no theory scaffolding, cont. 83 precedent).**  Candidate `P_inv`:
`P¹ + P² < 3·S₀` (top-two AUGMENTED credits `c+s`).  SUFFICIENT and elementary
(`P²≤P¹ ⟹ 2·P²≤P¹+P² < 3·S₀ ⟹ P²<1.5·S₀<2·S₀`, then
`losers_below_iff_at_most_one`).  Verify-before-proving screen
(`notes/p1p2_screen.v`, real `tick order`, concrete `ord_lt`/`ord_gt`, full
S₀-orbit, D=6..14, near-cap pairs/triples + many tiny): `sup(P¹+P²)/S₀ ≈ 2.266`,
`sup P²/S₀ ≈ 1.133` — comfortable `0.73·S₀` margin to the `3·S₀` threshold; this
is the FIRST sufficient `P_inv` that is genuinely TRUE on reachable states (cf.
`c+2s` harder-than-goal, `bounded_gap` no-instance).  **But it does NOT close**:
the one-tick map (`tick_max_credit_recurrence`) sends the winner's augmented to
`P¹−S₀+s_w` and grows each loser's by `s_d`, so the new `(P¹′,P²′)` depends on
the WHOLE sorted profile (lower ranks rotate into the top two as the winner
collapses) — not closed in `(P¹,P²)`, so an inductive proof needs a
whole-profile potential = the SAME O(D) wall (cont. 69/83).  Mapped in
`P_CHARACTERIZATION.md` §4.1 + §5.1.  No `.v` change; library unchanged (5
theories GREEN; screen compiles against the existing `.vo`).  Fallback resting
position UNCHANGED (D≤5 unconditional + empirical F-02 Hypothesis behind
`credit_upper_bound_phantom_exists`).

---

**Update (2026-05-30, cont. 85) — abstract-P interface (modular discharge +
fallback) BUILT; move-to-front model BUILT; balanced-orbit + credit-sorted
candidates KILLED; `s_min` shown inert.  See `notes/P_CHARACTERIZATION.md`
(the standing reference — READ FIRST next session).**  All axiom-free, 5
theories GREEN.

- **Abstract-P interface (`theories/SwrrSpec.v`, cont. 85).**
  `credit_upper_bound_via_abstract_P` — closure proven ONCE, `P_inv`
  universally quantified (no new axiom): from a clean entry, any `P_inv`
  SUFFICIENT (`→ at_most_one_near2S0`) + DISCHARGED (holds on the trajectory)
  gives `c < 2·S₀`.  `credit_upper_bound_phantom_exists` — the FALLBACK: the
  bound holds if SOME interface-`P` exists, and one provably does
  (`P_inv := at_most_one_near2S0`, discharge = the empirical Hypothesis).
  `credit_upper_bound_at_D5` — worked instance `P_inv := length ≤ 5`,
  UNCONDITIONAL (Hypothesis-free) bound for ≤5-delegate cycles.  Helpers
  `tick_preserves_length`, `reachable_preserves_length`.  Open task now
  precise: EXHIBIT an interface-`P` for D ≥ 6 and plug it in.

- **Move-to-front model (`theories/SwrrMtf.v`, new).**  Proto-faithful dynamic
  tie-break `tick_mtf` (same credit dynamics; winner→front; tie-break =
  earliest in list).  `min_stake_bound`/`min_stake_total` (s_min realism).
  NEGATIVE (machine-checked `mtf_list_not_credit_sorted`): the natural
  move-to-front phantom — the credit-SORTED list — is FALSE (list order =
  recency, not credit; step 6 of `[1,1,3,3,3]` has front `−4` > later `−5`).
  Parked; retriable under a NON-sorted invariant / different hypotheses.

- **Killed this session (Compute on real model):** balanced-orbit gap bound
  (max gap `5 > ⌈11/3⌉=4` for an `s=3` delegate, both static orders) — so
  candidate #1 is doubly dead (premise false + violates `bounded_gap` cap);
  `s_min` floor INERT (scale-invariance: `[1,1,3,3,3]` ≡ `[100,100,300,300,300]`,
  identical winners, credits ×100).

- **Verdict / closure of the axiomatization question.**  P is already
  axiomatized 3 ways (`at_most_one`, `c+2s`, `bounded_gap`); all sufficient,
  none dischargeable for D≥6.  cont. 84's IFF pins the difficulty to
  `at_most_one`, so NO axiomatization makes it easier — the interface buys
  modularity + a clean fallback, not a shortcut.  The one path is to EXHIBIT a
  NEW interface-`P` (likely from a new hypothesis or move-to-front under a
  non-sorted invariant).  Full proof-backed map: `notes/P_CHARACTERIZATION.md`.

---

**Update (2026-05-30, cont. 84) — directive executed in Rocq: step 1 (the
sharp recurrence) PROVEN axiom-free; steps 2–3 DRIVEN forward and shown,
machine-checked, to reduce EXACTLY to `at_most_one_near2S0` (necessity, not
just sufficiency).  The gap/lag route provably does not escape the wall.**
All in `theories/SwrrSpec.v`, AXIOM-FREE (`Print Assumptions` Closed; `Check`
carries only `order`, NOT `at_most_one_near2S0_inv`/`R`/`credit_upper_bound`);
4 theories GREEN (full clean rebuild).

- **Directive step 1 DONE — `tick_max_credit_recurrence`.**  The EXACT form
  `M(n+1) = Z.max (P1 − S0) P2`, where `P1 = max_credit (credit_increment st)`
  (= max augmented credit `c+s`) and `P2 = max_credit (losers_inc st w)`
  (= max `c+s` over non-winners).  Sharper than cont. 82's ≤-form
  `credit_tick_le_max_plus_stake`: it PINS the winner's drop to exactly
  `P1 − S0` while losers keep their `c+s`.  Supporting (new, axiom-free):
  `wf_credit_increment`, `max_credit_aux_achieved`, `max_credit_in` (max is
  attained), `pick_winner_credit_eq_max` (winner's credit = `P1`),
  `losers_inc` def.  This is the canonical substrate any amortized/Lyapunov
  argument needs.

- **Directive steps 2–3 — the route COLLAPSES onto `at_most_one_near2S0`,
  PROVEN in Rocq.**  Pushed the recurrence toward `M < 2·S0`:
  * `max_credit_step_winner_free` — the WINNER branch `P1 − S0 < 2·S0` is
    UNCONDITIONALLY FREE under `max_stake_third_bound` + `M(n) < 2·S0` (via
    `max_credit_inc_3x`: `3·P1 ≤ 3·M + S0`, the integer ×3 form of
    `P1 ≤ M + S0/3`).  No reachability needed.
  * `losers_below_iff_at_most_one` — the LOSER branch `P2 < 2·S0` is provably
    EQUIVALENT to `at_most_one_near2S0 st`.  (→ any delegate with `c+s ≥ 2·S0`
    that is not the winner forces `P2 ≥ 2·S0`; ← if `P2 ≥ 2·S0` a loser AND the
    winner both sit at `c+s ≥ 2·S0`, two distinct near-2·S0 delegates.)
  * `max_credit_step_iff_at_most_one` — assembled:
    `M(n) < 2·S0` (+cap, +tick, +loser-exists)  ⟹
    `(M(n+1) < 2·S0  ↔  at_most_one_near2S0 st)`.

- **VERDICT (machine-checked, answers "are you sure?"): YES.**  The directive's
  step-3 "joint bound on `c_i(m)` and `g·s_i`" cannot dodge the wall — driven
  through the sharp recurrence, one-tick preservation of `c < 2·S0` holds IFF
  `at_most_one_near2S0`.  The pre-existing `credit_upper_step` is the
  SUFFICIENCY half; cont. 84 adds the NECESSITY half (loser branch = P2 = the
  second-highest `c+s`).  So `at_most_one_near2S0` is necessary-AND-sufficient
  for per-tick closure — there is NO weaker per-tick condition, and no
  per-delegate gap induction reaches `< 2·S0` (it stalls at `< 2·S0 + s_i`,
  consistent with cont. 82/83).  Closing the prize requires a genuinely
  TRAJECTORY-LEVEL discharge of `at_most_one_near2S0` for D ≥ 6 (not per-tick;
  CE3 kills single-state tick-induction) — the documented multi-session F-02
  research core, UNCHANGED.  Substrate (sharp recurrence) now in place for it.

---

**Update (2026-05-30, cont. 83) — D-uniform cluster bound: NOT elementary;
this IS the research wall (cluster-size framing refuted).**  Analysis turn
(checks via `Compute` on real model defs; no Rocq changes — refusing to add
scaffolding that does not close).

- **Crux recurrence (derived rigorously).**  With `a_i = c_i + s_i`
  (post-increment), winner `= argmax a`, `c_j(n+1) = a_j` (non-winner),
  `c_w(n+1) = P1 − S0`.  Hence `M(n+1) = max(P1 − S0, P2)` where `P1 ≥ P2` are
  the top two of `(c+s)`.  Since `M ≤ P1 ≤ M + max_stake ≤ M + S0/3`: the
  `P1 − S0` branch drops `M` by `≥ 2S0/3`; the `P2` branch lifts `M` by
  `≤ S0/3`.  Goal reduces to `P1 < 2·S0` (then `c ≤ M ≤ P1 < 2S0`).

- **Cluster-SIZE framing REFUTED.**  `Compute` over equal-stake profiles
  `[1×D]` (S0=D) for D=3,6,9,12 and mixed `[4,1×8]`: cluster size (`#{i :
  c_i+s_i ≥ P1−S0}`) = **D** (unbounded), yet **max P1 = 1.0·S0 flat in D**.
  A size-D cluster of small-stake delegates does NOT grow M — each rises only
  by its stake `s` and CYCLES (wins, drops S0−s) before exceeding S0.  What is
  bounded is `cluster_size × stake` (the cycling rate), not size.  So the
  cont. 82 "bound the cluster size" sub-goal is the WRONG target.

- **The leak is self-referential.**  The `P1 < 2S0` induction needs `P2 < 2S0`
  for the lift branch; bounding `P2` is the same statement one delegate down.
  Every elementary route (static sum-count, uniform gap, `c_top+c_2nd ≤ S0`,
  cluster-size) fails through the SAME anti-correlation: a long inter-win gap
  `g` coincides with a low previous peak, so `c_i(m) + g·s_i` is jointly
  bounded while neither factor is.  (`c_i(n) = c_i(m) − S0 + g·s_i` for `m` =
  last win, `g = n−m`; both `c_i(m)` and `g·s_i` can be large, never together.)

- **Beyond the literature (cont. 77).**  The published deficit bound for this
  rule is harmonic `H(D)·S0`, which EXCEEDS `2·S0` for `D ≥ 4`
  (`H(4)=2.083`).  The `< 2·S0` bound is a `max_stake_third`-specific
  phenomenon with NO published proof — empirically `sup = 1.23·S0`, flat in D.

- **VERDICT.**  The D-uniform bound is NOT closable by elementary induction;
  it is the genuine research Hypothesis (F-02), beyond known results.  A real
  proof needs a Pfair/EPDF lag argument: combine the PROVEN orbit periodicity
  (cont. 76 — each delegate wins exactly `s_i`/`S0` ticks) with the max-deficit
  property (winners are `≥` the waiter in `c+s`) to bound the MAX inter-win
  gap, and show `max_stake_third` pulls the worst case from `H(D)·S0` below
  `2·S0`.  Multi-session; formalises a result that does not yet exist on paper.

**Update (2026-05-30, cont. 82) — `bounded_gap (gap_for)` is FALSE; two coupled
candidates killed; target re-localised to `at_most_one_near2S0`; M-drift
substrate formalised.**  CE checks via `Compute` on the real model defs (NOT a
reimpl); M-drift substrate lemmas added to SwrrSpec.v (axiom-free).

- **`bounded_gap st_entry (gap_for st_entry)` is FALSE on reachable clean
  entries.**  Model-checked CE: D=2, stakes `[2,3]`, S0=5, lowest-id order.
  Winners (period 5) `[1,0,1,0,1]`; delegate 0 (s=2, `gap_for=⌊5/2⌋=2`) has
  inter-win gaps alternating 2,3 — `winners_at 2 (state_at_step 4 entry)
  = [1;1]`, so it does NOT win within its gap.  `⌊S0/s_i⌋` is the AVERAGE gap;
  the MAX gap exceeds it.  The cont. 81 reduction needs the cap `G·s_i ≤ S0`
  (gap ≤ ⌊S0/s_i⌋), and ⌊S0/s_i⌋ is already the largest G the cap allows — so
  NO uniform gap function is both true on reachable states AND yields 2·S0.
  The cont. 81 theorem stands as a sound *conditional* reduction, but its
  concrete premise is unattainable.  (Gap·s and the credit-at-last-win are
  anti-correlated — in the CE the gap is 3 yet max |c| is only 0.4·S0.)

- **The reframe (clarifying, true, already mechanised via
  `nemkovych_structural_relation` + clean entry):**  `c_i(n) = n·s_i −
  w_i(n)·S0 = deficit_i(n)·S0`.  Credit IS the win-deficit.  Goal `c < 2·S0`
  = "never > 2 wins behind"; proven `credit_lower_bound` (`c > −S0`) = "never
  > 1 win ahead".  This is the Pfair lag pair (cont. 77 literature).

- **Coupled candidate `c_top + c_2nd ≤ S0` (would be SUFFICIENT with
  `c_2nd > −S0`): FALSE.**  Model-checked: profile `[4,1×8]` S0=12 reaches
  `c_top=0.83·S0`, `c_2nd=0.75·S0`, sum `1.50·S0`; `[1,3,9,9,5]` S0=27 → sum
  `1.26·S0`.  TWO delegates can sit near `S0` simultaneously.  Any
  threshold-`S0` pairwise coupling is dead.

- **Target re-localised:** the coupled invariant is exactly
  `at_most_one_near2S0` (≤1 delegate with `c+s ≥ 2·S0`), at the 2·S0
  threshold — empirically true (proto near-2S0 count 0), NOT statically
  tick-inductive (CE3, cont. 69).  The simple shortcuts provably don't exist.

- **M-drift framework FORMALISED (axiom-free substrate, SwrrSpec.v §4.y'').**
  `winner_within_max_stake_of_max` (winner's `c+s` dominates every delegate's
  `c+s`, so `c_w ≥ M − s_w`; corollary of `tick_winner_increment_ge`),
  `max_credit` + `in_le_max_credit`, and the per-tick growth step
  `credit_tick_le_max_plus_stake` (`c_d'(st') ≤ M(st) + s_d'`; the winner is
  lower by S0).  `Print Assumptions` Closed for all; 4 theories GREEN.
  **OBSTRUCTION (documented in-file):** `M` is NOT monotone-decreasing-when-
  large — a near-max NON-winner keeps its credit and gains `s_d`, lifting `M`
  even on a tick where the old max won and dropped.  `M` only subsides once the
  whole near-max *cluster* is served.  Bounding `M` needs a cluster-size bound;
  the natural one from `sum_credits=0` + `credit_lower_bound` (`c>−S0`) gives
  only `k < D·S0/M` — **D-dependent** (the "sum-potentials are O(D)" wall,
  cont. 69).  The uniform `~1.23·S0` ceiling must come from `max_stake_third`
  interacting with the cluster dynamics (Pfair/EPDF lag analysis, cont. 77
  literature), not from sum-counting.  This is the genuinely open step.

**Update (2026-05-30, cont. 81) — `bounded_gap ⟹ c < 2·S0` DISCHARGED
(axiom-free).**  The cont. 80 assembly skeleton is complete.  New in
`theories/SwrrSpec.v`:
- **last-win-index extractor** `exists_last_win` — if `i` wins within the
  first `n` ticks, there is a LAST winning step `k<n` with `tick (state_at_step
  k st_entry) = Some (i, _)` and `~ In i (winners_at (n − S k) (state_at_step
  (S k) st_entry))` (it loses the remaining run);
- composition plumbing: `state_at_step_front` / `state_at_step_tick_end` /
  `state_at_step_add` / `state_at_step_stuck`, `winners_at_add`,
  `in_winners_at_mono`, `lookup_stake_nonneg`, `lookup_stake_state_at_step`,
  `clean_entry_lookup_credit_zero`;
- **`bounded_gap_credit_upper`** — the reduction: `wf` + clean entry (`c=0`) +
  `bounded_gap st_entry G` + cap `∀i∈ids, G i·s_i ≤ S0` ⟹
  `∀ n i∈ids, lookup_credit (state_at_step n st_entry) i < 2·S0`.  Strong
  induction on `n` (`well_founded_induction lt_wf`): last-win case gives
  `c_i(n) = c_i(k) + (n−k)·s_i − S0` with `c_i(k) < 2·S0` (IH), `(n−k) ≤ G i`
  (gap, via `in_winners_at_mono` + `bounded_gap`), `G i·s_i ≤ S0` (cap) ⟹
  `< 2·S0`; never-won case is a pure loss run `n·s_i` with `n ≤ G i`.
- **`gap_for st_entry i := ⌊S0/s_i⌋`** + `gap_for_cap` (cap auto-holds:
  `(S0/s_i)·s_i ≤ S0` via `Z.mul_div_le`; `s_i=0` trivial) ⟹ corollary
  **`bounded_gap_credit_upper_concrete`**, making `bounded_gap st_entry
  (gap_for st_entry)` a SELF-CONTAINED axiom-free phantom hypothesis.

`Check` confirms the discharged type carries `order` only — NOT
`at_most_one_near2S0_inv`; `Print Assumptions` Closed for both.  The mild
**≤-form** cap suffices (strict `<` unneeded).  This phantom is **CE2-immune**
(win-ORDER level, cont. 78) and, unlike cont. 79's c+2·s rung, is NOT harder
than the goal — it is a genuine alternative discharge route.

**What is now the whole game (UNCHANGED open core):** discharge `bounded_gap`
(equivalently the concrete `gap_for` instance) on REACHABLE states — i.e. prove
that from a clean entry every delegate wins within `⌊S0/s_i⌋` ticks.  That is
the win-order reachability characterisation of §6.10; the credit→bound half is
now fully mechanised, so the dynamical attack reduces to this single win-order
statement.

**Update (2026-05-30, cont. 80) — WIN-ORDER reduction foundation laid
(axiom-free, scoped); the credit→win-order bridge is PROVEN.**  Toward
`bounded_gap ⟹ c < 2·S0` (the win-order phantom, cont. 78's required level).
`theories/SwrrSpec.v` adds, all axiom-free (`Print Assumptions` Closed,
4 theories GREEN):
- `lookup_credit_tick_loser` — one losing tick raises credit by exactly stake;
- `loss_run_credit_growth` — **the bridge**: over `g` consecutive losses,
  `c` grows by exactly `g·s` (`lookup_credit (state_at_step g st) i =
  lookup_credit st i + g·lookup_stake st i` when `i ∉ winners_at g st`);
- `bounded_gap st_entry G` — the win-order condition (from every trajectory
  state, `i` wins within `G i` ticks; parametric in the gap bound).

**Target correction (vs cont. 79):** the clean goal is
`bounded_gap ⟹ c < 2·S0` DIRECTLY (per-delegate strong induction), NOT
`⟹ at_most_one_near2S0_2s` — the count form re-hits the D≥5 sum/reservoir wall;
the per-delegate bound is a pure strong induction off `loss_run_credit_growth`.
**Open assembly (documented skeleton in-file):** strong induction on `n`, last
win at `m<n`, post-win `c<S0+s` (IH+cap), loss-run growth, gap·s<S0 ⟹ c<2S0.
Missing only: (i) a last-win-index extractor from `winners_at`, (ii) the
strong-induction bookkeeping — both mechanical given the bridge.  The genuinely
open part stays DISCHARGING `bounded_gap` on reachable states (the §6.10
reachability characterisation).  Checkpoint: foundation committed, assembly
left for a fresh session.

**Update (2026-05-30, cont. 79) — PHANTOM PREMISE wired into the reachable
induction (axiom-free), per Zay's request.**  `theories/SwrrSpec.v` now carries
an explicit reduction that relocates the sole open Hypothesis
`at_most_one_near2S0_inv` into a named premise on the trajectory:

- `at_most_one_near2S0_2s st` — the "c + 2·s" phantom rung (≤1 delegate with
  `c + 2·s ≥ 2·S0`);
- `at_most_one_near2S0_step_from_2s` — one tick turns the predecessor's c+2·s
  condition into the successor's `at_most_one_near2S0` (loser: `c'+s' = c+2·s`;
  winner: `c'+s' = c+2·s − S0 ≤ c+2·s`; the non-negative knockdown means the
  predecessor c+2·s threshold dominates — no case split needed);
- `at_most_one_near2S0_inv_from_phantom` — if the phantom condition holds on the
  WHOLE trajectory (`∀ reachable s`), then `at_most_one_near2S0` holds
  everywhere (genesis vacuous; tick step via the lemma above);
- `credit_upper_bound_via_phantom` — `c < 2·S0` on all reachable states, with
  the open Hypothesis REPLACED by the explicit premise
  `(∀ s, is_valid_cycle_entry s → at_most_one_near2S0_2s s)`.  `Check` confirms
  the discharged type carries that premise and NOT `at_most_one_near2S0_inv`;
  `Print Assumptions` → Closed.  All axiom-free, 4 theories GREEN.

So the wall is now a concrete Rocq object — a premise `P` on the phantom
(trajectory), with `P ⟹ residual` PROVEN.  **HONEST CAVEAT**: the `P` chosen
here is the *next rung* of the graded `c + k·s` ladder (§6.4), so it is HARDER
than the goal — this is a faithful *relocation* of the wall, not a step toward
closing it.  The genuinely desirable `P` is a WIN-ORDER property (bounded
inter-win gaps) — the one cont. 78 showed cannot be a win-COUNT summary; its
reduction to the bound (strong induction + cap, `c_d(n) ≤ post-win + gap·s_d`)
is the open harder step.  The reduction *machinery* is now in place to drop in
any such `P` once its trajectory-level proof is found.

**Update (2026-05-30, cont. 78) — PHANTOM-REDUCTION attempt: the phantom
condition CANNOT be win-count-level (machine-checked); it must encode
win-ORDER.**  Executed the "reduce to a condition on the phantom state" swing.
The open Hypothesis `at_most_one_near2S0_inv` already ranges over the
trajectory predicate `is_valid_cycle_entry` (reachable states), so it is
already "phantom-form"; the question is what cheaper phantom SUMMARY of the
trajectory could discharge it.  By Nemkovych the state is determined by the
win-COUNT vector `(k_d)` + tick `n` (`c_d = n·s_d − k_d·S0`), so the cheapest
candidate is *Nemkovych-consistency* (∃ single `n`, integer `k_d ≥ 0`,
`Σk_d = n`).  **Result (axiom-free, `theories/StaticInsufficiency.v::
nemkovych_consistency_insufficient`)**: Nemkovych-consistency is INSUFFICIENT.
CE2 (`D=7, S0=30, stakes=[10,10,2,2,2,2,2], credits=[50,50,−20×5]`) is
Nemkovych-consistent at `n=5`, `k=(0,0,1,1,1,1,1)` (`Σk=5`), fully structural
(wf + Σc=0 + max_stake_third + window), yet has TWO delegates at `c+s=2·S0`.
`Print Assumptions` Closed.  CE2 is NOT greedy-reachable precisely because its
win-counts give the two HEAVIEST delegates 0 wins (greedy serves heaviest
first) — so the win-ORDER excludes it but the win-COUNTS admit it.
**Conclusion**: any phantom condition discharging the Hypothesis must constrain
the win-ORDER / greedy-reachability (§6.10's "characterise reachable
win-sequences"), NOT just the win-count vector — the count summary is provably
too coarse.  The POSITIVE direction (prove `at_most_one` by trajectory
induction) walls as documented: per-tick preservation reduces to "≤1 delegate
with `c+2s ≥ 2·S0`" at the predecessor = the graded `c+ks` regression (§6.4),
and the predecessor being merely Nemkovych-consistent does not exclude CE2.
Sibling of CE3 (kills single-state tick-induction) / CE-OVER (kills strict-S0
on reachable states): cont. 78 kills the win-count-level phantom.  No closure;
the irreducible requirement (win-order characterisation) is unchanged.

**Update (2026-05-30, cont. 77) — LITERATURE PINNED: the rule is uniprocessor
PROPORTIONATE-FAIR / "emptiest-bucket-first"; its tight tie-break-robust lag
bound is the HARMONIC `H(D)`, which exceeds `2·S0` for `D ≥ 4`.  No portable
`< 2` theorem; the `< 2` is genuinely a `max_stake_third` phenomenon.**  A
deliberate swing at the "invent the novel bound" option, executed
verify-before-proving (literature first).  Found the exact paper the cont. 72
search (balanced-words / Tijdeman / Waldspurger) had MISSED:

> Adler, Berenbrink, Friedetzky, L.A. Goldberg, P.W. Goldberg, Paterson,
> *A Proportionate Fair Scheduling Rule with Good Worst-case Performance*,
> SPAA 2003.  (Also the Pfair / EPDF line: Baruah et al.; Surplus Fair
> Scheduling, Chandra–Adler–Goyal–Shenoy.)

**Rule match (exact).**  Their scheduler `S₀` = refill the `p` emptiest
buckets.  For **uniprocessor `p = 1`** (one winner per tick) this is "serve the
single emptiest = largest-deficit bucket" = **proto's max-deficit rule,
exactly**.  Bucket load `Xᵢ = services − fluid target`.  Sign map to SWRR
(`cᵢ/S0 = n·wᵢ − kᵢ` = deficit, so `Xᵢ = −cᵢ/S0`):

| paper | SWRR | status |
|---|---|---|
| easy bound `Xᵢ ≤ A+1 = 1` (surplus ≤ 1) | `cᵢ > −S0` | = our PROVEN `credit_lower_bound` (literature confirms direction + constant) |
| hard bound (Thm 1) `Xᵢ ≥ −(H(n)+p−1)`, p=1 | `cᵢ ≤ H(D)·S0` (deficit ≤ H(D)) | our open `credit_upper` direction; tie-break-ROBUST (`S₀` "uses no tie-breaking information") |

**Why this does NOT close the prize.**  `H(D) = 1 + 1/2 + … + 1/D`:
`H(3) = 1.83 < 2` but `H(4) = 2.083 > 2`, mainnet `H(216) ≈ 5.95`.  So the
literature's tight, tie-break-robust bound is `O(log D)` and **exceeds the SWRR
`2·S0` target for every `D ≥ 4`**.  Porting Thm 1 proves `c < H(D)·S0`, not
`c < 2·S0`.  Moreover their Thm 2 shows the `H(D)` worst case *requires extreme
weight ratio* (a near-weight-1 dominant bucket); `max_stake_third` (`w ≤ 1/3`)
FORBIDS that bucket, so the `H(D)` worst case is unreachable under the cap
(consistent with the proto probe sup 1.23 < 2).  But the paper gives NO flat
`O(1)` bound under a weight cap — its fixed-system Thm 3 bound is
ratio-dependent `p·k_max/k_min ~ S0/3`, also ≫ 2 for SWRR.

**Consequences:**
1. **Confirms + sharpens cont. 72's "genuinely NOVEL" verdict** with exact
   coordinates: right rule (uniprocessor proportionate-fair / emptiest-bucket-
   first), right literature, tight general bound = harmonic `H(D)`, worst-cased
   by weight disparity.  The `< 2` target is a `max_stake_third` + reachability
   phenomenon BEYOND the general proportionate-fairness theory.
2. **Our existing axiom-free `at_most_one_near2S0_at_D5` (D ≤ 5) already BEATS
   what porting Thm 1 would give** (`< 2` only for `D ≤ 3`) — precisely because
   our hand-proof uses `max_stake_third` and the general theorem does not.  So
   porting the paper would be strictly WEAKER; not worth it.
3. Independent confirmation that `credit_lower_bound` (= their surplus ≤ 1, the
   easy direction) is exactly right.
4. **Sharpened open problem** for any future swing: *for emptiest-bucket-first
   (= max-deficit), uniprocessor `p = 1`, FIXED weights with `w_d ≤ 1/3`, is
   deficit `< 2` uniformly in `D`?*  Proto probe (cont. 75): yes, sup 1.23.  No
   published proof; the general theory tops out at `H(D)`.  Optional Rocq
   record (NOT pursued — weaker than spec, heavy proof): an UNCONDITIONAL
   (Hypothesis-free) axiom-free `c < H(D)·S0` by porting Thm 1's harmonic
   potential.
5. Net: **no portable closure of the 2·S0 prize.**  Position returns to the
   §6.11 defensible research-grade resting point, now with a literature-grounded
   characterization of the wall (the harmonic `H(D)` is the tie-break-robust
   ceiling; only the cap brings it under 2, and that step is unproven).

**Update (2026-05-30, cont. 76) — ORBIT PERIODICITY (F-06) PROVEN AXIOM-FREE;
first Rocq advance on the directed balanced-words route.**  The directive's
"the orbit is P = S0-periodic" target is now a THEOREM:
`theories/SwrrSpec.v::orbit_periodic_at_total_stake` — from a clean cycle
entry, after exactly `S0 = total_stake` ticks every delegate has won exactly
`d_stake` times and all credits return to 0.  `Print Assumptions` → Closed;
`Check` shows the discharged type carries ONLY `order` plus the clean-entry /
valid-entry hypotheses — it does **not** depend on `at_most_one_near2S0_inv`,
`credit_bound`, or even `R`/`R_pos`.  Proof = the already-proven axiom-free
`credit_lower_bound` + integrality + win-count conservation: by Nemkovych at
n = S0, `c_i(S0) = S0·(s_i − k_i)`; lower bound ⟹ `s_i − k_i > −1` ⟹ (integer)
`k_i ≤ s_i`; `Σ k_i = S0 = Σ s_i` ⟹ all equal ⟹ `c_i(S0) = 0`.

This corrects the record: cont. 44 (§2.3.4 / DIVERGENCE_FINDINGS §F-06) only
ASSUMED periodicity (as a discharge surface, ruled out — boundary ⇏ interior,
still true: **this does NOT close the 2·S0 prize**) and mislabelled it "same
research-grade as F-02"; it is in fact strictly weaker and free.  Significance
for the live route: periodicity makes the orbit a finite cyclic word of length
S0 with letter `d` appearing exactly `s_d` times (`k_d(S0) = s_d`) — the
foundational object for porting balanced-words / Tijdeman discrepancy theory,
and the substrate the remaining `A^{(2)} < 2` deviation-band upper bound stands
on.  Open prize UNCHANGED: the deviation-band upper bound (sup 1.23 on proto)
is still the reachability wall; cont. 76 delivers the directive's achievable
half.  Build GREEN (4 theories), no `.ml` touched.

**Update (2026-05-30, cont. 75) — R-PILLAR LANDED; all 33 reimpl screens
QUARANTINED; SCREEN-FIDELITY scan wired.**  cont. 74 left the probe with the
G-pillar only and flagged the R-pillar (win-counts/periodicity, descending
order, mainnet shape) as still needed to fully replace the in-scope screens.
`test/swrr_proto_probe.ml` now measures both pillars on the REAL
`Swrr_sampler`, 0 reconstruction mismatches over **7156 runs**:

| R-pillar quantity | ASC | DESC | mainnet-shape |
|---|---|---|---|
| sup \|k_d(n)−n·w_d\| (win-count discrepancy) | 1.2302 | 1.2302 | 0.8400 |
| sup deficit (n·w_d−k_d = c/S0) | 1.2302 | 1.2302 | 0.8400 |
| sup surplus (k_d−n·w_d = −c/S0) | 0.8750 | 0.8750 | 0.8400 |
| periodicity P=S0 violations | 0/3576 | 0/3576 | 0/4 |
| (G-pillar) sup A^{(2)}/S0 | 1.2302 | 1.2302 | 0.8400 |
| (G-pillar) max #{c+s≥2·S0} | 0 | 0 | 0 |

Readings: (1) the win-count discrepancy = `sup max|c|/S0` exactly (Nemkovych
cross-check ✓), and the extreme sits on the DEFICIT (under-served, positive
credit) side — the side the 2·S0 Hypothesis bounds — while the surplus side
caps at `7/8` (equal-stakes `(D−1)/D` pattern); (2) **periodicity `P=S0`
CONFIRMED on proto** (0 violations: every delegate wins exactly `s_d` times by
tick `S0`, returning the orbit to genesis — F-06); (3) ASC vs DESC sups are
IDENTICAL → the bound is tie-break / input-order robust (proto's real order is
the storage-iteration order, the cons-reversal of `get_stakes` at
`delegate_sampler.ml:382` — neither ascending nor descending canonically, so
running both brackets it); (4) mainnet-shape is far tamer (ceiling 0.84, I2@S0
max 1) — the adversarial `[1^a;g^b]` corner, not mainnet, drives the 1.23
ceiling.  **All 33 `experiments/a2_sweep` reimpl screens are removed**
(`experiments/a2_sweep/QUARANTINE.md` is the audit record + source-in-git
pointer at `69e4fd7ed2`); the SCREEN-FIDELITY scan is now `/formal-check`
Check 10 (`docs/activation.md`) + SKILL.md enforcement item 9.  The probe is
the sole triage instrument.  **The live proof route is UNCHANGED:**
reachable-win-count / balanced-words (Tijdeman) characterization for the 2·S0
Hypothesis (`notes/F02_explanation_fr.md` §6.10/§6.12) — NOT a local invariant;
the probe data (bounded discrepancy band, P=S0 periodicity) is exactly the
combinatorial input that route needs.

**Update (2026-05-29, cont. 74) — STOP TRUSTING cont. 70-73's numbers: they
were measured on a HAND REIMPL, not proto, and they are WRONG.  A real
proto-driven probe (`test/swrr_proto_probe.ml`, runs the actual
`Swrr_sampler.select_bakers_at_cycle_end`, reconstruction validated against
proto's stored `SWRR_credit` with 0 mismatches over 3576 distributions, full
periods, blocks_per_cycle=252) gives the PROTO-FAITHFUL ground truth:**

| quantity | cont. 73 reimpl claim | REAL proto |
|---|---|---|
| sup max\|c\|/S0 (ceiling) | 1.77 / →2 | **1.230** |
| sup A^{(1)}/S0 | →2 (knife-edge) | **1.552** |
| sup A^{(2)}/S0 | →1.655 | **1.230** |
| max #{c+s ≥ S0}   (I2 @ S0)   | — | **2** |
| max #{c+s ≥ 2·S0} (F-02 gate) | — | **0** |

**Consequences (decisive):**
1. **cont. 73's entire re-targeting is void.**  `A^{(1)}` does NOT approach 2
   (it caps ~1.55), `A^{(2)}` does NOT approach 1.655 (caps ~1.23).  The
   "knife-edge A^{(1)}, 0.34-slack A^{(2)}" framing was a reimpl artifact.  The
   directive built on it (loose Lyapunov on `A^{(2)} < 2`) is moot: `A^{(2)}`
   never exceeds ~1.23, so the margin to 2 is ~0.77, not 0.34.
2. **The F-02 Hypothesis (`at_most_one_near2S0`) holds on proto with a large
   margin — in fact at_most_ZERO:** no delegate ever reaches `c+s ≥ 2·S0`
   (max count 0).  So `c < 2·S0` holds DIRECTLY on the proto orbit, ceiling
   `1.23·S0`.  The Hypothesis is rock-solid empirically; only its uniform-D
   PROOF remains open (still the reachable-win-count / balanced-words
   characterization, `notes/F02_explanation_fr.md` §6.10/§6.12 — NOT a local
   Lyapunov).
3. **The S0-threshold I2 is FALSE on the proto orbit (max count 2).**  So the
   DeltaInv "I2 ⟹ I1" route at the `S0` threshold (F02_explanation §6.2) and
   any strict `|c| < S0` target are DEAD on reachable states — not merely
   unproven.  CE-OVER (now `credit_exceeds_S0_reachable` in
   StaticInsufficiency.v) is the spec-side witness of this.
4. **The §6.12.6 gate verdict:** I2@2·S0 ✅ (vacuous, margin); I2@S0 ❌.  The
   proof route to dig is the 2·S0 Hypothesis via reachable-win-count
   characterization; the S0-threshold route is refuted.

**Methodology fix landed this session:** all 33 `experiments/a2_sweep` screens
reimplemented the tick; none ran proto or even the extraction.  ~22/33 tested
local invariants `F02_explanation_fr.md` §6.10-6.12 had already ruled out.
New policy (CONFORMANCE_POLICY.md §"Exploratory screens must run the proto
code") + apparatus memory `feedback-screens-must-run-proto`: triage screens
MUST step the proto code (`Swrr_sampler`) or the certified extraction
(`SwrrModel.tick`), never a reimpl.  `swrr_proto_probe.ml` is the compliant
replacement; the reimpl screens' numbers are quarantined.

**Probe caveat / next extension:** the probe currently passes `stakes_pk` in
ascending-stake order (proto's `delegate_sampler` sorts descending); this only
affects tie-resolution under proto's internal move-to-front.  It covers the G
pillar (bound/I2/ceiling on the orbit) + needs the R pillar still
(win-counts/periodicity, a descending-order variant, mainnet-shape) to fully
replace the 11 in-scope screens.  The orbit reconstruction already exposes
everything needed; just add stats to `analyse_orbit`.

---


**⚠️ SUPERSEDED by the cont. 74 block above — every numeric claim in this
cont. 73 block (`A^{(1)}→2`, `A^{(2)}→1.655`, ceiling 1.77, the "0.34 slack"
re-targeting, "read this first") was measured on a HAND REIMPL and is FALSE on
proto. Real proto: `A^{(1)}` caps ~1.55, `A^{(2)}` ~1.23, ceiling 1.23, zero
delegates at 2·S0. Do NOT act on this block's directive. Kept for the
methodology lineage only.**

**Update (2026-05-29, cont. 73) — angle-4 KILLED, the cont. 71/72 `A^{(2)} < 1`
reframe target is FALSE (not "knife-edge tight"), and the REAL obligation is
re-characterised: `A^{(1)} → 2·S0` but `A^{(2)} → ≈1.655·S0` with a UNIFORM
margin ≈ 0.34·S0.  This refutes cont. 72's "must be exactly tight" and
vindicates cont. 69's "loose-but-uniform suffices" — provided the bound targets
`A^{(2)}` (second priority), NOT `A^{(1)}`.  No Rocq change; all empirical, via
new screens in `experiments/a2_sweep/`.  Read this first.**

This session executed the cont. 72 directive (angle-4: formalise lower-quota as
critically-loaded EDF/LLF feasibility, prove max-deficit-with-move-to-front
meets all deadlines) by the mandated verify-/sufficiency-first route, and the
findings overturned several documented assumptions.

1. **angle-4's EDF import is INSUFFICIENT — proto max-deficit is NOT an EDF
   schedule.**  The clean processor-demand counting argument
   (`Σ_d ⌊δ·w_d⌋ ≤ δ` ⇒ no missed deadline) certifies *EDF*'s schedule.  It
   transfers to the proto only if the proto winner is always a
   minimum-next-deadline delegate.  Screen `edf_maxdeficit_screen.ml` checks
   this along the actual proto trajectory: the proto winner is FREQUENTLY a
   strictly-later-deadline delegate (max-deficit weights the deficit by `s_d`,
   EDF by `1/s_d` — different argmaxes).  `edf_div` is large and the worst
   deadline-gap GROWS with D (3 at D=4 → 221 at D=60).  So importing EDF
   feasibility cannot discharge the proto's bound.  This is the EDF-axis
   sibling of CE2/CE3.  (Liu–Layland feasibility is also an
   exchange/existence argument like Tijdeman's Hall theorem — even if proto
   ≡ EDF it would be unportable; but the point is moot, they differ.)

2. **The cont. 71/72 reframe target `A^{(2)} < 1` is FALSE on proto — not
   merely "tight".**  Its premise (the `a2_one_s0_screen.ml` Q1 conclusion that
   `|c| < S0` holds on proto move-to-front for D=4..60) was a RANDOM-SWEEP
   FALSE NEGATIVE.  Deterministic search `ce_touch_find.ml` (3006 cap-
   satisfying multisets, D=4..8) found:
   - **CE-TOUCH:** D=5, S0=26, stakes `[1;1;8;8;8]` → proto reaches `c = S0`
     (`L = 1`, boundary touched).
   - **CE-OVER:** D=6, S0=27, stakes `[1;1;1;8;8;8]` (`3·8 = 24 ≤ 27`, cap
     holds) → proto reaches **`c = 28 = 1.037·S0 > S0`**.
   So `|c| < S0` (and `A^{(2)} < 1`) is genuinely FALSE for the proto order on
   a cap-satisfying entry.  The cont. 72 "ceiling ~0.96 tracking `(D−1)/D`"
   was the random sweep never sampling the `[1^k, g^k]` corner
   ([[feedback-sweep-range-adversarial]] AGAIN).  (`proto_tick` is the same
   validated reimpl cont. 72 used — cross-checked: it reproduces CE-LEX's
   `[1;1;1;3;3;3] → 0.75·S0` exactly.  Difference is coverage, not the tick.)

3. **TRUE proto ceiling structure (the decisive re-characterisation).**  Over
   the adversarial structured family `[1^a, g^b]` (a tiny + b at-cap; screens
   `structured_ceiling_screen.ml`, `ceiling_maxhunt.ml`, `a2_asymptote.ml`):
   - `max c/S0` reaches **≈ 1.77** (vs cont. 72's claimed 0.96), bounded away
     from 2 — so `credit_bound`'s `c < 2·S0` holds with margin ≈ 0.23.
   - **`A^{(1)} = max(c+s)/S0 → 2`** in the cap-binding limit (b=3, weight→1/3,
     few absorbers): `1.912 → 1.987` for g = 512 → 65536, classic 1/g
     convergence, peaking at SMALL `a/g ≈ 0.03`.  So `c+s < 2·S0` for ALL
     delegates (`A^{(1)} < 2`) is KNIFE-EDGE — sup = 2, unattained.  A
     loose-constant bound on `A^{(1)}` does NOT exist.
   - **`A^{(2)} = second-highest (c+s)/S0 → ≈ 1.655`** — CONVERGES to a
     constant `< 2` (increments halving: 1.596, 1.617, 1.631, 1.641, 1.648,
     1.651, 1.653, 1.654 for g = 512..65536).  **UNIFORM MARGIN ≈ 0.34·S0.**
   - `#{c+s ≥ 2·S0} = 0` on EVERY config tried (random 30k + structured +
     asymptote) — `at_most_one_near2S0` holds (in fact at-most-ZERO).

   **Mechanism:** exactly ONE delegate may spike toward `2·S0` (that is the
   one the Hypothesis allows); the runner-up never exceeds `~1.66·S0`.  So:
   - the spec's Hypothesis `at_most_one_near2S0` (⟺ `A^{(2)} < 2·S0`) is TRUE
     with a UNIFORM, NON-vanishing margin — NOT knife-edge;
   - the threshold-2 winner-branch-free reduction is `M(n+1) =
     max(A^{(2)}, A^{(1)} − 1) < 2 ⟺ A^{(2)} < 2 ∧ A^{(1)} < 3`; here
     `A^{(1)} → 2` so `A^{(1)} − 1 → 1 < 2` is FREE with margin ≈ 1 (much
     freer than the threshold-1 version).  The whole obligation collapses to
     **`A^{(2)} < 2·S0` with ~0.34·S0 slack** — a LOOSE uniform bound suffices.

**Net re-targeting for the next session.**  cont. 72's pessimism ("must be
exactly tight, a slack-constant bound is insufficient") was an artifact of the
over-sharpened `A^{(2)} < 1` target, which is moreover FALSE on proto.  For the
ACTUAL spec obligation `A^{(2)} < 2·S0` there IS uniform slack (≈ 0.34·S0,
`A^{(2)}` sup ≈ 1.655).  Re-target the dynamical attack at **§5 angle-1: a
LOOSE (not tight) Lyapunov / amortised bound on the SECOND-highest augmented
lag `A^{(2)}` over reachable trajectories**, using `max_stake_third` in the win
sequence.  Do NOT chase `A^{(1)} < 2` (knife-edge) or `A^{(2)} < 1` (false).
Dead routes now: static (CE2/CE3), pairwise/stride (CE2), EDF/LLF import
(finding 1, this session), per-D stratification, centralization preconditions.
The circularity (bounding `A^{(2)}` = the at-most-one claim) is unbroken — but
the ~0.34 margin makes a slack Lyapunov far more plausible than the knife-edge
framing suggested.

**Conformance note:** TC_F02 asserts the STRICT `−S0 < c < S0` but only on a
D=3 genesis `[1M;2M;4M]`; CE-OVER shows that assertion is FALSE for adversarial
D≥6 cap-satisfying entries (`c → 1.037·S0`).  Not a spec bug (spec proves only
`c < 2·S0`), but TC_F02 over-asserts vs the spec — flag for the coverage
campaign.  A direct proto-side confirmation that the REAL `swrr_sampler`
reaches `c > S0` on a `[1;1;1;8;8;8]`-proportional D=6 genesis would upgrade
CE-OVER from model-level to proto-level (key follow-up).

**Candidate axiom-free in-repo records (siblings of CE2/CE3 in
`StaticInsufficiency.v`):** `move_to_front_necessary` (CE-LEX, cont. 72) and a
new `credit_exceeds_S0_reachable` / `edf_ne_maxdeficit` witness from CE-OVER.

**New screens (all `experiments/a2_sweep/`, ocamlfind recipe):**
`edf_maxdeficit_screen.ml` (proto-vs-EDF along proto trajectory),
`a2_two_thresholds_screen.ml` (S0 + 2·S0 ceilings, random),
`ce_touch_find.ml` (deterministic CE-TOUCH/CE-OVER search),
`structured_ceiling_screen.ml` + `ceiling_maxhunt.ml` (structured-family
ceiling), `near2s0_hunt.ml` + `a2_asymptote.ml` (A^{(1)}/A^{(2)} asymptotes).

---

**Update (2026-05-29, cont. 72) — TARGET CONFIRMED TIGHT + TIE-BREAK CE
MACHINE-FOUND + LITERATURE VERDICT + a new (deadline/EDF) attack angle.
No proof breakthrough; the coupled circularity (cont. 69) is unbroken.
Read this first; cont. 71's lag reframe below is still the live framing.**

This session did the verify-before-proving and literature pass the cont. 71
directive asked for, and sharpened the obligation in three decisive ways.

1. **The reframed obligation `A^{(2)} < 1` is TRUE on the proto move-to-front
   order, uniform in D, but TIGHT — no uniform margin.**  New per-tie-break-
   order screen `experiments/a2_sweep/a2_one_s0_screen.ml` at the *S0*
   threshold (not 2·S0), D = 4..60, 600 multisets/D under `max_stake_third`:
   proto order has `near-S0-count = 1`, `P2/S0 < 1`, `max c/S0 < 1` for EVERY
   D.  BUT the ceiling rises monotonically `0.792 (D=4) → 0.975 (D=60)`,
   tracking `(D−1)/D` and Tijdeman's best-possible `1 − 1/(2D−2)` — i.e. the
   slack is `Θ(1/D)` and VANISHES as D→∞.  **Consequence for the proof: it
   must be EXACTLY TIGHT.**  A loose-but-uniform constant bound (which the
   note §5/cont. 69 said "suffices" for the slack 2·S0 threshold) does NOT
   close the S0 threshold.  This is the price of the cont. 71 reframe: it
   buys a free winner branch and the clean "deviation < 1 / within lower
   quota" statement, but the residual `A^{(2)} < 1` is knife-edge.
   (Note: proving `A^{(2)} < 1` is STRICTLY STRONGER than the spec's actual
   need `A^{(2)} < 2` = `at_most_one_near2S0`, so it discharges the existing
   Hypothesis a fortiori — but the dynamical CORE is the same shape either
   way: "at most one simultaneously-critical delegate", static-admissible for
   D ≥ 4 (S0 thr.) / D ≥ 6 (2·S0 thr.), so genuinely reachability.)

2. **Move-to-front is load-bearing — now with a CONCRETE minimal witness
   (machine-found, `experiments/a2_sweep/lex_ce_find.ml`).**

   > **CE-LEX (tie-break necessity):** D=6, S0=12, stakes `[1;1;1;3;3;3]`
   > (`3·max = 9 ≤ 12`, `max_stake_third` holds).  Under the lowest-id (lex<)
   > tie-break a delegate reaches **`c = S0 = 12` (L = 1.0), VIOLATING
   > `|c| < S0`**; under the proto move-to-front order the max credit is only
   > **`9 = 0.75·S0`**.  The config SEPARATES the two orders.

   So `|c| < S0` is FALSE for a valid (cap-satisfying) order — **no
   tie-break-agnostic proof can exist; the move-to-front discipline MUST
   appear in any proof.**  This is the tie-break-axis sibling of CE2/CE3 (the
   static-axis insufficiency witnesses).  Worth a future axiom-free Rocq
   record `move_to_front_necessary` in `StaticInsufficiency.v` (a concrete
   lex<-reachable state with `c = S0`).  Also observed: **equal stakes do NOT
   separate the orders** (both → `(D−1)/D`); the separating regime is
   *unequal stakes that still produce priority (`c+s`) ties*.

3. **Literature verdict (focused search, cont. 72): the bound is GENUINELY
   NOVEL — no off-the-shelf theorem, and the one "best-bet" the survey
   proposed is exactly the static route CE2 already killed.**
   - Tijdeman, *The chairman assignment problem* (Discrete Math. 32, 1980):
     best-possible sup-norm deviation `≤ 1 − 1/(2D−2)` — the right NUMBER to
     aim for (matches our ceiling family) — but proved by a **Hall's-theorem /
     bipartite-matching EXISTENCE argument**, which gives NO per-tick
     inductive invariant.  Unportable to Rocq.
   - Generic max-deficit greedy deviation is provably **O(D)** without a
     weight cap (Cembrano–Correa, *Online Proportional Apportionment*, 2025),
     driven by a near-weight-1 client — confirming the O(D) wall and that
     `max_stake_third` is load-bearing (matches cont. 70 angle 3).
   - Waldspurger stride scheduling: the *pairwise/relative* error bound
     (independent of D) IS portable — but it is **the stride invariant CE2
     already satisfies-yet-violates** (`|c_i s_j − c_j s_i| ≤ S0(s_i+s_j)`).
     So the survey's recommended "pairwise + Σ=0 + cap → absolute" port is
     precisely the dead static route.  No literature theorem gives the
     cap-form (`w ≤ 1/3 ⇒ deviation < 1`) or the move-to-front separation.
   - Full report verbatim is not stored; the actionable distillation is here.

4. **NEW attack angle (4) — real-time-scheduling feasibility / EDF–LLF,
   NOT in the §5 list.**  Lower quota `k_d(n) ≥ ⌊n·w_d⌋` ⟺ `L_d < 1` is a
   **uniprocessor deadline-scheduling feasibility** statement: delegate d's
   m-th win has deadline `⌈m/w_d⌉`; one win per slot; total obligations due by
   n is `Σ_d ⌊n·w_d⌋ ≤ n` = #slots, so the instance is **critically loaded**
   and feasible (this is *why* Tijdeman/Steiner–Yeomans existence holds).
   The max-deficit rule serves `argmax (n·w_d − k_d)` = **the delegate most
   in danger of a lower-quota miss** — an LLF/"most-urgent-first" discipline.
   The cap `w ≤ 1/3` bounds lag growth to `≤ 1/3` per losing step (so a
   delegate can't jump from safe to violating in one skip), and move-to-front
   resolves simultaneous criticality (= `c+s` ties) by rotation.  This recasts
   the prize as: *"max-deficit-with-move-to-front meets all deadlines of the
   critically-loaded periodic instance when every period `1/w_d ≥ 3`."*
   Connects to pinwheel / Liu–Layland (flagged by the survey under Q3).
   HONEST caveat: the crux "runner-up isn't itself critical" still unfolds to
   `A^{(2)} < 1`, so this is a reframing, not yet a proof — but it is a fresh,
   literature-anchored route (EDF/LLF optimality for critically-loaded
   instances) that §5 angles 1–3 (lag-potential / backward-induction / stride)
   did not cover, and it explains mechanistically why the cap is necessary.

**Net for the next session.** The target is confirmed (tight, tie-break-
dependent, novel); the static and pairwise routes are doubly-confirmed dead;
the live candidates are §5-angle-1 (a tight, NOT slack, Lyapunov on reachable
trajectories) and the new angle-4 (critically-loaded EDF/LLF feasibility +
period ≥ 3).  A slack-constant bound is now provably insufficient.  If the
attack stalls again, the §6 consolidation fallback is STRENGTHENED by this
session's CE-LEX (a machine-checkable tie-break-necessity witness) and the
literature verdict (provably no off-the-shelf theorem).

---

**⚠️ SUPERSEDED by the cont. 74 block above for its TARGETING (the
`A^{(2)} < 1` / `|c| < S0` prize). The S0-threshold I2 is FALSE on the proto
orbit (max #{c+s≥S0} = 2), so the cont. 71 entry point ("prove the
deviation-`<1` lemma") is a DEAD route. The lag-coordinate ALGEBRA below
(coordinates, the `M(n+1)=max(A^{(2)},A^{(1)}−1)` recurrence) is still correct
and reusable; its TARGET and "read this first" are not. Live target = the
2·S0 Hypothesis via reachable-win-count characterization, not a Lyapunov.**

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

---

## cont. 91 (2026-06-01) — augmented-credit geometry + stake preconditions exhausted; F-02 parked

Screened three levers on the real `tick_mtf` (verify-before-proving, `/tmp`
screens, notes-only — no `.v` scaffolding):

1. **Excess potential `Φ = Σ_d max(0,(c_d+s_d)−S₀)`.** Sufficient
   (`Φ<2S₀ ⟹ at_most_one`) and true-on-reachable with ~6× margin
   (`maxΦ ≈ 0.33·S₀`), but **not Lyapunov** — single-tick `ΔΦ⁺ ≈ 0.3·S₀`
   (losers crossing S₀ pump it up). Same CE3 boat as `at_most_one`.
2. **Top-two gap `P¹ − P² ≤ S₀`.** Discovered as a clean reachable invariant
   (max gap `= S₀` exactly across batteries; needs the cap — cap-violating
   `[1;1;2;2;3;18]` → 37). But **not admissible-inductive**: enumerating
   Σc=0 states for `[1;1;1;8;8;8]`, a state with gap ≤ 27 ticks to gap = 31.
   Reachable sweep never exceeds 27 → the breaker is unreachable (CE3 sibling).
3. **Stake-distribution precondition** (user proposal: "33% shared by ≥4
   delegates"). Stake-class sweep (12 cap-respecting D=6 vectors) → the
   inductive/non-inductive separator is **max-stake magnitude**, NOT
   holder-count: `s ≤ 7` inductive, `s ≥ 8` not (S₀=27); a single stake-9
   delegate breaks it (`[9;4;4;4;3;3]→29`), three stake-7 keep it
   (`[2;2;2;7;7;7]→27`); count only amplifies the blow-up
   (`[9;9;9;0;0;0]→35`). So multiplicity is refuted and the magnitude version
   = the §5 cap-tightening dead end. BFT note: head-count is not a Tenderbake
   safety parameter (stake-weighted); only the 33% *stake* magnitude is
   BFT-aligned.

**Conclusion.** Every single-state / static lever (potential, gap, threshold,
stake-shape) is now exhausted on the proto MTF model. The sole non-dead family
is an **amortised-over-the-S₀-period** argument — see `P_CHARACTERIZATION.md
§5.2` for the three design leads (orbit-telescoping, a `P²` recurrence,
multi-dimensional discrepancy). It is a DESIGN task with no cheap decisive
screen, so F-02 is parked for a fresh-session attempt; fallback unchanged
(empirical `at_most_one_near2S0_inv`).

## cont. 92 (2026-06-01) — amortised attack executed: 3 leads closed off + empirical-ceiling correction

Executed the fresh-session amortised attempt (the cont. 91 design leads) on the
real `tick_mtf` and the real proto `Swrr_sampler`. **No closure — F-02 stays
parked, fallback endorsed.** But the session is substantive: it (a) closed off
all three leads with concrete negative results, (b) machine-validated two
energy-drift identities, (c) validated `tick_mtf` faithfulness, and (d) CORRECTED
the long-standing "ceiling 1.23·S0" empirical claim. Notes-only; no `.v`
scaffolding (cont. 83/86 precedent). Reproducible artifacts in `notes/`:
`amortised_screen.v`, `sweep_supP1.v`, `sweep_nearcap.v`, `sweep_supP2.v`,
`verify_drift.v`, `faithful_check.v`; plus the extended `test/swrr_proto_probe.ml`.

**The three leads (all CLOSED OFF):**
1. **Orbit-telescoping.** Derived & VALIDATED the unweighted-energy drift
   `ΔE = 2Σcᵢsᵢ − 2S₀·P¹ + Σsᵢ² + S₀²` (`verify_drift.v`, true every step of
   every orbit). Summed over a closed period (E→0 by `orbit_periodic`), it
   telescopes to the orbit-**average** of P¹ — but F-02 needs the pointwise
   **peak**, and the average→peak gap is not closed by the per-step smoothness
   (P¹ moves ≤ S₀/3/step). Telescoping bounds sums, not peaks.
2. **`P²` recurrence (the "missing substrate").** `P²(n+1) ≤ max(P²(n)+S₀/3,
   P¹(n)−2S₀/3)`. Depends on P³ (second-grown-loser rotates up) → **not closed
   in (P¹,P²)** (the §5.1 wall from the dynamics side). Bounds growth, not sup.
3. **Multi-dim discrepancy.** `cᵢ = S₀·Lᵢ`, `ΣLᵢ=0`; the ℓ²-discrepancy
   `√(ΣLᵢ²) = √E/S₀ ≈ 2.1` and GROWS with D (= Lead #1's energy); the ℓ∞ target
   is not controlled by ℓ². Bonus: weighted energy `Σc²/s` has the cleanest
   VALIDATED drift `ΔΦ = (S₀/s_w)(S₀−s_w−2c_w)` (self-corrects when winner
   credit ≥ (S₀−s_w)/2) but is small-stake-dominated — the `1/s` weight that
   produces the clean `Σ2cᵢ=0` cancellation is exactly what blows the bound up
   for `s→1`. Fundamental tension; no clean-drift potential avoids it.

**Empirical-ceiling CORRECTION.** The "proto ceiling 1.23·S0 / A¹≤1.55 / A²≤1.23"
(cont. 73–77) was under-explored: that sweep capped `D≤8`, `S0≤252`, small
stakes, and never hit the `k`-near-cap-bigs + **many-tinies** family (long orbit
⟹ bigs fall further behind). Extending the REAL `Swrr_sampler` probe (cont. 92,
`D` up to 33, `S0` up to 330) gives, 0 recon mismatches / periodicity 14/14:

| quantity | prior (D≤8) | real proto (cont. 92) |
|---|---|---|
| sup max\|c\|/S0 | 1.23 | **1.4615** |
| sup A¹/S0 (winner, free) | 1.55 | **1.7692** |
| sup A²/S0 (residual) | 1.23 | **1.4615** |
| #{c+s≥2S0} (F-02 gate) | 0 | **0** ✓ |
| #{c+s≥S0} | 2 | **4** |

`at_most_one_near2S0` STILL HOLDS (gate=0) — F-02's empirical basis is intact,
only the margin is corrected (residual A² sup ~1.46–1.56·S0 in the tested range
`D≤103`). NB this rises with D and reconciles with the cont. 77 `H(D)` literature
result (deficit ≤ `H(D)·S0`, GROWS with D, `H(4)=2.08>2`; only `max_stake_third`
holds it < 2 — so do NOT read these screens as "asymptotically bounded away from
2": the cap-modulated all-D bound IS the open F-02 prize). The
`3·S0/2` margin-bound hope is dead (A¹=1.77; the 1.50 was a cap-exactly-S₀/3
symmetry artifact). **`tick_mtf` validated FAITHFUL**: on the proto probe's own
witness `[1;1;1;1;62;62;62;62]` it reproduces max|c|/S0=1.230 and A²/S0=1.230
EXACTLY (identical win sequences), so the Compute screens are proto-faithful
triage and the proto probe confirms their predictions (1.44/1.76 → 1.46/1.77).
