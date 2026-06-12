# ASSUMPTIONS — swrr

The trusted computing base (TCB) enumeration and claim-status registry
for the swrr formal project (apparatus v1.2 retrofit; spec LOCKED at
v0.1, 2026-06-09). `scripts/check-project.sh` (apparatus repo)
enforces currency: every ASSUMED/AXIOMATIZED entry in
`proof-ledger/proof-ledger.json` must have a row here.

Status words are the apparatus's five-verdict vocabulary
(`~/.claude/skills/formal-apparatus/docs/verdicts.md`): **PROVEN /
TESTED / FALSIFIED / ASSUMED / UNKNOWN** — no synonyms. The words
"secure" and "correct" may not appear unqualified as conclusions in
this project's reports.

## Claim registry

| Component / Property | Status | Basis | Assumptions | Out-of-scope rationale |
|---|---|---|---|---|
| 14 anchored spec theorems (P1/P2/P4, credit bounds, orbit periodicity, selection-discrepancy — superset of the 10 lock headliners) | PROVEN | Rocq 9.1.0, `proof-ledger/proof-ledger.json` | none (zero-axiom whitelist) | — |
| Extracted `SwrrModelZ` ≅ Gallina spec | ASSUMED | Rocq extraction (unverified printer) | extraction + OCaml in TCB | mitigated: 20/20 conformance + QCheck2 (212 eq) + Monolith 1 h (254 909 scenarios, 288 eq, 0 divergences) + 49-rep proto differential — TESTED |
| Live proto sampler ≅ spec (`Swrr_sampler`) | TESTED | model-vs-proto differential, conformance Tiers 1–4 | serialization/projection layer in TCB | — |
| P3 dispersion (original `s_i ≥ S/3` form) | FALSIFIED | F-03 resolved-negative (2026-06-08); reframed to `selection_discrepancy_bound` (PROVEN) | — | counterexample on certified extraction + live sampler |

## Universal TCB rows (every CMBT project; do not delete)

| Item | Status | Mitigation |
|---|---|---|
| Rocq extraction printer (Gallina → OCaml) | ASSUMED | conformance tests (QCheck2 quick + Monolith-native long) against the live target |
| OCaml compiler + runtime | ASSUMED | established compiler trust; host CI |
| Rocq kernel soundness | ASSUMED | TOOLCHAIN.lock floor (≥ 9.1.0); ~1 critical soundness bug/year historically — pin is a mitigation, not an elimination |
| Timing and side-channel behavior | OUT OF SCOPE | no timing model in the specification |

## Section Hypotheses in force

ZERO research-grade Section Hypotheses (lock state 2026-06-09; the two
earlier candidates F-02/F-03 were FALSIFIED and removed — see
`findings/DIVERGENCE_FINDINGS.md`).

| Hypothesis | File | Validation sweep | Finding |
|---|---|---|---|
| (none) | | | |
