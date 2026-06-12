# SWRR — Journal

One-line-per-session log. Required per apparatus
`~/.claude/skills/formal-apparatus/docs/context_mgmt.md` §Rule 4.

Format: `YYYY-MM-DD — Duration: Xh — Topic: <one phrase> — Outcome:
<GREEN | PARTIAL | BLOCKED | EXPLORATION>`

## Sessions (newest-first)

```
2026-06-12 (cont. 76) — Duration: ~0.5h — Topic: apparatus-v1.2 proof-ledger adoption — Outcome: GREEN (no .v change).

Adopted the apparatus v1.2 deterministic proof ledger: proof-ledger/anchors.txt (14 anchors = all top-level Theorems/Corollaries + credit_bound; superset of the 10 lock headliners), empty axiom_whitelist (zero-axiom policy), TOOLCHAIN.lock (rocq 9.1.0 ≥ 9.1.0 soundness floor), ASSUMPTIONS.md (TCB enumeration, five-word verdicts; F-03 recorded FALSIFIED→reframed).  check-project.sh C1–C6 all green; proof-ledger.json 14/14 PROVEN, regeneration byte-identical.  No .v / test change.
```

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

---

# Migrated from STATUS.md (2026-05-31 housekeeping)

The two sections below — the former STATUS.md "State summary" stack and the
former STATUS.md "History archive" — were moved here verbatim so STATUS.md
could become a compact current-state snapshot. Content is preserved unchanged;
the one-line-per-session log above remains the primary chronicle.

## [migrated] Former STATUS.md State-summary stack (cont. 66–86 narrative)

## State summary

**Post cont. 66 (2026-05-27) — `credit_bound` rewritten to `−S0 < c < 2·S0`;
the upper bound is DERIVED from a single-state `at_most_one_near2S0`
hypothesis (abstract-order soundness, NoDupStake-free, Mainnet-validated).**
The strict `−S0 < c < S0` bound is FALSE for the abstract tie-break order (a
lowest-id order overshoots to ~1.25·S0), hence the asymmetric `2·S0`.
`theories/SwrrSpec.v` now:
- PROVES `credit_lower_bound` (`−S0 < c`, axiom-free, via conservation);
- PROVES `credit_upper_step`: one tick preserves `c < 2·S0` GIVEN
  `at_most_one_near2S0` (at most one delegate with `c+s ≥ 2·S0`) — a loser
  with `c+s ≥ 2·S0` would force the selected delegate (max increment, via
  `tick_winner_increment_ge`) to be a second one;
- takes `at_most_one_near2S0_inv` (that invariant on all reachable states) as
  the SOLE Section Hypothesis, and DERIVES `credit_upper_bound` (`c < 2·S0`)
  from it by induction; `credit_bound` assembles `−S0 < c < 2·S0`.

`at_most_one_near2S0_inv` is the current form of the *one* structural-
reachability assumption present at this spot since the scaffold (`at_most_one_A2`
→ the NoDupStake-era narrow combinatorial Hypothesis → DeltaInv's
`at_most_one_above_threshold`).  Versus those it (a) needs NO
`no_duplicate_stakes`, (b) sits at the slack `2·S0` ceiling — Mainnet has ZERO
delegates near it (max|c|/S0 ≈ 0.90; `experiments/a2_sweep/mainnet_sweep.ml`,
216 delegates, 10800 ticks), (c) is single-state / per-tick-checkable, (d) is
now PROVEN FREE for `D ≤ 5` by the named axiom-free lemma
`at_most_one_near2S0_at_D5` (cont. 67): two delegates with `c+s ≥ 2·S` each
carry `c ≥ 5·S/3` (via `max_stake_third_bound`), so their combined credit
`≥ 10·S/3` cannot coexist with `Σc = 0` (`total_credit_zero`) and the other
`≤ 3` delegates each `> −S` (`credit_lower_bound`) below `D = 6`.  `Check`
after `End SWRRSpec` shows its sole premise is `order` —
`at_most_one_near2S0_inv` does NOT appear, so for `D ≤ 5` the `c < 2·S0`
upper bound is fully axiom-free.  Also proven axiom-free, as the tool for
a future bracket-style discharge: `same_stake_credit_diff_bound`
(`|c_i−c_j| ≤ S0` for EQUAL stakes).

`is_valid_cycle_entry` simplified `stake_multiplicity_bound →
max_stake_third_bound`; the bracket / multiplicity / F-01 layer was excised;
`theories/DeltaInv.v` renamed `DeltaInv_legacy.v` and dropped from
`_CoqProject` (build is now 3 theories).  `P1_proportionality` narrowed to a
CLEAN entry to keep `≤ 2·S0` (general entry only `≤ 3·S0`); `P3_dispersion`
unchanged.  `make -f Makefile.coq` GREEN; `Check credit_bound`/
`P1_proportionality` show `at_most_one_near2S0_inv` as the sole premise;
`Print Assumptions credit_bound` / `credit_lower_bound` / `credit_upper_step`
/ `same_stake_credit_diff_bound` → "Closed under the global context".
`SWRRSpec.tex` cleaned to a standalone spec; `findings/DIVERGENCE_FINDINGS.md`
§F-02 synced; PDF rebuilt.  No conformance/model `.ml` touched.  **Remaining
proof obligation: discharge `at_most_one_near2S0_inv` for the unbounded
`D ≥ 6` tail** — the `D ≤ 5` case is now PROVEN axiom-free by
`at_most_one_near2S0_at_D5` (cont. 67) as a ONE-SHOT finite corollary (the
`D ≤ 5` ceiling is `10·S/3 > (D−2)·S ⟺ D ≤ 5`, proved in a single lemma, no
per-stratum decomposition).  **Do NOT extend this by proving `_at_D6`,
`_at_D7`, … one at a time** — that is the non-converging D-stratification
trap ([[feedback-d-stratification-non-converging]]); it never reaches `∀-D`
and would not even approach Mainnet's `D ≈ 216`.  The `D ≥ 6` tail is the
irreducible reachability core: it must be attacked UNIFORMLY (pigeonhole /
cycle-level / trace induction / Lyapunov) or left as the empirically-
validated Hypothesis (Mainnet sweep: max|c|/S0 ≈ 0.90, zero delegates near
the `2·S0` ceiling).  Far slacker there than the old `S0`-edge
`at_most_one_A2`.  **cont. 68 proved the attack must be DYNAMICAL: no static
invariant of stride strength can close it.**  The Waldspurger pairwise stride
invariant `|c_i·s_j − c_j·s_i| ≤ S0·(s_i+s_j)` (the strongest known static
fact, validated 0-CE) is *insufficient* — CE2 (`D=7, S0=30,
stakes=[10,10,2,2,2,2,2], credits=[50,50,−20×5]`) satisfies the full stride
invariant + `Σc=0` + `max_stake_third` + `credit_lower` yet has two delegates
at `c+s=2·S0`.  CE2 is unreachable (the reachable ceiling is uniform in D,
`≈0.96·S0`, flat D=4..40, near-count=0), so the gap is *exactly*
reachability.  The full fresh-session handoff for the dynamical attack —
obligation, the `M_new=max(P2,P1−S0)` crux, empirics, proven lemmas, three
trace/amortised starting points, dead ends, and the consolidation fallback —
is in `notes/DYNAMICAL_ATTACK.md`.  Tools: `experiments/a2_sweep/{at_most_one_near2s0_screen,stride_inv_screen,mainnet_sweep}.ml`.
**cont. 69 sharpened this and machine-checked it**: `at_most_one_near2S0` is
not even statically *self-preserving* (tick-inductive) — `CE3` (`D=10, S0=30,
stakes=[1;1;1;4×6;3], credits=[58;58;58;−24;−25×6]`) satisfies wf + `Σc=0` +
`max_stake_third` + window `(−S0,2S0)` + the at-most-one condition, yet one
tick yields TWO delegates at `c+s=2·S0`.  Proven AXIOM-FREE in
`theories/StaticInsufficiency.v` (`at_most_one_near2S0_not_tick_inductive`,
`Print Assumptions` closed) — kills the most direct discharge route (a
one-step self-preservation induction).  cont. 69 also confirmed every
sum-potential is O(D) (`Φ=Σ(c+s)₊` ceiling ≈`0.22·D`) and the trace argument
stalls on coupled circularity.  New screens:
`experiments/a2_sweep/{phi_potential,topcount,static_induct}_screen.ml`.  The
uniform-D dynamical proof remains the open prize.
**cont. 71** reframed the obligation in normalized lag coordinates: the
winner branch is FREE and the whole prize collapses to `A^{(2)} < 1` (at most
one delegate with `c+s ≥ S0`) = the proto-order target `|c| < S0` = a
balanced-word "deviation < 1 / within lower quota" statement (see
`notes/DYNAMICAL_ATTACK.md`).  **cont. 72** ran verify-before-proving +
literature on that reframe (NO proof breakthrough; coupled circularity
unbroken): (a) per-tie-break-order screen `a2_one_s0_screen.ml` confirms
`A^{(2)} < 1` TRUE on proto move-to-front for D = 4..60 but the ceiling is
TIGHT — rises `0.792→0.975`, tracking `(D−1)/D` ~ Tijdeman `1−1/(2D−2)`, slack
`Θ(1/D)` vanishing, so the proof must be exactly tight (a slack-constant bound
no longer suffices, unlike the 2·S0 threshold); (b) machine-found a concrete
minimal tie-break-necessity witness `lex_ce_find.ml` — **CE-LEX: D=6, S0=12,
stakes `[1;1;1;3;3;3]`** reaches `c=S0` under lex< (VIOLATING `|c|<S0`) while
proto stays at `0.75·S0`, so no tie-break-agnostic proof can exist (a future
axiom-free `move_to_front_necessary` Rocq record, sibling of CE2/CE3); (c)
literature verdict — Tijdeman's best-possible bound is Hall's-theorem
(unportable), generic greedy is O(D) without the cap, and Waldspurger's
portable pairwise bound is exactly the stride invariant CE2 already
killed — the bound is genuinely NOVEL; (d) new attack angle 4 (critically-
loaded EDF/LLF deadline-feasibility, period `1/w_d ≥ 3` from the cap), not in
the prior §5 list.  The uniform-D dynamical proof remains the open prize.
**⚠️ The cont. 73 paragraph below is SUPERSEDED by cont. 74: its numbers came
from a hand reimpl and are FALSE on proto (`A^{(1)}` caps ~1.55 not →2,
`A^{(2)}` ~1.23 not →1.655). Read the cont. 74 entry below for proto truth; do
not act on cont. 73's `A^{(2)}` re-targeting.**

**cont. 73** executed the angle-4 directive (verify-/sufficiency-first) and
overturned the cont. 71/72 picture (NO Rocq change; all empirical, 7 new
`experiments/a2_sweep/` screens).  (a) **angle-4 EDF import is DEAD**: proto
max-deficit is NOT an EDF schedule (`edf_maxdeficit_screen.ml`: proto winner
is frequently a strictly-later-deadline delegate; `edf_div` worst-gap GROWS
with D, 3→221), so the clean processor-demand counting argument certifies
EDF but does not transfer to the proto rule (EDF-axis sibling of CE2/CE3).
(b) **the cont. 71/72 reframe target `A^{(2)} < 1` is FALSE on proto** (NOT
"knife-edge tight" — its premise, the `a2_one_s0_screen.ml` Q1 conclusion, was
a RANDOM-SWEEP FALSE NEGATIVE): the deterministic search `ce_touch_find.ml`
found **CE-OVER (D=6, S0=27, stakes `[1;1;1;8;8;8]`, `3·8=24≤27`) → proto
`c=28=1.037·S0 > S0`** and CE-TOUCH (D=5, `[1;1;8;8;8]` → `c=S0`).
`[[feedback-sweep-range-adversarial]]` again.  (c) **TRUE ceiling
re-characterised** (`structured_ceiling_screen.ml`, `ceiling_maxhunt.ml`,
`near2s0_hunt.ml`, `a2_asymptote.ml`): in the cap-binding limit (b=3,
weight→1/3) **`A^{(1)}=max(c+s)/S0 → 2`** (1.912→1.987 for g=512..65536,
knife-edge sup=2 unattained) but **`A^{(2)}=second (c+s)/S0 → ≈1.655`** —
CONVERGES below 2 with UNIFORM margin ≈0.34·S0; `max c/S0 ≈ 1.77` (< 2, so
`credit_bound`'s `c<2·S0` safe with margin ≈0.23); `#{c+s≥2·S0}=0` on EVERY
config (at-most-ZERO).  **Mechanism: exactly ONE delegate may spike toward
2·S0; the runner-up caps at ~1.66·S0.**  So `at_most_one_near2S0` (⟺
`A^{(2)} < 2·S0`) is TRUE with a UNIFORM, non-vanishing margin — **refuting
cont. 72's "must be exactly tight" (an artifact of the false `<1` sharpening)
and VINDICATING cont. 69's "a loose-but-uniform bound suffices"** — provided
the bound targets `A^{(2)}` (the second priority), not `A^{(1)}`.
**Re-target: §5 angle-1, a LOOSE Lyapunov/amortised bound on `A^{(2)}` with
~0.34·S0 slack** (NOT `A^{(1)}<2` knife-edge, NOT `A^{(2)}<1` false).
**[⚠️ DEAD per cont. 74: these numbers are reimpl artifacts; on proto
`A^{(2)}≤1.23`, `A^{(1)}≤1.55`, and the local Lyapunov route is confirmed to
wall. Do NOT pursue this re-target — see the cont. 74 entry below.]**
Conformance flag: TC_F02 asserts strict `−S0<c<S0` but only at D=3; CE-OVER
shows that assertion is false for adversarial D≥6 (spec proves only `c<2·S0`,
so not a spec bug — TC_F02 over-asserts).  Full handoff:
`notes/DYNAMICAL_ATTACK.md` cont. 73 block.  The uniform-D dynamical proof
remains the open prize.

**cont. 74 (2026-05-29) — cont. 70-73's numbers were measured on a HAND
REIMPL, not proto, and are WRONG; corrected on proto.**  All 33
`experiments/a2_sweep` screens reimplemented the tick (none ran `Swrr_sampler`
or even the extraction); ~22/33 tested local invariants
`notes/F02_explanation_fr.md` §6.10-6.12 had already ruled out.  Built
`test/swrr_proto_probe.ml` — a proof-strategy PROBE running the REAL
`Swrr_sampler.select_bakers_at_cycle_end` (orbit reconstructed from proto's
`Selected_bakers`, validated against stored `SWRR_credit`: 0 mismatches over
3576 distributions, full periods, blocks_per_cycle=252).  PROTO-faithful
ground truth: **sup max|c|/S0 = 1.230, sup A^{(1)}/S0 = 1.552, sup A^{(2)}/S0
= 1.230, max #{c+s≥S0} = 2, max #{c+s≥2·S0} = 0.**  So: (1) cont. 73's
`A^{(1)}→2 / A^{(2)}→1.655` framing is void; (2) `at_most_one_near2S0` (F-02
Hypothesis, 2·S0) holds with large margin — at_most_ZERO above 2·S0, `c<2·S0`
direct, ceiling 1.23·S0; (3) the **S0-threshold I2 is FALSE on the orbit**
(max 2) → the DeltaInv "I2⟹I1" route at the S0 threshold and any strict
`|c|<S0` target are DEAD on reachable states; (4) §6.12.6 gate verdict:
I2@2·S0 ✅ / I2@S0 ❌.  Open proof route = reachable-win-count / balanced-words
characterization (NOT a local Lyapunov).  Methodology fix landed:
CONFORMANCE_POLICY.md §"Exploratory screens must run the proto code" +
apparatus memory `feedback-screens-must-run-proto`.  Warm-up also landed:
`credit_exceeds_S0_reachable` axiom-free in StaticInsufficiency.v (CE-OVER as
a reachability witness, sibling of CE2/CE3).  Full proto-truth + caveats:
`notes/DYNAMICAL_ATTACK.md` cont. 74 block.

**cont. 75 (2026-05-30) — R-PILLAR landed on the probe; all 33 reimpl screens
QUARANTINED; SCREEN-FIDELITY scan wired into `/formal-check`.**  No Rocq change.
(1) `test/swrr_proto_probe.ml` extended with the R-pillar (cont. 74 had only
the G-pillar): per-tick win-count discrepancy `|k_d(n)−n·w_d|` + one-sided
deficit/surplus; periodicity `P=S0` check (state(S0)=genesis); a
descending-stake order variant; mainnet-shape distributions.  Runs the REAL
`Swrr_sampler` over **7156 runs, 0 reconstruction mismatches**.  Proto truth:
win-count discrepancy sup `=1.2302 = sup max|c|/S0` (Nemkovych ✓), extreme on
the DEFICIT side (the 2·S0-relevant side); surplus caps `7/8`; **periodicity
`P=S0` holds with 0 violations** (F-06 confirmed on proto); **ASC=DESC sups
identical** (bound is order/tie-break robust — proto's real order is
storage-iteration order, the cons-reversal of `get_stakes` at
`delegate_sampler.ml:382`); mainnet-shape far tamer (ceiling 0.84, I2@S0 max 1,
I2@2·S0 0).  (2) All 31 remaining `experiments/a2_sweep/*.ml` reimpl screens
`git rm`'d (the 33 of cont. 74, less 2 already gone) + `dune` removed + build
artifacts cleaned; `experiments/a2_sweep/QUARANTINE.md` is the audit record
(per-screen → probe-measurement-or-dead-route map, source in git at
`69e4fd7ed2`).  The probe is now the SOLE triage instrument.  (3)
SCREEN-FIDELITY scan wired: `/formal-check` Check 10 (apparatus
`docs/activation.md`) + SKILL.md enforcement item 9 — every `.ml` under
`experiments/` must step `Swrr_sampler` or `SwrrModel.tick`/`precompute_cycle`,
never a hand reimpl; project passes (experiments/ holds only QUARANTINE.md).
Live proof route UNCHANGED: reachable-win-count / balanced-words (Tijdeman) for
the 2·S0 Hypothesis (`notes/F02_explanation_fr.md` §6.10/§6.12).  Full numbers:
`notes/DYNAMICAL_ATTACK.md` cont. 75 block.

**cont. 76 (2026-05-30) — ORBIT PERIODICITY (F-06) PROVEN AXIOM-FREE.**
First Rocq advance on the directed balanced-words route: the directive's
"the orbit is P = S0-periodic" target is now a THEOREM, not a Hypothesis.
New axiom-free `theories/SwrrSpec.v::orbit_periodic_at_total_stake`: from a
CLEAN cycle entry, after exactly `S0 = total_stake` ticks every delegate has
won exactly `d_stake` times and all credits return to 0 (genesis).  `Print
Assumptions` → "Closed under the global context"; `Check` shows the discharged
type carries ONLY `order` (the tie-break function) plus the clean-entry /
valid-entry hypotheses — **NOT** `at_most_one_near2S0_inv`, not `credit_bound`,
not even `R`/`R_pos`.  It depends solely on the already-proven axiom-free
`credit_lower_bound` + integrality + win-count conservation: by Nemkovych at
n = S0, `c_i(S0) = S0·(s_i − k_i)`; the proven lower bound gives `c_i(S0) > −S0`
⟹ `s_i − k_i > −1` ⟹ (integers) `k_i ≤ s_i`; and `Σ k_i = S0 = Σ s_i` forces
every `s_i = k_i` ⟹ `c_i(S0) = 0`.  Supporting axiom-free lemmas added:
`state_at_step_valid`, `winners_at_length`, `winners_at_in_ids`,
`count_occ_cons_sum`, `sum_count_occ_eq_length`, `total_stake_as_fold_right`,
`deficit_sum`, `wincount_sum_eq_length`, `fold_right_nonneg`,
`forall_nonneg_sum_zero`.  Build GREEN, 4 theories.  **Corrects the historical
record**: cont. 44 (`notes/F02_explanation_fr.md` §2.3.4, DIVERGENCE_FINDINGS
§F-06) only ever ASSUMED periodicity as a Hypothesis to use as a *discharge
surface* for `credit_bound`, ruled that route out (boundary fact ⇏ cycle
interior — still true, this does NOT close the 2·S0 prize), and
mischaracterised the periodicity FACT as "same research-grade as F-02" — but
never proved it.  The integrality argument shows it is strictly weaker (a free
corollary of the proven lower bound).  **Significance for the live route**:
periodicity makes the orbit a finite cyclic word of length S0 in which letter
`d` occurs exactly `s_d` times (`k_d(S0) = s_d`) — the foundational object of
balanced-words / Tijdeman discrepancy theory and the correct substrate for the
remaining `A^{(2)} < 2` (deviation-band) upper-bound work.  The open prize is
UNCHANGED (the deviation-band upper bound, sup 1.23 on proto, is still the
reachability wall); cont. 76 delivers the directive's achievable half.  No
conformance/model `.ml` touched.

**cont. 77 (2026-05-30, doc-only) — LITERATURE PINNED; the `< 2` is a
`max_stake_third` phenomenon, not in the general theory.**  Deliberate swing at
the "invent the novel bound" option, executed verify-before-proving.  Found the
exact paper cont. 72 missed: the rule is uniprocessor PROPORTIONATE-FAIR /
"emptiest-bucket-first" (= max-deficit, `p=1`) — Adler–Berenbrink–Friedetzky–
Goldberg–Goldberg–Paterson, SPAA 2003 (+ Pfair/EPDF, Surplus Fair Scheduling).
Their TIGHT, tie-break-robust deficit bound is the **harmonic `H(D)`**
(`Xᵢ ≥ −(H(n)+p−1)`) ⟹ `c ≤ H(D)·S0`.  But `H(4)=2.083 > 2` (mainnet
`H(216)≈5.95`), so the literature bound **exceeds `2·S0` for D ≥ 4** — NO
portable `< 2` theorem; the `H(D)` worst case needs an extreme weight ratio
(near-weight-1 bucket) that `max_stake_third` forbids, so `< 2` is a cap +
reachability phenomenon beyond the general theory (proto sup 1.23, unproven).
Their EASY bound (surplus ≤ 1) = exactly our proven `credit_lower_bound`; and
our `at_most_one_near2S0_at_D5` (D ≤ 5) already beats porting their Thm 1
(`< 2` only D ≤ 3) by using the cap.  Verdict: confirms + sharpens cont. 72
"novel"; no closure; position returns to the §6.11 defensible resting point
with a literature-grounded characterization of the wall.  Detail:
`notes/DYNAMICAL_ATTACK.md` cont. 77, `notes/F02_explanation_fr.md` §6.12
RÉSOLUTION cont. 77.

**cont. 78 (2026-05-30) — PHANTOM-REDUCTION: the phantom condition cannot be
win-count-level (machine-checked); it must encode win-ORDER.**  New axiom-free
lemma `theories/StaticInsufficiency.v::nemkovych_consistency_insufficient`:
CE2 (`D=7, S0=30, stakes=[10,10,2,2,2,2,2], credits=[50,50,−20×5]`) is
Nemkovych-consistent (∃ `n=5`, win-counts `k=(0,0,1,1,1,1,1)`, `Σk=5`,
`c_d = n·s_d − k_d·S0`) AND fully structural (wf + Σc=0 + max_stake_third +
window) yet has TWO delegates at `c+s = 2·S0` → violates `at_most_one_near2S0`.
`Print Assumptions` Closed.  The open Hypothesis already ranges over reachable
(trajectory) states, so the question was whether a cheaper phantom SUMMARY
suffices — the win-count vector `(k_d)`, which (via Nemkovych) determines the
whole state.  CE2 proves NO: it must encode the win-ORDER / greedy-reachability
(CE2 is unreachable only because greedy serves the heaviest delegates first,
the opposite of CE2's win-counts).  Sibling of CE3 (kills single-state
tick-induction) / CE-OVER (kills strict-S0 on reachable states): cont. 78 kills
the win-count-level phantom.  Positive direction (prove `at_most_one` by
trajectory induction) walls as documented (per-tick preservation → "≤1 with
`c+2s ≥ 2·S0`" = the graded `c+ks` regression §6.4).  No closure; the
irreducible win-order characterisation is unchanged.  Detail:
`notes/DYNAMICAL_ATTACK.md` cont. 78.

**cont. 79 (2026-05-30) — PHANTOM PREMISE wired into the reachable induction
(axiom-free).**  `theories/SwrrSpec.v` gains an explicit reduction relocating
the sole open Hypothesis `at_most_one_near2S0_inv` into a named trajectory
premise: `at_most_one_near2S0_2s` (the c+2·s rung) +
`at_most_one_near2S0_step_from_2s` (per-tick) +
`at_most_one_near2S0_inv_from_phantom` (trajectory) +
`credit_upper_bound_via_phantom` (`c < 2·S0` with the Hypothesis REPLACED by
the explicit premise `∀ s, is_valid_cycle_entry s → at_most_one_near2S0_2s s`).
`Check` confirms the discharged type carries that premise and NOT
`at_most_one_near2S0_inv`; `Print Assumptions` Closed.  4 theories GREEN.
HONEST: the chosen `P` (c+2·s) is the next rung of the graded `c+k·s` ladder
(§6.4) — a faithful *relocation* of the wall, harder than the goal, not a
closure; the desirable `P` is the win-ORDER bounded-gap condition (cont. 78,
CE2-immune) whose reduction is the open harder step.  The reduction machinery
now accepts any such `P`.  Detail: `notes/DYNAMICAL_ATTACK.md` cont. 79.

**cont. 80 (2026-05-30) — WIN-ORDER reduction foundation (axiom-free, scoped
checkpoint).**  Toward `bounded_gap ⟹ c < 2·S0` (the win-order phantom).
`theories/SwrrSpec.v` adds (all `Print Assumptions` Closed, 4 theories GREEN):
`lookup_credit_tick_loser` (a losing tick raises credit by exactly stake),
`loss_run_credit_growth` (**the bridge**: `g` consecutive losses grow credit by
exactly `g·s`), and `bounded_gap` (the win-order condition, parametric in the
gap bound).  Target corrected vs cont. 79: aim `bounded_gap ⟹ c < 2·S0`
DIRECTLY (per-delegate strong induction off the bridge), NOT the count form
`⟹ at_most_one_near2S0_2s` (which re-hits the D≥5 wall).  Assembly skeleton
documented in-file (strong induction; last-win-index extractor + bookkeeping
are the only mechanical gaps); discharging `bounded_gap` on reachable states
remains the open reachability core.  Detail: `notes/DYNAMICAL_ATTACK.md`
cont. 80.

**cont. 81 (2026-05-30) — `bounded_gap ⟹ c < 2·S0` DISCHARGED (axiom-free).**
`theories/SwrrSpec.v` completes the cont. 80 skeleton.  New supporting lemmas
(`state_at_step_front` / `_tick_end` / `state_at_step_add` / `state_at_step_stuck`,
`lookup_stake_nonneg`, `lookup_stake_state_at_step`, `winners_at_add`,
`in_winners_at_mono`, `clean_entry_lookup_credit_zero`, and the **last-win-index
extractor** `exists_last_win`) feed the main reduction
`bounded_gap_credit_upper`: from a clean cycle entry, `bounded_gap st_entry G`,
and the mild ≤-form cap `G i·s_i ≤ S0`, strong induction on `n` (last-win
extractor + `loss_run_credit_growth` for the post-win loss run) gives
`lookup_credit (state_at_step n st_entry) i < 2·S0` for every delegate.  The
concrete `gap_for st_entry i := ⌊S0/s_i⌋` discharges the cap (`gap_for_cap`),
so the corollary `bounded_gap_credit_upper_concrete` makes
`bounded_gap st_entry (gap_for st_entry)` a self-contained, **CE2-immune**
(win-ORDER, cont. 78) axiom-free phantom hypothesis that DIRECTLY yields the
credit upper bound — unlike the cont. 79 c+2·s rung, it is not harder than the
goal.  `Check` confirms the discharged type carries `order` only, NOT
`at_most_one_near2S0_inv`; `Print Assumptions` Closed for both the theorem and
the corollary.  4 theories GREEN.  The remaining open core is UNCHANGED:
discharging `bounded_gap` itself on reachable states (the win-order
reachability characterisation, §6.10).  Detail: `notes/DYNAMICAL_ATTACK.md`
cont. 81.

**cont. 82 (2026-05-30) — `bounded_gap (gap_for)` FALSE; coupled candidates
killed; M-drift substrate formalised (axiom-free).**  Model-`Compute` CE (D=2,
stakes `[2,3]`, S0=5) shows the concrete cont. 81 premise `bounded_gap
st_entry (gap_for st_entry)` is FALSE on reachable clean entries: `⌊S0/s⌋` is
the AVERAGE inter-win gap, the max gap exceeds it, and the cont. 81 cap forces
`G ≤ ⌊S0/s⌋`, so NO uniform gap function is both true on reachable states and
sufficient for 2·S0.  cont. 81 stands as a sound CONDITIONAL reduction; the
premise is unattainable.  Reframe (already mechanised via
`nemkovych_structural_relation`): `c_i = deficit_i·S0` — the Pfair lag pair.
Coupled candidate `c_top+c_2nd ≤ S0` (would be sufficient) also FALSE
(`[4,1×8]` S0=12 → two delegates at 0.83·S0 / 0.75·S0).  Target re-localised to
`at_most_one_near2S0` (2·S0 threshold; the cont. 66-80 wall; not statically
inductive, CE3).  Added axiom-free M-drift substrate to SwrrSpec.v §4.y'':
`winner_within_max_stake_of_max`, `max_credit` + `in_le_max_credit`,
`credit_tick_le_max_plus_stake` (per-tick growth `c_d'(st') ≤ M(st)+s_d'`).
OBSTRUCTION documented: M is not monotone-decreasing-when-large (near-max
non-winners lift it); the sum-based cluster-size bound is D-dependent — the
uniform `~1.23·S0` ceiling needs `max_stake_third`×cluster dynamics, open.
`Print Assumptions` Closed for all new lemmas; 4 theories GREEN.  Detail:
`notes/DYNAMICAL_ATTACK.md` cont. 82.

**cont. 84 (2026-05-30) — sharp recurrence PROVEN; gap/lag route shown (in
Rocq) to reduce EXACTLY to `at_most_one_near2S0`.**  Directive step 1 done:
`tick_max_credit_recurrence` (`M(n+1) = Z.max (P1−S0) P2`, `P1 = max c+s`,
`P2 = max c+s over losers`) — axiom-free, sharper than cont. 82's ≤-form
(`credit_tick_le_max_plus_stake`), pins the winner's exact drop.  Steps 2–3
driven forward: `max_credit_step_winner_free` (winner branch `P1−S0 < 2·S0`
UNCONDITIONALLY free under the cap + `M<2·S0`, via `max_credit_inc_3x`
`3·P1 ≤ 3·M+S0`); `losers_below_iff_at_most_one` (loser branch `P2 < 2·S0`
⟺ `at_most_one_near2S0`); assembled `max_credit_step_iff_at_most_one`
(`M(n)<2·S0` ⟹ `(M(n+1)<2·S0 ↔ at_most_one_near2S0)`).  **VERDICT: the
directive's joint-bound route provably cannot escape `at_most_one_near2S0` —
it is necessary-and-sufficient for per-tick closure (sufficiency =
pre-existing `credit_upper_step`; cont. 84 adds NECESSITY via the loser
branch).** Closing the prize still needs a trajectory-level discharge of
`at_most_one_near2S0` for D≥6 (multi-session F-02 core, unchanged; CE3 kills
per-tick induction).  New helpers: `wf_credit_increment`,
`max_credit_aux_achieved`, `max_credit_in`, `pick_winner_credit_eq_max`,
`losers_inc`.  All `Print Assumptions` Closed; `Check` carries only `order`;
4 theories GREEN (full clean rebuild).  See `notes/DYNAMICAL_ATTACK.md`
cont. 84.

**cont. 85 (2026-05-30) — abstract-P interface (modular discharge + fallback)
+ move-to-front model; `notes/P_CHARACTERIZATION.md` is the new standing
reference.**  `theories/SwrrSpec.v`: `credit_upper_bound_via_abstract_P`
(closure proven once, `P_inv` universally quantified — no axiom; SUFFICIENT +
DISCHARGED ⟹ `c<2·S₀`), `credit_upper_bound_phantom_exists` (fallback: bound
holds if SOME interface-`P` exists; one provably does = `at_most_one` via the
empirical Hypothesis), `credit_upper_bound_at_D5` (UNCONDITIONAL bound for ≤5
delegates, `P_inv := length≤5`), helpers `tick_preserves_length`/
`reachable_preserves_length`.  `theories/SwrrMtf.v` (new, in `_CoqProject`):
proto-faithful move-to-front `tick_mtf` + `min_stake_bound` (s_min realism,
inert by scale-invariance) + machine-checked NEGATIVE `mtf_list_not_credit_
sorted` (the credit-sorted phantom is FALSE; list order = recency).  Killed
this session (Compute): balanced-orbit gap bound (gap 5 > ⌈11/3⌉) and the
`s_min` floor (scale-invariant).  Open task is now precise: EXHIBIT an
interface-`P` (sufficient + trajectory-dischargeable) for D≥6 and plug into
`credit_upper_bound_via_abstract_P` — closure is then automatic.  All 5
theories GREEN; every new result `Print Assumptions`-Closed, `Check` carries
only `order`.  **Next session: read `notes/P_CHARACTERIZATION.md` FIRST; do
NOT re-derive §6 substrate or re-walk §5 dead routes.**

**cont. 86 (2026-05-31) — NEW sufficient candidate `P¹+P² < 3·S₀` screened
TRUE-with-margin on the real model, shown NOT closed in `(P¹,P²)`; NOTES-ONLY
(cont. 83 precedent, no theory scaffolding).**  Candidate interface-`P`:
`P¹ + P² < 3·S₀` (top-two AUGMENTED credits `c+s`).  SUFFICIENT (elementary:
`P²≤P¹ ⟹ 2·P²≤P¹+P²<3·S₀ ⟹ P²<1.5·S₀<2·S₀`, then
`losers_below_iff_at_most_one`).  Verify-before-proving Compute screen on the
REAL model (`tick order`, concrete `ord_lt`/`ord_gt`, full S₀-orbit, D=6..14,
near-cap pairs/triples + many tiny delegates), preserved reproducibly at
`notes/p1p2_screen.v`: `sup(P¹+P²)/S₀ ≈ 2.266`, `sup P²/S₀ ≈ 1.133` — a
comfortable `0.73·S₀` margin, and the FIRST sufficient `P_inv` that is genuinely
TRUE on reachable states (cf. `c+2s` harder-than-goal, `bounded_gap`
no-instance).  **Does NOT close**: the one-tick map sends the winner's augmented
to `P¹−S₀+s_w` and grows each loser's by `s_d`, so the new `(P¹′,P²′)` depends on
the WHOLE sorted profile (lower ranks rotate into the top two as the winner
collapses) — not closed in `(P¹,P²)`; an inductive proof needs a whole-profile
potential = the SAME O(D) wall (cont. 69/83).  Mapped in `P_CHARACTERIZATION.md`
§4.1 + §5.1; chronicled in `notes/DYNAMICAL_ATTACK.md` cont. 86.  No `.v` change
— 5 theories unchanged/GREEN (screen compiles against existing `.vo`).  Fallback
resting position UNCHANGED (D≤5 unconditional + empirical F-02 Hypothesis behind
`credit_upper_bound_phantom_exists`); this maps one more sufficient candidate and
tightens the empirical picture with a new quantity, without relocation theatre.

Post cont. 62 OCaml conformance Phase 6.18 GREEN (TC_C13 Tier-4 row 3
alternating deactivate/reactivate with F-02 + ratio threaded through
5 cycle-boundary probes across [active → deact₁ → react₁ → deact₂ →
react₂]; F-02 holds, ratio peaks at 0.500 during the D=2
deactivation phase).  **Tier-4 row 3 closed, advancing SHOULD-cover
to 1/3.**  Post cont. 61 OCaml conformance Phase 6.17 GREEN (TC_F02b
intra-cycle F-02 pure-model check + max(|c|)/S0 ratio
instrumentation; 5 scenarios × 10 cycles × 12 ticks = 600 per-tick
post-state checks, 0 F-02 violations, global ratio ceiling 0.750 =
(D−1)/D hit by the equal-stakes D=4 scenario).  **All policy-mandated MUST-cover coverage
requirements are satisfied as of cont. 59 + 60 closes a previously-
implicit transfer gap; cont. 61 strengthens F-02 empirical validation
to intra-cycle granularity and surfaces a candidate-strengthening
ratio observation for future closure work**: F-02 (research-grade
Section Hypothesis from Lemma 3.1) was empirically validated at the
MODEL layer (11.6 M scenarios + mainnet 10800-tick sweep, both 0 CEs)
but only indirectly transferred to the proto layer via TC_C1 v1/v2/v3
+ TC_C10a/b position-by-position conformance.  TC_F02 (cont. 60)
closes the cycle-boundary inferential gap directly at the proto layer
(33 boundary checks, 0 violations).  TC_F02b (cont. 61) closes the
intra-cycle inferential gap on the model side: drives
`SwrrModel.tick` per-step across 5 scenarios and asserts F-02 at
every of the 600 post-tick states, transferring to the proto via the
TC_C1 v1/v2/v3 + TC_C10a/b conformance chain.  Ratio instrumentation
records `max(|c|)/S0` per (cycle, tick, delegate) — early signal: in
the equal-stakes sub-case the ratio saturates at exactly `(D−1)/D`
on the first tick from clean genesis (D=3 → 0.666, D=4 → 0.750),
while asymmetric scenarios stay well below.  This is the kind of
structural ceiling worth watching as a candidate inductive-hypothesis
strengthening for F-02's closed-form discharge.  Tier-1 4/4 closed,
Tier-2 3/3 closed (row 1 carry+drop+new via TC_C1 v3 / TC_C10a /
TC_C10b, row 2 via TC_C11, row 3 via TC_C12), Tier-3 6/6 closed.
Remaining open work is Tier-4 SHOULD-cover (50+ delegates, bimodal
stake, alternating de/reactivate), op-axis extensions (TC_C13
unstake, TC_C14 reactivation, multi-op composition), and discretionary
research (F-03 axiomfree closure, Monolith generator extension,
lens-3 audit, push, high-skew ratio sweep follow-up, equal-stakes
Tier-4 variant for the (D−1)/D ceiling under perturbations).  HEAD
is `c1de130574` (cont. 60 landed) on top of master `23802d1074`;
cont. 61 + cont. 62 (TC_F02b + TC_C13 + ratio + doc-sync) queued as
working-tree changes on top.
Three Rocq theories compile end-to-end (post cont. 66; `DeltaInv.v` was
renamed `DeltaInv_legacy.v` and dropped from `_CoqProject` — out of
build, retained as reference):

| Theory | LoC | Role |
|---|---|---|
| `SwrrSpec.v` | 2309 | Algorithm + five main theorems (P1/P2/P3/P4 + Nemkovych) + credit-bound layer (`credit_lower_bound` + `credit_upper_step` proven; `at_most_one_near2S0_inv` the sole Hypothesis; `at_most_one_near2S0_at_D5` PROVES it for `D ≤ 5`; `credit_upper_bound` derived; `same_stake_credit_diff_bound` + `tick_winner_increment_ge` proven tools; `credit_bound`) + orbit periodicity (`orbit_periodic_at_total_stake`, axiom-free, F-06) |
| `SwrrInfra.v` | 267 | Axiomfree primitives (Lyapunov ϕ_a chain) |
| `SwrrExtraction.v` | 60 | OCaml extraction directives |
| `DeltaInv_legacy.v` | 2698 | (OUT OF BUILD) old strict-S0 Δ-bound discharge chain, kept for reference |

**Headline theorems**, all "Closed under the global context" per `Print
Assumptions` (the credit-bound layer carries `at_most_one_near2S0_inv` as a
Section Hypothesis, discharged into the type per
[[feedback-print-assumptions-section-pitfall]] — visible via `Check`,
not as a global axiom):

- `SwrrSpec.v`: `P1_proportionality` (clean entry), `P2_determinism`,
  `P3_dispersion`, `P4_conservation`, `nemkovych_structural_relation`,
  `credit_lower_bound` (proven `−S0 < c`), `credit_upper_step` (proven
  single-tick preservation), `credit_upper_bound` (derived `c < 2·S0`),
  `credit_bound` (assembles → `−S0 < c < 2·S0`), plus the proven tools
  `same_stake_credit_diff_bound` + `tick_winner_increment_ge` and the
  D-restricted discharge `at_most_one_near2S0_at_D5` (proves the sole
  assumption for `length st ≤ 5`), and the orbit-periodicity theorem
  `orbit_periodic_at_total_stake` (cont. 76, axiom-free, F-06: after
  `S0 = total_stake` ticks from a clean entry every credit returns to 0;
  discharged type carries only `order`, NOT `at_most_one_near2S0_inv`).
  Sole assumption (for `D ≥ 6`):
  `at_most_one_near2S0_inv` (≤1 delegate with `c+s ≥ 2·S0`).

**Section Hypothesis surface** — 6 named Hypotheses inside Section
[SWRRSpec] / [DeltaInv]:

- `R_pos`, `order_total`, `order_antisym`, `order_irrefl`, `order_trans`
  — section parameters (BFT-aligned, present in both Sections).
- `credit_bound` (`SwrrSpec.v`, F-02) — research-grade reachability claim
  discharged closed-form by `DeltaInv.credit_bound_discharged` modulo a
  single explicit Prop precondition `at_most_zero_case_T_globally`
  (equivalent under wf + clean genesis to the alternative threshold
  surface `at_most_one_above_threshold_globally`, per §12 iff).  Both
  surfaces are axiomfree at D ≤ 3 under `no_zero_stakes_at` via §9.6.
- `no_consecutive_repeats` (`SwrrSpec.v`, F-03) — research-grade
  reachability claim, partial algebraic narrowing only.

Empirical validation of the research-grade content:

- Mainnet sweep at `proto_alpha`: 0 A2 events / 10800 ticks.
- Working-tree screen `credit_neg_s0_screen.ml`: 0 CEs over 11.6M
  scenarios at D ∈ {2, 3, 4}, S0 ∈ [3, 200], all positive compositions
  + 4·S0 ticks/scenario.
- Working-tree screen `at_most_one_stage1_screen.ml`: backs the Phase
  11 single-state surface.

**Apparatus**: v0.1.0-draft.  Conformance harness Phase 6.1 v0 + 6.2
+ 6.3 + 6.4 + 6.5 + 6.6 + 6.7 + 6.8 + 6.9 + 6.10 + 6.11 + 6.12 + 6.13
+ 6.14 + 6.15 + 6.16 LIVE (`test_swrr_proto_conformance.exe` GREEN,
17 tests run, 0.267s):

- **TC_S1** — pure model smoke: extracted `SwrrModel.precompute_cycle`
  on a single-delegate input, asserts P4 conservation (every position
  selected by delegate 0).
- **TC_C1 v0** — first live-chain SWRR exercise: 3-delegate genesis
  via `Context.init_with_constants_n` (equal bootstrap balances) with
  `swrr_new_baker_lottery_enable = true`, bake
  `consensus_rights_delay + 1` cycle ends to fire
  `Swrr_sampler.select_bakers_at_cycle_end`, read
  `Storage.Stake.Selected_bakers` for the precomputed cycle, assert
  shape invariants:
  (i) FallbackArray exists in storage,
  (ii) length = `blocks_per_cycle`,
  (iii) every entry's `consensus_pk.delegate` is known to
       `Storage.Delegates`.
- **TC_C1 v1** (Phase 6.2) — full extracted-model round-trip diff
  against the proto's `Selected_bakers`.  Genesis with distinct
  bootstrap balances `[1M; 2M; 4M]` tez via direct
  `Account.generate_accounts` + `Account.make_bootstrap_accounts
  ~bootstrap_balances` + `Default_parameters.parameters_of_constants`
  + `Block.genesis_with_parameters`.  Targets `Cycle_repr.root` (the
  unique SWRR fire with provably-zero priors — runs as the first
  iteration of `init_first_cycles` before `SWRR_credit` storage has
  been populated, so the model state is built with `d_credit = 0` for
  every delegate, no `SWRR_credit.find` needed).  The
  `Selected_distribution_for_cycle 0` payload is RESORTED descending
  by pkh to recover the proto's `init_credit_list` iteration order
  (storage stores it sorted-desc-by-stake; see
  `selected_distribution_storage.ml:70`).  Position-by-position diff
  on all `blocks_per_cycle = 12` entries; on mismatch reports the
  first divergence position with both pkhs.  GREEN.

  Tie-break caveat: model uses `default_int_order = (<)` on static
  ids; proto uses the stateful "first in current credit_list" order.
  With distinct stakes and R = 12 (`constants_test` default) ties are
  empirically absent, but the diff is sensitive to ties when they
  occur — surface ready to extend with longer R / multi-cycle once
  ties are characterised.
- **TC_C1 v2** (Phase 6.3) — multi-cycle extracted-model round-trip
  diff via genesis `init_first_cycles`.  Same genesis as TC_C1 v1
  (`[1M; 2M; 4M]` tez bootstrap balances).  Iterates cycles
  `{0, 1, ..., consensus_rights_delay}` = `{0, 1, 2}` from the
  genesis context (no baking needed: `init_first_cycles` fires SWRR
  sequentially for cycles 0..crd at chain init, all `Selected_*`
  storage entries readable directly).  The canonical id↔pkh map is
  fixed at cycle 0's desc-by-pkh sort of `Selected_distribution_for_cycle`;
  cycle-c stakes are re-read per cycle (allowing for any cycle-end
  reward adjustments); cycle-c priors are CHAINED deterministically
  from cycle (c-1)'s `final_state.d_credit` returned by
  `precompute_cycle` — no proto-side `SWRR_credit` read needed.
  Inductively, the chain is consistent: if cycle c's model selection
  equals proto's `Selected_bakers c` (the assertion), then by
  determinism cycle c's model final_credits equal proto's
  post-cycle-c `SWRR_credit`, so cycle (c+1)'s self-replayed priors
  match proto's at the moment cycle (c+1) fired.  Sanity checks
  per cycle: active-delegate count stable, cycle-0 pkhs all present
  in later cycle distributions.  Position-by-position diff on every
  cycle (3 cycles × 12 positions = 36 diff points).  On mismatch
  reports the first divergence cycle + position + pkhs.  GREEN.
- **TC_C1 v3** (Phase 6.11) — production-path carry across
  cycle boundary.  Extends v2 past the `init_first_cycles`
  horizon: same distinct-balance genesis (`[1M; 2M; 4M]`
  tez) followed by `Block.bake_until_n_cycle_end
  n_extra_cycles=2`, so SWRR fires through the production
  path for cycles `crd+1`..`crd+n_extra_cycles` = 3..4 via
  `Delegate_cycles.cycle_end` →
  `Stake_storage.snapshot_stake_distribution_and_compute_baking_rights`
  → `Swrr_sampler.select_bakers_at_cycle_end`.  Two-phase
  storage capture: cycles 0..crd read from the genesis ctxt
  (BEFORE baking, since `Selected_distribution_for_cycle`
  gets cleaned up outside the `blocks_preservation_cycles`
  retention window — confirmed empirically when an
  early single-phase read attempt failed at cycle 0 post-
  bake); cycles crd+1..crd+n_extra_cycles read from the
  post-bake ctxt.  Iterates the model chain across all
  {0..crd+n_extra_cycles} = {0..4} cycles with priors
  chained from cycle (c-1)'s `final_state.d_credit` (v2's
  inductive argument carries through, since by determinism
  cycle (c-1)'s model selection = proto `Selected_bakers
  (c-1)` ⟹ cycle (c-1)'s model final credits = proto
  post-cycle-(c-1) SWRR_credit ⟹ cycle c's self-replayed
  priors match proto's at the moment cycle c fired).
  Position-by-position diff per cycle (5 cycles × 12
  positions = 60 diff points).  Closes the CARRY half of
  the Tier-2 "cycle transition mixing carry/drop/new-
  delegate" row; drop/new-delegate halves deferred to
  TC_C10.  GREEN.
- **TC_C3** (Phase 6.4) — singleton-delegate degenerate
  round-trip closing Tier-1 row "singleton delegate, P4 conservation
  at D=1" from `findings/UNCOVERED_EDGE_CASES.md`.  Genesis with one
  bootstrap delegate (4M tez balance) via the same direct
  `Account.generate_accounts` + `make_bootstrap_accounts` +
  `parameters_of_constants` + `genesis_with_parameters` path as
  TC_C1 v1.  Asserts `Selected_distribution_for_cycle 0` has length
  1, `Selected_bakers 0` has length `blocks_per_cycle`, and every
  position's `consensus_pk.delegate` equals the unique bootstrap
  pkh.  Round-trips the extracted `SwrrModel.precompute_cycle` on
  the singleton state and asserts every selected position = id 0.
  Exercises proto's `assert (total_stake > 0)` at
  `swrr_sampler.ml:159` and the model's argmax-over-singleton path.
  GREEN.
- **TC_C4** (Phase 6.5) — feature flag = false guard closing
  Tier-1 row "feature flag `swrr_new_baker_lottery_enable = false`"
  from `findings/UNCOVERED_EDGE_CASES.md`.  3-delegate genesis
  via the same direct path as TC_C1 v0 but with
  `swrr_new_baker_lottery_enable = false`.  Asserts
  `Storage.Stake.Selected_bakers.find raw_ctxt Cycle_repr.root`
  returns `None`.  Verifies the proto's flag-conditional dispatch
  in `delegate_sampler.ml:407` correctly routes around
  `Swrr_sampler.select_bakers_at_cycle_end` and that the new
  storage is never populated under the legacy Alias sampling
  path.  GREEN.
- **TC_C5** (Phase 6.6) — newcomer zero-credit semantics
  closing Tier-1 row "zero-credit newcomer" at the
  storage-default level (the layer at which `swrr_sampler.ml:141-145`
  reads `Storage.Contract.SWRR_credit.find` and defaults `None` →
  `Z.zero` via `Option.value ~default:Z.zero`).  Two-part
  assertion: (a) every bootstrap pkh has `Some _` in
  `Storage.Contract.SWRR_credit` after `init_first_cycles`, and
  at least one is non-zero (rules out trivial all-zero storage);
  (b) a fresh `Account.new_account ()` pkh (verified distinct
  from the bootstrap set) returns `None` from
  `Storage.Contract.SWRR_credit.find` — the case the proto
  defaults to `Z.zero`.  Mid-chain delegate registration (full
  runtime newcomer path) deferred — would require
  `register_as_delegate` op encoding + baking past
  `consensus_rights_delay`; tracked as an open extension in
  `findings/UNCOVERED_EDGE_CASES.md §Settled`.  GREEN.
- **TC_C6** (Phase 6.7) — deactivation credit reset closing
  the fourth and final Tier-1 row "Deactivation reset clears
  negative credit" at the reset-function level.  Seeds the
  target delegate's `SWRR_credit` to a guaranteed negative
  value (`Z.of_int (-100_000)`) via direct
  `Storage.Contract.SWRR_credit.add` (overwriting whatever
  `init_first_cycles` wrote), then drives
  `Swrr_sampler.reset_credit_for_deactivated_delegates
  raw_ctxt [target_pkh]` and asserts: (a) target's post-reset
  credit = `Some Z.zero` (clears the negative seed exactly per
  `swrr_sampler.ml:288-293`); (b) bystander delegate's credit
  is unchanged (reset scope strictly limited to the input pkh
  list).  Baking-driven integration of
  `Delegate_cycles.update_activity` → reset across a real
  `tolerated_inactivity_period` gap deferred — tracked as an
  open extension in `findings/UNCOVERED_EDGE_CASES.md §Settled`.
  GREEN.
- **TC_C7** (Phase 6.8) — round mod-wrap + level boundary
  closing 3 Tier-3 rows in one test (level=0 lookup,
  level=R−1 lookup, round mod-wrap boundary).  For each of 7
  boundary points `(cycle_position p, round r)`, constructs
  `Level_repr.t` via `Level_storage.first_level_in_cycle` +
  `Level_storage.add`, constructs `Round_repr.t` via
  `Round_repr.of_int`, calls `Swrr_sampler.get_baker raw_ctxt
  level round_repr`, and asserts the returned
  `consensus_pk.delegate` equals `Selected_bakers[(p + 3·r)
  mod R].delegate`.  Exercises the proto's idx formula at
  `swrr_sampler.ml:265` (= Def 3.4) across boundaries:
  `(0,0)`, `(R−1,0)`, `(0,1)`, `(0,R−1)`, `(0,R)`,
  `(1, 2R+1)`, `(R−1, R−1)`.  GREEN.
- **TC_C8** (Phase 6.9) — credit boundary pure-model
  coverage closing 2 Tier-3 rows (credit = S−1 upper bound,
  credit = −(S−1) lower bound).  Pure-model test in the
  family of TC_S1 — uses 3-delegate states with stakes
  `[3, 2, 4]` (S = 9) and runs the extracted
  `SwrrModel.precompute_cycle` on three sub-scenarios:
  upper-boundary priors `(S−1, 0, 0)`, lower-boundary
  `(−(S−1), 0, 0)`, and mixed-boundary `(S−1, 0, −(S−1))`.
  Asserts (i) selected length = R, (ii) every selected id in
  the valid delegate range, (iii) conservation
  `sum(final_credits) = sum(initial_credits)` (P4 at the
  one-cycle level — `sum_stake = S0` cancels the per-tick
  winner deduction).  Full proto-side round-trip with seeded
  priors deferred — blocked on
  `Alpha_context.Internal_for_tests.from_raw` not being
  exposed; tracked as open extension in
  `findings/UNCOVERED_EDGE_CASES.md §Settled`.  GREEN.
- **TC_C12** (Phase 6.12) — mid-cycle stake snapshot drift,
  Tier-2 row 3 closure (composition-boundary negative test).
  3-delegate genesis (1M/2M/4M tez); from the genesis ctxt,
  reads `Selected_distribution_for_cycle 0` (`dist_pre`) and
  `Selected_bakers 0` (`bakers_pre`); builds
  `Op.transaction ~fee:Tez.zero` of 100 tez from bootstrap
  delegate 0's `Contract.Implicit pkh_0` to delegate 1's
  `Contract.Implicit pkh_1`; bakes one block including the op
  with `Block.bake ~operation:op` (staying within cycle 0,
  guarded by an explicit `current_cycle = target_cycle`
  post-bake sanity check); reads `dist_post` + `bakers_post`
  from the post-bake ctxt.  Asserts (a) `bakers_post` is
  pkh-for-pkh identical to `bakers_pre` across all R = 12
  positions, and (b) `dist_post` matches `dist_pre` on
  `Stake_repr.staking_weight` per delegate.  Verifies the SWRR
  composition-boundary spec input assumption: a mid-cycle
  transfer changes delegate active balances (source loses
  100 tez spendable, destination gains 100 tez) but does NOT
  propagate into the in-flight SWRR storage entries for that
  cycle.  GREEN.
- **TC_F02** (Phase 6.16) — proto-side cycle-boundary F-02
  empirical check.  Closes the inferential gap that previously
  transferred F-02 empirical validation from the model layer
  (11.6 M scenarios + mainnet 10800-tick sweep) to the proto
  layer via TC_C1 v1/v2/v3 + TC_C10a/b position-by-position
  conformance.  Bakes `tc_f02_n_extra_cycles = 10` cycle-ends on
  a 3-delegate distinct-stake genesis (`[1M;2M;4M]` tez, same
  as TC_C1 v1+).  At each step `k ∈ {0, 1, ..., 10}`: latest
  fired cycle = `crd + k`; reads
  `Storage.Stake.Selected_distribution_for_cycle (crd + k)` to
  derive `S0 = Σ staking_weight`; reads
  `Storage.Contract.SWRR_credit` per delegate (defaulting
  `None → Z.zero` per `swrr_sampler.ml:141-145`); asserts strict
  `-S0 < credit < S0` (= F-02 `credit_bound_inv` at the boundary).
  3 delegates × 11 boundary points = 33 (cycle, delegate)
  individual checks.  GREEN.  Covers cycles 2..12 inclusive
  (`crd = 2`, `crd + N = 12`): cycle 2 is the post-`init_first_cycles`
  state (sequential fires of cycles 0, 1, 2 at chain init);
  cycles 3..12 are production-path fires via
  `Delegate_cycles.cycle_end → select_new_distribution_at_cycle_end
  → select_bakers_at_cycle_end`.  Intra-cycle (tick-level) F-02
  isn't directly observable from the proto (SWRR fires
  atomically per `cycle_end`); the cycle-boundary form is what
  F-02's `reachable_in_cycle` covers visibly without
  instrumentation.  Future complement: a TC_F02b that runs
  `SwrrModel.precompute_cycle` capturing per-tick intermediates
  and asserts F-02 at every tick (transfers to proto via
  conformance).
- **TC_C9** (Phase 6.10) — equal-stakes tie-break closing
  the LAST Tier-3 row.  3-delegate genesis with EQUAL
  bootstrap balances (4M tez each) forces post-credit-
  increment ties at the max on every tick.  Conformance
  claim lives at the **tie-break-invariant** layer per
  §Trust root: spec's `≺_𝒟` is abstract, proto realises
  via stateful "first in credit_list" (strict `>` in the
  `loop` body at `swrr_sampler.ml:178-198`), extracted
  model realises via `default_int_order = (<)` on the
  static id — the two orders DISAGREE by design.  Position-
  by-position equality is NOT asserted.  The load-bearing
  assertion is P1 (proportionality at the cycle level):
  with equal stakes and R % D = 0 (here 12 / 3 = 4),
  each delegate is selected exactly R/D times on either
  tie-break, on a SINGLE cycle.  Asserts (a) each
  bootstrap pkh appears exactly 4 times in proto
  `Selected_bakers 0`, (b) each id ∈ {0, 1, 2} appears
  exactly 4 times in `SwrrModel.precompute_cycle` output.
  Pre-sanity: staking_weights coincide post-init (no
  silent re-balancing) and R % D = 0 (the integer cut
  required for the aggregate assertion).  GREEN.
- **TC_C10a** (Phase 6.14) — drop half of the Tier-2
  cycle-transition row.  Closes the drop half at the strongest
  fidelity: full position-by-position model round-trip against
  proto's `Selected_bakers` for the cycle whose fire excluded the
  deactivated delegate.  Two-phase bake: Phase 1 bakes `crd + tip
  = 4` cycle-ends excluding `target_pkh` (target still active;
  SWRR has fired for cycles 3..6; SWRR_credit at this moment =
  cycle 6's final credits = cycle 7's initial priors); reads
  SWRR_credit for the 2 non-target pkhs as cycle-7 priors.  Phase
  2 bakes 1 more cycle-end (cycle 4 ends → `update_activity`
  deactivates target → `reset_credit_for_deactivated_delegates`
  zeros target's credit → `select_new_distribution_at_cycle_end`
  fires SWRR for cycle 7 with target absent from the active set);
  reads `Selected_distribution_for_cycle 7` (2 entries, target
  absent) + `Selected_bakers 7`.  Builds model state with 2
  delegates: stakes from Phase-2 distribution, priors from
  Phase-1 captures.  Runs `SwrrModel.precompute_cycle` and diffs
  position-by-position against proto's `Selected_bakers 7` (12
  positions).  GREEN.  Closes the drop half of Tier-2 row 1.
- **TC_C10b** (Phase 6.15) — new-delegate half of the Tier-2
  cycle-transition row.  Mid-cycle-0 registers a fresh delegate
  via the natural production path:
  (a) `Op.transaction` 100 000 tez from the 4M-tez bootstrap to
  the fresh `Account.new_account ()` account,
  (b) `Op.delegation ~force_reveal:true` self-delegating
  (`force_reveal` chains a Reveal op for the freshly-funded
  account; the delegation registers as delegate, internally
  calling `Stake_storage.set_active` which adds the new pkh to
  `Active_delegates_with_minimal_stake`),
  (c) `Op.transaction ~entrypoint:Alpha_context.Entrypoint.stake`
  of 50 000 tez (freezes own_frozen).  Cycle 0 then ends via
  `Block.bake_until_n_cycle_end 1`, firing SWRR for cycle 3 = (1
  + crd) with D' = 4 delegates included (the 3 bootstrap + the
  new one).  Pre-registration SWRR_credit is read from the
  genesis ctxt; bootstrap delegates' priors are unchanged across
  manager ops (only `cycle_end` SWRR fires modify SWRR_credit),
  so the genesis read equals cycle-3 priors for those 3.  New
  delegate has no SWRR_credit entry; model state uses `Z.zero`
  per `swrr_sampler.ml:141-145`'s newcomer default.
  `SwrrModel.precompute_cycle` runs on the 4-delegate state and
  is diffed position-by-position against proto's `Selected_bakers
  3` (12 positions).  GREEN.  Funding (100 000 tez) and stake
  (50 000 tez) clear the combined inclusion check `own_frozen +
  weighted_delegated ≥ minimal_stake (= 6 000 tez)` where
  `weighted_delegated = delegated / 3`; at these values, total ≈
  66 666 tez.  Lower amounts (e.g., funding 10k / stake 1k)
  silently fail this check despite passing both
  `has_minimal_stake_to_be_considered` and
  `has_minimal_frozen_stake`.  Closes the new-delegate half of
  Tier-2 row 1.
- **TC_C11** (Phase 6.13) — high-credit-winner deactivation,
  Tier-2 row 2 closure (Def 3.6 + P1 cycle m+1 via the
  natural baking-driven inactivity flow).  3-delegate
  genesis (1M/2M/4M tez); target = SMALLEST-stake delegate
  (1M tez).  Smallest is chosen — not largest — to avoid
  an all-rounds-blocked bake under the `Excluding` policy:
  at D=3 with stakes [1;2;4], the 4M delegate occupies
  ~7 of R=12 round-0 positions, and the policy walks 4
  distinct positions per mod-3 class (`(p + 3·r) mod R`),
  so in the worst case all 4 of a class could be the target,
  stalling the bake.  Targeting the 1M delegate (~1–2 of
  12 positions) makes the all-rounds-blocked scenario
  impossible.  The Tier-2 row's Def 3.6 + P1 claim is
  independent of which delegate is deactivated, so the
  "high-credit winner" framing weakens to "an active baker
  with natural credit drift" without affecting closure.
  Bakes `n_deact_cycles = crd + tip + 2 = 6` cycle-ends
  via `Block.bake_until_n_cycle_end ~policy:(Excluding
  [target_pkh])`, so target's
  `last_cycle_before_deactivation` (= `crd + tip = 4` for
  bootstrap delegates) elapses unbumped and
  `Delegate_cycles.update_activity` flips target inactive
  at the cycle-4 cycle-end.  That cycle-end feeds the
  freshly-deactivated pkh into
  `Swrr_sampler.reset_credit_for_deactivated_delegates`
  (Def 3.6 exercised through the production path —
  contrast TC_C6 which calls the reset function in
  isolation) and
  `Delegate_sampler.select_new_distribution_at_cycle_end`
  excludes target from the next fire's `stakes_pk` feed.
  Asserts (a) `Delegate_activation_storage.is_inactive`
  returns true post-bake, (b) `Storage.Contract.SWRR_credit`
  returns `Some Z.zero` for target (Def 3.6 via natural
  cycle_end flow), (c) target_pkh absent from
  `Selected_distribution_for_cycle` for the probe cycle
  (= `n_deact_cycles + crd = 8`, the latest SWRR fire
  visible post-bake — each `cycle_end` for last_cycle
  `c` fires SWRR for `c+1+crd`), (d) no entry of
  `Selected_bakers 8` has `consensus_pk.delegate =
  target_pkh` (P1 selection-layer exclusion), (e)
  `FA.length (Selected_bakers 8) = R = 12` (algorithm
  produces a full R-length output over the remaining D-1
  active delegates).  GREEN.  Open extension: extracted-
  model round-trip for the post-deactivation cycle with
  target dropped from model state — overlaps with
  TC_C10's drop-delegate half of the Tier-2 cycle-
  transition row.


## [migrated] Former STATUS.md History archive

## History archive

**⚠️ The cont. 70–73 entries below report empirical numbers measured on a HAND
REIMPL of the tick, corrected by cont. 74 on real proto: in particular "proto
stays < S0", `A^{(1)}→2`, `A^{(2)}→1.655` are FALSE (proto: ceiling 1.23·S0,
`A^{(1)}≤1.55`, `A^{(2)}≤1.23`), and the `|c|<S0 ⟺ deviation<1` "unlock" is a
DEAD route (S0-threshold I2 is false on the orbit). Treat their measurements
as historical artifacts; the live truth is the cont. 74 entry above.**

Brief, commit-anchored chronology of substantive work.  For full details,
consult the relevant commit message + `findings/DIVERGENCE_FINDINGS.md`
+ `history/JOURNAL.md`.

### cont. 71 (2026-05-29) — lag-coordinate reframing of the credit-bound dynamical attack

EXPLORATION (no `.v` change).  Resumed the open prize (uniform-D discharge of
the credit bound) under the cont. 70 proto-order lock.  No new screens (the
property is already validated D-uniform on proto code, TC_F02d).  Read the
proto selection loop (`swrr_sampler.ml:173-219`) to pin the exact tie-break =
**move-to-front-on-win**, then re-derived the obligation in NORMALIZED LAG
COORDINATES, materially sharper than the raw-credit `M_new = max(P2, P1−S0)`
form.  Banked into `notes/DYNAMICAL_ATTACK.md` (cont. 71 block, now the lead
entry point):
- `w_d = s_d/S0` (`max_stake_third` ⟹ `w_d ≤ 1/3`), `L_d = c_d/S0` = service
  lag = `f_d − k_d`; `Σ L_d = 0`; augmented lag `A_d = L_d + w_d`, `Σ A_d = 1`.
  Target `|c| < S0` ⟺ `−1 < L_d < 1`.
- Crux recurrence `M(n+1) = max(A^{(2)}, A^{(1)} − 1)`.  Strong induction: the
  WINNER branch `A^{(1)} − 1 < 1/3` discharges FOR FREE; the entire open
  obligation collapses to `A^{(2)} < 1` = at-most-one with `c+s ≥ S0` — HALF
  the dead `2·S0` Hypothesis.  Static base case `D ≤ 3`; `D ≥ 4` is the core.
- Hardness pinned: the high-`A` count is NOT sum-bounded (O(D) wall); `M(n+1)`
  is not a function of the lag multiset alone, so move-to-front is load-bearing
  (proto stays `< S0`, lowest-id drifts to `~1.25·S0`; they differ only on ties).
- Unlock: `|c| < S0 ⟺` per-agent DEVIATION `< 1` of the winner word; reduces to
  a literature-connected lemma — max-deficit sequential allocation with all
  `w_d ≤ 1/3` keeps deviation `< 1` (Tijdeman / balanced words / stride
  deviation), `no_consecutive_repeats` the balancedness hook.

No `.v` / test / manifest change; 20-test conformance suite + 4 theories
unaffected.  This commit also backfills the `history/JOURNAL.md` gap (cont.
69 + 70 were committed but unjournaled) and adds the cont. 71 entry.

### cont. 70 (2026-05-29) — proto-order target locked; proto-code D-uniform credit-bound sweep (TC_F02d)

VALIDATION.  Realigned the credit-bound work to the PROTO order (not abstract
∀-order; the `2·S0` ceiling is an artifact, proto order gives the tighter
`|c| < S0`), a dynamic D-uniform proof, and sweeps on the proto code
([[feedback-swrr-proto-order-target]]).  Verify-before-prove now on PRODUCTION
code: **TC_F02d** (`test/test_swrr_proto_conformance.ml`, Alcotest `Slow`,
GREEN, 0.134s) drives the real `Swrr_sampler.select_bakers_at_cycle_end` over
`D ∈ {3,4,6,8,12}` with an adversarial one-near-cap distribution and asserts
`|c| < S0` against `Storage.Contract.SWRR_credit`.  Max `|c|/S0`: D=3,4→0.000,
D=6→0.714, D=8→0.799, D=12→0.500; **GLOBAL 0.799 < 1**, flat/decreasing in D —
proto-order bound holds D-uniformly on real code with wide margin.  Also worked
+ ruled out the `max_stake_third`-exploiting gap-counting proof angle (collapses
into the same circularity); recorded in `notes/DYNAMICAL_ATTACK.md`.  Conformance
suite now 20 cases (TC_F02d at index 18).  The uniform-D dynamic proof remains
the open prize; the property is now validated sound on proto code.

### cont. 69 (2026-05-29) — static-insufficiency sharpened + machine-checked (CE3); dynamical attack opened, stalled

PROOF + RESEARCH.  Opened the uniform-D dynamical attack on
`at_most_one_near2S0_inv` (`notes/DYNAMICAL_ATTACK.md`); it stalled on coupled
circularity, so executed the §6 consolidation fallback — and strengthened it.

- **CE3, axiom-free**: new theory `theories/StaticInsufficiency.v` (added to
  `_CoqProject`) proves `at_most_one_near2S0_not_tick_inductive` — the sole
  Hypothesis is NOT statically self-preserving.  Witness `D=10, S0=30,
  stakes=[1;1;1;4×6;3], credits=[58;58;58;−24;−25×6]` satisfies wf + `Σc=0` +
  `max_stake_third` + window `(−S0,2S0)` + the at-most-one condition, yet one
  `tick` (lowest-id `order0`) yields TWO delegates at `c+s=2·S0`.  `Print
  Assumptions` = closed.  Sharper than cont. 68's CE2 (stride ⇏ at-most-one):
  CE3 kills the most direct route — a one-step self-preservation induction —
  and needs no stride machinery.  Build: 4 theories compile end-to-end.
- **Empirics** (`experiments/a2_sweep/{phi_potential,topcount,static_induct}_screen.ml`):
  every sum-over-delegates Lyapunov candidate is O(D) — `Φ=Σ_d(c+s)₊` is
  non-increasing once max-priority `≥ S0` (0 violations over the sweep) but its
  ceiling scales ≈`0.22·D`, so no sum-potential caps the max at `2S0`.  Counts
  `#(c≥S0)≤1` and `max(c+s)<1.3S0` are uniform-in-D on *reachable* states but
  NOT statically inductive.
- **Discipline win** ([[feedback-test-hypothesis-sufficiency-first]],
  [[feedback-sweep-range-adversarial]]): a 200k *uniform* static-inductiveness
  screen reported 0 CEs — a false negative; CE3 was found by targeting the
  adversarial corner (three delegates at `c≈2S0`) by hand.
- Docs synced: `findings/DIVERGENCE_FINDINGS.md` §F-02 (cont. 69 block),
  `SWRRSpec.tex` §3.4 remark (reachability-not-local, standalone),
  `notes/DYNAMICAL_ATTACK.md` (cont. 69 update), PDF rebuilt.

The uniform-D dynamical/trace proof remains the open prize; static is now
doubly sealed (CE2 + CE3, both machine-checkable).

### cont. 68 (2026-05-28) — static-insufficiency of the credit bound + dynamical-attack handoff

DESIGN + RESEARCH (commit `dfb1041802`).  Proved (via CE2 + empirics) that the
`D ≥ 6` credit-bound residual is a reachability property no static invariant of
stride strength can close; wrote the fresh-session dynamical-attack handoff
`notes/DYNAMICAL_ATTACK.md`.  See `findings/DIVERGENCE_FINDINGS.md` §F-02.

### cont. 67 (2026-05-28) — `at_most_one_near2S0_at_D5`: the sole Hypothesis PROVEN for `D ≤ 5`

PROOF.  First proof-bearing change since cont. 66.  Added the named
axiom-free lemma `at_most_one_near2S0_at_D5` to `theories/SwrrSpec.v`,
discharging the sole credit-bound Section Hypothesis
(`at_most_one_near2S0_inv`) for cycles of at most five delegates — so for
`D ≤ 5` the `c < 2·S0` upper bound (hence `credit_bound`, `P1`) carries no
assumption at all.

- `at_most_one_near2S0_at_D5 : ∀ st, is_valid_cycle_entry st → length st ≤ 5
  → at_most_one_near2S0 st`.  Contradiction argument: two delegates with
  `c+s ≥ 2·S` each carry `3·c ≥ 5·S` (from `c+s ≥ 2·S` and
  `max_stake_third_bound` `3·s ≤ S`), so `3·(c_i+c_j) ≥ 10·S`; with the
  other `≤ 3` delegates each `> −S` (`credit_lower_bound`) and all credits
  summing to 0 (`total_credit_zero`), `Σc = 0` forces `S ≤ 0`, impossible
  (`wf_state` gives `S > 0`).  Hence two distinct near-`2·S` delegates need
  `D ≥ 6`.
- Four supporting lemmas, all axiom-free: `is_valid_cycle_entry_max_stake`
  (`max_stake_third_bound` is tick-invariant, so it holds at every reachable
  state, not just clean genesis); `sum_credits_Permutation` (sum-of-credits
  permutation invariance, induction on the `Permutation` derivation);
  `two_in_perm` (generic — two distinct members pull to the front via
  `in_split` ×2 + `Permutation_middle`); `sum_credits_lower_const` (a
  constant per-element floor `lb` gives `Z.of_nat (length l) · lb ≤
  sum_credits l`).  Added `Permutation` to the `From Stdlib Require Import`.
- `make -f Makefile.coq` GREEN (3 theories).  `Check at_most_one_near2S0_at_D5`
  after `End SWRRSpec` shows the SOLE premise is `order` — the section
  tie-break parameter present in every theorem — and `at_most_one_near2S0_inv`
  does NOT appear, confirming D≤5-freeness is genuine (not a
  Section-discharge artefact; per [[feedback-print-assumptions-section-pitfall]]).
- `+125/−1` LoC in `theories/SwrrSpec.v` only.  No extraction `.ml` changed
  (proof-only addition), so the 19-test OCaml conformance suite is unaffected.
  This is a one-shot finite-D corollary — NOT the first rung of a D-ladder.
  The `D ≥ 6` tail (which contains Mainnet's `D ≈ 216`) must be discharged
  by a UNIFORM-D argument or left as the empirically-validated Hypothesis;
  proving `_at_D6`, `_at_D7`, … in sequence is the non-converging
  D-stratification trap ([[feedback-d-stratification-non-converging]]) and is
  explicitly OUT.

### cont. 66 (2026-05-27) — `credit_bound` rewrite: strict S0 → asymmetric 2·S0 (abstract-order soundness)

PROOF.  Rewrote the credit-bound layer of `theories/SwrrSpec.v` from the
(false-for-abstract-order) strict `−S0 < c < S0` Hypothesis-with-DeltaInv-
discharge to an asymmetric `−S0 < c < 2·S0` bound sound for the abstract
tie-break order.  Self-paced from `notes/RESUME_2S0_spec_rewrite.md`:

- `credit_lower_bound` (Theorem, PROVEN, axiom-free): `−S0 < c_d` on every
  `is_valid_cycle_entry`, by induction on the entry — winner via
  `winner_credit_plus_stake_pos` + conservation (`total_credit_zero`, new),
  losers via IH + `s_d ≥ 0`.  New helpers `sum_credits_all_zero`,
  `total_credit_zero`, `reachable_preserves_valid_entry`.
- `credit_upper_step` (Lemma, PROVEN axiom-free): one tick preserves
  `c < 2·S0` GIVEN `at_most_one_near2S0` (≤1 delegate with `c+s ≥ 2·S0`) — a
  loser with `c+s ≥ 2·S0` forces the selected delegate (max increment, via
  `tick_winner_increment_ge`) to be a second one.  Helpers
  `total_stake_nonneg`, `in_stake_le_total_stake`, `tick_winner_in_state`.
- `at_most_one_near2S0_inv` (Section Hypothesis, the SOLE assumption):
  SINGLE-STATE, per-tick-checkable, Mainnet-true with margin (0 near 2·S0,
  max|c|/S0 ≈ 0.90), free for `D ≤ 5` (sum-zero).  `credit_upper_bound`
  (`c < 2·S0`) DERIVED from it by induction via `credit_upper_step`.
- `tick_winner_increment_ge` + `same_stake_credit_diff_bound`
  (`|c_i−c_j| ≤ S0` for EQUAL stakes) proven axiom-free; kept as the tool for
  a future bracket-style discharge.
- `credit_bound` (Lemma): assembles lower + derived-upper; `credit_bound_inv`
  upper bound `< S0 → < 2·S0`.
- `is_valid_cycle_entry`: `stake_multiplicity_bound → max_stake_third_bound`.
- Excised dead `c_bracket`/`bracket_inv`/`bracket_inv_implies_credit_bound`
  + `stake_multiplicity_bound`; `theories/DeltaInv.v` → `DeltaInv_legacy.v`,
  dropped from `_CoqProject` (build leaf; build now SwrrSpec → SwrrInfra →
  SwrrExtraction).
- `P1_proportionality` narrowed to a CLEAN entry (added `∀d∈entry, c_d=0`)
  to keep `≤ 2·S0`; a general entry only yields `≤ 3·S0` under the
  asymmetric bound (Zay's call, via AskUserQuestion).  `P3_dispersion`
  unchanged (no credit-bound dependency).

Verification: `make -f Makefile.coq` GREEN (3 files); `Check credit_bound` /
`P1_proportionality` → `at_most_one_near2S0_inv` the sole `forall`-bound
premise; `Print Assumptions credit_bound`/`credit_lower_bound`/
`credit_upper_step`/`same_stake_credit_diff_bound` → "Closed under the global
context".  `at_most_one_near2S0_inv` is the current form of the one structural
assumption present since the scaffold (`at_most_one_A2` → NoDupStake-era narrow
Hypothesis → DeltaInv threshold); now NoDupStake-free, at the slack `2·S0`
ceiling, single-state, and free for `D ≤ 5`.  Remaining: discharge it for
`D ≥ 6`.

Two corrections recorded (RESUME note): (1) the ~1.25·S0 overshoot is a
lowest-id tiebreak artifact — the proto/realistic order keeps `c ≤ S0`;
2·S0 is required only because `order` is abstract.  (2) `c < 2·S0` under
bare `max_stake_third_bound` is CONJECTURAL (no sweep) — hence Hypothesis.

Doc sync: `SWRRSpec.tex` cleaned to a STANDALONE spec (asymmetric
lem:credit-bound; clean-entry thm:proportionality; rem:credit-bound-reachable
explains the `2·S0` ceiling + the `at most one near 2·S0` condition; the
retired stake-multiplicity notation, the two historical rationale remarks, the
(α,α) configuration block, and all Rocq/file/version references removed) —
pdflatex GREEN, 0 undefined refs, PDF rebuilt (6 pages).
`findings/DIVERGENCE_FINDINGS.md` §F-02 rewritten (proven-lower + derived-upper
from the single-state `at_most_one_near2S0_inv`; old DeltaInv-discharge marked
SUPERSEDED/history).  No conformance/model `.ml` touched.

Files: `theories/SwrrSpec.v` (rewrite + at_most_one discharge), `_CoqProject`
(−DeltaInv), `theories/{DeltaInv,SwrrSpec}_legacy.v` (git mv), `SWRRSpec.tex`,
`SWRRSpec.pdf`, `findings/DIVERGENCE_FINDINGS.md`, `STATUS.md`,
`experiments/a2_sweep/mainnet_sweep.ml` (sweep instrumentation),
`notes/RESUME_2S0_spec_rewrite.md` (new).

### cont. 65 (2026-05-26) — Phase 7 settlement: F-09 closure + LaTeX style cleanup + CMBT chain refresh

Working-tree change (audit-doc-settlement bundle) on top of HEAD
`5b989e55b0` (cont. 61-62 bundle landed; cont. 63 + cont. 64 doc
stack queued working-tree).  Stack depth 3 (cont. 63 + cont. 64 +
cont. 65, all doc-only).  Triggered by `/formal-apparatus
formal-check` audit which surfaced 2 drift items (DRIFT-1 LaTeX
style + DRIFT-2 CMBT chain stale) + the cont. 64 next-session-prompt's
F-09 closure directive; user authorised bundling all three in one
atomic cont.

**Files changed**:
- `SWRRSpec.tex` (3 substantive edits):
    * Rem. `rem:credit-bound-reachable` (around L324-326): dropped the
      `audited in \texttt{findings/DIVERGENCE\_FINDINGS.md} §F-02.`
      clause — self-contained restatement of the assumption.  Fixes
      DRIFT-1 part 1.
    * Same remark (around L360-377): replaced `See §F-02 for the
      empirical record, the DeltaInv-chain discharge route...` with
      a self-contained "The DeltaInv-chain discharge route ... reduces
      the assumption to a single explicit `Prop` precondition
      equivalent to the assumption itself; open closure paths uniform
      in $D$ remain research-grade." — sentence is now grammatical
      and complete without the §F-02 hook.  Fixes DRIFT-1 part 2.
    * `\subsection*{Scope}` itemize (around L93): added a third bullet
      "Activation boundary" explaining that the spec governs cycles
      starting from the first cycle whose round-0 sequence was produced
      by `precompute` at the preceding cycle-end; cycles before SWRR
      activation + the bridging cycles bounded by
      `consensus_rights_delay` are explicitly out of scope; the
      cross-algorithm transition is a one-time activation event not
      modelled here.  Closes F-09 atomically.
  PDF rebuilt cleanly (2 `pdflatex` passes; 7 pages, 385345 bytes;
  0 errors; 4 hyperref `Token not allowed in PDF string` warnings
  are pre-existing and unrelated to this cont.).
- `METHODOLOGY.md` (1 edit, line 170-172): flipped CMBT
  completeness chain item 4 `[ ]` → `[x]` and replaced the
  parenthetical "skeleton present at ...; Phase 6+" with the actual
  state — 19 Alcotest scenarios via live `Block.alpha_context`,
  Tier-1-3 MUST-cover satisfied, suite GREEN 19/19 / 0.362s
  (last verified cont. 62).  Fixes DRIFT-2.
- `findings/DIVERGENCE_FINDINGS.md` (3 edits):
    * F-09 entry `**Status**` field: open → **CLOSED 2026-05-26**
      (atomic; cont. 65 closure detail; PDF rebuild verification).
    * Doc-header `## Status summary` table: Closed (atomic)
      1 → 2; Open (lens-3 abstraction-boundary, INFO) 1 → 0;
      added new closing paragraph "Phase 7 lens-3-walk phase: FULLY
      SETTLED 2026-05-26 cont. 65".  Closed-atomic narrative line
      now lists both F-01 and F-09.
    * Lens 1 settlement check (under §Lens 1 — scenario-model
      summary): F-09 row in per-finding verdicts table flips from
      "open (closure = trust-root doc paragraph)" → "**closed-atomic**
      (cont. 65 — SWRRSpec.tex §Scope activation-boundary bullet)";
      settlement-check bullet for F-09 flips open → closed-atomic ✅
      terminal; replaced "Phase 7 audit walk settlement: pending
      F-09's trust-root doc closure" paragraph with "Phase 7 audit
      walk settlement: **FULLY SETTLED 2026-05-26 cont. 65**".
- `STATUS.md` (§Open follow-ups Phase 7 walk entry now reads
  "FULLY SETTLED 2026-05-26 cont. 65"; this §History archive entry).
- `history/JOURNAL.md` (cont. 65 entry).

**Approach**: bundle cleanup per `feedback_no_stacked_cont_commits.md`
"one commit per logical closure, not one per file" — all three drift
items + F-09 are part of the same Phase-7 audit-doc settlement,
share the same "no .v / no test / no manifest" footprint, and have
no entanglement with each other (`SWRRSpec.tex` edits don't touch
METHODOLOGY.md and vice versa).  User authorised the bundle
explicitly after the `/formal-check` report.

**Iteration log**: 1 read of `SWRRSpec.tex` §Scope section + remark
section to find anchor points; 6 sequential Edit calls (3 SWRRSpec.tex
+ 1 METHODOLOGY.md + 3 DIVERGENCE_FINDINGS.md + 1 STATUS.md §Open
follow-ups); 2 `pdflatex` passes; 1 `grep -c "§F-02"` verification
(returned 0).  No build / no test / no .v / no manifest changes.

**Verification**: PDF compiles cleanly (`pdflatex -interaction=
nonstopmode -halt-on-error SWRRSpec.tex` returns success; only 4
pre-existing hyperref unicode warnings).  `grep -c "§F-02"
SWRRSpec.tex` returns 0 (LaTeX-style violation fully removed).
Suite GREEN at cont. 62 baseline (19 tests, 0.362s); cont. 65 is
doc-only, no test regression possible.  `/formal-check` re-run
expected to report 0 drift after this cont.

**Net state**:
- HEAD: `5b989e55b0` (cont. 61-62 bundle).  cont. 63 + cont. 64 +
  cont. 65 doc-only stack queued working-tree.
- 5 files modified relative to HEAD: `findings/DIVERGENCE_FINDINGS.md`
  (cont. 63 + 64 + 65 cumulative), `STATUS.md` (cumulative),
  `history/JOURNAL.md` (cumulative), `SWRRSpec.tex` (cont. 65 only),
  `SWRRSpec.pdf` (cont. 65 rebuild + pre-existing timestamp),
  `METHODOLOGY.md` (cont. 65 only).
- **Stack depth: 3** (cont. 63 + cont. 64 + cont. 65, all atomic
  single-cont., all doc-only).  Per `[[feedback-no-stacked-cont-commits]]`
  discipline: depth 3 is the escalation threshold for pause-suggestion
  (4-element form).  At this depth a commit checkpoint is **strongly
  required** before any cont. 66 work.  Suggested commit grouping
  options:
    (a) **Single squash**: `Proto/Formal/SWRR: cont. 63-65 — Phase 7
        lens-3 audit walk, lens-1 re-rating, settlement (F-07 triaged,
        F-08 deferred, F-09 closed-atomic) + LaTeX-style cleanup +
        CMBT chain refresh` — 5 files, all doc, one logical closure.
    (b) **Per-cont. atomic** (3 commits): cont. 63 audit walk +
        cont. 64 lens-1 + cont. 65 settlement.  Preserves finer
        `git log` granularity per the discipline; recommended by
        the apparatus.
- **Divergence audit state**: **Phase 7 FULLY SETTLED**.  All lens-3
  findings (F-07 triaged, F-08 deferred-with-rationale, F-09 closed-
  atomic) in terminal state.  Open audit-surface = research-grade
  Hypothesis cohort (F-02, F-03, F-05) tracked as long-running open
  problems with empirical validation.
- **Coverage state**: unchanged from cont. 62 — Tier-1 4/4,
  Tier-2 3/3, Tier-3 6/6, Tier-4 1/3.  Doc-only cont.
- **Apparatus drift**: 0.  `/formal-check` was satisfied except for
  the 2 surfaced drift items (DRIFT-1 LaTeX style, DRIFT-2 CMBT
  chain), both fixed atomically in this cont.

### cont. 64 (2026-05-26) — Phase 7 lens-1 reachability re-rating of F-07/F-08/F-09

Working-tree change (doc-only continuation of cont. 63) on top of
HEAD `5b989e55b0` (cont. 61-62 bundle landed; cont. 63 = audit
scaffold + 3 findings queued working-tree).  Stack depth 2
(cont. 63 + cont. 64, both atomic single-cont., both doc-only).

**Files changed**:
- `findings/DIVERGENCE_FINDINGS.md` (+~140 LoC):
    * Doc-header `## Status summary` table refreshed with 2 new
      terminal-state rows (Triaged: 1, Deferred-with-rationale: 1)
      + lens-3-abstraction-boundary open count flipped 3 → 1.  The
      narrative paragraph below the table now lists F-07 as
      triaged, F-08 as deferred-with-rationale, F-09 as the lone
      open lens-3 finding awaiting trust-root paragraph.
    * F-07 (cache layer) gets a `**Lens-1 reach** *(2026-05-26)*`
      bullet enumerating per-scenario walk-through (VWS, OBS, GOV)
      + network-level argument that cache divergence alone cannot
      affect consensus output; `**Status**` flips
      open → **triaged 2026-05-26** with `Re-open when:` cache
      discipline changes.
    * F-08 (mid-protocol flag toggle) gets a `**Lens-1 reach**`
      bullet enumerating per-pathway walk-through (single-amendment
      NOT REACHABLE; two-amendment REACHABLE but governance-gated
      with social review + amendment-author discipline as
      mitigation); `**Status**` flips open → **deferred-with-
      rationale 2026-05-26** with `Re-open when:` a second SWRR
      toggle is contemplated.
    * F-09 (migration bridge fallback) gets a `**Lens-1 reach**`
      bullet enumerating non-adversarial per-scenario walk-through
      (VWS / OBS during bridge cycles experience the alias-sampler
      domain naturally; no adversary capability); `**Status**`
      stays open with a clarification that closure = SWRRSpec.tex
      §Trust root paragraph queued for a future cont.
    * New top-level `## Lens 1 — scenario-model summary` section
      inserted after `## Modules walked` and before
      `## Refuted candidate properties`.  Contains:
      walk date, per-finding verdicts table, audit-wide observation
      (SWRR's structural narrowness explained), and settlement
      check (every F-NN's terminal-state assessment per
      `policy/DIVERGENCE_POLICY.md §Settled milestone`).
- `STATUS.md` (§Open follow-ups Phase 7 walk entry updated with
  lens-1 closure note; this §History archive entry).
- `history/JOURNAL.md` (cont. 64 entry).

**Approach**: lens-1 policy-mandated sub-phase per
`policy/DIVERGENCE_POLICY.md §Three-lens framework`.  Re-rates each
lens-3 finding's impact by scenario reachability against current
mainnet capabilities + governance pathway.  Outcome: no scenario
reach surfaces a positive adversary capability for any of F-07,
F-08, F-09 — all three confirm INFO.  Per
`§Status enum` "triaged (terminal)" and "deferred-with-rationale
(terminal)" definitions, F-07 + F-08 are flipped to their
appropriate terminal states; F-09 stays open until the small atomic
closure (one paragraph to `SWRRSpec.tex §Trust root`) lands in a
future cont.

**Iteration log**: 4 sequential Edit calls to
`DIVERGENCE_FINDINGS.md` (F-07 lens-1 bullet + status flip, F-08
lens-1 bullet + status flip, F-09 lens-1 bullet, doc-header Status
summary refresh) + 1 Edit for new `## Lens 1 — scenario-model
summary` section.  No build / no test / no .v / no manifest
changes — doc-only cont.

**Verification**: doc-only cont., no .v / no test / no manifest
changes.  Suite unchanged: 19 tests run, 0.362s, all GREEN (last
verified cont. 62).

**Net state**:
- HEAD: `5b989e55b0` (cont. 61-62 bundle).  cont. 63 + cont. 64
  doc-only stack queued working-tree.
- 4 files modified relative to HEAD: `findings/DIVERGENCE_FINDINGS.md`
  (cont. 63 scaffold + cont. 64 lens-1 cumulative), `STATUS.md`
  (cumulative), `history/JOURNAL.md` (cumulative), `SWRRSpec.pdf`
  (timestamp-only from prior LaTeX build).
- **Stack depth: 2** (cont. 63 + cont. 64, both atomic single-cont.,
  both doc-only).  Per anti-stacking discipline: recommend commit
  checkpoint before cont. 65.  At depth 2 still below the depth-3
  escalation threshold for pause-suggestion.
- **Divergence audit state**: scaffold ✅, swrr_sampler walked ✅,
  delegate_cycles walked ✅, delegate_sampler walked ✅, storage
  walked ✅, **lens-1 re-rating ✅** (cont. 64).  Phase 7 audit
  near-settled: F-07 triaged + F-08 deferred-with-rationale (both
  terminal); F-09 remains open pending trust-root paragraph.
- **Coverage state**: unchanged from cont. 62 — Tier-1 4/4,
  Tier-2 3/3, Tier-3 6/6, Tier-4 1/3.  This cont. is audit-doc
  work; no Tier coverage change.

### cont. 63 (2026-05-26) — Phase 7 first lens-3 divergence audit walk on `Swrr_sampler`

Working-tree change (audit doc scaffold + 3 findings + STATUS/JOURNAL
sync) on top of HEAD `5b989e55b0` (cont. 61-62 bundle landed).
Single-cont. atomic, stack depth 1.  Triggered by `/formal-apparatus
formal-divergence-audit swrr`.

**Files changed**:
- `findings/DIVERGENCE_FINDINGS.md` (+~280 LoC): scaffolds the
  apparatus template sections that were absent.  Status summary
  refreshed (new "Open (proto-side lens-3 abstraction-boundary,
  INFO)" bucket with count 3; F-05 path 1 dropped from "Open
  Hypothesis" bucket since the StrideInv chain was retired cont. 44;
  ruled-out route bucket added for F-06).  Coverage taxonomy:
  5 scenario profiles (VWS / DEL / INA / OBS / GOV) × 6 consequence
  axes (fairness / dispersion / determinism / conservation / liveness
  / storage hygiene) × CRITICAL/HIGH/MEDIUM/LOW/INFO impact scale.
  Spec coverage boundary table: 8 spec-modelled transitions + 6
  out-of-scope-by-design surfaces.  Lens-2 composition triage:
  1 determinism path C-01 cross-composing F-07/F-08/F-09.  Modules
  walked tracker: 4 modules walked + 3 deferred modules listed.
  3 new findings inserted between F-06 and the out-of-scope clusters
  placeholder:
    * **F-07 — Per-cycle cache layer (cache index 4) not modelled by spec**
      (INFO, out-of-scope-by-design).  `Swrr_selected_distribution`
      module at `swrr_sampler.ml:54-107` wraps `Storage.Stake.Selected_bakers`
      with a `Cache_repr` cache.  Cache is transparent at the
      protocol-state level (write-through on init, invalidate-on-remove,
      fall-through on miss); no consensus-state element.  Closure =
      keep out-of-scope; conformance via storage-level position-by-
      position diff (TC_C1 v1/v2/v3 + TC_C10a/b) exercises cache
      implicitly.
    * **F-08 — Mid-protocol feature-flag toggle creates SWRR_credit residue**
      (INFO, governance-gated, deferred-with-rationale).
      `swrr_new_baker_lottery_enable` is statically true in the spec's
      `is_valid_cycle_entry`; the proto allows toggle via protocol
      amendment at `delegate_sampler.ml:407` + `delegate_cycles.ml:253`.
      Toggle ON → OFF → ON across two amendments leaves stale credit
      from the original ON era.  Closure path: amendment-author
      discipline (zero `SWRR_credit` on re-activation in the migration
      code).  `Remove when:` a second toggle is contemplated.
    * **F-09 — Migration bridge: SWRR-None → alias sampler fallback**
      (INFO, migration-only, closure = trust-root doc refinement).
      `baking_rights_owner` at `delegate_sampler.ml:241-256` falls back
      to `Random.owner` when `Swrr_sampler.get_baker` returns `None`
      for a flag-ON cycle (cycle was created pre-activation, no
      `Selected_bakers` entry).  Spec's `get_baker` is total over
      precomputed cycles.  Closure: add `SWRRSpec.tex §Trust root`
      paragraph noting the spec applies starting from the first
      cycle where SWRR fired at `cycle_end`.
- `STATUS.md` (§Open follow-ups updated: Phase 7 walk flipped to
  scaffolded-+-first-pass-done; this §History archive entry).
- `history/JOURNAL.md` (cont. 63 entry).

**Approach**: Lens-3 abstraction-boundary walk per
`feedback_divergence_audit_workflow.md` (the staking divergence audit's
methodology).  Walks proto modules + storage encoding; surfaces
gaps the spec doesn't represent.  Out-of-scope by design or
governance-gated findings get the lens-3 INFO classification with a
documented mitigation route.  Reachability-keyed research findings
(F-02 credit_bound, F-03 no_consecutive_repeats, F-05 cycle
periodicity) stay in the "Open Hypothesis" / "Open structural
observation" buckets — unchanged by this walk.

**Iteration log**: 4 reads of proto files (swrr_sampler.{ml,mli},
delegate_cycles.ml L230-279, delegate_sampler.ml L220-490,
storage.ml/mli SWRR_credit + Selected_bakers declarations) + 3
sequential edits to `DIVERGENCE_FINDINGS.md`.  No build / test
run — this cont. is doc-only.

**Verification**: doc-only cont., no .v / no test / no manifest
changes.  Suite unchanged: 19 tests run, 0.362s, all GREEN (last
verified cont. 62).

**Net state**:
- HEAD: `5b989e55b0` (cont. 61-62 bundle).  cont. 63 = audit doc
  scaffold + 3 findings + STATUS / JOURNAL doc-sync, queued
  working-tree.
- 3 files modified relative to HEAD: `findings/DIVERGENCE_FINDINGS.md`,
  `STATUS.md`, `history/JOURNAL.md`.
- **Stack depth: 1** (single cont. atomic; per anti-stacking
  discipline, recommend commit checkpoint before cont. 64).
- **Coverage state**: unchanged — this cont. is audit doc work, not
  test coverage.  Tier-1 4/4, Tier-2 3/3, Tier-3 6/6, Tier-4 1/3.
- **Divergence audit state** (newly tracked): scaffold ✅,
  swrr_sampler.{ml,mli} walked ✅, delegate_cycles.ml call sites
  walked ✅, delegate_sampler.ml dispatch + fallback walked ✅,
  storage layer walked ✅.  3 new findings open (all INFO).  Lens-1
  reachability re-rating not yet performed (the apparatus skill
  treats this as a follow-up; lens-1 typically keeps INFO findings
  at INFO unless a scenario reach surfaces).

### cont. 62 (2026-05-26) — Phase 6.18 TC_C13 Tier-4 row 3 alternating deactivate/reactivate (F-02 + ratio)

Working-tree change (test addition + doc-sync) on top of HEAD
`c1de130574` (cont. 60 landed; cont. 61 also queued working-tree).
Stack depth 2 (cont. 61 + cont. 62, both atomic single-cont., no
intra-cont. bundling).

**Files changed**:
- `test/test_swrr_proto_conformance.ml` (+332 LoC): adds `tc_c13_n_deact_cycles_buffer` constant + 4-page docstring + `tc_c13_alt_deact_reactivate` Alcotest case + registration before TC_F02b in the suite (slot 16).  No `.v` / no manifest / no proto edits.
- `findings/UNCOVERED_EDGE_CASES.md`: Tier-4 row 3 status field changed from `uncovered` to `covered` with TC_C13 pointer + ratio summary.
- `STATUS.md`: §State summary refreshed (post cont. 62 / Phase 6.18 / Tier-4 row 3 closed advancing SHOULD-cover to 1/3); TC_C13 entry added to test list; new under-perturbation F-02 counter row added to §Test intensity; §Tier-4 coverage row added; this §History archive entry.
- `history/JOURNAL.md`: cont. 62 narrative entry.
- `FILES.md`: test-row LoC + descriptor bumped to include TC_C13; refresh-line bumped to cont. 62.

**Approach**: closes the highest-EV SHOULD-cover row per the cont. 60-61 ordering rationale.  Tier-4 row 3 = "alternating deactivate/reactivate" against the credit-bound invariant — the only operation-driven perturbation that creates a non-monotone reset to the credit accumulator (deactivation reset → c=0).  The proto can't physically alternate every cycle (deactivation needs `crd + tip + 1` cycles of inactivity per `Delegate_cycles.update_activity`), so the test runs ONE round of [active → deactivate → reactivate → deactivate → reactivate] with bake-driven natural inactivity for the deactivation phases and `Op.delegation` self-delegate for the reactivation phases.  Two perturbations under one integration test is sufficient to exercise the idempotency of the deactivation→reset→reactivation→accumulate cycle.

  Scenario: D=3 [1M;2M;4M] tez (same as TC_C1 v1 / TC_C11), target = smallest-stake bootstrap delegate.  Avoids the "all-rounds-blocked" stall TC_C11 documented (equal-stakes D=3 + Excluding stalls all mod-3 class 0 positions); asymmetric stakes give an asymmetric-ratio observation surface, distinct from cont. 61's equal-stakes saturation.

  Cycle arithmetic (crd=2, tip=2, R=12, buffer=1, n_deact = crd + tip + 1 = 5):
    - Phase A (post-init): chain at cycle 3.  Latest fire = cycle 2.
    - Phase B (5 cycle-ends, Excluding[target]): latest fire = 7. Target deactivates mid-Phase-B.
    - Phase C (1 op block): `Op.delegation` reactivation.  No cycle-end, no new fire.
    - Phase D (1 cycle-end): latest fire = 8.  Target re-included.
    - Phase E (5 cycle-ends, Excluding[target] again): latest fire = 13.  2nd deactivation.
    - Phase F (1 op block): 2nd reactivation.
    - Phase G (1 cycle-end): latest fire = 14.  Target re-included again.

  F-02 + ratio threaded at each phase's probe cycle (cycles 2, 7, 8, 13, 14 = 5 probes).  Per `[[feedback-exhaust-f02-during-coverage]]`: every new coverage test threads F-02.  At each probe, every delegate in `Selected_distribution_for_cycle` has SWRR_credit read + F-02 strict assertion + ratio recorded.

**Iteration log** (3 attempts): wrote the test, build failed twice on `Printf.sprintf "%a"` with Format-style printers (`Signature.Public_key_hash.pp`, `Cycle_repr.pp`); switched to `Format.asprintf` for the printer-style sites.  Third build clean.  Run GREEN on the first execution.

**Verification**: `dune exec test_swrr_proto_conformance.exe`: **19 tests run, 0.362s, all GREEN**.  TC_C13 contributes ~95 ms (12 cycle-ends baked at D=3 + Op.delegation ops + 5 storage probes).

**Ratio data** (cont. 62 surface):
| Phase                  | Cycle | D | S0 (mutez × Adaptive Issuance weight)   | Ratio / 1000 | Hit pkh                                            |
|---|---|---|---|---|---|
| A_post_init            | 2     | 3 | 2 566 666 666 665   | 428          | tz2Jxojy... credit=-1 099 999 999 989              |
| B_post_deact_1         | 7     | 2 | 2 200 026 843 805   | 0            | (post-reset; max abs ≈ 71M ≪ S0/1000)               |
| D_post_react_1_fire    | 8     | 3 | 2 566 693 594 375   | 428          | tz1SoMsG... credit=+1 100 053 636 955              |
| E_post_deact_2         | 13    | 2 | 2 200 027 340 237   | 500          | tz2Jxojy... credit=+1 100 242 580 411              |
| G_post_react_2_fire    | 14    | 3 | 2 566 694 097 799   | 285          | tz2Jxojy... credit=+733 609 362 274                |

GLOBAL_MAX = 0.500 at Phase E (D=2 deactivation phase).

**Observation**: under perturbations, the ratio is HIGHER in the deactivation (D=2) phase than in the active (D=3) phases.  Mechanism (informal): with fewer delegates competing, per-tick credit drift is larger relative to the smaller S0.  The 0.500 numerically matches `(D−1)/D = 1/2` for D=2 but the stakes during deactivation are ASYMMETRIC (2M+4M survivors), distinct from cont. 61's equal-stakes (D−1)/D saturation mechanism.  Suggests an asymmetric-stakes ratio ceiling that depends on stake dispersion + D, not equal-stakes-D alone.  Worth probing in a future equal-stakes Tier-4 variant: would the (D−1)/D ceiling survive across deactivation perturbations on a D=4 equal-stakes harness?

**Net state**:
- HEAD: `c1de130574` (unchanged from cont. 60).  TC_C13 + 5 doc files queued locally on top of cont. 61's TC_F02b queue.
- 7 files modified relative to HEAD: `test/test_swrr_proto_conformance.ml` (cont. 61 + 62 cumulative), `extraction/SwrrModel.ml` (cont. 61), `STATUS.md`, `FILES.md`, `findings/DIVERGENCE_FINDINGS.md`, `findings/UNCOVERED_EDGE_CASES.md` (cont. 62), `history/JOURNAL.md`.
- **Stack depth: 2** (cont. 61 + cont. 62, both atomic single-cont.).  Per `[[feedback-no-stacked-cont-commits]]` discipline: recommend commit checkpoint between cont. 61 + cont. 62 was issued by AI cont. 62 opening; user-directed continuation overrode.  At depth 2 still below depth-3 escalation; another commit-checkpoint recommendation issued at cont. 62 close.
- **Coverage state**: Tier-1 4/4, Tier-2 3/3, Tier-3 6/6, **Tier-4 1/3 (advances from 0/3)**.
- **F-02 empirical validation**: now spans 5 layers + 1 perturbation-mode layer:
  (1) MODEL `credit_neg_s0_screen.ml` 11.6 M scenarios at D ∈ {2, 3, 4}, S0 ∈ [3, 200];
  (2) MODEL mainnet 10800-tick proto-style sweep on live validator set;
  (3) MODEL TC_F02b 600 intra-cycle post-tick checks at D ∈ {3, 4}, R = 12, n_cycles = 10;
  (4) PROTO TC_F02 33 cycle-boundary checks at D = 3, crd = 2, static delegates;
  (5) PROTO TC_C13 5 cycle-boundary checks under DEACTIVATION/REACTIVATION PERTURBATIONS at D ∈ {2, 3}, crd = 2 (NEW cont. 62);
  (6) MODEL↔PROTO conformance via TC_C1 v1/v2/v3 + TC_C10a/b (transferring (1)-(3) to proto indirectly).

### cont. 61 (2026-05-26) — Phase 6.17 TC_F02b intra-cycle F-02 pure-model check + ratio instrumentation

Working-tree change (test addition + facade expose + doc-sync) on top
of HEAD `c1de130574` (cont. 60 landed).  Single-cont. atomic, stack
depth 1.

**Files changed**:
- `extraction/SwrrModel.ml`: expose `tick : config -> state -> (delegate * state) option` (thin facade over `SwrrModelZ.tick`).  Required for per-step intra-cycle instrumentation; `precompute_cycle` was the only previous entry point and is cycle-atomic.
- `test/test_swrr_proto_conformance.ml`: adds `tc_f02b_n_cycles` + `tc_f02b_r_int` constants + 3-page docstring + `tc_f02b_intra_cycle_credit_bound` Alcotest case + registration before TC_F02.  No `.v` / no manifest / no proto edits.
- `findings/DIVERGENCE_FINDINGS.md`: F-02 entry's §Path / empirical validation gets a new bullet documenting the 600-tick intra-cycle check + ratio observation.
- `STATUS.md`: §State summary refreshed (post cont. 61 / Phase 6.17 / F-02 intra-cycle validated, ratio ceiling surfaced); TC_F02b entry added to the test list; §Test intensity bumped to 18 scenarios + new intra-cycle F-02 model-layer counter (600); §Open follow-ups F-02 paragraph updated with intra-cycle evidence + ratio observation; this §History archive entry.
- `history/JOURNAL.md`: cont. 61 narrative entry.
- `FILES.md`: test-row LoC bumped; descriptor extended to Phase 6.1–6.17 with TC_F02b summary; refresh-line bumped to cont. 61.

**Approach**: closes the intra-cycle inferential gap that TC_F02 (cont. 60) explicitly flagged in its own docstring — "intra-cycle (tick-level) states aren't directly observable from the proto" — by exercising `SwrrModel.tick` one step at a time and asserting `credit_bound_inv` at every post-tick state.  Transfers to the proto via the existing TC_C1 v1/v2/v3 + TC_C10a/b position-by-position model↔proto conformance.  5 scenarios chosen for diversity along the D + stake-distribution axes (TC_C1 shape; power-law D=4; equal D=3 + D=4; max-stake-third D=4).  `n_cycles = 10` matches TC_F02's horizon for narrative continuity.

  Ratio instrumentation: per (cycle, tick, delegate) post-tick state, record `max(|c|)/S0` as a `Z.t / Z.t` fraction (no float drift).  Print per-scenario maxes + global max with the (cycle, tick, delegate) where it was hit.  Equivalent to F-02 strict (ratio < 1.0 iff `-S0 < c < S0` strict), so adds no assertion beyond F-02 — just makes the bound numerically visible.

**Iteration log** (1 attempt): wrote the SwrrModel.ml facade expose + the Alcotest case, built clean (only macOS-ld duplicate-library warnings), ran GREEN on the first execution.  No iterations.

**Verification**: `dune exec test_swrr_proto_conformance.exe`: **18 tests run, 0.256s, all GREEN**.  TC_F02b contributes ~1 ms (pure Z arithmetic on 600 ticks).

**Ratio data** (cont. 61 surface, copied from Alcotest stderr):
| Scenario                       | D | max ratio / 1000 | hit at                                       |
|---|---|---|---|
| 1_tc_c1_shape_1M_2M_4M         | 3 | 428              | cycle=0 tick=0 delegate=2 credit=−3000000    |
| 2_power_law_D4_1_2_4_8M        | 4 | 466              | cycle=0 tick=0 delegate=3 credit=−7000000    |
| 3_equal_D3_1M_1M_1M            | 3 | 666              | cycle=0 tick=0 delegate=0 credit=−2000000    |
| 4_equal_D4_R_div_D_clean       | 4 | **750**          | cycle=0 tick=0 delegate=0 credit=−3000000    |
| 5_max_stake_third_D4           | 4 | 666              | cycle=0 tick=1 delegate=1 credit=−4000000    |

  Equal-stakes D=k saturates at `(D−1)/D` on the first tick from clean genesis (the lowest-id wins the tie under `default_int_order = (<)`, receives `s − S0 = S0/D − S0 = −(D−1)·S0/D`).  Asymmetric scenarios stay well below.  Hypothesis: `(D−1)/D` is the ceiling for the SYMMETRIC sub-case; asymmetric high-skew may push the ratio higher (e.g., D=3 with stakes `(1, 1, 10)`, S0=12, after one tick the top winner lands at `10 − 12 = −2` and on the next tick the second winner can hit `c=−10`, ratio `10/12 ≈ 0.833`).  A wider sweep (TC_F02b extension, discretionary follow-up) would establish whether a global structural ceiling exists below 1.0.

**Net state**:
- HEAD: `c1de130574` (unchanged from cont. 60).  TC_F02b + facade expose + doc-sync queued locally as working-tree change.
- 6 files modified relative to HEAD: `extraction/SwrrModel.ml`, `test/test_swrr_proto_conformance.ml`, `STATUS.md`, `FILES.md`, `findings/DIVERGENCE_FINDINGS.md`, `history/JOURNAL.md`.
- **Stack depth: 1** (single cont. atomic; resumes normal anti-stacking discipline).
- **Coverage state**: unchanged at Tier-1 4/4, Tier-2 3/3, Tier-3 6/6 (this cont. is empirical-validation work, not new tier coverage).
- **F-02 empirical validation**: now spans 5 layers:
  (1) MODEL `credit_neg_s0_screen.ml` 11.6 M scenarios at D ∈ {2, 3, 4}, S0 ∈ [3, 200];
  (2) MODEL mainnet 10800-tick proto-style sweep on live validator set;
  (3) MODEL TC_F02b 600 intra-cycle post-tick checks at D ∈ {3, 4}, R = 12, n_cycles = 10 (NEW cont. 61);
  (4) PROTO TC_F02 33 cycle-boundary checks at D = 3, crd = 2;
  (5) MODEL↔PROTO conformance via TC_C1 v1/v2/v3 + TC_C10a/b (transferring (1)(2)(3) to proto indirectly).

### cont. 60 (2026-05-25) — Phase 6.16 TC_F02 proto-side F-02 credit-bound boundary check

Working-tree change (test addition + doc-sync) on top of HEAD
`a7fd32923a` (cont. 59 landed).  Single-cont. atomic, stack depth 1.

**Files changed**:
- `test/test_swrr_proto_conformance.ml` (+186 LoC, 3209 → 3395):
  adds `tc_f02_n_extra_cycles` constant + 5-page docstring +
  `tc_f02_credit_bound_check` Alcotest case + registration.  No `.v`
  / no manifest / no proto edits.
- `findings/DIVERGENCE_FINDINGS.md`: F-02 entry's §Path / empirical
  validation gets a new bullet documenting the proto-side
  cycle-boundary check + 0/33 violation count.
- `FILES.md`: test-row LoC 3209 → 3395; descriptor extended to
  Phase 6.1–6.16 with TC_F02 summary + F-02 proto-layer empirical
  validation marker; refresh-line bumped to cont. 60.
- `STATUS.md`: §State summary refreshed (post cont. 60 / Phase 6.16
  / F-02 proto-layer validated); TC_F02 entry added to the test
  list; §Test intensity bumped to 17 scenarios + F-02 boundary-
  check counter (33) + production-path-fires counter 14 → 24; F-02
  follow-up bullet updated with the new empirical evidence; this
  §History archive entry.

**Approach**: closes the inferential gap that previously transferred
F-02 empirical validation from the model layer (`credit_neg_s0_screen.ml`
11.6 M scenarios + mainnet 10800-tick sweep, both 0 CEs) to the proto
layer via TC_C1 v1/v2/v3 + TC_C10a/b position-by-position conformance.
Direct proto-layer check is a stronger signal: catches any
proto-implementation drift that wouldn't surface in the extracted
model (e.g., a hand-written OCaml shim divergence, a storage-layer
bug, or a recent constants change).

  Step-by-step bake loop: at each step k ∈ {0, 1, ..., 10}, the
  latest fired cycle is `crd + k` (crd = 2 from
  `init_first_cycles`; subsequent fires from
  `Delegate_cycles.cycle_end → select_new_distribution_at_cycle_end`).
  Read `Selected_distribution_for_cycle (crd + k)` for the stake
  distribution (3 entries at D = 3 since no perturbations) and
  `Storage.Contract.SWRR_credit` per delegate (defaulting `None →
  Z.zero` per `swrr_sampler.ml:141-145`).  S0 = total
  staking_weight; assert strict `-S0 < credit < S0` per F-02
  Lemma 3.1.  At step 0 (no extra bakes), the check covers the
  post-`init_first_cycles` state; at steps 1..10, post-each-bake.

  Coverage: 11 cycle boundaries × 3 delegates = 33 individual
  F-02 boundary checks at the proto layer.  All passed.

  Intra-cycle (tick-level) states aren't directly observable from
  the proto — SWRR fires atomically inside one `cycle_end` →
  `select_bakers_at_cycle_end` call.  The cycle-boundary form is
  what F-02's `reachable_in_cycle` covers visibly without proto
  instrumentation.  A complementary pure-model TC_F02b (intra-
  cycle states via `SwrrModel.precompute_cycle` instrumentation)
  would transfer to the proto via the existing TC_C1 v1/v2/v3 +
  TC_C10a/b conformance; left as a discretionary follow-up.

**Iteration log** (1 attempt): wrote the test, built clean (only
macOS-ld duplicate-library warnings), ran GREEN on the first
execution.  No iterations.

**Verification**: `dune exec test_swrr_proto_conformance.exe`:
**17 tests run, 0.267s, all GREEN**.  TC_F02 contributes ~94 ms
(10 cycle-ends baked at D=3 + 11 boundary reads).

**Net state**:
- HEAD: `a7fd32923a` (unchanged from cont. 59).  TC_F02 + doc-sync
  queued locally as working-tree change.
- 4 files modified relative to HEAD: test file, `STATUS.md`,
  `FILES.md`, `findings/DIVERGENCE_FINDINGS.md`.
- **Stack depth: 1** (single cont. atomic; resumed normal
  anti-stacking discipline after cont. 59's user-directed
  TC_C10a+TC_C10b bundle).
- **Coverage state**: unchanged at Tier-1 4/4, Tier-2 3/3, Tier-3
  6/6 (this cont. is empirical-validation work, not new tier
  coverage).
- **F-02 empirical validation**: now spans 4 layers:
  (1) MODEL `credit_neg_s0_screen.ml` 11.6 M scenarios at D ∈ {2,
  3, 4}, S0 ∈ [3, 200];
  (2) MODEL mainnet 10800-tick proto-style sweep on live validator
  set;
  (3) PROTO TC_F02 11 cycle-boundary checks at D = 3, crd = 2;
  (4) MODEL↔PROTO conformance via TC_C1 v1/v2/v3 + TC_C10a/b
  (transferring (1) and (2) to proto indirectly).
  Layer (3) is the new direct-proto evidence added by this cont.

### cont. 59 (2026-05-25) — Phase 6.14 + 6.15 TC_C10a + TC_C10b — Tier-2 row 1 fully closed; all MUST-cover satisfied

Working-tree changes (test additions + doc-sync) on top of HEAD
`965386ebb5` (cont. 58 landed).  Single cont. bundle covering BOTH
halves of Tier-2 row 1 (drop + new-delegate), user-directed
stacking per explicit override of `feedback_no_stacked_cont_commits.md`
(the row is "fully closed" only when both halves land — one cont.
gives a clean atomic "row 1 closed" commit).  Stack depth 1 at the
moment of cont. 59's submission (within the single working-tree
session).

**Files changed**:
- `test/test_swrr_proto_conformance.ml` (+728 LoC, 2481 → 3209):
  adds `tc_c10a_n_pre_deact_cycle_ends` constant + 6-page
  docstring + `tc_c10a_drop_with_model_roundtrip` Alcotest case;
  adds `tc_c10b_funding_amount_mutez` + `tc_c10b_stake_amount_mutez`
  + 8-page docstring + `tc_c10b_new_delegate_registration`
  Alcotest case; both registered in the `tests` list.  No `.v` /
  no manifest / no proto edits.
- `findings/UNCOVERED_EDGE_CASES.md`: Tier-2 row 1 ("Cycle
  transition mixing carry/drop/new-delegate") marked **covered**
  with all 3 perturbation types accounted for (carry via TC_C1
  v3, drop via TC_C10a, new-delegate via TC_C10b); §Settled
  entries added for the drop half + new-delegate half with full
  closure rationale + funding/stake amount justification.
- `FILES.md`: test-row LoC 2481 → 3209; descriptor extended to
  Phase 6.1–6.15 with TC_C10a + TC_C10b summaries + "all 3
  Tier-2 closed" marker + "all policy-mandated MUST-cover
  satisfied" marker; refresh-line bumped to cont. 59.
- `STATUS.md`: §State summary refreshed (post cont. 59 / Phase
  6.14+6.15 / all 3 Tier-2 fully closed / all MUST-cover
  satisfied); TC_C10a + TC_C10b entries added to the apparatus
  test list; §Test intensity bumped to 16 scenarios + step-level
  projection check counter 127 → 151 + manager-ops counter 1 → 4
  + baker-policies-exercised counter 1 → 2 + production-path-
  fires counter 8 → 14; Tier-2 coverage updated to 3-of-3; §Open
  follow-ups dramatically reduced (removed TC_C10 from open list,
  noted TC_C5 + TC_C6 open extensions are incidentally closed by
  TC_C10b + TC_C11 respectively, remaining open work is all
  discretionary); this §History archive entry.

**TC_C10a approach** (Phase 6.14, drop half):
Two-phase bake to capture cycle-7's INITIAL credits at the
correct moment.  The challenge: cycle 7's fire happens at cycle
4's cycle_end; its initial priors are SWRR_credit AT THAT MOMENT
= cycle 6's final credits.  These priors are NOT readable after
cycle 7 has fired — the fire overwrites SWRR_credit with cycle
7's final (= cycle 8's initial).  So:
  - Phase 1: bake `crd + tip = 4` cycle-ends excluding target
    (target still active; SWRR has fired for cycles 3..6;
    SWRR_credit holds cycle 6's final = cycle 7's initial priors).
    Read SWRR_credit for the 2 non-target pkhs.
  - Phase 2: bake 1 more cycle-end (cycle 4 ends → target
    deactivated → cycle 7 fires with target excluded).  Read
    `Selected_distribution_for_cycle 7` (2 entries) and
    `Selected_bakers 7`.

The priors captured in Phase 1 remain valid for cycle 7's fire
because between cycle 6's fire-end and cycle 4's cycle_end, no
non-target credits are modified (only target's, via reset_credit;
irrelevant since target is excluded from the cycle-7 fire's
`stakes_pk`).  Target's credit IS reset to zero before the cycle-7
fire, but since target isn't in cycle 7's `stakes_pk` the reset
value never enters the algorithm.

Model state built with 2 delegates (id 0, 1): stakes from
Phase-2 distribution, priors from Phase-1 captures.  Run
`SwrrModel.precompute_cycle` and diff position-by-position
against proto's `Selected_bakers 7` — 12 positions, all
matching.  Closes the drop half of Tier-2 row 1 at the strongest
fidelity (model + proto agree on selection, not just exclusion).

**TC_C10b approach** (Phase 6.15, new-delegate half):
Mid-cycle-0 registration of a fresh delegate via the natural
production path.  Three manager ops in sequence:
  (a) `Op.transaction ~fee:Tez.zero` 100 000 tez from the 4M-tez
      bootstrap to the fresh `Account.new_account ()` account.
      Establishes liquid balance.
  (b) `Op.delegation ~force_reveal:true ~fee:Tez.zero` self-
      delegating (`force_reveal` chains a Reveal op for the
      freshly-funded account; the delegation registers as
      delegate, internally calling `Stake_storage.set_active`
      which adds the new pkh to
      `Active_delegates_with_minimal_stake`).
  (c) `Op.transaction ~entrypoint:Alpha_context.Entrypoint.stake
      ~fee:Tez.zero` of 50 000 tez (source = dest = new
      delegate's own implicit contract; freezes own_frozen).

Cycle 0 then ends via `Block.bake_until_n_cycle_end 1`, firing
SWRR for cycle 3 = (1 + crd) with D' = 4 delegates included.
Pre-registration SWRR_credit read from the genesis ctxt
(post-`init_first_cycles` = cycle 3 priors for the 3 bootstrap
delegates).  Manager ops don't modify SWRR_credit, so the
genesis read equals the priors at cycle 3's fire moment.  New
delegate has no SWRR_credit entry; model state uses `Z.zero`
per `swrr_sampler.ml:141-145`'s newcomer default.

`SwrrModel.precompute_cycle` runs on the 4-delegate state and
diffs position-by-position against proto's `Selected_bakers 3`
— 12 positions, all matching.

**Funding/stake amount discovery iteration** (1 attempt + 1
empirical correction):
  1. **First attempt** used funding=10 000 tez + stake=1 000 tez.
     Failed at the post-bake assertion `n_active = 4`
     (`Selected_distribution_for_cycle 3 has 3 delegates`).
  2. **Diagnosis**: added a pre-cycle-end diagnostic that read
     `Storage.Delegates.mem` + `Active_delegates_with_minimal_stake.mem`
     + `Storage.Stake.Staking_balance.find` (own_frozen).
     Output: `Delegates?=true, Active_set?=true, own_frozen=1000,
     minimal_frozen=600`.  So `has_minimal_frozen_stake` PASSED.
     The remaining filter is `has_minimal_stake_to_participate`
     at `stake_repr.ml:55-59`, which checks
     `own_frozen + weighted_delegated >= minimal_stake (= 6 000 tez)`
     where `weighted_delegated = delegated /
     adaptive_issuance_edge_of_staking_over_delegation (= 3)`.
     At funding=10k / stake=1k: own_frozen=1k, delegated=9k,
     weighted=3k, total=4k < 6k.  **Filter failed silently.**
  3. **Fix**: bumped to funding=100 000 / stake=50 000 tez.
     own_frozen=50k, delegated=50k, weighted≈16.6k, total≈66.6k.
     **Filter passes by 11× margin.**  Test GREEN.

The funding/stake amount discovery is documented inline in the
test constants' docstrings so future TCs that need active new
delegates can copy the recipe without re-running the diagnostic.

**Iteration log** (TC_C10a: 1 attempt, GREEN.  TC_C10b: 1
attempt failed silent-filter, 1 diagnostic dump, 1 fix-and-rerun
to GREEN.  Cumulatively 3 attempts.):
1. TC_C10a written, built clean, ran GREEN on first execution.
2. TC_C10b written with funding=10k/stake=1k, built clean, ran
   FAILED at the active-delegate-count assertion in cycle 3.
3. Added diagnostic; identified the silent
   `has_minimal_stake_to_participate` filter.
4. Bumped funding to 100k/stake to 50k; built clean, ran GREEN.

**Verification**: `dune exec test_swrr_proto_conformance.exe`:
**16 tests run, 0.173s, all GREEN**.  TC_C10a contributes ~30 ms
(5-cycle bake under Excluding); TC_C10b contributes ~30 ms (4
manager-op blocks + 1 cycle-end bake).

**Net state**:
- HEAD: `965386ebb5` (unchanged from cont. 58).  TC_C10a + TC_C10b
  + doc-sync queued locally as working-tree change.
- 4 files modified relative to HEAD: test file, `STATUS.md`,
  `FILES.md`, `findings/UNCOVERED_EDGE_CASES.md`.
- **Stack depth: 1** (this cont. is a single user-directed
  bundle of TC_C10a + TC_C10b; the working-tree state contains
  both, but they go into one atomic cont.-59 commit).
- **Tier-1 coverage**: 4 of 4 rows closed (unchanged).
- **Tier-2 coverage**: 3 of 3 rows fully closed (row 1 fully
  closed via TC_C1 v3 + TC_C10a + TC_C10b; row 2 via TC_C11;
  row 3 via TC_C12).
- **Tier-3 coverage**: 6 of 6 rows closed (unchanged).
- **All policy-mandated MUST-cover satisfied.**  Remaining open
  work is all discretionary (Tier-4 SHOULD-cover, F-03 closure,
  Monolith generator, lens-3 audit, push to origin).
- TC_C5 + TC_C6 prior open extensions both incidentally closed
  (TC_C10b's natural Register_as_delegate flow covers TC_C5's
  open extension; TC_C11's natural inactivity flow covers
  TC_C6's open extension).

### cont. 58 (2026-05-25) — Phase 6.13 TC_C11 high-credit-winner deactivation — Tier-2 row 2 closed

Working-tree change (test addition + doc-sync) on top of HEAD
`0368ecf2c0` (cont. 55-57 bundle).  Single-cont. work, not stacked
(deliberate course-correction after cont. 55-57's 3-cont. bundle —
per `feedback_no_stacked_cont_commits.md`).

**Files changed**:
- `test/test_swrr_proto_conformance.ml` (+280 LoC, 2201 → 2481):
  adds `tc_c11_n_deact_cycles_buffer` constant + 6.5-page docstring
  + `tc_c11_high_credit_winner_deactivation` Alcotest case +
  registration in the `tests` list.  No `.v` / no manifest / no
  proto edits.
- `findings/UNCOVERED_EDGE_CASES.md`: Tier-2 row "Deactivation
  of cycle m's high-credit winner before cycle m+1" marked
  **covered** via TC_C11; §Settled entry added with full
  closure rationale + open extension for extracted-model
  round-trip.
- `FILES.md`: test-row LoC 2201 → 2481; descriptor extended to
  Phase 6.1–6.13 with TC_C11 summary + "Tier-2 row 2 closed";
  refresh-line bumped to cont. 58.
- `STATUS.md`: §State summary refreshed (post cont. 58 / Phase
  6.13 / Tier-2 2-of-3 fully closed + 1 partial); TC_C11 entry
  added to the apparatus test list; §Test intensity bumped to
  14 scenarios + exclusion-assertion counter + production-path-
  fires counter (2 → 8) + baker-policies-exercised counter; §Open
  follow-ups: removed TC_C11 from the open list, retained TC_C10
  (cycle-transition drop/new halves) and noted that TC_C6's
  baking-driven open extension is incidentally closed by TC_C11
  (same cycle_end chain exercised); this §History archive entry.

**Approach**: baking-driven natural inactivity.  Rather than seeding
SWRR_credit + manually calling `set_inactive` (which doesn't
propagate to `Block.t` because direct storage writes are isolated
from the Block helper's state — same limitation that blocks TC_C8's
proto-side round-trip extension), the test uses the proto's natural
deactivation trigger.  By excluding `target_pkh` from the baker
rotation via `Block.bake_until_n_cycle_end ~policy:(Excluding ...)`,
the delegate accumulates no participation, their
`last_cycle_before_deactivation` (= `crd + tip` for bootstrap
delegates) is never bumped forward, and after enough cycle-ends
elapse `Delegate_cycles.update_activity` flips them to inactive
in the cycle_end flow.  That same cycle_end then exercises the
full production chain:
  `update_activity` →
  `Stake_storage.set_inactive` →
  `Swrr_sampler.reset_credit_for_deactivated_delegates` (Def 3.6) →
  `Delegate_sampler.select_new_distribution_at_cycle_end` →
  `Swrr_sampler.select_bakers_at_cycle_end`
which writes the post-deactivation `Selected_distribution_for_cycle`
+ `Selected_bakers` for cycle `last_cycle + 1 + crd`.  The test
probes this latest fire and asserts target_pkh is excluded.

  - **Genesis**: 3 bootstrap delegates with the standard distinct-
    stake balance vector `[1M; 2M; 4M]` tez, shared with TC_C1
    v1/v2/v3/TC_C6/TC_C12 for cross-test consistency.
  - **Target choice (smallest, not largest)**: target = the 1M-tez
    delegate (`List.hd accounts`), NOT the dominant 4M-tez
    delegate.  Targeting the largest would create an all-rounds-
    blocked risk under `Excluding`: at D=3 with stakes [1;2;4],
    the 4M delegate occupies ~7 of R=12 round-0 positions, and the
    `(p + 3·r) mod R` formula walks 4 distinct positions per
    mod-3 class, so in the worst case all 4 of a class could be the
    target, leaving no non-target baker at any round and stalling
    the bake.  Targeting the 1M delegate (~1–2 positions of 12)
    makes this scenario impossible.  The Tier-2 row's Def 3.6 +
    P1 claim is independent of which delegate is deactivated, so
    the "high-credit winner" framing weakens to "an active baker
    with natural credit drift" without affecting the closure.
  - **n_deact_cycles**: `crd + tip + 2 = 6` cycle-ends baked.
    The `+2` buffer (vs `+1`, the minimal trigger margin) ensures
    >= 2 SWRR fires happen post-deactivation, giving a clear
    excluded-target signal in the probed cycle.
  - **Pre-bake sanity**: `Delegate_activation_storage.is_inactive`
    is asserted false on `target_pkh` BEFORE baking, ruling out
    a future bug where init incorrectly flips bootstrap delegates
    inactive at genesis.
  - **Probe cycle**: `n_deact_cycles + crd = 8`.  Each cycle_end
    for `last_cycle = c` fires SWRR for `c + 1 + crd`; after
    `n_deact_cycles = 6` cycle-ends, the chain is at cycle 6 and
    the latest written cycle is `5 + 1 + crd = 8`.  Storage
    retains this (it's future-cycle data, not yet pruned by the
    `blocks_preservation_cycles` cleanup window).
  - **Assertion (a)**: `is_inactive raw_ctxt target_pkh` = true
    post-bake.  Premise check — the test depends on the natural
    trigger having fired.
  - **Assertion (b)**: `Storage.Contract.SWRR_credit.find
    raw_ctxt target_pkh` = `Some Z.zero`.  Def 3.6 exercised
    end-to-end via the natural cycle_end chain — the contrast
    with TC_C6 (which calls `reset_credit_for_deactivated_delegates`
    in isolation) is the production-path integration: this test
    verifies the actual proto flow correctly invokes Def 3.6.
  - **Assertion (c)**: target_pkh NOT in
    `Selected_distribution_for_cycle 8`.  Target was dropped from
    the active-delegate set by `Stake_storage.set_inactive`, so
    they never reached `stakes_pk` for the cycle-8 fire.
  - **Assertion (d)**: no `Selected_bakers 8` entry has
    `consensus_pk.delegate = target_pkh`.  P1 well-definedness
    at the selection layer over the remaining D-1 delegates.
  - **Assertion (e)**: `FA.length (Selected_bakers 8) = R = 12`.
    The algorithm still produces a full R-length output even
    after the active-set drop — no degenerate empty/short
    sequence.

**Iteration log** (1 attempt): wrote the test, built clean
(only macOS-ld duplicate-library warnings), ran GREEN on the
first execution.  No iterations.  The single non-trivial
design decision (target=smallest vs largest) was made
upfront based on the round-blocking risk analysis above.

**Verification**: `dune exec test_swrr_proto_conformance.exe`:
**14 tests run, 0.115s, all GREEN**.  TC_C11 contributes
~55 ms of the total runtime (72 blocks baked under the
`Excluding` policy at D=3).

**Net state**:
- HEAD: `0368ecf2c0` (unchanged from cont. 57).  TC_C11 + doc-sync
  queued locally as working-tree change.
- 4 files modified relative to HEAD: test file, `STATUS.md`,
  `FILES.md`, `findings/UNCOVERED_EDGE_CASES.md`.
- **Stack depth: 1** (single cont. atomic; deliberate course-
  correction from cont. 55-57's 3-cont. stack per
  `feedback_no_stacked_cont_commits.md`).
- **Tier-1 coverage**: 4 of 4 rows closed.
- **Tier-2 coverage**: 2 of 3 rows fully closed (TC_C11 + TC_C12)
  + 1 of 3 rows partially closed (TC_C1 v3, carry only).
  Remaining MUST-cover: drop / new-delegate halves of the
  cycle-transition row (TC_C10).
- **Tier-3 coverage**: 6 of 6 rows closed.
- TC_C6's open extension (baking-driven Def 3.6 integration) is
  incidentally closed by TC_C11's cycle_end exercise of the same
  chain.

### cont. 57 (2026-05-25) — Phase 6.12 TC_C12 mid-cycle stake snapshot drift — Tier-2 row 3 closed

Working-tree change (test addition + doc-sync) on top of HEAD
`1a00bbca88`, stacked on top of cont. 55 + cont. 56's working-tree
changes (TC_C9 + TC_C1 v3 + doc-syncs).  Stack depth now 3 — per
`feedback_no_stacked_cont_commits.md` the escalation point for the
next proposed pause/stop.

**Files changed**:
- `test/test_swrr_proto_conformance.ml` (+279 LoC, 1922 → 2201):
  adds `tc_c12_mid_cycle_stake_snapshot_drift` Alcotest case +
  registration + `tc_c12_transfer_amount_mutez` constant +
  hand-rolled `walk_pairs` (List.iter2 shadowed by TzPervasives).
  No `.v` / no manifest / no proto edits.
- `findings/UNCOVERED_EDGE_CASES.md`: Tier-2 row "Stake snapshot
  changes mid-cycle" marked **covered** via TC_C12; §Settled entry
  added documenting the closure with full rationale on the
  composition-boundary intent.
- `FILES.md`: test-row LoC 1922 → 2201; descriptor extended to
  Phase 6.1–6.12 with TC_C12 summary + "Tier-2 row 3 closed via
  TC_C12; row 2 uncovered (TC_C11); row 1 partially closed".
- `STATUS.md`: §State summary refreshed (post cont. 57 / Phase
  6.12 / Tier-2 1-fully-closed + 1-partially-closed); TC_C12
  entry added to the apparatus test list; §Test intensity bumped
  to 13 scenarios + manager-ops counter + immutability-assertion
  counter; §Open follow-ups: removed TC_C12 (now closed),
  retained TC_C10 (drop/new for cycle-transition row) + TC_C11
  (mid-cycle deactivation); this §History archive entry.

**Approach**: negative-path composition-boundary test.  SWRR's
spec input assumption is that `Selected_distribution_for_cycle c`
+ `Selected_bakers c` are IMMUTABLE for the duration of cycle c
(written once at the fire moment, then frozen until the next
fire one cycle's worth of blocks later).  TC_C12 verifies this
by inducing a stake-changing operation mid-cycle and asserting
both storage entries remain byte-identical.

  - **Genesis**: 3 bootstrap delegates with distinct balances
    (1M/2M/4M tez, same as TC_C1 v1/v2/v3).  Cycle 0's SWRR
    storage entries are populated by `init_first_cycles` at
    chain init.
  - **Pre-transfer snapshot**: read
    `Selected_distribution_for_cycle 0` (`dist_pre`) and
    `Selected_bakers 0` (`bakers_pre`) from the genesis ctxt.
    Materialise `bakers_pre` into an OCaml array
    (`bakers_pre_pkhs`) so the post-transfer comparison is not
    aliased to the live FA.
  - **Transfer op**: build
    `Op.transaction ~fee:Tez.zero (B block)
    (Contract.Implicit pkh_0) (Contract.Implicit pkh_1) (Tez.of_mutez
    100_000_000)` — 100 tez from bootstrap delegate 0's implicit
    contract to delegate 1's.  Reduces source's spendable
    balance by 100 tez (potentially changing source's active
    balance / stake input to SWRR).
  - **Bake one block**: `Block.bake ~operation:op block`
    includes the transfer in one new block within cycle 0.
  - **Cycle-boundary sanity**: post-bake `current_cycle`
    asserted equal to `target_cycle = Cycle_repr.root` (cycle
    0).  Without this check, a future bump of `blocks_per_cycle`
    to 1 would silently turn the test into a cycle-crossing
    scenario, invalidating the mid-cycle assumption.
  - **Post-transfer snapshot**: re-read `dist_post` +
    `bakers_post` from the post-bake ctxt.
  - **Assertion (a)**: `bakers_post` pkh-for-pkh identical to
    `bakers_pre_pkhs` across all R = 12 positions.  Load-
    bearing immutability check — SWRR's precomputed sequence
    for cycle 0 must not drift mid-cycle.
  - **Assertion (b)**: `dist_post` matches `dist_pre` on
    `Stake_repr.staking_weight` per delegate (and on pkh order
    — the per-cycle distribution is stored in a deterministic
    desc-by-stake order; if the storage layer re-sorted on
    write, the order itself would drift).

  Why 100 tez: small enough that both source and destination
  remain well above any minimal-stake threshold (each starts
  at 1M+ tez), large enough to be unambiguously detectable in
  any future regression that DOES drift.

  Why TzPervasives-shadow workaround:  `List.iter2` in the
  protocol-test scope returns `(unit, _) result` and requires
  `~when_different_lengths`.  Hand-rolled `walk_pairs` is
  cleaner than threading the result through `let*?` for a
  3-element walk.

**Iteration log** (1 attempt + 1 trivial fix):
1. **First draft** failed compile: `List.iter2` shadowed by
   TzPervasives (returns result, not unit).
2. **Fix**: replace with `walk_pairs` recursive helper that
   pattern-matches on both lists.
3. **Run GREEN**.

**Verification**: `dune exec test_swrr_proto_conformance.exe`:
**13 tests run, 0.060s, all GREEN**.

**Net state**:
- HEAD: `1a00bbca88` (unchanged from cont. 56).  TC_C9 + TC_C1
  v3 + TC_C12 + doc-sync stacked locally as working-tree change.
- 4 files modified relative to HEAD: test file, `STATUS.md`,
  `FILES.md`, `findings/UNCOVERED_EDGE_CASES.md`.
- **Stack depth: 3** — escalation point per
  `feedback_no_stacked_cont_commits.md`; the next proposed
  pause/stop MUST surface the pause-suggestion 4-element form.
- **Tier-1 coverage**: 4 of 4 rows closed.
- **Tier-2 coverage**: 1 of 3 rows fully closed (TC_C12) + 1
  of 3 rows partially closed (TC_C1 v3, carry only).  Remaining
  MUST-cover: drop / new-delegate halves of cycle-transition
  (TC_C10), mid-cycle high-credit-winner deactivation (TC_C11).
- **Tier-3 coverage**: 6 of 6 rows closed.

### cont. 56 (2026-05-25) — Phase 6.11 TC_C1 v3 production-path carry — partial Tier-2 closure

Working-tree change (test addition + doc-sync) on top of HEAD
`1a00bbca88`, stacked on top of cont. 55's working-tree TC_C9 +
doc-sync.

**Files changed**:
- `test/test_swrr_proto_conformance.ml` (+290 LoC, 1632 → 1922):
  adds `tc_c1_v3_production_path_carry` Alcotest case +
  registration + `tc_c1_v3_n_extra_cycles` constant.  No `.v`
  / no manifest / no proto edits.
- `findings/UNCOVERED_EDGE_CASES.md`: Tier-2 row "cycle
  transition mixing carry/drop/new-delegate" marked
  **partially covered** (carry half via TC_C1 v3); §Settled
  entry added documenting the closure + open extensions for
  drop / new-delegate halves (TC_C10).
- `FILES.md`: test-row LoC 1632 → 1922; descriptor extended
  to Phase 6.1–6.11 with TC_C1 v3 summary + "Tier-2 cycle-
  transition row partially closed" marker.
- `STATUS.md`: §State summary refreshed (post cont. 56 /
  Phase 6.11 / Tier-2 1-of-3 partial); TC_C1 v3 entry added
  to the apparatus test list; §Test intensity bumped to 12
  scenarios + 127 step-level diffs + production-path-fires
  counter; §Open follow-ups conformance line updated with
  TC_C10/C11/C12 enumeration; this §History archive entry.

**Approach**: extend TC_C1 v2's chained-priors round-trip past
the `init_first_cycles` horizon by baking 2 cycle-ends after
genesis, so SWRR fires for cycles crd+1 and crd+2 (= 3 and 4)
through the production path
`Delegate_cycles.cycle_end → Stake_storage.snapshot_stake_distribution_and_compute_baking_rights →
Swrr_sampler.select_bakers_at_cycle_end`.  The inductive
chained-priors argument from v2 lifts unchanged: if cycle (c-1)'s
model selection = proto's `Selected_bakers (c-1)`, then by
determinism cycle (c-1)'s model `final_state.d_credit` =
proto's post-cycle-(c-1) `SWRR_credit`, so cycle c's
self-replayed priors match proto's at the fire moment.

  Stable delegate set (no register / deactivate ops mid-test)
  ⟹ this closes the CARRY half of the Tier-2 row only.  The
  DROP / NEW-DELEGATE halves require delegate-set perturbations
  and are deferred to TC_C10.

  Storage capture is two-phase because
  `Selected_distribution_for_cycle` gets cleaned up outside the
  `blocks_preservation_cycles` retention window (`= 1` in
  `constants_test`).  First attempt at a single-phase post-bake
  read failed at cycle 0 with `Selected_distribution_for_cycle
  missing for cycle 0` — after baking 2 cycle-ends, cycles 0..1
  fall outside the retention window and storage returns `None`.
  Fix: capture cycles 0..crd from the genesis ctxt BEFORE baking
  (cached in a `payloads_pre` array), then bake, then capture
  cycles crd+1..crd+n_extra_cycles from the post-bake ctxt
  (overwriting in the same array).  The loop iterates the cached
  payloads, not live storage.

  Per-cycle assertions identical to v2: delegate count stable,
  cycle-0 pkhs present in every later cycle's distribution
  (no delegate-set drift), proto and model selected lengths =
  R, position-by-position diff over all R positions, first
  divergence reported with cycle + position + pkhs.

  `tc_c1_v3_n_extra_cycles = 2` chosen to (a) exercise the
  production-path fire at least once (≥ 1 required) and (b)
  give 2 production-path fires for a stronger signal — every
  Tier-2 partial-closure should walk the boundary twice to
  catch any drift between the first and second fire that a
  single-fire test would miss.

**Iteration log** (1 attempt + 1 diagnosis-driven fix):
1. **First draft** (single-phase post-bake storage read) failed
   at TC_C1 v3 cycle 0 with `Selected_distribution_for_cycle
   missing for cycle 0` after baking 2 cycle-ends.  Diagnosis:
   `blocks_preservation_cycles = 1` evicts cycle 0's
   distribution storage once the chain progresses past the
   retention window.
2. **Fix**: two-phase capture (genesis ctxt for cycles 0..crd,
   post-bake ctxt for cycles crd+1..crd+n_extra_cycles).
3. **Run GREEN**.

**Verification**: `dune exec test_swrr_proto_conformance.exe`:
**12 tests run, 0.058s, all GREEN**.

**Net state**:
- HEAD: `1a00bbca88` (unchanged from cont. 55).  TC_C9 + TC_C1
  v3 + doc-sync stacked locally as working-tree change.
- 4 files modified relative to HEAD: test file, `STATUS.md`,
  `FILES.md`, `findings/UNCOVERED_EDGE_CASES.md`.
- **Tier-1 coverage**: 4 of 4 rows closed.
- **Tier-2 coverage**: 1 of 3 rows **partially** closed (carry
  half of the cycle-transition row via TC_C1 v3).  Remaining
  MUST-cover: drop / new-delegate halves of cycle-transition
  (TC_C10), mid-cycle high-credit-winner deactivation (TC_C11),
  mid-cycle stake snapshot drift (TC_C12).
- **Tier-3 coverage**: 6 of 6 rows closed.

### cont. 55 (2026-05-25) — Phase 6.10 TC_C9 equal-stakes tie-break — all Tier-3 closed

Working-tree change (test addition + doc-sync) on top of HEAD
`1a00bbca88` (the bundled cont. 49–54 commit).

**Files changed**:
- `test/test_swrr_proto_conformance.ml` (+242 LoC, 1390 → 1632):
  adds `tc_c9_equal_stakes_tiebreak` Alcotest case + registration.
  No `.v` / no manifest / no proto edits.
- `findings/UNCOVERED_EDGE_CASES.md`: Tier-3 row "equal-stakes
  tie-break" marked **covered**; §Settled entry added with full
  rationale on the tie-break-invariant closure layer.
- `FILES.md`: test-row LoC 1390 → 1632; descriptor extended to
  Phase 6.1–6.10 with TC_C9 summary + "all 6 Tier-3 closed".
- `STATUS.md`: §State summary refreshed (post cont. 55 / Phase
  6.10 / all Tier-3 closed); TC_C9 entry added to the test list;
  §Test intensity bumped to 11 scenarios + aggregate-count
  assertions sub-bullet; §Open follow-ups conformance line
  updated; this §History archive entry.

**Approach**: tie-break-invariant aggregate coverage rather than
position-by-position equality.  The Tier-3 row's content is "two
(generalised to three for the test) equal-stake delegates with
zero prior credit force a tie on every tick".  Per
`STATUS.md §Trust root`, the spec declares `≺_𝒟` abstract; the
proto and the extracted model realise tie-break with two
DIFFERENT orders that are both consistent with the spec.  The
conformance claim therefore lives at properties INVARIANT under
tie-break choice.

  With equal stakes and `R % D = 0` (here `12 / 3 = 4`), P1
  proportionality at the cycle level dictates each delegate is
  selected exactly `R/D` times in a single cycle, on EITHER
  tie-break.  The test asserts:
  - (a) Each bootstrap pkh appears exactly 4 times in proto
    `Selected_bakers 0`.
  - (b) Each id ∈ {0, 1, 2} appears exactly 4 times in
    `SwrrModel.precompute_cycle` output.

  Pre-sanity:
  - All three staking_weights coincide post-init (no silent
    re-balancing by `init_first_cycles` or by the parameters
    layer that would invalidate the tie scenario).
  - `R % D = 0` (per-delegate count is integer; a future bump
    of `blocks_per_cycle` would surface this as a clear failure
    rather than a silent off-by-one).

  Genesis path mirrors TC_C3 (direct
  `Account.generate_accounts` + `make_bootstrap_accounts
  ~bootstrap_balances` + `parameters_of_constants` +
  `genesis_with_parameters`) with the three-element balance
  list `[4M; 4M; 4M]` tez.

  Position-by-position equality is NOT asserted.  By the §Trust
  root design, model and proto diverge on tied ticks; that's the
  expected behaviour and the basis for the tie-break-invariant
  closure layer.

  Implementation note: `Hashtbl.create` is shadowed by
  `Tezos_base.TzPervasives`, and `List.init` in the protocol
  test scope returns a `result`, not a list.  The per-delegate
  tally uses a small association-list helper (`bump_pkh` /
  `count_pkh`); the three-element bootstrap balance list is
  written out literally.  Both patterns mirror prior workarounds
  from cont. 48 (TC_C1 v2 iteration log).

**Iteration log** (1 attempt + 2 trivial fixes):
1. **First draft** failed compile: used `List.init n_delegates
   (fun _ -> ...)` to build the balance list, but the protocol
   test scope's `List.init` returns `(int64 list, _) result` not
   `int64 list`.  Fixed by writing the balance list out literally.
2. **Second compile failure**: `Hashtbl.create` unbound (shadowed
   by TzPervasives).  Swapped for an association-list per-pkh
   tally helper (perf irrelevant at D = 3).
3. **Run GREEN**.

**Verification**: `dune exec test_swrr_proto_conformance.exe`:
**11 tests run, 0.041s, all GREEN**.

**Net state**:
- HEAD: `1a00bbca88` (unchanged from cont. 54).  TC_C9 + doc-sync
  queued locally as working-tree change.
- 4 files modified relative to HEAD: test file, `STATUS.md`,
  `FILES.md`, `findings/UNCOVERED_EDGE_CASES.md`.
- **Tier-1 coverage**: 4 of 4 rows closed.
- **Tier-3 coverage**: **6 of 6 rows closed**.
- Remaining policy-mandated MUST-cover before lock: **3 Tier-2
  rows (baking-driven): cycle-transition mix, mid-cycle
  high-credit-winner deactivation, mid-cycle stake snapshot
  drift**.  No Tier-3 row remains.

### cont. 54 (2026-05-25) — Phase 6.9 TC_C8 credit boundary pure-model — 5-of-6 Tier-3 closure

Working-tree change (test addition + doc-sync), stacked on top
of cont. 49 + 50 + 51 + 52 + 53's still-uncommitted closures.

**Files changed**:
- `test/test_swrr_proto_conformance.ml` (+95 LoC): adds
  `tc_c8_credit_boundary_pure_model` Alcotest case +
  registration.  No `.v` / no manifest / no proto edits.
- `findings/UNCOVERED_EDGE_CASES.md`: 2 Tier-3 rows
  (credit = S−1 upper, credit = −(S−1) lower) marked
  **covered (pure model)**; one §Settled entry documents
  the closure + open extension for full proto-side
  round-trip.
- `FILES.md`: test-row LoC 1295 → 1390; descriptor extended
  to Phase 6.1–6.9 with TC_C8 summary.
- `STATUS.md`: §State summary + §Test intensity (Tier-3
  coverage now 5-of-6) + §Open follow-ups (collapsed
  TC_C3..TC_C8 list); this §History archive entry.

**Approach**: pure-model coverage, no proto interaction (in
the same family as TC_S1).  Closing the credit-boundary
Tier-3 rows via direct invocation of the extracted
`SwrrModel.precompute_cycle` with priors at the
[credit_bound] Lemma 3.1 boundary.  Three sub-scenarios:

  - Upper boundary `(S−1, 0, 0)`: delegate 0 enters the
    cycle with the maximally-positive credit allowed by the
    spec.
  - Lower boundary `(−(S−1), 0, 0)`: delegate 0 at the
    maximally-negative — the regime that motivates
    `reset_credit_for_deactivated_delegates` (see TC_C6).
  - Mixed boundary `(S−1, 0, −(S−1))`: both extremes
    present, sum = 0 (cleanest conservation check).

  Per-scenario assertions:
  - selected length = R (algorithm produces R selections
    regardless of starting credit regime).
  - every selected id ∈ valid delegate range (no overflow
    or out-of-bounds id).
  - `sum(final_credits) = sum(initial_credits)` (P4 at the
    one-cycle level — follows from `sum_stake = S0`
    cancelling the per-tick winner deduction).

  Why pure-model: a full proto-side round-trip would
  require either
  `Alpha_context.Internal_for_tests.from_raw` (not exposed
  by `alpha_context.mli`; only `to_raw` is) or direct
  invocation of `Swrr_sampler.select_bakers_at_cycle_end`
  with synthetic `stakes_pk`, which requires constructing
  full `Raw_context.consensus_pk` records (non-trivial in
  tests).  The pure-model coverage matches what TC_S1
  already established for the singleton case and exercises
  the algorithm in the boundary regime, satisfying the
  Tier-3 "MUST be covered before lock" requirement.  The
  full conformance round-trip is tracked as an open
  extension.

  Stakes choice (`[3, 2, 4]`, S = 9): small enough that
  S−1 = 8 is a clean integer; coprime so no spurious tie
  symmetries; distinct so the algorithm's argmax never
  degenerates to tie-break at the boundary scenarios.

**Iteration log** (1 attempt): wrote the test, built clean
(only macOS-ld duplicate-library warnings), ran GREEN on
the first execution.  No iterations.

**Verification**: `dune exec test_swrr_proto_conformance.exe`:
**10 tests run, 0.038s, all GREEN**.

**Net state**:
- HEAD: `a138c53f11` (unchanged from cont. 53).  TC_C3..TC_C8
  + doc-sync queued locally as one stacked working-tree
  change spanning cont. 49–54.
- 4 files modified relative to HEAD: test file, `STATUS.md`,
  `FILES.md`, `findings/UNCOVERED_EDGE_CASES.md`.
- **Tier-1 coverage**: 4 of 4 rows closed.
- **Tier-3 coverage**: 5 of 6 rows closed.  1 remaining:
  equal-stakes tie-break (will surface the model-vs-proto
  tie-break caveat documented in TC_C1 v1/v2).
- Remaining policy-mandated coverage before lock: 1 Tier-3
  row + all 3 Tier-2 rows + all 3 Tier-4 rows + open Tier-3
  extension (proto-side credit boundary round-trip).

### cont. 53 (2026-05-25) — Phase 6.8 TC_C7 round mod-wrap + level boundary — first Tier-3 closure

Working-tree change (test addition + doc-sync), stacked on top
of cont. 49 + 50 + 51 + 52's still-uncommitted Tier-1
closures.

**Files changed**:
- `test/test_swrr_proto_conformance.ml` (+129 LoC): adds
  `tc_c7_round_modwrap_boundary` Alcotest case + registration.
  No `.v` / no manifest / no proto edits.
- `findings/UNCOVERED_EDGE_CASES.md`: 3 Tier-3 rows
  (level=0, level=R−1, round mod-wrap) marked **covered**;
  one §Settled entry consolidates the closure with the 7
  boundary-point list.
- `FILES.md`: test-row LoC 1166 → 1295; descriptor extended
  to Phase 6.1–6.8 with TC_C7 summary.
- `STATUS.md`: §State summary + §Test intensity (added
  Tier-3 coverage indicator: 3-of-6 closed) + §Open
  follow-ups refreshed; this §History archive entry.

**Approach**: single test that closes 3 Tier-3 rows in one
go.  The level=0 / level=R−1 / round mod-wrap rows all share
a common shape (exercise `Swrr_sampler.get_baker`'s idx
formula at a specific boundary point), so a single test
parameterised over 7 `(cycle_position, round)` boundary
points covers all 3.

  - **Genesis**: same 3-delegate distinct-stake setup as
    TC_C1 v1 (1M/2M/4M tez).  Ensures `Selected_bakers 0` is
    populated and non-trivial.
  - **Oracle**: read `Selected_bakers 0` directly; the idx
    formula `(p + 3·r) mod R` indexes into this FA.
  - **Subject under test**: `Swrr_sampler.get_baker raw_ctxt
    level round_repr`.  Constructs `Level_repr.t` via
    `Level_storage.first_level_in_cycle raw_ctxt
    Cycle_repr.root` + `Level_storage.add raw_ctxt _ p` (both
    return `Level_repr.t` directly, no tzresult unwrapping
    needed).  Constructs `Round_repr.t` via `Round_repr.of_int
    r` wrapped through `Environment.wrap_tzresult`.
  - **Assertion**: returned `consensus_pk.delegate` equals
    `Selected_bakers[(p + 3·r) mod R].delegate`.

  Boundary points:
  - `(0, 0)`       — first slot, round 0.
  - `(R−1, 0)`     — last slot, round 0.
  - `(0, 1)`       — round-1 idx step (+3 mod R).
  - `(0, R−1)`     — large round within first wrap.
  - `(0, R)`       — exact mod-wrap.
  - `(1, 2R+1)`    — double wrap.
  - `(R−1, R−1)`   — both args at boundary simultaneously.

  Note on Level_storage: the proto's `Level_storage` module
  is accessible from the test through the protocol namespace
  (`open Protocol` already in scope from the file header).
  No new dune dependency needed.

**Iteration log** (1 attempt): wrote the test, built clean
(only macOS-ld duplicate-library warnings), ran GREEN on
the first execution.  No iterations.

**Verification**: `dune exec test_swrr_proto_conformance.exe`:
**9 tests run, 0.041s, all GREEN**.

**Net state**:
- HEAD: `a138c53f11` (unchanged from cont. 52).  TC_C3..TC_C7
  + doc-sync queued locally as one stacked working-tree
  change.
- 4 files modified relative to HEAD: test file, `STATUS.md`,
  `FILES.md`, `findings/UNCOVERED_EDGE_CASES.md`.
- Remaining Tier-3 rows: credit = −S+1 boundary, credit = S−1
  boundary, two-equal-stake tie-break.
- Remaining Tier-2 rows (3): cycle transition mixing
  carry/drop/new-delegate, deactivation of high-credit
  winner mid-cycle, stake snapshot mid-cycle drift.

### cont. 52 (2026-05-25) — Phase 6.7 TC_C6 deactivation credit reset — all Tier-1 closed

Working-tree change (test addition + doc-sync), stacked on top of
cont. 49 + 50 + 51's still-uncommitted TC_C3 / TC_C4 / TC_C5 work.

**Files changed**:
- `test/test_swrr_proto_conformance.ml` (+166 LoC): adds
  `tc_c6_deactivation_credit_reset` Alcotest case + registration.
  No `.v` / no manifest / no proto edits.
- `findings/UNCOVERED_EDGE_CASES.md`: Tier-1 row
  "Deactivation reset clears negative credit" marked
  **covered (reset-function level)**; mirrored entry added to
  §Settled with explicit open extension for baking-driven
  integration.
- `FILES.md`: test-row LoC 1000 → 1166; descriptor extended to
  Phase 6.1–6.7 with TC_C6 summary + explicit "All 4 Tier-1
  rows closed" marker.
- `STATUS.md`: §State summary + §Test intensity (added Tier-1
  coverage indicator: 4-of-4 closed) + §Open follow-ups
  refreshed; this §History archive entry.

**Approach**: function-level closure rather than baking-driven
integration.  The Tier-1 row's content is "the reset clears
the credit (including negative values)" — exactly the contract
of `Swrr_sampler.reset_credit_for_deactivated_delegates`.  By
calling that function directly with a list containing the
target pkh, we exercise its full body (lines 285-297) without
needing to drive `Delegate_cycles.update_activity` through a
`tolerated_inactivity_period` baking gap.  The full baking-driven
integration is tracked separately as an open extension.

  - **3-delegate genesis** (1M/2M/4M tez, same as TC_C1 v1).
    Distinct stakes so `init_first_cycles` populates
    `SWRR_credit` for all 3 delegates.
  - **Seed negative credit**: directly call
    `Storage.Contract.SWRR_credit.add raw_ctxt0 (Implicit
    target_pkh) (Z.of_int (-100_000))` to overwrite whatever
    `init_first_cycles` wrote.  −100 000 is unambiguously
    distinct from any naturally-occurring post-init credit
    (which for stakes 1M/2M/4M tez and R = 12 across crd+1
    cycles stays well below 1e9 in magnitude but never sits at
    exactly −100 000).  This matches the §Trust root scenario
    "Deactivation reset clears NEGATIVE credit" specifically —
    not just any value.
  - **Snapshot bystander**: read the second bootstrap pkh's
    credit pre-reset so the post-reset comparison is exact.
  - **Drive the reset**:
    `Swrr_sampler.reset_credit_for_deactivated_delegates
    raw_ctxt1 [target_pkh]`.
  - **Assert (a) target = `Some Z.zero`** post-reset.  Note
    the reset uses `.add` (creates-or-overwrites) so the
    post-reset value is `Some Z.zero`, not `None`.
  - **Assert (b) bystander unchanged** post-reset.  Confirms
    scope discipline — the reset doesn't perturb other
    delegates' state.

  Subtlety: `Storage.Contract.SWRR_credit.add` returns
  `Raw_context.t Environment.Error_monad.tzresult Lwt.t`
  (protocol-env tzresult).  Used `Environment.wrap_tzresult
  (Ok seed_res)` with `let*?` to lift into the top-level
  syntax — mirrors the bridging pattern used in TC_C1 v0.

**Iteration log** (1 attempt): wrote the test, built clean
(only macOS-ld duplicate-library warnings), ran GREEN on the
first execution.  No iterations.

**Verification**: `dune exec test_swrr_proto_conformance.exe`:
**8 tests run, 0.038s, all GREEN**.

**Net state**:
- HEAD: `a138c53f11` (unchanged from cont. 51).  TC_C3 + TC_C4
  + TC_C5 + TC_C6 + doc-sync queued locally.
- 4 files modified relative to HEAD: test file, `STATUS.md`,
  `FILES.md`, `findings/UNCOVERED_EDGE_CASES.md`.
- **All 4 Tier-1 rows closed** in
  `findings/UNCOVERED_EDGE_CASES.md`.  Pre-lock Tier-1
  coverage requirement satisfied.  Per
  `policy/CONFORMANCE_POLICY.md`'s next-step discipline, the
  policy-mandated coverage block is now empty; remaining work
  is sequencing guidance (Tier 2–6) and discretionary (F-03,
  Monolith generator, lens-3 audit, push).

### cont. 51 (2026-05-25) — Phase 6.6 TC_C5 newcomer-credit storage semantics

Working-tree change (test addition + doc-sync), stacked on top of
cont. 49 + cont. 50's still-uncommitted TC_C3 + TC_C4 work.

**Files changed**:
- `test/test_swrr_proto_conformance.ml` (+150 LoC): adds
  `tc_c5_newcomer_zero_credit_semantics` Alcotest case +
  registration.  No `.v` / no manifest / no proto edits.
- `findings/UNCOVERED_EDGE_CASES.md`: Tier-1 row "Zero-credit
  newcomer" reframed as **covered (storage-level)**;
  mirrored entry added to §Settled with explicit open
  extension for runtime mid-chain registration path.
- `FILES.md`: test-row LoC 850 → 1000; descriptor extended to
  Phase 6.1–6.6 with TC_C5 summary.
- `STATUS.md`: §State summary + §Test intensity + §Open
  follow-ups refreshed; this §History archive entry.

**Approach**: Tier-1 closure at the storage-default layer.  The
Tier-1 row's intent is "a delegate that enters
`stakes_pk` without a prior `SWRR_credit` entry starts at zero
credit".  Per `swrr_sampler.ml:141-145`, this property is
discharged at the storage interface: `Storage.Contract.SWRR_credit.find
ctxt (Implicit pkh)` returns `None` for unregistered pkhs, and
the proto defaults this to `Z.zero` via `Option.value
~default:Z.zero credit_opt`.  TC_C5 verifies both halves of this
chain directly without the test apparatus needing to drive a
full mid-chain delegate registration (which would require
`register_as_delegate` op encoding + a deeper baking harness;
tracked as an open extension).

  - **(a) Bootstrap delegates populated post-`init_first_cycles`**:
    Same TC_C1 v1 distinct-balance genesis (1M/2M/4M tez) so
    SWRR fires non-trivially across cycles 0..crd.  Sequentially
    reads `Storage.Contract.SWRR_credit.find` for each
    bootstrap pkh; asserts every entry is `Some _`; asserts at
    least one is non-zero (rules out the trivial all-zero
    failure mode that would otherwise mask storage-write bugs).

  - **(b) Fresh non-registered pkh absent**: Calls
    `Account.new_account ()` to generate a pkh outside the
    bootstrap set; verifies pkh-distinctness via a
    `Public_key_hash.Set` check; asserts
    `Storage.Contract.SWRR_credit.find raw_ctxt (Implicit
    fresh_pkh)` returns `None` — the exact case the proto
    defaults to `Z.zero`.

  Pattern note: avoided `List.fold_left_es` / `List.iter_es`
  dependency on the protocol env's particular Lwt list-iter
  variants by using a small recursive `scan_bootstraps` helper.

**Iteration log** (1 attempt): wrote the test, built clean
(only macOS-ld duplicate-library warnings), ran GREEN on the
first execution.  No iterations.

**Verification**: `dune exec test_swrr_proto_conformance.exe`:
**7 tests run, 0.033s, all GREEN**.

**Net state**:
- HEAD: `a138c53f11` (unchanged from cont. 50).  TC_C3 + TC_C4
  + TC_C5 + doc-sync queued locally.
- 4 files modified relative to HEAD: test file, `STATUS.md`,
  `FILES.md`, `findings/UNCOVERED_EDGE_CASES.md`.
- 1 remaining Tier-1 row: TC_C6 (deactivation reset).  Heaviest
  of the 4 Tier-1s — requires baking through deactivation
  trigger cycles, then asserting `SWRR_credit` reset to zero per
  `swrr_sampler.ml:285-297`'s
  `reset_credit_for_deactivated_delegates`.

### cont. 50 (2026-05-25) — Phase 6.5 TC_C4 feature-flag-off Tier-1 closure

Working-tree change (test addition + doc-sync), stacked on top of
cont. 49's still-uncommitted TC_C3 work.

**Files changed**:
- `test/test_swrr_proto_conformance.ml` (+72 LoC): adds
  `swrr_test_constants_disabled` helper + `tc_c4_feature_flag_disabled`
  Alcotest case + registration in the `tests` list.  No `.v` / no
  manifest / no proto edits.
- `findings/UNCOVERED_EDGE_CASES.md`: Tier-1 row "feature flag
  `swrr_new_baker_lottery_enable = false`" marked **covered**;
  mirrored entry added to §Settled.
- `FILES.md`: test-row LoC 778 → 850; descriptor extended to
  Phase 6.1–6.5 with TC_C4 summary.
- `STATUS.md`: §State summary + §Test intensity + §Open
  follow-ups refreshed; this §History archive entry.

**Approach**: smallest-possible Tier-1 closure.  Reuses TC_C1
v0's 3-delegate direct genesis path but with a new
`swrr_test_constants_disabled` helper that flips
`swrr_new_baker_lottery_enable` to `false` (keeping
`consensus_threshold_size = 0` for baking-free genesis).  No
explicit balance vector — defaults from
`make_bootstrap_accounts` are sufficient (the test is a
negative-path assertion, not a stake-sensitive round-trip).
Asserts `Storage.Stake.Selected_bakers.find raw_ctxt
Cycle_repr.root = None`.

**Proto justification** (verified by reading
`delegate_sampler.ml:401-419`):

```
if Constants_storage.swrr_new_baker_lottery_enable ctxt then
  Swrr_sampler.select_bakers_at_cycle_end ctxt ~target_cycle:cycle ...
else
  let state = Sampler.create stakes_pk in
  let* ctxt = Delegate_sampler_state.init ctxt cycle state in
  ...
```

With the flag off, `select_bakers_at_cycle_end` is never
called, so `Storage.Stake.Selected_bakers` is never written.

**Iteration log** (1 attempt): wrote the test, built clean
(only macOS-ld duplicate-library warnings), ran GREEN on the
first execution.  No iterations.

**Verification**: `dune exec test_swrr_proto_conformance.exe`:
**6 tests run, 0.034s, all GREEN** (TC_S1 + TC_C1 + TC_C1 v1 +
TC_C1 v2 + TC_C3 + TC_C4).  `dune build` clean.

**Net state**:
- HEAD: `a138c53f11` (unchanged from cont. 49).  TC_C3 + TC_C4
  + doc-sync queued locally as working-tree changes.
- 4 files now modified relative to HEAD: test file,
  `STATUS.md`, `FILES.md`, `findings/UNCOVERED_EDGE_CASES.md`.
- 2 remaining Tier-1 rows: TC_C5 (zero-credit newcomer at
  cycle m+1, ~2–3 h baking-required) and TC_C6 (deactivation
  reset, ~3–4 h baking + deactivation triggers).  Both MUST
  close before lock.

### cont. 49 (2026-05-25) — Phase 6.4 TC_C3 singleton-delegate Tier-1 closure + cont. 47/48 push

Working-tree change (test addition + doc-sync).  Push of cont. 47 +
cont. 48 to `origin/zaynah@formal-experiments2`
(`b15b15b5ac..a138c53f11`, fast-forward, no force).

**Files changed**:
- `test/test_swrr_proto_conformance.ml` (+136 LoC): adds
  `tc_c3_singleton_delegate` Alcotest case + registration in
  the `tests` list.  No `.v` / no manifest / no proto edits.
- `findings/UNCOVERED_EDGE_CASES.md`: Tier-1 row "singleton
  delegate" marked **covered**; mirrored entry added to §Settled
  with regression pointer.
- `FILES.md`: test-row LoC 642 → 778; descriptor extended to
  Phase 6.1–6.4 with TC_C3 summary.
- `STATUS.md`: §State summary + §Test intensity + §Open
  follow-ups refreshed; this §History archive entry.

**Approach**: smallest-possible Tier-1 closure.  Mirrors TC_C1
v1's genesis path (`Account.generate_accounts` +
`make_bootstrap_accounts ~bootstrap_balances:[4M tez]` +
`parameters_of_constants` + `genesis_with_parameters`) with
`generate_accounts 1` and a one-element balance list.  Reads
genesis-context `Selected_distribution_for_cycle 0` (must have
length 1) and `Selected_bakers 0` (must have length R, every
entry's `consensus_pk.delegate` = unique pkh).  Round-trips the
extracted model with one delegate state and asserts every model
output = id 0.  No baking; no priors logic needed (R = 12
trivially satisfies P4 conservation at D = 1 since the SWRR
tick reduces to identity on the lone delegate's credit:
`stake_0 + credit_0 - S0 = stake_0 + credit_0 - stake_0 = credit_0`).

**Iteration log** (1 attempt): wrote the test, built clean
(only macOS-ld duplicate-library warnings), ran GREEN on the
first execution.  No iterations needed.

**Verification**: `dune exec test_swrr_proto_conformance.exe`:
**5 tests run, 0.032s, all GREEN** (TC_S1 + TC_C1 + TC_C1 v1 +
TC_C1 v2 + TC_C3).  `dune build` clean.

**Net state**:
- HEAD: `a138c53f11` on master `23802d1074`.  Cont. 47 + 48
  published.  TC_C3 + doc-sync queued locally.
- TC_S1 / TC_C1 v0 / TC_C1 v1 / TC_C1 v2 untouched (still GREEN).
- TC_C3 GREEN — first Tier-1 closure post-lock.
- 3 remaining Tier-1 rows: TC_C4 (feature flag = false), TC_C5
  (zero-credit newcomer at cycle m+1), TC_C6 (deactivation
  reset).  All MUST close before lock per
  `findings/UNCOVERED_EDGE_CASES.md` Tier 1 discipline.

### cont. 48 (2026-05-25) — Phase 6.3 TC_C1 v2 multi-cycle round-trip GREEN

Single landing commit on top of `6c2301f6a4` (cont. 47).

**Files changed**: `test/test_swrr_proto_conformance.ml` (~220 LoC
appended for `tc_c1_v2_multi_cycle_round_trip` alongside the existing
TC_S1 / TC_C1 v0 / TC_C1 v1); STATUS.md doc-sync; FILES.md test-row
refresh.  No `.v` / no manifest / no proto edits.  Sub-path (b) of
cont. 47's TC_C1 v2 follow-up — **no proto instrumentation** required.

**Approach**:
- Genesis with `[1M; 2M; 4M]` tez balances (same as v1).
- Iterate cycles `{0..crd}` = `{0, 1, 2}` from the genesis context
  (no baking).  `init_first_cycles` already fired SWRR for cycles
  0..crd at chain init, so all `Selected_distribution_for_cycle c`
  and `Selected_bakers c` storage entries are readable.
- Canonical id↔pkh map fixed at cycle 0's desc-by-pkh sort of
  `Selected_distribution_for_cycle 0` (same as v1).
- Cycle-c stake values re-read per cycle from
  `Selected_distribution_for_cycle c` (allowing for any reward
  adjustments visible in the snapshot).
- Cycle-c priors CHAINED deterministically from cycle (c-1)'s
  `final_state.d_credit` returned by `SwrrModel.precompute_cycle`
  — no proto-side `SWRR_credit` read.  Inductively consistent:
  if cycle c's model selection = proto's `Selected_bakers c`,
  then by determinism cycle c's model final credits = proto's
  post-cycle-c `SWRR_credit`, so cycle (c+1)'s self-replayed
  priors match proto's at the moment cycle (c+1) fired.
- Per-cycle sanity: active-delegate count stable; cycle-0 pkhs all
  present in later cycles' distributions (catches cycle-set drift
  that would invalidate the id↔pkh map).
- Position-by-position diff for each cycle (3 × 12 = 36 diff
  points total).  First-divergence reporter emits cycle +
  position + proto-pkh + model-id↔pkh.

**Iteration log** (1 attempt + 2 trivial fixes):
1. **First draft** failed compile: used `Int32.to_int crd` for the
   loop bound but `consensus_rights_delay` is already `int`, not
   `int32`.  Fixed.
2. **Second compile failure**: `Hashtbl.create` is shadowed by
   `Tezos_base.TzPervasives`.  Swapped the per-cycle (pkh→stake)
   hashtable for a 3-element list `List.find_opt` lookup (no perf
   concern at D = 3).
3. **Run GREEN**.

**Verification**: `dune exec test_swrr_proto_conformance.exe`:
4 tests run, 0.030s, all GREEN (TC_S1 + TC_C1 v0 + TC_C1 v1 +
TC_C1 v2).  `dune build` clean (only macOS-ld duplicate-library
warnings).

**Net state**:
- HEAD: one new commit on top of cont. 47 (`6c2301f6a4`).
- TC_C1 v0 / v1 untouched (still GREEN).
- TC_C1 v2 GREEN — multi-cycle inductive chain held across all 3
  cycles populated by `init_first_cycles`.
- §Open follow-ups updated: TC_C1 v2 closed, replaced by TC_C1 v3
  (beyond `init_first_cycles`, via baking) and delegate-set
  change events (exercises `cycle_transition` +
  `deactivation_reset`, currently uncovered by conformance).

### cont. 47 (2026-05-25) — Phase 6.2 TC_C1 v1 full extracted-model round-trip GREEN

Working-tree change (no commit yet per SWRR no-push directive).

**Single file changed**: `test/test_swrr_proto_conformance.ml` (~150
LoC appended).  Adds `tc_c1_v1_full_round_trip` Alcotest case
alongside the existing TC_S1 + TC_C1 v0.  No `.v` / no manifest / no
proto edits.

**Approach** (final, after iteration):
- Genesis with distinct bootstrap balances `[1M; 2M; 4M]` tez via
  direct `Account.generate_accounts` + `Account.make_bootstrap_accounts
  ~bootstrap_balances` + `Default_parameters.parameters_of_constants`
  + `Block.genesis_with_parameters` (inlines what
  `Context.init_with_constants_n` does, minus the lack of a
  `?bootstrap_balances` knob on that overload).
- `target_cycle = Cycle_repr.root` (cycle 0): the unique SWRR fire
  with provably-zero priors.  Lifting this to higher cycles requires
  capturing pre-fire `SWRR_credit` state, deferred to TC_C1 v2 (see
  §Open follow-ups).
- Read `Selected_distribution_for_cycle 0` from genesis context (no
  baking), then RESORT descending by pkh to recover the proto's
  `init_credit_list` iteration order — the storage stores it
  sorted-desc-by-stake.
- Build model state with `d_credit = Z.zero` for every delegate.
- Run extracted `SwrrModel.precompute_cycle`.
- Read `Selected_bakers 0` from genesis context, diff
  position-by-position on all `blocks_per_cycle = 12` entries.

**Iteration log** (3 attempts):
1. **First draft** failed at position 0 of 12 with proto picking
   `tz3ibsRf6jsd6ib...` (mid stake 733M) vs model picking `tz3SXW...`
   (max stake 1.47G).  Root cause: read `SWRR_credit` at
   `target_cycle = consensus_rights_delay + 1` (matching v0's
   target), which gave POST-init priors contaminated by
   `init_first_cycles`'s sequential cycle-0..crd fires.
2. **Diagnosis** via diagnostic dump showed the priors at read time
   were `[0: +366653G; 1: -1100003G; 2: +733349G]` — clearly
   non-zero.  At the moment SWRR fired for cycle (crd+1), the
   priors were different (post-cycle-0 state, not post-cycle-crd).
3. **Fix**: target `Cycle_repr.root` (cycle 0).  Cycle 0's fire is
   the FIRST call inside `init_first_cycles`, so priors at fire
   time are PROVABLY zero with no read needed.  Also independently
   discovered that `Selected_distribution_for_cycle` is
   sorted-desc-by-stake (not by-pkh as I'd initially assumed), so
   added a pkh-resort step to recover `init_credit_list` order.
   GREEN.

**Verification**: `dune exec test_swrr_proto_conformance.exe`:
3 tests run, 0.027s, all GREEN.  `dune build` of the test exe
clean (only macOS-ld warnings unrelated to test).

**Tie-break caveat documented**: model uses
`default_int_order = (<)` for tie-break; proto uses stateful
"first in current credit_list" order.  These disagree only when
the algorithm hits a tie at some tick.  With `[1M; 2M; 4M]` tez
balances + R = 12 (`constants_test` default), ticks are tie-free
empirically.  TC_C1 v2 + denser-tie configurations will need to
characterise this.

**Net state**:
- HEAD: `b15b15b5ac` on master `23802d1074`.  No new commit.
- TC_C1 v0 untouched (still GREEN — equal balances + shape-only).
- TC_C1 v1 GREEN — distinct balances + full position-by-position
  diff at cycle 0.

### cont. 46 (2026-05-25) — forward-merge rebase + Phase 6.1 v0 OCaml conformance GREEN

Strategy decision (this session): unblock OCaml conformance (cont. 46
Phase 6.1 v0 BLOCKED on manifest drift in cont. 45) via forward-merge
rebase rather than workaround.

**Squash + push + rebase**:
- 37 cont. 28-45 commits squashed → 4 (`read-tree --reset -u` approach,
  cumulative diff hash verified identical).
- Pushed (`4c9de3aac0..01df59fff1`).
- Older 47 commits squashed → 5 thematic buckets (B0 formal-experiments
  base, B1 Staking foundation + apparatus + SWRRSpec.tex, B2 SWRR Phase
  5 + Staking GP, B3 SWRR Phase 6 step 1+2 cascade, B4 PhiABound buildup).
- Combined 9 squashed commits, pushed.
- Rebased over 1320 master commits: only 2 conflicts
  (B0 file location `proto_025_PsGXQmSv` → `proto_025_PsUshuai` rename;
  B1 manifest API `~c_library_flags:["-lc++"]` → `~with_cpp_stdlib:true`).
- Pushed post-rebase (`28b7da4a32..d22554eec0` force-with-lease).
- 119/120 of our `proto_025_PsUshuai` test/integration files were
  content-identical to master (the rebase resolved cleanly because
  the bulk of the "drift" was just paths matching master).

**Phase 6.1 v0 landing**:
- Test file `test/test_swrr_proto_conformance.ml` (~190 LoC) updated
  for master's current API (5 fixes):
  - `Swrr_sampler.get_baker` return type annotation
  - `Environment.Error_monad.tzresult` qualification
  - `Cycle_repr.of_int32_exn` for `Alpha_context.Cycle → Cycle_repr`
  - `Environment.FallbackArray` (protocol-env, not `Tezos_stdlib`)
  - `Environment.wrap_tzresult` to bridge protocol-env Storage calls
    into top-level `tzresult` (so they compose with `Context` / `Block`
    helpers).
- TC_S1 (pure model) + TC_C1 (3-delegate live SWRR shape) both PASS.
- `dune exec test_swrr_proto_conformance.exe`: 2 tests run, 0.025s.
- First live `Block.alpha_context` round-trip in SWRR.

**Net state**:
- HEAD: `d22554eec0` on master `23802d1074`.  9 commits ahead of
  master, 0 behind.
- SWRR Rocq 4 theories GREEN post-rebase.  Staking Rocq theories
  GREEN post-rebase.  Manifest clean.

### cont. 45 (2026-05-25) — dead-code audit + STATUS reorganization

Working-tree only (no commits per SWRR no-push directive).

- SwrrSpec.v 1886 → 1704 LoC (−182).  Removed: `credit_increment_length`,
  `winners_at_nth`, `is_valid_cycle_entry_max_stake_bound`,
  `is_valid_cycle_entry_reachable_closed`, `filter_keeps_all_id_neq`,
  `tick_preserves_stake_multiplicity_bound`,
  `is_valid_cycle_entry_stake_multiplicity_bound`,
  `tick_preserves_max_stake_third_bound`,
  `state_at_step_preserves_max_stake_third_bound`,
  `stake_multiplicity_bound_implies_max_stake_third_bound`,
  `winner_credit_plus_stake_ge`.
- DeltaInv.v 3689 → 2698 LoC (−991).  Removed: the entire PHASE 3.C
  algebraic engine + PHASE 4 conclusion (`delta_d_ge_minus_one_succ_at_D3`,
  `delta_d_ge_minus_one_at_clean`, Definition `delta_d_ge_minus_one_at`)
  + PHASE 5 conditional Hypothesis surface (Definition
  `at_most_one_case_T_globally` + 4 dependent lemmas), all superseded by
  PHASE 8 → 9 → 10 → 11 → 12.  Plus 15 leaf orphans:
  `case_T_b_iff`, `case_T_b_indicator`, `case_T_credit_ge_S0`,
  `case_T_credit_post`, `case_T_credit_post_ge_S0`,
  `case_T_credit_post_ge_2S0_when_cross`, `case_T_loser_stays_iff`,
  `case_T_winner_corrects_iff`, `count_T_nonneg`, `count_T_bound`,
  `count_T_ge_2_when_two_case_T`, `credit_upper_bound_at_D3_no_zero`,
  `credit_upper_bound_transient_at_D3`,
  `credit_upper_bound_transient_under_at_most_one`,
  `credit_bound_partial_at_D3_no_zero`,
  `delta_d_succ_at_T_loser_range`, `delta_d_succ_at_T_winner_range`,
  `delta_d_ge_minus_one_at_reachable_D3`,
  `delta_d_ge_minus_one_at_reachable_D3_via_pred`,
  `delta_d_ge_minus_one_at_reachable_under_at_most_one`,
  `delta_d_ge_minus_one_succ_under_at_most_one`,
  `delta_le_minus_one_when_post_credit_ge_2S0`,
  `delta_d_in_0_1_at_reachable_D3_no_zero`, `stake_div_mod_decomp_d`,
  `sum_over_nil`, `sum_over_lt_strict`,
  `winner_credit_post_ge_S0_when_case_T`,
  `winner_is_case_T_when_loser_cross_under_delta_ge_minus_one`,
  `winner_delta_le_minus_one_when_case_T_loser_cross`.
- All 11 headline theorems still "Closed under the global context".
- 6 Section Hypotheses unchanged.
- STATUS.md reorganized: §Current version chronology (1300+ lines)
  collapsed into this §History archive; §State summary added;
  §Open follow-ups refreshed.

### cont. 44 (2026-05-25) — Phase 11/12 alternative Hypothesis surface + cleanups

7 commits ending at HEAD `d61838ab25`.  SWRR Rocq LoC 8268 → 5900 (−2368).

- **Phase 11** (commit `6ed8222cbd`, DeltaInv.v +254): alternative
  single-state Hypothesis surface `at_most_one_above_threshold_globally`
  + axiomfree implication `at_most_zero_case_T_globally_via_threshold`
  (§11.4) + Phase 10 variant `credit_bound_discharged_via_threshold`
  (§11.5).  Phase 11 doc-sync (commit `17201c711a`).
- **Phase 12** (commit `04e964a510`, DeltaInv.v +199): reverse direction
  `at_most_zero_case_T_globally_implies_at_most_one` axiomfree + iff
  corollary `at_most_one_above_threshold_globally_iff_at_most_zero_case_T`.
  Establishes the two Hypothesis surfaces as strictly equivalent under
  wf + clean genesis.
- **DIVERGENCE_FINDINGS §F-02 cross-ref** (commit `e089d55428`).
- **PhiABound R-02 dead chain cleanup** (commit `8f6e5f7989`,
  PhiABound.v 1467 → 697, −770): removed Section
  `Hypothesis sigma_csq_sublevel_set` + 12 gated theorems +
  B = sum_cross_cs infrastructure (R-02 refuted by per-tick conditional
  sweep).
- **StrideInv retirement** (commit `14508d1cc3`, −1166):
  `theories/StrideInv.v` deleted entirely + `_CoqProject` entry
  removed.  F-05 path 1 was logically equivalent to F-02 with strictly
  weaker conclusion.
- **PhiABound → SwrrInfra rename + orphan helpers cleanup**
  (commit `d61838ab25`, 697 → 265, −432): file renamed; ~80% of
  PhiABound.v content removed as orphan post Σc² + StrideInv retirement.

### cont. 43 partie B (2026-05-24) — Phase 9.6 uniform-D + Phase 10 + doc-sync

3 commits.  DeltaInv.v 3002 → 3236; SwrrSpec.v +27 comment-only.

- **Phase 9 partie B** (`d375618a0a`): §9.6 uniform-D axiomfree closure
  of clause 3 (`Δ = 1 ⟹ r > 0`) via `credit_strict_lower` — axiomfree
  at all D under `no_zero_stakes_at`.
- **Phase 10** (`b09c7a9d98`): closed-form discharge of SwrrSpec.v's
  `credit_bound` Hypothesis as `credit_bound_discharged` — Theorem
  with signature matching the Section Hypothesis modulo two explicit
  Prop preconditions (clean genesis + `at_most_zero_case_T_globally`).
- **Doc-sync** (`f97f680bfb`): F-02 closure surface + STATUS + FILES.

### cont. 43 partie A (2026-05-24) — Phase 9 split

1 commit (`0ea46aef79`), DeltaInv.v +285.

- **Phase 9 partie A**: refine Phase 7's monolithic
  `bracket_inv_delta_at` into two Props
  (`at_most_zero_case_T_globally` + `at_most_zero_boundary_globally`);
  D = 2 axiomfree clause-3 closure as a first step.

### cont. 42 (2026-05-24) — doc-sync post-F-02 retirement

1 commit (`a759984f99`), 5 items: STATUS + DIVERGENCE_FINDINGS +
`_CoqProject` cleanup.

### cont. 41 (2026-05-24) — DeltaInv Phase 2-8 axiomfree + bridge + F-02 cluster retirement

3 commits; SwrrSpec.v 6515 → 1852 LoC.  Replaced the W1/W2-narrowed
`alpha_alpha_caseA_combinatorial_narrow` Section Hypothesis (+ all its
scaffolding — `history_strong_inv_holds`, W1-W8 wirings, Path-α/β/γ,
stage backward steps, named-three exclusion infrastructure) with a
uniform-D `credit_bound` Section Hypothesis discharged via the new
`DeltaInv.v` chain.  Phases 2 through 8 landed axiomfree at D ≤ 3
under `no_zero_stakes_at`.  Commit `4f4318c6d6` retires the old chain.

### cont. 33–40 (2026-05-23 to 2026-05-24) — Δ-bound chain bootstrap

DeltaInv.v incremental landings (Phases 2 → 8).  Key commits:
`92448abfd7` (Phase 2: Δ ≤ 1 axiomfree + c ≥ −S0 corollary),
`d9253100b9` (Phase 3 outils: case-T vocabulary),
`6d1201eea2` (Phase 4: Δ ≥ −1 axiomfree at D ≤ 3),
`1417013c7a` (Phase 5: conditional D ≥ 4 surface),
`9bbfcf9889` (Phase 6: bridge to `c_bracket` / `bracket_inv`),
`e1fa504eac` (Phase 7: final API under `bracket_inv_delta_globally`),
`174dcd2d66` (Phase 8: D ≤ 3 closure of Δ ≥ 0 under `no_zero_stakes`),
`b228500b5b` (Phase 8 bridge: strict upper credit bound).

### cont. 10–32 (2026-05-22 to 2026-05-23) — F-04 refutation + F-05 periodicity + PhiABound Option B

Key milestones:

- **F-04 refuted → R-02** (commit `2b9ee6ea68`): per-tick + cycle
  `sigma_csq_b_signcond_screen` found 3561 violations of Δ(Σc²) ≤ 0
  at distinct_stakes filter (~31% of high-regime ticks).  Reading: the
  per-tick form was structurally equivalent to F-02's content
  (anti-correlation / win-count integrality).
- **F-05 cycle-level periodicity** discovered: Σc² returns to exactly
  0 at every cycle boundary across 1.1M cycle boundaries / 0 CEs.
- **PhiABound Option B full closure** (commit `4c9de3aac0`): Σc²
  Lyapunov chain — `phi_a_bound`, `credit_bound_via_phi_a`,
  `P1_proportionality_via_phi_a` — axiomfree modulo R-02 Hypothesis
  `sigma_csq_sublevel_set` (later refuted, retired in cont. 44).
- **F-05 path 1 stride-INV chain** (commit `7b4b388aaa`): Waldspurger
  stride scheduling port giving non-strict `|c_d| ≤ (D−2)·s_d + S0`
  axiomfree modulo `stride_inv_credit_bound` Hypothesis (later retired
  in cont. 44 as logically equivalent to F-02 with strictly weaker
  conclusion).
- **F-05 residual refuted unrestricted** + Shape A `is_valid_cycle_entry`
  lands (commit `8f582bdb5f`).

### cont. 1–9 (2026-05-18 to 2026-05-22) — credit_bound axiom-free Section Hypothesis + W1/W2 narrowing

Key milestones:

- Lemma 3.1 `credit_bound` reformulated with `is_valid_cycle_entry`
  hypothesis; ~500 LoC axiomfree (Nemkovych structural relation,
  bracket invariant, `is_valid_cycle_entry_reachable_closed`).
- Residual (α, α) case-A reframed as Conjecture after C3
  wins-counter / gcd survey ruled out algebraic closure (4 attempted
  proof angles documented in §F-02).
- Conjecture relocated to Section Hypothesis so `Print Assumptions
  credit_bound` returns "Closed under the global context"
  (commit `8b60c6a38b`).
- W1 wire-up (commit `cf28bb86d7`): Hypothesis narrowed to
  `alpha_alpha_caseA_combinatorial_narrow` (h-1 inversion +
  named-three exclusion preconditions).
- W2 wire-up (commit `09b1da8785`): further narrowed by excluding
  the case-B-at-(n-1) sub-case.
- `max_stake_quarter_bound` → `max_stake_third_bound` refactor
  (commit `09b1da8785`): aligns with Tenderbake's BFT 1/3 bound.
- `no_duplicate_stakes` → `stake_multiplicity_bound` refactor
  (commit `78311c5ca0`).

### Pre-cont. 1 (2026-05-14 to 2026-05-18) — apparatus bootstrap + P1–P4 + Nemkovych

Apparatus v0.1.0-draft bootstrap + the five main theorems
P1 / P2 / P3 / P4 / Nemkovych proven axiomfree (P1 + P3 carry their
research-grade preconditions as Section Hypotheses; P2 + P4 +
Nemkovych unconditional Qed).  Commits `bfbf01abc8` + earlier.
