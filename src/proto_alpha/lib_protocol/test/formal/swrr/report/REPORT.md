# SWRR — Consolidated report

End-of-phase narrative report. Updated at major milestones (phase
completions, version locks, retrofit-validation passes).

## 1. Overview

SWRR (Stake-Weighted Round Robin) is `proto_alpha`'s deterministic baker-
selection algorithm, replacing the alias-method sampler with a per-cycle
precomputed sequence of length R = 10800. Credits accumulated per delegate
provide both intra-cycle fairness (stake-proportional, with bounded error)
and inter-cycle compensation (under-served delegates carry surplus credit
forward). This project delivers a 3-layer Rocq formal model of SWRR + a
conformance harness against the live `Swrr_sampler` module.

## 2. Architecture

3-layer. The 4-layer architecture is not needed because SWRR contains no
rate-aware logic (no issuance, no compound fees, no reward formula); the
spec is a pure deterministic function on `(stakes, credits, ≺_𝒟) →
Selected`. Layers: relational spec (`theories/SwrrSpec.v`) → executable
model (`extraction/SwrrModel.ml`, Zarith-backed) → conformance harness
(`test_helpers/swrr_machine.ml`).

## 3. Spec source-of-truth

`SWRRSpec.tex` v0.1 (LOCKED 2026-05-14). 5 pages / 323 LaTeX lines / 6
definitions + 1 lemma + 4 theorems + 4 notations + 2 remarks. PDF rendered
at `SWRRSpec.pdf`. The rocq theory `theories/SwrrSpec.v` mirrors the LaTeX
statements bit-for-bit (LaTeX-Rocq reconciliation pass mandated pre-lock by
apparatus).

Open spec gaps: none at v0.1 — the tie-break order `≺_𝒟` is intentionally
left abstract; the conformance harness treats it as a ValidationMachine
oracle.

## 4. Conformance shape

Two granularities of differential:

1. Per-cycle round-0 sequence: SymbolicMachine extracts model output for one
   cycle; ValidationMachine drives the proto for the same cycle; compare
   position-by-position.
2. Per-query baker lookup: for sampled `(level, round)` pairs covering
   round 0, round 1, and round >> 0, compare `Swrr_sampler.get_baker` with
   spec's `baker_at`.

Cross-cycle: at least three consecutive cycles to exercise credit carry-over.

## 5. Trust root

See `STATUS.md` §"Trust root". Summary: R = 10800, shift = 3, total stake
> 0, `≺_𝒟` as harness oracle, composition with staking via input
parameters, Zarith for credit arithmetic, `swrr_new_baker_lottery_enable =
true`.

## 6. Test intensity

- Alcotest scenarios: 0
- Conformance Tezt tests: 0
- Step-level projection checks: 0

(Phase 5 ships a compile-only scaffold; first numbers land at Phase 6.)

## 7. Coverage

See `BENCHMARKS.md` for the dual-axis table.

## 8. Open findings

See `../findings/DIVERGENCE_FINDINGS.md`. None at end of Phase 5.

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
