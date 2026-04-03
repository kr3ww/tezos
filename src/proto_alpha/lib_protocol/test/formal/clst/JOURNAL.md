# CLST Formal Specification — Development Journal

## Phase G–H: Extending to All 15 Transitions (2026-04-03)

### Motivation

The initial formal specification (Phases A–F) covered 11 of the 15 CLST
transitions. The four missing transitions were those with trivial
semantics from a token-accounting perspective:

- `register_delegate` — sets a delegate entry in protocol context; no effect on token ledger
- `update_delegate_parameters` — adjusts baker parameters; no effect on token ledger
- `unregister_delegate` — removes a delegate entry; no effect on token ledger
- `import_ticket_from_implicit` — alias for `import_ticket` (the implicit-account restriction is enforced at the protocol level, not the contract level)

### What was done

**Rocq theories:**

- `CLSTFullContract.v`: Added `full_register_delegate`, `full_update_delegate_parameters`,
  `full_unregister_delegate` as the identity function on `full_storage`. Added
  `full_import_ticket_from_implicit` as a definitional alias for `full_import_ticket`.

- `CLSTFullProofs.v`: Added 12 theorems (3 per delegate op × 3 properties: conservation,
  non-negativity, zero-supply floor). All are one-liners by `unfold`. Added 3 theorems for
  `import_ticket_from_implicit` (delegates to `import_ticket` theorems). Total: 50+ theorems.

- `CLSTConsistency.v`: Extended `Print Assumptions` coverage to 8 theorems including the
  new delegate-op and `import_ticket_from_implicit` entries. All return "Closed under the
  global context" — zero axioms.

**OCaml extraction:**

- `CLSTFullExtraction.v`: No changes needed — the identity function and alias extract
  automatically.

- `extraction/clst_full_model.ml`, `clst_full_model.mli`: Regenerated. New functions
  `full_register_delegate`, `full_update_delegate_parameters`, `full_unregister_delegate`,
  `full_import_ticket_from_implicit` added to the interface.

**Test adapter (`clst_full_adapter.ml`):**

Added 4 new `full_op` constructors:
- `FOpRegisterDelegate`
- `FOpUpdateDelegateParameters`
- `FOpUnregisterDelegate`
- `FOpImportTicketFromImplicit of { to_ : int ; amount : int64 }`

Updated `pp_full_op` and `Model_backend.apply` to handle them.

**Test suite (`test_clst_full_model.ml`):**

Added test group H (2 tests):
- **H1** (`test_delegate_noop`): generates a random sequence mixing all three delegate ops
  with other operations; asserts that state snapshots before and after any delegate op are
  byte-identical using `full_snapshots_equal`.
- **H2** (`test_import_ticket_from_implicit`): applies `FOpImportTicket` and
  `FOpImportTicketFromImplicit` to the same pre-state; asserts snapshot equality.

Also updated `gen_full_op` to include the four new constructors (weight 1 each).

Result: **28 tests** (was 26), all pass.

---

## Phase I: Implementation Conformance Tests (2026-04-03)

### Motivation

The formal proofs guarantee properties of the specification. Phase I
closes the gap between the specification and the proto_alpha implementation
by running deterministic scenario tests that compare the two.

### Architecture decision: tests in `test/integration/`

The `formal/` directory is a standalone dune workspace under OCaml 4.14.2
(`rocq` switch). The proto_alpha libraries are built under OCaml 5.3.0.
These two cannot be linked together.

Rather than restructuring the workspace, the 7 conformance scenario tests
live in `src/proto_alpha/lib_protocol/test/integration/test_clst_conformance.ml`.
They re-express the model predictions inline (the predictions are simple
enough: deposit at 1:1 mints `amount_in_mutez` tokens, transfer subtracts
from sender and adds to recipient, etc.) instead of importing the extracted
model. The `BACKEND`/`Make_product` functor machinery in `formal/clst/test/`
remains available for a future unified workspace.

`manifest/product_octez.ml` was updated to register `test_clst_conformance`
as an integration test module (gated on `N.(number >= 025)`).

`manifest/main.ml` was updated to exclude the `formal/` subtree from the
manifest regeneration check (its dune files are hand-written for the Rocq
workspace).

### Tests added

| Test | Entrypoint tested | Prediction |
|------|-------------------|------------|
| C1 | `deposit` | minted = amount_in_mutez (1:1 rate), pool_tez += amount |
| C2 | `transfer` (FA2.1) | balance[alice] decreases, balance[bob] increases by same amount |
| C3 | `approve` + delegated `transfer` | allowance consumed, balances correct |
| C4 | `update_operator` (add) + operator `transfer` | infinite-operator transfer succeeds |
| C5 | `export_ticket` → `import_ticket` | balance restored, ticket count back to 0 |
| C6 | `register_delegate` / `update_delegate_parameters` / `unregister_delegate` | token state unchanged |
| C7 | Conservation | `total_supply = ledger_sum(all_balances) + ticket_count` after every operation |

All 7 tests pass.

### What is deferred (Phase J)

The following whitepaper mechanics are not yet implemented in proto_alpha:
- Variable exchange rate (R = L/S instead of 1:1)
- Staking rewards (L += delta)
- Slashing (L -= p*L, frozen buckets proportionally reduced)

When they are implemented, add C8–C11 to `test_clst_conformance.ml`:
- C8: Deposit at variable R (after reward has shifted the rate)
- C9: Redeem produces correct frozen amount
- C10: Reward increases pool_tez, preserves supply
- C11: Slash proportionally reduces pool_tez and frozen buckets

The Rocq proofs for all four are already complete.

---

## Phase Documentation Audit (2026-04-03)

- `STATUS.md`: Updated transition counts (11→15), theorem counts (40+→50+),
  test counts (26→28), test group count (7→8), `Print Assumptions` coverage (4→8
  theorems). Added Phase I completion section (C1–C7 table). Renamed "Remaining Work"
  to "Remaining Work (Phase J)".
- `FILES.md`: Updated `CLSTFullProofs.v`, `clst_full_model.ml/mli`,
  `clst_full_adapter.ml`, `test_clst_full_model.ml` entries. Added
  "Implementation Conformance Tests" section referencing `test_clst_conformance.ml`.
- `METHODOLOGY.md`: Updated transition count (11→15), test counts (32→34, 26→28),
  added group H, updated `Print Assumptions` note to 8 theorems, added workspace
  separation note to the Dual-Mode Architecture section.
- `JOURNAL.md`: This file created.
