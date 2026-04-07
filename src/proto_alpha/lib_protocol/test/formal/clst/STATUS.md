# CLST Formal Specification — Status

**Branch**: `zaynah@formal-experiments`
**Date**: 2026-04-07
**Phase**: Complete (4-layer whitepaper-driven architecture)

## Summary

The `clst` project is a machine-checked 4-layer formal model of the CLST
(Canonical LST / sTEZ) token contract defined in `src/proto_alpha/lib_protocol/`.

The 4-layer architecture connects an abstract relational spec to an executable
rate-aware model via a forward simulation proof, then tests the model with
property-based tests:

```
Layer 1: CLSTSpec.v       — abstract relational spec (mint_tokens, token_to_tez)
Layer 2: CLSTModel.v      — executable rate-aware model (cs_staking field)
Layer 3: CLSTRefinement.v — alpha abstraction + forward simulation proofs
Layer 4: PBT suite        — 19 QCheck property-based tests
```

## Goal status

| Goal | Status |
|------|--------|
| Abstract relational spec (Layer 1) | ✅ `CLSTSpec.v` — zero `Admitted` |
| Shared ledger helpers (6 lemmas) | ✅ in `CLSTSpec.v` |
| Wf-preservation for all 6 transitions | ✅ in `CLSTSpec.v` |
| Rate-error bound (`deposit_rate_error_bound`) | ✅ in `CLSTSpec.v` |
| Executable model (Layer 2) | ✅ `CLSTModel.v` — zero `Admitted` |
| Forward simulation (Layer 3) | ✅ `CLSTRefinement.v` — zero `Admitted` |
| Rocq extraction | ✅ `CLSTModelExtraction.v` |
| OCaml extraction + dune | ✅ `extraction/CLSTModel.ml` (auto-generated) |
| QCheck PBT suite (Layer 4) | ✅ 19 tests pass |
| Alcotest conformance tests | ✅ 4 pass, 3 TODO stubs (TC5–TC7) |
| Legacy single-layer theories | ✅ `CLSTTypes.v`, `CLSTProofs.v`, `CLSTFA2_1.v`, `CLSTConsistency.v` |

## Proof statistics (4-layer core)

| File | Lines | Defs/Lemmas | Admitted |
|------|-------|-------------|---------|
| `CLSTSpec.v` | 546 | 42 | 0 |
| `CLSTModel.v` | 182 | 9 | 0 |
| `CLSTRefinement.v` | 143 | 8 | 0 |
| `CLSTModelExtraction.v` | 68 | — | 0 |
| **Total** | **939** | **59** | **0** |

## Assurance chain

```
CLST whitepaper / proto_alpha contract
        │
        │  manual abstraction (Z for mutez, assoc list for big_map)
        ▼
CLSTSpec.v          (Layer 1: abstract relational spec)
  ├── Ledger helpers: ledger_get/set/sum, nonneg_ledger_set, ledger_sum_set_update
  ├── Rate helpers: mint_tokens, token_to_tez, slash_bucket, slash_frozen
  ├── spec_state record: sp_staking, sp_supply, sp_frozen, sp_finalizable
  ├── 6 relational transitions: SpecDeposit, SpecReward, SpecRedeem,
  │   SpecFinalize, SpecSlash, SpecFA2Transfer
  └── Wf-preservation: spec_{deposit,reward,redeem,finalize,slash}_wf
        │
        │  alpha abstraction (drops cs_ledger, maps field-for-field)
        ▼
CLSTModel.v         (Layer 2: rate-aware executable model)
  ├── clst_state: cs_ledger, cs_supply, cs_staking, cs_frozen, cs_finalizable
  ├── wf_state: 7 conditions (C1–C7, adds 0 ≤ cs_staking)
  └── 6 total/partial functions: do_deposit, do_reward, do_redeem,
      do_transfer, do_finalize, do_slash
        │
        │  forward simulation (Rocq kernel)
        ▼
CLSTRefinement.v    (Layer 3: simulation lemmas)
  ├── alpha : clst_state → spec_state
  └── {deposit,reward,redeem,transfer,finalize,slash}_refines
        │
        │  Rocq extraction (ExtrOcamlBasic, Z → int)
        ▼
extraction/CLSTModel.ml  (auto-generated, 465 loc)
        │
        └── QCheck PBT (Layer 4)
            test/test_clst_model.ml  (19 property tests, all pass)
```

## Conformance test design

`test/test_clst_conformance.ml` (Alcotest, links `tezos-protocol-alpha.protocol`):

| Test | Protocol function | Model function | Status |
|------|------------------|----------------|--------|
| TC1 boot rate | `Staking_pseudotoken_repr.init_of_tez` | `mint_tokens 0 0` | ✅ pass |
| TC2 mint at elevated rate | `Staking_pseudotoken_repr.mul_ratio` | `mint_tokens L S` | ✅ pass |
| TC3 token_to_tez | `Tez.mul_ratio ~rounding:\`Down` | `token_to_tez L S` | ✅ pass |
| TC4 slash bucket | `Tez.mul_ratio ~rounding:\`Down` | `slash_bucket v L p` | ✅ pass |
| TC5 deposit (rate-aware) | CLST contract entrypoint | `do_deposit` | ⏳ TODO |
| TC6 redeem (rate-aware) | CLST contract entrypoint | `do_redeem` | ⏳ TODO |
| TC7 reward → rate change | CLST contract entrypoint | `do_reward` | ⏳ TODO |

TC5–TC7 are skipped (`Alcotest.skip`) until the rate-aware contract entrypoints
are fully wired in proto_alpha.

## Known gaps

- TC5–TC7 require the CLST contract deposit/redeem/reward entrypoints to be
  wired to the rate-aware model in proto_alpha (not yet complete 2026-04-07).
- The simulation proof covers the forward direction only; backward completeness
  (spec → model) is not proved.
