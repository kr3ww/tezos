# Files — Consensus Staking Formal Specification

## Dependency graph

```
StakingTypes.v
    ↑
Shares.v                        (was Pseudotokens.v; renamed 2026-04-21)
    ↑
ConsensusStakingSpec.v           ←── StakingModelExtraction.v
    ↑                                         │
ConsensusStakingModel.v                       │  ExtrOcamlZBigInt → Zarith
    ↑                                         ▼
ConsensusStakingRefinement.v          extraction/StakingModelZ.ml  (auto-gen,
SharesProtocol.v                                                    Big_int_Z)
    ↑                                         ↑
    └────────── consumed by ───────┐          │
                                   │    extraction/StakingModel.ml
                                   │    (hand-written facade: phantom
                                   │     types Mutez/Shares/Cycle/Pct)
                                   │          ↓
                                   │    test_helpers/   (library staking_test_helpers,
                                   │      staking_machine.ml      links proto_alpha)
                                   │      staking_generator.ml
                                   │      staking_differential.ml
                                   │      coverage_probe.ml
                                   │          ↓
                   ┌───────────────┤          ↓
                   │               ↓    test/          (conformance only;
                   │               │      test_staking_proto_conformance.ml
                   │               │      test_staking_pbt.ml
                   │               │      regressions/test_staking_finding_4.ml)
                   │               │
                   │               ↓    model_checks/  (legacy model-only,
                   │                      test_staking_model_arithmetic.ml
                   │                      test_staking_model_properties.ml
                   │                      test_staking_model_monolith.ml
                   │                      test_staking_model_invariant_probe.ml
                   │                      test_staking_sym_liveness.ml)
                   └── (proven conformance lemmas)
```

Directory discipline per `policy/CONFORMANCE_POLICY.md` v3:
- `test/` — every `.ml` in the body must call a `lib_protocol` symbol.
- `test_helpers/` — shared library linking `proto_alpha`; consumed by
  both `test/` and `model_checks/`.
- `model_checks/` — legacy model-only / spec-only tests; no new files
  accepted here.

## Build commands

```bash
# Compile all Rocq theories + generate extraction (from staking/)
opam exec --switch rocq -- make

# Check Admitted count (actual proof admissions)
grep -c "^Admitted\." theories/*.v

# Build OCaml extraction library (from repo root)
opam exec --switch /path/to/tezos -- dune build \
  src/proto_alpha/lib_protocol/test/formal/staking/extraction/

# Conformance tests (test/ — every executable calls lib_protocol)
opam exec --switch /path/to/tezos -- dune exec \
  src/proto_alpha/lib_protocol/test/formal/staking/test/test_staking_proto_conformance.exe

# Stateful + differential PBT (validation 200 + differential 100 + 10 fixed scenarios, ~22s)
opam exec --switch /path/to/tezos -- dune exec \
  src/proto_alpha/lib_protocol/test/formal/staking/test/test_staking_pbt.exe

# Finding N regression fixtures (currently: Finding 4 — RED pending 4e)
opam exec --switch /path/to/tezos -- dune exec \
  src/proto_alpha/lib_protocol/test/formal/staking/test/regressions/test_staking_finding_4.exe

# Model checks (model_checks/ — legacy model-only, no lib_protocol)
opam exec --switch /path/to/tezos -- dune exec \
  src/proto_alpha/lib_protocol/test/formal/staking/model_checks/test_staking_model_arithmetic.exe
opam exec --switch /path/to/tezos -- dune exec \
  src/proto_alpha/lib_protocol/test/formal/staking/model_checks/test_staking_model_properties.exe
opam exec --switch /path/to/tezos -- dune exec \
  src/proto_alpha/lib_protocol/test/formal/staking/model_checks/test_staking_sym_liveness.exe
# (plus test_staking_model_monolith.exe, test_staking_model_invariant_probe.exe)
```

## Rocq theories (`theories/`)

| File | Role | Defs/Lemmas | Admitted |
|------|------|-------------|---------|
| `StakingTypes.v` | Base types: `address` (`list Z`), `staker_map` (assoc list), `pt_state` record | 11 | 0 |
| `Shares.v` | Share (pseudotoken) operations (`stake`, `request_unstake`, `apply_slash`) and supply-conservation invariant.  Renamed from `Pseudotokens.v` 2026-04-21. | 35 | 0 |
| `ConsensusStakingSpec.v` | Layer 1: abstract relational spec; `staking_state`; 11-component `wf_state`; `param_wf`, `budget_ok`, `queue_tez_for`; 7 transitions T1–T7; 11 properties P1–P11 (all proved); helper lemmas | 91 | 0 |
| `ConsensusStakingModel.v` | Layer 2: executable model; 7-component `model_wf`; `do_X_model_wf` lemmas for T1–T7 + `apply_one_pending`; helper lemmas | 64 | 0 |
| `ConsensusStakingRefinement.v` | Layer 3: forward simulation G2 → G1; `alpha` (id); `model_to_spec`; 8 `sim_step_do_X` lemmas; `simulation_holds` record + `staking_simulation` theorem | 12 | 0 |
| `SharesProtocol.v` | Layer 5 (G5c): mechanized protocol arithmetic with conformance lemmas to the spec — `mint_conforms`, `redeem_conforms`, `shares_of_tez_conforms` (uncapped), `allowed_ext_conforms`, `slash_split_conforms`, `slash_pct_db_conforms`, `slash_pct_da_exact`, `slash_pct_da_bounded` | 8 | 0 |
| `StakingModelExtraction.v` | Layer 4: OCaml extraction directives using `ExtrOcamlZBigInt` (Z → `Big_int_Z.big_int`) for all 7 transitions + `apply_one_pending` + `do_slash_pct`; fold_left arg-order fix | — | 0 |

## LaTeX specification

| File | Purpose |
|------|---------|
| `StakingSpec.tex` | LaTeX formal specification: transitions T1–T7, wf invariants, properties P1–P11, adaptive issuance §7 |
| `StakingSpec.pdf` | Compiled PDF (not tracked in git) |

## Build and project files

| File | Purpose |
|------|---------|
| `_CoqProject` | Rocq project file: namespace `-R theories StakingSpec` |
| `Makefile` | `make` compiles all theories and runs extraction |
| `CoqMakefile.conf` | Rocq makefile configuration |
| `dune` | Top-level dune stanza |
| `extraction/StakingModelZ.ml` / `.mli` | Auto-generated Rocq extraction (Zarith).  Do not edit. |
| `extraction/StakingModel.ml` | Hand-written int-facing facade over `StakingModelZ` with phantom types `Mutez.t`, `Shares.t`, `Cycle.t`, `Pct.t` (all `private int`) |
| `extraction/dune` | OCaml library `staking_model` with deps `zarith` + `StakingModelZ` + `StakingModel` modules |
| `test/test_staking_proto_conformance.ml` | 10 protocol-conformance tests: model vs live `proto_alpha` (TC_P1–TC_P5 arithmetic primitives; TC_P6–TC_P10 multi-step scenarios incl. cumulative cap and change_delegate) |
| `test/test_staking_pbt.ml` | 12 stateful conformance cases: `staking_validation_conformance` (200 × 15 steps) + `staking_differential_biased` (100 × 15 steps) + 10 × `staking_differential_fixed_*` (the `sym_no_crash` case moved to `model_checks/`) |
| `test/regressions/test_staking_finding_4.ml` | Fixed-scenario regression pinning the double-Denounce spec-vs-proto divergence (Finding 4).  RED until 4e lands (see `memory/project_staking_differential_findings.md`). |
| `test/dune`, `test/regressions/dune` | Conformance executables (link `tezos-protocol-alpha.protocol`; body calls `Block.*` / `Context.*` / `Op.*`) |
| `test_helpers/staking_machine.ml` | SymbolicMachine (pure model), ConcreteMachine (Block.bake), ValidationMachine (lockstep projection checker + runtime `check_model_wf`); two-baker `build`; `project` returns phantom-typed triple; Denounce concrete via double_baking evidence |
| `test_helpers/staking_generator.ml` | Model-driven QCheck2 generators; `genopt_*` per step type; `gen_steps` (validation), `gen_steps_sym` (includes Denounce + ChangeDelegate), `gen_symbolic_scenario` |
| `test_helpers/staking_differential.ml` | Boundary-biased differential-mode generators + 10 hand-crafted fixed scenarios (external_round_trip, dust_stream, tick_barrage, boundary_minimal, slash_with_drain, finalize_maturity_exact/short, share_round_trip, stake_before_cycle, multi_unstake_finalize) |
| `test_helpers/coverage_probe.ml` | Equivalence-class coverage probe (Hashtbl-backed, dumps distinct classes for report/BENCHMARKS.md) |
| `test_helpers/dune` | Library `staking_test_helpers` (wrapped false), consumed by both `test/` and `model_checks/` |
| `model_checks/test_staking_model_arithmetic.ml` | 24 Alcotest: slash_pct formulas (TC1–TC3), stake/unstake/reward/finalize/denounce/change_delegate arithmetic (TC4–TC10), multi-step (TC11–TC12), guard failures (TC16–TC21 + TC16b), slash coverage (TC13–TC14), lifecycle (TC15).  Legacy: compares against hand-computed expected ints (not `lib_protocol`). |
| `model_checks/test_staking_model_properties.ml` | 16 QCheck PBT on `StakingModel.*` in isolation: guard correctness + field updates for T1–T7 (phantom-typed) |
| `model_checks/test_staking_model_monolith.ml` | Monolith stateless fuzzing of `StakingModel` arithmetic primitives |
| `model_checks/test_staking_model_invariant_probe.ml` | Monolith stateful probe over `SymbolicMachine` with `wf_check` runtime assertion |
| `model_checks/test_staking_sym_liveness.ml` | `staking_sym_no_crash` — 50K × 20 scenarios, model-only liveness (`SymbolicMachine.apply_step` never raises).  Split out of `test_staking_pbt.ml` on 2026-04-21 since the case exercises only the model, not `lib_protocol`. |
| `model_checks/dune` | 5 model-check executables; MUST NOT link proto_alpha symbols in their bodies (enforced by `/formal-check` Step 2b reverse scan) |

## Bakeoff matrix files (2026-Q2)

The 2026-Q2 PBT-library bakeoff lives under `test/bakeoff/` and is
driven by `scripts/run_matrix_2026Q2.sh`.  See `policy/BENCHMARK_POLICY.md`
for the canonical 6-tool matrix definition and `report/BENCHMARKS.md` for
the 28-row result table (24 canonical + 4-row monolith-native
extension).  C-series mandate-extension drivers (`*_c2.ml`,
`*_pdb100.ml`, `*_multi.ml`, `*_edge_max.ml`) live alongside but
are out of scope for this matrix.

| File | Purpose |
|------|---------|
| `test/bakeoff/bakeoff_stateful.ml` | Shared harness for all stateful drivers: scenario builder, decoder, run_budget loop, per-run JSON stats |
| `test/bakeoff/stateful_bam.exe` | bam (Tezos-standard PBT) row of the canonical matrix |
| `test/bakeoff/stateful_qcheck.exe` | QCheck2 row |
| `test/bakeoff/stateful_monolith.ml` | "Monolith-tag" row — Monolith on the linker line, stdlib `Random.int` under the hood (methodology row, not a measurement of Monolith's PRNG) |
| `test/bakeoff/stateful_monolith_native.ml` | **Monolith-native row** — uses Monolith's `Ops.declare` + `Monolith.main` + `Gen` /dev/urandom PRNG; asymmetric ref/candidate pattern + env-var `MONOLITH_BUDGET_S` + explicit SIGTERM handler.  Pareto-optimal at every duration band (post-2026-05-12 generator-fairness extension) |
| `test/bakeoff/stateful_monolith_afl.ml` | Legacy persistent-mode AFL Monolith driver (archived; matrix uses fork-exec variant below) |
| `test/bakeoff/stateful_monolith_afl_forkexec.ml` | Fork-exec AFL Monolith — drops `AflPersistent.run` so each input gets a fresh child; bitmap stability 40.7% → 98% (methodology headline of the matrix) |
| `test/bakeoff/stateful_crowbar.ml` | Crowbar-wrapped-AFL row |
| `test/bakeoff/replay_afl_corpus.ml` | Replays an AFL corpus through the shared probe to recover `eq_classes` for AFL rows (the matrix's domain-axis comparator) |
| `test/bakeoff/nightly.sh` | Local nightly bake-off invocation (legacy; superseded by `run_matrix_2026Q2.sh` for matrix policy) |
| `scripts/run_matrix_2026Q2.sh` | Canonical 24-row matrix runner per `policy/BENCHMARK_POLICY.md` (6 tools × 4 durations) |
| `scripts/run_monolith_native_extension.sh` | Sequential 4-row extension runner; archived because chained per-row execution triggers a progressive slowdown of unknown cause (`report/BENCHMARKS.md §Open follow-ups #1`) |
| `scripts/run_monolith_native_single_row.sh` | Per-row extension runner (the workaround that produced the clean 4-row monolith-native data) |
| `scripts/analyze_matrix_2026Q2.py` | Programmatic analyzer: derives `report/BENCHMARKS.md` tables from `ledger.jsonl` + `ledger_extension.jsonl` + `replay_eq_classes.jsonl` (no hand-typed numbers per `policy/BENCHMARK_POLICY.md §9`) |
| `coverage/bakeoff_2026Q2/ledger.jsonl` | Canonical 24-row matrix ledger (one JSON line per row + matrix_start/end events) |
| `coverage/bakeoff_2026Q2/ledger_extension.jsonl` | Monolith-native 4-row extension ledger |
| `coverage/bakeoff_2026Q2/replay_eq_classes.jsonl` | Post-matrix AFL corpus replay output (one line per AFL row; provides eq_classes for the 12 AFL rows) |
| `coverage/bakeoff_2026Q2/row_*/` | Per-row artifact directories (runner_stats.json / fuzzer_stats.txt / scenarios_*.json / stderr.txt / afl_log.txt / in/seed) |

## Documentation

| File | Purpose |
|------|---------|
| `METHODOLOGY.md` | Goal, layer architecture (5 layers), type abstractions, key proof techniques |
| `FILES.md` | This file — dependency graph, file map |
| `STATUS.md` | Current proof status, statistics, assurance chain, trust root, known gaps, Known gates |
| `policy/CONFORMANCE_POLICY.md` | Standing policy (v3): one-rule conformance definition, two-category directory discipline (`test/` vs `model_checks/`), failure-triage workflow, gate lifecycle, Finding template, `/formal-check` enforcement steps |
| `policy/PBT_STACK.md` | Nightly/on-demand PBT stack design (Monolith + Crowbar + G5c proofs + local QCheck) |
| `report/BENCHMARKS.md` | Per-stage coverage metrics (iteration count, code coverage, domain-space equivalence classes, wall-clock + flakes) |
| `report/REPORT.md` | Consolidated end-of-session progress report |
| `history/JOURNAL.md` | Session-by-session proof log (newest-first) |

## Notes

### Test intensity, not just case count

"63 Alcotest cases" is an Alcotest-case count.  Underlying iterations:
~52 000 scenario instances total (dominated by the 50K × 20-step
SymbolicMachine PBT), ~1 M model-step applications, ~40 K protocol bakings.
See STATUS.md "Test intensity" table.

### Phantom types

`extraction/StakingModel.ml` uses `private int` opaque types (`Mutez.t`,
`Shares.t`, `Cycle.t`, `Pct.t`) to prevent mutez-vs-shares confusion at
compile time — introduced 2026-04-21 after this bug class was caught by the
differential PBT.  Zero runtime cost.  See STATUS.md "Type-level safety".

### Stage A+C cycle architecture (2026-04-30, commit `433a5400d1`)

The per-pool `stk_cycle` field is gone from `staking_state`.  The
network's current cycle lives on the new `network_state = { pools : list
(address * staking_state); current_cycle : Z }` record.  Every transition
that previously read `stk_cycle` (do_request_unstake, do_reward,
do_denounce, do_finalize, do_change_delegate, do_reactivate,
tick_pool_cycle_end) takes `cycle : Z` explicitly; do_stake,
do_set_delegate, and apply_one_pending stay cycle-free.  `do_tick_cycle`
is renamed to `tick_pool_cycle_end` (no internal cycle bump); the new
network-level `do_global_tick rho n` bumps `current_cycle` by 1 and runs
`tick_pool_cycle_end (current_cycle n) rho` on every pool.  See
history/JOURNAL.md "2026-04-30 Stage A+C" for the full file-by-file change set.

### Stage D(b) bootstrap-in-lockstep harness (2026-05-01)

`build()` no longer manually seeds `net_selection` with a `[K-1, K, K+1]`
warm-up window per baker.  Instead, after constructing `n_seed` at
`current_cycle = 0` with empty `net_selection`, an `advance` loop calls
`do_global_tick rights_delay tolerable_inactivity g l w k e Mutez.zero
n` until `n.current_cycle` reaches proto's current cycle.  Each
iteration's `tick_all_pools_with_sel` fan-out atomically refreshes
`net_selection` for every baker, naturally building up the snap history.
Pool `(stk_self_stake, stk_staked_frozen, stk_total_shares)` are
preserved across the loop because `tick_pool_cycle_end` doesn't modify
them under `rho = 0` and empty pending lists; `stk_initial_frz` and
`stk_last_activity` evolve cycle-by-cycle (neither is projected, so
`check_projection` is unaffected).  Replaces the Phase 2v2 / Stage B
manual seed at the source.  Closes the Replace-style refactor (Stages
A+C, B, D(b)).

### Stage B selection architecture (2026-05-01)

The per-pool `stk_active_stake_snap : cmap_pair` field that Phase 2v2
introduced is gone from `staking_state`.  The cycle-indexed
(frozen, weighted_delegated) snapshot that `do_reward_split` consumes is
lifted to a new `net_selection : list (address * cmap_pair)` field on
`network_state` — so `network_state` is now a 3-field record:
`{ pools; current_cycle; net_selection }`.  All bakers' snapshots refresh
atomically when `do_global_tick` runs (mirrors proto's
`Stake_distribution.snapshot_at_cycle_end`).

`do_reward_split (snap : Z*Z) sigma rho` takes the resolved snap pair
directly; the cycle/RightsDelay-based `cmap_pair_get` lookup moves to the
network-level wrapper `do_reward_net`, which reads at
`current_cycle n - (RightsDelay - 1)` from `net_sel_lookup b n`.
RightsDelay drops from `do_reward_split` / `apply_reward` / `do_reward`'s
section abstractions.  `tick_pool_cycle_end snap cycle rho sigma` takes
snap as a new param (its body still calls `apply_reward` for step 1);
L and W drop from its abstraction (the dropped `snap_pair := do_apply_limits s2`
write was the only L/W reference).

Network-level `tick_all_pools_with_sel` returns `(pools', selection')`
simultaneously: per-pool tick reads snap from sel at read-time key, runs
`tick_pool_cycle_end`, then writes `do_apply_limits s'` to sel at
write-time key — same `± (RightsDelay - 1)` offset scheme preserved
verbatim from Phase 2v2.

`network_wf` and `network_model_wf` carry a new `net_selection_wf`
clause (two-level Forall, outer per-baker, inner is exactly the old
per-pool C12 shape).  Bridge lemmas added at Qed:
`net_sel_lookup_nonneg`, `net_sel_set_wf`, `net_sel_update_entries_wf`,
`tick_all_pools_with_sel_wf`.  `wf_state`'s C12 is dropped (11 conjuncts
now, not 12).  See history/JOURNAL.md "2026-05-01 Stage B" for the full
file-by-file change set.
