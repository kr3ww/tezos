# Divergence findings — clst

Per apparatus CMBT chain link 6 (stub added 2026-06-09 during the
criterion-#2 retrofit; the project completed 2026-04-07, before the
apparatus existed).

No open model-vs-proto divergences: the 7 pure-arithmetic Alcotest
conformance cases TC1–TC7 (`test/test_clst_conformance.ml`, vs
`Staking_pseudotoken_repr` / `Tez.mul_ratio`) and the 3 block-baking
Tezt integration cases TC8–TC10 (`test/test_clst_integration.ml`) all
pass. The one boot-case divergence found during development
(S=0, L>0 mint rate) was fixed 2026-04-15 and is pinned by TC5.

| Finding | Status | Notes |
|---|---|---|
| S=0,L>0 boot-rate case | CLOSED 2026-04-15 | model fixed; pinned by TC5 |

New findings (if maintenance work surfaces any) follow the apparatus
finding template and the two-phase triage of the central
`CONFORMANCE_POLICY.md` (apparatus copy — this Grade B project carries
no verbatim policy library).
