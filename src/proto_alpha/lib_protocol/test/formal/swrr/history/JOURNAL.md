# SWRR — Journal

One-line-per-session log. Required per apparatus
`~/.claude/skills/formal-apparatus/docs/context_mgmt.md` §Rule 4.

Format: `YYYY-MM-DD — Duration: Xh — Topic: <one phrase> — Outcome:
<GREEN | PARTIAL | BLOCKED | EXPLORATION>`

## Sessions (newest-first)

```
2026-05-30 (cont. 75) — Duration: ~1h — Topic: R-pillar on the proto probe; quarantine all reimpl screens; wire /formal-check SCREEN-FIDELITY — Outcome: GREEN (no .v change).

Executed the cont. 74 directive's R-pillar.  Extended test/swrr_proto_probe.ml (real Swrr_sampler) with: per-tick win-count discrepancy |k_d(n)−n·w_d| + one-sided deficit/surplus; periodicity P=S0 (state(S0)=genesis); a descending-stake order variant; mainnet-shape distributions.  Built + ran: 7156 runs, 0 reconstruction mismatches.  Proto truth: discrepancy sup 1.2302 (= sup max|c|/S0, Nemkovych ✓; extreme on the deficit side, surplus caps 7/8); periodicity P=S0 holds 0 violations (F-06 confirmed on proto); ASC=DESC sups identical (order/tie-break robust — proto's real order is storage-iteration order, the cons-reversal of get_stakes at delegate_sampler.ml:382); mainnet-shape far tamer (ceiling 0.84, I2@S0 max 1, I2@2·S0 0).  Then git-rm'd all 31 remaining experiments/a2_sweep/*.ml reimpl screens + the dune + build artifacts; experiments/a2_sweep/QUARANTINE.md is the audit record (per-screen→probe-or-dead-route map, source in git at 69e4fd7ed2).  Wired the SCREEN-FIDELITY scan as /formal-check Check 10 (apparatus docs/activation.md) + SKILL.md enforcement item 9; project passes (experiments/ holds only QUARANTINE.md).  Live proof route unchanged: reachable-win-count / balanced-words (Tijdeman), notes/F02_explanation_fr.md §6.10/§6.12 — NOT a local invariant.  Working-tree changes: test/swrr_proto_probe.ml, experiments/a2_sweep/ (31 .ml + dune removed, QUARANTINE.md added), STATUS.md, FILES.md, notes/DYNAMICAL_ATTACK.md, this JOURNAL entry; apparatus: SKILL.md + docs/activation.md.

2026-05-29 (cont. 71) — Duration: ~1h — Topic: lag-coordinate reframing of the credit-bound dynamical attack — Outcome: EXPLORATION (no .v change; sharpened on-paper entry point banked into notes/DYNAMICAL_ATTACK.md).

Resume of the open prize (uniform-D discharge of the credit bound) under the cont. 70 proto-order lock.  No new screens — the property is already validated D-uniform on proto code (TC_F02d).  Read the proto selection loop (`swrr_sampler.ml:173-219`) to pin the exact tie-break = move-to-front-on-win, then re-derived the obligation in NORMALIZED LAG COORDINATES, which is materially sharper than the raw-credit `M_new = max(P2, P1−S0)` form in §2 of the handoff.

On-paper results banked (cont. 71 block at the top of notes/DYNAMICAL_ATTACK.md):
- Coordinates: `w_d = s_d/S0` (`max_stake_third` ⟹ `w_d ≤ 1/3`), `L_d = c_d/S0` = service lag = `f_d − k_d` (Nemkovych); `Σ L_d = 0`; augmented lag `A_d = L_d + w_d`, `Σ A_d = 1`.  Tick: losers `L_d ← A_d`, winner `L_w ← A^{(1)} − 1`.  Proto-order target `|c| < S0` ⟺ `−1 < L_d < 1`.
- Crux recurrence `M(n+1) = max(A^{(2)}, A^{(1)} − 1)`.  Strong induction (IH `M(t) < 1`, t ≤ n): the WINNER branch `A^{(1)} − 1 < 1/3` discharges FOR FREE; the entire open obligation collapses to `A^{(2)} < 1` = at-most-one delegate with `c+s ≥ S0` — exactly HALF the dead `2·S0` Hypothesis (CE2/CE3).
- Static base case `D ≤ 3` for the `S0` threshold (two delegates at `c+s ≥ S0` ⟹ `c ≥ 2S0/3` each ⟹ sum `≥ 4S0/3` vs `Σc=0` + others `> −S0` ⟹ `D ≥ 4`).  The `D ≥ 4` tail is the dynamical core.
- Hardness pinned: `#{d : A_d ≥ 1}` is NOT sum-bounded (others' `A_f > −1` admit `Θ(D)` high delegates) — the O(D) wall, exactly why static fails.  `M(n+1)` is NOT a function of the lag multiset alone (each `A_d` accrues its own `w_d`), so the tie-break decides which weight absorbs the `−1` reset; proto-vs-lowest-id differ ONLY on exact ties yet proto stays `< S0` while lowest-id drifts to `~1.25·S0` ⟹ move-to-front is load-bearing, no tie-break-agnostic proof exists.
- The unlock: `|c| < S0 ⟺ |k_d(n) − n·w_d| < 1` = per-agent DEVIATION `< 1` of the winner word; the rule is max-deficit sequential allocation (apportionment / chairman-assignment / stride scheduling).  Crisp next-session lemma: does max-deficit allocation with all `w_d ≤ 1/3` keep deviation `< 1` at all times?  `max_stake_third` is the documented lever (generic deviation is O(n)); `no_consecutive_repeats` is the balancedness hook.  Refs: Tijdeman chairman-assignment; Fraenkel/balanced sequences; Waldspurger stride deviation.

No .v / test / manifest change.  Working-tree changes for this commit: notes/DYNAMICAL_ATTACK.md (cont. 71 block), this JOURNAL backfill (cont. 69/70/71), STATUS §History cont. 71 entry.
```

```
2026-05-29 (cont. 70) — Duration: ~1h — Topic: proto-order target locked; proto-code D-uniform credit-bound sweep (TC_F02d) — Outcome: GREEN (committed 68bb16e52b; backfilled 2026-05-29 in cont. 71).

Backfilled entry — cont. 70's doc-sync did not touch this JOURNAL at the time; reconstructed from commit `68bb16e52b` + STATUS §History.

VALIDATION.  Realigned the credit-bound work to the PROTO order (not the abstract ∀-order): the `2·S0` ceiling is a modeling artifact, and under the proto tie-break the reachable bound is the tighter `|c| < S0` (saved to memory as `[[feedback-swrr-proto-order-target]]`).  Verify-before-prove moved onto PRODUCTION code: new Alcotest `Slow` case TC_F02d (index 18, `test/test_swrr_proto_conformance.ml`) drives the real `Swrr_sampler.select_bakers_at_cycle_end` via the cycle-end path over `D ∈ {3,4,6,8,12}` with an adversarial one-near-(S0/3)-cap distribution, reads `Storage.Stake.Selected_distribution_for_cycle` + `Storage.Contract.SWRR_credit`, and asserts `|c| < S0`.  GREEN (0.134s).  max `|c|/S0`: D=3,4→0.000, D=6→0.714, D=8→0.799, D=12→0.500; GLOBAL 0.799 < 1, flat/decreasing in D — proto-order bound holds D-uniformly on real code with wide margin.

Also worked + ruled out the `max_stake_third`-exploiting gap-counting proof angle (collapses into the same circularity as the single-delegate backward induction); recorded in `notes/DYNAMICAL_ATTACK.md` along with the stride-theory verdict (basic stride scheduler has O(n) worst-case absolute error ⟹ any proof MUST exploit `max_stake_third` in the win SEQUENCE).  Conformance suite now 20 cases.  Committed `68bb16e52b` (STATUS + DIVERGENCE_FINDINGS §F-02 + notes + test).  The uniform-D dynamic proof remains the open prize.
```

```
2026-05-29 (cont. 69) — Duration: ~2h — Topic: static-insufficiency sharpened + machine-checked (CE3); dynamical attack opened, stalled — Outcome: GREEN (axiom-free CE3 theory, committed 72a4fe0789; backfilled 2026-05-29 in cont. 71).

Backfilled entry — cont. 69's doc-sync did not touch this JOURNAL at the time; reconstructed from commit `72a4fe0789` + STATUS §History.

PROOF + RESEARCH.  Opened the uniform-D dynamical attack on `at_most_one_near2S0_inv` (`notes/DYNAMICAL_ATTACK.md`); it stalled on coupled circularity, so executed the §6 consolidation fallback — and strengthened it.

- CE3, AXIOM-FREE: new theory `theories/StaticInsufficiency.v` (added to `_CoqProject`) proves `at_most_one_near2S0_not_tick_inductive` — the sole Hypothesis is NOT statically self-preserving.  Witness `D=10, S0=30, stakes=[1;1;1;4×6;3], credits=[58;58;58;−24;−25×6]` satisfies wf + `Σc=0` + `max_stake_third` + window `(−S0,2S0)` + the at-most-one condition, yet one `tick` (lowest-id `order0`) yields TWO delegates at `c+s=2·S0`.  `Print Assumptions` = closed.  Sharper than cont. 68's CE2 (stride ⇏ at-most-one): CE3 kills the most direct route — a one-step self-preservation induction — and needs no stride machinery.  Build: 4 theories compile end-to-end.
- Empirics (`experiments/a2_sweep/{phi_potential,topcount,static_induct}_screen.ml`): every sum-over-delegates Lyapunov candidate is O(D) — `Φ=Σ_d(c+s)₊` is non-increasing once max-priority `≥ S0` (0 violations over the sweep) but its ceiling scales ≈`0.22·D`, so no sum-potential caps the max at `2S0`.  Counts `#(c≥S0)≤1` and `max(c+s)<1.3S0` are uniform-in-D on reachable states but NOT statically inductive.
- Research-direction refinement recorded (read before the next attempt): angles 1 and 2 (single-delegate backward induction) are algebraically EQUIVALENT to the core circularity — only a GLOBAL device breaks it; the rule IS the basic stride scheduler whose worst-case absolute error is O(n), so any proof MUST crucially use `max_stake_third` in the win sequence; the `M_new` recurrence building blocks already exist axiom-free (`tick_state_correspondence` + `tick_winner_increment_ge`).
- Discipline win (`[[feedback-test-hypothesis-sufficiency-first]]`, `[[feedback-sweep-range-adversarial]]`): a 200k uniform static-inductiveness screen reported 0 CEs — a false negative; CE3 was found only by targeting the adversarial corner by hand.
- Docs synced: `findings/DIVERGENCE_FINDINGS.md` §F-02 (cont. 69 block), `SWRRSpec.tex` §3.4 reachability-not-local remark, `notes/DYNAMICAL_ATTACK.md` (cont. 69 update), PDF rebuilt.  Committed `72a4fe0789`.  Static now doubly sealed (CE2 + CE3, both machine-checkable); uniform-D dynamical proof remains the open prize.
```

```
2026-05-28 (cont. 68) — Duration: ~2h — Topic: credit-bound STATIC-INSUFFICIENCY proof + dynamical-attack setup — Outcome: EXPLORATION (no .v change; proved no static invariant can close the bound; fresh-session handoff written).

Triggered by a question chain on the uniform-D discharge of at_most_one_near2S0_inv: "is D/S0 small / why does Mainnet work?" then "characterize Mainnet by relations to find a closing precondition?".  Answered empirically + analytically, ending in a decisive negative result that redirects the whole effort.

Empirics (new screen experiments/a2_sweep/at_most_one_near2s0_screen.ml, built via ocamlfind):
- Phase A (ceiling vs D): reachable max c/S0 is FLAT in D — 0.83 at D=4 rising to ~0.96 plateau through D=40, never near 2.0; worst near-count = 0 across 5200 trajectories (5 orders x 400 random multisets/D under max_stake_third x 1500 ticks).  No delegate ever reaches c+s >= 2S0 — stronger than at_most_one, with 2x margin.  => a UNIFORM (D-independent) bound exists; the closing target is uniform, NOT a D-relation.
- Phase B (scale-invariance): same multiset x1 vs x5 gives identical max c/S0 = 0.750000 while D/S0 differs 5x.  D/S0 is a units artifact, provably not the reason it works.  (Mainnet 216 delegates: max_stake/S0 = 0.098, avg/S0 = 1/D = 0.0046; the decentralisation-safe condition max_stake < S0/(D-2) that would close the loose bound is violated by 37/216 delegates — not Mainnet-true.)

Decisive result — STATIC INSUFFICIENCY: re-ran stride_inv_screen (Waldspurger pairwise invariant |c_i s_j - c_j s_i| <= S0(s_i+s_j) holds: 44684 partitions x 5 orders x 13.2M ticks, 0 CEs, S0 in [3,100], D in [2,12]).  Then asked whether assuming it would CLOSE the bound — and found CE2 (verified by Python): D=7, S0=30, stakes [10,10,2,2,2,2,2], credits [50,50,-20,-20,-20,-20,-20] satisfies the FULL stride invariant + Sum c=0 + max_stake_third + credit_lower, yet two delegates have c+s = 60 = 2S0 (at_most_one VIOLATED).  CE2 is unreachable from clean genesis (credits 1.67/2.67·S0 vs reachable ceiling ~0.96).  => the strongest known static fact does not imply the bound; no static invariant of stride strength can; the residual is EXACTLY a reachability statement.  This killed the plan to prove the stride invariant in Rocq (~3-4 sessions) — it provably would not have closed anything.  Methodology: test an auxiliary lemma's SUFFICIENCY (assume it, or find a counterexample) before paying to prove it.

Crux identity (clean reformulation): with M = max credit and sorted priorities P1 >= P2 >= ..., one tick gives M_new = max(P2, P1 - S0).  So max c < 2S0 is preserved iff the second-highest priority P2 < 2S0 (= at_most_one_near2S0); bounding P2 regresses through all order statistics, so no fixed-threshold one-step invariant is preserved — closure needs a trace-level/amortised argument.

Decision: open the DYNAMICAL attack in a fresh session; consolidation kept as the fallback off-ramp.  Wrote the self-contained handoff notes/DYNAMICAL_ATTACK.md (obligation, static-is-dead+CE2, crux identity, empirics, proven lemmas, 3 dynamical starting points, dead ends, consolidation-fallback spec, tools).  No .v / no test / no manifest change.  Working-tree changes left for explicit commit: new screen, notes/DYNAMICAL_ATTACK.md, this JOURNAL entry, STATUS + DIVERGENCE_FINDINGS §F-02 static-insufficiency note.
```

```
2026-05-28 (cont. 67) — Duration: ~1h — Topic: at_most_one_near2S0_at_D5 — the sole credit-bound Section Hypothesis PROVEN axiom-free for D ≤ 5 — Outcome: GREEN (3 theories compile, Check confirms axiom-freeness, committed + pushed).

Triggered by `let's continue swrr formal project` with the cont. 66 handoff's "IMMEDIATE next concrete step" directive.  First proof-bearing change since cont. 66.

Implementation (~1h):
- Added the named lemma `at_most_one_near2S0_at_D5 : forall st, is_valid_cycle_entry st -> (length st <= 5)%nat -> at_most_one_near2S0 st` to `theories/SwrrSpec.v`, just after the `at_most_one_near2S0_inv` Hypothesis declaration.  Discharges the sole credit-bound Section Hypothesis for cycles of ≤ 5 delegates, so for D ≤ 5 the `c < 2·S0` upper bound (hence `credit_bound`, `P1_proportionality`) carries no assumption.
- Proof (contradiction): two delegates with `c+s ≥ 2·S` each give `3·c ≥ 5·S` (from `c+s ≥ 2·S` + `max_stake_third_bound` `3·s ≤ S`), so `3·(c_i+c_j) ≥ 10·S`; with the ≤ 3 other delegates each `> −S` (`credit_lower_bound`) and all credits summing to 0 (`total_credit_zero`), `Σc = 0` forces `S ≤ 0`, contradicting `wf_state`'s `S > 0`.  Two distinct near-`2·S` delegates therefore need `D ≥ 6`.
- Four supporting lemmas, all axiom-free: `is_valid_cycle_entry_max_stake` (`max_stake_third_bound` is tick-invariant via `tick_state_correspondence` + `tick_preserves_total_stake`, so it holds at every reachable state, not just clean genesis); `sum_credits_Permutation` (induction on the `Permutation` derivation); `two_in_perm` (generic two-distinct-element extraction, `in_split` ×2 + `Permutation_middle`); `sum_credits_lower_const` (constant per-element floor `lb` gives `Z.of_nat (length l) · lb ≤ sum_credits l`).  Added `Permutation` to the `From Stdlib Require Import`.  The "sum-list surgery" the file lacked = `sum_credits_Permutation` + `two_in_perm` (now present).
- Friction (2 fixes): (1) a backwards `symmetry` in `two_in_perm`'s `In y (x::l2)` case — goal was already `x = y`, dropped it; (2) `rewrite Forall_forall in Hmst` failed because `Hmst : max_stake_third_bound st` is a folded Definition, not a literal `Forall` — added `unfold max_stake_third_bound in Hmst` first.  Both caught on the first two builds; nia closed the one nonlinear step (`length rest ≤ 3` ⇒ `sum_credits rest ≥ −3·S`) and lia the final linear contradiction — no lia/nia thrash.

Verification: `make -f Makefile.coq` GREEN (SwrrSpec → SwrrInfra → SwrrExtraction).  `Check at_most_one_near2S0_at_D5` after `End SWRRSpec` → `forall (order : ...) (st : state), is_valid_cycle_entry order st -> (length st <= 5)%nat -> at_most_one_near2S0 st`: the SOLE premise is the section tie-break parameter `order` (present in every theorem); `at_most_one_near2S0_inv` does NOT appear, so D≤5-freeness is genuine, not a Section-discharge artefact (per `[[feedback-print-assumptions-section-pitfall]]`, `Check` is authoritative here, not `Print Assumptions`).  `+125/−1` LoC in `theories/SwrrSpec.v` only; no extraction `.ml` changed (proof-only addition), so the 19-test OCaml conformance suite is unaffected.

This is a one-shot finite-D corollary, NOT the first rung of a D-ladder.  The `D ≥ 6` tail — which contains Mainnet's `D ≈ 216` — must be discharged by a UNIFORM-D argument (pigeonhole / cycle-level / trace induction / Lyapunov) or left as the empirically-validated Hypothesis (Mainnet sweep max|c|/S0 ≈ 0.90, zero delegates near `2·S0`).  Proving `_at_D6`, `_at_D7`, … in sequence is the non-converging D-stratification trap (`[[feedback-d-stratification-non-converging]]`) and is explicitly out of scope — reinforced by Zay this session.

Committed (explicit user "commit") as `db113e2c9d` (SwrrSpec.v + STATUS.md §State-summary/§History/theory-table sync; `.lia.cache` left untracked).  Pushed (explicit user "push to origin"): fast-forward `a7fd32923a..db113e2c9d`, carrying cont. 60-67 up at once — origin had actually been at cont. 59, not cont. 60 as the memory note recorded.  `origin/zaynah@formal-experiments2` now = HEAD, fully synced.  Stack depth 0 after commit+push.
```

```
2026-05-27 (cont. 66) — Duration: not recorded (backfilled 2026-05-28 in cont. 67) — Topic: credit_bound rewrite — strict S0 → asymmetric 2·S0, upper bound DERIVED from a single-state at_most_one_near2S0 hypothesis — Outcome: GREEN (committed daa58adf04).

Backfilled entry — cont. 66's doc-sync did not touch this JOURNAL at the time; reconstructed from commit `daa58adf04`.  First proof-bearing change since cont. 46.  Self-paced batch from in-repo `notes/RESUME_2S0_spec_rewrite.md`.

Core change: the credit-bound layer of `theories/SwrrSpec.v` moved from the (false-for-abstract-order) strict `−S0 < c < S0` Hypothesis discharged via the DeltaInv chain to an asymmetric `−S0 < c < 2·S0`, with the upper half DERIVED from a single structural-reachability hypothesis rather than assumed flat.  Why asymmetric: the strict S0 bound is FALSE for an abstract tie-break `order` (a lowest-id order overshoots to ~1.25·S0); the overshoot is a tiebreak artefact (proto/realistic orders keep `c ≤ S0`), and `c < 2·S0` under bare `max_stake_third_bound` is conjectural (no sweep), so it stays a Hypothesis.

- `credit_lower_bound` (`−S0 < c`): PROVEN axiom-free, by induction on the cycle-entry derivation — selected delegate's pre-deduction credit positive by conservation (new `total_credit_zero`), others via IH + non-negative stakes.  New helpers `sum_credits_all_zero`, `total_credit_zero`, `reachable_preserves_valid_entry`.
- `credit_upper_step`: PROVEN axiom-free — one tick preserves `c < 2·S0` given `at_most_one_near2S0` (≤ 1 delegate with `c+s ≥ 2·S0`), since a loser at ≥ 2·S0 would force the selected delegate (max increment, via `tick_winner_increment_ge`) to be a second one.  Helpers `total_stake_nonneg`, `in_stake_le_total_stake`, `tick_winner_in_state`.
- `at_most_one_near2S0_inv`: the SOLE Section Hypothesis (F-02).  Single-state, per-tick-checkable, NoDupStake-free, Mainnet-validated (`experiments/a2_sweep/mainnet_sweep.ml` over the live 216-delegate set, 10800-tick cycle → max|c|/S0 ≈ 0.90, zero delegates near 2·S0), free for D ≤ 5 by sum-zero.  Current form of the one structural assumption present at this spot since the scaffold (`at_most_one_A2` → NoDupStake-era narrow combinatorial → DeltaInv threshold → now).
- `credit_upper_bound` (`c < 2·S0`) DERIVED from it; `credit_bound` assembles `−S0 < c < 2·S0`.  `same_stake_credit_diff_bound` (`|c_i−c_j| ≤ S0` for equal stakes) proven, kept as the tool for a future bracket-style discharge.
- `is_valid_cycle_entry` simplified `stake_multiplicity_bound → max_stake_third_bound`; the bracket / multiplicity / F-01 layer excised; `theories/DeltaInv.v` → `DeltaInv_legacy.v` and dropped from `_CoqProject` (build now 3 theories); the old strict-S0 spec preserved as `theories/SwrrSpec_legacy.v` (out of build).  `P1_proportionality` narrowed to a clean entry to keep `≤ 2·S0` (general entry only `≤ 3·S0` — a fork surfaced via AskUserQuestion; Zay chose clean-entry-≤2S0); `P3_dispersion` unchanged.

Verification: `make -f Makefile.coq` GREEN; `Check credit_bound` / `P1_proportionality` show `at_most_one_near2S0_inv` as the sole forall-bound premise; `Print Assumptions credit_bound` / `credit_lower_bound` / `credit_upper_step` / `same_stake_credit_diff_bound` → "Closed under the global context".  `SWRRSpec.tex` cleaned to a STANDALONE spec (no Rocq/file/version references); `findings/DIVERGENCE_FINDINGS.md` §F-02 rewritten; STATUS synced; PDF rebuilt.  No conformance/model `.ml` touched — extraction byte-identical, 19-test OCaml suite unaffected.  Committed `daa58adf04` (amended in place; unpushed at the time — later pushed in cont. 67).
```

```
2026-05-26 (cont. 65) — Duration: ~30min — Topic: Phase 7 audit-doc-settlement bundle (F-09 closure + LaTeX style cleanup + CMBT chain refresh) — Outcome: GREEN (PDF rebuilt cleanly, all 3 closures landed atomically).

Triggered by `/formal-apparatus formal-check` audit which surfaced 2 drift items (DRIFT-1: 2 `§F-02` LaTeX style violations at SWRRSpec.tex L326 + L361 per `feedback_latex_spec_style.md` rule that spec be self-contained; DRIFT-2: CMBT completeness chain item 4 `test/ with conformance harness` still showed `[ ]` despite cont. 47-62 landing 19 GREEN Alcotest scenarios with live `Block.alpha_context` round-trips).  User authorised bundling DRIFT-1 + DRIFT-2 + cont. 64's named-pending F-09 closure in one atomic cont.

Implementation (~30min):
- 3 sequential Edit calls to `SWRRSpec.tex`:
    1. Dropped `audited in findings/DIVERGENCE_FINDINGS.md §F-02.` clause from `\begin{remark}[Reachable-state nature of \cref{lem:credit-bound}]` (~L326).
    2. Restructured the trailing sentence `See §F-02 for the empirical record, the DeltaInv-chain discharge route<footnote>..., and the open closure paths.` to a self-contained complete sentence: `The DeltaInv-chain discharge route<footnote>... reduces the assumption to a single explicit Prop precondition equivalent to the assumption itself; open closure paths uniform in $D$ remain research-grade.` (~L360-377).
    3. Added third bullet "Activation boundary" to `\subsection*{Scope}` itemize (after "Composition boundary"): spec governs cycles starting from the first cycle whose round-0 sequence was produced by `precompute` at the preceding cycle-end; cycles before SWRR activation + bridging cycles bounded by `consensus_rights_delay` are out of scope; cross-algorithm transition is a one-time activation event not modelled here.  Closes F-09 atomically.
- 1 Edit to `METHODOLOGY.md`: flipped CMBT completeness chain item 4 `[ ]` → `[x]` and updated parenthetical with concrete state (19 Alcotest scenarios, Tier-1-3 MUST-cover satisfied, suite GREEN 19/19 / 0.362s).
- 3 Edits to `findings/DIVERGENCE_FINDINGS.md`: F-09 status flip open → CLOSED 2026-05-26 with closure record; doc-header Status summary table refresh (Closed atomic 1 → 2, lens-3 open 1 → 0, settlement note added); Lens 1 scenario-model summary refresh (F-09 row flip, settlement check FULLY SETTLED).
- 1 Edit to STATUS.md §Open follow-ups (Phase 7 walk → FULLY SETTLED).
- 2 `pdflatex` passes: first pass to refresh cross-references, second pass to confirm clean compilation.  PDF: 7 pages, 385345 bytes, 0 errors, only pre-existing hyperref unicode warnings.  `grep -c "§F-02" SWRRSpec.tex` returns 0 (DRIFT-1 verified fixed).

Stack depth 3 (cont. 63 + cont. 64 + cont. 65, all atomic single-cont., all doc-only).  Per `[[feedback-no-stacked-cont-commits]]` discipline: depth 3 is the escalation threshold for pause-suggestion (4-element form).  At this depth a commit checkpoint is strongly required before any cont. 66 work.  Recommended grouping per the discipline: per-cont. atomic commits (3 commits) preserves finer `git log` granularity; user-discretionary single squash is also acceptable for this all-doc-only stack.

Apparatus drift after this cont.: 0.  Both `/formal-check` drift items resolved atomically.

Phase 7 lens-3-walk phase: FULLY SETTLED 2026-05-26 cont. 65.  All lens-3 findings in terminal state (F-07 triaged, F-08 deferred-with-rationale, F-09 closed-atomic).  Open audit-surface = research-grade Hypothesis cohort (F-02, F-03, F-05) tracked as long-running open problems with empirical validation.
```

```
2026-05-26 (cont. 64) — Duration: ~45min — Topic: Phase 7 lens-1 reachability re-rating of cont. 63's F-07/F-08/F-09 — Outcome: PARTIAL (doc-only; lens-1 mandated sub-phase closed; F-07 + F-08 flipped to terminal; F-09 stays open pending small atomic closure).

Triggered by `let's continue` after cont. 63 close.  Per cont. 63's "Next session prompt", the directive option was lens-1 reachability re-rating of F-07/F-08/F-09.  Per `policy/DIVERGENCE_POLICY.md §Three-lens framework`, lens-1 is policy-mandated as a sub-phase before audit settlement.

Implementation (~45min):
- 4 sequential Edit calls to `findings/DIVERGENCE_FINDINGS.md`:
    1. F-07 lens-1 bullet (per-scenario VWS/OBS/GOV walk-through, network-level argument) + status flip open → triaged 2026-05-26 with `Re-open when:` cache discipline changes.
    2. F-08 lens-1 bullet (per-pathway single-vs-two-amendment analysis, governance-gated reachability) + status flip open → deferred-with-rationale 2026-05-26 with `Re-open when:` second SWRR toggle contemplated.
    3. F-09 lens-1 bullet (per-scenario migration-only non-adversarial walk-through, bridge horizon ≤ `consensus_rights_delay = 2` cycles); status stays open since closure path = ~1 LaTeX paragraph queued for a future cont.
    4. Doc-header `## Status summary` table refresh: added 2 new terminal-state rows (Triaged: 1, Deferred-with-rationale: 1); lens-3-abstraction-boundary open count flipped 3 → 1; narrative paragraph below table updated with per-bucket finding lists.
- 1 Edit inserting new `## Lens 1 — scenario-model summary` section after `## Modules walked` and before `## Refuted candidate properties`: walk date, per-finding verdicts table, audit-wide observation (SWRR's structural narrowness), settlement check (every F-NN's terminal-state assessment).

Outcome: no scenario reach surfaced a positive adversary capability for any of F-07/F-08/F-09 — all three confirm INFO at lens-1.  The SWRR audit's structural narrowness (single algorithm, no monetary value, deterministic output) means most abstraction-boundary gaps are performance/governance/migration boundaries with no adversarial pathway.  Reachability-keyed research findings (F-02 credit_bound, F-03 no_consecutive_repeats, F-05 cycle periodicity) continue to dominate the open audit surface; they remain research-grade with empirical validation.

No build / no test / no .v / no manifest changes — doc-only cont.  Suite GREEN at cont. 62 baseline (19 tests, 0.362s).

Stack depth 2 (cont. 63 + cont. 64, both atomic single-cont., both doc-only).  Recommend commit checkpoint before cont. 65 per `[[feedback-no-stacked-cont-commits]]` discipline.  At depth 2 still below the depth-3 escalation threshold for pause-suggestion.  No-auto-commit per session policy: doc working-tree changes left for explicit user commit.
```

```
2026-05-26 (cont. 63) — Duration: ~1h — Topic: Phase 7 first lens-3 divergence audit walk on Swrr_sampler — Outcome: EXPLORATION (doc-only, 3 new INFO findings).

Triggered by `/formal-apparatus formal-divergence-audit swrr`.  The cont. 62 close had recommended this as the next discretionary advance after Tier-4 row 3 closure.  STATUS.md §Open follow-ups had the entry "First lens-3 divergence audit walk on `Swrr_sampler` (Phase 7)" still open — this cont. closes the scaffold + first pass.

User scope: full scaffold + walk of swrr_sampler.ml (chosen over scaffold-only or walk-only), with all 4 module groups in-scope (swrr_sampler {ml,mli}, delegate_cycles.ml call sites, delegate_sampler.ml:407 flag dispatch, Storage layer).

Implementation (~1h end-to-end):
- Read 4 modules in parallel after the user scoping: `swrr_sampler.ml` 299 LoC + `.mli` 142 LoC, `delegate_cycles.ml` L230-279 (cycle_end orchestration), `delegate_sampler.ml` L220-490 (`baking_rights_owner` + `select_distribution_for_cycle` + `clear_outdated_sampling_data`), `storage.{ml,mli}` (`SWRR_credit` + `Selected_bakers` declarations).
- Scaffolded `findings/DIVERGENCE_FINDINGS.md` with apparatus template sections that were absent: coverage taxonomy (scenarios × consequence axes × impact scale), spec coverage boundary table (8 modelled + 6 out-of-scope-by-design), lens-2 composition triage (1 path), modules-walked tracker (4 walked + 3 deferred).
- Surfaced 3 new INFO findings F-07 (cache layer at index 4 not modelled; out-of-scope-by-design with storage-level conformance as the mitigation), F-08 (mid-protocol flag-toggle credit residue; governance-gated, deferred-with-rationale), F-09 (migration bridge SWRR-None → alias fallback; closure = trust-root doc refinement).
- Updated `STATUS.md §Open follow-ups` (Phase 7 walk flipped to scaffold-+-first-pass-done) + added `STATUS.md §History archive cont. 63` entry.

No build / no test / no .v / no manifest changes — doc-only cont.  Suite GREEN at cont. 62 baseline (19 tests, 0.362s, all GREEN).

Key observation: SWRR is structurally narrower than the staking audit (which surfaced 50+ findings).  The single-module algorithm has 8 spec-modelled transitions; the lens-3 walk found 3 abstraction-boundary gaps and 6 out-of-scope-by-design surfaces.  None of the 3 findings is reachable from ordinary baker / delegator capabilities — F-07 is transparent at protocol-state level, F-08 is governance-gated, F-09 is migration-only.  Reachability-keyed research findings (F-02 credit_bound, F-03 no_consecutive_repeats, F-05 cycle periodicity) dominate the audit surface and are unchanged by this walk.

Stack depth 1 (single cont. atomic).  Recommend commit checkpoint before cont. 64.  No-auto-commit per session policy: doc working-tree changes left for explicit user commit.
```

```
2026-05-26 (cont. 62) — Duration: ~1.5h — Topic: Phase 6.18 TC_C13 Tier-4 row 3 alternating deactivate/reactivate (F-02 + ratio under operation-driven perturbations) — Outcome: GREEN.

Continuation of cont. 61's coverage trajectory.  User asked about workflow for divergence audit (Staking's external audit precedent); confirmed `/formal-divergence-audit` is a defined formal-apparatus sub-command + SWRR is notably under-audited (1 finding vs Staking's 40+) + recommended it ahead of more coverage rows; user opted to finish Tier-4 row 3 first then launch the audit in a fresh session.  Cont. 62 = the row-3 closure.

Implementation (~1.5h end-to-end, 3 build attempts):
- `test/test_swrr_proto_conformance.ml` (+332 LoC): adds `tc_c13_n_deact_cycles_buffer = 1` constant + 4-page docstring + `tc_c13_alt_deact_reactivate` Alcotest case.  Phases A-G: A=post-init probe, B=5-cycle Excluding[target] → 1st deactivation + reset, C=Op.delegation reactivation, D=1 cycle-end → SWRR re-fires with target, E=5-cycle Excluding → 2nd deactivation, F=2nd Op.delegation reactivation, G=1 cycle-end → 2nd re-fire.  F-02 strict + max(|c|)/S0 ratio probed at cycles 2, 7, 8, 13, 14.  Registered as `Slow` Alcotest slot 16 in the suite (after TC_C12, before TC_F02b).

Build iteration: 2 failures, both `Printf.sprintf "%a"` mismatched with `Format.formatter -> ...` printers (`Signature.Public_key_hash.pp`, `Cycle_repr.pp`) — needed `Format.asprintf` instead.  3rd build clean.

Run clean: 19 tests, 0.362s, all GREEN.  TC_C13 ~95ms.  Ratio data:
- A_post_init       cycle=2 D=3 ratio=428/1000
- B_post_deact_1    cycle=7 D=2 ratio=0/1000 (post-reset; floor-div masks the ~32/1000)
- D_post_react_1_fire cycle=8 D=3 ratio=428/1000
- E_post_deact_2    cycle=13 D=2 ratio=500/1000
- G_post_react_2_fire cycle=14 D=3 ratio=285/1000
GLOBAL_MAX = 500/1000 at Phase E.

Observation: ratio is HIGHER under deactivation (D=2 → 0.500) than active (D=3 → 0.428).  With fewer competitors, per-tick credit drift is larger relative to the smaller S0.  The 0.500 numerically matches (D−1)/D = 1/2 for D=2 but stakes are ASYMMETRIC (2M+4M survivors) — not the equal-stakes mechanism from cont. 61's TC_F02b.  This is a stake-dispersion-dependent ceiling, distinct from the equal-stakes saturation case.  Worth probing with a future equal-stakes Tier-4 variant: would the (D−1)/D ceiling survive perturbations on a D=4 equal-stakes harness?  Captured as a discretionary follow-up in STATUS.md §Open follow-ups.

Tier-4 row 3 status: covered.  Tier-4 progress 0/3 → 1/3 closed.

Docs updated (working-tree only, no commit per [[feedback-no-auto-commit-chained-edits]]): STATUS.md (§State summary post cont. 62 framing; alcotest 18→19; Tier-4 row added; new under-perturbation F-02 counter row; §Open follow-ups updated; §History archive cont. 62 entry inserted above cont. 61), findings/DIVERGENCE_FINDINGS.md (F-02 entry new bullet for TC_C13 under-perturbation evidence), findings/UNCOVERED_EDGE_CASES.md (Tier-4 row 3 → covered), this JOURNAL entry, FILES.md (test-row LoC + descriptor + refresh-line).

Anti-stacking discipline: STACK DEPTH 2 (cont. 61 + cont. 62, both atomic single-cont., not bundled).  Commit-checkpoint recommended at cont. 62 close; user choice on whether to commit between cont. 61 and cont. 62 or as a 2-commit batch.  Per [[feedback-no-stacked-cont-commits]]: depth 2 still below depth-3 escalation threshold; another recommendation issued.

Next step (deferred to user choice): user said "after Tier-4 row 3 → launch fresh session for divergence audit".  After commit checkpoint, fresh CC session runs `/formal-divergence-audit swrr` (or free-form walk) to surface candidate differentials.  Findings triaged in this session afterward.

Net state at session close: HEAD c1de130574 on master 23802d1074, +14 commits ahead, 0 behind (unchanged from cont. 60).  TC_C13 + TC_F02b + facade expose + 5 doc files queued locally.  Stack depth: 2.  Coverage state: T1 4/4, T2 3/3, T3 6/6, T4 1/3 (NEW).

2026-05-26 (cont. 61) — Duration: ~1h — Topic: Phase 6.17 TC_F02b intra-cycle F-02 pure-model check + max(|c|)/S0 ratio instrumentation — Outcome: GREEN.

User asked two research questions: (Q1) how many F-02 checks do tests need? (Q2) is F-02 a real property of the implementation?  Answered: F-02 is a real algorithmic invariant (emergent property of the SWRR accumulator, empirically validated at 11.6M model + 10800-tick mainnet + 33 proto-boundary scenarios); closed-form discharge at D ≤ 3 + clean genesis is axiom-free; full-D closure resisting 5+ algebraic angles per the strategic-reset memory.  Coverage scenarios continue amortising F-02 checks per the cont. 60 directive [[feedback-exhaust-f02-during-coverage]].  Strategic plausibility question: can coverage-driven spec refinement provide input to close F-02?  Argued YES with precedent (Staking Finding 7l field retirement; DeltaInv chain emergence) but with the framing nudge: don't make F-02 closure the optimization target of coverage; treat unlocks as side-effect, watch for surprising observable quantities in TC_F02b / Tier-4 row 3 / TC_C15.  User chose TC_F02b first; instrumentation option locked = "always print + assert ratio < 1.0" (= F-02 strict, no additional constraint).

Implementation (~1h end-to-end, 1 attempt clean):
- `extraction/SwrrModel.ml`: expose `tick : config -> state -> (delegate * state) option` (thin facade over `SwrrModelZ.tick`; previously only `credit_increment` and `precompute_cycle` were re-exported).  Edit tool only; no sed.
- `test/test_swrr_proto_conformance.ml` (+182 LoC): adds `tc_f02b_n_cycles = 10` + `tc_f02b_r_int = 12` constants + 3-page docstring + `tc_f02b_intra_cycle_credit_bound` Alcotest case with 5 scenarios (TC_C1 shape 1M:2M:4M, power-law D=4 1:2:4:8M, equal D=3, equal D=4 R%D=0, max-stake-third D=4 3:1:1:1M) × 10 cycles × R=12 ticks = 600 per-tick post-state F-02 checks.  Ratio instrumentation: per-tick `max(|c|)/S0` as `Z.t / Z.t` (no float), per-scenario + global max printed to stderr.  Registered as `Quick` before TC_F02 in the suite.

Build clean (`opam exec -- dune build` only macOS-ld duplicate-library warnings, pre-existing).  Run clean: 18 tests, 0.256s, all GREEN.  Ratio data (cont. 61 surface):
- 1_tc_c1_shape_1M_2M_4M: 428/1000  (cycle=0 tick=0 delegate=2 credit=-3M)
- 2_power_law_D4_1_2_4_8M: 466/1000  (cycle=0 tick=0 delegate=3 credit=-7M)
- 3_equal_D3_1M_1M_1M: 666/1000 = 2/3  (cycle=0 tick=0 delegate=0 credit=-2M)
- 4_equal_D4_R_div_D_clean: 750/1000 = 3/4  (cycle=0 tick=0 delegate=0 credit=-3M)
- 5_max_stake_third_D4: 666/1000  (cycle=0 tick=1 delegate=1 credit=-4M)
GLOBAL_MAX = 750/1000.

Observation: equal-stakes scenarios saturate at exactly `(D−1)/D` on the FIRST tick from clean genesis — the lowest-id wins the tie under `default_int_order = (<)`, receives `c = s − S0 = S0/D − S0 = −(D−1)·S0/D`.  Asymmetric scenarios stay well below.  Quick counter-example sketch in STATUS.md note: D=3 with stakes (1,1,10) at tick 1 produces c=−10 / S0=12, ratio ≈ 0.833 > 2/3, so `(D−1)/D` is NOT a global ceiling — it's the symmetric sub-case ceiling.  Wider sweep (TC_F02b extension, discretionary follow-up) would establish whether ANY global structural ceiling below 1.0 exists.  Candidate inductive-hypothesis strengthening signal for future F-02 closure work.

Docs updated (working-tree only, no commit per [[feedback-no-auto-commit-chained-edits]]): STATUS.md (§State summary post cont. 61 framing; alcotest 17→18; F-02 intra-cycle counter row added; §Open follow-ups F-02 paragraph updated with intra-cycle evidence + ratio observation; §History archive cont. 61 entry inserted above cont. 60), findings/DIVERGENCE_FINDINGS.md (F-02 entry new empirical-validation bullet for TC_F02b + ratio surface), this JOURNAL entry, FILES.md (test-row LoC + descriptor + refresh-line bump).

Net state at session close: HEAD c1de130574 on master 23802d1074, +14 commits ahead, 0 behind (unchanged from cont. 60).  TC_F02b + facade expose + 4 doc files queued locally.  Stack depth: 1.  Coverage state unchanged at T1 4/4, T2 3/3, T3 6/6.

2026-05-25 (cont. 46) — Duration: ~3h — Topic: forward-merge rebase + Phase 6.1 v0 OCaml conformance harness GREEN — Outcome: GREEN.

Started: branch +37 ahead of origin, Phase 6.1 BLOCKED on manifest drift (cont. 45 surface diagnosis: Nds_on_disk constructor missing + proto_025_PsUshuai TEZOS_PROTOCOL missing).  Diagnosis refined this session: root cause is our branch was ~686 (later: 1320) commits behind master + accidentally added `RustDep Nds_on_disk` to product_octez.ml in cont. 28 era (b0c13bf0ce, Staking docs audit collateral); also auto-pulled in 162 proto_025_PsUshuai test/integration files in 7525422adb (Findings 7j-7o session).  Investigation: 119 of 120 proto_025_PsUshuai/test/integration files are content-identical to master (the bulk of the "drift" is just master content carried forward).

Strategy adopted: full forward-merge rebase rather than workaround.  Sub-tasks: (1) squash 37 cont. 28-45 commits → 4 via read-tree --reset -u + commit per bucket; cumulative diff hash verified identical pre/post squash; force-with-lease push (4c9de3aac0 → 01df59fff1).  (2) squash 47 older commits → 5 thematic buckets (B0 formal-experiments base, B1 Staking foundation + apparatus + SWRRSpec.tex, B2 SWRR Phase 5 + Staking GP, B3 SWRR Phase 6 step 1+2 cascade, B4 PhiABound buildup); combined with 4 cont. squashed = 9; force-with-lease push (01df59fff1 → 28b7da4a32).  (3) rebase 9 commits over 1320 master commits — only 2 conflicts: B0 file location proto_025_PsGXQmSv → proto_025_PsUshuai rename (resolved: accept new path), B1 manifest API ~c_library_flags:["-lc++"] → ~with_cpp_stdlib:true (resolved: take master's version).  (4) push post-rebase (28b7da4a32 → d22554eec0).

Phase 6.1 v0 (TC_C1 — 3-delegate live SWRR shape) drafted in cont. 46 working tree (~190 LoC).  5 API fixes needed against master's current state: Swrr_sampler.get_baker return type, Environment.Error_monad.tzresult qualification, Cycle_repr.of_int32_exn for Alpha_context.Cycle → Cycle_repr conversion, Environment.FallbackArray (protocol-env not stdlib), Environment.wrap_tzresult to bridge protocol-env Storage calls into top-level tzresult.  All landed in single edit cycle.

dune build src/proto_alpha/lib_protocol/test/formal/swrr/test/test_swrr_proto_conformance.exe: GREEN.  dune exec: 2 tests run, 0.025s, all PASS.  TC_S1 (pure model precompute conservation) + TC_C1 (3-delegate live-chain SWRR shape — FallbackArray length = blocks_per_cycle + every consensus_pk.delegate known to Storage.Delegates).  This is the first live Block.alpha_context round-trip in SWRR conformance.

Build verification: make -C manifest check clean; make -f Makefile.coq GREEN for both SWRR (SwrrSpec + SwrrInfra + DeltaInv + SwrrExtraction) and Staking theories.

Lessons captured: read-tree --reset -u + commit is the cleanest non-interactive squash technique (cumulative diff hash verifiable); content-identical drift bulk is auto-resolvable by git rebase; protocol-env vs top-level tzresult mismatch is the dominant Phase 6.1 v0 API hazard.

Net state at session close: HEAD d22554eec0 on master 23802d1074, +9 commits ahead, 0 behind.  Working tree has TC_C1 v0 + dune deps + STATUS + JOURNAL updates ready for commit.

2026-05-23 (cont. 12) — Duration: ~0.5h — Topic: F-05 stride-INV linear preservation steps — credit_increment + loser-loser cases — Outcome: GREEN (two further axiom-free Qed Lemmas, all "Closed under the global context").

Continuation of cont. 11.  User confirmed proceeding with the easy linear cases (credit_increment + loser-loser) before pausing for fresh session ahead of the winner-loser research-grade step.  Both close trivially in <10 min of proof engineering:

`in_credit_increment` (Qed): element-level inversion via `in_map_iff` + `cbn [d_id d_stake d_credit]`.  ~10 LoC.

`stride_inv_credit_increment` (Qed): in_credit_increment on both members of the pair, rewrite total_stake via `credit_increment_total_stake`, then ring-close after rewriting d_credit/d_stake.  Cross product (c+s)·s' − (c'+s')·s = c·s' − c'·s because the s·s' terms cancel.  ~20 LoC.

`stride_inv_post_tick_loser_loser` (Qed): tick_state_correspondence on each d in st' (note: 5 explicit args after Section discharge — order, st, w, st', d — plus 2 proofs).  For non-winners, the if-branch in the c formula reduces to 0 via `Nat.eqb_eq` + reductio (winner's id contradicts Hnw).  Then rewrite total_stake st' = total_stake st via tick_preserves_total_stake, apply pre-INV at (d_old1, d_old2), and ring-close.  Same algebraic shape as stride_inv_credit_increment.  ~50 LoC.

Tactic-iteration learnings: (1) tick_state_correspondence post-discharge takes 5 explicit args incl. order, NOT 4; tick_preserves_total_stake takes 4 (no proof of wf needed).  Saved by Check @tick_state_correspondence to inspect post-discharge signature directly — see [[feedback-print-assumptions-section-pitfall]] sister rule on Section signatures: ALWAYS `Check @lemma` to inspect the post-End signature before crafting application underscores.  (2) The lemma's hypothesis line must write `tick order st = ...` explicitly (matching PhiABound's pattern), NOT just `tick st = ...`; `tick` is the section-discharged symbol that takes order explicitly.

Print Assumptions stride_inv_credit_increment and stride_inv_post_tick_loser_loser both report "Closed under the global context".  No new research-grade Hypothesis introduced.  All eight prior main theorems unaffected.  Hypothesis surface project-wide unchanged.  Zero `Admitted`, zero `admit`.

Remaining F-05 path 1 work: winner-loser preservation case (the research-grade step requiring pick_winner_max + sign-mixed lower bound from argmax) — natural pause point before this step per cont. 11's pause-suggestion.  Estimated 100-200 LoC across 1-2 more sessions for the full path.

Pause-suggestion arguments (per pause-with-arguments rule):
- Context state: ~2h cumulative across cont. 11 + cont. 12, ~40% of 1M window consumed; cache warm but the winner-loser argument benefits from clean intuition.
- Task-specific reason fresh eyes help: winner-loser preservation requires composing pick_winner_max + winner_credit_plus_stake_pos + max_stake_third_bound + sum_credits = 0 to derive the sign-mixed lower bound X ≥ −S0·s_w.  This is the genuinely research-grade step in F-05 path 1; a fresh session re-reads StrideInv.v's sketch + PhiABound's lemma inventory with fresh perspective rather than the discovery-narrative bias of today's screen-then-foundation pattern.
- What is preserved: all three new Qed Lemmas; the proof-strategy sketch in StrideInv.v's comment block; the §F-05 path-1 progress entry in DIVERGENCE_FINDINGS; the commit-prefix taxonomy.
- What is lost: in-flight informal reasoning about WHICH PhiABound lemma combination yields the cleanest argmax-on-(c+s) bound — re-derivation cost is low because the sketch identifies the entry points.

2026-05-23 (cont. 11) — Duration: ~1.5h — Topic: F-05 stride-INV path — adversarial screen + Rocq foundation — Outcome: GREEN (screen passed clean at 65.8M ticks across 5 tiebreaks; foundation file with predicate + clean-genesis base case Qed; all "Closed under the global context").

Continuation of cont. 10's F-05 direction.  User picked F-05 stride-INV port (path 1) over PhiABound disposition cleanup and over F-02/F-03 closure attempts.  Per [[feedback-verify-property-before-proving]] + [[feedback-sweep-range-adversarial]]: empirical pre-validation of the candidate invariant comes first.

Built experiments/a2_sweep/stride_inv_screen.ml (+~320 LoC, pure OCaml).  Per-tick check of `forall i j, |c_i·s_j − c_j·s_i| <= S0·(s_i + s_j)` on every reachable state.  Adversarial sweep S0 ∈ [3, 100], D ∈ [2, 12], 5 tiebreaks (identity, reverse, parity-then-id, random-perm via Fisher-Yates with fixed seed, proto-style transcribed from a2_sweep.ml), cap 50 partitions per cell, 5·S0 ticks per trajectory.  Result: 1033 cells × 50 partitions = 44684 partitions × 5 tiebreaks = 223420 trajectories / 65 831 970 tick checks / **0 violations** across all five tiebreaks, including history-dependent proto-style.  Wall time: 99.71 s.  Strict superset of F-05's first-pass S0 ∈ [3, 30], D ∈ [2, 6], 2-tiebreak sanity check.

Landed theories/StrideInv.v (+~190 LoC).  Section mirrors PhiABound.v's R / order setup so eventual composition with `pick_winner_max` / `winner_credit_plus_stake_pos` is straightforward.  Predicate `stride_inv` defined state-level (computes S0 from total_stake).  Three axiom-free Qed lemmas: `stride_inv_clean_genesis` (LHS=0 from c_d=0; RHS≥0 from total_stake ≥ 0 + d_stake ≥ 0), `stride_inv_from_clean_genesis_constructor` (convenience wrapper matching `is_valid_cycle_entry`'s clean_genesis constructor), plus two helpers `stride_inv_stake_nonneg` / `stride_inv_total_nonneg`.  Detailed proof-strategy SKETCH for per-tick preservation in a 60-line comment block: key insight = credit-increment is cross-product-invariant, so the only non-trivial case is winner-loser, which needs `pick_winner_max` to bound X = c+_w·s_j − c+_j·s_w from below by −S0·s_w; the upper bound is automatic from pre-INV.  Estimated ~200–400 LoC across 5 sub-lemmas + 2 corollary theorems to complete F-05 path 1 over the next 2–3 sessions.

Print Assumptions stride_inv_clean_genesis and stride_inv_from_clean_genesis_constructor both report "Closed under the global context".  No new research-grade Hypothesis introduced this session.  All eight prior main theorems unaffected.  Hypothesis surface project-wide unchanged: 2 valid (F-02 narrow, F-03 no_consecutive_repeats) + 2 refuted-and-recorded (R-01 stake_weighted_P1, R-02 sigma_csq_sublevel_set).  Zero `Admitted`, zero `admit` tactic.

Discipline notes:
- Screen-before-Hypothesis pattern reinforced: had the F-05 first-pass sanity check been extended adversarially before the F-05 entry was written, we'd already know it's clean at S0 → 100.  Now we do.
- Per [[feedback-no-auto-commit-chained-edits]], commit is gated on user explicit "commit" — left as working-tree changes pending direction confirmation.
- Per SWRR no-push directive, even when committed will be held local.

2026-05-23 (cont. 10) — Duration: ~3h — Topic: F-04 sigma_csq_sublevel_set per-tick screen + cycle-level periodicity discovery + stride/VTRR direction recorded — Outcome: EXPLORATION (Hypothesis REFUTED; new open structural observation landed; two formal closure-candidate paths sketched with honest probability landscape).

User asked to "continue swrr formal project — F-04 per-tick concentration-floor closure".  Per [[feedback-verify-property-before-proving]], user picked "Screen per-tick B≤0 first" before any Rocq proof attempt — the right call.  Built experiments/a2_sweep/sigma_csq_b_signcond_screen.ml (+293 LoC, pure OCaml).  Tests TWO independent signals at every reachable pre-tick state where 2·Σc² ≥ S0²: (A) does Δ(Σc²) ≤ 0 (F-04 itself, the strongest possible refutation), and (B) does B(st) ≤ 0 (the in-file closure-target intermediary).  Bundle threshold sweep over K in {0.50, 0.75, 1.00, 1.50, 2.00} * S0² at distinct_stakes filter.

Result: F-04 itself empirically REFUTED.  3561 (A)-violations at distinct_stakes (~31% of 11350 high-regime ticks).  Minimal CE: S0=15, stakes=[1;2;3;4;5], n=8, identity tiebreak — pre-tick Σc²=130 (≥ 112.5 = S0²/2 ✓), post-tick Σc²=160, Δ=+30.  Hand-verified via 8-tick trace from clean genesis (c at n=8 = (-8,-1,6,-2,5), B=+25, winner d_4 at n=9 takes Σc² from 130 to 160).  Threshold sweep: raising K from S0²/2 to S0² still leaves 30/217 = 14% violations; only K ≥ 1.5·S0² gives empty bucket but no separate Σc² ≤ 1.5·S0² invariant proved.  Hypothesis cannot be salvaged by threshold tightening.  Full refutation record in findings/DIVERGENCE_FINDINGS.md §R-02.

Reading: the per-tick form was structurally equivalent to F-02's content (anti-correlation / win-count integrality), not a "structurally simpler relocation" as originally claimed.  The closing-attempt comment block in PhiABound.v at lines 540–583 predicted this in May.  The existing 624M-tick lyapunov_boundedness_screen.ml measured AVG-Δ per bucket, not per-tick max-Δ — averages can mask single-tick CEs to a ∀-tick Hypothesis.  Lesson captured in §R-02: avg-Δ is the wrong signal for ∀-tick Hypotheses; per-tick max-Δ / ∃-tick violation count is.

Implications: PhiABound.v Option B chain (phi_a_bound, credit_bound_via_phi_a, P1_proportionality_via_phi_a) is gated on a Section Hypothesis with no satisfiable instance on reachable states beyond the trivial low-Σc² regime where the implication is vacuous.  Three theorems remain formally axiom-free Rocq terms (Print Assumptions still "Closed under the global context"), but precondition is empirically false on the production-relevant state space.  Original (α, α) chain via F-02 unaffected; remains primary credit_bound proof.  Hypothesis surface project-wide: 2 valid (F-02, F-03) + 2 refuted (R-01, R-02).

Follow-up exploration on user's request "I want to try everything before accepting Conjecture on such a key property": ran cycle-level Σc² screen (experiments/a2_sweep/sigma_csq_cycle_screen.ml, +~280 LoC) to check whether amortized Lyapunov framings might survive where per-tick fails.  STUNNING outcome: at period P = S0 (and every multiple thereof), Σc² returns to exactly 0 at every cycle boundary across all 4166 trajectories.  Not just monotone — PERIODIC.

Extended verification across S0 ∈ [3, 100], D ∈ [2, 12], 5 tiebreaks (identity, reverse, parity-then-id, random-perm via Fisher-Yates with seed, proto-style history-dependent via faithful transcription of a2_sweep.ml's proto_tick) — landed as experiments/a2_sweep/sigma_csq_cycle_screen_extended.ml (+~360 LoC).  Combined coverage: 1.1M cycle boundaries / 0 CEs.  Including proto-style: confirms the property is a feature of the algorithm, not just the spec's static-totalisation abstraction.  Spec ↔ proto bridge not at risk.

Lit review (Waldspurger & Weihl 1995 MIT/LCS/TM-528 "Stride Scheduling" + Nieh & Vaill 2001 USENIX ATC VTRR via pdftotext): the cycle-zero property is documented in stride scheduling.  Waldspurger proves pairwise relative error bound |k_i·t_j − k_j·t_i| ≤ t_i + t_j (= our |c_i·s_j − c_j·s_i| ≤ S0·(s_i+s_j) via Nemkovych), but absolute single-client lag is explicitly O(n_c), not strict.  VTRR's cycle-zero is a CONSTRUCTION property (counters explicitly decremented), not a derived theorem; not directly applicable.  No prior Coq/Lean/Isabelle/F* formalization of stride scheduling found.

Sanity check on the candidate stride invariant: ran a quick OCaml driver checking |k_i·s_j − k_j·s_i| ≤ s_i + s_j on SWRR trajectories at S0 ∈ [3, 30], D ∈ [2, 6], identity+reverse, 100 ticks each — 0 violations.  The invariant IS preserved by SWRR's tick rule.  However, the simple "argmax-c+s ⟹ stride_F sign" derivation does NOT hold in c-coordinates directly (traced via F-04 CE: at n=8, stride_F^c(w=4, j=2) = 5·3 − 6·5 = −15 < 0).  Preservation proof requires the more careful argmax-c+s + Nemkovych + conservation argument; estimated 200–400 LoC.

Critical caveat (honest assessment): the stride invariant gives a NON-STRICT, D-dependent credit bound (|c_d| ≤ (D−2)·s_d + S0; under max_stake_third: ≤ (D+1)·S0/3; for D = 5: ≤ 2·S0, matching the dead Option B chain's bound).  The STRICT |c_d| < S0 of the production credit_bound chain requires structural content beyond stride scheduling — equivalent to F-02.  Periodicity proven via the simple credit_bound + Nemkovych route inherits F-02 transitively (Rocq sketch from agent confirmed: ~80 LoC trivial but not a new angle).  Path 1 (stride-INV port) is an axiom-free Option B replacement, not a closure of F-02.

Three commits ahead of 7612e4b5f0 after this session: d2b38b4658 (screens), plus the audit-doc commit landing this entry + §R-02 + §F-05 + STATUS session entry + STATUS Open follow-ups expanded with the three new directions.  All held per SWRR no-push directive.

Pause-suggestion arguments (per pause-with-arguments rule):
- Context state: ~3h into this session, ~50% of 1M window consumed; transcript contains the full Waldspurger / VTRR literature analysis + screen outputs + Rocq sketch + agent results.  Fresh context next session avoids cache miss + clearer slate for proof-direction choice.
- Task-specific reason fresh eyes help: choosing between disposition options (a)/(b)/(c) for the dead Option B chain in PhiABound.v + picking among the three open research follow-ups (stride-INV port / F-03 closure / F-02 closure) benefits from a clean re-read of the current STATUS / DIVERGENCE_FINDINGS state without today's discovery-narrative bias.
- What is preserved: all commits in local HEAD; full audit-doc state; the Restart hook in MEMORY.md points to this branch + STATUS will read cleanly on resume.
- What is lost: in-flight informal reasoning (e.g., the sketch's specific case-B preservation algebra) is in the conversation only; the §F-05 + §R-02 entries capture the high-level structure but not the proof-engineering detail.  If the next session picks path 1 (stride-INV port), they may want to re-derive the per-step preservation argument from scratch, which is a feature not a bug given the F-04 surprise.

2026-05-23 (cont. 9) — Duration: ~1h — Topic: /formal-check audit of SWRR — Outcome: EXPLORATION (4 drift items recorded; 1 closed in same session via STATUS.md update).

Read-only audit per apparatus SKILL.md §formal-check.  Checks 1, 2, 5, 7 PASS: policy cross-refs resolve (4/4), LaTeX spec artefact-free, CMBT completeness chain item #3 ticked in METHODOLOGY.md, 0 Admitted / 0 admit tactic / all eight main theorems "Closed under the global context" (credit_bound, P1/P2/P3/P4, phi_a_bound, credit_bound_via_phi_a, P1_proportionality_via_phi_a).  Drift items: (1) STATUS.md stale relative to today's commits 3debfd0137 + 4693655cf6 — CLOSED by the STATUS.md update accompanying this entry; (2) sigma_csq_sublevel_set Section Hypothesis (gates phi_a_bound + credit_bound_via_phi_a + P1_proportionality_via_phi_a) has 0 mentions in findings/DIVERGENCE_FINDINGS.md despite check-8 requiring all Section Hypothesis preconditions to be documented there with empirical validation; (3) Direction A retraction (stake_weighted_P1 empirically refuted in commit 4693655cf6) not yet recorded in findings/DIVERGENCE_FINDINGS.md as an out-of-scope cluster finding; (4) report/BENCHMARKS.md shows placeholder "Most recent eq-class count: —" (no bake-off ever run for SWRR; non-blocking).  Items 2-4 left for a later Proto/Formal/SWRR/methodology: cleanup commit.

2026-05-23 (cont. 8) — Duration: ~2h — Topic: SWRR Direction A — A1 per-delegate infrastructure landed, A2 stake_weighted_P1 Hypothesis empirically REFUTED and rolled back — Outcome: PARTIAL (A1 retained axiom-free; A2 dead end).

Two commits ahead of 1afe1ddcf2.  Commit 3debfd0137 (Proto/Formal/SWRR: stake_weighted_wins per-delegate infrastructure) adds six axiom-free helpers in theories/PhiABound.v (+123 LoC): win_count (sugar for count_occ Nat.eq_dec (winners_at order n st) i), win_count_nonneg, lookup_stake_state_at_step (n-tick stake invariance), lookup_credit_state_at_step_clean (per-delegate Nemkovych under clean genesis: c_d(post) = n·s_d − k_d(n)·S0), fold_right_lookup_stake_ext, stake_weighted_wins_via_lookup (W(n) = fold over winners_at via lookup_stake_tick).  All "Closed under the global context".  Existing Hypothesis surface unchanged.

Commit 4693655cf6 (Proto/Formal/SWRR/methodology: stake_weighted_P1 refutation screen) lands experiments/a2_sweep/stake_weighted_p1_screen.ml (+250 LoC).  Adversarial sweep S0 ∈ [3, 30] × D ∈ [2, 6] × all stake multisets × identity/reverse tiebreak × n ∈ [1, 80] = 4166 trajectories / 333280 ticks.  Refutes candidate Hypothesis S0·W(n) ≥ n·Σs² at every precondition surface: 172707 violations under max_stake_third (~52%), 37307 under multiplicity_bound (~22%), 10783 under distinct_stakes (~9.7%).  Minimal counterexample S0=15, s=(1,2,3,4,5), n=4, identity tiebreak: W(4)=14 so S0·W=210 < 220 = n·Σs² (gap 10).  Pattern: identity tiebreak means highest-stake delegate wins first, lowest-stake delegates win last, transient deficit in stake-weighted wins early.  Cannot be patched by precondition tightening.

Structural reading: B(n) := n·Σs² − S0·W(n) is NOT sign-controlled on reachable trajectories; oscillates around 0, bounded in magnitude by √2·S0² (Cauchy–Schwarz on empirical Σc² ≤ 2·S0²).  Any cumulative directional Lyapunov-style claim on B is structurally wrong on SWRR; only a magnitude bound holds.  Direction A as "cumulative directional B ≤ 0" is closed off; future sigma_csq_sublevel_set closure attempts must target the per-tick form directly.

Discipline lesson: Hypothesis was added BEFORE the screen; user caught my proposal to "continue" via further proof work and demanded "patch the preconditions and screen empirically" before any proof attempt.  [[feedback-verify-property-before-proving]] applies — screening must precede Hypothesis landing for any candidate property where the algebraic shape is uncertain.

2026-05-18 (cont. 2) — Duration: ~1h — Topic: SWRR Phase 6 step 1 — refactor to joint induction; at_most_one_A2 axiom replaced by at_most_one_A2_preservation (single-tick form) — Outcome: PARTIAL (1 axiom remaining, now in tighter preservation form; base case n=0 fully proven Qed).

Refactored: (1) `tick_preserves_bracket_inv` signature now takes `at_most_one_A2_at_n` as a hypothesis (instead of using the axiom internally), making bracket-preservation independent of the at_most_one_A2 axiom; (2) introduced `strong_inv n st_clean st := bracket_inv ∧ at_most_one_A2` joint invariant; (3) `strong_inv_clean_genesis` Qed via the new `two_distinct_stakes_le_total` lemma (n=0: A2 forces s ≥ S0, two delegates with sum ≥ 2·S0 contradicts wf sum = S0); (4) `strong_inv_at_state_at_step` Qed by induction on n using `tick_preserves_bracket_inv` + `at_most_one_A2_preservation`; (5) `bracket_inv_at_state_at_step` and the new `at_most_one_A2` are now Qed corollaries (proj1/proj2 of strong_inv).

The old `at_most_one_A2` axiom (over arbitrary states) is REPLACED by `at_most_one_A2_preservation` (single-tick form).  Methodologically cleaner: the gap is now explicitly about a transition, not an arbitrary state.

Print Assumptions credit_bound: still exactly ONE axiom (at_most_one_A2_preservation), but the SHAPE is single-tick preservation rather than arbitrary-state.

2026-05-18 (cont.) — Duration: ~2h — Topic: SWRR Phase 6 step 1 — tick_preserves_bracket_inv Qed (full 8-case enumeration) — Outcome: PARTIAL (1 remaining Admitted: at_most_one_A2; tick_preserves_bracket_inv reduced from blob-Admitted to fully axiom-free Qed using at_most_one_A2 as upstream).

Added helpers (all Qed, axiom-free): fold_left_add_ge_seed, total_stake_nonneg, in_le_total_stake, nodup_map_d_id_inj, sum_credits_pos_exists, fold_pick_winner_seed_ge, fold_pick_winner_elem_ge, pick_winner_max, tick_state_correspondence, winner_credit_plus_stake_ge, winner_credit_plus_stake_pos, c_bracket_left, c_bracket_right.

8-case structure: 5 cases (winner-case-A-sub-a, winner-case-A-sub-b, winner-case-B-sub-b, loser-case-A-sub-a, loser-case-B-sub-a, loser-case-B-sub-b) preserve directly via [r_step] (modular arithmetic).  2 cases (winner-case-B-sub-a, non-winner-case-A2) are violations: winner-case-B-sub-a impossible by sum_credits=0 (winner has c+s>0, case B sub a gives c+s<0); non-winner-case-A2 ruled out by [at_most_one_A2] applied to d_old + the actual winner (which is also in A2 because c+s≥S0 + bracket case-B excludes c+s≥S0).

Tactic-iteration learnings: (1) destruct (Nat.eqb ...) eqn:H doesn't rewrite goal unless term appears in goal — must rewrite using Hcred_eq FIRST then destruct; (2) `set (x := e)` creates let-bindings, NOT Definitions — `unfold x` fails; use `fold x` to refold in goals/hypotheses, or `cbn zeta`; (3) for `if Nat.eqb _ _ then ... else ...`, prefer `apply Nat.eqb_eq in H; rewrite H` instead of `destruct ... eqn:H` if you want auto-simplification; (4) `Z.gtb_ge` doesn't exist — use `Bool.not_true_iff_false; rewrite Z.gtb_lt` for the contrapositive; (5) `NoDup_map_inv` only goes from NoDup-of-map to NoDup-of-list, not the inverse — derive a separate "d_id injective on st with NoDup" lemma (now [nodup_map_d_id_inj]).

`Print Assumptions credit_bound` now shows exactly ONE axiom: at_most_one_A2.

2026-05-18 — Duration: ~3h — Topic: SWRR Phase 6 step 1 — Nemkovych structural relation discharged + credit_bound reformulated + bracket-invariant infrastructure landed — Outcome: PARTIAL (1 remaining Admitted = tick_preserves_bracket_inv, which is the 8-case-enumeration bracket preservation; all 11+ surrounding lemmas axiom-free).

Round 1: ~140 LoC + 10 lemmas around [nemkovych_structural_relation] (c_i(n) = c_entry_i + n·s_i − count_wins(n) · S) — the Phase 6 step 1 unblocker.

Round 2: Discovered existing credit_bound (reformulated as reachability over `credit_bound_inv` entry) STILL FALSE — the (3,3,−3,−3) counterexample is itself a sum-zero `credit_bound_inv` entry whose tick violates the bound.  Strengthened hypothesis to `is_valid_cycle_entry` (inductive: clean_genesis ∨ tick closure).  clean_genesis case Qed.

Round 3: Built bracket-invariant infrastructure (~140 more LoC) — [state_at_step_succ], [is_valid_cycle_entry_unfold] (extracts (st_clean, n) witness), [c_bracket] (c ∈ {r, r-S} with r > 0 in the case-B branch — needed to enforce strict bound when r = 0), [bracket_inv], [bracket_inv_clean_genesis], [r_step] (modular arithmetic of credit transitions including s_l = S0 edge case), [bracket_inv_implies_credit_bound], [bracket_inv_at_state_at_step] (forward induction on n), and [tick_preserves_credit_bound_for_valid] — all Qed.

Single remaining Admitted: [tick_preserves_bracket_inv] — per-delegate 8-case enumeration.  6/8 cases preserve trivially via [r_step]; 1 case excluded by sum_credits=0 (winner case-B with r+s<S has c+s<0, but max c+s ≥ S/n > 0); 1 case ("non-winner case-A with r+s≥S") is the genuine combinatorial obligation, ruled out via [at_most_one_A2] (Admitted helper).

Worked example trace verified at_most_one_A2 holds in practice: for s=(3,2,2,1), S=8 at τ=11, the deterministic algorithm produces c=(1,−2,−2,3) with k=(4,3,3,1) (0 in A2), NOT c=(−7,6,6,−5) with k=(5,2,2,2) (2 in A2 — sum-zero and bracket-inv-consistent but unreachable).  The integer-mod constraint sum r_d ≡ 0 (mod S) + selection rule's deterministic trajectory enforces this.

Tactic-iteration learnings: (1) `pose proof (state_at_step_succ _ _ _ _ Hwf_c)` fails to infer w, st' — supply explicitly; (2) `Z.lt_ge_cases` gives `m <= n` form, not `n >= m` — use lia bridge or restate goal; (3) `Z.mod_small s_l S0` requires s_l < S0 strictly — case-split on s_l = S0 vs s_l < S0 with `Z.eq_dec`; (4) `Zmod_unique` for the wraparound case: `apply Zmod_unique with (q := 1); lia` reduces to the q·b + r decomposition cleanly.  Print Assumptions credit_bound: 1 axiom (tick_preserves_bracket_inv).
2026-05-14 — Duration: ~1h — Topic: SWRR Phase 6 step 1 — P3 infrastructure (state_at_step + winners_at + selected/tick correspondence + sum_credits preservation) — Outcome: GREEN.  ~190 LoC of axiom-free infrastructure landed across 13 new lemmas/definitions.  Discovery during analysis: P3 in its current Rocq form (entry-state credit_bound_inv only) cannot be proved without `credit_bound` (Admitted Lemma 3.1) applied at the intermediate state — empirical counterexample at n=3, S=9, s=(2,3,4) shows entry-bounded states with consecutive sub-S/3 wins exist but are unreachable.  Even WITH credit_bound at the intermediate state, continuous derivation gives only s_i > S/(2n) (not the LaTeX-claimed S/3) — the integer s_i ≥ S/3 bound needs a tighter pair-wise argument likely matching Nemkovych's structural relation `c_i = c_entry + t·s_i − k_i·S`.  This was a downward revision of the checkpoint's 1-2h estimate.  Infrastructure landed regardless because it's needed by the eventual P3 proof and is independent of credit_bound.  Tactic-iteration learnings: (1) `cbn` unfolds Definitions (`total_stake`, `wf_state`) which breaks subsequent `rewrite IH` — use `cbn [state_at_step]` to scope the unfold; (2) `0 + f d` auto-reduces in fold-with-add contexts, so a subsequent `rewrite (IH (0 + f d))` fails to match — use `rewrite (IH (f d))`; (3) `Nat.eqb_eq` is an iff: use `rewrite Nat.eqb_eq; exact H` not `apply Nat.eqb_eq; exact H` (latter picks the wrong direction); (4) for `fold_left over (map f l)`-style proofs without a stdlib `fold_left_map`, cons-form helpers (`sum_credits_cons`, `total_stake_cons`) + `map_deduct_no_winner` give a much cleaner proof than inlined fold-level reasoning.
2026-05-14 — Duration: ~0.5h — Topic: SWRR Phase 6 step 1 partial — discharge stdlib counting axiom `fold_count_eq_length` — Outcome: GREEN.  3 auxiliary lemmas added (fold_count_seed_const, fold_count_skip_x, fold_count_cons_split) totalling ~80 LoC; main lemma proved by induction on sel + in_split + NoDup_remove + IH-on-same-ids.  Two iteration learnings: (1) `rewrite count_occ_cons_neq` failed because `cbn` over-reduces count_occ inside the lambda — switched to `destruct (Nat.eq_dec x y)` directly; (2) `rewrite !fold_left_app` + `rewrite fold_count_skip_x` failed to match the resulting subterm — restructured fold_count_cons_split as induction on l1 (avoids fold_left_app entirely; cbn [app fold_left] exposes the per-element step cleanly).  `Print Assumptions P4_conservation` now reports "Closed under the global context".  Phase 6 step 1 remaining: credit_bound (reachability form), P3_dispersion, P1_proportionality.
2026-05-14 — Duration: ~0.5h — Topic: SWRR Phase 6 step 1 — credit_bound spec correction — Outcome: PARTIAL.  Discovered single-tick form of Lemma 3.1 is FALSE: integer counterexample at n=4, s=(1,1,1,1), S=4, st=(3,3,-3,-3) — wf + sum-zero + all c_i ∈ (-4,4)∩Z, but tick produces a state with c'₂=4 ∉ (-4,4).  That state is unreachable from any valid cycle entry (per the win-count linear-algebra constraint c_i = t·s_i - k_i·S; reachability requires t ≡ 3 mod 4 AND t ≡ 1 mod 4 simultaneously).  Reformulated: added Inductive reachable_in_cycle predicate; restated credit_bound as "reachable_in_cycle st_entry st → credit_bound_inv st".  This is the honest formal version of the LaTeX claim.  Proof remains Admitted with detailed comment — needs Nemkovych-style argument with win-count structural invariant; credit_bound and P1 are mutually entangled (each reduces to the other).
2026-05-14 — Duration: ~1h — Topic: SWRR Phase 6 step 1 partial — P2_determinism (Qed, axiom-free) + P4_conservation (Qed, depends on one stdlib counting axiom fold_count_eq_length); pick_winner refactored from (find_max + filter + pick_min) chain into a one-shot fold for cleaner proofs — Outcome: PARTIAL (3 of 5 Admitteds remain: credit_bound, P1, P3, plus the stdlib counting lemma). 13 auxiliary lemmas landed (credit_increment_*, tick_preserves_*, pick_winner_*_in_*, precompute_aux_*, length_selected_of, etc.)
2026-05-14 — Duration: ~1.5h — Topic: SWRR /formal-init Phase 5 (Rocq scaffold + extraction + test_helpers + test skeleton) — Outcome: COMPLETE (SwrrSpec.v compiles; SwrrModelZ.{ml,mli} auto-extracted; SwrrModel.ml facade + coverage_probe.ml + swrr_machine.ml + test_swrr_proto_conformance.ml typecheck via ocamlc; 4 Theorems + 1 Lemma ship Admitted for Phase 6; 5 root docs + 5 policy + findings/report/history stubs + .gitignore + Makefile + _CoqProject in place)
2026-05-14 — Duration: ~2h — Topic: SWRR /formal-init Phase 3–4 (LaTeX elicitation + PDF alignment) — Outcome: COMPLETE (SWRRSpec.tex v0.1 LOCKED at 5 pages / 323 LaTeX lines; 9 redlines applied across 7 render cycles)
2026-05-14 — Duration: ~2.5h — Topic: SWRR /formal-init Phase 0–2 (apparatus self-validation) — Outcome: PARTIAL (scope read + input intake + Q&A complete; Phase 3 next)
```
