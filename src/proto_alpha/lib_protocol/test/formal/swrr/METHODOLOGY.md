# SWRR formal — METHODOLOGY

Per-project methodology document. Specialises the apparatus-level methodology
in `~/.claude/skills/formal-apparatus/docs/methodology.md` for SWRR.

## Architecture

**3-layer** (no rate-aware / issuance / compound-fee logic; SWRR is a pure
deterministic function on `(stakes, credits, ≺_𝒟) → Selected`). The
apparatus's 4-layer architecture downgrades to 3 layers when Phase 0
detects no rate-aware logic; for SWRR the downgrade is correct.

- **Layer 1 — Relational spec** (`theories/SwrrSpec.v`): record types
  `delegate_state`, `network_state`, operational semantics for
  `tick`, `precompute_cycle`, `baker_at`, `cycle_transition`,
  `deactivation_reset`; properties P1–P4 + Lemma 3.1.
- **Layer 2 — Executable model** (`extraction/SwrrModelZ.ml` + facade
  `extraction/SwrrModel.ml`): Zarith-backed extraction; the precomputation
  iterates the tick R times to produce a `Selected : array(delegate)`.
- **Layer 3 — Conformance harness** (`test_helpers/swrr_machine.ml`):
  `SymbolicMachine` runs the Layer-2 model; `ValidationMachine` triggers the
  live proto via `Block.bake_until_next_cycle` plus
  `Plugin.RPC.consensus_committee_size`-equivalent helpers; the differential
  asserts strict equality on (i) per-cycle `Selected` arrays and (ii) every
  `get_baker(level, round)` lookup.

## Spec source-of-truth

The authoritative specification is `SWRRSpec.tex` (LaTeX) v0.1. The PDF
rendered from it (5 pages, 264 KB) is the canonical artefact for external
reviewers. `theories/SwrrSpec.v` is the implementation that backs the LaTeX;
pre-lock spec changes go to LaTeX FIRST, then Rocq, then the LaTeX-Rocq
reconciliation pass. Post-lock, this discipline becomes a hard rule.

## Conformance shape

The differential between the extracted model and live `proto_alpha` is
projected at two granularities:

1. **Per-cycle round-0 sequence**. The harness drives the
   `ValidationMachine` through one full cycle, captures the proto's
   `Selected_bakers` FallbackArray, and compares it position-by-position
   against the `SymbolicMachine`'s extracted output. Mismatch at any index
   ⇒ divergence.
2. **Per-query baker lookup**. For sampled `(level, round)` pairs covering
   round 0, round 1, and a few large rounds, the harness queries
   `Swrr_sampler.get_baker` and compares with the spec's
   `baker_at(level, round)`.

Cross-cycle: the harness runs at least three consecutive cycles to exercise
the credit carry-over (Def 3.5) and asserts the model and proto agree on
the cycle-start credit vector for cycle m+1.

## Tie-break discipline

The spec's `≺_𝒟` (Notation 2.4) is abstract. The proto's tie-break is
"the FIRST delegate seen with maximum credit during the fold over
`credit_list`", and `credit_list`'s iteration order MUTATES every tick
(winners go to the head; losers are pushed in fold-order). The proto's
docstring at `swrr_sampler.ml:118-120` documents this as "unspecified".

**Implication**: the harness MUST NOT try to predict the proto's tie-break.
Instead, the SymbolicMachine takes the ValidationMachine's observed
selected-baker as the spec's `≺_𝒟`-minimum oracle whenever a tie occurs.
This is the CMBT-bridge for the §2.4 abstraction: tie-break is exported to
the harness, not internalised in the spec.

This pattern composes cleanly with P2 (determinism): once `≺_𝒟` is fixed
for a cycle (regardless of how), the rest of the precomputation is
deterministic. The proto's `≺_𝒟` is fixed within a cycle by its initial
`stakes_pk` ordering at `select_bakers_at_cycle_end`'s entry.

## Composition boundary

SWRR consumes from the staking subsystem:

- `stakes_pk` — per-delegate stake snapshot for the target cycle
- the active delegate set (those with `stake > 0`)

SWRR exports to consensus:

- `Selected(level)` for `round = 0`
- `baker(level, round)` for `round ≥ 1`

The staking project's CMBT bridge (e.g., `SharesProtocol.v`,
`AdaptiveIssuanceConforms.v`) is the model for SWRR's eventual
composition-side conformance. v0.1 keeps the composition boundary as
explicit input parameters (`stakes : list (delegate × Z)`); cross-project
composition is deferred to v0.2 or a separate bridge module.

## Testing strategy

The project applies the apparatus's dual-axis coverage policy:

- **Domain axis**: `test_helpers/coverage_probe.ml` instruments every PBT
  scenario with a 7-dim eq-class tuple: `(delegate_count,
  round, stake_distribution_shape, prior_credit_bucket, selection_event,
  tie_present, cycle_offset)`. Eq-class count over time tracks domain
  saturation. Plateau threshold per `~/.claude/skills/formal-apparatus/
  docs/coverage.md`.
- **Source axis**: `bisect_ppx` on `lib_protocol/swrr_sampler.ml` when
  feasible. Note: `bisect_ppx_ppx` is currently incompatible with
  `Context.Proof.(tree t)` syntax in `tezos_smart_rollup_wasm_in_memory.ml`
  (per apparatus memory `feedback_rocq_extraction.md` and the staking
  project's `report/BENCHMARKS.md §Open follow-ups`); the project tracks
  source-cov as best-effort until the upstream issue resolves.

PBT layer:
- Quick tests: **QCheck2** (CI / Tezt-default budget)
- Long runs: **Monolith-native** (5-min smoke on generator update + optional
  full duration). Per apparatus `policy/PBT_STACK.md` the canonical PBT
  stack is QCheck2 + Monolith-native; no other libraries.

Hand-written conformance:
- Alcotest under `test/regressions/` for specific findings (per
  `policy/CONFORMANCE_POLICY.md` §"Tool discipline Exception").

## Trust root

Enumerated in `STATUS.md` §"Trust root". Summary: R, shift = 3, total stake
> 0, tie-break as ValidationMachine oracle, composition with staking via
input parameters, Zarith for credit arithmetic.

## Failure triage

Two-phase per `policy/CONFORMANCE_POLICY.md` §"Conformance test fails —
two-phase triage":

- **Phase 1** (harness-bug triage, autonomous): check generator, projection,
  bootstrap fixture, feature-flag state (`swrr_new_baker_lottery_enable =
  true` must be set for ValidationMachine).
- **Phase 2** (spec-vs-proto classification, user-gated): fill the Finding
  template in `findings/DIVERGENCE_FINDINGS.md`, present it, stop. Wait for
  classification (`a`, `a'`, `b`, `c`, or `UNCLASSIFIED`).

## CMBT completeness chain status

Required 7 links. Update as the project builds out.

- [x] `theories/` with Rocq spec
- [x] `extraction/` mapping spec to OCaml/Zarith
- [x] Zero `Admitted` + zero `Axiom` + zero `admit` tactic across
      `theories/`.  `Print Assumptions` reports "Closed under the global
      context" for all eleven named headline theorems:
      `SwrrSpec.v` carries `P1_proportionality`, `P2_determinism`,
      `P3_dispersion`, `P4_conservation`, `nemkovych_structural_relation`;
      `DeltaInv.v` carries `credit_bound_discharged` (Phase 10
      closed-form discharge of SwrrSpec.v's `Hypothesis credit_bound`),
      `credit_bound_discharged_via_threshold` (Phase 11.5 alternative
      surface), `at_most_one_above_threshold_globally_iff_at_most_zero_
      case_T` (Phase 12 iff equivalence),
      `at_most_zero_case_T_globally_via_threshold` (Phase 11.4),
      `at_most_zero_case_T_globally_implies_at_most_one` (Phase 12
      reverse direction), `credit_strict_lower` (§ 9.6 uniform-D
      axiomfree clause-3 closure under `no_zero_stakes_at`).
      Research-grade Section `Hypothesis` declarations remain as
      explicit theorem preconditions (acceptable per
      `~/.claude/skills/formal-apparatus/docs/methodology.md` §CMBT
      completeness chain item 3): `credit_bound` (F-02, uniform-D,
      replacing the retired narrow form 2026-05-24 cont. 41) and
      `no_consecutive_repeats` (F-03), both in `SwrrSpec.v`.  Both
      documented in `findings/DIVERGENCE_FINDINGS.md` (§F-02, §F-03)
      with empirical validation.  The earlier R-02
      `sigma_csq_sublevel_set` (in `PhiABound.v`) and F-05 path 1
      `stride_inv_winner_loser_residual` (in `StrideInv.v`)
      Hypotheses + their gated theorem chains were removed in cont. 44
      (PhiABound.v renamed to SwrrInfra.v after 80% content cleanup;
      StrideInv.v deleted entirely); see §R-02 §Disposition and
      §F-05 path 1 retirement.
- [x] `test/` with conformance harness — `test/test_swrr_proto_conformance.ml`
      runs 19 Alcotest scenarios (TC_S1 pure-model smoke + TC_C1 v0/v1/v2/v3
      multi-cycle round-trip + TC_C3..TC_C13 closing Tier-1/Tier-2/Tier-3
      MUST-cover + Tier-4 row 3 + TC_F02 + TC_F02b) via live
      `Block.alpha_context` integration.  Pre-lock policy-mandated coverage
      requirement satisfied for Tier 1–3 (all rows closed cont. 47-59);
      Tier 4 partial (1/3 covered).  Suite GREEN at 19 tests / 0.362s
      (last verified cont. 62).
- [x] `test_helpers/coverage_probe.ml` (7-dim tuple)
- [x] `findings/` with both audit docs (`DIVERGENCE_FINDINGS.md`,
      `UNCOVERED_EDGE_CASES.md`)
- [x] `report/` with `REPORT.md` + `BENCHMARKS.md` (dual-axis table
      stubbed; no bake-off run yet)

## Specialisations

None at v0.1. Any future apparatus override would be recorded as a new
file under `policy/` (e.g. `policy/policy_overrides.md`) with rationale;
no such file exists yet.
