# Agent preamble — SWRR formal component

Mandatory first read for any AI coding agent (Claude or otherwise) tasked with
work inside `src/proto_alpha/lib_protocol/test/formal/swrr/`.

**Read `~/.claude/skills/formal-apparatus/SKILL.md` first** for the apparatus-
level conventions: session workflow, sub-commands, context-management,
coverage policy. This file then covers SWRR-specific constraints. The template
scaffold ships with the installed skill (`~/.claude/skills/formal-apparatus/
project-template/`; source repo `gitlab.com/nomadic-labs/private/formal-apparatus`).

## Project in one paragraph

A 3-layer Rocq formal model of `proto_alpha`'s SWRR (Stake-Weighted Round
Robin) baker-selection mechanism: round-0 precomputation via a deterministic
credit-tracking lottery, deeper-round derivation via cyclic shift of 3
positions per round, cross-cycle credit persistence, and deactivation-driven
credit reset. Specifies four properties — exact proportionality (P1),
determinism (P2), bounded selection discrepancy (P3), and conservation (P4) —
plus a credit-bound cycle invariant. Source of truth: `SWRRSpec.tex` v0.1 (5 pages,
LOCKED 2026-05-14). Conformance target: `Swrr_sampler` in
`proto_alpha/lib_protocol/swrr_sampler.ml`, behind feature flag
`swrr_new_baker_lottery_enable`. Governing policies live verbatim under
`policy/`.

## Repository layout

Markdown docs follow the staking project's organisation:

- `policy/` — normative governance (CONFORMANCE / DIVERGENCE / BENCHMARK /
  SESSION_POLICY, PBT_STACK; copies from the formal-apparatus repo's
  `policy/`, the single source)
- `findings/` — audit outputs (DIVERGENCE_FINDINGS, UNCOVERED_EDGE_CASES)
- `report/` — external narratives (REPORT, BENCHMARKS)
- `history/` — session log (JOURNAL)

Root keeps daily entry-points: STATUS, FILES, METHODOLOGY, AGENT_PREAMBLE,
COVERAGE_INSTRUCTIONS, SWRRSpec.tex, SWRRSpec.pdf.

## Mandatory reading, in this order

1. `policy/CONFORMANCE_POLICY.md` — §"The one rule", §"Tool discipline",
   §"Failure triage"
2. `SWRRSpec.tex` (or `SWRRSpec.pdf`) — §1 Overview, §2 Notation, §4 Properties
3. `METHODOLOGY.md` — §"Conformance shape", §"Testing strategy", §"Tie-break
   discipline"
4. `STATUS.md` — §"Trust root", §"Known gates", §"Open findings"
5. `report/BENCHMARKS.md` — §"Tool choice" (once first bake-off runs)
6. `test_helpers/swrr_machine.ml` — step ADT, env, `SymbolicMachine`,
   `ValidationMachine`
7. `test_helpers/coverage_probe.ml` — 7-dim eq-class tuple
8. `findings/UNCOVERED_EDGE_CASES.md` — catalogue of scenarios NOT in current
   coverage
9. `COVERAGE_INSTRUCTIONS.md` — task templates to strengthen coverage

Read all nine before writing code. Budget ~25 minutes.

## Hard constraints

### Policy

- Every new `.ml` executable under `test/` must call at least one
  `lib_protocol` symbol in its body. `policy/CONFORMANCE_POLICY.md` §"What
  counts as a `lib_protocol` symbol" enumerates the qualifying list. For SWRR
  the canonical entry points are `Swrr_sampler.select_bakers_at_cycle_end`,
  `Swrr_sampler.get_baker`, and `Swrr_sampler.reset_credit_for_deactivated_delegates`.
- New PBT tests use **QCheck2** (quick) or **Monolith-native** (long), per
  `policy/PBT_STACK.md`. No other PBT libraries (no bam, no Crowbar, no AFL
  on stateful workloads).
- Hand-written Alcotest is ALLOWED only under `test/regressions/` and only
  tied to a specific Finding (`policy/CONFORMANCE_POLICY.md` §"Tool discipline
  Exception"). Every regression file starts with a comment linking to the
  Finding it reproduces.

### Assertions

- **Strict integer equality** on projected fields. No tolerance, no rounding
  slack. The credit bound (`Lemma 3.1` in the spec) guarantees the model and
  proto agree bit-for-bit on credit arithmetic; the harness must not paper
  over off-by-one mismatches.
- For stateful tests, assert **after every step**, not only at the end. Each
  cycle-end tick and each `get_baker(level, round)` query is a step.

### Tie-break discipline

The spec's `≺_𝒟` (`SWRRSpec.tex` §2 Notation 2.4) is abstract — the proto's
realisation depends on `credit_list` mutation order during
`select_bakers_at_cycle_end` and is documented as unspecified at
`swrr_sampler.ml:179-197`. The conformance harness MUST NOT predict the
proto's tie-break; instead, when a tie occurs, the SymbolicMachine consults
the ValidationMachine's selected baker and uses it as the spec's chosen
`≺_𝒟`-minimum. This is the CMBT-bridge for the §2.4 abstraction. See
`METHODOLOGY.md` §"Tie-break discipline" for details.

### Failure handling

When a conformance test in `test/` fails:

- Do NOT install a gate without classification
- Do NOT modify the spec without classification
- Phase 1 (harness-bug triage) is autonomous — follow
  `policy/CONFORMANCE_POLICY.md` §"Conformance test fails — two-phase triage"
- Phase 2 (spec-vs-proto classification) is user-gated. Fill the Finding
  template, present it, stop. Wait for classification (`a`, `a'`, `b`, `c`,
  or `UNCLASSIFIED`) before any further action.

### Scope discipline

- Do not touch `.v` files under `theories/` unless the task is explicitly
  about a spec change. Fixture changes, generator changes, new tests, and
  documentation edits do not require spec changes.
- Keep each commit to a single concern.

### Reporting

- Update `STATUS.md` §"Test intensity" when test counts change.
- Update `report/BENCHMARKS.md` when eq-class numbers change.
- Append a one-line session entry to `history/JOURNAL.md` (Date / Duration /
  Topic / Outcome).

### LaTeX source-of-truth

Per apparatus policy: pre-lock, LaTeX and Rocq co-evolve. Post-lock, every
spec change goes into `SWRRSpec.tex` FIRST; Rocq follows.

Pre-lock reconciliation pass mandatory: side-by-side diff of LaTeX statements
vs Rocq theorem signatures. Drift blocks lock. SWRRSpec.tex v0.1 has six
definitions, one lemma, and four theorems; `theories/SwrrSpec.v` must mirror
all eleven signatures bit-for-bit.

## Known audit gaps

- All four properties (P1 proportionality, P2 determinism, P3 bounded
  selection discrepancy, P4 conservation) and Lemma 3.1 (credit bound) are
  proven axiom-free ("Closed under the global context", 0 `Admitted`).
- Tie-break composition with the staking subsystem's delegate-iteration order
  is unmodelled; see `METHODOLOGY.md` §"Composition boundary".

See `findings/UNCOVERED_EDGE_CASES.md` for the full catalogue.
