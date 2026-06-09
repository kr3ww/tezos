# Divergence findings — validation

Per apparatus CMBT chain link 6 (stub added 2026-06-09 during the
criterion-#2 retrofit; the project completed before the apparatus
existed).

No model-vs-proto divergences were recorded during development: the 15
integration conformance cases C1–C15
(`test/integration/test_validation_conformance.ml`, calling the
production `validate.ml` / `apply.ml`) all passed at completion.

The one soundness gap encountered during development was a MODEL-design
issue, not a proto divergence: in the pre-V19 two-state model, sequence
soundness (`co_valid → safe_to_apply`) was unprovable (validate read a
stale snapshot while apply evolved state). The V19 unified-`world`
redesign closed it — `soundness` / `soundness_prefix` are Qed and
axiom-free (see `JOURNAL.md §Phase V19/V20`).

| Finding | Status | Notes |
|---|---|---|
| _(none)_ | — | — |

New findings (if maintenance work surfaces any) follow the apparatus
finding template and the two-phase triage of the central
`CONFORMANCE_POLICY.md` (apparatus copy — this Grade B project carries
no verbatim policy library).
