# CLST Formal Specification — Status

**Branch**: `zaynah@formal-experiments` (now continued on `zaynah@formal-experiments2`)
**Date**: 2026-06-09 (apparatus retrofit audit; content current through completion 2026-04-07, TC5 boot-case fix 2026-04-15)
**Phase**: Complete (4-layer whitepaper-driven architecture)
**Apparatus grade**: **B — legacy-complete (pre-apparatus)**, per the
formal-apparatus `SKILL.md §Conformance grades` amendment (2026-06-09).
Mandatory Grade B bar PASSES: canonical docs present; proof hygiene
mechanically re-verified 2026-06-09 (full rebuild clean; fresh
`Print Assumptions` probe on 27 theorems — 4-layer headliners
(spec wf ×5, `deposit_rate_error_bound`, `last_redeemer_exact`,
6 forward `*_refines`, 4 backward `*_complete`) + the 11 legacy-core
audits — all "Closed under the global context"; 0 `Admitted`/`admit`);
`findings/` ledger added. Recorded-optional artifacts ABSENT by grade:
LaTeX spec (the CLST whitepaper served as the external spec source),
verbatim policy library (apparatus central copies govern),
`coverage_probe.ml`, Monolith-native long tier, `report/BENCHMARKS.md`.
Upgrading any of these is discretionary; see apparatus
`RETROFIT.md §clst`.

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
| Last-redeemer exactness (`last_redeemer_exact`) | ✅ in `CLSTSpec.v` |
| Executable model (Layer 2) | ✅ `CLSTModel.v` — zero `Admitted` |
| Forward simulation (Layer 3) | ✅ `CLSTRefinement.v` — zero `Admitted` |
| Backward completeness (deposit, reward, finalize, slash) | ✅ `CLSTRefinement.v` — 4 lemmas |
| Rocq extraction | ✅ `CLSTModelExtraction.v` |
| OCaml extraction + dune | ✅ `extraction/CLSTModel.ml` (auto-generated) |
| QCheck PBT suite (Layer 4) | ✅ 19 tests pass |
| Alcotest conformance tests | ✅ 7 pass (TC1–TC7 all implemented) |
| Tezt integration tests (block-baking) | ✅ 3 pass (TC8–TC10) |
| Legacy single-layer theories | ✅ `CLSTTypes.v`, `CLSTProofs.v`, `CLSTFA2_1.v`, `CLSTConsistency.v` |

## Proof statistics

| File | Lines | Defs/Lemmas | Admitted |
|------|-------|-------------|---------|
| `CLSTSpec.v` | 569 | 50 | 0 |
| `CLSTModel.v` | 182 | 9 | 0 |
| `CLSTRefinement.v` | 228 | 12 | 0 |
| `CLSTModelExtraction.v` | 68 | — | 0 |
| **Total** | **1047** | **71** | **0** |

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
  ├── Wf-preservation: spec_{deposit,reward,redeem,finalize,slash}_wf
  ├── Rate-error bound: deposit_rate_error_bound
  └── Last-redeemer exactness: last_redeemer_exact (token_to_tez L S S = L)
        │
        │  alpha abstraction (drops cs_ledger, maps field-for-field)
        ▼
CLSTModel.v         (Layer 2: rate-aware executable model)
  ├── clst_state: cs_ledger, cs_supply, cs_staking, cs_frozen, cs_finalizable
  ├── wf_state: 7 conditions (C1–C7, adds 0 ≤ cs_staking)
  └── 6 total/partial functions: do_deposit, do_reward, do_redeem,
      do_transfer, do_finalize, do_slash
        │
        │  forward simulation + partial backward completeness (Rocq kernel)
        ▼
CLSTRefinement.v    (Layer 3: simulation lemmas)
  ├── alpha : clst_state → spec_state
  ├── {deposit,reward,redeem,transfer,finalize,slash}_refines  (forward)
  └── {deposit,reward,finalize,slash}_complete                 (backward)
        │
        │  Rocq extraction (ExtrOcamlBasic, Z → int)
        ▼
extraction/CLSTModel.ml  (auto-generated, 465 loc)
        │
        └── QCheck PBT (Layer 4)
            test/test_clst_model.ml  (19 property tests, all pass)
```

## Conformance tests

`test/test_clst_conformance.ml` (Alcotest, links `tezos-protocol-alpha.protocol`):

| Test | Protocol function | Model function | Status |
|------|------------------|----------------|--------|
| TC1 boot rate | `Staking_pseudotoken_repr.init_of_tez` | `mint_tokens 0 0` | ✅ pass |
| TC2 mint at elevated rate | `Staking_pseudotoken_repr.mul_ratio` | `mint_tokens L S` | ✅ pass |
| TC3 token_to_tez | `Tez.mul_ratio ~rounding:\`Down` | `token_to_tez L S` | ✅ pass |
| TC4 slash bucket | `Tez.mul_ratio ~rounding:\`Down` | `slash_bucket v L p` | ✅ pass |
| TC5 deposit (rate-aware + S=0 boot) | `Tez.mul_ratio` | `mint_tokens` | ✅ pass |
| TC6 redeem (rate-aware + last-redeemer) | `Tez.mul_ratio` | `token_to_tez` | ✅ pass |
| TC7 reward → rate change | arithmetic | `mint_tokens (L+r) S` | ✅ pass |

TC5–TC7 are now implemented as pure-arithmetic conformance tests
(no block baking). TC5 also covers the new S=0,L>0 boot case fixed 2026-04-15.

## Known gaps

- **Last-redeemer dust clearing**: ✅ **Closed** — `last_redeemer_exact` in
  `CLSTSpec.v` proves `token_to_tez L S S = L` (exact, no floor rounding) for
  any `0 < S`. The implementation's special case (transfer exact pool balance
  when `removed_amount = total_supply`) agrees with the model's uniform formula.
  Remaining out-of-scope: cross-call accumulation of floor dust across multiple
  sequential redeems (pool=0 invariant after full drain); this is a multi-call
  liveness property not modelled here.

- **Backward simulation (spec → model)**: ✅ **Partially closed** — four
  backward completeness lemmas proved in `CLSTRefinement.v`:
  `deposit_complete`, `reward_complete`, `finalize_complete`, `slash_complete`.
  **Still excluded**: `redeem_complete` and `transfer_complete`. Their
  per-address balance guards (`ledger[addr] ≥ u`) are not tracked by `alpha`
  (which drops `cs_ledger`), so a spec transition can hold without any concrete
  witness satisfying the balance check. This is a fundamental limitation of the
  aggregate-only abstraction, not an oversight.
