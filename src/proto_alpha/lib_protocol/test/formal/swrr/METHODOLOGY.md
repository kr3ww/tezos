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

## Credit-bound closure architecture (transition-parametric)

The credit upper bound (`c < 2·S0`, Lemma 3.1) is the project's hard
research front (F-02). Its closure is structured as a **single
transition-parametric primitive with several discharge faces** — the
proof-side counterpart to the tie-break-oracle discipline above.

**Transition-parametric closure — APPLICATION DELETED (cont. 104), lesson
retained.** A transition-parametric closure (`credit_upper_bound_via_transition`
and its `tick`/`tick_mtf` instances + abstract-P / competitive faces) was built
to prove the conditional `c < 2·S0` once for any "tick-like" transition.  That
ENTIRE machinery was **deleted in cont. 104**: `c < 2·S0` is FALSE
(F-02 RESOLVED-NEGATIVE; clean-entry CE `2.045·S0` on the real `tick` AND
`tick_mtf`), so there was nothing for it to close.  The shipped credit bounds
(`credit_lower_bound`, `credit_upper_bound_unconditional`) are unconditional and
hold for `tick` directly; the fairness guarantee is the unconditional
exact-period result.

**Methodological lesson (apparatus-promotable; survives the deletion).** When
the spec keeps an abstract choice (here, the tie-break order) but the proto's
realisation is *dynamic* (move-to-front, recency-based) and cannot instantiate
that abstraction, the right move is to prove the property over the TRANSITION
(a behavioural interface: state-invariant preservation + the one structural fact
the proof uses) rather than over the abstraction — the spec's worst case and the
proto's real rule then share a single closure.  *Caveat learned the hard way:*
this technique relocates difficulty but does not reduce it.  Here the discharge
target (`at_most_one_near2S0`) turned out to be FALSE, so the elegant shared
closure closed nothing — verify the TARGET property is true (small-parameter
sweep on the real transition) before investing in a parametric closure for it.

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
- [x] Zero `Admitted` + zero `Axiom` + zero `admit` tactic across the 4
      ACTIVE theories (`SwrrSpec`, `SwrrMtf`, `SwrrInfra`, `SwrrExtraction`;
      `StaticInsufficiency` was deleted cont. 104).  `Print Assumptions`
      reports "Closed under the global context" for every named headline
      theorem.  **Since cont. 104 (F-02 RESOLVED-NEGATIVE, the dead `c < 2·S0`
      framework DELETED) the headline is FULLY AXIOM-FREE.**  The SOLE
      remaining Section `Hypothesis` on the spec is `no_consecutive_repeats`
      (F-03) — a caller-supplied ∀-bound PREMISE, NOT a global axiom
      (acceptable per `~/.claude/skills/formal-apparatus/docs/methodology.md`
      §CMBT completeness chain item 3; documented in
      `findings/DIVERGENCE_FINDINGS.md` §F-03).  AXIOM-FREE theorems
      ("Closed under the global context"): `P1_proportionality` (honest RHS
      `≤ D·S0`), `P2_determinism`, `P4_conservation`,
      `nemkovych_structural_relation`, `credit_lower_bound`,
      `credit_upper_bound_unconditional` (`c ≤ (D−1)·S0`), `credit_bound`
      (now axiom-free), `orbit_periodic_at_reduced_period` +
      `selected_count_exact_over_period` (the exact-period fairness headline);
      `P3_dispersion` carries only `no_consecutive_repeats`.  The former
      `DeltaInv.v` discharge chain (Phases 1–12, `credit_bound_discharged`,
      `credit_strict_lower`, the threshold-surface iff) was SUPERSEDED by the
      2·S0 rewrite (cont. 41+) and the transition-parametric closure;
      `DeltaInv_legacy.v` is unbuilt history (cont. 66).  The earlier R-02
      `sigma_csq_sublevel_set` (PhiABound.v) and F-05 path 1
      `stride_inv_winner_loser_residual` (StrideInv.v) Hypotheses + gated
      chains were removed cont. 44.
- [x] `test/` with a model↔proto differential conformance check —
      `test/test_swrr_proto_conformance.ml` runs 19 Alcotest scenarios (TC_S1
      pure-model smoke + TC_C1 v0/v1/v2/v3 multi-cycle round-trip +
      TC_C3..TC_C13 closing Tier-1/Tier-2/Tier-3 MUST-cover + Tier-4 row 3 +
      TC_F02 + TC_F02b), each differencing the extracted model against live
      `proto_alpha` via `Block.alpha_context`.  Pre-lock policy-mandated
      coverage satisfied for Tier 1–3 (all rows closed cont. 47–59); Tier 4
      partial (1/3 covered).  Suite GREEN at 19 tests / 0.362s (last run
      cont. 62; unaffected by the cont. 87–90 work, which adds only axiom-free
      `theories/` lemmas and touches neither the extracted model nor
      `SwrrExtraction.v`).
- [x] `test_helpers/coverage_probe.ml` (7-dim tuple)
- [x] `findings/` with both audit docs (`DIVERGENCE_FINDINGS.md`,
      `UNCOVERED_EDGE_CASES.md`)
- [x] `report/` with `REPORT.md` + `BENCHMARKS.md` (dual-axis table
      stubbed; no bake-off run yet)

## Specialisations

None at v0.1. Any future apparatus override would be recorded as a new
file under `policy/` (e.g. `policy/policy_overrides.md`) with rationale;
no such file exists yet.
