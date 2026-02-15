# CLST Formal Specification — File Index

## Rocq Specifications (`theories/`)

| File | Description |
|------|-------------|
| `CLSTTypes.v` | Core types: address, amount, ledger (FMapList), storage, tx_dest, tx_item, error type, result monad, get_balance helper. |
| `CLSTFullTypes.v` | Extended types for the full model: cycle, full_storage (adds pool_tez, frozen map, finalizable), get_frozen, to_simple/from_simple helpers. |
| `CLSTContract.v` | Level 1 state transitions: execute_deposit (1:1 rate), execute_redeem, execute_one_transfer, execute_txs, execute_transfer_batch. |
| `CLSTFullContract.v` | Full whitepaper transitions: full_deposit (variable R=L/S), full_redeem, full_finalize, full_release, full_reward, full_slash, full_transfer_batch. |
| `CLSTViews.v` | View functions: get_balance_view, get_total_supply_view, is_token_view. Mirrors script_native.ml views. |
| `CLSTInvariants.v` | Invariant definitions (conservation, nonneg, well_formed) and ledger_sum helper lemmas (ledger_sum_add, fold_add_transpose, ledger_sum_ge_balance). |
| `CLSTProofs.v` | Level 1 proofs: conservation and non-negativity preservation for deposit, redeem, and transfer. 7 theorems. |
| `CLSTFullProofs.v` | Full model proofs: conservation, non-negativity, zero-supply floor, exchange rate properties, and frozen accounting preservation for all 7 transitions. 20+ theorems. |
| `Celestez.v` | White-paper abstract spec using Q rationals: state type, deposit/reward/redeem/slash/finalize/release definitions, small-step semantics, state_wf preservation lemmas. |
| `CLSTRefinement.v` | Refinement proof: Level 1 spec (R=1) correctly specializes the Celestez white-paper spec. Deposit and redeem refinement theorems. |
| `CLSTFullRefinement.v` | Refinement proof: Full spec correctly implements the Celestez white-paper spec. Covers reward, finalize, release, deposit, redeem, slash. Uses inject_Z_mul_div for Q-Z bridging. |
| `CLSTExtraction.v` | Extraction directives for Level 1 model. Maps Z to int64, nat to int. Outputs extraction/clst_model.ml. |
| `CLSTFullExtraction.v` | Extraction directives for full model. Outputs extraction/clst_full_model.ml. |

## Extracted OCaml Code (`extraction/`)

| File | Description |
|------|-------------|
| `clst_model.ml` | Auto-generated OCaml from Level 1 Rocq spec. Contains AddrMap, storage, execute_deposit/redeem/transfer_batch, views. |
| `clst_model.mli` | Interface file for clst_model.ml. |
| `clst_full_model.ml` | Auto-generated OCaml from full Rocq spec. Contains full_deposit/redeem/finalize/release/reward/slash/transfer_batch. |
| `clst_full_model.mli` | Interface file for clst_full_model.ml. |
| `clst_model_shims.ml` | Arithmetic shims mapping Rocq Z operations to OCaml Int64. Includes z_add/sub/mul/div/mod, comparison, and case analysis functions. |
| `dune` | Dune build file for the extraction library (name: clst_model, wrapped false). |

## Test Suite (`test/`)

| File | Description |
|------|-------------|
| `clst_adapter.ml` | Level 1 test adapter: AddrRegistry, state_snapshot type, snapshot_of_model, pp_snapshot, snapshots_equal, error_name. |
| `clst_full_adapter.ml` | Full model test adapter: full_op type, pp_full_op, full_snapshot type, snapshot observers (snap_get_balance/snap_get_frozen), BACKEND module type, Model_backend, Make_product functor. |
| `test_clst_model.ml` | 6 Level 1 QCheck tests: conservation, non-negativity, deposit scenarios, transfer supply preservation, redeem errors, transfer commutativity. |
| `test_clst_full_model.ml` | 19 full-model QCheck tests as Make_tests(B : BACKEND) functor. Groups A-E covering invariants, transitions, variable R, lifecycle, and edge cases. |
| `dune` | Dune build file for test executables (test_clst_model, test_clst_full_model). |

## Build and Configuration (root `clst/`)

| File | Description |
|------|-------------|
| `_CoqProject` | Rocq project file: maps theories/ to CLSTSpec namespace, lists all .v files. |
| `Makefile` | Top-level Makefile: delegates to Makefile.coq for Rocq compilation. |
| `Makefile.coq` | Auto-generated Rocq build rules (from coq_makefile). |
| `Makefile.coq.conf` | Rocq build configuration (paths, flags). |

## Documentation (root `clst/`)

| File | Description |
|------|-------------|
| `METHODOLOGY.md` | Audit methodology: model-based verification approach, two-layer architecture, assurance chain, limitations. |
| `FILES.md` | This file. Index of all files with descriptions. |
| `STATUS.md` | Current project status: completed work, pending items, build instructions. |
