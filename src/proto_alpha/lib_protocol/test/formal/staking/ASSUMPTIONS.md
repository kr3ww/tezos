# ASSUMPTIONS — staking

The trusted computing base (TCB) enumeration and claim-status registry
for the staking formal project (apparatus v1.2 retrofit; COMPLETE
2026-05-18, maintenance only). `scripts/check-project.sh` (apparatus
repo) enforces currency: every ASSUMED/AXIOMATIZED entry in
`proof-ledger/proof-ledger.json` must have a row here.

Status words are the apparatus's five-verdict vocabulary
(`~/.claude/skills/formal-apparatus/docs/verdicts.md`): **PROVEN /
TESTED / FALSIFIED / ASSUMED / UNKNOWN** — no synonyms. The words
"secure" and "correct" may not appear unqualified as conclusions in
this project's reports.

## Claim registry

| Component / Property | Status | Basis | Assumptions | Out-of-scope rationale |
|---|---|---|---|---|
| 16 LaTeX Key Properties (24 anchored principal theorems across ConsensusStakingSpec / NetworkStakingSpec / BakingRights / AdaptiveIssuance) | PROVEN | Rocq 9.1.0, `proof-ledger/proof-ledger.json` | none (zero-axiom whitelist) | — |
| Extracted `StakingModelZ` ≅ Gallina model | ASSUMED | Rocq extraction (unverified printer) | extraction + OCaml in TCB | mitigated: 63-test suite (16 QCheck + 24 Alcotest + 10 proto conformance + 13 stateful PBT) — TESTED |
| Live proto ≅ model (lib_protocol via Block.alpha_context) | TESTED | proto conformance + ValidationMachine stateful PBT (Denounce active, two-baker) | harness projection layer in TCB | Finding 2 (slash split) OPEN — see findings/ |
| Network-level wrapper (NetworkStakingSpec/Model) | PROVEN (Rocq layers) | zero Admitted (session 32) | extraction/harness phases 4–6 deferred | UNKNOWN at conformance tier until Phase 6 lands |

## Universal TCB rows (every CMBT project; do not delete)

| Item | Status | Mitigation |
|---|---|---|
| Rocq extraction printer (Gallina → OCaml) | ASSUMED | conformance tests (QCheck2 quick + Monolith-native long) against the live target |
| OCaml compiler + runtime | ASSUMED | established compiler trust; host CI |
| Rocq kernel soundness | ASSUMED | TOOLCHAIN.lock floor (≥ 9.1.0); ~1 critical soundness bug/year historically — pin is a mitigation, not an elimination |
| Timing and side-channel behavior | OUT OF SCOPE | no timing model in the specification |

## Section Hypotheses in force

Model parameters (constants D R Sp G L W K E P p_db N) live as Section
variables and discharge into theorem types on Section close — they are
visible preconditions in the recorded ledger types, not hidden
assumptions (note the let-binding-contamination anonymous `Z` after
the named vars in some NetworkStakingModel wf-lemma types; see
project memory).

| Hypothesis | File | Validation sweep | Finding |
|---|---|---|---|
| (none research-grade) | | | |
