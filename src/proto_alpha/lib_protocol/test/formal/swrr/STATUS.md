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

## Lock state

**🔒 SPEC LOCKED at v0.1 — 2026-06-09.**  The SWRR formal project is complete
and locked.  Lock evidence (all green at lock time):

- **Spec axiom-free:** 10 headline theorems `Print Assumptions` = "Closed under
  the global context"; 0 `Admitted` / 0 `admit`; 2-theory build
  (`SwrrSpec.v` + `SwrrExtraction.v`); ZERO research-grade Section Hypotheses.
- **Conformance:** 20/20 Alcotest GREEN (Tier-1 4/4, Tier-2 3/3, Tier-3 6/6,
  Tier-4 3/3).
- **PBT (complete CMBT stack):** QCheck2 quick (212 eq-classes, 0 violations)
  + Monolith-native long (1-hour run, 254 909 scenarios, 288 eq-classes,
  0 divergences, decelerating toward saturation) + model-vs-proto differential
  (49 reps = 49 clean eq-classes, 0 divergences).
- **`/formal-check`:** 10/10 rules pass.
- **Divergence audit:** 0 open findings (F-01 closed, F-02/F-03
  resolved-negative, F-05 covered-by-theorem, F-06 ruled-out, F-07/F-10
  triaged-INFO, F-08 deferred, F-09 closed); pre-lock lens-3 staleness re-walk
  of `swrr_sampler.ml` CLEAN.
- **Security review:** consensus-critical determinism CONFIRMED SAFE; no
  blocker (F-10 is proto-side INFO, outside spec scope).
- **Proof ledger (post-lock maintenance, 2026-06-12, apparatus v1.2):**
  `proof-ledger/` (14 anchors, 14/14 PROVEN, zero-axiom whitelist) +
  `TOOLCHAIN.lock` (rocq 9.1.0, ≥ 9.1.0 soundness floor) +
  `ASSUMPTIONS.md` (TCB enumeration); `check-project.sh` C1–C6 green,
  ledger regeneration byte-identical.

This satisfies apparatus v1.0 lock criterion #1 (SWRR validation); see
`~/.claude/skills/formal-apparatus/VERSION.md`.  The apparatus itself stays
`0.1.0-draft` until criterion #2 (5-project retrofit) also passes.  Post-lock
work is maintenance only (e.g. the optional F-10 proto hardening, the strict
3-run plateau sweep, or C2 if ever resumed) — none required for the lock.

## State summary

**✅ M3 — Tier-4 multi-actor rows 1–2 COVERED (2026-06-09). Tier-4 now 3/3.**
The two open Tier-4 ("SHOULD be covered before lock") scenarios are closed by
adding two family constructors to `Swrr_generators` — `large_power_law` (Zipf,
`stake_i = max 1 (scale/(i+1))`, D ≥ 51, no `2^i` overflow; tagged `Power_law`)
and `bimodal` (one ~49% whale + many equal small; tagged `Over_cap`) — and
wiring both into ALL THREE PBT tiers: the QCheck2 quick grammar
(`test/swrr_pbt.ml`), the Monolith long runner (`test/bakeoff/swrr_monolith_native.ml`,
fam-branches 8/9, primitive bumped to `lt 11`), and the M1f model-vs-proto
differential (`test/swrr_model_proto_diff.ml`, four Tier-4 reps; `n_delegates`
bumped 34→60 so the 50+-delegate shapes are proto-feasible). **Row 1 (50+
delegates, power-law — P1 bound)** is asserted by `o_credit_bound`+`o_discrepancy`
on the certified extraction AND by the real `Swrr_sampler` in the differential;
**row 2 (bimodal ~49% whale — P3 dispersion)** by `o_discrepancy` (= the proven
`selection_discrepancy_bound`) likewise on model + proto. Both reach the
`DC_51_plus` eq-class bucket. Refreshed counts: **QCheck2 212, Monolith 288
(1-hour pre-lock run, 254 909 scenarios), differential 49 reps — all 0
violations / 0 divergences.** The Monolith eq-class count decelerates toward
saturation (258→275→288 over 12 s→40 s→1 h). Tiers 5–6 remain
MAY-stay-uncovered (rare/doc-grade) with the written rationale in
`findings/UNCOVERED_EDGE_CASES.md`. NOT committed.

**✅ Pre-lock security review — CLEAN (2026-06-09, M5).** A SWRR × protocol
interaction review (three parallel investigations, all claims independently
verified against source): **determinism (consensus safety) CONFIRMED SAFE** —
`stakes_pk` from `get_stakes`' `~order:\`Sorted` fold, so the order-sensitive
tie-break is fed a deterministic list ⇒ `Selected_bakers` bit-identical across
nodes; cycle-end ordering, `get_baker` bounds, the activation bridge, and
stake-snapshot composition all verified safe. A subagent's CRITICAL
"consensus-halt" claim (uninitialised `Delegate_sampler_state` under SWRR) was
**refuted on reachability** — the fallback is unreachable in steady-state SWRR
because `Selected_bakers` is precomputed `consensus_rights_delay` cycles ahead.
Recorded as **F-10 (INFO, proto-side latent robustness, non-blocking)** in
`findings/DIVERGENCE_FINDINGS.md` + a LOW `SWRR_credit`-retention note. **No
blocker to the v0.1 lock.** Pre-lock lens-3 staleness re-walk of
`swrr_sampler.ml` also CLEAN (0 new gaps; F-07/08/09 verdicts current).

**✅ M1f — model-vs-proto DIFFERENTIAL LANDED (2026-06-09). M1 COMPLETE.**
`test/swrr_model_proto_diff.ml` is the proto-coupled PBT tier: for ONE
representative clean entry per entry-config eq-class (same family grammar +
`Coverage_probe` tuple as the QCheck2 / Monolith tiers) it runs BOTH the
certified extraction `SwrrModel.precompute_cycle` AND the real
`Swrr_sampler.select_bakers_at_cycle_end`, and asserts agreement on the
**tie-break-robust** quantities only — NOT the selection sequence (proto's
tie-break is an unspecified internal oracle that would yield false
divergences). The four assertions, all proven-spec-backed: (1) per-delegate
WIN COUNTS over one full reduced period `R = S0/gcd` equal `s_i/gcd` on BOTH
sides (`selected_count_exact_over_period`); (2) model win counts ≡ proto win
counts; (3) FINAL credit vectors at `R` agree; (4) both return to 0
(`orbit_returns_to_entry_reduced`). Plus the proto orbit reconstruction
(Nemkovych `c_d(n)=n·s_d−k_d(n)·S0`) is self-checked against proto's stored
`SWRR_credit`. Reuses `swrr_proto_probe.ml`'s chain scaffolding (init chain,
harvest `consensus_pk`, call the real sampler, read back `Selected_bakers`).
SCREEN-FIDELITY: no tick reimplementation on either side. Run:
**46 representatives = 46 clean eq-classes, 0 win-count divergences, 0
win-count≠s/gcd, 0 final-credit divergences, 0 final-credit≠0, 0 recon
mismatches** — each clean eq-class now has ≥1 proto differential check (the M1
acceptance criterion). Scope is clean-genesis entries (proto resets to clean
genesis at cycle entry; the carried regime is covered by the pure-model
tiers). **M1 (PBT layer) is now COMPLETE: QCheck2 quick + Monolith long +
proto differential all GREEN.** NOT committed (awaiting explicit "commit").

**✅ M1e — Monolith-native long runner LANDED (2026-06-09).**
`test/bakeoff/swrr_monolith_native.ml` drives the SAME family grammar + oracles
under Monolith (coverage-guided under AFL; random otherwise), pushing the
eq-class count to plateau and surfacing any oracle violation as a divergence.
Pure model layer (no proto). 12s random-mode smoke: 2775 scenarios, **0
divergences, 274 eq-classes** (> the QCheck2 quick tier's 207 — Monolith
explores more of the entry-config space). `cfg_for`/`entry_of_shape` factored
into `Swrr_generators` so both harnesses share scenario assembly. **Remaining
M1: only M1f (model-vs-proto differential, one representative per eq-class)** —
the proto-coupled piece; QCheck2 quick + Monolith long are both done.

**✅ M1a–d — QCheck2 PBT layer LANDED (2026-06-09, M1 of the maximal plan).**
The locked CMBT component SWRR lacked (a property-based-testing layer) now
exists, in its CI-fast QCheck2 tier.  Built around SWRR's real variety axis —
the static cycle ENTRY (stake vector + credits + D + tie-break), not operation
sequences — per the recorded design.  New files: `test_helpers/coverage_probe.ml`
(REFINED to the entry-config eq-class tuple — mandate-first artifact),
`test_helpers/swrr_generators.ml` (a GRAMMAR of stake-shape families: the F-02
geometric-cluster + F-03 one-larger shapes uniform sampling provably misses,
plus near-/over-cap, varied-gcd, power-law, all-distinct, uniform baseline;
clean + carried regimes), `test_helpers/swrr_oracles.ml` (proven-invariant
oracles — credit bound, P4, P1/P3 discrepancy, exact-period return-to-entry —
plus metamorphic — scale / list-perm / tie-break-order invariance, determinism;
all on the certified extraction, SCREEN-FIDELITY), `test/swrr_pbt.ml` (QCheck2
harness, Alcotest-integrated).  Run: 3000 random + 6000 deterministic scenarios,
**0 oracle violations, 0 skips, 207 entry-config eq-classes covered**.  Conformance
still 20/20.  **Remaining M1: the Monolith-native long runner (coverage-guided)
+ the model-vs-proto differential one-per-eq-class (M1e/M1f)** — they remain the
sole open `/formal-check` Check 6 item; the QCheck2 quick half is done.  Next:
M2 (dual-axis BENCHMARKS from the eq-class count) once the long runner lands.

**✅ F-05 CLOSED — covered-by-theorem (2026-06-09, M4 of the maximal plan).**
The cycle-level periodicity observation (period `P = total_stake`) is now
proven axiom-free in its LITERAL strongest form.  `tick` rewrites only the
credit field (`credit_increment` + winner deduction are both `map`s that
preserve `d_id`/`d_stake` positionally), so all-credits-0 + a clean entry
recovers the ENTIRE state — not just credits.  Three new results in
`theories/SwrrSpec.v` (all "Closed under the global context", 0 admits):
`state_at_step_preserves_d_stakes`, `state_eq_of_components` (generic
list-equality from id+stake+zero-credit agreement), and the helper
`orbit_returns_of_credits_zero` ⟹ **`orbit_returns_to_entry`**
(`state_at_step S0 st_entry = st_entry`) + **`orbit_returns_to_entry_reduced`**
(sharper, at `R = S0/gcd`).  These join the existing
`orbit_periodic_at_total_stake` / `orbit_periodic_at_reduced_period` (credits
→ 0) and `selected_count_exact_over_period` (exact win counts) — together they
discharge BOTH of F-05's empirical forms.  The two old closure-candidate paths
(stride-INV port; periodicity → strict credit bound) are MOOT post-F-02-
RESOLVED-NEGATIVE.  Build GREEN, conformance 20/20.  No new proof was needed
for the periodicity FACT — only the full-state-equality strengthening.  See
`findings/DIVERGENCE_FINDINGS.md` §F-05.

**✅ F-03 / P3 RESOLVED-NEGATIVE (2026-06-08) — branch (b).** Verify-before-proving
confirmed on the certified extraction AND the real `Swrr_sampler` (0 recon
mismatches): **a delegate CAN win twice in a row, mid-period, with `s_i` far below
`S/3`, under the cap** (e.g. `[3;10;10;10;10;10;10;12]`, S0=75, repeater `s=12`,
`3·s=36 < 75`).  So LaTeX P3 (`consecutive ⟹ s_i ≥ S/3`) AND the
`no_consecutive_repeats` Section Hypothesis are both **FALSE** — and were DELETED.
Root cause (Nemkovych report `~/Downloads/report_nemkovych.pdf`): `S/3` was an
over-formalisation of a *Desirable* (non-mandatory), *conditional* goal; the report
tables SWRR as "allows same baker in a row: not often", and the hard no-consecutive
guarantee belongs to the SSSA post-processor (not deployed).  The team confirmed
anti-consecutiveness was never an SWRR intent.  **Disposition (done):**
`P3_dispersion` + `no_consecutive_repeats` replaced by the proven axiom-free
**`selection_discrepancy_bound`** (`|k_i(n)·S − n·s_i| ≤ D·S` for every prefix `n`
— the per-prefix form of `P1_proportionality`; "Closed under the global context").
LaTeX `thm:dispersion` reframed to "Bounded selection discrepancy (controlled
variance)" + `rem:p3-discrepancy`; PDF rebuilt clean.  **The spec now has ZERO
research-grade Section Hypotheses** (only the `B_pos`/`order_*`/`R_pos` model
parameters remain).  Screens: `test/swrr_p3_screen.ml` (extraction),
`test/swrr_proto_probe.ml` Pass 5 (real sampler).  See
`findings/DIVERGENCE_FINDINGS.md` §F-03.

**Build set reduced to 2 theories (2026-06-08).** `SwrrInfra.v` (orphaned once
the DeltaInv chain was gone), `SwrrMtf.v` (orphaned `tick_mtf` model + Computes,
not load-bearing — the headline holds for an arbitrary order, and proto fidelity
is the extraction≡proto conformance), and `Harmonic.v` (the excluded C2 partial;
C2 is CLOSED) were all REMOVED.  The built project is now `SwrrSpec.v` +
`SwrrExtraction.v` only — both "Closed under the global context", 0 admits.  All
removed theories are recoverable from git history (and `Harmonic.v` from origin).

**⛔ C2 CLOSED — NOT PROVEN (cont. 111, 2026-06-08; user decision).**
`credit_upper_bound_harmonic` (`c < H(D)·S0`) is TRUE (empirically: reachable lag
≤ 0.6·H(D), 0 crossings) but is an **unprovable-by-our-means reachability
conjecture**: every candidate invariant is reachability-only, NOT single-tick-local
(four routes exhausted — Φ potential, static potentials, per-rank lag, orbit
charging; cont. 105–110 — plus the stake-constraint brainstorm cont. 111: a cap
does not make a realistic case tractable). The only handle is the full Adler-SPAA-
2003 charging argument over traces (a heavy dedicated sub-project, NOT opened).
The C2 partial (the reduction `credit_le_harmonic_of_Phi`, base case
`Phi_le_exp_harmonic_clean`, brick `incr_term_bound`) was banked in
`theories/Harmonic.v`, then **REMOVED 2026-06-08** along with the other
non-load-bearing theories (recoverable from git history / origin if C2 is ever
resumed).  The **headline** (fairness=exact-period proportionality, `credit_bound`
`(−S0,(D−1)·S0]`, P1/P2/P4) is FULLY axiom-free and INDEPENDENT of C2 —
`Print Assumptions` = "Closed under the global context". C2 only tightened a
constant (linear `(D−1)` → log `H(D)`) on an already-proven bound. Full record:
`notes/C2_HARMONIC.md`. The cont.105–111 live-state entries below are the
historical detail of the (now-closed) attempt.

**Live state — cont. 105 (2026-06-08). C2 (`credit_upper_bound_harmonic`,
`c < H(D)·S0` unconditional) — verify-before-proving DONE + the working
sufficient invariant IDENTIFIED. No `.v` change yet (axiom profile unchanged).**
The directive was to prove the optional harmonic tightening of the banked
`(D−1)·S0`. cont. 105 did the disciplined groundwork on the certified extraction
`SwrrModel.tick` (SCREEN-FIDELITY, new artifact `test/swrr_harmonic_screen.ml`):
(1) the bound HOLDS, unconditional, margin ~0.42 (worst realised
`sup_def/H(D) = 0.58`, no break to D=30/S0=2.8M; the cont.100 `2.045·S0` CE sits
at ratio 0.51); it is LOOSE for constructible inputs (Adler's "tight at H(D)"
needs pathological weights). (2) The naive routes are screened-DEAD: the sorted
partial-sum invariant `S_j<(H_D−H_{j−1})S0` is FALSE for j≥2, and the
exponential/ℓ²/excess potentials are NOT Lyapunov (oscillate). (3) **BREAKTHROUGH:
`Φ := Σ_i e^{c_i/S0} ≤ e^{H(D)}` is a TRUE sufficient invariant** — `e^{maxc/S0}
≤ Φ ≤ e^{H(D)} ⟹ maxc ≤ H(D)·S0` exactly; ZERO crossings across every family
(incl. many-tinies D≤1206, homogeneous D≤100), ~25–40% margin. Base MUST be `e`
(log₂D > H(D)). The per-tick core reduces to `ΔΦ ≤ Σ_i x_i e^{p_i} −
(1−1/e)e^{p_w}` (`x_i=s_i/S0`); Φ is not Lyapunov (rises on homogeneous, harmless
since Φ tiny there) — it holds by SELF-CORRECTION, so it's a reachability
invariant needing either a locally-inductive strengthening (contraction `Φ_post ≤
F(Φ_pre)`) or the stake-credit coupling (high stake ⟹ low credit). This clears
cont. 91's "no working potential" blocker. **⚠ Architecture fork (first proof-phase
decision): Reals/Coquelicot route (native to `e^{c/S0}`, new dependency on a
Z-based spec) vs integer threshold-count route (`N_k=#{c≥kS0}` geometric decay,
combinatorial but needs an unfound count-invariant; conservation alone = linear).
Recommend Reals.** Full record + tables + the per-tick algebra: `notes/C2_HARMONIC.md`.
Estimate revised to ~2–5 sessions, ~50% (potential now identified). NOT committed.
**Reals route chosen (user) + reduction LANDED:** new theory `theories/Harmonic.v`
(in `_CoqProject`, GREEN, 0 Admitted) proves the COMPLETE reduction half
`credit_le_harmonic_of_Phi` (`total_stake>0 → Phi st ≤ exp(H(D)) → Forall (c_d ≤
Rharmonic(length st)·S0R st) st`) + `exp_le_inv`/`Phi_denom_nonneg`/`_ge_term`;
the C2 invariant `Phi ≤ exp(H(D))` is the caller-supplied premise (open core =
discharge it on `reachable_in_cycle`). ⚠ **AXIOM COST (concrete): `Print
Assumptions credit_le_harmonic_of_Phi` = 4 standard classical-Reals axioms**
(`classic`, `functional_extensionality_dep`, `ClassicalDedekindReals.{sig_not_dec,
sig_forall_dec}`) — inherent to Stdlib `Reals`; Harmonic.v is the ONLY non-axiom-
free theory; the Z-based fairness/core (P1/P2/P4, lower bound, (D-1)·S0,
exact-period) is UNAFFECTED. Pivot to QArith integer route preserves strict
axiom-freeness at the cost of an unfound count-invariant — **user acceptability
call pending**.

**Live state — cont. 106 (2026-06-08). C2 invariant: BASE CASE proven + the
per-element ΔΦ brick LANDED in `theories/Harmonic.v` (GREEN, 0 Admitted, axiom
profile UNCHANGED — same 4 classical-Reals axioms, `Print Assumptions` confirms
NO new/SWRR-specific axiom). NOT committed.** Three new lemmas:
(1) **`Rharmonic_exp_lower`** (`INR n + 1 ≤ exp(H(n))`, i.e. `D ≤ e^{H(D)}`) — the
number-theoretic base fact, induction via `exp_ineq1_le`;
(2) **`Phi_clean_entry_eq` / `Phi_le_exp_harmonic_clean`** — the directive's
"holds at clean entry": a clean entry (all credits 0) has `Φ = INR D ≤ exp(H(D))`,
DONE — this is the BASE CASE of the eventual induction
`is_valid_cycle_entry st → Φ ≤ exp(H(length st))`;
(3) **`incr_term_bound`** (`exp q·(exp x−1) ≤ x·exp(q+x)`) — the directive's
"Start from the per-tick bound … use `exp_minus1_le`": the pointwise core of the
ΔΦ-bound LHS `Σ_i x_i e^{p_i}`.
**Open core narrows to the `reach_step` (per-tick) case.** Confirmed structurally:
induction on `is_valid_cycle_entry` (whose `reach_step` constructor is "closed
under tick") needs single-tick-LOCAL preservation in the step, which is FALSE
(homogeneous Φ rises, §J) — so naive induction does NOT close it; the
single-tick-preserved strengthening `J ⟹ Φ ≤ e^{H(D)}` (route (a) contraction
`Φ_post ≤ F(Φ_pre)` or route (b) stake-credit coupling) is the research-grade
locus. Estimate ~2–4 sessions. Full record: `notes/C2_HARMONIC.md`.

**Live state — cont. 107–108 (2026-06-08). Open `reach_step` core CHARACTERISED;
the static-potential class (routes a + b) SCREENED-DEAD; only trajectory-level
remains. Notes + screen only (no `.v` change; theories GREEN, axiom profile
unchanged).** Extended `test/swrr_harmonic_screen.ml` §M/§N (certified
`SwrrModel.tick`). Three decisive negatives:
(1) **Barrier via Φ is circular** — `T_rise ≈ supΦ` (sup reached BY a rising tick,
`r@sup>1`), so `sup ≤ T_rise+maxJump` is an identity not a bound (§M).
(2) **Symmetric-convex impossibility** — a homogeneous tick spreads credits at
fixed sum, so by Jensen every symmetric convex `Σg(c_i)` rises (one-line proof
exp/ℓ²/excess all dead) (§M).
(3) **ALL static sum-potentials rise** — concave power `(c/S0+1)^α` (every α, AND
useless `D^{1/α}−1` bound), rank-weighted top-heavy `Σ(1/j)e^{c_(j)/S0}`,
stake-weighted `Σ(s_i/S0)e^{c_i/S0}`, convex `exp` — ALL non-Lyapunov (§N+§L).
**Route (2) (stake-aware/asymmetric static potential) EXHAUSTED.**
**Deep reason:** a static sum-potential sees only conservation `Σc=0` = the linear
`(D−1)S0` ceiling; beating it to `H(D)` needs the greedy SELECTION history (a
trajectory property), not any level set of the current credits — the SAME wall as
F-02's `2·S0`. **Remaining route = trajectory/orbit-level ONLY:** (i) integer
threshold-count `N_k=#{c_i≥kS0}` with a dynamic rule-aware count-invariant, or
(ii) amortised inter-win-gap over the orbit (cont. 92/95 hit avg-not-peak walls
for `2·S0`). No identified handle. The base case + reduction stay banked;
`Phi ≤ exp(H(D))` remains an empirically-validated reachability conjecture
(0 crossings, margin ~0.4). Full record: `notes/C2_HARMONIC.md` §cont.107/108 +
refuted-routes table.

**Live state — cont. 109 (2026-06-08). Route B (trajectory/integer per-rank lag
bound) SCREENED-DEAD too; ALL natural C2 invariants are reachability-only. Notes +
screen only (no `.v`; theories GREEN, axiom profile unchanged).** Screen §O/§P
(certified `SwrrModel.tick`): the per-rank sorted-lag bound `λ_(j) ≤ Σ_{i=j}^D 1/i`
(`j=1` = the C2 goal) HOLDS on all reachable trajectories (ratio ≤ 0.72) but is
**NOT single-tick-local** — adversarial saturating states cross in one tick.
UNCAPPED: 4 CEs (witness D=8 S0=1534, whale stake 986, rank-3 cluster to 1.024·RHS).
Under **`max_stake_third`**: random screen gave 0 (FALSE POSITIVE, under-sampled),
but the TARGETED near-cap construction (whale x≈1/3 at a saturated mid-rank) gives
185 829 CEs, worst 1.26·RHS (D=12, rank 4). Mechanism: rank-`j+1` delegate with
`x > 1/j` (harmonic gap) crosses `RHS_j`; cap `1/3` only shifts it to ranks `j≥4`.
Same multi-scale-cluster flavor as F-02's CE. **CONCLUSION: Route A (Φ) + Route B
(per-rank), capped or not, are ALL reachability-only — the harmonic ceiling is a
property of the reachable set's distance-from-boundary, NOT a locally-inductive
invariant (same wall as F-02 `2·S0`).** No static-state invariant closes C2; a
closure needs an orbit-amortised argument encoding the selection history, no handle
identified. **C2 attempt CLOSED — recommend STOP.** Banked: reduction + base case +
`incr_term_bound` (axiom-free-mod-Reals); `c < H(D)·S0` stands as an
empirically-validated reachability conjecture (reachable ratio ≤ 0.72). Methodology
win: adversarial sufficiency-test caught the non-locality before a wasted Rocq
induction ([[feedback-test-hypothesis-sufficiency-first]]). Full record:
`notes/C2_HARMONIC.md` §cont.109 + CONCLUSION.

**Live state — cont. 110 (2026-06-08). Orbit/trajectory CHARGING argument probed
(screen §Q) — harmonic structure REAL but only via intricate Adler-style trace
bookkeeping, NO clean inductive invariant. Notes + screen only (theories GREEN).**
At the global-peak-lag state, the peak delegate `m`'s starvation window has every
blocker winning EXACTLY ONCE and `peak-lag ≤ H(#distinct-blockers) ≤ H(D−1) < H(D)`
(Adler SPAA 2003 signature). But (1) "each blocker once" is SPECIFIC to the
high-stake peak delegate (a tiny starving delegate has a whale blocker winning
hundreds of times — not general); (2) "each once" alone gives only the LINEAR
`(D−1)x_m`; the harmonic gain needs the WEIGHTED charging (blocker stakes +
credit-comparison along the window). ⟹ the genuine (literature) route is intricate
trajectory bookkeeping over traces, NOT a single-state inductive invariant — a
substantial multi-session formalisation with real risk (same average-not-peak wall
as cont. 92/95). **All four routes explored — Φ (A), per-rank (B), static
potentials, orbit charging — none yields a clean handle. C2 CLOSED; STOP unless
committing to the full Adler-charging trace proof as a dedicated sub-project.**
Full record: `notes/C2_HARMONIC.md` §cont.110.

**Live state — cont. 104 (2026-06-08). F-02 RESOLVED-NEGATIVE; the dead
`c < 2·S0` framework DELETED OUTRIGHT; the headline is now FULLY AXIOM-FREE.**
Per the user decision ("abandon closing 2·S0, it is false"), cont. 104 deleted
the entire `c < 2·S0` framework rather than carrying it as a known-false
Section Hypothesis. Removed from `theories/SwrrSpec.v`: the
`at_most_one_near2S0` Definition + its `at_most_one_near2S0_inv` Section
Hypothesis, `credit_upper_step`, `credit_upper_bound`, the D≤5 discharge
(`at_most_one_near2S0_at_D5` + `is_valid_cycle_entry_max_stake` + `two_in_perm`),
the entire `§ 4.P` P-API (`credit_upper_bound_via_transition` / `_via_abstract_P`
/ `_via_competitive` / `_phantom_exists` / `_via_phantom` + bridges), the
`bounded_gap_*`, `max_credit_*`, and `optimal_le_S0`/EDF blocks; from
`theories/SwrrMtf.v`: all of `§ E` (`credit_upper_bound_mtf_via_transition` +
`credit_upper_step_mtf` + the `tick_mtf` faithfulness infra); and the whole
`theories/StaticInsufficiency.v` file (deleted + dropped from `_CoqProject`).
Net ≈ −2300 lines. `credit_bound_inv` redefined to `(−S0 < c) ∧ (c ≤ (D−1)·S0)`;
`credit_bound` re-proved AXIOM-FREE by assembling `credit_lower_bound` +
`credit_upper_bound_unconditional`; `P1_proportionality` re-proved with the
honest RHS `|Selected_i·S0 − B·s_i| ≤ D·S0` (was the now-deleted `2·S0`).
**`Print Assumptions` reports "Closed under the global context" for
`P1_proportionality`, `credit_bound`, `credit_upper_bound_unconditional`,
`credit_lower_bound`, `orbit_periodic_at_reduced_period`, `P4_conservation`.**
The ONLY remaining Section Hypothesis on the spec is `no_consecutive_repeats`
(F-03, separate); `B_pos` + the `order_*` total-order axioms are spec
parameters, not the dead framework.  **[SUPERSEDED 2026-06-08:
`no_consecutive_repeats` has since been DELETED (F-03 RESOLVED-NEGATIVE);
the spec now has ZERO research-grade Section Hypotheses — see State summary.]** 0 `Admitted`/`admit` across all theories;
all 5 (kept) theories GREEN. LaTeX `SWRRSpec.tex` reconciled: `lem:credit-bound`
now the unconditional `(−S0, (D−1)·S0]`, `thm:proportionality` RHS `≤ D`, the
at-most-one exposition remarks collapsed to one "abandoned" remark; PDF rebuilt.
**F-02 is RESOLVED-NEGATIVE** — `c < 2·S0` is FALSE (clean-entry CE 2.045·S0 on
real `tick`+`tick_mtf`, `notes/witness6b.v`); shipped guarantees = exact-period
fairness (deviation 0, `selected_count_exact_over_period`) + the unconditional
`(D−1)·S0` ceiling + `−S0 < c`. `H(D)·S0` (harmonic) is the OPTIONAL future
tightening (C2), NOT a recovery of `2·S0`. **All "fallback gate=0 endorsed" /
"PARKED" framing below is SUPERSEDED.** Build: `PATH=$HOME/.opam/rocq/bin:$PATH make`.

**Live state — cont. 97 (2026-06-02). Spec `R`-definition corrected +
orbit-periodicity strengthened to the reduced period.** Per the F-02
design-doc author (Nemkovych, `SWRRSpec.tex` bib), the spec had conflated two
objects under `R`. Corrected: the LaTeX now uses `B` = blocks-per-cycle
(10800; the operational `mod B` shift, precompute length, P1/P4) and reserves
`R` = **orbit period** = `S / gcd_i(s_i)` (new Notation "Orbit period" +
Theorem P5 "Orbit periodicity"). New axiom-free Rocq theorem
`orbit_periodic_at_reduced_period` (`theories/SwrrSpec.v`): from a clean valid
entry, after `reduced_period st = total_stake / pgcd_stakes` ticks every credit
returns to 0 — **STRENGTHENS** `orbit_periodic_at_total_stake` (period `S0`)
since `R | S0` (equality iff coprime stakes, the generic mainnet case).
`Print Assumptions` Closed; `Check` carries only `order` (no `R`, no F-02
premise). cont. 98: the Rocq Section variable was RENAMED `R` -> `B`
(blocks-per-cycle) for full symbol parity with the LaTeX; the orbit period is
the derived function `reduced_period` (= LaTeX `R`). Build green, theorem still
`Print Assumptions` Closed. NB cont. 97 also
recorded (negative) that the pgcd reduction does NOT help close F-02: it is a
scale-invariant WLOG normalisation (the `c/S0` ratio is unchanged), and the
hard regime already has `gcd = 1`. 5 theories GREEN; F-02 still PARKED.
Screen `notes/distinct_stake_ce.v` (distinct-stake `c+s` vs `S0`, real
`tick`/`tick_mtf`) accompanies the colleague Q&A; untracked.

**Live state — cont. 95 (2026-06-01). cont. 92 closed the amortised leads +
corrected the proto ceiling; cont. 93 resolved directive lead #1 (cap-aware
`H(D)`) NEGATIVE; cont. 94 resolved directive lead #2 (the MTF-recency opening,
cluster-band) NEGATIVE + the cluster⟸singleton reduction; cont. 95 resolved the
single-delegate inter-win-gap angle (deficit via orbit periodicity) NEGATIVE.
F-02 remains PARKED; fallback (`at_most_one_near2S0_inv`) endorsed.  cont. 96 =
consolidated bilan `notes/F02_SYNTHESIS.md` (master table of every attempt +
formula + CE, the refined P API, the confidence argument) — the single
authoritative F-02 summary — PLUS two source additions: (a) the UNCONDITIONAL
no-divergence backstop `credit_upper_bound_unconditional` (`c ≤ (D−1)·S0`,
axiom-free, conservation + `credit_lower_bound`, `Print Assumptions` Closed,
carries no Hypothesis — closes its own statement, not scaffolding); (b) the
in-source `§ 4.P` reader's-map of the P API.  5 theories still GREEN.**

**cont. 95 — single-delegate inter-win-gap angle RESOLVED negative.** The
cluster⟸singleton reduction (cont. 94) pinned the residual to one delegate's
deficit; cont. 95 attacked it via orbit periodicity (each `i` wins exactly `sᵢ`
times per `S0`-orbit). Deficit peak ≤ longest non-win run = max inter-win gap
`gᵢ`, so `cᵢ < 2·S0 ⟺ gᵢ < 2·S0/sᵢ` (no delegate waits > 2× its mean gap).
Screened on the real `tick_mtf` (`notes/mtf_interwin_gap.v`, SCREEN-FIDELITY).
TWO exact facts: (1) **pure equal cluster size `k` ⟹ `gᵢ = 2k−1` exactly ⟹
`c+s = S0`** — the pure-cluster sub-case is SOLVED (bound `= S0`); (2) the proxy
`gᵢ·sᵢ/S0` ALSO asymptotes at 2 (`1.75→1.96`, never crossing), like the abstract
`A²` (cont. 93), while actual `cᵢ` stays ≤ ~1.46 — **the MTF margin lives in the
trough, NOT the gap**. NO closure: it is a RESTATEMENT (`gᵢ<2S0/sᵢ ⟺ cᵢ<2S0`, the
cont. 84 IFF, no leverage); periodicity gives the AVERAGE (`Σgaps=S0`) not the
PEAK (the cont. 92 average→peak wall); the circularity persists (bounding others'
credit while `i` waits = `at_most_one`; conservation alone gives only
`c<(D−1)·S0`). The last residual lever not attacked head-on is now mapped.
Detail: `notes/P_CHARACTERIZATION.md §5.6` + `notes/DYNAMICAL_ATTACK.md` cont. 95.

**cont. 94 — the MTF-recency opening (cluster-band) RESOLVED negative.** cont. 93
left ONE opening: a `tick_mtf`-specific NON-sorted recency invariant exploiting
move-to-front's anti-starvation. cont. 94 tested the most direct instantiation —
**C94-A: within any equal-stake class, `max_credit − min_credit ≤ S0`** —
verify-before-proving on the REAL `tick_mtf` (`notes/mtf_cluster_band.v`,
SCREEN-FIDELITY compliant), clean genesis, full `S0`-orbit, the cont. 93 near-2
family. RESULT: the band holds TRUE-AND-TIGHT (`= S0` EXACTLY, every config) and
**quantifies the MTF anti-starvation sharply** (clusters never drift more than
`S0` apart; the abstract static order lets one member fall to a `2·S0` deficit).
**But INSUFFICIENT** (so no closure): (i) VACUOUS for singleton/distinct-stake
delegates (spread 0), which are exactly the ones reaching the highest `c+s`
(1.21·S0 singleton vs 0.92·S0 multi-class); (ii) bounds the class SPREAD not the
class MEAN — pinning the mean is the SAME `c<2·S0` problem recursed onto a
virtual delegate of total class stake (for a singleton, no reduction). ⟹ **the
MTF advantage is localized to multi-member equal-stake clusters; the residual
difficulty lives entirely in the singleton/distinct-stake regime**, where
`tick_mtf` and the abstract `tick` share structure and only the open
H(D)/amortised content separates 1.46 from 2. A closing `P_inv` must control a
single delegate's deficit across its inter-win gap (the §7.2/cont. 92 trajectory
wall), NOT a recency invariant. Joins J1/J2/J3 + credit-sorted as a
mapped-but-non-closing structural form (§8). Detail:
`notes/P_CHARACTERIZATION.md §5.5` + `notes/DYNAMICAL_ATTACK.md` cont. 94.
Fallback gate `#{c+s≥2·S0}=0` reconfirmed on the family.
Two same-session follow-ups (in §5.5): (a) **cluster⟸singleton reduction** — a
class's aggregate `Σcᵢ` is a single-delegate credit process of stake `σ=Σsᵢ`, so
`band + (aggregate<2·S0) ⟹ pointwise cluster bound`; F-02 reduces to the
single-delegate per-stake bound (difficulty localised to singletons, still the
§7.2 wall). (b) **recency=credit-order REFUTED for all-distinct stakes**
(`notes/mtf_recency_distinct.v`): distinct configs show MORE list↔credit descents
(4–8/state, mag ≤1.12·S0) than the clustered control (1) — closes the
recency/sorted family in BOTH regimes; "residual is irreducibly trajectory-level"
is now definitive.

**cont. 93 — cap-aware `H(D)` route RESOLVED negative.** Executed
verify-before-proving on the certified extraction `SwrrModel.tick` (abstract-order
max-deficit), new reproducible artifact `test/swrr_cap_scaling_screen.ml`
(cross-validated: reproduces the cont. 92 proto ceiling `1.4615/1.7692` exactly).
Adversarial capped scan, clean genesis, full `S0`-orbit, `D ≤ ~5000`, cluster
size `k ≤ 600`. RESULT: under the cap the abstract-order residual `A²/S0` **climbs
monotonically toward 2·S0** with equal-stake cluster size `k` (`1.59→1.89` for
`k=3→60`, a `~2−c/√k` asymptote, NEVER crossing 2; `k=60/D≈5000` gives 1.89 vs
uncapped `H(5000)≈9.4`). So the cap COLLAPSES `H(D)→∞` to a finite asymptote AT
2·S0 — with NO sub-2 margin. The near-2 climb REQUIRES exact-tie clusters + the
static tie-break (distinct stakes saturate ~1.68; proto move-to-front ~1.46–1.56).
`max_stake_third` binds only at `k≤3`; the climb runs through `k≥4` where `k·w<1`
(filler room), not the cap. ⟹ **direction (1) ("cap reduces `H(D)·S0` to
comfortably `<2·S0`") is REFUTED for the spec's abstract-order target**: the
comfortable sub-2 ceiling is a proto move-to-front (anti-starvation tie-break)
phenomenon, so a cap-aware sub-2-with-margin proof has hope ONLY for `tick_mtf`,
via MTF's fairness — NOT the cap. Detail: `notes/P_CHARACTERIZATION.md §5.4` +
`notes/DYNAMICAL_ATTACK.md` cont. 93. Two upshots: (a) `credit_upper_bound`
(`c<2·S0`, abstract) corroborated TRUE-but-TIGHT (asymptote at 2, no crossing);
(b) the fallback gate `#{c+s≥2S0}=0`, `A²<1.89` HOLDS across all families at
`k≤600`/`D≤~5000` (beyond cont. 92's `D≤103`) — basis STRENGTHENED.

**cont. 92 (retained) — amortised leads closed + proto-ceiling correction.** All
three amortised leads (orbit-telescoping, `P²` recurrence, multi-dim discrepancy)
reduce to known walls; two energy-drift identities machine-validated on real
`tick_mtf`. The prior "proto ceiling `1.23·S0`" was an under-explored
`D≤8`/`S0≤252` figure; the extended real `Swrr_sampler` probe (`D` up to 33)
gives proto ceiling `≈1.46·S0`, `A¹≈1.77·S0`, `A²≈1.46·S0` (`tick_mtf` validated
FAITHFUL; A² sup `~1.5–1.56·S0` for the MTF order). cont. 87–90 squashed + pushed
(`970f7d81e0`).
Spec `SWRRSpec.tex` v0.1 (standalone). 5 theories GREEN
(`SwrrSpec`, `SwrrMtf`, `SwrrInfra`, `StaticInsufficiency`, `SwrrExtraction`);
every result `Print Assumptions`-Closed, `Check` carries only `order`.
Per-cont. history migrated to `history/JOURNAL.md`; this section is the
current-state snapshot only.

**The credit bound (`−S0 < c < 2·S0`, `theories/SwrrSpec.v`).**
- Lower half `−S0 < c` (`credit_lower_bound`): PROVEN axiom-free (conservation).
- Upper half `c < 2·S0` (`credit_upper_bound`): per-tick step proven
  (`credit_upper_step`) given `at_most_one_near2S0` (≤1 delegate with
  `c+s ≥ 2·S0`). Closed modularly via `credit_upper_bound_via_abstract_P`
  (cont. 85): ANY `P_inv` that is SUFFICIENT (`→ at_most_one_near2S0`) and
  DISCHARGED on the trajectory yields the bound.
  - **Single closure primitive (cont. 88 + merge cont. 90).**
    `credit_upper_bound_via_transition` (SwrrSpec.v §4.y‡) proves the closure
    ONCE over an abstract "tick-like" transition `T` (preserves wf + cap; per-step preservation given
    `at_most_one_near2S0`), instantiated for BOTH `tick`
    (`credit_upper_bound_tick_via_transition`) and the proto move-to-front rule
    `tick_mtf` (`credit_upper_bound_mtf_via_transition`, SwrrMtf.v §E — empirical
    ceiling ~1.46·S0, cont. 92). The MTF lemmas (winner = argmax `c+s`, state
    correspondence, wf/cap/total preservation) follow from `tick_mtf`'s output
    being a PERMUTATION of the same per-tick credit map. All axiom-free;
    Compute-verified the substrate transfers before refactoring. Concretises the
    target + shares infra; does NOT lower the D≥6 discharge difficulty
    (`P_inv` for `reachable_via tick_mtf` = same trajectory wall, §7.1/§7.2).
    **Merge (cont. 90):** the cont. 85 single-state `credit_upper_bound_via_abstract_P`
    (+ `phantom_exists`, `at_D5`) is now a thin COROLLARY of
    `credit_upper_bound_tick_via_transition` (via `reachable_in_cycle ↔
    reachable_via tick` bridges) — the abstract single-state interface IS the
    `tick` instance, so the duplicate induction is removed. One closure
    primitive, three faces: tick, tick_mtf, competitive.
  - **Competitive-suboptimality interface (cont. 89).**
    `credit_upper_bound_via_competitive` (SwrrSpec.v §4.y§): a 2nd modular
    interface discharging `c < 2·S0` from a TRAJECTORY/competitive premise
    (achievability `opt ≤ S0` [= `optimal_le_S0`] + competitive `c < S0 + opt`),
    NOT a single-state `P_inv`. Exposes the obstruction in its real (§7.2)
    competitive-analysis form. Axiom-free, but does NOT lower difficulty
    (trivial at `opt=S0`, harder-than-goal at tight `opt`) — a mapping interface,
    not a discharge.
  - **D ≤ 5: UNCONDITIONAL** (`credit_upper_bound_at_D5`, via
    `at_most_one_near2S0_at_D5` — sum-zero + `max_stake_third`).
  - **D ≥ 6: the SOLE open obligation.** Exhibit a trajectory-dischargeable
    interface-`P` (= discharge `at_most_one_near2S0` uniformly). Currently the
    empirically-validated F-02 Hypothesis `at_most_one_near2S0_inv` (behind the
    `credit_upper_bound_phantom_exists` fallback). Research-grade (~25–40%); a
    weaker uniform `M < c·S0` (any c<2) also closes it.
    - **cont. 91 — PARKED.** Augmented-credit geometry (`Φ` excess potential,
      `P¹−P²` gap) and stake-distribution preconditions all screened on
      `tick_mtf` and ruled out as single-state/static levers (`P_CHARACTERIZATION.md
      §5` rows + §5.2). The sole non-dead family is an **amortised-over-the-
      S0-period** argument (orbit-telescoping / a `P²` recurrence / multi-dim
      discrepancy) — a DESIGN task with no cheap screen, deferred to a fresh
      session. Fallback stays in place; lower bound + D≤5 + the closure infra
      are all banked.
  - **Assumption audit (cont. 90, `Print Assumptions` + `Check`).** Whole chain
    has ZERO global axioms, ZERO `Admitted`/`admit` — all 15 results report
    `Closed under the global context`. The sole assumption (F-02
    `at_most_one_near2S0` on valid entries) is NOT an axiom: it is an explicit
    `∀`-bound, caller-supplied PREMISE, confined to `credit_bound`,
    `credit_upper_bound`, `credit_upper_bound_via_phantom` (the latter's premise
    is the stronger `_2s` rung). `Print Assumptions` alone reports these "Closed"
    too (the Section `Hypothesis` discharges into the TYPE on `End`); `Check`
    surfaces the carried premise — see [[feedback-print-assumptions-section-pitfall]].
    - **Fully unconditional (no F-02 premise at all):** `credit_lower_bound`,
      `credit_upper_bound_at_D5` (D≤5), `optimal_le_S0`, `optimal_lag_le_total`.
    - **Closure interfaces carry no F-02 premise** (obligation relocated to their
      explicit `P_inv`/`opt` args): `credit_upper_bound_via_transition`,
      `..._tick_via_transition`, `..._mtf_via_transition` (SwrrMtf.v; carries not
      even `order`), `..._via_abstract_P`, `..._phantom_exists`, `..._via_competitive`.

**Open research front (F-02).** Machine-checked that the per-tick closure is
EQUIVALENT to `at_most_one_near2S0` (`max_credit_step_iff_at_most_one`, cont.
84) via the sharp recurrence `M(n+1) = max(P¹−S0, P²)`
(`tick_max_credit_recurrence`); the winner branch is unconditionally free under
`max_stake_third`, so the residual is exactly `P² < 2·S0`. cont. 86 mapped a
new sufficient candidate `P¹+P² < 3·S0` — TRUE with margin on the real model
(`sup ≈ 2.27·S0`, `notes/p1p2_screen.v`) but NOT closed in `(P¹,P²)` (needs a
whole-profile potential). **Read `notes/P_CHARACTERIZATION.md` FIRST** (proof-
backed map: sufficient axioms §4, DEAD routes §5, substrate §6); chronicle in
`notes/DYNAMICAL_ATTACK.md`; full record `notes/F02_explanation_fr.md`.

**Positive optimality fact (cont. 87, BANKED axiom-free).** `optimal_le_S0`
(SwrrSpec.v §4.y†) + state corollary `optimal_lag_le_total`: for ANY valid
density there is a win-count schedule keeping every credit `c_i ≤ S0` (EDF
deadline targets `w_i ≥ ⌈n·s_i/S0⌉−1`; feasibility `Σ(⌈⌉−1) ≤ n` +
deadline⟹lag). Pins the hierarchy `optimal ≤ S0 < proto ~1.46·S0 < abstract
2·S0` — the `2·S0` ceiling is a worst-TIE-BREAK artifact. Per-horizon
feasibility (cross-horizon EDF consistency cited, not re-formalised); does NOT
discharge the proto rule (max-deficit reaches `28>27` on `[1;1;1;8;8;8]`,
S0=27), so neither closes nor weakens F-02. See `P_CHARACTERIZATION.md §7.2`.

**Other proven theorems (axiom-free).** `orbit_periodic_at_total_stake` (F-06)
+ `orbit_periodic_at_reduced_period` (cont. 97 — strengthens it to the reduced
period `R = S0 / gcd_i(s_i)`, with `R | S0`; LaTeX Theorem P5),
`nemkovych_structural_relation` (`c_i(n) = n·s_i − w_i·S0`), the M-drift
substrate (`winner_within_max_stake_of_max`, `max_credit`,
`credit_tick_le_max_plus_stake`, `loss_run_credit_growth`). `StaticInsufficiency.v`
records the negative witnesses (CE2/CE3: the bound is NOT statically/win-count
inductive). `SwrrMtf.v` models the proto move-to-front tie-break (parked phantom).

**F-02 empirical validation (5-layer).** model 11.6 M scenarios + mainnet
10800-tick (max|c|/S0 ≈ 0.90) + proto `TC_F02` 33 cycle-boundary + model
`TC_F02b` 600 intra-cycle + proto `TC_C13` 5 under-perturbation; proto probe
`swrr_proto_probe.ml` (real `Swrr_sampler`) `#{c+s≥2S0}=0` across all families.
sup max|c|/S0 = **1.46** on the cont. 92 adversarial many-tinies family (was
mis-reported 1.23 from the under-explored `D≤8` sweep; the gate stays 0).

**Conformance / coverage.** 20 Alcotest scenarios GREEN; Tier-1 4/4, Tier-2 3/3,
Tier-3 6/6, **Tier-4 3/3** (rows 1–2 closed at M3 via the PBT family grammar +
M1f differential; Tiers 5–6 MAY remain uncovered with rationale). Phase 7
lens-3 audit SETTLED (F-07/08/09 triaged). See
§Test intensity, §Open findings, §Open follow-ups below for detail.

## Trust root

Assumptions the conformance chain rests on:

- **Cycle length** (LaTeX `B`, Rocq Section `R`): 10800 blocks/cycle on
  mainnet `proto_alpha`. Spec generalises to abstract `B`; the harness uses the
  live `Constants_storage.blocks_per_cycle` value. (NB cont. 97: in the LaTeX,
  `R` now denotes the orbit period `S / gcd_i(s_i)`, NOT the cycle length — see
  Notation "Orbit period" + Theorem P5. cont. 98: the Rocq Section variable
  spelling the cycle length was renamed `R` -> `B` to match.)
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
- **Max-stake third bound** (the per-delegate stake precondition currently
  carried by `is_valid_cycle_entry`; `SWRRSpec.tex` Notation "Max-stake third
  bound", Rocq `max_stake_third_bound`): `3 · stake_i ≤ total_stake` for every
  delegate `i`.  Aligns with Tenderbake's per-party BFT bound (no single party
  ≥ 1/3); mainnet satisfies it (top baker ~10% of `S0`).
### Final results state (2026-06-09)

- **Headline is FULLY AXIOM-FREE, with ZERO research-grade Section
  Hypotheses.** `Print Assumptions` = "Closed under the global context" for
  every headline result; 0 `Admitted` / 0 `admit`. The only Section variables
  remaining are the model *parameters* `B_pos` / the abstract tie-break
  `order_*` / `R_pos`, which discharge into theorem types on section close
  (not global axioms). Built project = **2 theories** (`SwrrSpec.v` +
  `SwrrExtraction.v`).

- **Fairness = exact-period proportionality** (`selected_count_exact_over_period`,
  via `orbit_periodic_at_reduced_period`): over one orbit period each delegate
  is selected exactly `s_i/gcd` times — **zero deviation, unconditional,
  axiom-free**. This is *the* fairness guarantee. The per-prefix discrepancy
  bound (`selection_discrepancy_bound`, P3) and `P1_proportionality` are the
  secondary short-term-variance corollaries (`|k_i(n)·S − n·s_i| ≤ D·S`).

- **Credit bound (Lemma 3.1) is unconditional:** `−S0 < c ≤ (D−1)·S0`
  (`credit_lower_bound` + `credit_upper_bound_unconditional`, assembled in
  `credit_bound`).

- **F-02 (credit upper bound) — RESOLVED-NEGATIVE.** The conditional
  `c < 2·S0` is FALSE under `max_stake_third` alone (clean-entry CE
  `c = 2.045·S0` on the real `tick`; the deficit tracks the harmonic `H(D)`,
  not a constant `2`). The entire `c < 2·S0` framework was deleted; the
  shipped ceiling is the unconditional `(D−1)·S0`. The harmonic `H(D)·S0`
  tightening (C2) is CLOSED-not-proven and not pursued. Detail:
  `findings/DIVERGENCE_FINDINGS.md` §F-02.

- **F-03 (temporal dispersion / P3) — RESOLVED-NEGATIVE.** The LaTeX
  `consecutive ⟹ s_i ≥ S/3` and the `no_consecutive_repeats` hypothesis are
  both FALSE: a delegate can be selected on consecutive levels mid-period with
  `s_i` far below `S/3` under the cap (confirmed on the certified extraction
  AND the real `Swrr_sampler`). **SWRR does not guarantee anti-consecutiveness
  by design** — even spacing is a *desirable*, non-mandatory goal in Nemkovych,
  delivered by the separate SSSA post-processor (not deployed). P3 was reframed
  to the axiom-free `selection_discrepancy_bound`. Detail:
  `findings/DIVERGENCE_FINDINGS.md` §F-03.

- **F-05 (cycle-level periodicity at `P = total_stake`) — CLOSED,
  covered-by-theorem (2026-06-09).** From a clean valid entry the SWRR state
  is exactly periodic: `state_at_step S0 st_entry = st_entry` as a full list
  equality (`orbit_returns_to_entry`), sharper at the orbit period `R =
  S0/gcd` (`orbit_returns_to_entry_reduced`); credits return to 0
  (`orbit_periodic_at_{total_stake,reduced_period}`) and each delegate is
  selected exactly `s_d/gcd` times over `R` (`selected_count_exact_over_period`,
  deviation 0). All axiom-free. The old ambition of deriving a strict credit
  bound from periodicity is MOOT (F-02 RESOLVED-NEGATIVE). Detail:
  `findings/DIVERGENCE_FINDINGS.md` §F-05.

- The chronicle of how F-02/F-03 were reached (the cont.-by-cont. record,
  counterexample witnesses, the deleted theories) lives in the History archive
  below and in `findings/DIVERGENCE_FINDINGS.md`; it is not part of the trust
  root.

## Architecture

3-layer (spec → executable model → conformance harness; no rate-aware
logic, no simulation proof needed), realised by **2 Rocq theories**:

- **Spec layer** (`theories/SwrrSpec.v`): pure functional model of one
  cycle.  `tick` is the per-step transition (credit_increment + argmax
  selection + winner credit deduction).  The main theorems P1–P4 + Nemkovych
  + the credit bounds + orbit periodicity are stated and proven against this
  layer, all axiom-free ("Closed under the global context").  No research-grade
  Section Hypothesis remains (only the `B_pos` / abstract-order / `R_pos`
  model parameters).
- **Extraction** (`theories/SwrrExtraction.v`): Rocq → OCaml/Zarith
  extraction directives; produces `extraction/SwrrModelZ.{ml,mli}`, the
  certified model the conformance harness differences against `proto_alpha`.

## Test intensity

- Alcotest scenarios: 19 (`test_swrr_proto_conformance.exe`:
  TC_S1 pure model + TC_C1 v0 live shape + TC_C1 v1 single-cycle
  full round-trip + TC_C1 v2 multi-cycle round-trip via
  init_first_cycles + TC_C1 v3 production-path carry across
  cycle boundary + TC_C3 singleton + TC_C4 feature-flag-off +
  TC_C5 newcomer-credit semantics + TC_C6 deactivation reset +
  TC_C7 round mod-wrap + level boundary + TC_C8 credit boundary
  pure-model + TC_C9 equal-stakes tie-break + TC_C10a drop-half
  cycle-transition + TC_C10b new-delegate-half cycle-transition
  + TC_C11 high-credit-winner deactivation + TC_C12 mid-cycle
  stake snapshot drift + TC_C13 Tier-4 row 3 alternating
  deactivate/reactivate with F-02 + ratio + TC_F02b intra-cycle
  F-02 pure-model ratio instrumentation + TC_F02 proto-side
  F-02 credit-bound boundary check)
- Conformance Tezt tests: 0
- Total step-level projection checks: 151 (TC_C1 v1's 12 + TC_C1
  v2's 3 cycles × 12 = 36 + TC_C1 v3's 5 cycles × 12 = 60 +
  TC_C3's 12 singleton positions + TC_C7's 7 boundary-point
  comparisons + TC_C10a's 12 post-deactivation positions +
  TC_C10b's 12 post-registration positions; TC_C4, TC_C5, TC_C6,
  TC_C8, TC_C9, TC_C11, TC_C12 are negative-path / storage-
  default / function-level / pure-model / aggregate-count /
  immutability / exclusion assertions with no proto position-
  level diff)
- Immutability assertions (storage frozen across mid-cycle
  ops): R + len(distribution) = 12 + 3 = 15 (TC_C12's
  pkh-for-pkh diff on Selected_bakers 0 + pair-by-pair diff
  on Selected_distribution_for_cycle 0 across an
  Op.transaction-bearing block bake within cycle 0)
- Aggregate-count assertions (P1 tie-break-invariant): 6
  (TC_C9's 3 proto-side per-delegate counts + 3 model-side
  per-id counts)
- Exclusion assertions (P1 well-definedness post-
  deactivation): 1 cycle × (3 distribution-level + 12
  Selected_bakers positions + 1 length) = 16 (TC_C11's
  probe-cycle assertions verifying target_pkh is absent from
  Selected_distribution_for_cycle 8, absent from each of
  R=12 Selected_bakers 8 entries, and that FA.length = R)
- F-02 credit-bound proto-layer empirical checks: 33 (TC_F02's
  3 delegates × 11 cycle boundaries; 0 violations across all
  checks — direct PROTO-LAYER validation complementing the
  prior MODEL-LAYER 11.6 M-scenario sweep)
- F-02 credit-bound intra-cycle model-layer empirical checks: 600
  (TC_F02b's 5 scenarios × 10 cycles × 12 ticks at D ∈ {3, 4}; 0
  violations across all checks — direct MODEL-LAYER intra-cycle
  validation strengthening the cycle-boundary form to every
  reachable post-tick state per Lemma 3.1's `reachable_in_cycle`).
  Global ratio ceiling `max(|c|) / S0 = 0.750 = (D−1)/D` hit on
  the equal-stakes D=4 scenario at cycle 0, tick 0; equal-stakes
  D=3 hit `0.666 = 2/3` similarly.  Asymmetric scenarios stay
  ≤ 0.466 (power-law D=4) and ≤ 0.428 (TC_C1 v1 shape).
  Candidate-strengthening signal for future F-02 closure work.
- F-02 credit-bound under-perturbation proto-layer empirical
  checks: 5 cycle-boundary probes (TC_C13's [active → deact₁ →
  react₁ → deact₂ → react₂] sequence: cycles 2, 7, 8, 13, 14 with
  D ∈ {2, 3}; 0 violations).  GLOBAL_MAX ratio = 0.500 at the
  D=2 deactivation phase (cycle 13); the D=2 phase asymmetric
  ratio matches `(D−1)/D = 1/2` numerically but with non-equal
  stakes (2M and 4M tez survivors, target 1M tez deactivated),
  so this is a stake-dispersion phenomenon, not the equal-stakes
  saturation of TC_F02b cont. 61.  F-02 robust under
  deactivation reset perturbations confirmed.
- Model-only liveness applications: 0
- Production-path SWRR fires exercised: 24 (TC_C1 v3 bakes 2
  cycle-ends past genesis, firing
  `Swrr_sampler.select_bakers_at_cycle_end` for cycles crd+1
  and crd+2 = 3 and 4; TC_C11 bakes 6 cycle-ends, firing for
  cycles 3..8; TC_C10a bakes 5 cycle-ends, firing for cycles
  3..7; TC_C10b bakes 1 cycle-end post-registration, firing for
  cycle 3 with D' = 4; TC_F02 bakes 10 cycle-ends, firing for
  cycles 3..12; all via the production path
  `Delegate_cycles.cycle_end`)
- Manager operations exercised: 4 (TC_C12's `Op.transaction`
  100 tez between bootstrap delegates 0 and 1; TC_C10b's
  `Op.transaction` 100 000 tez funding + `Op.delegation
  ~force_reveal:true` self-delegate + `Op.transaction
  ~entrypoint:Alpha_context.Entrypoint.stake` 50 000 tez)
- Baker policies exercised: 2 (TC_C11's + TC_C10a's `Excluding
  [target_pkh]` policy via `Block.bake_until_n_cycle_end`,
  driving the natural-inactivity deactivation trigger across
  4–6 cycles)
- **Tier-1 coverage** (`findings/UNCOVERED_EDGE_CASES.md`):
  **4 of 4 rows closed** — singleton (TC_C3), feature-flag-off
  (TC_C4), newcomer zero-credit (TC_C5), deactivation reset
  (TC_C6).  Pre-lock coverage requirement satisfied for Tier 1.
- **Tier-2 coverage**: **3 of 3 rows fully closed** — cycle-
  transition (TC_C1 v3 carry + TC_C10a drop + TC_C10b new-
  delegate, full row 1 closure); mid-cycle high-credit-winner
  deactivation (TC_C11, row 2); mid-cycle stake snapshot drift
  (TC_C12, row 3).  Pre-lock coverage requirement satisfied for
  Tier 2.
- **Tier-3 coverage**: **6 of 6 rows closed** — level=0 lookup,
  level=R−1 lookup, round mod-wrap (TC_C7), credit lower-bound,
  credit upper-bound (TC_C8), equal-stakes tie-break (TC_C9).
  Pre-lock coverage requirement satisfied for Tier 3.
- **Tier-4 coverage** (SHOULD-cover): **1 of 3 rows closed** —
  alternating deactivate/reactivate (TC_C13, cont. 62).  Remaining
  open rows: 50+ delegates power-law, bimodal 49% stake.
- **All policy-mandated MUST-cover coverage satisfied.**
  Remaining open work is Tier-4 SHOULD-cover row 1 (50+ delegates
  power-law) and row 2 (bimodal stake) and discretionary research
  (F-03 axiomfree closure, Monolith generator extension, lens-3
  audit, push to origin, equal-stakes Tier-4 variant for (D−1)/D
  ratio ceiling under perturbations).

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

- **F-02 closure under uniform-D Hypothesis surface** — the post cont. 41
  uniform-D `credit_bound` Section Hypothesis is discharged closed-form by
  `credit_bound_discharged` modulo a single Prop precondition
  `at_most_zero_case_T_globally` (equivalently, via §12 iff, the alternative
  threshold surface `at_most_one_above_threshold_globally`).  Both surfaces
  are axiomfree at D ≤ 3 under `no_zero_stakes_at` via §9.6.  Empirical
  validation post cont. 61: 0 violations across MODEL-LAYER 11.6 M
  scenarios + 10 800 mainnet ticks + PROTO-LAYER 33 (cycle, delegate)
  boundary checks via TC_F02 + MODEL-LAYER 600 intra-cycle post-tick
  checks via TC_F02b.  Ratio observation (cont. 61): equal-stakes
  scenarios saturate `max(|c|)/S0` at exactly `(D−1)/D` on the first
  tick from clean genesis; asymmetric scenarios stay ≤ 0.466 in the
  sweep horizon.  This is a candidate inductive-hypothesis
  strengthening worth probing with a wider sweep (high-skew may push
  the ratio higher; structural ceiling is not yet established
  globally).  Two open axiomfree-extension paths:
    - **D = 2 + D = 3 under `no_zero_stakes_at`** — already closed by §9.6
      `credit_strict_lower` (axiomfree, no D restriction beyond the
      `no_zero_stakes_at` assumption).
    - **Fully uniform-D axiomfree closure** (open research) — structurally
      equivalent to the original-shape (α, α) case-A reachability content
      retired in cont. 41.  No active workplan; the `history_strong_inv_holds`
      scaffold + the narrow Hypothesis + W1-W8 wirings were retired in cont.
      41 in favor of the DeltaInv route.
- **F-03 closure attempt** (open research, `no_consecutive_repeats`).
  Estimated 25–40% probability of axiomfree closure in 2–5 sessions.
  Algebraic analysis under `credit_bound` + `max_stake_third` leaves
  consecutive wins possible only when `s_i > S0/(2D)`; tighter analysis
  using both W1 and W2 constraints plus stake constraints might close
  partially.  Would drop Hypothesis surface 2 → 1 valid.
- **Conformance harness coverage extension** — TC_C1 v0/v1/v2/v3 +
  TC_C3..TC_C12 GREEN.  **All Tier-1 rows covered; all 3 Tier-2
  rows covered; all 6 Tier-3 rows covered.**  All policy-mandated
  MUST-cover coverage satisfied (per `policy/CONFORMANCE_POLICY.md`).
  Note: TC_C11's baking-driven natural inactivity flow incidentally
  closed TC_C6's prior open extension (baking-driven integration of
  `Delegate_cycles.update_activity` →
  `reset_credit_for_deactivated_delegates`).  TC_C10b's runtime
  newcomer path (`Op.delegation ~force_reveal:true` self-delegate +
  `Op.transaction ~entrypoint:Entrypoint.stake`) incidentally
  closed TC_C5's prior open extension (full mid-chain
  `register_as_delegate` runtime newcomer path).  Open coverage
  extensions (all discretionary, none lock-blocking):
    - **Tier-4 (SHOULD-cover) — 50+ delegates, bimodal stake,
      alternating deactivate/reactivate**: 3 rows tracked in
      `findings/UNCOVERED_EDGE_CASES.md` Tier 4.  Recommended for
      v0.2 deepening; not lock-blocking under v3 policy.
    - **TC_C2 — multi-cycle stability**: assert across cycle
      transitions that the algebraic invariants (Σc = 0 at cycle
      boundaries, etc.) hold round-trip.
    - **Larger R + denser-tie genesis**: extend to a configuration
      where empirical ties occur, characterise the tie-break
      mismatch surface, then wire the proto's stateful tie-break
      into a model-side oracle so round-trip survives.
- **PBT layer (QCheck2 quick + Monolith-native long) + bake-off** — **QCheck2
  quick tier DONE (2026-06-09, M1a–d)**: `test/swrr_pbt.ml` drives
  `SwrrModel.tick`/`precompute_cycle` (never a reimpl — `/formal-check` Check 9 /
  SCREEN-FIDELITY) via a stake-shape-family grammar against proven-invariant +
  metamorphic oracles; 207 entry-config eq-classes, 0 violations.  **Still open
  (M1e/M1f): the Monolith-native COVERAGE-GUIDED long runner** (push the eq-class
  count to plateau, esp. into the adversarial cluster/ladder regimes) **and the
  model-vs-proto differential** (one representative per eq-class through the real
  `Swrr_sampler`, reusing `swrr_proto_probe` scaffolding).  This remains the sole
  open `/formal-check` Check 6 item (was `pending`; now half-built) — a planned
  deliverable, not drift, not lock-blocking under CONFORMANCE_POLICY v3.  Then M2
  records the dual-axis (eq-classes, source-cov%) table in `report/BENCHMARKS.md`
  and populates the §Last bake-off block below.
- **First lens-3 divergence audit walk** on `Swrr_sampler` (Phase 7) —
  **FULLY SETTLED 2026-05-26 cont. 65**.  Scaffolded + first pass DONE
  cont. 63; lens-1 re-rating DONE cont. 64; F-09 closure + LaTeX-style
  cleanup + CMBT chain refresh DONE cont. 65.  Walked
  `swrr_sampler.{ml,mli}` (299 + 142 LoC), `delegate_cycles.ml`
  cycle-end orchestration (L230-279), `delegate_sampler.ml`
  `baking_rights_owner` + `select_distribution_for_cycle` +
  `clear_outdated_sampling_data` (L241-256, L371-456, L475-488),
  and the `Storage.Contract.SWRR_credit` + `Storage.Stake.Selected_bakers`
  declarations.  Surfaced **3 new findings** (cont. 63), all INFO
  impact: F-07 (cache layer at index 4 not modelled; out-of-scope-
  by-design), F-08 (mid-protocol flag-toggle credit residue;
  governance-gated, deferred-with-rationale), F-09 (migration bridge
  SWRR-None → alias fallback; closure = trust-root documentation
  refinement).  Also scaffolded the apparatus template sections into
  `findings/DIVERGENCE_FINDINGS.md`: coverage taxonomy (scenarios
  VWS/DEL/INA/OBS/GOV × 6 consequence axes), spec coverage boundary
  table, modules-walked tracker, lens-2 composition triage (1
  determinism path C-01 cross-composing F-07/F-08/F-09).
  **Cont. 64** added `**Lens-1 reach**` bullets to F-07/F-08/F-09
  documenting per-scenario reachability verdicts (all confirm INFO
  with no positive adversary reach), flipped F-07 → triaged + F-08
  → deferred-with-rationale (both terminal), and added a
  `## Lens 1 — scenario-model summary` section to the audit doc
  with the audit-wide verdict + settlement check.  Phase 7 audit
  walk near-settled: only F-09's trust-root paragraph in
  `SWRRSpec.tex` remains as an open atomic closure.  Remaining open
  extensions all discretionary: F-09 trust-root closure (~1 LaTeX
  paragraph), Monolith generator extension, second lens-3 pass
  targeting deferred modules (`raw_context.ml` consensus_pk,
  `cache_repr.ml` cache primitive).

## Last bake-off

- Last run: (none yet — no SWRR-native Monolith generator built; Phase-6
  future item, see §Open follow-ups "Monolith-native generator + bake-off".
  `/formal-check` Check 6 = `pending`, not drift.)
- Eq-classes: —
- Source coverage %: —
- Stale relative to last generator update: — (N/A until a generator lands)

## History archive

The per-cont. chronology (cont. 1 → 86) lives in **`history/JOURNAL.md`**
(one-line-per-session log + the detailed commit-anchored archive migrated from
this file on 2026-05-31). For full reasoning consult the relevant commit
message, `findings/DIVERGENCE_FINDINGS.md` §F-02, and `notes/DYNAMICAL_ATTACK.md`.

**⚠️ Historical-numbers caveat (preserved):** the cont. 70–73 entries in the
migrated archive report empirical numbers measured on a HAND REIMPL of the
tick, corrected by cont. 74 on the real proto. In particular "proto stays
< S0" and the `|c|<S0 ⟺ deviation<1` "unlock" are FALSE / a DEAD route.
The cont. 74 figures (ceiling 1.23·S0, `A^{(1)}≤1.55`, `A^{(2)}≤1.23`) were
themselves under-explored (`D≤8`/`S0≤252`); **cont. 92 corrects them to ceiling
≈1.46·S0, `A^{(1)}≈1.77·S0`, `A^{(2)}≈1.46·S0`** on the adversarial many-tinies
family (real `Swrr_sampler`, gate `#{c+s≥2S0}=0` still holds). Treat the older
measurements as historical artifacts; the live truth is the State summary above
and `notes/P_CHARACTERIZATION.md §5.3`.
