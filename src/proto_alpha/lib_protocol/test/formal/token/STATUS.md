# Token Formal Specification — Status

**Branch**: `zaynah@formal-experiments` (now continued on `zaynah@formal-experiments2`)
**Date**: 2026-06-09 (apparatus retrofit audit; content current through completion 2026-04-06)
**Phase**: Complete (conservation + overflow + `transfer_n`)
**Apparatus grade**: **B — legacy-complete (pre-apparatus)**, per the
formal-apparatus `SKILL.md §Conformance grades` amendment (2026-06-09).
Mandatory Grade B bar PASSES: canonical docs present; proof hygiene
mechanically re-verified 2026-06-09 (`make -f Makefile.coq` fresh; fresh
`Print Assumptions` probe on the 8 audited theorems → 8 × "Closed under
the global context"; 0 `Admitted`/`admit`); `findings/` ledger added.
Recorded-optional artifacts ABSENT by grade: LaTeX spec, verbatim policy
library (apparatus central copies govern), `coverage_probe.ml`,
Monolith-native long tier, `report/BENCHMARKS.md`. Upgrading any of these
is discretionary; see apparatus `RETROFIT.md §token`.

## Summary

The Token formal specification provides machine-checked proofs of tez conservation
and well-formedness properties for the three-account model of `token.ml`, plus a
three-tier test infrastructure that validates the extracted model and the production
implementation.  All Rocq proofs are complete with **zero admitted proofs** and **no
extra axioms**.  All QCheck PBT tests pass.  Six integration conformance tests
cross-check the production `Token.transfer` against the Rocq ground-term examples.
Four conformance PBT tests exercise random-input paths directly against `token.ml`.

## Goal status

| Goal | Status |
|------|--------|
| Abstract model (`TokenTypes.v`) | ✅ zero `Admitted` |
| Conservation + wf-preservation proofs | ✅ `TokenProofs.v` — zero `Admitted` |
| Semantic properties (supply/balance/failure) | ✅ `TokenSemantics.v` — zero `Admitted` |
| Combined `invariant` + `transfer_n` coverage | ✅ `TokenProofs.v` — zero `Admitted` |
| Overflow bound (`no_overflow ≤ 2^62`) | ✅ `TokenProofs.v` — zero `Admitted` |
| Ground-term examples + `Print Assumptions` audit | ✅ `TokenConsistency.v` — zero axioms |
| Rocq extraction | ✅ `TokenExtraction.v` |
| OCaml extraction + dune | ✅ `extraction/TokenTypes.ml` (auto-generated) |
| QCheck PBT suite (13 tests) | ✅ all pass |
| Integration conformance tests (6 ground-term) | ✅ all pass |
| Conformance PBT (4 random-input tests) | ✅ all pass |

## Proof statistics

| File | Lines | Defs/Lemmas | Admitted |
|------|-------|-------------|---------|
| `TokenTypes.v` | 385 | 11 lemmas + types/ops | 0 |
| `TokenProofs.v` | 514 | 6 helpers + 22 theorems | 0 |
| `TokenSemantics.v` | 204 | 14 theorems | 0 |
| `TokenConsistency.v` | 95 | 9 examples | 0 |
| `TokenExtraction.v` | 70 | — | 0 |
| **Total** | **1268** | **~62** | **0** |

`Print Assumptions` on all top-level theorems in `TokenConsistency.v` reports "Closed
under the global context" — zero admitted proofs, no functional extensionality, no
classical axioms.

## Assurance chain

```
token.ml  (OCaml source of truth)
        │
        │  manual transcription (weakest link)
        ▼
TokenTypes.v + TokenSemantics.v    (abstract Rocq model)
        │
        │  Rocq kernel proof-checking
        ▼
TokenProofs.v + TokenSemantics.v   (machine-verified theorems)
        │
        │  Rocq extraction (ExtrOcamlBasic + explicit Z→int + tres_result shim)
        ▼
extraction/TokenTypes.ml           (executable OCaml oracle)
        │
        │  QCheck, 13 properties × 1000–2000 cases
        ▼
test/test_token_spec.ml            (property-based tests)

test/integration/test_token_model_conformance.ml     (6 ground-term scenarios)
test/integration/test_token_model_conformance_pbt.ml (4 random-input PBT)
        ^
        └── both call Token.transfer (production proto_alpha)
```

**Weakest link**: the transcription from `token.ml` to `TokenTypes.v` is manual.
The integration conformance tests provide a live cross-check for 6 ground-term scenarios
and 4 random-input property checks — any divergence surfaces immediately.

## Conformance tests

| Test | Formula / scenario | Status |
|------|-------------------|--------|
| TC1 | `ex_mint_10`: balance = 10, total_supply += 10 | ✅ pass |
| TC2 | `ex_burn_5`: balance = 5, total_supply -= 5 | ✅ pass |
| TC3 | `ex_move_3`: src = 7, dst = 3, supply unchanged | ✅ pass |
| TC4 | `ex_burn_fails`: `Balance_too_low` when balance 3 < amount 5 | ✅ pass |
| TC5 | `ex_move_fails`: `Balance_too_low` when balance 2 < amount 5 | ✅ pass |
| TC6 | `ex_sequence`: mint→move→burn; A = 60, supply = initial + 60 | ✅ pass |
| PBT mint | random amounts; `ts += amount`, `balance = amount` (100 iters) | ✅ pass |
| PBT burn | 50 success + 50 failure; supply/balance arithmetic | ✅ pass |
| PBT move | 50 success + 50 failure; supply preservation | ✅ pass |
| PBT sequence | random mint→move→burn; `ts_delta = mint − burn` (30 iters) | ✅ pass |

## Known gaps

- **Conformance PBT coverage**: tests use small amounts (up to 1000 mutez); overflow
  territory is not exercised.
- **`Z → int` extraction faithfulness**: `no_overflow` theorems document the regime
  (`total_supply ≤ 2^62`) where extraction is faithful; the PBT suites do not reach it.
- **`transfer_n` conformance gap**: conservation and wf are proved for `do_transfer_n`
  in Rocq, but the integration tests cover only single-giver scenarios; multi-giver
  conformance would require constructing multi-entry giver lists through the production API.
- **Abstracted address space**: `address = Z` drops Tezos-specific address encoding.
  Conservation and well-formedness are unaffected, but the model cannot reason about
  address-type-specific restrictions.
- **No gas accounting**: `token.ml` wraps every call in gas-consuming context operations;
  gas failure paths are not covered.
