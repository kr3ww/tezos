# Divergence findings — op_compare

Per apparatus CMBT chain link 6 (stub added 2026-06-09 during the
criterion-#2 retrofit; the project completed 2026-04-04, before the
apparatus existed).

No model-vs-proto divergences were recorded during development: the 10
Alcotest sign-agreement conformance cases
(`conformance_test/test_op_cmp_model_conformance.ml`, running BOTH
`Operation.compare` and the extracted
`OpCmpFunction.compare_operation_weight` on matching inputs) all passed
from first landing.

| Finding | Status | Notes |
|---|---|---|
| _(none)_ | — | — |

New findings (if maintenance work surfaces any) follow the apparatus
finding template and the two-phase triage of the central
`CONFORMANCE_POLICY.md` (apparatus copy — this Grade B project carries
no verbatim policy library).
