# Agent preamble — staking formal component

Mandatory first read for any AI coding agent (Claude or otherwise) tasked
with work inside `src/proto_alpha/lib_protocol/test/formal/staking/`.

**Read `~/.claude/skills/formal-apparatus/SKILL.md` first** for the
cross-component apparatus: session workflow, sub-commands, context-
management, coverage policy, new-project bootstrap (`/formal-init`),
audit framework, feedback discipline. This file then covers
staking-specific constraints. The template scaffold ships with the
installed skill (`~/.claude/skills/formal-apparatus/project-template/`;
source repo `gitlab.com/nomadic-labs/private/formal-apparatus`).

## Project in one paragraph

A 4-layer Rocq formal model of the `proto_alpha` consensus staking
mechanism (T1 stake, T2 request-unstake, T3 reward, T4 tick-cycle, T5
denounce, T6 finalize, T7 change-delegate) + Zarith-backed OCaml
extraction + conformance testing against the live `proto_alpha`
implementation. Zero `Admitted` across all `.v` files at time of
writing. Source of truth: `StakingSpec.tex`. Governing policy:
`policy/CONFORMANCE_POLICY.md` v3.

## Repository layout

Markdown docs are organised into four subdirs:

- `policy/` — normative governance (CONFORMANCE / DIVERGENCE / BENCHMARK / SESSION_POLICY, PBT_STACK)
- `findings/` — audit outputs (DIVERGENCE_FINDINGS, UNCOVERED_EDGE_CASES, DOCS_AUDIT_PUNCHLIST)
- `report/` — external narratives (REPORT, BENCHMARKS)
- `history/` — session log + retired plans (JOURNAL, PHASE_6_6_PLAN)

Root keeps daily entry-points: STATUS, FILES, METHODOLOGY, AGENT_PREAMBLE, COVERAGE_INSTRUCTIONS.

## Mandatory reading, in this order

1. `policy/CONFORMANCE_POLICY.md` — §"The one rule", §"Tool discipline", §"Failure triage"
2. `METHODOLOGY.md` — §"Conformance shape", §"Testing Strategy"
3. `STATUS.md` — §"Trust root", §"Known gates", §"Known findings"
4. `report/BENCHMARKS.md` — §"Tool choice", §"S2 — Level B stateful bake-off"
5. `test_helpers/staking_machine.ml` — types, env, `SymbolicMachine`, `ValidationMachine`
6. `test_helpers/staking_generator.ml` — step vocabulary and guards
7. `test_helpers/staking_differential.ml` — fixed-scenario patterns, boundary pools
8. `findings/UNCOVERED_EDGE_CASES.md` — catalogue of scenarios NOT in current coverage
9. `COVERAGE_INSTRUCTIONS.md` — task templates to strengthen coverage

Read all nine before writing code. Budget ~25 minutes.

## Hard constraints

### Policy

- Every new `.ml` executable under `test/` must call at least one
  `lib_protocol` symbol in its body. `policy/CONFORMANCE_POLICY.md`
  §"What counts as a `lib_protocol` symbol" enumerates the qualifying
  list.
- `model_checks/` is closed for new files. Land under `test/` or
  `test/regressions/`.
- New PBT tests use **bam** (primary) or **QCheck2** (runner-up), per
  `report/BENCHMARKS.md` §"Tool choice". Monolith and Crowbar stay in
  the bake-off suite as regression signals. AFL is reserved for Level A
  arithmetic fuzzing; it is NOT used on Lwt-based stateful conformance.
- Hand-written Alcotest is ALLOWED only under `test/regressions/` and
  only tied to a specific Finding (`policy/CONFORMANCE_POLICY.md`
  §"Tool discipline Exception"). Every regression file starts with a comment
  linking to the Finding it reproduces.

### Assertions

- **Strict integer equality** on projected fields. No tolerance, no
  rounding slack. The only documented exemption is `TC_P5` (slash
  percentage scaled by ×100). Any other soft-equality is a bug or must
  be declared in `STATUS.md` §"Known gaps" with a Finding entry.
- For stateful tests, assert **after every step**, not only at the end.
- Default projection fields:
  - `stk_self_stake = own_frozen(baker)`
  - `stk_staked_frozen = external_frozen(baker)`
  - `stk_total_shares = staking_denominator(baker)`

### Failure handling

When a conformance test in `test/` fails:

- Do NOT install a gate.
- Do NOT modify the spec.
- Do NOT add `expected-failure` or `skip` markers.
- Phase 1 (harness-bug triage) is autonomous — follow
  `policy/CONFORMANCE_POLICY.md` §"Conformance test fails — two-phase triage".
- Phase 2 (spec-vs-proto classification) is user-gated. Fill the Finding
  template, present it, stop. Wait for classification (`a`, `a'`, `b`,
  `c`, or `UNCLASSIFIED`) before any further action.

### Scope discipline

- Do not touch `.v` files under `theories/` unless the task is explicitly
  about a spec change. Fixture changes, generator changes, new tests,
  and documentation edits do not require spec changes.
- Keep each commit to a single concern. Do not bundle an enabler (e.g.
  multi-staker harness) with a regression test that depends on it —
  land the enabler first so bisect can isolate any regression.

### Reporting

- Update `STATUS.md` §"Test intensity" when test counts change.
- Update `report/BENCHMARKS.md` §"S2-T3 Level B bake-off" or the
  relevant tier table when eq-class numbers change.
- Append a one-line session entry to `history/JOURNAL.md`.

## Known audit gaps (short list)

See `findings/UNCOVERED_EDGE_CASES.md` for the full catalogue. Headlines:

- ~~`ChangeDelegate` is symbolic-only~~ — **graduated to
  ValidationMachine 2026-04-22 (Mandate A.2)** via
  `Op.delegation staker None`; verified by
  `test/regressions/test_staking_a2_change_delegate_conformance.ml`.
  Not yet in the random `genopt_step` generator — post-undelegate
  `ExternalStake` is a documented divergence edge.
- 100% slash is unreachable at the default test fixture (`p_db = 5`,
  `staking_machine.ml:120`). The `apply_slash_violates_i18`
  counterexample from `Shares.v:655–663` (Finding 22) is never injected
  into the extracted model by any test.
- Single external staker only (`staker_addr = [2]`,
  `staking_machine.ml:40`). Multi-staker interactions not tested.
- Auto-extracted `StakingModelZ.ml` coverage is 43%. Facade 85%. Total
  52%.
- Policy strict-equality rule is in tension with
  `SharesProtocol.v` `slash_pct_da_bounded` (proven `proto − spec ≤ 1`,
  not equality).

Coverage-strengthening work is organised in `COVERAGE_INSTRUCTIONS.md`
as three independent mandates: **Enablers**, **Regressions**, **Bake-off
coverage**.

Documentation-hygiene and framing items from the same audit are tracked
separately in `findings/DOCS_AUDIT_PUNCHLIST.md` as items D.1 – D.8. These are
documentation-only edits (D.1, D.2, D.4, D.7, D.8) plus three items
that involve proof or test work (D.3, D.5, D.6). They compose in any
order with the coverage mandates.
