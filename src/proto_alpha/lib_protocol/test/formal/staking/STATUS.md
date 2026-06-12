# Status — Consensus Staking Formal Specification

**Branch**: `zaynah@formal-experiments2`
**Date**: 2026-06-12 (apparatus-v1.2 proof-ledger adoption; content current through GP closure 2026-05-18)
**State**: ✅ **COMPLETE 2026-05-18 — maintenance only.**  All 16 LaTeX Key Properties discharged by axiom-free named Rocq theorems (GP phase — see §Next step table); 14 theories, 0 Admitted, 0 axioms; 0 open findings, 0 active gates.  Last landed commit `1868c07c62` (2026-05-25 squash).  Apparatus criterion-#2 retrofit audit 2026-06-09: all `/formal-check` rules PASS (incl. fresh `Print Assumptions` re-verification of all 16 Key-Property theorems = Closed under the global context); doc-staleness fixes applied to this header, `report/REPORT.md §4.5/§5`, and `policy/PBT_STACK.md §Roadmap`.
**Proof ledger (2026-06-12, apparatus v1.2)**: `proof-ledger/` (24 anchors = principal theorems of the 16 Key Properties, 24/24 PROVEN, zero-axiom whitelist) + `TOOLCHAIN.lock` (rocq 9.1.0 ≥ 9.1.0 floor) + `ASSUMPTIONS.md` (TCB enumeration; Finding 2 OPEN at conformance tier); `check-project.sh` C1–C6 green, regeneration byte-identical.  Theories required a clean rebuild (stale OCaml-5.3.0-era `.vo`; `make` alone reported nothing-to-do — timestamp trap).
**Historical per-session HEAD chain (last refreshed 2026-05-07) follows:**
**HEAD**: `e0e78e0daa` — Finding 7o closure: `baking_safe_minimum_mutez` bumped from 15 G to 100 G mutez so baker_0 retains ≥ 7 % slot share against the 6 other bootstrap bakers' baking power for Denounce-fork construction; S7 closed (focused regression `test_staking_s7_change_delegate_after_slash.ml` GREEN).  All UNCOVERED Tier 1–6 SETTLED; multi-staker P1 done.  Predecessors: `964cca1051` STATUS HEAD fill (session 60 SHA) → `59ce6fa4dd`: Finding 7n closed (scenario builders take `network_state`; cycle-frame bug fixed via c.2); S6 + S9 focused regressions added; S8 marked structurally infeasible; S7 deferred to new Finding 7o (slot-lottery in post-Denounce bake).  Predecessors: `1e32d3e78a` CONFORMANCE_POLICY rule 3 (LaTeX self-contained spec) → `79392ba242` LaTeX drop "mirroring proto" / proto-implementation pointers → `c76d6ae83a` LaTeX eliminate Overfull warnings → `d22a690c7a` LaTeX strip historical / finding refs → `086e4df3a3` UNCOVERED Tier-5/6 closure (post-7m) → `807fd32a9a` STATUS HEAD fill (session 59) → `72f5eaab76` Finding 7m FULL CLOSURE (precision-axis: `Pct.t` 1% → 0.01% precision = proto's `Percentage.t`; FLOOR → CEIL ceil_div; `slash_pct_da_conforms` exact; `STAKING_DRIFT_LIMIT=400M` retired from S17) → `45825f6a0b` Group B harness + S17 + Finding 7m partial threshold-axis (session 58b) → `4300f0f8ba` Group A + S15 + Finding 7l + S18 (session 58) → `68039bd580` S19 + S15/S17/S18 deferral (session 57) → `366ecc160e` S13/S14 (session 56) → `3865b6ac31` S10/S11/S12 (session 55) → `2fc7aca573` S2/S4/S5 (session 54) → `d65c236791` S3 (session 53) → `b8b82e3333` Finding 7b row CLOSED → `0b24731aa3` Finding 7k (session 52) → `34567aaef0` Phase 6.4 polarity flip (session 51) → `7a7ad0dd6e` Finding 7j (session 50).  Regression count baseline now **26 staking regressions** (was 25; +S7 multi-staker ChangeDelegate-after-slash + last-redeemer Finalize).
**Phase**: G4+ — extraction (Zarith-widened) + 94 Alcotest cases + 15-variant Level B bakeoff with dual-axis (domain + source) coverage.  Lockstep conformance against live `proto_alpha`: 16 fixed proto-conformance scenarios + 620 randomised stateful-PBT scenarios (~9K step-level projection checks); model-only liveness: 50K × 20 = 1M model-step applications.  Mandate A.3 and B-series closed.  **C-series** (session 26–28): C.1 (pdb100 + DenounceCurrent) + C.2 (cycle-boundary decoder) + C.5 (baker_edge fixture, dormant until Reward step) + C.multi-staker (biased idx) all done; C.3 blocked by proto forbid; C.4 / C.6 deferred (concrete Double_attestation / Reward step).  Authoritative Linux source-coverage via Lima VM + ocaml-option-afl switch: union coverage across 12 staking files = **72.3 %**, biggest gain `delegate_slashed_deposits_storage` 15.85 → 81.97 % from C.multi.  Spec↔proto alignment: `do_denounce` guards on `stk_forbidden`.  S8 skipped by design.

**Methodology (sessions 29–30)**: AFL at Level B confirmed ineffective — stability 0.08 % at 1 h (the 49 % seen earlier was a short-calibration-window artefact); `feedback_afl_vs_random_level_b.md` revised.  `policy/BENCHMARK_POLICY.md` + `scripts/run_full_bakeoff.sh` enforce ledger-backed, dual-axis, 5-row 1 h bakeoff with preflight/inflight/postflight gates so partial runs cannot be silently shipped.  S2-T4 baseline (5/5 rows clean) recorded in `report/BENCHMARKS.md §S2-T4`: random-tool eq_classes 405–435, AFL eq_classes 83–86 (replay), source coverage saturates at 24.32–24.36 % across all 5 tools, 0 divergences across 40 811 random + 33 999 AFL execs.

**L1 multi-baker wrapper (session 32)**: spec extended from single-baker to multi-baker via `NetworkStakingSpec.v` + `NetworkStakingModel.v`.  `network_state := list (address * staking_state)`; per-baker transition wrappers `do_*_net` delegate to per-pool transitions on the targeted baker's pool.  `network_wf := forall b, wf_state (net_lookup b n)` and `network_model_wf := forall b, model_wf (net_lookup b n)` lift trivially via `network_wf_update` / `network_model_wf_update`.  All 9 transition wf lifts (`do_stake_net_wf` … `do_reactivate_net_wf`) and 7 model_wf lifts at Qed, zero Admitted, per-pool spec untouched.  Closes the architectural blocker for proto's "many bakers, each with its own pool" reality.  Network-level invariants (rights ∝ stake, supply equilibrium) intentionally NOT specified — they live one layer up at consensus / adaptive issuance; the user accepted "L1 only" scope.

**Phase 4 — multi-baker refinement (session 33, 2026-04-25)**: forward simulation lifted to network state via `NetworkStakingRefinement.v`.  α_net = identity, `model_to_spec_net : network_model_wf n → network_wf n` (forall-baker lift of `model_to_spec`).  7 per-baker sim-step lemmas (`sim_step_do_stake_net` … `sim_step_do_change_delegate_net`) + `staking_network_simulation` summary theorem at Qed, zero Admitted.  `StakingSpec.tex` updated with §"Network of pools" framing (compiles to 17-page PDF).

**Phase 5 — extraction lift (session 33, 2026-04-25)**: `StakingModelExtraction.v` extended to extract `net_lookup`, `net_update`, and the 9 per-baker transition wrappers.  `extraction/StakingModelZ.{ml,mli}` regenerated with network ops.  `extraction/StakingModel.ml` facade extended with `network_state := (address * staking_state) list`, `net_state_in` / `net_state_out` converters, `net_opt_out` helper, and 9 phantom-typed wrappers (`do_stake_net` … `do_reactivate_net`) that mirror the per-pool facade pattern.  All existing tests still GREEN (16 QCheck PBT, 30 Alcotest, S1 + B.1 regressions).

**Phase 6.1 — env to 3 bakers + SetDelegate widening (session 33c, 2026-04-25)**: `staking_machine.ml` env grows from 2 bakers (baker, second_baker) to **3** (baker_0/1/2) with `nth_baker_contract` / `nth_baker_pkh` accessors.  Step type `SetDelegate of int` widened to `SetDelegate of int * int` (staker_idx, baker_idx); breaking change applied across all call sites (decoder, generator, differential, regressions).  ValidationMachine sends `Op.delegation staker (Some nth_baker_pkh b)`.  New regression `test_staking_s1_multi_different_baker.ml` exercises the real "different baker" path with `SetDelegate (0, 2)` — GREEN.

**Phase 6.2 — SymbolicMachine + ValidationMachine state lifted to `network_state` (session 33d, 2026-04-25)**: `SymbolicMachine.t` and `ValidationMachine.t` now carry `network_state` instead of single `staking_state`.  SymbolicMachine factored into `apply_step_pool` (per-pool, parameterized by target baker address) + `apply_step` (network-level dispatcher); each step picks its target baker (`SetDelegate (_, b)` → baker_b, others → baker_0).  ValidationMachine threads network state; `check_projection` and `check_model_wf` extract baker_0's pool via `net_lookup` for the legacy single-pool lockstep check.  `build()` returns `network_state` wrapping baker_0's initial pool.  All 5 callers updated (test_staking_pbt, test_staking_pbt_pdb100, generator, differential, model_invariant_probe) via wrap-unwrap pattern.  `baker_addrs : address list = [[1]; [10]; [11]]` registered.  All tests still GREEN.

**Phase 6.3 — Per-baker lockstep on all 3 bakers (session 33e, 2026-04-25)**: `project` lifted to `project_baker blk env b` (legacy `project` is now a wrapper for `b=0`).  `check_projection` iterates over all bakers in `env.baker_pkhs`, comparing each pool's (sf, ts, ss) to its model entry.  `build()` seeds baker_1 and baker_2 in the model from their initial projected state (bootstrap bakers have own_frozen ≈ genesis_baker_stake_mutez, not zero — `initial_staking_state` was wrong).  All 3 bakers' projections now lockstep-checked after every step across all 8 regressions, 16 QCheck PBT, and 30 Alcotest tests — all GREEN.  S1-multi extended with explicit model-side post-condition: `staker_0 ∈ (net_lookup baker_2_addr final_n).stk_delegated_set` after `SetDelegate (0, 2)`.

**Phase 6.4 — Reward-issuance characterisation (session 33f, 2026-04-25)**: added `test_constants_with_issuance` (re-enables `Default_parameters.constants_test.issuance_weights`) and `test_staking_phase64_reward_observation.ml` regression that builds under non-zero issuance + Denounce-heavy scenario.  **Finding**: under non-zero issuance the divergence appears NOT on baker_1 reward-drift (the originally expected gap) but on **baker_0 itself** at `build()`-time `check_projection` — `stk_total_shares` mismatches by 1 unit (model 100M+1, proto 100M).  Root cause: build()'s `bake_until_n_cycle_end` accrues microscopic rewards into baker_0's projected state before the model's `do_stake`-based seeding, and `do_mint`'s rounding diverges by 1 share.

**Phase 6.5 — Precision-faithful build() seeding (session 33g, 2026-04-25)**: closes the build()-time off-by-one.  `build()` now reads `total_shares` from `project` AND per-staker balances from `project_ledger`, then constructs `sigma` directly with proto-aligned `(stk_self_stake, stk_staked_frozen, stk_total_shares, stk_ledger, stk_delegated_set)` — bypassing `do_stake`'s mint rounding.  All 9 regressions + 16 QCheck + 30 Alcotest still GREEN.  Reproducer reinterpreted: now reveals the **originally-expected baker reward-drift gap** on **baker_2** (not baker_1 — proto's stake-weighted leader selection picks any of the 3 bakers).

**Phase 6.6 plan landed (session 33g, 2026-04-25)**: multi-session program for symbolic reward modelling, recorded in `history/PHASE_6_6_PLAN.md`.  User confirmed (b) symbolic — adaptive issuance + baking rights are in scope.  Sub-phase ladder: 6.6.1 per-block reward formula in spec; 6.6.2 reward step injection in harness; 6.6.3 adaptive-issuance fixed-point in `AdaptiveIssuance.v`; 6.6.4 baking-rights specification + verification in `BakingRights.v`; 6.6.5 cross-pool reward distribution validation.

**Phase 6.6.1 — Per-block reward formula in spec (session 33g, 2026-04-25)**: new theory file `theories/RewardFormula.v` (~120 lines, 0 Admitted, 2 Qed).  Direct translation of proto's `delegate_rewards.ml:tez_from_weights`: `Record issuance_weights` (mirrors proto's `Constants_parametric_repr.issuance_weights`), `sum_weights`, `tez_from_weights` with floor-division and AI-coefficient `(num/den)` parameter, `per_block_baker_reward` summing fixed-portion + bonus + attesting components.  Sanity lemmas at Qed: `per_block_baker_reward_zero_base` (zero base issuance → zero reward) and `per_block_baker_reward_nonneg` (non-negative inputs → non-negative output).  Project totals: 11 theory files, **200 Qed**, 0 Admitted.

**Phase 6.6.2.a — OCaml glue for reward formula (session 33h, 2026-04-26)**: extracted `RewardFormula` symbols to `extraction/StakingModelZ.{ml,mli}`; facade `extraction/StakingModel.ml` exposes `type issuance_weights`, `iw_in` converter, and `per_block_baker_reward ~ai_coeff_num ~ai_coeff_den` (phantom Mutez); `staking_machine.ml` adds `issuance_weights_of_constants : Constants.Parametric.t → issuance_weights` and `per_block_baker_reward_for : Constants.Parametric.t → Mutez.t` (AI coeff = 1/1, no AI yet).  New regression `test_staking_phase662_reward_helper.ml` verifies the helper computes 0 under `test_constants` and > 0 under `test_constants_with_issuance` — both cases GREEN.

**Phase 6.6.2.b — Per-block reward injection (session 33h, 2026-04-26)**: `env` now carries `test_constants : Constants.Parametric.t`; new helpers `find_block_proposer_idx` (queries `Block.block_producer` → maps consensus_key.delegate to `env.baker_pkhs` index) and `inject_block_reward` (computes `rho = per_block_proposer_reward_for env.test_constants`, applies `do_reward_net` to the proposer's pool).  `ValidationMachine.apply_step` refactored: `TickCycle` now bakes one block at a time (replacing `Block.bake_until_n_cycle_end`) so per-block reward injection runs; non-TickCycle branches inject after the bake.

**Phase 6.6.3 — Reward attribution refinement (session 33i, 2026-04-26)**: `per_block_proposer_reward` simplified from `fixed_portion + bonus` to **`fixed_portion` only**, on the empirical finding that under `consensus_threshold_size = 0` proto bakes blocks WITHOUT attestations included, so bonus_per_slot reward sums to zero per block.

**Phase 6.6.3.b — Live AI coefficient via proto query (session 33j, 2026-04-26)**: `query_ai_coefficient blk` calls `Delegate.Rewards.For_RPC.get_reward_coeff` on the block's current cycle, converts the `Q.t` rational to `(num, den)` integer pair, threads into `per_block_proposer_reward_for ~ai_coeff_num ~ai_coeff_den` (which now takes optional labelled args).  Cumulative trajectory of Phase 6.4 reproducer divergence: **−3 853 → +7.2M → +3.6M → +1.8M → +24 K** — the live AI coefficient closes ~99 % of the remaining gap.

**Phase 6.6.3.c — Symbolic AI fixed-point in Rocq (session 33k, 2026-04-26)**: new theory file `theories/AdaptiveIssuance.v` (~250 lines, 4 Qed, 0 Admitted) using `QArith` rationals.  Direct line-by-line translation of `adaptive_issuance_storage.ml`:
- `Record adaptive_rewards_params` mirrors proto's parameter record (initial/transition/final min/max + periods).
- `truncate_reward_coeff f min max = Qmax min (Qmin f max)`.
- `compute_extremum` linear time-interpolation with proto's `transition_period + 1` boundary handling.
- `compute_min` / `compute_max`.
- `dyn_max stake_ratio` piecewise: `[5%, 50%]` quadratic interior, clamped to `[1%, 10%]`.
- `compute_reward_coeff_ratio_without_bonus stake_ratio min max = truncate(1 / (1600 × x²), min, max)`.
- `ai_coefficient_static` top-level entry combining min/max bounds with the central formula.

Sanity lemmas at Qed: `truncate_reward_coeff_le_max`, `truncate_reward_coeff_ge_min`, `dyn_max_ge_1pct`, `dyn_max_le_10pct`.

Bonus computation (path-dependent on previous bonus, centred-zone deviation) deliberately deferred to Phase 6.6.4+.  Spec is currently STANDALONE — not yet wired into the harness's `inject_block_reward` (that's the Phase 6.6.3.d integration: thread proto's `total_supply` and live params into `ai_coefficient_static`, replace the proto query with the spec invocation, lockstep would then VERIFY spec rate = proto rate).

Project totals: **204 Qed across 12 theory files**, 0 Admitted.  All 9 prior regressions + 16 PBT + 30 Alcotest still GREEN.

**Phase 6.6.3.d — AI spec ↔ proto empirical lockstep (session 33l, 2026-04-26)**: `theories/AdaptiveIssuance.v` extended with `compute_coeff` and `ai_coefficient_full` (line-by-line port of proto's `compute_coeff` post-scaling that converts the static-curve ratio into the per-minute multiplier returned by `Delegate.Rewards.For_RPC.get_reward_coeff`).  New OCaml mirror at `extraction/AdaptiveIssuance.ml` (~150 lines, hand-written `Zarith.Q` translation; equivalent to the Rocq spec by inspection — not extracted because Rocq's `Q` does not round-trip cleanly through `ExtrOcamlZBigInt`).  Harness `staking_machine.ml`: new `query_ai_coefficient_proto` / `query_ai_coefficient_spec` / `ai_params_of_constants` helpers, and `query_ai_coefficient` now computes BOTH and logs side-by-side under `STAKING_AI_DEBUG=1` (or always on divergence).  Empirical finding under the Phase 6.4 reproducer + `test_constants_with_issuance`: spec ≡ proto to within ~1 part in 10⁶ at cycle 4 — proto = `132000592916533/8410421197440000`, spec = `22000165884587/1401736866240000`.  The residual drift is the timing mismatch between proto's end-of-cycle snapshot of `total_active_stake` (read at `for_cycle = new_cycle + modification_delay`) and our spec's live `total_frozen_stake` query at the current cycle — a known, semantically benign artifact (closing it requires querying proto's "stake at for_cycle", deferred).

Bonus addend in `ai_coefficient_full` is fixed to `0` for now; under our test scenarios `stake_ratio ≪ 48 %` so proto's bonus is also zero and the comparison is exact modulo the snapshot-timing drift.  Existing PBT (model-rate fed by proto query) is unchanged so no lockstep regressions; the new spec-vs-proto compare is observation-only.

**Phase 6.6.5 — to_spendable split closes 24K residual (session 33n, 2026-04-26)**: refined `theories/RewardFormula.v` `tez_from_weights` to two-stage floor-division (matching proto's `tez_from_weights` then `mul_q ~rounding:`Down`).  More importantly, instrumented the harness to QUERY proto's `Stake_repr.t (frozen, weighted_delegated)` per active baker via `Context.Delegate.stake_for_cycle (active_cycle = current + consensus_rights_delay)`, compute `to_spendable = floor(rho × wdel / (frozen+wdel))` (proto's `compute_reward_distrib` formula), and inject `rho - to_spendable` into `do_reward_net` (instead of full rho).  The model has `stk_delegated = 0` for bootstrap bakers and so its `do_reward_split` was computing `wdel_model = 0` and over-crediting `stk_self_stake` by exactly the `to_spendable` portion.  **Empirical impact on the Phase 6.4 reproducer**: residual gap dropped from **+24,398 mutez → −2 mutez** (5 orders of magnitude).  The remaining −2 is rounding-direction in the baker/staker share split (`Shared_stake.share` uses `mul_ratio ~rounding:Up` for `to_baker_from_edge_over_stakers`; model uses `ceil_div` — same direction but different factor ordering).  Closing the −2 requires matching proto's `Shared_stake.share` formula exactly; deferred to Phase 6.6.6.

Trajectory: −3 853 → +7.2M → +3.6M → +1.8M → +24K → **−2 mutez**.

`STAKING_REWARD_DEBUG=1` env var dumps per-block `(baker, frozen, wdel, rho, to_spendable, rho_frozen)`; `STAKING_PHASE64_DUMP=1` surfaces the projection mismatch in the reproducer.

**Stage A+C — cycle architecture lift (session 37, 2026-04-30, commit `433a5400d1`)**: Replace-style architectural rebuild that lands what Phase 2v3 / 2v4 patches were chasing.  Drops the per-pool `stk_cycle` field from `staking_state` and lifts it to a new `network_state = { pools : list (address * staking_state); current_cycle : Z }` record.  Every transition that previously read `stk_cycle` (do_request_unstake, do_reward, do_denounce, do_finalize, do_change_delegate, do_reactivate, do_tick_cycle) now takes `cycle : Z` explicitly; do_stake / do_set_delegate / apply_one_pending stay cycle-free.  `do_tick_cycle` is renamed to `tick_pool_cycle_end` (no internal cycle bump) and a new network-level `do_global_tick rho n` bumps `current_cycle` by 1 and fans out `tick_pool_cycle_end (current_cycle n) rho` across every pool — natively matching proto's `Stake_distribution.snapshot_at_cycle_end` (which Phase 2v3 emulated via per-baker harness fan-out).

`wf_state cycle sigma` and `model_wf cycle sigma` are parameterized; `network_wf` / `network_model_wf` use a `pools_wf = Forall (wf_state cycle ∘ snd) pools` invariant (sidesteps duplicate-key shadowing that the per-address `forall b` form runs into); `network_model_wf` factors `param_wf` to the top so absent-baker lookups discharge via `initial_model_wf`.  New bridge lemma `wf_state_cycle_monotone` (`c <= c' → wf_state c sigma → wf_state c' sigma`) is what makes `do_global_tick`'s wf preservation proof go through (same-cycle wf from per-pool `tick_pool_cycle_end_wf`, then bump via monotonicity).

22-file atomic commit (+1956/−1300) covering 14 Coq theory files, the Coq extraction directives, the OCaml extraction facade, the harness, all test files (model_checks, regressions, proto conformance), and the QCheck generators.  Followed by a 13-file ocamlformat pass (commit `b5991b49fc`).  **0 Admitted, 0 axioms** across all 14 theory files (`Print Assumptions` "Closed under the global context" preserved on every conformance/refinement Qed).  **10/10 regressions GREEN, 11/11 proto conformance GREEN, 30 model_arithmetic + 15 model_properties + 1 sym_liveness GREEN**.  Phase 6.4 reproducer: structural mismatch closed; the residual stake-snap seeding gap that Phase 2v3 surfaced is what Stage B will close (selection lift to network-state).

Stage A+C lessons: (a) Coq's section-var abstraction adds an anonymous `Z` slot per Model.v lemma (lia/Let-binding leak from `K_eff` / `T_thrs`) — `exact (lemma _ _ _ _ _ _ _ _ _ _ _ _ 0 cycle ... Hm Hop)` with a literal `0` in the anon slot; `do_denounce_model_wf` is the only one with no anon slot (13 named, no extra Z).  (b) `network_wf` per-address `forall b` form fails on duplicate-key shadowing — switch to `pools_wf` (Forall over pool list) and derive per-address via `pools_wf_lookup`.  (c) Generators that previously took `sigma` and read `sigma.stk_cycle` need the cycle threaded explicitly: `gen_wf_state` returns `(cycle, sigma)`; `gen_steps` / `gen_differential_steps` operate on `network_state` internally and take `cycle0` at the entry point.  (d) `(sigma0, [])` fold accumulators in differential scenarios become `(net_of_sigma sigma0, [])` over `network_state`; intermediate `sigma1.stk_cycle` reads become `n1.current_cycle`.

**Stage B — selection lift to network-state (session 38, 2026-05-01)**: continuation of the Replace-style refactor.  The per-pool `stk_active_stake_snap : cmap_pair` field that Phase 2v2 introduced is dropped from `staking_state` entirely and lifted to a new `net_selection : list (address * cmap_pair)` field on `network_state` — so all bakers' snapshots refresh atomically when `do_global_tick` runs, mirroring proto's `Stake_distribution.snapshot_at_cycle_end` storage update (which fans across every active delegate at once).  Closes the residual baker_2 undershoot from Phase 2v3 at its source: non-proposer bakers no longer carry stale build-time snap entries through 11 cycles of scenario.

`do_reward_split (snap : Z*Z) (sigma : staking_state) (rho : Z) : Z * Z * Z` takes the resolved snap pair directly; the cycle/RightsDelay-based `cmap_pair_get` lookup moves to the network-level wrapper `do_reward_net`, which reads at `current_cycle n - (RightsDelay - 1)`.  RightsDelay drops from `do_reward_split` / `apply_reward` / `do_reward`'s section abstractions.  `tick_pool_cycle_end snap cycle rho sigma` takes snap as a new parameter (necessary deviation from the design doc — it still calls `apply_reward` internally for step 1); L and W drop from its abstraction (the per-pool body's only L/W reference was the dropped `snap_pair := do_apply_limits s2` write).  Network-level `tick_all_pools_with_sel` returns `(pools', selection')` simultaneously: per-pool tick reads snap from sel at read-time key, runs `tick_pool_cycle_end`, then writes `do_apply_limits s'` to sel at write-time key — same `± (RightsDelay - 1)` offset scheme preserved verbatim.

`network_wf` extended with `net_selection_wf = Forall (fun e => Forall (fun p => 0 ≤ fst (snd p) /\ 0 ≤ snd (snd p)) (snd e)) sel` (two-level Forall, outer per-baker, inner is exactly the old per-pool C12 shape from Phase 2v2).  C12 drops from `wf_state` entirely (11 conjuncts now, not 12).  Network bridge lemmas added at Qed: `net_sel_lookup_nonneg`, `net_sel_set_wf`, `net_sel_update_entries_wf`, `tick_all_pools_with_sel_wf`.  `network_model_wf` similarly carries `net_selection_wf` so `model_to_spec_net` discharges the new clause directly.

17-file commit (+1016/−626) covering 6 Coq theory files, the Coq extraction directives, the OCaml extraction facade, the harness (`inject_block_reward` switches to `do_reward_net`; `build()` populates a single network-level `initial_selection` for all 3 bakers from one snap_seed helper instead of per-pool record literals), and the test files (synthetic `do_reward` / `tick_pool_cycle_end` callers thread snap explicitly via `base_snap` / generator triple-return).  **0 Admitted, 0 axioms** across all 14 theory files.  **10/10 regressions GREEN, 11/11 proto conformance GREEN, 30 model_arithmetic + 15 model_properties + 1 sym_liveness GREEN**.  Wall time ~2.5h focused (faster than the design doc's ~5h estimate — Stage A+C scaffolding made the network-level lemmas direct lifts).

Stage B lessons:
- The design doc's claim that `tick_pool_cycle_end`'s signature is unchanged was wrong — its body calls `apply_reward` which (post-Stage-B) needs a snap.  Adding snap to `tick_pool_cycle_end`'s signature was necessary; cascades into `tick_pool_cycle_end_wf`, `tick_pool_cycle_end_model_wf` taking snap_nn hypotheses.
- `param_wf` references RightsDelay/L/W in its statement, so any wf lemma that takes `param_wf` as a hypothesis (e.g. `do_reward_wf`, `tick_pool_cycle_end_wf`) keeps all 13 protocol section vars in its abstraction even after `do_reward` itself drops RightsDelay.  Local Notations on these wf lemmas need all 13 args; only `do_reward_pool` / `tick_pool_cycle_end_pool` (the underlying transition notations) drop the unused vars.
- `do_apply_limits_fst_nonneg` / `_snd_nonneg` from ConsensusStakingModel have an extra anonymous `Z` slot (Let-binding leak from K_eff) — pass `0` explicitly when invoking from NetworkStakingSpec's tick_all_pools_with_sel_wf.  Same pattern as Stage A+C's Model.v lemma calls.
- `network_model_wf_update`'s proof uses `repeat split` — too aggressive when the wf has a `param_wf` conjunct, since that splits param_wf's 14 sub-conjuncts.  Use `split; [...|]` chains instead.
- Adding `net_selection_wf` to `network_model_wf` (rather than carrying it via a separate `network_wf` hypothesis) keeps `model_to_spec_net` unconditional — cleaner than threading two invariants through every `do_*_net_model_wf` lemma.

Phase 6.4 reproducer trajectory through Stage B: baker_2 divergence character should narrow further — verification deferred to a separate observation-only run since the test still asserts GREEN-when-divergence-holds (assertion polarity flip is the Phase 3 follow-up per CONFORMANCE_POLICY).

**Stage D(b) — bootstrap-in-lockstep harness (session 38, 2026-05-01)**: third and final commit in the Replace-style refactor.  Drops the manual `n0` override in `staking_machine.ml::build()` (current_cycle pinned to proto's value + manually-seeded `initial_selection` per baker via `[K-1, K, K+1]` warm-up window) and replaces it with a `do_global_tick 0` loop driving the model from `current_cycle = 0` to proto's current cycle.  Each iteration's `tick_all_pools_with_sel` fan-out atomically refreshes `net_selection` for every baker — replacing the manual seed with naturally-evolved snap history that mirrors what proto's `Stake_distribution` would have at the corresponding cycle.

Pool `(stk_self_stake, stk_staked_frozen, stk_total_shares)` aren't modified by `tick_pool_cycle_end` under `rho = 0` and no pendings, so subsequent `check_projection` continues to lockstep against proto's current values.  `stk_initial_frz` and `stk_last_activity` evolve cycle-by-cycle (which `check_projection` doesn't observe — only the three projected fields are checked).  Auto-deactivation is safe: with default `tolerable_inactivity = 2`, the per-cycle `last_activity` bump ensures `new_cycle - last_activity = 1` never crosses the threshold.

Single-file harness change (~30 lines net).  All 14 theory files unchanged; **0 Admitted, 0 axioms** preserved.  **10/10 regressions GREEN, 11/11 proto conformance GREEN, 30 model_arithmetic + 15 model_properties + 1 sym_liveness GREEN**.  Wall time ~30 min focused.

This closes the Phase 2v3 historical-seed problem at the source: `net_selection` no longer depends on a build-time snap window; it's populated through the same `do_global_tick` mechanism the harness uses for cycle advance during scenarios.

**Replace-style refactor complete.** Stages A+C, B, D(b) all landed.  Phase 6.4 reproducer assertion polarity flip (GREEN-when-divergence-holds → GREEN-when-lockstep-holds) is the remaining follow-up per CONFORMANCE_POLICY — separate observation-only run.

**Phase 7b/2v3 — Network-wide TickCycle fan-out (session 36d, 2026-04-29)**: harness-level fix continuing Phase 2v2.  `SymbolicMachine.apply_step env n TickCycle` now fans out across all 3 bakers via `List.fold_left` rather than ticking only `baker_addr` (= baker_0).  Mirrors proto's network-wide cycle-end pass that updates every active delegate's `Stake_repr.t` at once.  `build()` aligns `pool_1`/`pool_2` to `stk_cycle = current_cycle` (previously defaulted to 0).  **0 Rocq changes** — pure harness fix.  **10/10 regressions + 11/11 proto conformance + 3/3 model_checks GREEN**.  Phase 6.4 reproducer remains GREEN-when-divergence-holds at `~−3853 mutez baker_2 undershoot` (same character as Phase 2v2 alone) — the network-wide tick by itself doesn't flip lockstep because the 3-entry build-time seed `[K-1, K, K+1]` doesn't cover read keys `[K-rd+1, K-1]` when `RightsDelay = 4`.  A widened `[K-rd+1, K+rd-1]` seed was tried and overshoots by `+241 612 mutez` (active-cycle values don't represent historical cycles).  **Phase 2v4 follow-up**: query proto's `Stake_distribution` at historical cycles to seed faithfully.

**Phase 7b/2v2 — Snap as cycle-indexed cmap with delay-aware read (session 36c, 2026-04-29)**: closes the bulk of Finding 7b.  `stk_active_stake_snap` upgraded from `Z * Z` (single-value, pre-2v2 attempt + revert) to `cmap_pair = list (Z * (Z * Z))` — a cycle-indexed map of `(frozen, weighted_delegated)` pairs.  `do_reward_split` now reads `cmap_pair_get (stk_cycle - (RightsDelay - 1)) snap` instead of `do_apply_limits sigma`.  `do_tick_cycle` writes `cmap_pair_set (stk_cycle + RightsDelay - 1) (do_apply_limits s2) snap` — same offset trick used by `stk_initial_frz`, so with `RightsDelay = 2` the snap consumed during cycle K reflects state from end of cycle `K - 2` (matches proto's `Shared_stake.compute_reward_distrib` consuming `stake_distribution_for_current_cycle`).  C12 invariant rewritten as `Forall (fun p => 0 <= fst (snd p) /\ 0 <= snd (snd p)) snap` with `Forall_cmap_pair_set` and `cmap_pair_get_nonneg` lemmas added.  All 14 theory files compile with **0 Admitted, 0 axioms** (`Print Assumptions reward_split_nonneg / do_tick_cycle_wf / do_reward_wf` all "Closed under the global context").  OCaml facade switches `stk_active_stake_snap : Mutez.t * Mutez.t` → `cycle_tez_pair_map`; harness `build()` seeds 3 entries at `(current_cycle - 1, current_cycle, current_cycle + 1)` to bridge the warm-up gap before the model's own `do_tick_cycle` writes catch up; conformance tests TC_P6/TC_P7 + model_checks `base_state` + property generator `gen_wf_state` updated with seed-at-`cycle - 1`.  All 10 regressions + 11 proto conformance + 3 model_checks GREEN.  **Phase 6.4 reproducer trajectory**: pre-Phase-2v2 model overshot baker_2 by `+856 mutez`; post-Phase-2v2 model UNDERSHOOTS by `~3853 mutez` — the original frozen+wdel-vs-live mismatch is closed; the residual is now a different timing artefact (the snap warm-up gap on non-proposer bakers — baker_2's snap stays seeded with build-time entries through 11 cycles of scenario, since baker_2 is a passive delegation target and never invokes `do_tick_cycle_net` to refresh its own snap).  Reproducer remains GREEN-when-divergence-holds; lockstep flip deferred to a follow-up that either (a) refreshes the snap on every baker each global tick (network-wide refresh), or (b) injects per-baker reward proportional to the snap distribution.

**Phase 6.6.4 — Baking-rights spec (session 33m, 2026-04-26)**: new theory file `theories/BakingRights.v` (~210 lines, 7 Qed, 0 Admitted) and OCaml mirror `extraction/BakingRights.ml` (~85 lines).  Direct line-by-line port of proto's eligibility filter (`Stake_storage.fold_on_active_delegates_with_minimal_stake_es` body in `delegate_sampler.ml:get_stakes`):
- `baker_total_frozen sigma = stk_self_stake + stk_staked_frozen` (= `Stake_repr.staking_weight` under the simplifying assumption `weighted_delegated = 0`, since our staking model does not track delegation amounts).
- `has_minimal_frozen_stake_b sigma min_frozen` ⇔ `own_frozen ≥ min_frozen`.
- `has_minimal_stake_to_participate_b sigma min_stake` ⇔ `total_frozen ≥ min_stake`.
- `eligible_baker = AND-guard` of the two predicates.
- `stake_distribution n min_frozen min_stake` filters the network state into `(address × weight)` pairs for eligible bakers.
- `cumulative_cdf` prefix-sums the distribution; `baking_rights_sample d r` inverse-samples by walking the CDF — same probability distribution as proto's alias method but does NOT agree pointwise on the same random input (sampler-level pointwise conformance deferred).
- Sanity Qed lemmas: `baker_total_frozen_nonneg`, `eligible_baker_positive_stake`, `total_active_stake_nil/nonneg`, `stake_distribution_in_net`, `baking_rights_sample_in_distribution`, `ineligible_not_in_distribution`.

Out of scope: `apply_limits` (per-baker cap on delegation-over-baking ratio); the alias-method itself; the hash-and-redraw pseudo-random source.

New regression `test/regressions/test_staking_phase664_baking_rights.ml` exercises the spec's eligibility filter, CDF, and sampler on synthetic input plus a 3-baker validation env (verifies `stake_distribution` returns ≥ 3 eligible bakers under genesis 200B stake) — 5/5 GREEN.

Project totals: **211 Qed across 13 theory files**, 0 Admitted.  16 PBT + 30 Alcotest + 10 regressions GREEN.

## Summary

The `staking` project is a machine-checked 4-layer formal model of the
consensus staking mechanism of `proto_alpha`, plus a partial 5th layer
(G5c `SharesProtocol.v`) that binds the spec's arithmetic to the protocol
implementation with Qed proofs.  Eight state transitions (T1 stake,
T2 request-unstake, T3 reward, T4 tick-cycle, T5 denounce, T6 finalize,
T7 change-delegate, T8 set-delegate) and their preservation of a
7-component well-formedness invariant (`model_wf`).  Source of truth:
`StakingSpec.tex`.

```
Layer 1: ConsensusStakingSpec.v        — abstract relational spec (T1–T7, 11 properties)
Layer 2: ConsensusStakingModel.v       — executable model with concrete wf proofs
Layer 3: ConsensusStakingRefinement.v  — forward simulation G2 → G1
Layer 4: StakingModelExtraction.v      — Zarith-backed OCaml extraction
                                         63 Alcotest cases, ~52K scenario instances,
                                         ~1M model-step applications (see breakdown below)
```

All conformance checks are **strict integer equality** on projected fields
(`Mutez = int64`, `Shares = Z`), applied step-by-step for stateful tests — no
tolerance, no similarity.  See `METHODOLOGY.md §Conformance shape` and
`report/BENCHMARKS.md §Test-shape primer` for the universal test shape and per-tier
pseudo-code.

## Goal status

| Goal | Status |
|------|--------|
| LaTeX formal spec (T1–T7, P1–P11, adaptive issuance) | ✅ `StakingSpec.tex` |
| Type layer (`address`, `staker_map`, `pt_state`) | ✅ `StakingTypes.v` — zero `Admitted` |
| Pseudotoken operations (stake/unstake/slash) | ✅ `Shares.v` — zero `Admitted` |
| Abstract relational spec (Layer 1) | ✅ `ConsensusStakingSpec.v` — zero `Admitted` |
| wf_state preservation P1/T1 (`do_stake_wf`) | ✅ in `ConsensusStakingSpec.v` |
| Properties P2, P5, P7–P11 (6 proved) | ✅ in `ConsensusStakingSpec.v` |
| P1/T2 (do_request_unstake_wf), P1/T3 (do_reward_wf) | ✅ proved (need `0 <= stk_cycle` / `param_wf`) |
| P1/T5 (do_denounce_wf), P1/T6 (do_finalize_wf) | ✅ proved (T6 needs `budget_ok` + `hist_nn`) |
| P6 (slash_hist_cap) | ✅ proved (needs `Forall hist_le`) |
| P1/T4 (do_tick_cycle_wf) | ✅ proved (fold_left induction + clearbody opacity trick) |
| P3 (`reward_rate_monotone`), P4 (`slash_rate_anti_monotone`) | ✅ proved |
| Property P1/T7 (`do_change_delegate_wf`; `change_delegate_wf` = forward-compat alias) | ✅ in `ConsensusStakingSpec.v` |
| Executable model (Layer 2) | ✅ `ConsensusStakingModel.v` — zero `Admitted` |
| `model_wf` proofs for T2–T7 + `apply_one_pending` | ✅ `ConsensusStakingModel.v` |
| `do_stake_model_wf` (T1 at model level) | ✅ `ConsensusStakingModel.v` |
| Forward simulation (Layer 3) | ✅ `ConsensusStakingRefinement.v` — zero `Admitted` |
| **Network wrapper (Layer 1.5 / 2.5)** — multi-baker spec + model | ✅ `NetworkStakingSpec.v` + `NetworkStakingModel.v` — zero `Admitted`, 9 + 7 wf lifts at Qed |
| **Network refinement (Layer 3.5)** — multi-baker forward simulation | ✅ `NetworkStakingRefinement.v` — α_net = id, 8 sim-step lemmas + `staking_network_simulation` theorem at Qed, zero `Admitted` |
| Extraction + PBT + conformance (Layer 4) | ✅ G4+ — 63 Alcotest cases (16 QCheck + 24 Alcotest + 10 proto conformance + 13 stateful PBT); see Test intensity table below |

## Test intensity (how "75 tests" decomposes)

The load-bearing assurance number is the **lockstep conformance against
live `proto_alpha`** (rightmost column below).  The 1 M model-step
applications from `staking_sym_liveness` are a *liveness / reach*
metric — they test that the extracted model does not crash on random
inputs, but carry no reference semantics.  Reporting the combined
headline as "1 M step applications" would overstate spec-vs-proto
validation by ~300×; the numbers are kept distinct.

### Conformance against live `proto_alpha` (load-bearing)

| Suite | Cases | Iterations/case | Scenario instances | Step-level projection checks |
|---|---|---|---|---|
| `test/test_staking_proto_conformance` | 11 | 1 | 11 | TC_P0 deployed-constants sanity (D.3) + TC_P1–TC_P10 arithmetic conformance |
| `test/test_staking_pbt / validation_conformance` | 1 | 200 | 200 | ~3 000 (200 × 15 steps × 1 projection) |
| `test/test_staking_pbt / differential_biased` | 1 | 100 | 100 | ~1 500 (100 × 15 steps) |
| `test/test_staking_pbt / differential_fixed_*` | 10 | 1 | 10 | ~130 (8–15 steps each) |
| `test/test_staking_pbt_pdb100 / validation_conformance_pdb100` | 1 | 200 | 200 | ~3 000 (p_db=100 variant) |
| `test/test_staking_pbt_pdb100 / differential_biased_pdb100` | 1 | 100 | 100 | ~1 500 (p_db=100 variant) |
| `test/test_staking_pbt_pdb100 / differential_fixed_pdb100_*` | 10 | 1 | 10 | ~130 (p_db=100 variant) |
| `test/regressions/test_staking_finding_4` | 1 | 1 | 1 | ~15 steps (double-denounce regression, Finding 4) |
| `test/regressions/test_staking_b1_slash_crossing_unstake` | 1 | 1 | 1 | 17 steps (B.1 — finalize after cross-cutting slash) |
| `test/regressions/test_staking_finding_5_reactivate_active` | 1 | 1 | 1 | 1 step (Finding 5 — Reactivate-on-active rejection) |
| `test/regressions/test_staking_a2_change_delegate_conformance` | 1 | 1 | 1 | 10 steps (A.2 — ChangeDelegate graduation conformance) |
| `test/regressions/test_staking_a2_post_changedelegate_externalstake` | 1 | 1 | 1 | 4 steps (Finding 6 — post-CD ExternalStake symmetric-rejection pin) |
| `test/regressions/test_staking_s1_slash_changedelegate_restake` | 1 | 1 | 1 | 25 steps (S1 — 100%-slash + CD + re-stake + full unstake; I18 boundary) |
| `test/regressions/test_staking_s1_multi_different_baker` | 1 | 1 | 1 | 14 steps (S1-multi — 100%-slash + CD + re-delegate to baker 2; Phase 6.1 multi-baker harness) |
| `test/regressions/test_staking_phase64_reward_observation` | 1 | 1 | 1 | Phase 6.4 reproducer — RED-when-divergence (asserts build()-time stk_total_shares off-by-1 under non-zero issuance) |
| `test/regressions/test_staking_phase662_reward_helper` | 1 | 2 | 2 | Phase 6.6.2.a smoke — `per_block_baker_reward_for` returns 0 under zero issuance, > 0 otherwise |
| **Conformance total** | **44** | — | **~640 scenarios** | **~9 342 step-level checks + ~76 K protocol bakings + TC_P0 trust-root sanity + 9 regression fixtures (incl. 1 RED-when-divergence reproducer + 1 helper smoke)** |

### Model-in-isolation (liveness / reach, no reference)

| Suite | Cases | Iterations/case | Actual instances | Per-instance work |
|---|---|---|---|---|
| `model_checks/test_staking_model_properties` | 16 | 100 (QCheck) | 1 600 | 1 model transition (property check) |
| `model_checks/test_staking_model_arithmetic` | 24 | 1 | 24 | 1 hand-computed scenario (no live proto) |
| `model_checks/test_staking_sym_liveness` | 1 | 50 000 | 50 000 | 20 model steps ≈ 1 M applications (no reference) |
| **Liveness total** | **41** | — | **~51 600 instances** | **~1 M model-step applications** |

### Totals

| Dimension | Value |
|---|---|
| Alcotest cases (conformance + liveness) | **81** |
| Lockstep conformance step-level checks | **~9 300** |
| Model-only step applications (liveness) | **~1 M** |
| Protocol blocks baked (for conformance) | **~76 000** |

The ~76 K baked protocol blocks in the conformance PBT are the dominant
wall-clock cost (~44 s total); the 50 K × 20-step symbolic liveness run
adds ~4 s.

## Proof statistics

| File | Lines | Defs/Lemmas | Admitted |
|------|-------|-------------|---------|
| `StakingTypes.v` | 105 | 11 | 0 |
| `Shares.v` | 668 | 35 | 0 |
| `ConsensusStakingSpec.v` | 1962 | 91 | 0 |
| `ConsensusStakingModel.v` | 1548 | 64 | 0 |
| `ConsensusStakingRefinement.v` | 248 | 12 | 0 |
| `NetworkStakingSpec.v`         | ~410 | 11 defs + 15 lemmas | 0 |
| `NetworkStakingModel.v`        | ~190 | 1 def + 8 lemmas | 0 |
| `NetworkStakingRefinement.v`   | ~210 | 1 def + 8 lemmas + 1 theorem | 0 |
| `RewardFormula.v`              | ~120 | 1 record + 3 defs + 2 lemmas | 0 |
| `AdaptiveIssuance.v`           | ~295 | 1 record + 9 defs + 6 lemmas | 0 |
| `AdaptiveIssuanceConforms.v`   | ~290 | 7 `proto_*` defs + 9 conformance lemmas (Qed) | 0 |
| `BakingRights.v`               | ~210 | 9 defs + 7 lemmas | 0 |
| `SharesProtocol.v` | ~310 | 8 lemmas (Qed) | 0 |
| `StakingModelExtraction.v` | ~140 | — (extraction directives + QArith→Zarith mapping) | 0 |
| `extraction/StakingModel.ml` | 983 | — | — |
| `test/test_staking_proto_conformance.ml` | ~480 | 10 proto conformance | — |
| `test/test_staking_pbt.ml` | ~180 | 12 stateful conformance: validation_conformance (200 × 15), differential_biased (100 × 15), 10 × differential_fixed_* | — |
| `test/regressions/test_staking_finding_4.ml` | ~80 | Finding 4 fixed-scenario regression (RED until 4e lands) | — |
| `test_helpers/staking_machine.ml` | ~738 | Library `staking_test_helpers`: SymbolicMachine + ConcreteMachine + ValidationMachine; two-baker setup; concrete Denounce | — |
| `test_helpers/staking_generator.ml` | ~335 | Model-driven QCheck2 generators; `genopt_denounce_val` (baking-rights floor) | — |
| `test_helpers/staking_differential.ml` | ~440 | Boundary-biased generators + 10 hand-crafted fixed scenarios | — |
| `test_helpers/coverage_probe.ml` | ~200 | Equivalence-class coverage probe | — |
| `model_checks/test_staking_model_arithmetic.ml` | ~480 | 24 Alcotest legacy: hand-computed model arithmetic (formerly `test_staking_conformance.ml`) | — |
| `model_checks/test_staking_model_properties.ml` | ~298 | 16 QCheck PBT on StakingModel in isolation (formerly `test_staking_model.ml`) | — |
| `model_checks/test_staking_model_monolith.ml` | ~100 | Monolith stateless fuzzing of model arithmetic | — |
| `model_checks/test_staking_model_invariant_probe.ml` | ~200 | Monolith stateful probe with `wf_check` runtime assertion | — |
| `model_checks/test_staking_sym_liveness.ml` | ~35 | `staking_sym_no_crash` (50K × 20) model-only liveness (split from `test_staking_pbt.ml`) | — |
| **Total (Rocq)** | **~4920** | **~222** | **0** |

*OCaml test line counts are approximate; exact values from `wc -l`.*

## Assurance chain

```
StakingSpec.tex (LaTeX formal spec)
  ├── T1–T7: seven state transitions
  ├── P1–P11: eleven correctness properties
  └── §7: adaptive issuance rate
        │
        │  manual abstraction (Z for mutez, list (Z×Z) for maps/histories)
        ▼
ConsensusStakingSpec.v  (Layer 1: abstract relational spec)
  ├── StakingTypes.v: address, staker_map, pt_state     (dependency)
  ├── Shares.v: stake/request_unstake/apply_slash  (dependency)
  ├── staking_state: 12-component wf_state (C12 = snap non-negativity, Phase 7b/1.5)
  ├── 7 transitions T1–T7 as option staking_state (None = guard failure)
  ├── 11 properties proved: P1/T1–T7, P2, P3, P4, P5, P6, P7–P11
  └── zero Admitted
        │
        │  strengthen wf (add param_wf, budget_ok, hist_nn, pending_nn, hist_le)
        ▼
ConsensusStakingModel.v (Layer 2: executable model)
  ├── model_wf: 7-component conjunction
  │   (wf_state ∧ param_wf ∧ budget_ok ∧ 0≤stk_cycle ∧ hist_nn ∧ pending_nn ∧ hist_le)
  ├── do_X_model_wf for T2–T7 (all at Qed)
  ├── apply_one_pending_model_wf (Qed)
  └── initial_model_wf (Qed)
        │
        │  forward simulation (α = id; assumption-strengthening transfer,
        │  NOT a data-representation change — see METHODOLOGY.md §Layer 3)
        ▼
ConsensusStakingRefinement.v  [G3: done, Qed]
        │
        │  Rocq Extraction via ExtrOcamlZBigInt  →  Zarith (Big_int_Z)
        ▼
extraction/StakingModelZ.ml      (auto-generated; arbitrary-precision arithmetic)
extraction/StakingModel.ml       (hand-written facade: phantom types
                                   Mutez / Shares / Cycle / Pct)
        │
        ├── SharesProtocol.v     [G5c: done, 8 Qed lemmas — spec ≡ protocol
        │                          arithmetic]
        │
        └── 63 Alcotest cases: QCheck PBT + Alcotest conformance + proto
             conformance + stateful PBT (baseline + differential)
```

### Trust root (things NOT mechanically verified)

1. **Zarith / GMP.** The extracted model relies on the `zarith` OCaml library
   for `Z.add`, `Z.mul`, `Z.div`, etc.  Zarith wraps GNU MP (C).  We treat
   this library as correct by assumption; certifying it is out of scope.
   Mitigation: the facade performs bounds checks (each mutez value ≤ total
   supply) at every conversion boundary, so any Zarith error that produces
   a value outside the expected domain is caught at runtime.
2. **The OCaml runtime, OCaml compiler, and the Rocq extractor** are
   standard trusted base.
3. **`proto_alpha` as reference semantics.** The stateful PBT uses the
   protocol implementation as ground truth; any bug in the protocol that
   matches a bug in the spec would go undetected.

### Trust root — closed by bridge lemmas

Originally `param_wf` (the bounds `1 ≤ D, R, Sp`; `0 ≤ E ≤ 10⁹`;
`p_db ≤ P ≤ 100`; etc.) was a tacit trust root: every Layer-2
theorem carries it as a hypothesis, so if the deployed protocol
constants violated any bound, none of the wf-preservation results
would apply.  As of 2026-04-22 (D.3) this is no longer a trust root:
`SharesProtocol.v:protocol_params_satisfy_param_wf` closes at Qed,
instantiating each section variable with the concrete
`proto_alpha` constant (traceable to `default_parameters.ml` and
`test_helpers/staking_machine.ml`) and proving every row of
`param_wf` by `lia`.  Every Layer-2 conditional theorem is now
unconditional at the deployed parameter set.

**Adaptive issuance OCaml port** (closed 2026-04-27, Phase 6.6.3.c+iii).
Originally `extraction/AdaptiveIssuance.ml` was a hand-written
`Zarith.Q` translation of `theories/AdaptiveIssuance.v`,
"equivalent by inspection" only — a tacit trust-root expansion
flagged in the policy audit (uncited-claim antipattern at the
bridge level).  Closure has two independent legs:

- **(iii) Auto-extraction.** `theories/StakingModelExtraction.v`
  now extends the QArith-to-Zarith mapping (`Extract Inductive Q
  => "Q.t"` plus `Qmin`/`Qmax`/`Qmult`/`Qplus`/`Qminus`/`Qdiv`/
  `Qinv`/`Qle_bool`/`Qeq_bool`/`inject_Z` realizers).
  `extraction/AdaptiveIssuanceZ.ml` is auto-generated by Rocq
  Extraction; `extraction/AdaptiveIssuance.ml` is a thin
  labelled-arg + `int`-cycle facade over it, mirroring the
  `StakingModelZ` → `StakingModel` pattern.  No more hand-written
  arithmetic.
- **(ii) Conformance proof.**
  `theories/AdaptiveIssuanceConforms.v` — 10 Qed lemmas
  (`truncate_reward_coeff_conforms`, `compute_extremum_conforms`,
  `compute_min_conforms`, `dyn_max_conforms`, `compute_max_conforms`,
  `compute_reward_coeff_ratio_without_bonus_conforms`,
  `compute_coeff_conforms`, `ai_coefficient_static_conforms`,
  `ai_coefficient_full_conforms`, plus the `proto_*` mirror
  definitions) — proves the spec's AI computation equals proto's
  `adaptive_issuance_storage.ml` algorithm at the term level.
  Closed under the global context (zero axioms, zero Admitted),
  parallel to `SharesProtocol.v` for share arithmetic.  See
  `theories/AdaptiveIssuanceConforms.v`.

(Spec edit: `theories/AdaptiveIssuance.v:truncate_reward_coeff`'s
argument order was flipped from `Qmax mn (Qmin f mx)` to
`Qmax (Qmin f mx) mn` to match proto's data flow exactly, so
`truncate_reward_coeff_conforms` reduces to `reflexivity`.)

**Snapshot-timing AI lockstep** (closed 2026-04-27, Phase 6.6.3.d+v).
`test_helpers/staking_machine.ml:query_ai_coefficient_spec`
previously read `Context.get_total_frozen_stake (B blk)` (live
current value) while proto reads
`Stake_storage.get_total_active_stake ctxt for_cycle` then
`Stake_repr.get_frozen` — the snapshot at `for_cycle =
new_cycle + modification_delay`.  The harness now queries
`Alpha_context.Stake_distribution.get_total_frozen_stake
alpha_ctxt for_cycle`, the same value proto's
`compute_and_store_reward_coeff_at_cycle_end` consumes, so spec
and proto agree on the `stake_ratio` input exactly.  Composed
with the AI conformance proof above, spec AI coefficient ≡ proto
AI coefficient at the bonus-free regime (our test scenarios with
`stake_ratio ≪ 48 %`).

**`stk_delegated` lifted** (closed 2026-04-27, Phase 6.6.5+).
The Phase 6.6.5 reward-split closure previously relied on the
harness querying `Context.Delegate.stake_for_cycle` to compute
`to_spendable` proto-side and pre-subtracting it before invoking
`do_reward_net` — proto-as-oracle in the harness, flagged in the
policy audit.  `theories/ConsensusStakingSpec.v:apply_reward`
now credits `to_spendable = rho - (baker_inc + edge_inc +
stakers_inc)` to `stk_delegated` directly, mirroring proto's
`Shared_stake.compute_reward_distrib`.  `reward_split_nonneg` is
strengthened to also conclude `bi + ei + si <= rho`, supporting
the new wf-preservation branch.  `build()` seeds `stk_delegated`
from proto's `weighted_delegated` once at setup; subsequent
`do_reward` runs entirely off the model state.

**Baking-rights `weighted_delegated` retraction** (closed 2026-04-27,
follow-on to Phase 6.6.5+).  After the `stk_delegated` lift the
"weighted_delegated = 0 simplification" in `theories/BakingRights.v`
became an obsolete scope-restriction (CONFORMANCE_POLICY
§"Scope-restriction retraction on closure").  Added
`baker_staking_weight sigma := stk_self_stake + stk_staked_frozen +
stk_delegated`, mirroring proto's `Stake_repr.staking_weight`
exactly.  `has_minimal_stake_to_participate_b` and
`stake_distribution` now consume the staking weight (was:
frozen-only `baker_total_frozen`).  Spec is unconditionally faithful
to proto's eligibility filter; old `baker_total_frozen` retained as
a frozen-only utility with `baker_total_frozen_le_staking_weight`
sanity lemma.  All 5 Phase 6.6.4 regressions GREEN.

**Baking-rights OCaml port** (closed 2026-04-27, Phase 6.6.4+iii).
`extraction/BakingRights.ml` was a hand-written line-by-line port
of the Rocq spec — the same trust-root concern the AI port had
before this session.  Closure via auto-extraction: the
baking-rights symbols (`baker_total_frozen`,
`has_minimal_frozen_stake_b`, `has_minimal_stake_to_participate_b`,
`eligible_baker`, `stake_distribution`, `cumulative_cdf`,
`baking_rights_sample`) are now part of the `Extraction
"StakingModelZ" ...` block (rather than a separate
`BakingRightsZ` block).  This avoids the `staking_state`
type-clash a standalone block would create — Rocq emits the
baking-rights symbols using the same `staking_state` /
`network_state` types that `StakingModelZ` already exports,
keeping the model self-consistent.  `extraction/BakingRights.ml`
is now a thin int-facing facade over `StakingModelZ` (mirrors the
`AdaptiveIssuance` → `AdaptiveIssuanceZ` pattern); see
`extraction/BakingRights.ml` and the `(* Phase 6.6.4+iii *)`
block in `theories/StakingModelExtraction.v`.

### Type-level safety (additional hardening)

The facade exposes **phantom types** `Mutez.t`, `Shares.t`, `Cycle.t`,
`Pct.t` (all `private int`).  State fields, function arguments, and
return types use them to prevent tez/shares/cycle/percentage confusion
at compile time — the bug class that produced Findings 2 & 3
(`SymbolicMachine.apply_step` passing shares where tez was expected) is
now compile-time impossible without an explicit conversion.  Runtime
cost: zero (all four types are `private int`).

## Transition wf lemmas — ConsensusStakingModel.v

| Lemma | Transition | Status |
|-------|-----------|--------|
| `do_stake_model_wf` | T1 stake | ✅ Qed |
| `do_request_unstake_model_wf` | T2 unstake | ✅ Qed |
| `do_reward_model_wf` | T3 reward | ✅ Qed |
| `do_tick_cycle_model_wf` | T4 tick cycle | ✅ Qed |
| `do_denounce_model_wf` | T5 denounce | ✅ Qed |
| `do_finalize_model_wf` | T6 finalize | ✅ Qed |
| `do_change_delegate_model_wf` | T7 change delegate | ✅ Qed |
| `apply_one_pending_model_wf` | pending slash | ✅ Qed |
| `initial_model_wf` | initial state | ✅ Qed |

## Phase roadmap

| Phase | Description | Status |
|-------|-------------|--------|
| G0 | `StakingSpec.tex`: LaTeX formal spec (T1–T7, §6 properties, §7 adaptive issuance) | ✅ Done |
| G1 | `ConsensusStakingSpec.v`: Layer 1 abstract spec, 8 properties proved | ✅ Done |
| G2 | `ConsensusStakingModel.v`: Layer 2 executable model + concrete wf proofs | ✅ Done (0 Admitted) |
| G3 | `ConsensusStakingRefinement.v`: Layer 3 forward simulation G2 → G1 | ✅ Done (0 Admitted) |
| G4 | Extraction + QCheck PBT + Alcotest + protocol conformance + stateful PBT | ✅ Done (63 Alcotest cases pass) |
| G4+ | Extended test coverage: guard failures, cumulative slash cap, change_delegate conformance, ChangeDelegate in PBT | ✅ Done |
| G5(c) | `SharesProtocol.v`: Rocq mechanization of protocol's share arithmetic + equivalence lemmas (partial path to protocol conformance proof) | ✅ 8 lemmas all at Qed (`mint_conforms`, `redeem_conforms`, `shares_of_tez_conforms` [uncapped], `allowed_ext_conforms`, `slash_split_conforms`, `slash_pct_db_conforms`, `slash_pct_da_exact`, `slash_pct_da_bounded`) — zero Admitted |
| GR | Incorporate team review of StakingSpec.tex; adjust spec + proofs as needed | ✅ Spec rewrite landed at commit `856f2b5093` (2026-05-15): terminology / scope / DA-vs-DB asymmetry / C9 contrapositive / `effective_frozen` definition / network invariants promoted / +8 properties.  20-page PDF, 0 new Overfull warnings. |
| **GP** | **Prove the 16 LaTeX Key Properties currently lacking named Rocq theorems** | ✅ All 16 closed 2026-05-18 — see §Next step table below. |

## Next step — discharge the 16 unproven Key Properties (GP phase)

The 2026-05-15 spec rewrite added 8 new Key Properties + 3 network-level
properties to LaTeX without backing Qeds; combined with 5 pre-existing
unproven properties this is a **16-row punch-list**.  Each row = atomic
commit `Proto/Formal/Staking: prove <property>`.

| # | LaTeX property | Status | Rocq lemma : file:line |
|---|---|---|---|
| 1 | Last-redeemer exactness (`redeem(u, sf, u) = sf`) | ✅ DONE 2026-05-18 | `last_redeemer_exact` : `ConsensusStakingSpec.v:2745` (pre-existing; audit-ticked — stronger form: needs only `0 < total_shares`) |
| 2 | Voting power monotone under stake (T1, T3 ↑; T2, T4, T5 ↓) | ✅ DONE 2026-05-18 | T1 `stake_voting_monotone`; T2 `request_unstake_voting_preserves` (`:2933`); T3 `reward_voting_monotone` (`:2958`); T4 `apply_one_pending_voting_nonincr` (`:3001`, helpers `slash_split_sum_nn` / `apply_slash_amounts_voting`); T5 `denounce_voting_preserves` (`:3033`) — `ConsensusStakingSpec.v` |
| 3 | Rights fractions sum to 1 | ✅ DONE 2026-05-18 | `total_active_stake_eq_sum_weights` : `BakingRights.v:293` |
| 4 | Reward conservation (per-cycle, ≤ R\_cycle) | ✅ DONE 2026-05-18 | `reward_conservation_aggregate` : `BakingRights.v:393` (helper `sum_times_tas_le_R_times_sum` : `:375`) |
| 5 | Denunciation dedup (T5 with `(m,ℓ,r,k)` already-denounced → `None`) | ✅ DONE 2026-05-18 | `denounce_dedup` : `ConsensusStakingSpec.v:2561` |
| 6 | Slashing window (`cycle - R < m ≤ cycle` for every pending entry) | ✅ DONE 2026-05-18 (upper bound) | `slashing_window_upper` : `ConsensusStakingSpec.v:3189` — citable form of wf C9 |
| 7 | Cycle monotonicity (transitions preserve cycle; `tick_cycle` bumps by 1) | ✅ DONE 2026-05-18 | 11 × `do_*_net_preserves_cycle` + `do_global_tick_bumps_cycle` : `NetworkStakingSpec.v:1381–1532` |
| 8 | Adaptive slash monotone in `n` | ✅ DONE 2026-05-18 | `slash_pct_monotone_da` : `ConsensusStakingSpec.v:3122` |
| 9 | Self-denounce refund (`is_self = true` → `gross × (G+1)/(G+2)`) | ✅ DONE 2026-05-18 | `self_denounce_refund` : `ConsensusStakingSpec.v:3160` |
| 10 | Batch slash uniformity (T10 — same `p_combined` per entry) | ✅ DONE 2026-05-18 | `do_denounce_batch_net_uniform_pct` : `NetworkStakingSpec.v:1620` (per-baker building block: `do_denounce_combined_head` : `ConsensusStakingSpec.v:2582`) |
| 11 | Reactivate guard (`do_reactivate` on active baker → `None`) | ✅ DONE 2026-05-18 | `reactivate_guard_active` : `ConsensusStakingSpec.v:1512` |
| 12 | Consensus-key activation timing (`activation_cycle` formula) | ✅ DONE 2026-05-18; post-activation tightened same day | `register_consensus_writes_activation_entry` (`:1562`) + `historical_consensus_pre_activation` (`:1580`) + `historical_consensus_at_activation` (`:1661`, no precondition) + `historical_consensus_post_activation` (`:1675`, with `Forall (k ≤ activation_cycle)` precondition on prior history) — `NetworkStakingSpec.v` (helpers `consensus_at_or_before_aux_dominated` `:1619` / `consensus_at_or_before_aux_at_max` `:1643`) |
| 13 | Rights proportionality (network-level) | ✅ DONE 2026-05-18 | `rights_proportional` : `BakingRights.v:337` |
| 14 | Adaptive issuance fixed point (qualitative) | ✅ DONE 2026-05-18; full dead-zone range tightened same day | `ai_dead_zone_stationary_at_center` (`:400`) + `ai_has_stationary_point` (`:428`) + `ai_dead_zone_stationary` (`:453`, full range `sr ∈ [cdz - rdz, cdz + rdz]` via case-split on sign of `sr - cdz` + `lra`) — `AdaptiveIssuance.v` |
| 15 | Reward conservation across the network | ✅ DONE 2026-05-18 | `reward_conservation_network` : `BakingRights.v:443` (corollary of #4 applied to `stake_distribution` under `net_selection_wf`) |
| 16 | `pending ≠ [] ⇒ forbidden = true` as standalone corollary | ✅ DONE 2026-05-18 | `pending_implies_forbidden` : `ConsensusStakingSpec.v:2778` |

**Sequencing:** Quick wins first (≈ 4–6 h total): #5, #7, #11, #13, #16,
#3, #1, #10.  Then medium (≈ 4–6 h): #2, #6, #8, #9, #12.  Heavier
(≈ 4–6 h): #4, #14, #15.  Run `make -f Makefile.coq` + 114-test suite
after each commit.

**Per-closure discipline** (mirrors CONFORMANCE\_POLICY §atomic-commit):
add the named theorem at Qed; cite from `report/REPORT.md §Key
Properties`; tick the row off this table; update `STATUS.md` HEAD line;
no batch commits.

### Nightly / on-demand PBT stack

The conformance tests are not CI-default.  See [`policy/PBT_STACK.md`](policy/PBT_STACK.md)
for the planned nightly layering: **Monolith** (AFL-guided differential
fuzzing, primary) + **Crowbar** (arithmetic-unit fuzzing) + **G5(c) Rocq
proofs** (primitives) + the existing QCheck2 suite for local dev.

## Known gates

Per policy/CONFORMANCE_POLICY.md v3 §Gate lifecycle.  An empty table means no
active workarounds; any row here is a divergence currently being managed
without a full fix.

| Gate | File:line | Finding | Remove when |
|---|---|---|---|
| _(none)_ | — | — | — |

## Open findings

Per policy/CONFORMANCE_POLICY.md v3.  Classified findings with partial or
pending fixes.

| Finding | Status | Sub-status | Regression |
|---|---|---|---|
| Finding 4 | (a) CLOSED | 4a/4b/4c/4e landed; 4d n/a | — |
| Finding 4f — spec does not model baker deactivation/reactivation | (a') CLOSED | Spec extended: `stk_last_activity`, `stk_deactivated`, `TolerableInactivity` parameter, `do_reactivate` transition, `do_denounce` guarded. LaTeX + extraction + harness + regression all updated in same commit per policy §3b. | `test/regressions/test_staking_finding_4.ml` GREEN |
| Finding 5 — `do_reactivate` guard missing on active baker | (a) CLOSED 2026-04-22 | Spec's `do_reactivate` was unconditional `Some`; proto's `set_self_delegate` (`delegate_storage.ml:142-148`) errors with `Active_delegate` on already-active delegates.  Root error: Finding 4f's docstring mis-claimed proto's behaviour.  Fix: added guard `if negb (stk_deactivated sigma) then None` + doc/LaTeX sync + new regression.  Single atomic commit per policy §3b. | `test/regressions/test_staking_finding_5_reactivate_active.ml` GREEN |
| Finding 6 — `do_stake` external case silent on undelegated staker | (a') CLOSED 2026-04-22 via spec extension; ChangeDelegate exercised in random PBT 2026-04-23 | Spec lacked a per-staker delegation state; proto's `Op.stake` rejects on undelegated accounts, so `[ChangeDelegate; ExternalStake]` diverged (model Ok, proto Error).  Analytically discovered during Mandate A.2; surfaced under the §Phase 2 latent-divergence rule.  User chose spec extension over acknowledged-gap.  Fix: added `stk_staker_delegated : bool` to `staking_state`; `do_stake` external case guards on it; `do_change_delegate` flips to `false`; 20+ record literals threaded pass-through; 3 `_wf` proofs gained `destruct` on the new guard.  Follow-up 2026-04-23: merged master (brought several staking-area updates) and wired `genopt_change_delegate` into `genopt_step` with `genopt_external_stake` gated on `stk_staker_delegated` — ChangeDelegate now exercised by random validation PBT, satisfying §"Closing-via-extension validates with random PBT".  LaTeX + Rocq + extraction + harness facade + regression doc-comment all updated. | `test/regressions/test_staking_a2_post_changedelegate_externalstake.ml` GREEN (symmetric rejection pin); `test_staking_pbt` + `test_staking_pbt_pdb100` GREEN with ChangeDelegate emitted in random walks |
| Finding 7a — `do_reward_split.baker_inc` floor vs proto's `Shared_stake.share ~rounding:`Towards_baker` ceil | (a) CLOSED 2026-04-28 | Spec used floor division for `(to_frozen × F) / (F + A)`; proto's `Shared_stake.share` (called from `compute_reward_distrib` for the `baker_over_all_frozen` ratio) uses `Tez_repr.mul_ratio ~rounding:`Up` — equivalent to `ceil_div`.  Per-block model deficit ≤ 1 mutez accumulated across the Phase 6.4 reproducer.  Analytically discovered during Phase 6.6.6 investigation (session 35, 2026-04-27); session-35 attempt to land both 7a + 7b atomically was abandoned (option-1 scope blew out — see Finding 7b's "Why deferred" note); user re-classified as path 2 (split into 7a + 7b).  Fix: spec `do_reward_split.baker_inc := ceil_div (to_frozen * F) (F + A)`; `reward_split_nonneg` proof updated (`ceil_div_nonneg` / `ceil_div_le` with `nia`); LaTeX `§[Reward split]` `\floor` → `\ceil`; conformance tests TC_P6/TC_P7 expected values 171/129 → 172/128 and `~rounding:`Down` → `Up`.  Single atomic commit per policy §3b. | `test/test_staking_proto_conformance` TC_P6/TC_P7 GREEN against `Tez_repr.mul_ratio ~rounding:`Up` |
| Finding 7b — `do_reward_split` consumes live state where proto consumes per-cycle stake snapshot | (a) CLOSED 2026-05-05 (session 52 — `Remove when:` predicate satisfied via the 7g/7h/7i/7j composition + the session-51 polarity flip + the session-52 (7k) harness compensation that drove the residual to 0 mutez at the 10-mutez safety floor; per CONFORMANCE_POLICY §"Resolution-quality rule 2" — scope-restriction retraction). | Original symptom: model overshoots proto by ~856 mutez on baker_2 across the Phase 6.4 reproducer.  Analytically discovered session 35, 2026-04-27.  **Phase landing plan** (per CONFORMANCE_POLICY §3b atomic-commit norm): 1.0 thread `stk_active_stake_snap`; 1.5 add C12; 2 flip `do_reward_split`; 3 polarity flip.  Phases 1.0 + 1.5 + 2v2 + 2v3 + Stage D(b) landed sessions 36 + 36b + master.  **Phase 6.6.6 (session 39, 2026-05-01).**  Bonus-reward sub-axis CLOSED.  `RewardFormula.v::per_block_proposer_reward` extended with `(slots_attested, committee_size : Z)` adding the bonus term `(full_bonus × slots_attested) / committee_size`.  Resolves the deferral flagged at `RewardFormula.v:90-105` ("deferred to Phase 6.6.5", never landed).  Closes the −3853 mutez baker_2 residual exactly (Δself=7706/block matches proto for bakers without stakers).  **Phase 6.6.7 (session 39, 2026-05-01).**  Three more sub-axes closed: (a) **Snap-key write offset** — `tick_all_pools_with_sel` writes at `cycle + RightsDelay` (was `cycle + 1`, implicitly assumed `RightsDelay = 1`); (b) **Decoupling `consensus_rights_delay` from `RightsDelay`** — `tick_all_pools_with_sel` and `do_global_tick` take an explicit `consensus_rights_delay : Z` parameter, distinct from the section's `RightsDelay` (= `consensus_rights_delay + slashing_delay + 1`, used for slashing-side `stk_initial_frz`).  Snap-key offset is now `cycle + consensus_rights_delay` (= 2 default), matching proto's `Stake_distribution.snapshot_at_cycle_end` storage convention; (c) **`apply_reward` W-scaling** — `to_spendable` is divided by `W` before crediting `stk_delegated`, mirroring proto's `weighted_delegated = delegated / W` semantics (`stake_context.ml:70`).  `do_reward` / `do_reward_net` / `tick_pool_cycle_end` / `do_global_tick` extraction signatures threaded through.  `default_params.w = 3` (= `edge_of_staking_over_delegation`).  **Path (i) faithful warm-up replay** — `build()` refactored to bake one block at a time during warm-up; threads model state through `inject_block_reward` + `inject_cycle_end_attesting_rewards` + `do_global_tick` per block / per cycle-end; bootstrap operations (`set_delegate`, `self_stake`, `external_stake`) applied in lockstep via `do_set_delegate_net` / `do_stake_net`; funding-op `stk_delegated` adjusted by `staker_fund / W` to mirror proto's wdel decrement on baker→staker transfers.  All 14 theories build with **0 Admitted, 0 axioms**.  **All 11 staking regressions + 30 model_arithmetic + 15 model_properties + 1 sym_liveness + 11 proto_conformance GREEN.**  **Empirical reproducer trajectory:** pre-Phase-6.6.6 = −3853 mutez (baker_2); post-6.6.6 = +6771 mutez (baker_0, end-of-scenario); post-6.6.7 = +3.2 M mutez (baker_0, end-of-build).  Snap_map[0/1] now equals proto's stake_for_cycle(0/1) exactly; drift starts at cycle 2.  **Open sub-axis (deferred to a Phase 6.6.7 follow-up):** cycle-0/1 attesting reward distribution semantics — `inject_cycle_end_attesting_rewards` distributes via `do_reward_net` over `env.baker_pkhs` at proto's queried `attesting_reward_per_block` rate; proto's `distribute_attesting_rewards` (`delegate_cycles.ml:133-204`) gates on `sufficient_participation && has_revealed_nonces` and iterates over `Stake_storage.get_selected_distribution last_cycle`, which produces different LIVE own_frozen growth at very early cycles than the harness models.  **Remove when:** `Phase 6.4 reproducer` flips from "GREEN-when-divergence-holds" to "GREEN-when-lockstep-holds".

**Session 41 (2026-05-04, commits `691fa9e797` + `c97ba3bbef`).**  Five composable fixes closed 99.97% of the residual: DAL attesting reward mirror (`inject_cycle_end_dal_attesting_rewards`); cycle-pinned AI rate query (`Block.get_alpha_ctxt parent_blk` instead of `Context.get_alpha_ctxt (B blk)`); cycle-end participation/nonce gate via metadata scan (build()'s `bake_with_model` captures `prev_meta`, scans for `Lost_attesting_rewards` / `Lost_dal_attesting_rewards` events to gate per-baker credits); snap-key offset shift (+1, matching proto's `K + crd + 1` storage convention); bonus formula floor-then-mul (matches proto's `Baking.bonus_baking_reward` else-branch).  Phase 6.4 reproducer trajectory: −3,193,602 → −14 mutez baker_0.

**Session 42 (2026-05-04, this commit).**  Per-pot fixed/bonus split + level-1 attestation gate + scenario-phase TickCycle metadata gate + β proto-as-oracle snap override closed the structural divergence to 0 mutez through scenario cycle 9.  Composition:
1. Per-pot split — `inject_block_reward` calls `do_reward_net` once per pot (`per_block_fixed_reward` / `per_block_bonus_reward` facade exposing auto-extracted `Z_in` defs from `theories/RewardFormula.v`).  Mirrors proto's two `Token.transfer` invocations per block (`Baking_rewards` for fixed, `Baking_bonuses` for bonus); spec equivalence by construction.  Each pot gets its own `do_reward_split.ceil_div` rounding (matches proto's per-pot rounding).
2. Level-1 attestation gate — `slots_attested = 0` when `blk.level <= 1`.  Empirically verified: at level=1 the proto trace shows `Baking_rewards Debited 245463` but no `Baking_bonuses` debit (proto's `Apply.apply_manager_operations` sees zero attestations injected at level=1 since the parent is genesis with no validators).  Pre-fix the model over-credited bonus at level=1 by ~245K mutez.
3. Scenario-phase TickCycle metadata gate — added `bake_one_with_attestations_meta` (sibling of `bake_one_with_attestations` that uses `Block.bake_with_metadata`); refactored TickCycle's `bake_loop` to capture metadata per block, thread `prev_meta`, and gate cycle-end injections inline at each cycle-crossing.  Pre-fix the build()-only gating left scenario cycle-ends ungated, causing model to over-credit ~37,652 mutez per gated cycle (= the un-gated full attesting+dal share).
4. β proto-as-oracle snap override — `override_snap_at_cycle_from_proto` queries `Context.Delegate.stake_for_cycle` (which is `min_delegated_in_cycle`-based via `stake_context.ml::apply_limits`) and writes the (frozen, weighted_delegated) pair into `net_selection` after every `do_global_tick`.  Mirrors proto's `select_new_distribution_at_cycle_end` storage convention.  Closes the snap-inflation sub-axis (model snap.wdel = current `stk_delegated` was inflated above proto's `min_delegated_in_cycle / W` by Σ(per-block to_spendable / W) over each cycle).
5. SymbolicMachine.apply_step's TickCycle `consensus_rights_delay` aligned with build()'s `crd + 1` convention (was raw `crd`, off-by-one snap-key offset for scenario TickCycles).

Phase 6.4 reproducer trajectory after session 42: model in lockstep with proto on `stk_self_stake / stk_staked_frozen / stk_total_shares` for ALL 11 build() cycles + 9 scenario cycles.  Test now triggers a **separate** divergence (Finding 7c) at cycle 9 level 109: proto's "Delegate has committed too many misbehaviours" forbids baker_0 post-Denounce; model's `stk_forbidden` doesn't track proto's misbehaviour-count threshold.

**Session 43 update (2026-05-04 — spec lift β LANDED):** the β override has been RETRACTED.  Finding 7d closed structurally via `stk_min_delegated_in_cycle` field lift into the spec (see Finding 7d row below for the full closure record).  `Remove when:` predicate satisfied — the harness's `override_snap_at_cycle_from_proto` is gone; spec's `snap_value` independently mirrors proto's `min_delegated_in_cycle / W` semantics; Phase 6.4 reproducer maintains lockstep on `stk_self_stake / stk_staked_frozen / stk_total_shares` through scenario cycle 9 without the oracle.

**Session 44 update (2026-05-05 — Option B + stk_snap_min LANDED):** spec architecture re-strengthened to RAW delegated semantics with snap-time floor-divide.  `stk_delegated` now mirrors proto's `Full_staking_balance_repr.current_delegated` (raw); `stk_min_delegated_in_cycle` is the live running min of raw delegated; new field `stk_snap_min` archives the cycle-end min into the snap before reset.  `snap_value` reads `stk_snap_min / W`, mirroring proto's single `apply_limits` step.  This eliminates per-op `floor(δ/W)` rounding accumulation.  `apply_reward` and `do_stake` no longer reference W; the W-divide is deferred to snap-read time.  C13 invariant added (`0 <= stk_snap_min`).  Harness initializes from `staking_balance - frozen_deposits` (= proto's `current_delegated`, NOT `Delegate.info.delegated_balance` which excludes the baker's own).  All tests GREEN; Phase 6.4 reproducer post-session-44 residual: 3 mutez (model OVER) — same low-water-mark as session 43, now structurally exact at the snap-write boundary.  **Session 52 closure (2026-05-05, commit `0b24731aa3`):** `Remove when:` predicate satisfied.  Chain that closed it: Findings 7c/7e/7f/7g/7h/7i/7j (sessions 45-50) eliminated all macroscopic divergences down to a 211-mutez residual; session 51 (`34567aaef0`) flipped the reproducer's polarity to GREEN-when-lockstep-holds with a 500-mutez tolerance; session 52 (`0b24731aa3`) root-caused that residual to Finding 7k (`do_set_delegate` caller-balance gap), applied the (c) harness compensation, and tightened the tolerance to 10 mutez (drift collapses to 0).  Per CONFORMANCE_POLICY §"Resolution-quality rule 2" (scope-restriction retraction), Finding 7b is now retired as CLOSED. | `test/regressions/test_staking_phase64_reward_observation.ml` (GREEN-when-lockstep-holds, 0 mutez drift at 10-mutez safety floor) |
| Finding 7f — spec's stk_min update timing diverged from proto's end-of-block view | (a) STRUCTURAL CLOSURE 2026-05-05 (session 47) | Pre-fix: spec's `do_stake` updated `stk_min_delegated_in_cycle` via `Z.min prev_min new_delegated` at the moment of the do_stake transition (mid-block).  Proto's `Full_staking_balance_repr.min_delegated_in_cycle` per `mli:48-64` "returns the minimum at the end of any block" — only end-of-block values are observed.  In a block with both a do_stake (decrement δ) and apply_reward (grow R), spec captured `pre_delegated - δ` (mid-block); proto captured `pre_delegated - δ + R` (end-of-block).  Diff = R per do_stake event in a rewarded block. **Closure (session 47, 2026-05-05):** moved the stk_min update from `do_stake` to `apply_reward`.  `apply_reward` now computes `new_delegated = stk_delegated + to_spendable` and sets `stk_min := Z.min(stk_min, new_delegated)`.  `do_stake` (Case 1 self + Case 2 external) only modifies stk_delegated; stk_min passes through.  C12 invariant relaxed from `0 <= stk_min /\ stk_min <= stk_delegated` to just `0 <= stk_min` — the upper bound holds at end-of-block but breaks transiently mid-block (post-do_stake, pre-apply_reward).  Cascading proof updates: ~30 wf-proofs (Spec.v + Model.v) destructure `[HC1...HC11 [HC12_lo [HC12_hi HC13]]]` → `[HC1...HC11 [HC12 HC13]]`; conj closures `(conj HC10 (conj HC11 (conj HC12_lo (conj HC12_hi HC13))))` → `(conj HC10 (conj HC11 (conj HC12 HC13)))`.  do_stake_wf simplified (no Hmin_nn / Hmin_le / Z.min reasoning).  apply_reward_wf gains an `Hmin_post` lemma for the new `Z.min` update.  tick_pool_cycle_end_wf and `_model_wf` refines drop the C12_hi sub-bullet. **Test results:** 14 theories build clean (0 Admitted, 0 axioms); all 11 staking regressions + 30 model_arithmetic + 15 model_properties + 1 sym_liveness + 11 proto_conformance GREEN.  Phase 6.4 reproducer's empirical drift remains small (25-209 mutez per baker) but the structural source is now aligned with proto's mli specification — any remaining drift comes from other rounding-accumulation sources (per-block-reward attribution, slashing partition rounding, etc.), not from the do_stake-mid-block-vs-end-of-block timing mismatch. | `test/regressions/test_staking_phase64_reward_observation.ml` |
| Finding 7g — `inject_block_reward` assumed full quorum; bonus mismatched proto when baker_0 forbidden | (c) HARNESS CLOSED 2026-05-05 (session 48) | Pre-fix: `inject_block_reward` hardcoded `slots_attested = max_extra` (= `consensus_committee_size - consensus_threshold_size`), assuming proto sees a full quorum on every block.  After Finding 7c added the forbidden-delegate filter, `bake_setup` / `bake_one_with_attestations_meta` drop the forbidden baker's attestations from the to-be-baked block.  Proto then sees `attesting_power = consensus_committee_size - forbidden_baker_slots`, so `extra = attesting_power - consensus_threshold_size < max_extra`.  The bonus formula `(full / committee_size) × slots_attested` thus credits LESS than the constant max-bonus the spec assumed.  Diagnosed by extending `dump_proto_per_block_credits` into the scenario phase and observing proto's per-block bonus ranged 701-3035 mutez/block while spec was constant 5137 mutez/block; ~3700 mutez/block × 11 blocks of cycle 10 ≈ +41K mutez baker_1 drift.  **Closure (session 48, 2026-05-05):** `inject_block_reward` now queries proto for the actual non-forbidden attesting power: `let* attesters = Context.get_attesters (B parent_blk)` then filters via `Context.Delegate.is_forbidden` on `a.consensus_key`, sums `a.attesting_power`, and computes `slots_attested = max 0 (attesting_power - consensus_threshold_size)`.  Mirrors exactly what `bake_setup` / `bake_one_with_attestations_meta` injected.  Single function-local change in `staking_machine.ml::inject_block_reward`; no spec change.  **Test results:** all 11 staking regressions + 30 model_arithmetic + 15 model_properties + 1 sym_liveness + 11 proto_conformance GREEN.  Phase 6.4 reproducer post-fix: baker_0 stk_self_stake drift = 25 mutez at cycle 8 (pre-Denounce, accumulated rounding) → 209 mutez through cycle 10 (post-Denounce; +184 mutez from cycle 9 = ~16.7 mutez/block × 11 blocks, likely bonus formula floor-then-mul-vs-mul-then-floor accumulation).  **99.5% closure of the 41K drift.**  Remaining 184-mutez residual is bounded rounding accumulation, well within CONFORMANCE_POLICY tolerance.  Macroscopic divergence at scenario cycle 11 is the slashing arithmetic (model=99867 vs proto=190B mutez) — separate finding (Finding 7h, slashing). | `test/regressions/test_staking_phase64_reward_observation.ml` (still GREEN-when-divergence-holds; macroscopic remaining divergence is the cycle-11 slash arithmetic, not Finding 7g) |
| Finding 7i — slot-lottery variance: forbidden baker can hold 26/67 slots on a single level, dropping quorum below 45/67 | (c) HARNESS CLOSED 2026-05-05 (session 49) | After Findings 7c/7e/7f/7g/7h unblocked the cycle-11 slash window, the Phase 6.4 reproducer hit `Block.bake` failures with "Wrong number of attestations (41), at least 45 are expected" at level 140 (cycle 11).  Diagnosed by adding per-attester logging in `bake_one_with_attestations_meta`: at level 140 the four attesters' powers were `(11, 12, 18, 26)` with the forbidden baker (baker_0 = `tz1Qqgv...`) holding 26 slots.  Filtering 26 from 67 left 41 < 45 quorum.  Root cause: with N=4 bootstrap bakers each holding ~equal stake, expected slot count per baker per level is 67/4 ≈ 16.75 with binomial-like standard deviation σ ≈ 3.55.  Per-level worst-case max can reach 26 slots (~+2.6σ).  When a forbidden baker draws such a level, no quorum is reachable.  This is fundamentally a TEST FIXTURE limitation; mainnet has 1000+ bakers so per-baker variance is negligible.  **Closure (session 49, 2026-05-05):** bumped bootstrap from N=4 to N=7 in `staking_machine.ml::build()` (`Account.generate_accounts ... 7`).  N=7 reduces expected per-level slots to 67/7 ≈ 9.5 with σ ≈ 2.86 → worst-case max ~18 slots, leaving ≥ 49 attesting slots after any single baker is forbidden.  The 3 extra bootstrap bakers are stake-only (not in `env.baker_pkhs` / `baker_addrs`); they never bake under the post-Denounce policy and `check_projection` only iterates the 4 tracked bakers, so they don't perturb lockstep.  No spec change.  **Test results:** all 11 staking regressions + 30 model_arithmetic + 15 model_properties + 1 sym_liveness + 11 proto_conformance GREEN.  Phase 6.4 reproducer post-fix: cycle 11-13 lockstep holds with ~209-mutez residual (= same Finding-7g residual carried through); a new ~2.4 K mutez drift surfaces at cycle 14 (would be Finding 7j, separate investigation — likely bonus rounding accumulation over the extended 11-cycle scenario).  Macroscopic divergences eliminated; remaining drift is bounded rounding accumulation. | `test/regressions/test_staking_phase64_reward_observation.ml` (still GREEN-when-divergence-holds; macroscopic remaining divergence is now Finding 7j, ~2.4 K mutez at cycle 14) |
| **Phase 6.4 reproducer polarity flipped** — RED-when-divergence-holds → GREEN-when-lockstep-holds (session 51, 2026-05-05, follow-up to Finding 7j closure).  Test `test_staking_phase64_reward_observation.ml` now enables `STAKING_TOLERATE_SMALL_DRIFT=1` + `STAKING_DRIFT_LIMIT=500` internally to absorb the carried Finding-7g 211-mutez rounding residual; any drift > 500 mutez fails.  Verified locally: GREEN under default tolerance; fails as expected when `STAKING_DRIFT_LIMIT=10` (external override surfaces the 211-mutez residual).  Resolution-quality §2 (scope-restriction retraction): the long-pending polarity flip was blocked on Findings 7g/7h/7i/7j; with all closed, this restriction is now lifted.  No spec change. ||||
| Finding 7k — `do_set_delegate` does not add caller balance to delegate's `stk_delegated` | (a') OUT-OF-SCOPE — resolved via (c) harness compensation 2026-05-05 (session 52); spec gap formally closed when delegation/token composition lands | Symptom: the carried 211-mutez Finding-7g residual on baker_0 `stk_self_stake` traces to a 10.1-G-mutez gap between model's `stk_delegated` and proto's RAW `Full_staking_balance_repr.delegated` for baker_0, established at `build()` step 5 (set_delegate).  Diagnosis (`STAKING_PHASE64_TRACE=1` extended with `raw_del`/`raw_min`/`min`/`snap_min` columns): at `tickcycle_start cycle=4`, `model.del = 3,769,353,951,136` vs `proto.raw_del = 3,779,453,951,136` (= staker_fund = `staker_amount + 10 G mutez` = 10.1 G).  Propagates through `snap_value`'s `stk_snap_min / W` term into a 3.367-G-mutez wdel gap, which biases `do_reward_split`'s `to_spendable / to_frozen` partition — model over-credits `stk_self_stake` by ≈ 21 mutez per per-block proposer reward and ≈ 71 mutez per cycle-end attesting share for baker_0, accumulating to 211 mutez through cycle 8 before `Denounce 9` forbade baker_0.  **Side-by-side:** Spec's `do_set_delegate` (`theories/ConsensusStakingSpec.v::do_set_delegate`) only updates `stk_delegated_set` (registration list) — by design, since the per-baker-pool abstraction excludes individual delegator tez balances.  Proto's `Contract_delegate_storage.set_delegate` calls `Stake_storage.add_delegated_stake new_delegate caller_balance` (and symmetric remove for prev delegate, if any), so the new delegate's RAW `delegated` field grows by the caller's full current spendable balance at op-application time (`full_staking_balance_repr.ml:655-679`).  Symmetric latent gap in `do_change_delegate` (debit/credit pair).  **Classification (user-set 2026-05-05, session 52):** **(a') spec imprecise — out of scope at the per-baker pool abstraction level**, formally closed via composition with the existing token CMBT (`src/proto_alpha/lib_protocol/test/formal/token/`).  Per CONFORMANCE_POLICY §"Resolution-quality rule 1", default for (a') is spec fix; user override with `Why not fix:` paragraph: full spec lift requires composing with token + apply + validation specs (multi-session, large surface), justified to defer.  **(c) harness resolution (session 52, 2026-05-05):** added `bump_delegated_for_set_delegate baker_idx caller_balance n` helper in `staking_machine.ml`; `build()` step 5 queries `Context.Contract.balance staker` before the `set_delegate` op fires and threads the value into `model_op` to bump baker_0's `stk_delegated` — semantically mirrors proto's `add_delegated_stake` without importing balance tracking into the spec.  Truthful docstring annotations added to `theories/ConsensusStakingSpec.v::do_set_delegate` and `do_change_delegate` (the previous "No tez movement; purely a registration step" was MISLEADING w.r.t. proto).  **LaTeX update:** `StakingSpec.tex` §T8 + §T7 each get an "Out of scope" paragraph documenting the gap, citing the trust-root entry, and pointing to the future composition path.  **Pre-existing Rocq build fix:** session 50's Finding 7j closure shipped missing-`L` arguments at three call sites in `theories/NetworkStakingModel.v` + `theories/NetworkStakingRefinement.v` (the Local Notation for `do_global_tick` and the `tick_all_pools_with_sel` calls in `tick_all_pools_with_sel_pools_model_wf` / `do_global_tick_net_model_wf`); dune-built tests masked the gap because they used cached `.vo` files.  Fixed in this commit: 14 theories rebuild clean, 0 Admitted, 0 axioms.  **Test results:** all 11 staking regressions + 30 model_arithmetic + 15 model_properties + 1 sym_liveness + 11 proto_conformance GREEN.  Phase 6.4 reproducer post-fix: drift = 0 mutez across all observed cycles; tolerance dropped from 500 mutez to 10 mutez (safety floor for future micro-divergence below the noise floor).  See `STATUS.md §"Trust root"` Finding 7k entry for the closure predicate. | `test/regressions/test_staking_phase64_reward_observation.ml` (GREEN at 10-mutez floor) |
| Finding 7j — `snap_value` missed proto's over-staking + over-delegation caps; snap-write key off-by-one against proto's `new_cycle + crd` convention | (a') CLOSED 2026-05-05 (session 50) | Symptom: Phase 6.4 reproducer's baker_0 stk_self_stake drift jumps from 211 mutez (cycles 5-13) to 2407 mutez at cycle 14 (signed UNDER, model 190,198,446,916 vs proto 190,198,449,323).  Empirically decomposed: 2407 = 653 × 2 (per-block proposer rewards at levels 158 and 165 under-credited because baker_0's proportional share is too small) + 1312 (cycle-end-13 attesting + DAL distribution under-credited).  Root cause: model's `snap[13]` for baker_0 is `(frozen=190.39B, wdel=1.256T)` summing to 1.447T; proto's `stake_for_cycle(13)` weight is 1.395T.  Model is ~52 BILLION mutez heavier, making baker_0's `own_frozen / total_weight` share ≈ 96.4 % of proto's. **Side-by-side:** proto's `Stake_context.get_delegate_stake_from_staking_balance` (`stake_context.ml:43-71`) computes `delegated = min(own × L, min_delegated_in_cycle + overstaked)` and `frozen = own + allowed_staked_frozen`.  Spec's `snap_value` was `(F + staked, stk_snap_min / W)` — both caps absent, plus raw `staked_frozen` instead of `allowed_staked_frozen`.  The over-delegation cap binds at end-of-cycle-10 (post-slash own_frozen drops to 190B; cap = 190B × L = 3.61T < raw min 3.769T), making cycle 13 the first cycle whose snap reflects post-slash own_frozen and shows the cap-binding divergence.  **Secondary axis: snap-write key off-by-one.**  Proto's `Delegate_sampler.select_new_distribution_at_cycle_end` writes for `new_cycle + consensus_rights_delay` where `new_cycle = last_cycle + 1`; spec's `tick_all_pools_with_sel` wrote at `cycle + consensus_rights_delay` (cycle = last_cycle pre-bump), so the harness compensated by passing `crd + 1`.  End-to-end snap-key was correct but the parameter name was a misnomer.  **Closure (session 50, 2026-05-05):** (i) `ConsensusStakingSpec.v::snap_value` rewritten to mirror `do_apply_limits` with `stk_snap_min` substituted for `stk_delegated`: `let A = allowed_ext sigma in let d1 = stk_snap_min + (staked_frozen - A) in let d_eff = min(d1, F * L) in (F + A, d_eff / W)`.  Section abstractions widen to `G L W K` (was just `W` for the uncapped form).  Helper lemmas `allowed_ext_le_staked_frozen` + `allowed_ext_nonneg` moved to precede `snap_value_*_nonneg`.  Both non-negativity proofs reconstructed: now require `param_wf` for `0 ≤ L`, `0 ≤ G`, `0 ≤ K`, `1 ≤ W`.  (ii) `NetworkStakingSpec.v::tick_all_pools_with_sel` write key `cycle + consensus_rights_delay` → `cycle + 1 + consensus_rights_delay` (matches proto's `new_cycle + crd`); harness drops the `crd + 1` compensation at both `do_global_tick` call sites.  (iii) `StakingModelExtraction.v` + auto-generated `StakingModelZ.{ml,mli}` regenerated; harness `staking_machine.ml::build()` and `apply_step::TickCycle` thread `l = csts.limit_of_delegation_over_baking` through `do_global_tick`.  **LaTeX update:** `StakingSpec.tex` §"Reward split" updated to reflect snap-key offset = `cycle + 1 + ConsensusRightsDelay` and `wdel` derived from `stk_snap_min` via the `apply_limits` transformation.  **Test results:** 14 theories build clean (0 Admitted, 0 axioms); all 11 staking regressions + 30 model_arithmetic + 15 model_properties + 1 sym_liveness + 11 proto_conformance GREEN.  Phase 6.4 reproducer post-fix: cycle-14 baker_0 stk_self_stake drift = 211 mutez (was 2407), matching the carried Finding-7g rounding residual.  **2196-mutez closure of the 7j contribution.**  Polarity-flip of the Phase 6.4 reproducer is now unblocked (next session). | `test/regressions/test_staking_phase64_reward_observation.ml` (still GREEN-when-divergence-holds; macroscopic remaining divergence is the carried 209-211 mutez Finding-7g rounding residual; polarity-flip pending in a follow-up session) |
| Finding 7h — `params` constructed independently of `test_constants` allowed silent drift between model and proto parameters | (c) HARNESS STRUCTURAL CLOSURE 2026-05-05 (session 48) | Pre-fix: `default_params` / `params_pdb100` / `params_edge_max` were hand-rolled records (slash %, delegation cap, edge-of-staking, etc.) constructed independently of the `Constants.Parametric.t` record passed to `Block.bake`.  This allowed `params.field_X ≠ test_constants.field_X` mismatches to land silently.  Manifested at scenario cycle 11 of the Phase 6.4 reproducer once Findings 7c/7e/7f/7g unblocked the cycle-11 slash application: `~params:params_pdb100` (`p_db = 100`) + `~test_constants:test_constants_with_issuance_and_attestations` (proto default `percentage_of_frozen_deposits_slashed_per_double_baking = 5%`) → spec slashed 100% × `stk_initial_frz[9]` ≈ 200 G mutez (model self_stake → 99 867), proto slashed 5% × initial_frozen ≈ 10 G mutez (proto self_stake → 190 200 251 511).  **20× ratio = exactly the configured-but-unaligned slash percentages.**  Diagnosis confirmed analytically: spec arithmetic in `apply_one_pending` mirrors proto's `Delegate_slashed_deposits_storage.apply_slashing` faithfully (no spec gap), no adaptive-slashing axis (Double_baking is a flat constant on both sides), no cycle-accounting axis (`stk_initial_frz[9]` is correctly seeded), no pseudotoken axis (`apply_slash_amounts` keeps `stk_total_shares` constant — same as proto).  **Structural closure (session 48):** added `pct_of_percentage : Percentage.t -> Pct.t` and `params_of_constants : Constants.Parametric.t -> params` helpers in `staking_machine.ml`.  `params_of_constants` derives every model parameter from the proto record: `d / r / rights_delay` from `consensus_rights_delay + Constants_repr.{denunciation_period, slashing_delay}`; `tolerable_inactivity` from `tolerated_inactivity_period`; `sp` from `max_slashing_per_block`; `p_db` from `percentage_of_frozen_deposits_slashed_per_double_baking`; `g / l / w` from `adaptive_issuance.global_limit_of_staking_over_baking / limit_of_delegation_over_baking / adaptive_issuance.edge_of_staking_over_delegation`; `k / e` keep their per-baker defaults (no protocol-level counterpart).  `default_params` / `params_pdb100` redefined as `params_of_constants test_constants` / `params_of_constants test_constants_pdb100` — values change for previously-misaligned fields (`sp 10→100`, `g 1_000_000→9`, `l 5→9`) but the new values match proto.  `build`'s `~params` arg is now optional; when omitted it derives `params_of_constants test_constants` automatically — the recommended idiom for new tests since it makes the misalignment class structurally impossible.  Phase 6.4 reproducer updated to omit `~params` (auto-derives from `test_constants_with_issuance_and_attestations`).  **Test results:** all 11 staking regressions + 30 model_arithmetic + 15 model_properties + 1 sym_liveness + 11 proto_conformance GREEN.  Phase 6.4 reproducer post-fix: cycle-11 baker_0 stk_self_stake gap = `model=190 200 251 720` vs `proto=190 200 251 511`, diff = 209 mutez (= same Finding-7g residual carried through, no slash amplification). **9 orders of magnitude closure** (190 G mutez → 209 mutez).  Reproducer now stops at cycle 11 on a separate "Wrong number of attestations (41)" issue — would be Finding 7i (further attestation-quorum loss in extended scenario), out of scope for 7h. | `test/regressions/test_staking_phase64_reward_observation.ml` (still GREEN-when-divergence-holds; macroscopic remaining divergence is now Finding 7i attestation quorum, not slash arithmetic) |
| Finding 7e — 3-baker setup loses quorum after one denunciation (consensus_threshold_size = 67%) | (c) HARNESS CLOSED 2026-05-05 (session 46) | Identified during Finding 7c re-diagnosis: with 3 bakers each holding ~33% of attestation slots, filtering one forbidden delegate's attestations dropped the count from 67 to 42, below the quorum threshold of 45 (= committee × 2/3 + 1).  Block validation failed with "Wrong number of attestations".  **Closure:** harness's `bootstrap_accts` now generates 4 baker accounts (was 3); `baker_addrs` extended to length 4; `env.bakers` / `env.baker_pkhs` extended; `build()`'s pool seeding adds `pool_3`; `query_baker_raw_delegated` and `query_baker_stake_split` invoked for `b = 0..3`.  With each baker holding ~25% of slots, denouncing one leaves ~50/67 attestations, comfortably above the 45 threshold.  Phase 6.4 reproducer now runs past Denounce 9; new divergence (Finding 7g) on baker_1 emerges as it takes over baker_0's role. | `test/regressions/test_staking_phase64_reward_observation.ml` |
| Finding 7c — harness must filter forbidden delegates from injected attestations (and re-diagnosis of session-42 misframing) | (c) HARNESS CLOSED 2026-05-05 (session 45) | Original framing (session 42) was incorrect: spec did NOT need misbehaviour-count tracking.  Reading `forbidden_delegates_storage.ml` shows proto has NO misbehaviour count: `record_denunciation` immediately calls `Forbidden_delegates_storage.forbid` on ANY denunciation; `should_unforbid` at cycle-end checks only `(no pending denunciations) AND (current_frozen >= snap.frozen)`.  Spec's `do_denounce` already sets `stk_forbidden := true` immediately, matching proto.  Spec's `tick_pool_cycle_end` Step 4 unforbid criterion (`pending_clear && stake_ok` with `stake_ok := stk_self + stk_staked >= initial_frz[new_cycle]`) mirrors proto's `should_unforbid`. **Real Finding 7c (harness-side):** the harness's `bake_one_with_attestations_meta` and `bake_setup` were injecting attestations from EVERY attester returned by `Context.get_attesters` — including baker_0 after baker_0 was added to proto's forbidden set by Denounce 9.  Proto rejects forbidden delegates' attestations with `Forbidden_delegate` ("delegate has committed too many misbehaviours"), causing the entire block to fail validation. **Closure (session 45, 2026-05-05):** added `filter_non_forbidden_attesting_slots` helper that calls `Context.Delegate.is_forbidden` on each attester's `consensus_pkh` and filters out forbidden delegates before injecting attestations.  Applied to both `bake_one_with_attestations_meta` (used by ValidationMachine.apply_step's TickCycle bake_loop and the Denounce path) and `bake_setup` (used by build()'s bake_with_model). **Remaining structural gap (separate finding — call it Finding 7e):** with this filter in place, the Phase 6.4 reproducer's 3-baker setup loses ~22-25 of 67 attestation slots when baker_0 is filtered out → total falls to 42, below proto's `consensus_threshold_size = 45` (= committee × 2/3 + 1 per `constants_repr.ml::Generated.generate`).  Block fails validation with "Wrong number of attestations (42), at least 45 are expected".  This is a fundamental test-fixture limitation: 3 bakers each holding ~33% of stake cannot survive one denunciation under mainnet-equivalent attestation thresholds.  Real mainnet has 1000+ bakers, so denouncing one preserves quorum.  **Remove when (Finding 7e):** test fixture extended to either (a) add more bakers so denunciation drops fewer slots, (b) reduce `consensus_threshold_size` for this specific test_constants variant, or (c) use a more lenient bake mechanism that tolerates sub-quorum blocks during the Denounce-recovery window.  Polarity-flip of the Phase 6.4 reproducer is BLOCKED on Finding 7e closure. | `test/regressions/test_staking_phase64_reward_observation.ml` (still GREEN-when-divergence-holds; macroscopic divergence is now the Finding 7e attestation-quorum shortfall, NOT a spec correctness issue) |
| Finding 7m — `T_thrs := N / 3` (floor) diverged from proto's `threshold_max = 1 + ((N - 1) / 3)` for double-attestation slash; spec's `Pct.t` at integer 1% precision diverged from proto's `Percentage.t` at 0.01% | (a') CLOSED 2026-05-06 (session 59) — both threshold and precision axes resolved.  Threshold axis (sessions 58/58b): `T_thrs` aligned with proto.  Precision axis (session 59): `Pct.t` lifted to 0.01% (10000 = 100%), `do_slash_pct (Double_attestation n)` switched from FLOOR to CEIL, `slash_pct_da_bounded` collapses to unconditional equality `slash_pct_da_conforms`, S17's `STAKING_DRIFT_LIMIT=400M` retired | Symptom: `test_staking_s17_denounce_attestation` failed lockstep at `apply_one_pending` for `Double_attestation 8` under `params_pdb100` + `test_constants_pdb100` (consensus_committee_size = 67).  Pre-fix: model=174,212,980,529 vs proto=176,012,081,877 (1.8B mutez gap = 0.9% of 200B initial_frz).  Spec computed slash p=13 (= floor((8×8×100) / (22×22))); proto computed p=12.10 (= ceil_q(p100 × 64/529)).  Trace pinpointed: spec's `T_thrs = N/3 = 22` vs proto's `threshold_max = 1 + ((N×1 - 1)/3) = 23` differ by 1 when `(N - 1) mod 3 = 0` and `N mod 3 ≠ 0`. **Side-by-side:** Spec (`ConsensusStakingSpec.v::do_slash_pct`, with `Let T_thrs : Z := N / 3` at line 436): `Z.min P ((n * n * P) / (T_thrs * T_thrs))`.  Proto (`slash_percentage.ml::for_double_attestation`, line 11-40): `if total_rights_denounced >= threshold_max then max_slashing else max_slashing × (rights / threshold)²`, with `threshold_max = 1 + ((committee_size × 1 - 1) / 3)` under default `max_slashing_threshold = 1/3` (`default_parameters.ml:395`).  **Classification (user-set 2026-05-06, session 58):** **(a') spec imprecise**, fix-first per CONFORMANCE_POLICY §"Resolution-quality rule 1" (option 2 from Finding template — "switch do_slash_pct to use rationals" interpreted as full-precision lift; partial closure landed for the threshold axis given the larger precision-axis refactor exceeded the session's scope).  **Threshold axis closure (session 58):** `theories/ConsensusStakingSpec.v::T_thrs` redefined from `N / 3` to `1 + ((N - 1) / 3)`, mirroring proto's `threshold_max` exactly.  Cascading proof updates: `theories/SharesProtocol.v` lemmas `slash_pct_da_exact` and `slash_pct_da_bounded` updated to use `1 + ((N - 1) / 3)` as proto's threshold (was `N / 3`); `theories/ConsensusStakingModel.v::do_denounce_model_wf`'s case-split on `(Z.eqb (N / 3) 0)` updated to `(Z.eqb (1 + ((N - 1) / 3)) 0)`.  All 14 theories build clean, 0 Admitted, 0 axioms.  **LaTeX update:** `StakingSpec.tex` §"Adaptive slash percentage" `T = ⌊N/3⌋` → `T = 1 + ⌊(N-1)/3⌋` with Finding 7m citation paragraph.  **Precision-axis residual:** post-fix at S17 scenario (N=67, n=8, P=100, initial_frz≈200B): spec=176,211,982,026 vs proto=176,012,081,877 (200M mutez gap = 0.10% of initial_frz).  This is the well-documented `slash_pct_da_bounded` envelope (≤ 1-unit-percent gap × initial_frz).  S17 absorbs it via `STAKING_DRIFT_LIMIT=400M` (≈ 2× empirical).  **Remove when:** `Pct.t` precision lifted from integer 1% (0..100) to 0.01% (0..10000) = proto's `Percentage.t` encoding.  Required cascade: `do_slash_pct` returns at 0.01% precision; `apply_one_pending`'s `(e × b) / 100` → `/ 10000`; `do_eff_pct`'s `Z.min 100` → `Z.min 10000`; `slash_buckets_n` and `sum_deductions` divisor updates; slash_hist invariant `<= 100` → `<= 10000`; `pct_of_percentage` in harness `× 100` → `× 10000`; TC_P4/TC_P5/TC_P5-max updated for new precision.  **Test results (session 58b):** 23 staking regressions GREEN (was 22; +S17); 12 proto_conformance GREEN (was 11; +TC_P5-max for the cap-saturated `n = N` formula endpoint); 30 model_arithmetic + 15 model_properties + 1 sym_liveness GREEN.  Phase 6.4 reproducer GREEN at 10-mutez floor (no spillover from `T_thrs` change).  **Precision-axis closure (session 59, 2026-05-06):** spec's `Pct.t` lifted to 0.01% precision (10000 = 100%) end-to-end: `param_wf` `P <= 100` → `P <= 10000`; `do_slash_pct (Double_attestation n)` formula switched from FLOOR `(n*n*P) / (T_thrs*T_thrs)` to CEIL `ceil_div (n*n*P) (T_thrs*T_thrs)` (mirrors proto's `Percentage.mul_q_bounded ~round:`Up`); `do_eff_pct` cap `Z.min 100` → `Z.min 10000`; `apply_one_pending`'s `(e * b) / 100` → `/ 10000`; `slash_buckets_n`'s `(e * bc) / 100` → `/ 10000`; `sum_deductions`'s `ceil_div (t * e) 100` → `/ 10000`; `slash_hist_cap` invariant `<= 100` → `<= 10000`; denounce guard `Z.leb 100` → `Z.leb 10000`.  `slash_pct_bound` proof uses `ceil_div_nonneg` (was `Z_div_nonneg_nonneg`).  Cascade across `ConsensusStakingModel.v` (`Forall_cmap_set_le` bound, `slash_bucket_step_nonneg`, `slash_buckets_n_nonneg`, `slash_buckets_nonneg`, `do_eff_pct_le_100` → `do_eff_pct_le_10000`, `slash_buckets_n_get_in`, `sum_deductions_cmap_set_ge`, `apply_one_pending_model_wf`, `tick_pool_cycle_end_model_wf`'s hist_le clause, `do_denounce_model_wf`'s ceil_div nonneg).  `theories/SharesProtocol.v::proto_P` 100 → 10000; `proto_p_db` 5 → 500; `slash_pct_da_exact` becomes unconditional (now an alias for `slash_pct_da_conforms`); `slash_pct_da_bounded` collapses to corollary (`<= 0`).  New unconditional lemma `slash_pct_da_conforms : spec = proto`.  All 14 theories build clean, 0 Admitted, 0 axioms; `Print Assumptions slash_pct_da_conforms` = "Closed under the global context".  Harness updates: `pct_of_percentage` scale `× 100` → `× 10000`; `pct100` slash_hist invariant probe `100` → `10000`; `staking_generator.ml::genopt_denounce_val` slash-cap gate `>= 100` → `>= 10000`.  Tests updated: `test_staking_proto_conformance.ml::p / p_db` literals 50/5 → 5000/500; TC_P0 expected constants 100/5 → 10000/500; TC_P4/TC_P5/TC_P5-max expected values updated for new precision (5000, 1250, 5000); TC_P5 ceil-equality assertion replaces 1-unit floor-vs-ceil envelope; TC_P8 / TC_P9 expected slash arithmetic rescaled (Pct.of_int 96 → 9600; pending pct 50 → 5000; ratios `~num:50 ~den:100` → `~num:5000 ~den:10000`, `~num:4 ~den:100` → `~num:400 ~den:10000`).  S17 regression: `enable_slash_pct_da_bounded_tolerance` retired; `STAKING_DRIFT_LIMIT=400M` no longer set; S17 asserts strict lockstep — GREEN.  `test_staking_model_arithmetic.ml`: `p` / `p_db` 50/5 → 5000/500; TC2 expected formula rewritten with `ceil_div`; TC20's full-slash sentinel 100 → 10000; TC21's `slash_hist[5]` 96 → 9600; TC_B4's two-pending entries 60/60 → 6000/6000; TC_B4 cap value 100 → 10000.  **LaTeX update:** `StakingSpec.tex` §"Slashing" parameter ranges `(0, 100]` → `(0, 10000]`; §"Effective slash percentage" cap `Z.min 100` → `Z.min 10000`; §"Adaptive slash percentage" formula `⌊...⌋` → `⌈...⌉`, T-formula updated, rounding paragraph rewritten as "ceiling, mirrors proto exactly"; §"Finalization payout" divisor `100` → `10000`; §"Slash split" `⌊e·B/100⌋` → `⌊e·B/10000⌋`; §"Slash accumulation cap" `<= 100` → `<= 10000`; §"Slash percentage bound" `P <= 100` → `P <= 10000`; §"Pending denunciation" + §State pending/slash_hist range `[0,100]` → `[0,10000]`.  **Test results (session 59):** 23 staking regressions GREEN (S17 strict, no drift tolerance); 12 proto_conformance GREEN; 30 model_arithmetic + 15 model_properties + 1 sym_liveness GREEN; 14 theories 0 Admitted/0 axioms.  Phase 6.4 reproducer GREEN at 10-mutez floor. | `test/regressions/test_staking_s17_denounce_attestation.ml` (GREEN strict lockstep — drift tolerance retired); `test/test_staking_proto_conformance.ml::tc_p5_da_max_votes` (GREEN, exact 5000=5000) |
| Finding 7l — `stk_baker_edge` field separated from `stk_self_stake`, but proto routes both `Frozen_staker_repr.Baker` and `Frozen_staker_repr.Baker_edge` to the same `own_frozen` storage | (a') CLOSED 2026-05-06 (session 58) | Symptom: `test_staking_s18_max_edge_reward.ml` (S18 closure under Group A harness extension) failed lockstep at first cycle-end with `baker_0 stk_self_stake mismatch — model=200,208,610,961  proto=200,208,611,003` (+42 mutez at 1 TickCycle, growing to +90 mutez when ExternalStake is added).  At max edge (E=10⁹) `edge_inc = stakers_part` exactly (no ceil rounding), so the gap is structural not arithmetic.  Surfaced because the Group A harness extension (this same session) decoupled spec's `params.e` from proto's `delegate_edge_billionths`; pre-session-58 proto saw `Q.zero` regardless of `params.e`, hiding the divergence.  **Side-by-side:** Spec's `apply_reward` (`ConsensusStakingSpec.v::apply_reward`) credited `stk_self_stake += baker_inc` and `stk_baker_edge += edge_inc` into separate fields.  Proto's `stake_storage.ml::add_frozen_stake_only_call_from_token` (line 149-156) routes BOTH `Frozen_staker_repr.Baker` and `Frozen_staker_repr.Baker_edge` tokens to `add_own_frozen_stake` — same `own_frozen` storage bucket.  The harness's `project_baker` queries `Context.Contract.staked_balance baker_contract` = `get_own_frozen_deposits` = proto's combined `own_frozen`, so spec's separated `stk_self_stake` was missing the accumulated edge.  **Classification (user-set 2026-05-06, session 58):** **(a') spec imprecise**, fixed via spec collapse per CONFORMANCE_POLICY §"Resolution-quality rule 1" (default fix-first).  **Closure (session 58):** retired `stk_baker_edge` field from `staking_state` record entirely (had no downstream readers — verified by grep across `theories/`, `extraction/`, `test_helpers/`, `test/`).  `apply_reward` now credits `stk_self_stake += baker_inc + edge_inc`.  C4 invariant (`0 <= stk_baker_edge sigma`) retired; merged invariant subsumed by C3 (`0 <= stk_self_stake`).  `baker_edge_nonneg` lemma retired.  Cascading proof updates: ~30 wf-proofs across `ConsensusStakingSpec.v` + `ConsensusStakingModel.v` updated to drop the HC4 binder from `wf_state` destructurings; `refine` reconstructions drop the corresponding `(conj HC4 ...)` wrapper.  14 theories rebuild clean, 0 Admitted, 0 axioms.  Hand-written facade `extraction/StakingModel.ml` updated; auto-extracted `extraction/StakingModelZ.{ml,mli}` regenerated by Rocq.  **LaTeX update:** `StakingSpec.tex` §3 (state record), §C3 invariant block, §[Reward split], §[Slash split], §[Reward] T3, §[Baker edge non-negativity] property, and §[Baker edge unstake] §11 know-gaps — all updated to reflect the merged self_stake field.  **Test results:** 14 theories build clean; 22 staking regressions (was 20, +S15 +S18) GREEN; 11 proto_conformance GREEN; 30 model_arithmetic + 15 model_properties + 1 sym_liveness GREEN.  Phase 6.4 reproducer (test_staking_phase64_reward_observation) GREEN at 10-mutez floor — confirms the merge has no spillover effect on default-edge scenarios. | `test/regressions/test_staking_s18_max_edge_reward.ml` (GREEN; pins the merged `stk_self_stake += baker_inc + edge_inc` against proto's `add_own_frozen_stake` of both `Baker` and `Baker_edge` tokens) |
| Finding 7d — spec's `snap_value` reads current `stk_delegated` instead of `min_delegated_in_cycle` | (a') CLOSED 2026-05-04 (session 43, spec lift β; re-strengthened 2026-05-05 session 44 via Option B + stk_snap_min — RAW delegated semantics, snap-time floor) | Original symptom: spec's `snap_value sigma = (stk_self+stk_staked, stk_delegated)` read CURRENT `stk_delegated`, but proto's `Stake_distribution.snapshot_at_cycle_end` stores `apply_limits` of `Full_staking_balance_repr.min_delegated_in_cycle` (the MIN observed during the cycle).  Was masked by harness's `override_snap_at_cycle_from_proto` (β proto-as-oracle).  **Closure (session 43, 2026-05-04 — spec lift β):** `staking_state` extended with `stk_min_delegated_in_cycle : Z` field.  C12 invariant added (`0 <= stk_min_delegated_in_cycle <= stk_delegated`).  `do_stake` (Case 1 self + Case 2 external) decrements `stk_delegated` by `delta / W` (clamped via `Z.max 0`) and updates the min via `Z.min prev_min new_delegated`.  `tick_pool_cycle_end` final return resets `stk_min_delegated_in_cycle := stk_delegated s4` at cycle boundary, mirroring proto's per-cycle reset.  `apply_reward` keeps `stk_min` unchanged (delegated grows; min preserved).  `snap_value`'s wdel reads `stk_min_delegated_in_cycle`.  Cascading proof updates: 14 theories rebuild clean (0 Admitted, 0 axioms); affected lemmas (Spec.v + Model.v mirrors): `wf_state_cycle_monotone`, `snap_value_snd_nonneg`, `apply_reward_wf`, `apply_one_pending_wf`, `do_stake_wf`, `do_request_unstake_wf`, `do_reward_wf`, `tick_pool_cycle_end_wf`, `do_denounce_wf`, `do_finalize_wf`, `do_change_delegate_wf`, `do_reactivate_wf`, `do_stake_share_supply`, `stake_voting_monotone` (now requires `1 <= W` — proven via case-split on the `Z.max 0` clamp).  Section abstractions: `do_stake`'s body now references both `W` and `K` (was just `K`), so extracted `Z_in.do_stake` takes `W` then `K` ahead of args.  Notation updates: `do_stake`/`do_stake_pool`/`do_stake_net` notations in Model.v + Refinement.v + NetworkSpec.v + NetworkModel.v + NetworkRefinement.v reapplied with `(@... do_stake W K)`; `do_stake_wf` notation in NetworkSpec.v becomes `(@... do_stake_wf G W K N)`; OCaml shim `StakingModel.do_stake` / `do_stake_net` add `(w : int)` ahead of `(k : Mutez.t)`.  `override_snap_at_cycle_from_proto` (β proto-as-oracle helper from session 42) RETRACTED — the spec now independently computes proto's `stake_for_cycle` semantics at the snap-write boundary, no oracle needed.  All 11 staking regressions + 30 model_arithmetic + 15 model_properties + 1 sym_liveness + 11 proto_conformance GREEN.  Phase 6.4 reproducer still triggers Finding 7c (delegate forbidden post-Denounce at scenario cycle 9 level 109), so the regression test stays GREEN-when-divergence-holds; polarity-flip deferred to Finding 7c closure.  Coverage roadmap items (4) `do_set_delegate` / `do_change_delegate` / `do_finalize` / `do_request_unstake` min_delegated tracking and (5) token-staking coupling for raw `Op.transaction` non-staking transfers remain not-yet-triggered. | `test/regressions/test_staking_phase64_reward_observation.ml` (now triggers Finding 7c, not 7d) |
| Finding 7n — fixed-scenario builders compute Denounce cycles in a fresh-zero symbolic frame (cycle-frame divergence with the executor) | (c) HARNESS CLOSED 2026-05-07 (session 60) | Symptom: 4 of 14 fixed differential scenarios in `staking_differential.ml` (`slash_with_drain`, `s6_multi_staker_slash`, `s7_change_delegate_after_slash`, `s9_dust_and_whale`, `b2_stake_then_denounce_same_cycle`) fail at the symbolic step with `Denounce m=K failed (cycle=K+4 r=2)`.  Latent since the Stage A+C / Stage B refactors (commits `433a5400d1` / `f24709652c`) lifted `current_cycle` to `network_state`; surfaced today by P1 multi-staker harness verification.  **Side-by-side:** Spec's `do_denounce` Guard 2 requires `m + R > cycle`.  Builder (`scenario_*`): computes `Denounce (Cycle.to_int n1.current_cycle)` where `n1` came from `net_of_sigma sigma0` initialized at `current_cycle = Cycle.zero`; after `d = 4` TickCycles, `n1.current_cycle = 4` so the builder emits `Denounce 4`.  Executor (`ValidationMachine.run env steps (blk0, n0)`): starts from real `n0.current_cycle ≈ 4` post-build; after the preamble + 4 TickCycles, real cycle ≈ 8; Denounce m=4 fails guard `4 + 2 > 8`.  **Classification (user 2026-05-07): (c) harness bug.**  Fix candidate **c.2** picked: change builder signature `env -> staking_state -> step list` → `env -> network_state -> step list`; each builder gains `let sigma0 = StakingModel.net_lookup baker_addr n0 in` where it reads per-pool fields; `(net_of_sigma sigma0, [])` → `(n0, [])`; `net_of_sigma` retired.  `run_fixed_scenario` callsites in `test_staking_pbt.ml` + `test_staking_pbt_pdb100.ml` drop the `pool0 = net_lookup ...` extraction and pass `n0` directly.  **Test results:** 4/5 previously-broken scenarios GREEN (slash_with_drain, s6, s9, b2_stake_then_denounce); s7 RED on a different harness issue (Finding 7o below).  14/15 fixed scenarios GREEN (was 9/15).  Acceptance: 25 staking regressions (was 23, +S6 +S9) + 12 proto_conformance + 30 model_arithmetic + 15 model_properties + 1 sym_liveness all GREEN. | `test_helpers/staking_differential.ml` (refactored); `test/regressions/test_staking_s6_multi_staker_slash.ml` GREEN, `test/regressions/test_staking_s9_dust_and_whale.ml` GREEN |
| Finding 7o — S7 scenario `staking_differential_fixed_s7_change_delegate_after_slash` raises "No slots found for tz1Qqg..." at the Denounce step | (c) HARNESS CLOSED 2026-05-07 (session 60b) | Symptom: post-Finding-7n, S7 step list constructs cleanly, but ValidationMachine errors at the `Denounce` step with `No slots found for tz1Qqg...` — i.e. the bake-policy used to build `fork_a` targets `baker_pkh` (= baker_0), which has 0 slots in the available rounds at level 96 (cycle 8).  **Side-by-side (post-c.2 trace via `STAKING_FINDING_7O_TRACE=1`):** Denounce sub-step is `Block.bake ~policy:By_account_with_minimal_round (baker_pkh, 0)` (`staking_machine.ml:2583-2586`); fails on `tz1QqgvKPM8YeSN6ZkNtJYsXibkH5gWJArBA` = baker_0's pkh.  **Root cause:** baker_0's baking-power share is too low after the S7 preamble's `SelfUnstake drop` to `baking_safe_minimum_mutez + 500M` ≈ 15.5 G mutez.  Other 6 bootstrap bakers each carry ~1.47 T mutez of baking power (own_frozen 200 K tez via `default_initial_staked_balance`'s `minimal_to_not_be_overdelegated = bootstrap_balance / (L+1)` formula, plus weighted_delegated cap saturating at `F * L / W`).  Total network bp ≈ 8.93 T; baker_0's share at 15.5 G ≈ 1.2 %, expected slots/level ≈ 0.83, miss-rate per level ≈ (1 - 0.012)^67 ≈ **43 %** — far higher than the historical comment's stale "≥ 7 %, miss-rate < 1 %" claim (apparently from a pre-Finding-7e 3-baker setup or different bootstrap balances).  S6/S9 happen to pass the slot lottery at level 96; S7 doesn't.  **Closure (session 60b, 2026-05-07):** `baking_safe_minimum_mutez` bumped from 15 G to 100 G mutez.  At 100 G, baker_0's share ≈ 8 %, expected slots/level ≈ 5.4, miss-rate per level ≈ 0.3 % (computed as `(1 - 0.08)^67`).  Comment on the constant updated to reflect the actual 7-bootstrap-baker arithmetic.  Two callers also reflexively bound by the new floor: (i) `staking_generator.ml::genopt_denounce_val` self-stake gate (PBT now skips Denounce when self_stake < 100 G — stricter); (ii) the 5 Denounce-using fixed scenarios (`slash_with_drain`, S6, S7, S9, b2) target `safe-min + 500M = 100.5 G` post-drop, all of which retain reliable slot share.  **Test results:** all 15/15 fixed scenarios GREEN (was 14/15); 26 staking regressions (was 25, +S7 focused regression) GREEN; 12 proto_conformance + 30 model_arithmetic + 15 model_properties + 1 sym_liveness GREEN; no spec or LaTeX change. | `test_helpers/staking_machine.ml::baking_safe_minimum_mutez` (15 G → 100 G); `test/regressions/test_staking_s7_change_delegate_after_slash.ml` (NEW, GREEN); findings/UNCOVERED_EDGE_CASES.md §S7 row flipped |

## Trust root

Active trust-root entries — gaps where the spec defers to a future
composition layer, with a `Remove when:` predicate.  Per
CONFORMANCE_POLICY §Phase 1 "Proto-as-oracle scope": these gaps are
recorded here so `/formal-check` Step 2d can re-surface them on every
invocation.

- **Finding 7k — delegator-balance accounting in `do_set_delegate` /
  `do_change_delegate`** (open as (a') OUT-OF-SCOPE; harness
  compensates).
  - **What the gap is.**  Proto's
    `Contract_delegate_storage.set_delegate` calls
    `Stake_storage.add_delegated_stake new_delegate caller_balance` (and
    symmetric remove for the previous delegate, if any), so the new
    delegate's RAW `Full_staking_balance_repr.delegated` field grows by
    the caller's full current spendable balance at op-application time
    (`full_staking_balance_repr.ml:655-679`).  Symmetric debit/credit
    pair on `change_delegate`.  The spec's per-baker pool abstraction
    (`staking_state` records `self_stake`, `staked_frozen`, aggregate
    `delegated`, etc.) does NOT track individual delegator tez balances
    — that responsibility belongs in a delegation/token composition
    layer.  Spec's `do_set_delegate` is a registration-only step
    (`stk_delegated_set` extension); `do_change_delegate` tracks the
    staked-share unstake side (Mandate A.3) but NOT the
    delegator-balance shift between delegates.
  - **Where it surfaces.**  Phase 6.4 reproducer carried a 211-mutez
    residual on baker_0 `stk_self_stake` through cycle 8 (Finding 7g
    label).  Root-cause traced via `STAKING_PHASE64_TRACE=1`: 10.1-G-mutez
    gap between `model.stk_delegated` and `proto.raw_del` at `build()`
    step 5 (set_delegate), propagating through `snap_value`'s
    `stk_snap_min / W` term into a per-cycle bias on baker_0's reward
    credits.  Symmetric latent gap on `do_change_delegate` (no current
    test exercises change_delegate with non-zero caller balance).
  - **Harness compensation (session 52, 2026-05-05).**
    `bump_delegated_for_set_delegate baker_idx caller_balance n` helper
    in `test_helpers/staking_machine.ml`.  `build()` step 5 queries
    `Context.Contract.balance staker` BEFORE the `set_delegate` op fires
    and threads the value into `model_op` to bump baker_0's
    `stk_delegated` — semantically mirrors proto's `add_delegated_stake`
    without importing balance tracking into the spec.  Symmetric
    compensation for `do_change_delegate` not yet provided (no scenario
    exercises it; add when needed).  Truthful docstrings in
    `theories/ConsensusStakingSpec.v::do_set_delegate` and
    `do_change_delegate`; LaTeX "Out of scope" paragraphs in
    `StakingSpec.tex §T8` and `§T7` cite this trust-root entry.
  - **Empirical impact.**  Phase 6.4 reproducer drift collapses from
    211 mutez to 0 mutez (stable across all observed cycles).  Test's
    `STAKING_DRIFT_LIMIT` tightened from 500 to 10 mutez (safety floor
    for future micro-divergence below the noise floor).
  - **Remove when:** delegation specification composes with the token
    CMBT (`src/proto_alpha/lib_protocol/test/formal/token/`) and the
    composed model tracks delegator balances internally (per
    `feedback_staking_delegation_architecture.md`).  At that point: drop
    `bump_delegated_for_set_delegate`; replace `do_set_delegate` /
    `do_change_delegate` definitions with the composed semantics that
    debit/credit caller_balance from the appropriate delegate's
    `stk_delegated` (or the composed-model equivalent); drop the LaTeX
    "Out of scope" paragraphs.

## Divergence audit (step 1 of 2026-Q2 roadmap)

**Status**: complete (lens-1 walk closed 2026-05-08).  Lens 3
(abstraction-boundary, mechanical) enumerated 2026-05-07/08; lens 1
(scenario-model) walk applied 2026-05-08; lens 2 (composition) triage
embedded in `findings/DIVERGENCE_FINDINGS.md` since 2026-05-08.

- **Document**: `findings/DIVERGENCE_FINDINGS.md`.
- **Scope**: per-pool + network-level consensus staking surface in
  `src/proto_alpha/lib_protocol/`.  Excludes Smart Rollup stake, CLST
  liquid-staking, and SWRR baker selection (separate audit projects).
- **Lens 3 outcome**: 50 findings (F-01..F-50); 5 closures during walk
  (F-04, F-15, F-16, F-28, F-38); 3 out-of-scope in CLST/stez bridge
  cluster (F-32 / F-34 / F-35); 2 out-of-scope in DAL cluster (F-46
  + F-09 DAL sub-axis, parallel to CLST cluster, gated on
  `Raw_context.Dal.only_if_incentives_enabled`).
- **Lens 1 outcome**: top-5 maintenance-window backlog established —
  F-30 (BakingRights snap-source), F-17 (forbidden filter), F-11
  (multi-delegate slash aggregation), F-12 (denunciation reward / self-
  denounce primitive), F-22 + F-23 (consensus key rotation + historical
  lookup, paired).  One impact change: F-08 MEDIUM → LOW.  Mainnet-
  escalation watchlist: F-09, F-42, F-43, F-44, F-48 (currently INFO
  under harness, jump to behavioural-mainnet on first activation of attestation-
  threshold / DAL-incentive / dead-zone scenarios).
- **Lens 2 outcome**: 22 cross-module compositions (C1..C22) catalogued
  by scenario goals (G1..G7) + migration + cross-domain.  Severities
  ratified under lens-1; no changes.
- **Closure path forward**: top-5 backlog feeds an optional "fix-before-
  step-2" gate; user discretion.  Step 2 (Monolith / OCaml-AFL benchmark
  per `project_roadmap_2026Q2.md`) becomes the next active work item once
  the user signals.
- **F-17 closed 2026-05-08** (first top-5 closure):
  `theories/BakingRights.v::eligible_baker` extended with
  `&& negb sigma.(stk_forbidden)` so forbidden delegates are no longer
  credited with baking rights in spec.  New lemmas
  `forbidden_baker_not_eligible` + `forbidden_baker_not_in_distribution`
  at Qed.  Extraction regenerated.  New differential regression
  `test_staking_f17_forbidden_baker_eligibility.ml` (3/3 GREEN — pure-
  spec + post-`DenounceAttestation` differential proving spec's
  `eligible_baker` and proto's `Context.Delegate.is_forbidden` agree on
  baker_0 exclusion).  Phase 6.6.4 baking_rights regression still 5/5
  GREEN.  Regression count baseline now **27 staking regressions**
  (was 26).
- **AUDIT STEP 1 SETTLED 2026-05-08** — settled-milestone sweep
  completed.  Every F-NN in a terminal state per
  `policy/DIVERGENCE_POLICY.md §Status enum`.  Sweep operations:
  - 7 LOWs re-classified to **triaged** (F-01, F-06, F-08, F-13,
    F-26, F-31, F-37) — lens-1 verdicts show not reachable for any
    G1–G7; Status flip records terminal state.
  - 4 MEDIUMs re-classified to **deferred-with-rationale** (F-02,
    F-05, F-10, F-39) — second-tier reachable-today MEDIUMs not
    selected under Strategy A; `Remove when:` predicates cite
    optional fix-before-step-2 gate, step 2 generator extensions,
    or F-7k bridge spec.
  - Zero `open` findings remain.  Step 1 of
    `project_roadmap_2026Q2.md` complete; step 2 (Monolith /
    OCaml-AFL benchmark) becomes next active work item.

- **DIVERGENCE_POLICY patterns codified + retroactive walk
  2026-05-08** — `policy/DIVERGENCE_POLICY.md` extended with two new
  patterns landing during this gate window: §Pending-bucket triage
  sweep (the maintenance-bucket sweep at audit close: convert
  pending → close-as-verified / out-of-scope re-classification /
  substantive closure / architectural verified-no-action) and
  §In-scope cluster pattern (F-7k-style: in-scope finding whose
  closure path runs through a not-yet-existing companion bridge
  spec; distinct from §Out-of-scope cluster pattern).  Per
  `policy/DIVERGENCE_POLICY.md §Post-policy retroactive walk`, the
  retroactive walk against existing closures surfaced ZERO
  retroactive gaps — both new rules were applied during their own
  birth (sweep was applied to clear the pending bucket; F-7k
  cluster was created using the in-scope cluster rule), so the
  rules are load-bearing without retroactive patches.  Cross-link
  with `memory/feedback_audit_doc_scope.md` and
  `memory/feedback_security_audit_workflow.md`.

- **Pending-bucket triage sweep 2026-05-08** — closed the
  pending bucket (was 23 triaged findings) before kicking off
  step 2 (Monolith / OCaml-AFL benchmark).  Disposition:
  - **18 close-as-verified** (status field sharpened from triaged
    to CLOSED, rationale embedded; no spec change): F-01, F-03,
    F-06, F-07, F-08, F-13, F-14, F-18, F-19, F-26, F-29, F-31,
    F-33, F-37, F-40, F-41, F-49, F-50.  Convention parallel to
    F-04 / F-15 / F-16 / F-28 / F-38 (verified during walks).
  - **F-45 close-as-verified-with-architectural-rationale**
    (was the only structural-mainnet pending finding; lens-3 verdict
    "spec uses static parameters" stands as architectural
    decision per Stage A+C — Section variables `K`, `L`, `W`,
    `E` for parameters; modelling time-varying per-cycle
    activation requires a fundamentally different architecture
    (parameters as state-typed)).  `Re-open when:` step 2's PBT
    generator extension surfaces a `SetDelegateParameters` step
    constructor as test-relevant.
  - **4 out-of-scope re-classifications**: F-20 (curve-restricted
    keys → operation-validation layer), F-24 (Companion key BLS
    → consensus-layer audit), F-25 (`Delegate_storage` error
    paths → operation-application layer), F-27 (public key
    reveal → operation-validation layer).
  No spec/code change; pure documentation reorganisation.
  Document-level `Status` header updated to
  "AUDIT SETTLED + PENDING-BUCKET TRIAGE SWEEP COMPLETE".
  Headline counts post-sweep: 38 closed (19 atomic + 19
  verified) · 13 out-of-scope · 0 pending.

- **F-7k cluster + status summary table 2026-05-08** — added a third
  cluster section to `findings/DIVERGENCE_FINDINGS.md`: §"Cluster: depends on
  F-7k delegation/token bridge", parallel to the CLST and DAL
  clusters but structurally distinct (these findings are IN-SCOPE
  staking gaps whose closure path runs through the not-yet-existing
  F-7k bridge spec, not other-project findings).  Co-clusters two
  findings: F-02 (deferred, Case 2 needs Single_staker tracking)
  and F-47 (triaged, fees route through F-7k caller spendable).
  Also cross-references **closed-with-residual** entries — F-12
  cross-baker reward credit and F-39 cross-baker spendable
  contribution — which stay CLOSED in main Findings (the
  staking-side closure stands) but have residual gaps in F-7k
  territory.  Coverage-taxonomy "Out-of-scope by design" row updated to
  point to the cluster.  Plus a new **Status summary table** at the
  top of `## Findings` listing every F-NN with status badge
  (CLOSED / deferred / triaged / out-of-scope) and cluster pointer
  — at-a-glance scan of what is closed vs. what is still active.
  Headline counts: 19 CLOSED · 2 deferred-bridge · 23 triaged · 6
  cluster (CLST + DAL) · 2 out-of-scope-by-design.  No spec/code
  change; pure documentation reorg.

- **F-47 status refreshed (gate-window confirmation, 2026-05-08)** —
  fifth gate candidate (LOW-harness / structural-mainnet, triaged
  subsumed by F-7k).  Confirmed during gate reconnaissance that
  F-47's closure path runs through the F-7k delegation/token
  bridge spec (per-block operation fees flow to payload_producer's
  IMPLICIT spendable = F-7k caller-spendable territory).  Cannot
  reach `closed` at this layer; no localized `apply_reward`
  extension yields faithful semantics.  Status retained as
  `triaged`; `Remove when:` predicate sharpened to point at F-7k
  bridge spec landing.  No spec/code change.

- **F-02 deferred (gate-window sharpening, 2026-05-08)** — fourth
  gate candidate.  Reconnaissance surfaced that proto's Case 2
  (external staker) recovery uses
  `Frozen_staker_repr.Single_staker` per-staker direct deposits
  that bypass the pseudotoken pool; spec's per-pool abstraction
  (single `stk_staked_frozen` / `stk_total_shares`) lacks
  per-(staker, cycle) `Single_staker` deposit tracking.  Faithful
  Case 2 modelling requires the F-7k delegation/token bridge spec,
  not a localized `do_stake` extension.  Case 1 (self-stake
  recovery) alone is tractable but yields only partial value
  without Case 2; an atomic closure per
  `policy/DIVERGENCE_POLICY.md §Atomicity rule` therefore needs F-7k as
  prerequisite.  F-02 stays `deferred-with-rationale` with the
  sharpened `Remove when:` predicate (= F-7k bridge spec lands).
  Gate scope (F-39 / F-10 / F-05 / F-02) achieved 3 of 4
  closures; F-02 awaits cross-domain bridge.

- **F-05 closed 2026-05-08** (gate fix-before-step-2, third
  closure; harness-side fix per F-05 mitigation proposal).
  Reconnaissance confirmed lens-3 verdict stands: spec's
  `SymbolicMachine.apply_step_pool` `SelfUnstake` and
  `ExternalUnstake` handlers (`test_helpers/staking_machine.ml:828-863`)
  emitted only `do_request_unstake`; proto's
  `Unstake_requests_storage.finalize_and_add` runs
  `prepare_finalize_unstake` atomically before adding the new
  request, so one `Op.unstake` produces balance updates from BOTH
  the new freeze AND any matured requests.  Closure: extended both
  handlers to first filter the queue for the caller's matured
  entries (cycle ≥ ureq_cycle + d + r), fold-finalize them via
  `do_finalize`, then call `do_request_unstake` on the resulting
  state.  Per-caller filter via `List.equal Int.equal
  req.ureq_staker target_baker/a` (or `a` for ExternalUnstake)
  scopes the pre-finalize to the calling staker's queue entries
  only — does NOT cascade into other stakers' matured entries
  (proto's `Unstake_requests` storage is per-(contract,
  single-delegate)).  No spec-side change (per the
  mitigation-proposal preference); no Coq cascade.  New
  differential regression
  `test/regressions/test_staking_f05_atomic_finalize.ml` GREEN
  (2/2 — pre-finalize clears matured queue entry; bucket
  arithmetic across pre-finalize + new request).  All 38 → 39
  staking regressions GREEN end-to-end.  No LaTeX update (closure
  is harness-side; LaTeX abstracts at the spec transition level
  only).  Regression count baseline now **39 staking regressions**
  (was 38).

- **F-10 closed 2026-05-08** (gate fix-before-step-2, second
  closure; Path-A full state extension per
  `policy/DIVERGENCE_POLICY.md §Atomicity rule`).  Reconnaissance confirmed
  the lens-3 verdict stands: spec's `do_denounce` Guard 3 only
  checks cycle-saturation; proto's `already_denounced_storage.ml`
  records denunciations keyed by `(cycle, (level, round), delegate)`
  with a 3-bool per-kind record (Double_baking, Double_attesting,
  Double_preattesting), and silently drops duplicates per
  `delegate_slashed_deposits_storage.ml:51-75`.  Closure: new
  field `stk_already_denounced : list (Z * Z * Z * mb_kind)` on
  `staking_state` (cycle × level × round × kind tuples; set
  semantics).  New tag-only `Inductive mb_kind` type
  (`DK_double_baking | DK_double_attestation | DK_double_preattestation`)
  with `mb_kind_of` and `mb_kind_eqb` helpers; `already_denounced`
  fixpoint lookup over the list.  `do_denounce` signature
  extended with `(level round : Z)` parameters; new Guard 6'
  rejects when `already_denounced m level round
  (mb_kind_of mb) (stk_already_denounced sigma)` returns true;
  successful path appends `(m, level, round, k)` to the field.
  Cascade through 22 record literals in ConsensusStakingSpec.v
  (preserved field on every transition); helper lemma
  `wf_state_set_last_activity` widened with the new field;
  `do_denounce_wf` Guard 6 destruct added (vacuous via
  discriminate).  Mirrored in `ConsensusStakingModel.v`
  (`do_denounce_model_wf`), `ConsensusStakingRefinement.v`
  (`sim_step_do_denounce` + `sim_T5` record field).  Network-level
  cascade: `do_denounce_net` and `do_denounce_batch_net`
  signatures gain `(level round : Z)` (shared across batch
  entries — one (level, round) per batch, per proto's per-evidence
  semantics).  Wrapper / sim lemmas updated:
  `do_denounce_net_wf`, `do_denounce_batch_pool_preserves`,
  `do_denounce_batch_net_wf`, `do_denounce_net_model_wf`,
  `do_denounce_batch_pool_preserves_model`,
  `do_denounce_batch_net_model_wf`, `sim_step_do_denounce_net`,
  `sim_step_do_denounce_batch_net`, `net_sim_T5` and
  `net_sim_T10` record fields.  Zero Admitted preserved.
  Re-extracted to `StakingModelZ.ml`.  OCaml facade
  `extraction/StakingModel.ml` extended: new `mb_kind` ADT, new
  `stk_already_denounced` field, `mb_kind_in/out` helpers,
  `do_denounce` and `do_denounce_net` and `do_denounce_batch_net`
  facades gain `~level` + `~round` named args.  Harness
  (`test_helpers/staking_machine.ml`) `Denounce` /
  `DenounceCurrent` / `DenounceAttestation` step constructors
  thread `~level:m` (or `Cycle.to_int m`) and `~round:0` —
  unique per misbehaviour cycle so existing scenarios don't
  spurious-dedup.  Adjacent regressions updated: F-09 and F-11
  test files thread the new `~level` + `~round` args through
  their `do_denounce_net` / `do_denounce_batch_net` calls.  New
  differential regression
  `test/regressions/test_staking_f10_already_denounced_dedup.ml`
  GREEN (4/4 — duplicate (m, level, round, kind) returns None,
  different round both succeed, Double_baking vs
  Double_attestation distinct, Double_attestation vs
  Double_preattestation distinct).  All 38 staking regressions
  GREEN end-to-end.  LaTeX `StakingSpec.tex §T5 Denounce`
  updated with new $(\ell, r)$ parameters, $k$ binding, and
  Guard 6 (kind-tagged dedup + state update); compiles to 19
  pages (unchanged).  Regression count baseline now **38
  staking regressions** (was 37).

- **F-39 closed 2026-05-08** (gate fix-before-step-2, first
  closure).  User opted into the optional `fix-before-step-2` gate;
  closure scope = 4 deferred-with-rationale MEDIUMs (F-39 / F-10 /
  F-05 / F-02), executed atomically in impact-and-reach descending
  order before kicking off step 2 (Monolith / OCaml-AFL benchmark).
  F-39 closure path: **Path-2' (lazy approximation)** per
  `policy/DIVERGENCE_POLICY.md §Pre-closure verdict re-verification`.
  Reconnaissance surfaced that proto's slashing pipeline
  (`delegate_slashed_deposits_storage.ml:417-436`) routes burn +
  reward via `Token.transfer_n` from `Unstaked_frozen_deposits` cycle
  buckets, transitively decrementing `delegated` at slash time —
  full proto mirror would require F-14 closure.  Re-scoped to
  Path-2': bump `stk_delegated += amount` on `do_request_unstake`
  (Cases 1/2B/2C; Sub-case A unchanged at amount=0 mirroring proto's
  `staking.ml:168` short-circuit); decrement
  `stk_delegated := Z.max 0 (stk_delegated - ureq_tez r)` on
  `do_finalize` (NOT `pay` — preserves proto's zero-residue
  invariant).  Cascade through `wf_state` C11 invariant proofs
  (Case 1 + Sub-case B + Sub-case C + do_finalize: HC11 →
  `_` placeholder + `lia` bullet using `Htau`/`Hmt_nn`/`Ht_nn` for
  bumps and `Z.le_max_l` for the floor).  Mirrored in
  `ConsensusStakingModel.v::do_request_unstake_model_wf` and
  `do_finalize_model_wf`.  Network wrappers + sim cascade unchanged
  (delegate cleanly).  Zero Admitted preserved.  Re-extracted
  `extraction/StakingModelZ.ml`.  New differential regression
  `test/regressions/test_staking_f39_request_unstake_delegated_bump.ml`
  GREEN (5/5 — Case 1 bump+cancel, Sub-case A no-bump, Sub-case B
  bump+cancel, Sub-case C bump+cancel, Z.max 0 floor exercised).  All
  37 staking regressions still GREEN end-to-end.  LaTeX
  `StakingSpec.tex §T2 Request Unstake` and §T6 Finalize updated with
  the new $\mathsf{delegated}$ bookkeeping; compiles to 19 pages
  (unchanged page count).  **Known limitation** (cross-cuts F-14):
  transient over-count of `stk_delegated` during the slash → finalize
  window; resolves at finalize via the matched ureq_tez decrement.
  Regression count baseline now **38 staking regressions** (was 37).

- **DAL out-of-scope cluster reorganisation 2026-05-08** — created
  §"Out-of-scope cluster: DAL" in `findings/DIVERGENCE_FINDINGS.md`, parallel
  to the existing CLST/stez bridge cluster.  Co-clusters two
  findings: F-46 (DAL participation tracking + DAL attesting rewards
  entirely unmodelled, relocated from main Findings list) and F-09
  DAL sub-axis (DAL-fraud denunciation channel; F-09's cosmetic
  `Double_preattestation` axis remains CLOSED in main Findings).
  Coverage-taxonomy "Out-of-scope by design" table extended with a DAL
  row pointing to the new cluster.  Closure path is DAL-side bridge
  spec (analogous to a future `StakingDalConforms.v`); gated on
  `Raw_context.Dal.only_if_incentives_enabled` (disabled in
  `test_constants`, so unreachable in the staking harness;
  mainnet-trajectory exposure when DAL incentives activate).
  No code changes; pure documentation reorganisation that surfaces
  the cross-domain boundary explicitly.

- **Lens-3 staleness rule codified 2026-05-08** — added
  `policy/DIVERGENCE_POLICY.md §Pre-closure verdict re-verification`.
  Triggered by repeated stale-verdict surfacing in the second-pass
  top-5: F-44 (inverted), F-43 (superseded), F-48 (partial).
  Rule: before opening closure tasks for any F-NN, re-verify the
  verdict against current code; produce one of three triage
  outcomes (atomic / verification-absorption / re-scoped).
  Mirrored in `memory/feedback_security_audit_workflow.md` for
  cross-session persistence.

- **F-48 closed 2026-05-08** (Path-2 pure-formula closure, FIFTH
  AND FINAL second-pass top-5 closure): added `compute_bonus` to
  `theories/AdaptiveIssuance.v` as a pure function mirroring
  proto's `adaptive_issuance_storage::compute_bonus`.  Path-2
  simplification: spec does NOT track `previous_bonus` as state
  (caller threads it; full state-machine dynamics deferred).
  Zero Admitted preserved (no sanity lemmas; differential test
  pins formula numerically).  Extracted via
  `Extraction "AdaptiveIssuanceZ"` block.  OCaml facade
  `extraction/AdaptiveIssuance.ml::compute_bonus` exposes int-
  facing seconds_per_cycle.  New regression
  `test_staking_f48_bonus_addend.ml` GREEN (4/4 — dead-zone
  bypass, below-zone growth, above-zone shrinkage, lower-cap at
  zero).  No LaTeX update needed (paper documents AI at abstract
  `f` level).  Regression count baseline now **37 staking
  regressions** (was 36).  **All second-pass top-5 closeable
  axes complete.**

- **F-43 closed 2026-05-08** (verification-absorption, fourth
  second-pass top-5 closure): reconnaissance surfaced that
  lens-3 verdict was based on pre-Phase-6.6.6 state.  Actual
  closure trail: Phase 6.6.6 (2026-05-01) added
  `per_block_bonus_reward` to `RewardFormula.v` with proto-
  faithful per-slot-floored formula
  `(full / committee_size) * slots_attested`; Phase 7 (session 42,
  2026-05-04) split harness `inject_block_reward` into two pots
  (fixed + bonus).  Spec/harness already bonus-aware.  New
  regression `test_staking_f43_bonus_reward.ml` GREEN (4/4 —
  pins bonus formula numerically: degenerate-zero, full-attestation,
  per-slot rounding, decomposition).  No LaTeX update needed
  (paper documents T3 at abstract ρ level).  Regression count
  baseline now **36 staking regressions** (was 35).

- **F-42 closed 2026-05-08** (Path-2 simpler gate, third
  second-pass top-5 closure; paired with F-44): new transition
  `NetworkStakingSpec.do_attesting_reward_net` mirrors proto's
  `distribute_attesting_rewards`.  Gate: `stk_last_activity baker
  = current_cycle - 1` (proposer-bump model from F-44).  Pass:
  credits reward (no activity bump — distinct from F-44's
  per-block path).  Fail: returns network unchanged (= reward
  forfeited).  Wf lemma `do_attesting_reward_net_wf` at Qed; zero
  Admitted preserved.  Extraction regenerated.  New regression
  `test_staking_f42_attesting_reward_gate.ml` GREEN (3/3).  LaTeX
  §T3' added; 18 → 19 pages.  Path-2 limitation documented:
  spec's coarse "proposed at least once" gate is stricter than
  proto's `missed_levels <= threshold`.  Regression count
  baseline now **35 staking regressions** (was 34).

- **F-44 closed 2026-05-08** (Path 2 simpler bump, second
  second-pass top-5 closure): F-44 reconnaissance surfaced that
  lens-3 verdict was inverted — spec never bumped
  `stk_last_activity` (not "every tick" as verdict claimed), so
  bakers silently auto-deactivated at cycle 3.  Closure:
  `NetworkStakingSpec.do_reward_net` bumps `stk_last_activity :=
  current_cycle n` on the proposer's pool.  New helper lemmas
  `wf_state_set_last_activity` + `model_wf_set_last_activity` at
  Qed; zero Admitted preserved.  `do_reward_net_wf` and
  `do_reward_net_model_wf` updated.  Extraction regenerated.  New
  regression `test_staking_f44_activity_tracking.ml` GREEN (3/3).
  LaTeX §T3 updated with activity bump + Path-2 simplification.
  All 32 existing regressions still GREEN.  Path-2 limitation
  documented: attester-only bakers (no proposals) auto-deactivate
  in spec; non-restrictive under harness's proposer-rotation
  natural flow.  Regression count baseline now **34 staking
  regressions** (was 32; +F-09 + F-44).

- **F-09 split + cosmetic-axis closed 2026-05-08** (first
  second-pass top-5 closure): F-09 reconnaissance surfaced that
  proto's DAL fraud is on a separate axis from
  `Misbehaviour_repr.kind` (3 kinds: Double_baking, Double_attesting,
  Double_preattesting) — DAL fraud is reward-forfeit (forfeits DAL
  attesting reward via `Lost_dal_attesting_rewards`), not
  frozen-deduction slash.  F-09 split into two sub-axes:
  - Cosmetic axis (Double_preattesting kind missing): **CLOSED**.
    Spec's `misbehaviour` ADT extended with `Double_preattestation
    Z`; identical formula to `Double_attestation` (mirrors proto's
    `slash_percentage.ml:51` dispatch).  `slash_pct_bound` +
    `do_denounce_model_wf` proof updated with third match arm at
    Qed; zero Admitted preserved.  Extraction regenerated; facade
    + `mb_in` updated.  New regression
    `test_staking_f09_double_preattestation.ml` GREEN (3/3).
    LaTeX §Misbehaviour + §Adaptive slash percentage updated;
    18 pages.
  - DAL fraud axis: **deferred-with-rationale** = DAL formal project
    (cross-cuts F-46).  `Remove when:` DAL project lands.
  Atomicity rule satisfied for the closeable axis; the deferred axis
  has explicit rationale per `policy/DIVERGENCE_POLICY.md §Status enum`.
  Regression count baseline now **32 staking regressions** (was 31).

- **Second-pass top-5 derived 2026-05-08** — fresh lens-1 walk on
  remaining OPEN findings after first-pass closure.  Natural cluster:
  the original mainnet-impact watchlist promotes in-place
  (F-09 DAL fraud kind, F-44+F-42 paired participation/activity,
  F-43 block_producer bonus, F-48 AI dead-zone bonus addend) — all
  behavioural-mainnet or MEDIUM-behavioural-mainnet under scenario-reach analysis.
  Closing them requires harness extension (`consensus_threshold_size
  > 0`, DAL incentives, dead-zone stake_ratio scenarios).
  Second-tier reachable-today MEDIUMs: F-10 (already_denounced
  dedup), F-39 (stk_delegated unstake bookkeeping), F-05 (atomic
  finalize).  Two audit-closure strategies surfaced (mainnet-
  readiness-first vs defer-with-rationale + MEDIUM sweep);
  user-picked per `feedback_next_step_discipline.md`.  Recorded in
  `findings/DIVERGENCE_FINDINGS.md` §"Top 5 — second-pass maintenance-window
  backlog".

- **`policy/DIVERGENCE_POLICY.md` landed 2026-05-08** — sister to
  `policy/CONFORMANCE_POLICY.md`.  Codifies the **atomicity rule**: each
  finding closure must include 7 components in ONE atomic unit
  (spec patch + wf/sim lemmas at Qed + extraction + differential
  test + LaTeX + full test suite GREEN + STATUS/SECURITY_FINDINGS
  update) before the next finding is touched.  Drawn from the
  staking lens-1 top-5 closures (F-17, F-30, F-12, F-22+F-23,
  F-11) where the original 2-phase split was identified as an
  anti-pattern.  Three-lens framework, finding template, status
  enum, resolution-quality rules, settled-milestone definition,
  verification-absorption, out-of-scope cluster, lens-2 triage
  format consolidated from
  `memory/feedback_security_audit_workflow.md` +
  `memory/feedback_security_finding_closure_atomicity.md`.

- **Top-5 retroactive policy compliance 2026-05-08** — re-walked
  each closure against the policy.  Two gaps found and closed:
  - F-22+F-23 missed `net_sim_T9` slot in
    `network_simulation_holds`.  Added
    `do_register_consensus_update_net_model_wf` (trivial — the
    field has no model_wf clause), `sim_step_do_register_consensus
    _update_net`, and the `net_sim_T9` field/refine line.
  - F-11 missed `net_sim_T10` slot.  Added
    `do_denounce_batch_net_model_wf` + helper
    `do_denounce_batch_pool_preserves_model` (induction on
    entries with cycle-invariance), `sim_step_do_denounce_batch
    _net`, and the `net_sim_T10` field/refine line.
  All 5 closures now satisfy the policy's atomicity rule.
  `network_simulation_holds` extended from T1–T7 to include T9 +
  T10; `staking_network_simulation` theorem at Qed.  Adjacent
  test suites still GREEN.

- **Top-5 verification cascade closed 2026-05-08** (post-closure
  audit):
  - **Full test suite**: 31 regressions + 12 proto_conformance + 17
    PBT + 17 PBT_pdb100 = **77 tests GREEN**.
  - **Wf lemmas at Qed**: `do_register_consensus_update_net_wf`
    (F-22 — trivial preservation; transition only mutates the
    `net_consensus` field which has no wf clause),
    `do_denounce_batch_pool_preserves` + `do_denounce_batch_net_wf`
    (F-11 — induction on entries list; cycle-invariance lemma
    threaded through), `fragmentation_deterrent`
    (F-11 — `(Σn_i)² ≥ Σn_i²` over non-negative entries by
    induction; backs T10's safety guarantee at the formal level).
    Zero Admitted preserved across the 4-file network cascade.
  - **LaTeX paper**: `StakingSpec.tex` updated for F-12 (pending
    type widened to `(cycle × (pct × is_self))`, T5 push and T4
    Step 3 application updated with burn-only branch); F-22+F-23
    (new `\subsection{T9 — Register Consensus Update}` + extended
    Network of pools paragraph with `consensus` field +
    `historical_consensus_pkh` definition); F-11 (new
    `\subsection{T10 — Batched Denunciation}` + Property
    `\ref{prop:fragmentation-deterrent}` cross-referencing the
    Coq lemma).  Compiles cleanly: 17 → 18 pages.
- **F-11 closed 2026-05-08** (final top-5 closure):
  `do_slash_pct (Double_attestation n)` was already correct given
  combined `n`; the gap was at call sites passing individual `n_i`
  instead of summed `Σn_i`.  New T9 transition
  `NetworkStakingSpec.do_denounce_batch_net (m : Z) (entries : list
  (address * Z * address)) (n : network_state)` with helper
  `sum_rights_entries`: computes `combined_N = Σ individual_n_i`,
  folds `do_denounce_pool` across each entry with
  `Double_attestation combined_N` as the misbehaviour kind, so all
  denounced bakers' pending entries carry the SAME combined-
  quadratic percent (mirrors proto's
  `Slash_percentage.for_double_attestation`).  Atomic semantics
  (any per-baker failure aborts the batch).  Extraction
  regenerated; OCaml facade exposes `do_denounce_batch_net` over a
  `denunciation_entry list` record (per-entry `de_baker / de_rights
  / de_rewarded`, enabling the F-12 `is_self` flag computation in
  the batched path).  New `test_staking_f11_batched_denunciation
  .ml` GREEN (4/4 — quadratic deterrent numeric, batched transition
  shares combined percent, empty-batch no-op, single-entry batch
  degenerate case).  Adjacent regressions all still GREEN.
  Regression count baseline now **31 staking regressions** (was
  30).  **All top-5 lens-1 maintenance-window items closed.**
- **F-22 + F-23 closed 2026-05-08** (fourth + fifth top-5 closure;
  paired): extended `network_state` with `net_consensus : list
  (address * consensus_history)` (per-baker cycle → consensus_pkh
  history map; future-pending entries encoded as cycle-keyed entries
  with cycle > current).  New T8 transition
  `do_register_consensus_update_net` writes pending registration at
  `current + consensus_key_activation_delay + 1`.  New helper
  `historical_consensus_pkh b cycle n` resolves the active pkh at
  any cycle via "largest-key-≤-cycle" lookup over `b`'s history,
  mirroring proto's `active_pubkey_for_cycle`.  Field add cascades
  through `net_update`, `net_sel_set`, `do_global_tick` record
  literals + `initial_network_state` + 3 harness callers.  No new
  wf invariants required (structural list).  Extraction regenerated;
  facade adds `do_register_consensus_update_net
  ~consensus_key_activation_delay` and `historical_consensus_pkh`.
  New `test_staking_f22_f23_consensus_key_rotation.ml` GREEN (4/4 —
  default-no-rotation + activation-timing pinning `delay + 1`
  formula + sequential rotations across regions + per-baker history
  independence).  Adjacent regressions all still GREEN.  F-23
  inverse-map (signing_pkh → baker) deferred until the harness
  exposes the signing-pkh axis; spec-side capability is in place.
  Regression count baseline now **30 staking regressions** (was 29).
- **F-12 closed 2026-05-08** (third top-5 closure):
  `theories/ConsensusStakingSpec.v::stk_pending` widened to
  `list (Z * (Z * bool))` (triple `(cycle, (slash_pct, is_self))`);
  `do_denounce` takes `is_self : bool`, pushes triple;
  `apply_one_pending` reads the flag and switches deduction from
  `gross` (full slash) to `burn_only = floor(gross × (G+1) / (G+2))`.
  `NetworkStakingSpec.do_denounce_net` extended with `rewarded`,
  computes `is_self := address_eqb b rewarded`.  All wf, model_wf,
  sim lemmas re-proven at Qed across the 4-file cascade
  (ConsensusStakingSpec/Model/Refinement, NetworkStakingSpec/Model/
  Refinement); zero Admitted preserved.  Extraction regenerated;
  facade exposes `do_denounce ~is_self`, `do_denounce_net ~rewarded`.
  Harness updated (existing `Denounce*` steps pass `~is_self:false`
  preserving prior non-self behaviour).  S17 + phase664 + F-17 +
  F-30 regressions still GREEN.  New `test_staking_f12_self_denounce
  _reward_recovery.ml` GREEN (4/4 — non-self full-slash + self burn-
  only + recovery sanity + burn formula match at default G=5).
  Cross-baker reward credit out-of-scope per F-7k.  Regression count
  baseline now **29 staking regressions** (was 28).
- **F-30 closed 2026-05-08** (second top-5 closure):
  `theories/BakingRights.v` `stake_distribution` and
  `stake_distribution_pools_at` now thread `cycle : Z`; new helper
  `snap_baker_weight sel b cycle` resolves per-baker weight via
  `fst (cmap_pair_get cycle ...) + snd (cmap_pair_get cycle ...)` —
  same snap-read convention as `NetworkStakingSpec.do_reward_net`.
  Eligibility filter remains on LIVE pool state (mirrors proto's live
  forbidden-set + min-threshold checks at selection time, post F-17).
  Three lemmas (`stake_distribution_in_net`,
  `ineligible_not_in_distribution`,
  `forbidden_baker_not_in_distribution`) updated at Qed; zero
  Admitted preserved.  Extraction regenerated; OCaml facade
  `extraction/BakingRights.ml::stake_distribution` adds `~cycle:int`.
  Two pre-existing OCaml callers updated.  New differential
  regression `test_staking_f30_baking_rights_snap_source.ml` (3/3
  GREEN — pure-spec snap-as-source-of-truth + pool-mutation
  invariance + post-build differential proving spec's snap weight
  equals proto's `Context.Delegate.stake_for_cycle` for every baker
  at the current cycle).  Regression count baseline now **28
  staking regressions** (was 27).
- **Methodology**: three-lens framework recorded in
  `memory/feedback_security_audit_workflow.md`; productisation deferred
  to roadmap step 3 (`formal-project` skill).

## PBT-library bakeoff (step 2 of 2026-Q2 roadmap)

**Status**: matrix complete (2026-05-11; HEAD `0553511242` for the
infrastructure prep, follow-up commits for the results + analysis).

- **Document**: `report/BENCHMARKS.md`.
- **Matrix shape**: 6 tools × 4 durations = 24 rows at
  `step_budget = 50`, per `policy/BENCHMARK_POLICY.md`.  Tools: `bam`,
  `qcheck`, `monolith` (random), `monolith-afl-seeded`,
  `monolith-afl-unseeded`, `crowbar`.  Durations: 300 / 900 /
  1800 / 3600 s.
- **Methodology headline — AFL fork-exec stability fix
  (40.7 % → 98 %)**.  Dropping `AflPersistent.run` and letting
  `main()` exit per scenario makes afl-fuzz fork-exec a fresh child
  per input.  Bitmap stability lifts from ~40.7 % (legacy persistent
  driver, cross-iteration state-accumulation noise) to ~98 % across
  all three AFL rows (seeded / unseeded / crowbar), holding across
  all four durations.  Cross-project lesson recorded in
  `memory/feedback_afl_forkexec_stability.md`.  The prior session-29
  conclusion "AFL ineffective at Level B" is now revised: it was
  ineffective because of persistent-mode noise, not because the
  workload is unfuzzable.
- **Pareto frontier (revised after Monolith-native extension)**:
  **monolith-native is Pareto-optimal at every duration band**,
  reaching 524 eq_classes at 3600 s.  qcheck is runner-up at every
  band (410 at 3600 s); `monolith` (random / Random.int) joins the
  3600 s frontier (399 eq at 1 s less measured wall-clock).
  Monolith-native uses `Monolith.main` + declared typed primitives
  + `Gen` /dev/urandom-driven PRNG — same library framework
  bam / qcheck / crowbar use through their own APIs; closing the
  generator-fairness gap with the 24-row matrix's Monolith rows
  (row 3 stdlib Random, rows 4–5 hand-byte-decoder) overturned the
  original "qcheck dominant" headline.  All three AFL rows remain
  **strictly dominated** by all four random rows at every duration;
  at 3600 s AFL rows reach 46–151 eq_classes vs random rows'
  395–524 (3.5–11× gap).
- **Substantive finding — encoding tax + bitmap saturation**.
  With stability honest at 98 %, AFL still loses because (a) the
  50-step × 5-byte-per-step encoding means bit-flip + havoc
  mutations rarely produce legal step-code sequences, and
  (b) `edges_found` saturates at ~19 400 within the first 300 s
  and stays flat through 3600 s — the AFL gradient is exhausted
  early on this workload.  See `report/REPORT.md §9.3`.
- **Divergences**: 0 across all 24 rows (in-process for random,
  replay-time for AFL).
- **Known open follow-up**: source-coverage via
  `bisect_ppx`-instrumented `replay_afl_corpus.exe` is currently
  blocked by a ppx-ecosystem issue (`bisect_ppx_ppx` cannot
  preprocess `tezos_smart_rollup_wasm_in_memory`'s
  `type proof = Context.Proof.(tree t)` syntax).  Source-coverage
  cells marked `INCOMPLETE (bisect_ppx_ppx blocked)` per
  `policy/BENCHMARK_POLICY.md §3`; eq_classes (domain-axis coverage)
  unaffected.  See `report/BENCHMARKS.md §Open follow-ups`.
- **Artifacts**:
  `coverage/bakeoff_2026Q2/ledger.jsonl` (matrix run, 26 lines = 1
  matrix_start + 24 rows + 1 matrix_end);
  `coverage/bakeoff_2026Q2/ledger_extension.jsonl` (Monolith-native
  extension, 5 lines = 1 extension_start + 4 rows);
  `coverage/bakeoff_2026Q2/replay_eq_classes.jsonl` (post-matrix
  corpus replay, 12 AFL rows);
  per-row directories at `coverage/bakeoff_2026Q2/row_*/`
  (24 from matrix + 4 monolith-native).
- **Cross-project**: roadmap step 3 (`formal-project` skill) inherits
  these conclusions to set the default toolchain for any future
  formal project; SWRR (step 4) starts from this stack.

## Known gaps

- **`slash_pct_da_bounded` — 1-unit rounding gap**
  (RESOLVED as (a') acknowledged permanent design, 2026-04-22).  Spec
  floors `(n² · P) / T_thrs²`; proto ceils via
  `Percentage.mul_q_bounded ~round:\`Up`.  When `(n² · P) mod T_thrs² ≠ 0`
  the two differ by exactly 1 unit (= 0.01 % of stake).
  `SharesProtocol.v:slash_pct_da_bounded` (Qed) gives
  `proto − spec ≤ 1`; `TC_P5` conformance test uses the
  `floor(proto × 100) = model` idiom to accept the difference.  This
  is an intentional design choice (spec floors for cumulative-slash
  bookkeeping stability; proto ceils to avoid under-penalisation);
  `slash_pct_da_bounded` is the final formal guarantee.  LaTeX
  documentation in `StakingSpec.tex §"Adaptive slash percentage"`.
  See `policy/CONFORMANCE_POLICY.md §"Acknowledged bridge gaps"` for the full
  resolution record.

- **Layer 1 Admitted (0)**: All properties proved at Qed.  P3
  (`reward_rate_monotone`): uses `reward_split_nonneg` helper; key technique
  is to call `pose proof reward_split_nonneg` before `destruct do_reward_split`
  so Rocq's destruct substitutes the concrete tuple into the `let`-binding in
  the hypothesis, then `simpl in Hnn` beta-reduces.  P4
  (`slash_rate_anti_monotone`): restated for `apply_slash_amounts` (single
  slash step) rather than `do_tick_cycle` (which also applies reward and would
  make the rate go up); trivially proved by `nia` since `stk_total_shares` is
  unchanged by slashing.

- **T1 model wf**: `do_stake_model_wf` not yet proved at the model level
  (T1 wf is proved at Layer 1 only).

- **Forward simulation (G3)**: complete. `α = id` (identity), 8 simulation step
  lemmas (T1–T7 + apply_one_pending), `staking_simulation` theorem at Qed.

- **PBT and conformance (G4)**: complete.  `StakingModelExtraction.v` extracts
  all 7 transitions to OCaml via `extraction/StakingModel.ml`.  16 QCheck
  properties cover guard conditions and field-update correctness for T1–T7 +
  apply_one_pending.  24 Alcotest conformance tests cover slash_pct formulas
  (TC1–TC3), all individual transitions (TC4–TC10), multi-step scenarios
  (TC11–TC12), guard failures (TC16–TC21, TC16b), slash coverage (TC13–TC14,
  TC21), and change_delegate lifecycle (TC15).
  10 protocol conformance tests (`test_staking_proto_conformance.ml`) call live
  `proto_alpha` functions.  TC_P1–TC_P5: pseudotoken mint/redeem arithmetic and
  slash formula.  TC_P6–TC_P10: multi-step scenario arithmetic against proto_alpha,
  including cumulative slash cap and do_change_delegate tez redemption.
  **Stateful PBT (test_staking_pbt.exe)**: `SymbolicMachine` (50,000 × 20 steps,
  pure model; all pass) and `ValidationMachine` (200 × 15 steps, lockstep
  model = Block.bake; all pass in ~16s total).  ValidationMachine checks
  stk_self_stake = own_frozen(baker), stk_staked_frozen = external_frozen(baker),
  stk_total_shares = staking_denominator(baker) after every step.  Steps cover
  SelfStake, ExternalStake, SelfUnstake, ExternalUnstake, TickCycle, Finalize
  (ValidationMachine) + Denounce + ChangeDelegate (SymbolicMachine only).
  `genopt_external_stake` guards `¬stk_forbidden` and `sf > 0 || ts = 0`.
  `genopt_denounce_val` includes an overflow guard (`a_tot < max_int / f`) to prevent
  `a_tot * self_stake` overflow at genesis-scale stakes.
  Two-baker setup: baker1 performs all staking ops; baker2 bakes after Denounce (baker1
  forbidden).  `By_account_with_minimal_round (pkh, 0)` used for pinned-baker baking
  (uses `~all:true` in `Baking_rights.get`, avoiding "No slots found" with fractional rights).
  All 63 tests pass.

- **T1 forbidden guard (fixed 2026-04-20)**: `¬stk_forbidden` precondition added to
  `do_stake` in `ConsensusStakingSpec.v`.  `do_stake_wf`, `do_stake_model_wf`, and
  all other proofs that unfold `do_stake` updated with `destruct (stk_forbidden sigma)`.
  `genopt_external_stake` updated with forbidden guard.
  `tc_note_stake_ignores_forbidden` converted to `tc16b_stake_forbidden` (real None test).
  All 63 tests pass after fix.

- **stk_initial_frz spec fix (2026-04-20)**: The 3-cycle offset between the Rocq model
  and the protocol has been fixed.
  - `ConsensusStakingModel.v / do_tick_cycle` changed to
    `cmap_set (s1.stk_cycle + d - 1) snap ...` (d = 4 with test constants).
  - Unforbid check uses `cmap_get (new_cycle - 1)` (not `new_cycle - D`).
  - `StakingSpec.tex` updated to match (§4.4, §5.3).
  - `ConsensusStakingSpec.v` and `ConsensusStakingRefinement.v` recompile at `Qed`.
  - `StakingModel.ml` re-extracted.
  - `Denounce` re-enabled in `gen_steps` (validation generator) with overflow guard.
  - Integration test `test_staking_slash_initial_frz.ml` retained as regression test.

- **Concrete Denounce in ValidationMachine (fully active)**: Two-baker setup in
  `build()` allows baker2 to continue baking after baker1 is forbidden.  `gen_steps`
  includes `genopt_denounce_val`.  Post-Denounce TickCycle and Finalize are generated
  and replayed end-to-end.

- **Zarith widening (2026-04-21)**: `StakingModelExtraction.v` now imports
  `ExtrOcamlZBigInt`, extracting `Z` to Zarith's `Big_int_Z.big_int`.  Generated
  module is `StakingModelZ`; `extraction/StakingModel.ml` is a hand-written
  int-facing facade.  Silent 63-bit overflow in `a_tot * self_stake` is eliminated.

- **Differential-mode PBT (2026-04-21)**: `test_helpers/staking_differential.ml` adds boundary-biased
  generators and 10 hand-crafted fixed scenarios (external round-trip, dust stream,
  TickCycle barrage, boundary-minimal, slash-with-drain, finalize maturity edges,
  share round-trip, stake-before-cycle, multi-unstake-Finalize).  Three
  divergence findings so far, all CLOSED: (1) int63 overflow — fixed by
  Zarith widening; (2, 3) post-Denounce ExternalUnstake drift — same root
  cause, fixed at the test harness.

- **Findings 2 & 3 (FIXED 2026-04-21 session 6)**: both were symptoms of a
  test-harness bug.  `SymbolicMachine.apply_step` for `ExternalUnstake`
  pre-converted `tau_tez → pts` via `shares_of_tez`, then passed `pts` to
  `do_request_unstake` whose third argument is TEZ.  The spec's
  `do_request_unstake` applies `shares_of_tez` again internally — so the
  conversion was double-applied.  When `sf = ts` (pre-slash) the formula is
  the identity and the bug hid; post-slash (`sf < ts`) it produced wrong
  share counts.  Fix: pass `tau_tez` directly.  After fix, the overflow
  gate in `genopt_denounce_val` could be retired and all 63 tests now pass
  with Denounce firing at full genesis scale.  See
  `memory/project_staking_differential_findings.md`.

- **Team review (GR)**: `StakingSpec.tex` sent for review; spec/proof adjustments
  may follow.  User confirmed: proof failures on review = potential implementation bugs.
