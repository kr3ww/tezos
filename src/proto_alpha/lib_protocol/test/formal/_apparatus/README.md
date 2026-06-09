# `_apparatus/` — formal-project template directory

This directory is the **static scaffold** for new formal-verification projects under `src/proto_alpha/lib_protocol/test/formal/`. It is consumed by the Formal Apparatus Claude Code skill at `/formal-init` Phase 5.

## What is this?

The Formal Apparatus is a reusable bundle that bootstraps new formal projects with everything the staking project (and earlier formal-experiments) learned. This directory is **one of its three components**: the in-repo template that gets copied into a new project's directory at bootstrap time.

The other two components live outside the tezos repo:
- The **Claude Code skill** at `~/.claude/skills/formal-apparatus/` (runtime activation + sub-command routing)
- The **memory bundle** at `~/.claude/skills/formal-apparatus/memory/` (15 distilled feedback memories)

## How is this used?

You should **not** copy from this directory manually. The recommended path is:

1. In Claude Code: type `/formal-init <project-name>` (or describe what you want in natural language)
2. The apparatus runs the 7-phase bootstrap flow
3. At Phase 5, it copies the contents of this directory into your new project's target dir, stamps `{project_name}` placeholders, and generates project-specific Spec.v matching your locked LaTeX

## Contents

- `policy/` — five normative policy docs (CONFORMANCE / DIVERGENCE / BENCHMARK / SESSION / PBT_STACK)
- `STATUS.md.template`, `FILES.md.template`, `METHODOLOGY.md.template`, `AGENT_PREAMBLE.md.template`, `COVERAGE_INSTRUCTIONS.md.template` — daily entry-point docs
- `Spec.tex.template` — LaTeX skeleton; the source of truth at end-of-project
- `theories/_Spec.v.template` — Rocq theory skeleton matching the LaTeX
- `extraction/_Extraction.v.template` — Rocq → OCaml/Zarith extraction config
- `test_helpers/coverage_probe.ml.template` — MANDATORY first artifact (Hashtbl-backed eq-class probe)
- `test_helpers/_machine.ml.template` — symbolic + validation machine skeleton
- `test/dune.template` — dune config for the conformance test executable
- `findings/DIVERGENCE_FINDINGS.md.template`, `findings/UNCOVERED_EDGE_CASES.md.template` — audit doc stubs
- `report/REPORT.md.template`, `report/BENCHMARKS.md.template` — narrative + dual-axis coverage table stubs
- `history/JOURNAL.md.template` — session-log stub

## Apparatus version

This template is at version **1.0.0** — **LOCKED 2026-06-09**. Both lock
criteria passed: validated end-to-end against SWRR (criterion #1, locked
at spec v0.1) and retrofit-tested against the 5 pre-existing formal
projects — staking (Grade A), token / op_compare / validation / clst
(Grade B) — per the skill-side `RETROFIT.md` tracker (criterion #2). One
rule revision was taken during the retrofit: the Conformance-grades
amendment (`SKILL.md §Conformance grades` — full rule set mandatory for
apparatus-native projects; proof hygiene never waived for the legacy
cohort, heavy artifacts recorded-optional there).

See `~/.claude/skills/formal-apparatus/VERSION.md` for the authoritative lock state.
