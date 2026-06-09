# SWRR — Consolidated report

End-of-phase narrative report. Updated at major milestones (phase
completions, version locks, retrofit-validation passes).

## 1. Overview

SWRR (Stake-Weighted Round Robin) is `proto_alpha`'s deterministic baker-
selection algorithm, replacing the alias-method sampler with a per-cycle
precomputed sequence of length B = 10800. Credits accumulated per delegate
provide both intra-cycle fairness (stake-proportional, with bounded error)
and inter-cycle compensation (under-served delegates carry surplus credit
forward). This project delivers a Rocq formal model of SWRR + a
multi-tier conformance/PBT harness against the live `Swrr_sampler` module.

## 2. Architecture

3-layer. The 4-layer architecture is not needed because SWRR contains no
rate-aware logic (no issuance, no compound fees, no reward formula); the
spec is a pure deterministic function on `(stakes, credits, ≺_𝒟) →
Selected`. Realised by **2 Rocq theories**: relational+executable spec
(`theories/SwrrSpec.v`) → extraction (`theories/SwrrExtraction.v` →
`extraction/SwrrModel.ml`, Zarith-backed) → conformance + PBT harness
(`test_helpers/`, `test/`).

## 3. Spec source-of-truth

`SWRRSpec.tex` v0.1 (LOCKED 2026-05-14). PDF rendered at `SWRRSpec.pdf`. The
Rocq theory `theories/SwrrSpec.v` mirrors the LaTeX statements; the pre-lock
LaTeX-Rocq reconciliation pass holds.

**The spec is FULLY AXIOM-FREE with ZERO research-grade Section Hypotheses.**
`Print Assumptions` reports "Closed under the global context" for every
headline result; `grep -E 'Admitted|admit'` over `theories/*.v` returns 0.
The only Section variables are the model *parameters* (`B_pos`, the abstract
tie-break `order_*`, `R_pos`) which discharge into theorem types on section
close — not global axioms.

Open spec gaps: none at v0.1. The tie-break order `≺_𝒟` is intentionally
left abstract; the conformance harness treats it as a ValidationMachine
oracle, and every shipped guarantee is tie-break-invariant.

## 4. Property ↔ lemma evidence map

Final post-F-02/F-03 state. Every row is an axiom-free Rocq theorem in
`theories/SwrrSpec.v` ("Closed under the global context").

| Spec property | Rocq theorem | Statement |
|---|---|---|
| Fairness (exact-period proportionality) — *the* guarantee | `selected_count_exact_over_period` | over one orbit period R = S0/gcd each delegate is selected exactly s_i/gcd times — deviation 0 |
| Orbit periodicity (credits) — F-06 | `orbit_periodic_at_total_stake`, `orbit_periodic_at_reduced_period` | from a clean valid entry all credits return to 0 after S0 (resp. the sharper R = S0/gcd) ticks |
| Orbit periodicity (full state) — F-05 | `orbit_returns_to_entry`, `orbit_returns_to_entry_reduced` | `state_at_step R st = st` as a full list equality (not just credits) |
| Credit bound (Lemma 3.1) — unconditional | `credit_lower_bound` + `credit_upper_bound_unconditional`, assembled in `credit_bound` | −S0 < c ≤ (D−1)·S0 |
| P1 proportionality | `P1_proportionality` | \|Selected_i·S0 − B·s_i\| ≤ D·S0 |
| P3 bounded selection discrepancy (reframed from temporal dispersion) | `selection_discrepancy_bound` | \|k_i(n)·S0 − n·s_i\| ≤ D·S0 for every prefix n |
| P4 conservation | `P4_conservation` | Σ credits conserved (= 0 from a clean entry) |
| Nemkovych structural relation | `nemkovych_structural_relation` | c_i(n) = n·s_i − w_i·S0 |

Resolved-negative / closed (see §8): F-02 (`c < 2·S0`) and F-03
(`no_consecutive_repeats` / `s_i ≥ S/3`) are FALSE and were deleted; C2
(harmonic `c < H(D)·S0`) is an empirically-validated reachability conjecture,
CLOSED-not-proven.

## 5. Conformance + PBT shape

Five-tier assurance chain (CMBT completeness):

1. **Per-cycle differential** (Alcotest `test_swrr_proto_conformance`):
   SymbolicMachine extracts model output for one cycle; ValidationMachine
   drives the live proto for the same cycle; compare position-by-position
   (where tie-break-determinate) or at the tie-break-invariant aggregate.
2. **Per-query baker lookup**: for sampled `(level, round)` pairs, compare
   `Swrr_sampler.get_baker` with spec's `baker_at` (TC_C7).
3. **Cross-cycle carry**: ≥ 3 consecutive cycles exercise credit carry-over
   (TC_C1 v3, TC_C10a/b, TC_C13).
4. **PBT** (M1): a GRAMMAR of stake-shape families (`Swrr_generators`) ×
   proven-invariant + metamorphic oracles (`Swrr_oracles`) on the certified
   extraction. Two tiers — QCheck2 quick (`test/swrr_pbt.ml`) + Monolith-native
   long (`test/bakeoff/swrr_monolith_native.ml`).
5. **Model-vs-proto differential** (M1f): one representative clean entry per
   eq-class runs BOTH `SwrrModel.precompute_cycle` and the real
   `Swrr_sampler.select_bakers_at_cycle_end`, asserting agreement on the
   tie-break-robust quantities (`test/swrr_model_proto_diff.ml`).

SCREEN-FIDELITY: every generator/screen drives the proto or the certified
extraction, never a reimplemented tick.

## 6. Test intensity

- Alcotest conformance scenarios: 20 (`test_swrr_proto_conformance`, all GREEN)
  — Tier-1 4/4, Tier-2 3/3, Tier-3 6/6, **Tier-4 3/3** (multi-actor rows closed
  at M3 via the PBT grammar + the model-vs-proto differential).
- PBT quick (QCheck2): 3000 random + 6000 deterministic scenarios, 0 oracle
  violations, 212 entry-config eq-classes.
- PBT long (Monolith-native): 1-hour run = 254 909 scenarios, 0 divergences,
  288 eq-classes (count decelerating toward saturation: 258→275→288 over
  12 s→40 s→1 h).
- Model-vs-proto differential: 49 representatives (1 per clean proto-feasible
  eq-class), 0 win-count / final-credit divergences, 0 reconstruction
  mismatches.
- Step-level projection checks: 151 (see `STATUS.md` §Test intensity for the
  per-scenario breakdown).
- F-02 empirical: 11.6 M model scenarios + proto cycle-boundary + intra-cycle
  checks; `#{c+s ≥ 2·S0} = 0` across all families; reachable sup max\|c\|/S0 =
  1.46 (the 2·S0 ceiling is unreachable — F-02 RESOLVED-NEGATIVE).

## 7. Coverage

See `BENCHMARKS.md` for the dual-axis table. Eq-class (structural) axis is the
lock signal: 275 (Monolith), 212 (QCheck2), 49 (proto differential); every
proto-feasible clean eq-class carries ≥ 1 model-vs-proto differential check.
Source-cov is a non-signal here (one tiny algorithm; the only instrumentable
target is the extraction-bloat-dominated model — see `BENCHMARKS.md`
§Source-cov), with the differential standing in as the proto-side assurance.

## 8. Open findings

See `../findings/DIVERGENCE_FINDINGS.md`. **No open findings.**

- F-02 (credit upper bound `c < 2·S0`): RESOLVED-NEGATIVE — false under
  `max_stake_third` alone (clean-entry CE c = 2.045·S0 on the real `tick`);
  framework deleted, shipped ceiling is the unconditional (D−1)·S0.
- F-03 (temporal dispersion / P3 `consecutive ⟹ s_i ≥ S/3`):
  RESOLVED-NEGATIVE — false (confirmed on the certified extraction AND the
  real `Swrr_sampler`); SWRR does not guarantee anti-consecutiveness by
  design. Reframed to `selection_discrepancy_bound`.
- F-05 (cycle-level periodicity at P = total_stake): CLOSED, covered-by-theorem
  (`orbit_returns_to_entry` + `_reduced`).
- C2 (harmonic tightening `c < H(D)·S0`): CLOSED-not-proven — an
  empirically-validated reachability conjecture (no static-state inductive
  invariant; all four routes exhausted). The headline is independent of C2.
- F-07/F-08/F-09: triaged watch-only at the Phase-7 lens-3 audit.

## 9. Acknowledgements

Reference materials:

- Nemkovych, O. *Weighted Rights Allocation for L1 (SWRR / MinVAlloc /
  LowVAlloc / SSSA): Design Document.* Nomadic Labs / Université Paris Cité,
  September 2025. (primary spec source)
- *Leader Selection in the New Protocol: From Alias Sampling to Deterministic
  Weighted Scheduling (SWRR).* Tezos Agora post (draft), 2026.
- Reynouard, P. *Variance-reducing allocation primitives (MinVAlloc,
  LowVAlloc) for proof-of-stake leader selection.* Working note, 2025.
- Astefanoaei, N. et al. *Tenderbake: A Solution to the Block-Finality
  Problem in Tezos.* Tezos Foundation, 2022.

Proto-side implementation: `proto_alpha/lib_protocol/swrr_sampler.{ml,mli}`,
authored by Nomadic Labs (c) 2025.
