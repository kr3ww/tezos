# Status — Validation Formal Specification

## Summary

Three-tier formal assurance:

1. **Rocq proofs** — machine-checked theorems on the abstract model (zero `Admitted`)
2. **PBT model tests** — QCheck suite exercising the extracted OCaml model
3. **Proto-alpha conformance** — sign-agreement tests between extracted model and `proto_alpha`:
   - Tier 1/2: 9 hand-crafted deterministic cases in `test/proto_check/` (requires dev deps)
   - Tier 3: exhaustive generator-driven coverage in `integration/validate/test_formal_conformance.ml` (standard build, part of `@runtest`)

## Rocq theories

| File | Status | Notes |
|------|--------|-------|
| `ValidationTypes.v` | ✅ Compiled | Types, `address_eqb` + 3 lemmas |
| `ValidationSemantics.v` | ✅ Compiled | 8 computable functions |
| `ValidationProofs.v` | ✅ Compiled | 6 theorems, 0 `Admitted` |
| `ValidationConsistency.v` | ✅ Compiled | 6 ground-term examples |
| `ValidationExtraction.v` | ✅ Compiled | Extracts to `extraction/` |

## Main theorems (`ValidationProofs.v`)

| Theorem | Statement | Status |
|---------|-----------|--------|
| `manager_solvable_stage1_ok` | `solvable ctx src ctr fee gas = true → ∃ ctx', stage1_apply ctx src fee gas = Some ctx'` | ✅ Proved |
| `validate_op_apply_op` | `validate_op ctx cs op = Some cs' → ∃ ctx', apply_op ctx op = Some ctx'` | ✅ Proved |
| `validate_all_apply_all` | `validate_all ctx cs ops = Some (cs', ctx') → apply_all ops ctx = Some ctx'` | ✅ Proved |
| `co_valid_apply_all` | `validate_all ctx cs ops = Some (cs', ctx') → ∃ ctx_f, apply_all ops ctx = Some ctx_f` | ✅ Proved |
| `co_valid_permutation` | Any permuted list that validates also applies | ✅ Proved |
| `validate_all_distinct_sources` | 1M: manager sources in a validated list are pairwise distinct | ✅ Proved |

## PBT model tests (`test/test_validation.ml`)

| Test | Property | Cases | Status |
|------|----------|-------|--------|
| `validate_all_implies_apply_all` | If validate_all = Some _, then apply_all ≠ None | 2000 | ✅ Pass |
| `solvable_op_validates` | A solvable single manager op always validates | 2000 | ✅ Pass |
| `1m_restriction` | Same source twice → validate_all = None | 2000 | ✅ Pass |
| `consensus_conflict` | Same (slot, level, round) twice → None | 1000 | ✅ Pass |
| `distinct_sources_apply` | Two distinct-source manager ops validate and apply | 2000 | ✅ Pass |

## Tier 1/2 conformance test (`test/proto_check/`)

Hand-crafted deterministic sign-agreement scenarios.
Excluded from the default build — requires `make build-dev-deps` first.

### `test_proto_check` — hand-crafted deterministic cases

| Test | Property | Status |
|------|----------|--------|
| `agree: valid transaction validates` | Valid transaction: both succeed | ✅ Written |
| `agree: valid delegation validates` | Valid delegation: both succeed | ✅ Written |
| `agree: valid origination validates` | Valid origination: both succeed | ✅ Written |
| `agree: 1M same kind (tx + tx)` | Same source, two transactions: both reject | ✅ Written |
| `agree: 1M cross kind (tx + delegation)` | Same source, transaction then delegation: both reject | ✅ Written |
| `agree: insufficient balance rejected` | Fee > balance: both reject | ✅ Written |
| `agree: distinct sources both validate` | Two distinct-src manager ops: both succeed | ✅ Written |
| `agree: validate_all implies apply_all` | Validated op survives application in both | ✅ Written |
| `agree: consensus conflict rejected` | Two attestations same slot/level/round: both reject | ✅ Written |

Build and run:
```bash
make build-dev-deps   # install alcotest, qcheck-alcotest
dune exec src/proto_alpha/lib_protocol/test/formal/validation/test/proto_check/test_proto_check.exe
```

## Tier-3 conformance test (`integration/validate/test_formal_conformance.ml`)

Exhaustive sign-agreement test in the standard integration validate library.
No separate dev-deps needed — part of the regular `@runtest` alias.

Reuses `Valid_operations_generators.covalid` to generate candidates for every
operation kind after multi-cycle context setup.  Each candidate is validated
against both proto_alpha and the extracted model; sign-agreement is asserted.

Translation layer: `packed_operation → Validation_model.operation`
- Manager batch (reveal + main op) → `Op_manager (addr, first_ctr, sum_fees, sum_gas)`
- `(Pre)Attestation` → `Op_consensus (slot, lvl, rnd)`
- Activate / double-evidence / drain → `Op_anonymous (op_hash_bytes)`

| Test | Kind(s) | Property | Status |
|------|---------|----------|--------|
| `formal conformance: all manager op kinds agree` | `KManager` (all 23 sub-kinds) | Every generated valid manager op: both succeed | ✅ Pass |
| `formal conformance: consensus ops agree` | `KAttestation` | Every generated valid attestation: both succeed | ✅ Pass |
| `formal conformance: anonymous/evidence ops agree` | `KActivate`, `KDbl_consensus`, `KDbl_baking`, `KDrain` | Every generated valid anonymous op: both succeed | ✅ Pass |
| `formal conformance: 1M restriction detected` | `KManager` | Generated op validated twice: second rejected by both | ✅ Pass |

Run:
```bash
dune exec src/proto_alpha/lib_protocol/test/integration/validate/main.exe -- \
  --file test_formal_conformance.ml
```
