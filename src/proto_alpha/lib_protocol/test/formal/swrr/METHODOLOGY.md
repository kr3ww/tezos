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

**Why parametric on the transition, not the order.** The spec keeps `≺_𝒟`
an abstract STATIC total order, so the worst-order bound is `2·S0`. But the
proto's actual tie-break is move-to-front — DYNAMIC (recency-based), and no
static order expresses it. So rather than parametrise the bound over the
order, we parametrise the *closure proof* over the TRANSITION itself.

- **The primitive** — `credit_upper_bound_via_transition`
  (`theories/SwrrSpec.v` §4.y‡) proves `c < 2·S0` ONCE for any "tick-like"
  transition `T` satisfying an interface: `T` preserves `wf_state` and
  `max_stake_third_bound`, and admits a per-step preservation of `c < 2·S0`
  given `at_most_one_near2S0`. The per-step lemma depends ONLY on the winner
  being the argmax of augmented credit `c+s` — the credit dynamics are
  identical across tie-breaks; only the winner *selection* and list
  *reordering* differ.
- **Two transition instances** —
  - `tick` (abstract static order) → `credit_upper_bound_tick_via_transition`.
  - `tick_mtf` (proto move-to-front, `theories/SwrrMtf.v` §E) →
    `credit_upper_bound_mtf_via_transition`. The interface lemmas transfer
    because `tick_mtf`'s output is a PERMUTATION of the same per-tick credit
    map (`move_to_front` only reorders): `In`, `total_stake`, the cap, the
    state correspondence, and the winner-is-argmax property are all
    permutation-invariant. **Verified by `Compute` on the real `tick_mtf`
    before refactoring** (winner = argmax `c+s`, recurrence
    `M' = max(P¹−S0,P²)`) per the verify-before-proving discipline.
- **Three discharge faces** of the same primitive, each exposing the open
  D≥6 obligation in a different but equivalent form:
  - `credit_upper_bound_via_abstract_P` — single-state `P_inv` (cont. 90: now
    a thin corollary of the `tick` instance, via `reachable_in_cycle ↔
    reachable_via tick`).
  - `credit_upper_bound_mtf_via_transition` — the proto rule directly.
  - `credit_upper_bound_via_competitive` — a trajectory/competitive-analysis
    premise (`opt ≤ S0` + `c < S0 + opt`), the CE3-immune shape.

**Methodological lesson (apparatus-promotable).** When the spec keeps an
abstract choice (here, the order) but the proto's realisation is *dynamic*
and cannot instantiate that abstraction, prove the property over the
TRANSITION (a behavioural interface: state-invariant preservation + the one
structural fact the proof actually uses) rather than over the abstraction.
The spec's worst case and the proto's real rule then share a single closure;
the discharge difficulty is unchanged across instances (here, the F-02
trajectory wall is identical for `tick` and `tick_mtf` — see
`notes/P_CHARACTERIZATION.md` §7.1/§7.2), but the *target* and *relevance*
are concretised to the real proto rule (empirical ceiling 1.23·S0).
Compute-verify that the substrate transfers to the dynamic transition before
refactoring.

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
- [x] Zero `Admitted` + zero `Axiom` + zero `admit` tactic across the 5
      ACTIVE theories (`SwrrSpec`, `SwrrMtf`, `SwrrInfra`,
      `StaticInsufficiency`, `SwrrExtraction`).  `Print Assumptions` reports
      "Closed under the global context" for every named theorem — full
      breakdown in `STATUS.md` §"Assumption audit (cont. 90)".  The SOLE
      assumption — F-02 `at_most_one_near2S0` on valid entries — is a
      research-grade Section `Hypothesis at_most_one_near2S0_inv`
      (`SwrrSpec.v`); on `End` it discharges into the *type* of
      `credit_bound` / `credit_upper_bound` / `credit_upper_bound_via_phantom`
      as an explicit ∀-bound, caller-supplied PREMISE — NOT a global axiom
      (acceptable per `~/.claude/skills/formal-apparatus/docs/methodology.md`
      §CMBT completeness chain item 3; documented in
      `findings/DIVERGENCE_FINDINGS.md` §F-02 with 5-layer empirical
      validation).  `no_consecutive_repeats` (F-03) is the second such
      Hypothesis.  Headline AXIOM-FREE theorems (carry no F-02 premise):
      `P1_proportionality`, `P2_determinism`, `P3_dispersion`,
      `P4_conservation`, `nemkovych_structural_relation`, `credit_lower_bound`,
      the credit-bound closure primitive `credit_upper_bound_via_transition`
      with its `tick` / `tick_mtf` instances and the abstract-P / competitive
      faces, and `optimal_le_S0` (achievable optimum ≤ S0);
      `credit_upper_bound_at_D5` is fully unconditional for D≤5.  The former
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
