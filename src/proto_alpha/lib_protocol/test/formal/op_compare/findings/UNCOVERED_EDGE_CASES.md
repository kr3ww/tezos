# Uncovered edge cases — op_compare

Per apparatus CMBT chain link 6 (added 2026-06-09 during the
criterion-#2 retrofit). Seeded from `STATUS.md §Known gaps`.

| # | Gap | Tier | Status |
|---|---|---|---|
| 1 | Manual transcription link `operation_repr.ml` → `OpCmpFunction.v` — a divergence introduced by future proto edits to `compare_operation_weight` is not caught automatically (no co-derivation/diff-test); the 10 sign-agreement conformance cases are the live cross-check | trust-root | OPEN (mitigation: conformance suite; a co-derivation or broader random diff-test would strengthen the link) |
| 2 | TC6 / TC10 are model-only (heavyweight double-consensus evidence and aggregate-attestation inputs are impractical to construct through the production API) | conformance | ACCEPTED (documented in `STATUS.md §Conformance tests`) |
