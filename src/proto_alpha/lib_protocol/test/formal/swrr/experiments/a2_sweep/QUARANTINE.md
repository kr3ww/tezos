# a2_sweep — QUARANTINED (reimpl screens), cont. 75 (2026-05-30)

All 31 exploratory screens that lived in this directory have been **removed**.
Every one of them stepped a **hand-reimplemented SWRR tick** (`proto_tick` /
local `tick`/`step`), never the protocol code being formalized nor the
certified extraction.  That is a `SCREEN-FIDELITY` violation of
`policy/CONFORMANCE_POLICY.md §"Exploratory screens must run the proto code
being formalized"` (added cont. 74) and apparatus memory
`feedback-screens-must-run-proto`.

The reimpls disagreed with each other and with proto (cont. 73 reimpl claimed
`A^{(1)}→2`, `A^{(2)}→1.655`, ceiling 1.77; the real proto gives `A^{(1)}≤1.55`,
`A^{(2)}≤1.23`, ceiling 1.23).  Their numbers are **void** and must not be
cited.

## Replacement

`test/swrr_proto_probe.ml` is the single compliant triage instrument.  It drives
the **real `Swrr_sampler.select_bakers_at_cycle_end`** and reconstructs the
per-tick credit orbit via the Nemkovych identity `c_d(n) = n·s_d − k_d(n)·S0`,
self-checked against proto's stored `SWRR_credit` (0 mismatches / 7156 runs).
As of cont. 75 it measures both the **G-pillar** (ceiling, A^{(1)}, A^{(2)},
I2@S0, I2@2·S0) and the **R-pillar** (win-count discrepancy `|k_d(n)−n·w_d|`
with one-sided deficit/surplus, periodicity `P=S0`, descending-order
robustness, mainnet-shape) — so it subsumes everything the orbit-measurement
screens below were trying to compute.

Proto-faithful ground truth (cont. 75 probe, blocks_per_cycle=252):

| quantity | ASC | DESC | mainnet-shape |
|---|---|---|---|
| sup max\|c\|/S0 (ceiling) | 1.2302 | 1.2302 | 0.8400 |
| sup A^{(1)}/S0 | 1.5517 | 1.5517 | 1.0000 |
| sup A^{(2)}/S0 | 1.2302 | 1.2302 | 0.8400 |
| max #{c+s ≥ S0}   (I2@S0)   | 2 | 2 | 1 |
| max #{c+s ≥ 2·S0} (I2@2·S0) | 0 | 0 | 0 |
| sup win-count discrepancy | 1.2302 | 1.2302 | 0.8400 |
| sup deficit / surplus | 1.2302 / 0.8750 | 1.2302 / 0.8750 | 0.8400 / 0.8400 |
| periodicity P=S0 violations | 0/3576 | 0/3576 | 0/4 |

## Removed screens (source is in git history at `69e4fd7ed2`)

### Orbit-measurement screens — subsumed by the probe (G+R pillars)

| screen | measured | now in probe |
|---|---|---|
| `a2_sweep.ml` | multi-order A2 sweep | ASC/DESC passes |
| `a2_asymptote.ml` | A^{(2)} asymptote | sup A^{(2)} |
| `a2_one_s0_screen.ml` | A^{(2)} < 1 @ S0 | A^{(2)}, I2@S0 |
| `a2_two_thresholds_screen.ml` | A2 @ S0 and @ 2·S0 | I2@S0, I2@2·S0 |
| `at_most_one_near2s0_screen.ml` | #{c+s ≥ 2·S0} | max #{c+s ≥ 2·S0} |
| `near2s0_hunt.ml` | near-2·S0 hunt | I2@2·S0, ceiling |
| `ceiling_maxhunt.ml` | ceiling hunt | sup max\|c\|/S0 |
| `asymptotic_probe.ml` | asymptotic ceiling | sup max\|c\|/S0 |
| `structured_ceiling_screen.ml` | `[1^a;g^b]` ceiling | structured family + ceiling witness |
| `argmax_c_freq_sweep.ml` | win frequency | win-count discrepancy |
| `min_win_freq_sweep.ml` | min win frequency | win-count discrepancy |
| `diff_pair_sweep.ml` | `\|c_i−c_j\|` span | deficit/surplus |
| `ce_touch_find.ml` | search `c=S0` (CE-TOUCH) | ceiling, I2@S0 |
| `lex_ce_find.ml` | lex tie-break CE (CE-LEX) | ASC/DESC order-robustness |
| `mainnet_sweep.ml` | mainnet distribution | mainnet-shape pass |
| `nodup_sweep.ml`, `nodup_sweep_extended.ml` | distinct-stake sweep | covered by cap-satisfying multisets |
| `third_sweep.ml` | `max_stake_third` precondition sweep | cap_ok enforced in probe |
| `stake_weighted_p1_screen.ml` | stake-weighted P1 (R-01) | win-count discrepancy |

### Dead local-invariant-route screens — §6.10/§6.12 ruled these out

These tested *local* (single-state / per-tick-inductive) invariants as
discharge routes for the 2·S0 Hypothesis.  cont. 68/69 + the cont. 74 probe
proved all such routes wall (I2@S0 is false on the orbit; the Hypothesis is a
*reachability* property — the only live route is the reachable-win-count /
balanced-words (Tijdeman) characterization, NOT a local invariant).

| screen | dead route |
|---|---|
| `stride_inv_screen.ml` | Waldspurger pairwise stride invariant (CE2) |
| `static_induct_screen.ml` | static tick-inductiveness of at_most_one (CE3) |
| `j3_ce_verify.ml` | verify the J3 static-inductiveness CE |
| `lyapunov_screen.ml`, `lyapunov_boundedness_screen.ml` | Lyapunov on credit |
| `phi_a_sweep.ml`, `phi_potential_screen.ml` | Φ = Σ(c+s)₊ potential (O(D)) |
| `sigma_csq_cycle_screen.ml`, `sigma_csq_cycle_screen_extended.ml`, `sigma_csq_b_signcond_screen.ml` | Σc² monotonicity (Option B, retired) |
| `topcount_screen.ml` | fixed-threshold descent on the count of highs |
| `edf_maxdeficit_screen.ml` | EDF/LLF deadline-feasibility import (killed cont. 73) |

## Going forward

Any new exploratory screen MUST step `Swrr_sampler` (proto) or
`SwrrModel.tick` / `SwrrModel.precompute_cycle` (certified extraction) — never
a hand reimpl.  Prefer extending `test/swrr_proto_probe.ml`.  `/formal-check`
runs a SCREEN-FIDELITY scan over `experiments/` that alerts on any local
`tick`/`step` recomputing credit-increment→argmax→deduct by hand.
