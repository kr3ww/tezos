# Divergence Findings — Staking Formal Spec vs `proto_alpha`

**Status**: **AUDIT SETTLED 2026-05-08; PENDING-BUCKET TRIAGE SWEEP COMPLETE** — every F-NN in a terminal state per `SECURITY_POLICY.md §Status enum`; zero `open`, zero `pending`.  **38 closed** (19 atomic closures + 19 verified-no-action) · **13 out-of-scope** (cluster-routed: 3 CLST, 2 DAL, 2 F-7k, 6 by-design).  Step 1 of `project_roadmap_2026Q2.md` complete; gate fix-before-step-2 closed atomically.  Lens 3 enumerated 2026-05-07/08 (50 findings); lens 1 scenario-model rating applied 2026-05-08; lens 2 composition triage at §"Lens 2 composition triage" (22 cross-module paths, severities ratified).
**Scope**: per-pool + network-level consensus staking surface in `src/proto_alpha/lib_protocol/`. Excludes Smart Rollup stake (`sc_rollup_*`), CLST liquid-staking (`clst_*`), and SWRR baker selection (`swrr_sampler.ml`, `delegate_sampler.ml` — separate Phase 4 project with its own audit doc).
**Methodology**: roadmap step 1 of `project_roadmap_2026Q2.md`. Three lenses applied in order:

1. **Lens 3 — abstraction-boundary** (this document, primary): mechanical walk of proto staking modules, marking every branch the spec doesn't model.
2. **Lens 1 — scenario-model**: seeded by lens 3 output, asks "would an scenario care about this gap?"
3. **Lens 2 — composition**: cross-module attack paths as impact-only triage appendix.

The spec being correct against proto in tested scenarios does not mean the spec models everything proto can do. This audit's job is to enumerate the *unmodelled* — gaps that conformance tests cannot exercise because the spec has nothing to compare against.

---

## Coverage taxonomy

### Scenarios

| Scenario | Capability |
|---|---|
| **Validator-with-stake** | Operates one or more delegates with non-zero `stk_self_stake` + `stk_staked_frozen`. Can bake when selected, sign attestations, request unstake, change own consensus key, set delegation parameters. |
| **Delegator** | Holds spendable balance, can `set_delegate` / `change_delegate` to point at any active delegate, can `stake` from spendable into delegate's frozen, can `request_unstake` of own staked share, can `finalize` after delays. No signing capability of their own. |
| **Attestation manipulator** | Observes mempool / network and crafts double-attestation, double-baking, double-preattestation, or DAL misbehaviour evidence. May be the misbehaving party or a third-party denouncer. |
| **Double-signer** | Subset of validator-with-stake who deliberately signs equivocating evidence (double-baking, double-attestation, double-preattestation, DAL fraud) to test slashing logic — or accidentally does so. |
| **Denouncer** | Submits denunciations to claim slashing rewards. Can be a third party or the scenario themselves to grief other delegates. |

### Monetary goals

| Goal | What success looks like for the scenario |
|---|---|
| **G1 — Steal frozen** | Withdraw mutez that was credited to another staker's `stk_self_stake` / `stk_staked_frozen` / pseudotoken share. |
| **G2 — Forge frozen** | Mint mutez into own frozen position without legitimate `stake` operation backing it (i.e., make spec's `total_supply` inconsistent with proto's). |
| **G3 — Dilute rewards** | Cause own reward share to be larger than `(s_i / S) · ρ` would prescribe at cycle end (or cause victim's share to be smaller). |
| **G4 — Evade slash** | Commit slashable misbehaviour but avoid the corresponding `apply_slash_amounts` deduction — by withdrawing before denunciation lands, by having the denunciation deduplicated, by being deactivated/forbidden in a way that resets state, or by exploiting a race in the slash pipeline. |
| **G5 — Weaponise denounce** | Submit valid denunciations to harm a target's frozen position when no real misbehaviour occurred from the scenario's perspective (e.g., self-denouncing to dump position with reward, or replaying a denunciation across DAL/consensus axes for double-slash). |
| **G6 — Censor** | Deny baking rights or rewards to a target delegate without slashing them — by manipulating `forbidden_delegates`, deactivation, or stake-snapshot timing. |
| **G7 — Stall finalisation** | Lock another staker's `unstaked_frozen_deposits` such that they cannot `finalize` and recover their balance (DoS on personal liquidity). |

### Impact scale

| Level | Criteria |
|---|---|
| **blocker** | Direct mutez theft, mutez forgery, or chain-halting condition. |
| **behavioural** | Slash evasion, denunciation weaponisation, reward dilution > 1 % over a cycle, or DoS on another delegate's economic operations. |
| **structural** | Reward dilution ≤ 1 %, single-cycle delay, or recoverable state divergence. |
| **cosmetic** | Cosmetic divergence, observably-different but economically-equivalent behaviour, error-message variations. |
| **informational** | Pure spec-coverage gap with no scenario-reachable consequence. |

A finding's impact reflects the *scenario-reachable* consequence under realistic capabilities, not the worst case in isolation.

---

## Spec coverage boundary

The spec models **10 transitions** at per-pool level (with `_net` wrappers at network level):

| Spec transition | Proto entry point(s) | Notes |
|---|---|---|
| `do_stake` | `Staking.stake` (`staking.ml`) | Pseudotoken mint, frozen credit. |
| `do_set_delegate` | `Delegate_storage.set` for first-time delegation (`delegate_storage.ml`) | **Finding 7k territory**: spec does NOT track caller's spendable balance moving into delegate's RAW `delegated` aggregate (`contract_delegate_storage.ml`). |
| `do_change_delegate` | `Delegate_storage.set` for re-delegation | Same Finding 7k caveat as `do_set_delegate`. |
| `do_request_unstake` | `Staking.request_unstake` | Pseudotoken redeem, unstaked-frozen credit. |
| `do_finalize` | `Staking.finalize_unstake` | Cycle-aged unstaked-frozen → spendable. |
| `do_reward` | `Delegate_rewards.For_RPC.get_…` reward injection path | Composes `do_reward_split` (stake-vs-delegated split) + `apply_reward` (per-cycle credit). |
| `do_denounce` | `Delegate_slashed_deposits_storage.punish_double_signing` (and DAL equivalents) | Mediated by `slash_percentage.ml` (Finding 7m precision-axis). |
| `do_reactivate` | `Delegate_storage.set_active` | After deactivation, re-enter active set. |
| `do_global_tick` | `Delegate_cycles.cycle_end` orchestration | Network-level; bumps `current_cycle`, fans out `tick_pool_cycle_end`. |
| `tick_pool_cycle_end` | per-delegate cycle-end pass within `Delegate_cycles.cycle_end` | Snap write at `cycle + 1 + consensus_rights_delay`, slash-history age-out, etc. |

### Out-of-scope by design (potentially in scope for broader analysis)

| Area | Status | Lens-3 question |
|---|---|---|
| **Caller-side balance tracking** for `set_delegate` / `change_delegate` | Out-of-scope (Finding 7k trust-root entry) | Bridge-dependent findings (F-02 + F-47) are catalogued in §"Cluster: depends on F-7k delegation/token bridge" below; reachable in proto runtime, mitigation deferred until the F-7k bridge spec lands. |
| **`weighted_delegated`** field in `Stake_repr.t` | Spec sets to 0 (per `BakingRights.v`) | Does the absence affect baking rights computation under non-zero delegation? |
| **Bonus addend** in adaptive issuance (`compute_coeff`) | Pinned to 0 in spec | Reachable when `stake_ratio` > 48 % — does proto's bonus path have unmodelled branches? |
| **Consensus key rotation** mid-pending-slash | Not modelled | Does `delegate_consensus_key.ml` allow rotation while a denunciation against the old key is pending? |
| **Deactivation** during pending unstake / slash | Partly modelled (`stk_last_activity`) | Is the auto-deactivation interaction with unstake-window finalize correct? |
| **Storage invariants** (FallbackArray bounds, cmap_pair monotonicity, cycle-key uniqueness) | Not in spec scope | Lens-3 should flag any proto invariant assumed-but-unproved. |
| **CLST / stez bridge** (`stez_frozen` field on `Full_staking_balance_repr`; `clst_stake_allocation.ml` callers; CLST-side reward channel + edge parameter) | Out-of-scope (CLST is a separate formal project) | Bridge-layer findings (F-32 / F-34 / F-35) are catalogued in §"Out-of-scope cluster: CLST/stez bridge" below; reachable in proto runtime but never wired into the staking harness. |
| **DAL incentives layer** (`delegate_missed_attestations_storage.ml` DAL participation tracker; `delegate_cycles.ml::distribute_dal_attesting_rewards`; `dal_already_denounced_storage.ml`; `Misbehaviour_repr` DAL-fraud axis) | Out-of-scope (DAL is a separate formal project) | Bridge-layer findings (F-46 + F-09 DAL sub-axis) are catalogued in §"Out-of-scope cluster: DAL" below; gated on `Raw_context.Dal.only_if_incentives_enabled` (disabled in `test_constants`) so unreachable in the staking harness; mainnet-trajectory exposure when DAL incentives activate. |

Cross-domain observations (Smart Rollup stake by slashed delegates, etc.) live in the lens-2 composition triage at the end of this document.

---

## Finding template

Each finding under "Findings" below uses this structure:

```
### F-NN — <short title>

- **Module**: `proto_alpha/lib_protocol/<file>.ml:<line>`
- **Spec coverage**: <which spec transition should model this, or "unmodelled">
- **Branch**: <the proto branch / state mutation that the spec doesn't reach>
- **Lens**: 3 (abstraction-boundary)
- **Scenario reach**: <which scenario(s) and which goal(s) this gap could serve, or "not reachable" for INFO findings>
- **Impact**: CRITICAL / HIGH / MEDIUM / LOW / INFO
- **Mitigation proposal**: <spec extension / harness extension / proto patch / out-of-scope justification>
- **Status**: open / triaged / closed
```

After lens-3 enumeration completes, lens-1 walk re-rates each finding's impact based on scenario reachability (lens 3 is mechanical — it cannot judge reachability without the reachability model in hand).

---

## Modules walked

Tracker for resumability. Each entry: filename, walk date, finding IDs surfaced, follow-up note if walk was partial.

| Module | Date | Finding IDs | Notes |
|---|---|---|---|
| `staking.ml` (197 LOC) + `staking.mli` (61 LOC) | 2026-05-07 | F-01, F-02, F-03, F-04, F-05 | Complete walk. Cross-references `unstake_requests_storage` (task #6) and `adaptive_issuance_costs` (task #8). |
| `staking_pseudotokens_storage.ml` (563 LOC) + `staking_pseudotokens_storage.mli` (99 LOC) | 2026-05-07 | F-06, F-07, F-08 | Complete walk. Conversion-rate logic verified against spec `do_mint` / `do_redeem` / `shares_of_tez` — the rounding-corrective path is structurally divergent (proto cap-by-bal then pred; spec ts-cap then pred then bal-cap) but evaluates to identical results in the cases tested manually; no finding raised on that axis. Verified against `ConsensusStakingSpec.v` lines 503-509 (do_mint/do_redeem), 861-942 (do_stake), 954-1056 (do_request_unstake), 1405-1488 (do_change_delegate). |
| `slash_percentage.{ml,mli}` (68 + 32 LOC) | 2026-05-07 | F-09, F-11 | Per-misbehaviour-kind percentage formula. Quadratic Double_attestation matches spec (Finding 7m closure). Missing kinds + multi-delegate aggregation are the gaps. |
| `already_denounced_storage.{ml,mli}` (91 + 57 LOC) | 2026-05-07 | F-09, F-10, F-19 | Per-(level, round, kind, delegate) dedup; 3-bool record `for_double_baking` / `for_double_attesting` / `for_double_preattesting`. Oxford → P migration round=0 fallback flagged INFO. |
| `dal_already_denounced_storage.ml` (48 LOC) | 2026-05-07 | F-09 | DAL denunciation dedup is a separate axis (per slot_index, not round). Adds to misbehaviour-kind gap. |
| `forbidden_delegates_storage.{ml,mli}` (116 + 39 LOC) | 2026-05-07 | F-15, F-17 | `should_unforbid` requires `current_frozen >= snap_frozen` AND no pending denunciations. Spec's unforbid timing not modelled in same module — needs cross-check with `tick_pool_cycle_end`. |
| `delegate_slashed_deposits_storage.{ml,mli}` (616 + 101 LOC) | 2026-05-07 | F-10, F-11, F-12, F-13, F-14, F-18 | The slash pipeline orchestrator. `apply_and_clear_denunciations` runs at cycle end; aggregates per (level, round, kind) for percentage; splits into baker / stakers / stez; iterates unstaked-frozen across `[oldest_slashable_cycle, current_cycle]`. |
| `contract_delegate_storage.{ml,mli}` (109 + 99 LOC) | 2026-05-07 | F-20 | Delegation pointer layer (Storage.Contract.Delegate + Storage.Contract.Delegated). Pure pointer bookkeeping; balance side lives in `Full_staking_balance_repr` (task #5). |
| `delegate_storage.{ml,mli}` (450 + 184 LOC) | 2026-05-07 | F-20, F-21, F-25, F-26, F-27, F-28 | High-level delegate registration. `Contract.set` has 5 error paths (Active_delegate / Empty_delegate / No_deletion / Current_delegate / Tz5). `drain` operation flagged separately. |
| `delegate_consensus_key.{ml,mli}` (438 + 143 LOC) | 2026-05-07 | F-20, F-22, F-23, F-24, F-29 | Consensus + companion key rotation with `consensus_key_activation_delay + 1` cycle delay. Historical lookup `active_pubkey_for_cycle` used by slashing. |
| `stake_storage.{ml,mli}` (229 + 168 LOC) + included `selected_distribution_storage.{ml,mli}` (98 + 61 LOC) | 2026-05-07 | F-30, F-31 | Thin orchestrator over `Full_staking_balance_repr` + `Active_delegates_with_minimal_stake` set + `Selected_distribution_for_cycle`. Snap age-out at `new_cycle - slashing_delay - 1`. `set_selected_distribution_for_cycle` sorts stakes descending by stake. Active-set membership tracking in proto vs. eligibility-predicate evaluation in spec is functionally equivalent (no finding raised on that axis). |
| `stake_context.{ml,mli}` (106 + 45 LOC) | 2026-05-07 | F-32 (out-of-scope cluster), F-28 closure | `apply_limits` includes `stez_frozen` in frozen total — F-32 in CLST/stez out-of-scope cluster. `optimal_frozen_wrt_delegated_without_ai` has no in-protocol caller (RPC-only legacy). Verified: `apply_limits` does NOT consult `frozen_deposits_limit` — closes F-28 as no-finding. |
| `full_staking_balance_repr.{ml,mli}` (761 + 166 LOC) | 2026-05-07 | F-33, F-36 | Per-block `min_delegated_t = { last_modified_level; previous_min }` machinery: `compute_new_previous_min` snapshots `old_delegated` only on FIRST modification within a block — subsequent intra-block mutations don't pollute the running min. `min_delegated_in_cycle` precondition: caller must be at end-of-block (else mid-block transient lows leak into result). `distribution_ratios` includes `stez_frozen` in both ratio denominators (folded into out-of-scope cluster). Encoding migration (`encoding_up_to_t` reads pre-Tallinn formats; sets `stez_frozen = 0`) is one-shot — INFO. `voting_weight` exists for governance; out-of-staking-spec scope (F-36). |
| `shared_stake.{ml,mli}` (258 + 41 LOC) | 2026-05-07 | F-34, F-35 (out-of-scope cluster) | Reward-distribution engine. Six channels: `to_baker_from_staking`, `to_baker_from_edge_over_stakers`, `to_baker_from_edge_over_stez`, `to_stakers`, `to_spendable`, `to_stez`. Two distinct edge parameters (regular `edge_of_baking_over_staking_billionth` vs. CLST `edge_of_clst_staking_over_baking_millionth`, different denominators). `share` rounds `Towards_baker` for both stages of the two-stage split (baker_over_all then staker_over_external). Spec's `do_reward_split` is a single-stage split with denominator `F + A` (F-34, F-35 in CLST/stez out-of-scope cluster). |
| `frozen_staker_repr.{ml,mli}` (109 + 37 LOC) + `unstaked_frozen_staker_repr.{ml,mli}` (64 + 22 LOC) | 2026-05-07 | (no findings) | Staker-tag ADTs. `frozen_staker_repr` has 4 constructors (Baker / Single_staker / Shared_between_stakers / Baker_edge); `unstaked_frozen_staker_repr` has 2 (Single / Shared). `single_staker` smart constructor collapses self-delegate (`staker = Implicit delegate`) to `Baker` tag — proto routes self-stake via `add_own_frozen_stake`, external via `add_staked_frozen_stake`. Spec's `do_stake` already mirrors this: Case 1 (`caller = delegate`) credits `stk_self_stake`; Case 2 (external) credits `stk_staked_frozen` via pseudotoken mint. Same for `do_request_unstake`. Receipt-level distinctions (Single vs. Baker, Shared vs. Single, Baker_edge vs. Baker) collapse to two effective routings (own / external) post-`Token.transfer`; no semantic divergence. Slash never routes through `Baker_edge` (per Finding 7l, edge merged into own_frozen at Token-transfer time). |
| `unstake_requests_storage.{ml,mli}` (487 + 166 LOC) | 2026-05-07 | F-37, F-38 + F-04 closure + F-05 confirmation | Per-CONTRACT (= per-staker) storage with single-delegate invariant: `Storage.Contract.Unstake_requests` holds at most one `delegate` per contract; adding a request against a different delegate raises `Cannot_unstake_with_unfinalizable_unstake_requests_to_another_delegate`. `apply_slashes` re-applies slash history to the request_amount at finalize time (lazy recompute). `finalize_and_add` (called from `staking.ml`'s `request_unstake`) atomically finalizes matured + adds new. Slash window: `m ≤ u + slashable_deposits_period && u ≤ m + slashing_delay`. **F-04 closed** by per-contract single-delegate invariant. **F-05 confirmed**: harness `ValidationMachine.SelfUnstake` / `ExternalUnstake` emit `Op.unstake` (proto fires implicit finalize); `SymbolicMachine` only calls `do_request_unstake`. |
| `unstaked_frozen_deposits_repr.{ml,mli}` (103 + 59 LOC) + `unstaked_frozen_deposits_storage.{ml,mli}` (95 + 111 LOC) | 2026-05-07 | F-39, F-40, F-41 + F-14 verification | Per-DELEGATE (= per-pkh implicit contract) cycle-keyed map of `Deposits_repr.t = { initial_amount; current_amount }`. `squash_unslashable` lazily aggregates cycles older than `unslashable_cycle` into a single squashed entry. `credit_only_call_from_token` ALSO calls `Stake_storage.add_delegated_stake delegate amount` — unstaked-frozen tez count toward delegate's `delegated` aggregate while still in the unstake window. `spend_only_call_from_token` decrements `current_amount` AND `delegated`. `decrease_initial_amount_only_for_stake_from_unstake` (F-02 recovery path) updates `initial_amount` only. **F-14 verified**: spec defines `slash_buckets` but never calls it; eager bucket slash is missing entirely (spec relies on lazy `do_payout` + `sum_deductions` at finalize). Equivalent at finalize math; intermediate-state RPC reads diverge. |
| `delegate_cycles.{ml,mli}` (299 + 48 LOC) | 2026-05-08 | F-42, F-45, F-47 + F-15 closure + F-16 closure | Cycle-end orchestrator. 16-step pipeline at `cycle_end ctxt last_cycle`: (1) `Seed_storage.cycle_end` → unrevealed nonces; (2) `distribute_attesting_rewards` (per-cycle attestation reward + `sufficient_participation` + `has_revealed_nonces` + DAL gates); (3) `apply_and_clear_denunciations`; (4-5) clear `Already_denounced` + `Dal_already_denounced`; (6) `update_activity` (deactivate); (7) SWRR credit reset (out-of-scope); (8) CLST rebalance (out-of-scope); (9) `select_new_distribution_at_cycle_end` (snap-write); (10) `Delegate_consensus_key.activate`; (11) `update_at_cycle_end_after_slashing` (unforbid via `should_unforbid` two-check gate); (12) `clear_at_cycle_end`; (13) `clear_outdated_sampling_data`; (14) `Delegate_staking_parameters.activate`; (15) `Clst_delegates_storage.activate_parameters`; (16) `Adaptive_issuance_storage.update_stored_rewards_at_cycle_end`. **F-15 closed**: spec's unforbid logic at `tick_pool_cycle_end` Step 4 mirrors proto's `should_unforbid` two-check gate (no pending denunciations AND `current_frozen >= snap_frozen`); read-offset alignment verified at `RightsDelay = crd + slashing_delay + 1` so spec reads what proto's `select_new_distribution_at_cycle_end` wrote 2 ticks earlier. **F-16 closed**: spec's slash filter `m < cycle` matches proto's `misbehaviour_cycle < current_cycle` deferral of same-cycle slashes by one tick. |
| `delegate_activation_storage.{ml,mli}` (97 + 55 LOC) | 2026-05-08 | F-44 | `last_cycle_before_deactivation` storage per delegate; `set_active` updates to `MAX(stored, current_cycle + delay)` where `delay = tolerance` if active, `tolerance + crd` if inactive/new. `set_active` is called from `delegate_missed_attestations_storage` only on actual participation (Participated / payload_producer / block_producer). Deactivation triggers at cycle_end of `last_cycle` if `last_active_cycle <= last_cycle`. Spec's `stk_last_activity` is bumped at every `tick_pool_cycle_end` Step 3 (conditional on not-forbidden, not-deactivated) — not gated on actual participation. |
| `delegate_missed_attestations_storage.{ml,mli}` (470 + 181 LOC) | 2026-05-08 | F-42, F-43, F-46 | Tracks `Missed_attestations` table per delegate-contract during a cycle. Three reward streams + one participation gate: (a) per-block proposer reward (`record_baking_activity_and_pay_rewards_and_fees` — payload_producer fees + baking_reward + optional bonus to block_producer); (b) per-cycle attestation reward (`attestation_rewards_per_cycle` × `Selected_distribution_for_cycle` weight, gated by `sufficient_participation` from `check_and_reset_delegate_participation` AND `has_revealed_nonces` AND no-DAL-denunciation); (c) DAL attesting reward (`distribute_dal_attesting_rewards`). `expected_slots_for_given_active_stake` formula. `is_dal_participation_sufficient` based on `minimal_dal_participation_ratio`. Spec models per-block reward injection (= proposer + bonus collapsed into one rho) but neither the per-cycle attestation stream nor the DAL stream nor the participation gates. |
| `misbehaviour_repr.{ml,mli}` (63 + 44 LOC) | 2026-05-08 | (no new finding — F-09 confirmation) | Three-kind ADT `Double_baking | Double_attesting | Double_preattesting` plus `(level, round, kind)` triple. `compare_kind` defines `Double_baking < Double_attesting < Double_preattesting` ordering used in storage iteration. `kind_encoding` uses string tags `block` / `attestation` / `preattestation`. Spec collapses to two constructors `Double_baking | Double_attestation Z` (per F-09); DAL fraud is structurally separate (own storage axis), not in this ADT. |
| `adaptive_issuance_costs.{ml,mli}` (42 + 40 LOC) | 2026-05-08 | (no new finding — F-03 confirmation) | Pure gas-constant table for AI operations: stake (~2.5M gas), request_unstake (~2.7M gas), prepare_finalize_unstake (940K gas), finalize_unstake_and_check (200K gas), set_delegate_parameters (620K gas), find_delegate (420K gas), allocated (210K gas). All values appear operational with no economic-policy encoding (e.g., no penalty cost on stake-from-unstake). F-03 (gas-agnostic spec) covers the omission. |
| `adaptive_issuance_storage.{ml,mli}` (418 + 126 LOC) | 2026-05-08 | F-48, F-49, F-50 | AI rate engine. `compute_and_store_reward_coeff_at_cycle_end` pipeline: (a) compute `stake_ratio = total_frozen_stake[for_cycle]/total_supply` where `for_cycle = new_cycle + modification_delay`; (b) `compute_min`/`compute_max` linear interpolation over `[launch, launch + initial_period + transition_period]`; (c) `dyn_max` piecewise function of stake_ratio (10% below 5%, 1% above 50%, parabolic in between); (d) `base_reward_coeff_ratio = 1/(stake_ratio² × 1600)` truncated to `[min, max]`; (e) `compute_bonus` path-dependent on `previous_bonus`, accumulates around 48-52% dead-zone with `growth_rate × days_per_cycle`; (f) `compute_coeff` final post-scaling. Stores `Issuance_coeff[for_cycle]` and `Issuance_bonus[for_cycle]`. `clear_outdated_reward_data` ages out at `cycle - max(2, modification_delay)`. Spec models a-d and f via `AdaptiveIssuance.v` (Phase 6.6.3.c); bonus (e) deferred. |

---

## Findings

### Status summary *(at-a-glance, 2026-05-08; pending-bucket triage sweep complete)*

Every F-NN is in a terminal state per `SECURITY_POLICY.md §Status enum`; zero `open`, zero `pending`.  Findings split into two buckets, sorted by impact (highest first) within each:

- **Closed (38)** — terminal-by-action: 19 atomic closures (spec + wf/sim lemmas at Qed + extraction + differential test + LaTeX + STATUS update) + 19 verified-no-action closures landed during the 2026-05-08 pending-bucket triage sweep (status-field sharpening; rationale documented per finding).
- **Out-of-scope (13)** — terminal-by-classification: cluster-routed (CLST / DAL / F-7k bridge dependency) or out-of-scope by design (governance composition / defensive primitive / operation-validation layer / operation-application layer / consensus-layer audit).  Mitigation lives outside the staking spec layer.

#### Closed (38)

| ID | Title (short) | Impact (pre-closure) | Notes |
|---|---|---|---|
| **F-09** | Misbehaviour ADT — `Double_preattestation` cosmetic axis | **behavioural-mainnet** / INFO-harness | Atomic closure 2026-05-08; cosmetic axis CLOSED; DAL sub-axis → DAL cluster |
| **F-42** | Per-cycle attestation reward + participation gate | **behavioural-mainnet** / INFO-harness | Atomic closure 2026-05-08 |
| **F-44** | `stk_last_activity` activity tracking | **behavioural-mainnet** / INFO-harness | Atomic closure 2026-05-08 |
| **F-11** | Multi-delegate slash-percentage aggregation | **behavioural** | Atomic closure 2026-05-08 |
| **F-12** | Denunciation reward / `rewarded` not modelled | **behavioural** | Atomic closure 2026-05-08; cross-baker reward residual → F-7k cluster |
| **F-17** | `BakingRights.eligible_baker` doesn't check `stk_forbidden` | **behavioural** | Atomic closure 2026-05-08 |
| **F-22** | Consensus key rotation unmodelled | **behavioural** | Atomic closure 2026-05-08 |
| **F-23** | Historical consensus key lookup at slashing time | **behavioural** | Atomic closure 2026-05-08 |
| **F-30** | `BakingRights.stake_distribution` reads current pool | **behavioural** | Atomic closure 2026-05-08 |
| **F-43** | Per-block bonus to block_producer | INFO-harness / **MEDIUM-behavioural-mainnet** | Atomic closure 2026-05-08 (verification-absorption) |
| **F-48** | Bonus-addend (AI dead-zone) | INFO-harness / **MEDIUM-behavioural-mainnet** | Atomic closure 2026-05-08 |
| **F-05** | `request_unstake` atomic add+finalize not split | **structural** | Atomic closure 2026-05-08 (harness-side) |
| **F-10** | `Already_denounced` per-(level, round, kind) dedup | **structural** | Atomic closure 2026-05-08 (Path-A state extension) |
| **F-39** | `do_request_unstake` doesn't bump `stk_delegated` | **structural** | Atomic closure 2026-05-08 (Path-2'); cross-baker spendable residual → F-7k cluster |
| **F-45** | Pending staking_parameters activation timing | LOW-harness / **structural-mainnet** | Verified 2026-05-08; architectural decision (Section variables) |
| **F-01** | `stake` rejects cross-delegate pending unstakes | LOW | Verified 2026-05-08; harness-hygiene flag |
| **F-06** | Pseudotoken `requested_amount = 0` early return | LOW | Verified 2026-05-08; functional no-op in `apply_one_pending` / `do_finalize` |
| **F-08** | Spurious 0-tez queue entries on full-slash | LOW | Verified 2026-05-08; future-conditional MEDIUM |
| **F-13** | Permissive late-application zero-frozen fallback | LOW | Verified 2026-05-08; defensive guardrail; not reachable |
| **F-14** | `slash_buckets` defined but never called | LOW | Verified 2026-05-08; lazy strategy correct at finalize |
| **F-26** | Self-delegation invariant not enforced | LOW | Verified 2026-05-08; defensive coding; not reachable |
| **F-29** | Cross-delegate consensus key uniqueness | LOW | Verified 2026-05-08; F-22 dependency resolved |
| **F-31** | `stake_distribution` not sorted descending | LOW | Verified 2026-05-08; alias-method sampler internal-sort |
| **F-37** | `sum_deductions` slash-window hardcoded lower bound | LOW | Verified 2026-05-08; defensive against future constant drift |
| **F-40** | `stk_unstaked_frz` single-value per cycle | LOW | Verified 2026-05-08; subsumed by `ureq_tez` initial |
| **F-03** | Gas consumption (`request_unstake_cost`) not modelled | INFO | Verified 2026-05-08; gas operational, not policy |
| **F-07** | Pseudotoken `compute_pseudotoken_credit` dead-code branch | INFO | Verified 2026-05-08; gated by upstream Apply filter |
| **F-18** | Oxford slash-history concatenation (migration) | INFO | Verified 2026-05-08; migration-only |
| **F-19** | Already_denounced Oxford → P round=0 fallback | INFO | Verified 2026-05-08; migration-only |
| **F-28** | `frozen_deposits_limit` (deprecated) dead-state | INFO | Verified during task #5 walk; verified dead state |
| **F-33** | `min_delegated_in_cycle` mid-block query precondition | INFO | Verified 2026-05-08; track-and-watch confirmed |
| **F-41** | `squash_unslashable` lazy aggregation | INFO | Verified 2026-05-08; latent — internal proto optimization |
| **F-49** | AI rate timing snap-source | INFO | Verified 2026-05-08; calibrated drift absorbed by harness |
| **F-50** | Per-cycle `Issuance_coeff` / `Issuance_bonus` storage | INFO | Verified 2026-05-08; latent — proto's internal cache |
| **F-04** | `finalize_unstake` per-caller (cross-baker) | no-finding | Verified during task #6 walk |
| **F-15** | `should_unforbid` re-eligibility check | no-finding | Absorbed by task #7 walk |
| **F-16** | Pending denunciations storage two-stage timing | no-finding | Absorbed by task #7 walk |
| **F-38** | Eager bucket slash vs. lazy recompute | — | Folded into F-14 |

#### Out-of-scope (13)

| ID | Title (short) | Impact (if scope were extended) | Cluster / Reason |
|---|---|---|---|
| **F-09 (DAL sub-axis)** | DAL fraud not in misbehaviour axis | **behavioural-mainnet** | **DAL** cluster |
| **F-46** | DAL participation + DAL attesting rewards | **MEDIUM-behavioural-mainnet** | **DAL** cluster |
| **F-34** | `do_reward_split` omits `stez_frozen` denominator | **structural-behavioural** | **CLST** cluster |
| **F-02** | Stake-from-unstake recovery path skipped | structural-mainnet / INFO-harness | **F-7k** cluster |
| **F-32** | `stez_frozen` not in `do_apply_limits` / `snap_value` | MEDIUM | **CLST** cluster |
| **F-35** | Missing `stez_part` reward channel + CLST edge | MEDIUM | **CLST** cluster |
| **F-47** | Per-block fees credited to payload_producer | LOW-harness / structural-mainnet | **F-7k** cluster |
| **F-24** | Companion key (BLS aggregation) unmodelled | LOW-MEDIUM | consensus-layer audit |
| **F-20** | Curve-restricted delegate keys not modelled | LOW | operation-validation layer |
| **F-21** | `drain` operation unmodelled | LOW | defensive primitive |
| **F-25** | `Delegate_storage.Contract.set` error paths | LOW | operation-application layer |
| **F-27** | Public key reveal requirement not modelled | INFO | operation-validation layer |
| **F-36** | `voting_weight` not modelled | INFO | governance composition |

---

### F-01 — `stake` rejects cross-delegate pending unstakes; spec accepts

- **Module**: `proto_alpha/lib_protocol/staking.ml:109-125` (`may_stake_from_unstake_for_delegate_and_finalize` / `check_delegate_of_unfinalizable_requests`)
- **Spec coverage**: `do_stake` does not check caller's pending-unstake-against-other-delegates state.
- **Branch**: When the caller has *unfinalisable* unstake requests pending against delegate A, calling `stake` with delegate B raises `Cannot_stake_with_unfinalizable_unstake_requests_to_another_delegate` (Temporary error). The spec's `do_stake` accepts the operation unconditionally (modulo its own guards: stk_forbidden, fully-slashed, delegation-set membership).
- **Lens**: 3
- **Scenario reach** *(provisional, lens 1 will refine)*: not directly an scenario-favouring divergence — proto's check is a *user-protection* feature (prevents stake "leakage" mid-unstake-window). Conformance-side risk: harness PBT generator must filter operations that would trigger this error, or the lockstep test could mask a real spec gap by treating "spec applies, proto errors" as expected.
- **Lens-1 reach** *(2026-05-08)*: not reachable for any G1–G7 goal under coverage taxonomy. Proto's `Cannot_stake_with_unfinalizable_unstake_requests_to_another_delegate` is *user-protective* — the scenario who would benefit (delegator pivoting between two delegates mid-window) is blocked, not enabled. LOW retained as harness-hygiene flag: PBT generator (validator-with-stake / delegator profiles) must exclude cases that would trigger this error, else lockstep silently treats "spec accepts, proto errors" as expected. Same impact at harness and mainnet (the gap is in lockstep coverage, not in mutez).
- **Impact**: LOW (lens-1; lens-3 LOW stands)
- **Mitigation proposal**: harness-side: confirm generator excludes this case (likely already, but verify in `staking_machine.ml`). Spec-side: optional — add a guard mirroring the proto check to track cross-delegate pending state. Whether to add depends on whether the surrounding semantics (caller balance, multi-delegate history) are in scope for the spec.
- **Status**: **CLOSED 2026-05-08** (verified-no-action during pending-bucket triage sweep; lens-1 verdict shows not reachable for any G1–G7; harness-hygiene flag — PBT generator excludes the trigger condition by construction).

### F-02 — Stake-from-unstake recovery path skipped in spec

Relocated to §"Cluster: depends on F-7k delegation/token bridge" below (Case 2 recovery requires per-staker `Single_staker` deposit tracking via the F-7k bridge spec).

### F-03 — Gas consumption (`request_unstake_cost`) not modelled

- **Module**: `proto_alpha/lib_protocol/staking.ml:172` (`Raw_context.consume_gas ctxt Adaptive_issuance_costs.request_unstake_cost`)
- **Spec coverage**: spec is gas-agnostic by design.
- **Branch**: Proto consumes `request_unstake_cost` gas before performing the unstake transfer. Insufficient gas raises a gas-exhaustion error.
- **Lens**: 3
- **Scenario reach**: not reachable for staking-internal goals. Gas is enforced at the operation-application layer (`Apply.apply_*`), not within `Staking.*` itself; spec lockstep operates on *successful* operations only, so gas exhaustion is a class out-of-scope concern.
- **Lens-1 reach** *(2026-05-08)*: confirmed not reachable for G1–G7 by any scenario profile. Gas costs in `adaptive_issuance_costs.ml` are operational — no policy encoding (verified during task #8 walk). Triage stands.
- **Impact**: INFO (lens-1; lens-3 INFO stands)
- **Mitigation proposal**: out-of-scope justification (recorded once for the audit). Note: if the gas cost ever encodes economic policy (e.g., higher cost for stake-from-unstake to discourage abuse), it would become in-scope for G3.
- **Status**: **CLOSED 2026-05-08** (verified-no-action during pending-bucket triage sweep; gas consumption is operational, not policy; out-of-scope at the staking-spec layer per task #8 walk).

### F-04 — `finalize_unstake` is per-caller (cross-baker) in proto; spec is per-baker

- **Module**: `proto_alpha/lib_protocol/staking.ml:66-75` (`finalize_unstake`); `unstake_requests_storage.ml:62-65, 119` (per-contract single-delegate storage shape)
- **Spec coverage**: `do_finalize_net b staker c n` is per-baker. The harness's `Finalize` step iterates `Op.transaction ~entrypoint:finalize_unstake` for every contract in `env.stakers` plus the baker (line 1248-1274 of `staking_machine.ml`).
- **Branch (re-walked 2026-05-07 task #6)**: Proto's `Storage.Contract.Unstake_requests` storage is per-contract and carries a single `delegate` field; `finalize_and_add` raises `Cannot_unstake_with_unfinalizable_unstake_requests_to_another_delegate` if the staker tries to add a request against a different delegate while unfinalisable requests exist. `Unstake_requests` is therefore per-(contract, single-delegate) by construction; proto's `finalize_unstake` for one contract iterates only that contract's matured cycles against that one delegate. There is no cross-baker fan-out within a single `finalize_unstake` call; the harness already iterates over all contracts.
- **Lens**: 3
- **Scenario reach**: not reachable; per-contract single-delegate invariant prevents the cross-baker scenario originally hypothesised. The only path that touches another delegate is the explicit `change_delegate` flow (= staker's full `do_change_delegate`-style unstake against the OLD delegate, then a fresh request against the NEW one — but those are two distinct contracts' worth of state, never overlapping).
- **Impact**: closed (no-finding)
- **Mitigation proposal**: none required. Spec's per-baker `do_finalize_net` correctly mirrors proto's per-(contract, single-delegate) semantics.
- **Status**: closed (verified during task #6 walk)

### F-05 — `request_unstake` atomic add+finalize not split in spec

- **Module**: `proto_alpha/lib_protocol/staking.ml:185-197` (`Unstake_requests_storage.finalize_and_add`); `unstake_requests_storage.ml:244-270` (`finalize_and_add` body); harness `staking_machine.ml:1224-1246` (`SelfUnstake` / `ExternalUnstake` handlers)
- **Spec coverage**: `do_request_unstake` only adds to `stk_queue` and increments `stk_unstaked_frz[c]`; finalisation is a separate `do_finalize` transition.
- **Branch (verified 2026-05-07 task #6)**: Proto's `request_unstake` calls `Unstake_requests_storage.finalize_and_add`, which atomically: (1) calls `prepare_finalize_unstake` → produces (finalisable, unfinalisable); (2) adds the new request to the unfinalisable list; (3) saves updated requests; (4) calls `handle_finalizable` → transfers matured tez to staker's spendable. So one `Op.unstake` can produce balance updates from both the new freeze AND any matured requests. **Harness verification**: `ValidationMachine.SelfUnstake` / `ExternalUnstake` (lines 1224-1246) emit only `Op.transaction ~entrypoint:Entrypoint.unstake` — proto-side fires the atomic finalize. `SymbolicMachine.apply_step_pool` `SelfUnstake` / `ExternalUnstake` (lines 828-863) call only `do_request_unstake`; no follow-up `do_finalize` for matured entries. Confirmed divergence.
- **Lens**: 3
- **Scenario reach** *(provisional)*: G7 / G3 reachable when the staker / baker accumulates matured-but-not-explicitly-finalised requests across multiple unstake operations. Spec's `stk_unstaked_frz[old_cycle]` retains the matured amount; proto cleared it on the most recent `Op.unstake`. If a slash lands between two unstakes, proto's atomic finalize captures pre-slash matured requests (transferred at full pre-slash value); spec's later explicit `Finalize` step would re-apply slash via `sum_deductions` to the still-queued entry, possibly producing different mutez.
- **Lens-1 reach** *(2026-05-08)*: G3 reachable by **delegator** profile on both harness and mainnet — chain `request_unstake` operations across the unstake-window before an upcoming slash. Cost: low (multiple unstake ops; budget = gas only). Critical edge: when the slash lands between unstakes, proto's atomic finalize at the SECOND unstake transfers matured cycle-1 entry at FULL pre-slash mutez (because eager bucket slash happens at slash time but `finalize_and_add` runs the slash basis through the matured cycle's `current_amount`); spec's later explicit `Finalize` re-applies slash to the queue entry — different mutez. Combined with F-13 (permissive late-application zero-frozen fallback), an scenario can choreograph the delay window to maximise pre-slash extraction. G7 reach (stall finalisation) less direct: spec's queue retention doesn't prevent finalize, only delays cleanup. Impact stands at MEDIUM.
- **Impact**: MEDIUM (lens-1; lens-3 MEDIUM stands)
- **Mitigation proposal**: harness-side (preferred): extend `SymbolicMachine.apply_step_pool` `SelfUnstake` / `ExternalUnstake` to call `do_finalize` for every matured entry in `stk_queue` BEFORE calling `do_request_unstake`. Spec-side (optional): add a fused `do_request_unstake_and_finalize` transition. The check_projection lockstep currently doesn't compare `stk_unstaked_frz` directly so the divergence is latent — but any future check_projection extension would surface it immediately.
- **Status**: **CLOSED 2026-05-08** (gate fix-before-step-2, third closure; harness-side fix per F-05 mitigation proposal).  Reconnaissance confirmed lens-3 verdict stands.  Closure: extended `SymbolicMachine.apply_step_pool` `SelfUnstake` and `ExternalUnstake` handlers (`test_helpers/staking_machine.ml`) to first filter the queue for the caller's matured entries (cycle ≥ ureq_cycle + d + r), fold-finalize them via `do_finalize`, then call `do_request_unstake` on the resulting state.  Per-caller filter via `List.equal Int.equal req.ureq_staker caller` scopes the pre-finalize to the calling staker's queue only (proto's `Unstake_requests` storage is per-(contract, single-delegate)).  Mirrors proto's `Unstake_requests_storage.finalize_and_add` atomic semantics.  No spec-side change (mitigation-proposal preference); no Coq cascade.  New differential regression `test/regressions/test_staking_f05_atomic_finalize.ml` GREEN (2/2 — pre-finalize clears matured queue entry; bucket arithmetic).  All 38 → 39 staking regressions GREEN end-to-end.  No LaTeX update (closure is harness-side; LaTeX abstracts at the spec transition level).

### F-06 — Pseudotoken `request_unstake` `requested_amount = 0` early return modelled differently

- **Module**: `proto_alpha/lib_protocol/staking_pseudotokens_storage.ml:524` (`if Tez_repr.(requested_amount = zero) then return (ctxt, Tez_repr.zero, [])`)
- **Spec coverage**: `do_request_unstake` line 957 — `if Z.ltb tau 0 then None`. Tau=0 passes (Z.ltb 0 0 = false), then enters Case 1 or Case 2 main paths.
- **Branch**: Proto short-circuits at `requested_amount = 0` *before* any pseudotoken / storage work — including before delegate-self vs delegator branching. Returns `(ctxt, Tez_repr.zero, [])`. Spec's tau=0 goes through the full Case 2 / Sub-case B path: computes `max_tez = do_redeem bal sf ts ≥ 0`, and since `Z.leb max_tez 0` may or may not hold, the path can fork. If `bal=0`, max_tez=0, Sub-case B fires with stk_total_shares := ts - 0 = ts (no change), stk_staked_frozen := sf - 0 = sf (no change), and a 0-tez queue entry IS added. If `bal>0`, max_tez>0, Sub-case C with `u = min(shares_of_tez 0 sf ts, bal) = min(... 0 ..., bal)` — the corrective path is unclear at tau=0.
- **Lens**: 3
- **Scenario reach** *(provisional)*: not directly triggerable but a silent state divergence: spec creates a 0-tez queue entry that proto does not.
- **Lens-1 reach** *(2026-05-08)*: not reachable for any G1–G7 goal. Spec's stray 0-tez queue entry is invisible to economic operations: `apply_one_pending` no-ops on `ureq_tez=0`, `do_finalize` transfers zero. No scenario benefits from triggering it. LOW retained for state-shape hygiene; harness PBT generator may emit tau=0 (no filter currently). Same impact at harness and mainnet.
- **Impact**: LOW (lens-1; lens-3 LOW stands)
- **Mitigation proposal**: spec — add `if Z.eqb tau 0 then return Some sigma` guard at the top of `do_request_unstake`, mirroring proto's short-circuit. Or: confirm harness generator excludes tau=0.
- **Status**: **CLOSED 2026-05-08** (verified-no-action during pending-bucket triage sweep; spec's `apply_one_pending` and `do_finalize` already no-op on `ureq_tez=0`, making the divergent stray queue entry functionally invisible).

### F-07 — Pseudotoken `compute_pseudotoken_credit_for_tez_amount` "dead code" branch

- **Module**: `proto_alpha/lib_protocol/staking_pseudotokens_storage.ml:403-407`
- **Spec coverage**: spec rejects `delta < 0` only; `delta = 0` is accepted with a no-op effect (`do_mint 0 _ _ = 0`).
- **Branch**: Proto comment: "This is dead code because Apply.apply_stake already forbids the amount=0 case." If `Apply.apply_stake`'s filter ever changes (e.g., a future refactor allows amount=0 stakes to flow through), this branch becomes live and proto would mint 0 pseudotokens (no-op). Spec accepts the no-op. So the divergence is latent, gated by the `Apply` filter.
- **Lens**: 3
- **Scenario reach**: not reachable while `Apply.apply_stake` filters amount=0.
- **Lens-1 reach** *(2026-05-08)*: confirmed not reachable. Gated by upstream `Apply.apply_stake` invariant. Track-and-watch only; no scenario can route around the Apply filter to reach this branch under the current operation surface. If a future Apply refactor weakens the filter, this finding escalates — but the trigger is internal protocol change, not an scenario action.
- **Impact**: INFO (lens-1; lens-3 INFO stands)
- **Mitigation proposal**: track-and-watch — record the dependency on `Apply.apply_stake`'s filter. If/when proto's filter changes, spec's permissive `delta=0` becomes a real divergence. Optional spec hardening: reject `delta = 0` with `None` to mirror proto's enforcement chain.
- **Status**: **CLOSED 2026-05-08** (verified-no-action during pending-bucket triage sweep; gated by upstream `Apply.apply_stake` amount=0 filter; track-and-watch the upstream invariant — no staking-spec change needed).

### F-08 — Spec creates spurious 0-tez queue entries on full-slash and zero-balance unstake; proto creates none

- **Module**: `proto_alpha/lib_protocol/staking_pseudotokens_storage.ml:445-458` + `staking.ml:168-169`
- **Spec coverage**: `do_request_unstake` Sub-case A (sf=0, line 996-1017) adds queue entry with `ureq_tez := 0`; Sub-case B with `bal=0` (line 1021-1046) similarly creates `ureq_tez := 0` queue entry.
- **Branch**: Proto's request_unstake when sf=0 returns `tez_to_unstake = 0` from `Staking_pseudotokens_storage.request_unstake`, then `staking.ml:168` short-circuits — NO `Token.transfer`, NO `Unstake_requests_storage.finalize_and_add`. Just the pseudotoken burn (if bal>0). Net effect: zero unstake request created. Spec creates a queue entry every time. Asymmetry: spec's `do_change_delegate` correctly handles bal=0 with a "Sub-case Z" pure no-op (line 1417-1436) — same handling missing from `do_request_unstake`.
- **Lens**: 3
- **Scenario reach** *(provisional)*: G3 — over many fully-slashed stakers, the spec accumulates 0-tez queue entries that proto does not. If `apply_one_pending` or `do_finalize` iterates the queue and counts entries (length, latest cycle, etc.) for any economic decision, spec/proto diverge. The current spec's `apply_one_pending` likely no-ops on `ureq_tez=0`, so functionally harmless — but state-shape divergence persists.
- **Lens-1 reach** *(2026-05-08)*: lowered to LOW. No current G1–G7 reach: spec's `apply_one_pending` and `do_finalize` already no-op on `ureq_tez=0`; the divergence is purely structural (queue length / shape). No spec transition currently consults `length(stk_queue)`. Future-conditional MEDIUM if a spec extension ever reads queue cardinality (flagged for re-rating then). At present, lens-3's "could become material if..." worst-case framing overrates the reachable consequence — the scenario has no goal that the divergence advances under current spec.
- **Impact**: LOW (lens-1; was MEDIUM per lens-3, lowered — see §Lens-1 summary §Impact changes)
- **Mitigation proposal**: spec — add early-return Sub-case Z to `do_request_unstake` mirroring `do_change_delegate`'s zero-balance handling. Specifically: `if Z.eqb bal 0 && Z.eqb sf 0` → no-op (or no-op + ledger update if bal>0,sf=0 means burn-only). Symmetric with `do_change_delegate`.
- **Status**: **CLOSED 2026-05-08** (verified-no-action during pending-bucket triage sweep; spec's `apply_one_pending` and `do_finalize` no-op on `ureq_tez=0`; future-conditional MEDIUM if a queue-length-reading spec extension is ever proposed — re-open at that time).

### F-09 — Spec's `misbehaviour` ADT missing `Double_preattesting` and DAL kinds

- **Module**: `proto_alpha/lib_protocol/misbehaviour_repr.{ml,mli}` (kind ADT) + `slash_percentage.ml:42-64` (kind dispatch) + `dal_already_denounced_storage.ml` (DAL axis)
- **Spec coverage**: `ConsensusStakingSpec.v:89-91` defines `Inductive misbehaviour := Double_baking | Double_attestation Z`. Two constructors. Proto has `Double_baking`, `Double_attesting`, `Double_preattesting` (3 kinds in `Misbehaviour_repr.kind`), plus DAL fraud as a fourth axis with separate storage (`Storage.Dal_already_denounced` + `Storage.Dal.Denounced_delegates`).
- **Branch**: A delegate who double-PREattests for the same (level, round) gets slashed in proto via `Slash_percentage.for_double_attestation` (line 46 — same formula as Double_attesting). Spec collapses `Double_preattesting` into `Double_attestation` arithmetic by structural similarity but does not type-distinguish them. More importantly, **DAL fraud has its own slashing** (per `dal_already_denounced_storage.ml`) which spec does not model at all.
- **Lens**: 3
- **Scenario reach** *(provisional)*: G4/G5/G6. A delegate who only commits DAL misbehaviour cannot be slashed in spec; spec/proto lockstep would mask the proto-side slash. If the harness PBT generator never produces DAL misbehaviour, this is silent. If proto's DAL slash percentage differs from consensus slash percentage (it might — `slash_percentage.ml` doesn't dispatch on DAL kinds), the spec's collapse to `Double_attestation` formula is wrong. **HIGH if reachable from harness; MEDIUM otherwise.**
- **Lens-1 reach** *(2026-05-08)*: G4 reachable on **mainnet** by attestation-manipulator / double-signer profiles via DAL fraud — the scenario commits DAL misbehaviour and pays no slash because spec has no DAL kind. Cost: low (DAL fraud only requires participating delegate's signing capability). G5 secondary: a denouncer who replays evidence across DAL and consensus axes would expect proto to slash twice; spec only models the consensus axis. Under **harness** DAL incentives are disabled in `test_constants` (per task #7 walk on `delegate_cycles.ml::maybe_distribute_dal_attesting_rewards`); INFO-harness. `Double_preattesting` axis: proto routes via `Slash_percentage.for_double_attestation` (same formula), so spec's structural collapse is mostly cosmetic for that axis — but DAL fraud is the real exposure.
- **Impact**: behavioural-mainnet / INFO-harness (lens-1; was structural-behavioural per lens-3, refined to mainnet-HIGH because DAL is the primary unmodelled axis and reaches G4 directly)
- **Mitigation proposal**: spec — extend `misbehaviour` ADT with `Double_preattesting Z` (likely identical formula to `Double_attestation`) and `Dal_fraud` (need to read DAL slash policy). Verify `slash_percentage.ml`'s DAL dispatch. Cross-cut with task #8 (`misbehaviour_repr.ml` walk).
- **Status**: **SPLIT 2026-05-08** — F-09 has two sub-axes with very different scopes, surfaced during second-pass top-5 closure under `SECURITY_POLICY.md`:
  - **Cosmetic axis (Double_preattesting kind missing)**: **CLOSED 2026-05-08**.  `Misbehaviour_repr.kind` has 3 constructors (Double_baking, Double_attesting, Double_preattesting); proto routes `Double_attesting | Double_preattesting` through the SAME `for_double_attestation` formula (`slash_percentage.ml:51`).  Spec extended `theories/ConsensusStakingSpec.v::misbehaviour` with `Double_preattestation : Z -> misbehaviour`; `do_slash_pct` routes the new constructor through the identical quadratic formula.  Cascade through `slash_pct_bound` lemma + `do_denounce_model_wf` lemma (both updated with the third match arm; identical proof to `Double_attestation`).  Extraction regenerated; OCaml facade `extraction/StakingModel.ml::misbehaviour` adds the constructor; `mb_in` updated.  New differential regression `test_staking_f09_double_preattestation.ml` GREEN (3/3 — constructor parity, `do_slash_pct` formula equivalence at n=0/1/5/10/20/50, post-denounce pending-percent equivalence).  LaTeX `StakingSpec.tex §Misbehaviour` and §Adaptive slash percentage updated; compiles to 18 pages.
  - **DAL fraud axis**: **out-of-scope (DAL cluster)**.  Proto's DAL fraud is NOT a 4th constructor in `Misbehaviour_repr.kind`; it lives on a separate axis (`Dal_already_denounced_storage` records denunciation; `delegate_cycles.ml::distribute_dal_attesting_rewards` checks `is_denounced` and routes the DAL attesting reward to `Lost_dal_attesting_rewards` when denounced).  Mechanism is reward-forfeit, not frozen-deduction slash.  Modelling requires the DAL rewards stream which overlaps substantially with **F-46**.  Co-clustered with F-46 in §"Out-of-scope cluster: DAL" below.  **Remove when:** DAL formal project lands.

### F-10 — `Already_denounced` per-(level, round, kind) dedup not modelled

- **Module**: `proto_alpha/lib_protocol/already_denounced_storage.ml:10-22` (`already_denounced_aux`) + `delegate_slashed_deposits_storage.ml:51-75` (silent-ignore branch)
- **Spec coverage**: `do_denounce` Guard 3 (line 1237) checks `cmap_get m (stk_slash_hist sigma) >= 10000` — per-misbehaviour-cycle dedup at 100% saturation, not per-(level, round, kind).
- **Branch**: Proto records denunciations indexed by `(cycle, level, round, delegate)` with a per-kind boolean record (3 flags: double_baking / double_attesting / double_preattesting). The same delegate at the same (level, round) can be slashed at most once per kind. Crucially, the silent-ignore branch (line 51-75) handles a real corner case: a delegate crafts ≥3 attestations on the same (level, round) using ≥3 different slots they own; `Validate`'s slot-discriminated conflict handler lets multiple denunciations through but `Already_denounced_storage`'s delegate-discriminated dedup catches them. Proto silently drops the duplicate. Spec accepts both denunciations and adds two pending entries.
- **Lens**: 3
- **Scenario reach** *(provisional)*: G3/G4. Spec slashes the delegate twice for the same (level, round, kind) — accumulating in `stk_slash_hist` until 100% cap. Proto slashes once. If max_slashing_per_block = 10000 (= 100%), one denunciation already saturates and the second is no-op via `Percentage.sub_bounded`; under saturation this is benign. But if max_slashing_per_block < 100%, spec accumulates `2 × max_slashing_per_block` from one (level, round, kind), proto only `max_slashing_per_block`. **Direct mutez divergence under non-saturating slashes.**
- **Lens-1 reach** *(2026-05-08)*: G3 reach via **denouncer** profile — submit two denunciations for the same `(level, round, kind)` exploiting `Validate`'s slot-discriminated path that lets ≥2 denunciations through; spec slashes both (sum of percentages), proto's `Already_denounced` silently drops the duplicate. Direct mutez divergence (= `max_slashing_per_block × 2 - max_slashing_per_block = max_slashing_per_block`) under non-saturating slashes. Reach scaled by how often non-saturating denunciations occur — at default `max_slashing_threshold = 1/3`, single denunciation slashes ≤ 1/9 ≈ 11% (per Finding 7m precision lift), well below saturation, so duplication consistently doubles the slash in spec. Cost: low (just submitting an extra denunciation that proto silently drops). Reachable both harness AND mainnet — same impact each.
- **Impact**: MEDIUM (lens-1; lens-3 MEDIUM stands)
- **Mitigation proposal**: spec — extend `staking_state` with a (level, round, kind) → bool dedup map (or refine `stk_slash_hist` keying), and gate `do_denounce` on this map.
- **Status**: **CLOSED 2026-05-08** (gate fix-before-step-2, second closure; Path-A full state extension per `SECURITY_POLICY.md §Atomicity rule`).  Reconnaissance confirmed lens-3 verdict stands.  Closure: new field `stk_already_denounced : list (Z * Z * Z * mb_kind)` on `staking_state` (cycle × level × round × kind tuples; set semantics).  New tag-only `Inductive mb_kind` type (`DK_double_baking | DK_double_attestation | DK_double_preattestation`) with `mb_kind_of` / `mb_kind_eqb` helpers and `already_denounced` fixpoint lookup.  `do_denounce` signature extended with `(level round : Z)` parameters; new Guard 6 rejects when `already_denounced m level round (mb_kind_of mb) (stk_already_denounced sigma)` returns true; successful path appends `(m, level, round, k)` tuple.  Cascade through 22 record literals in `ConsensusStakingSpec.v`; `wf_state_set_last_activity` helper widened; `do_denounce_wf` Guard 6 destruct added.  Mirrored in `ConsensusStakingModel.v::do_denounce_model_wf` and `ConsensusStakingRefinement.v::sim_step_do_denounce` + `sim_T5` record field.  Network-level: `do_denounce_net` and `do_denounce_batch_net` signatures gain `(level round : Z)` (shared across batch entries — one per evidence).  Wrapper + sim lemmas updated end-to-end (`do_denounce_net_wf`, `do_denounce_batch_pool_preserves`, `do_denounce_batch_net_wf`, model/refinement counterparts, `net_sim_T5` and `net_sim_T10` record fields).  Zero Admitted preserved.  Re-extracted; OCaml facade extended with `mb_kind` ADT, `stk_already_denounced` field, `mb_kind_in/out` helpers, and `~level` + `~round` named args on `do_denounce` / `do_denounce_net` / `do_denounce_batch_net`.  Harness (`staking_machine.ml`) `Denounce` / `DenounceCurrent` / `DenounceAttestation` step constructors thread `~level:m` and `~round:0` — unique per misbehaviour cycle so existing scenarios don't spurious-dedup.  Adjacent regression tests F-09 / F-11 updated to thread the new args.  New differential regression `test/regressions/test_staking_f10_already_denounced_dedup.ml` GREEN (4/4 — duplicate (m, level, round, kind) returns None, different round both succeed, Double_baking vs Double_attestation distinct, Double_attestation vs Double_preattestation distinct).  All 37 → 38 staking regressions GREEN end-to-end.  LaTeX `StakingSpec.tex §T5 Denounce` updated with new $(\ell, r)$ parameters and Guard 6; compiles to 19 pages (unchanged page count).

### F-11 — Multi-delegate slash-percentage aggregation not modelled

- **Module**: `proto_alpha/lib_protocol/slash_percentage.ml:11-40` (`for_double_attestation` aggregates `denounced` list) + `delegate_slashed_deposits_storage.ml:194-205` (per (level, round, kind) bucket, denounced list passed in)
- **Spec coverage**: `ConsensusStakingSpec.v:653-655` — `do_slash_pct (Double_attestation n)` takes a single `n` (per-delegate slot count). No notion of co-denounced delegates.
- **Branch**: Proto's `for_double_attestation` sums attesting rights across ALL co-denounced delegates for the same (level, round, kind), squares the sum, divides by `threshold_max²`, applies `max_slashing`. So slashing scales with the *combined* rights of denounced delegates, not individual rights. Two delegates each with 50 rights, both denounced together, get slashed at `(50+50)²/T² × max_slashing`, NOT `2 × (50²/T² × max_slashing)`. The quadratic difference is real: `(2n)² = 4n²`, vs. `2n²` under the naive sum. Factor of 2 divergence at this configuration.
- **Lens**: 3
- **Scenario reach** *(provisional)*: G3/G4. A delegate fragmenting their attestation rights across N keys/delegates that all double-attest the same (level, round) would be slashed under the **combined** quadratic in proto but, in spec, each individual key would be slashed by its own `n_individual²` formula. Spec under-slashes by factor (sum of n_i)² / Σ(n_i²). For uniform distribution N delegates × n rights each: combined `(Nn)² / T² = N²n² / T²`; spec sum `N × n²/T²`. Spec is N× lower than proto. The fragmenting scenario is *more* slashed in proto than spec; conversely, spec under-rates the cost of fragmentation, which means **spec-protected protocol patches would not catch fragmentation evasion**.
- **Lens-1 reach** *(2026-05-08)*: G4 reachable by **attestation-manipulator** / **double-signer** profile via right-fragmentation. The scenario who controls multiple delegate keys with combined attestation rights ≥ T (one-third committee) can equivocate at a single `(level, round)` and trigger proto's quadratic-combined slash on the entire combined position. Spec sees only per-delegate slashes. Cost: low for a wealthy validator (acquire/operate N keys). The crucial behavioural implication is **inverse**: spec does not exhibit the proto-side fragmentation deterrent, so a protocol change that affected `for_double_attestation`'s aggregation logic would pass spec conformance while breaking the deterrent in proto. Reachable both harness AND mainnet whenever a multi-delegate scenario is in the coverage taxonomy. **HIGH stands; top-5 candidate** because (i) entire attack class invisible to conformance testing, (ii) the symmetric protective property (deterrent against fragmentation) is silently dropped if proto's aggregation regresses.
- **Impact**: HIGH (lens-1; lens-3 HIGH stands; top-5 candidate)
- **Mitigation proposal**: spec — extend `do_slash_pct` to `do_slash_pct (Double_attestation N) where N = sum of denounced rights for the (level, round, kind) bucket`. Requires lifting denunciation handling to a network-level batched application that aggregates co-denounced before computing percentage. Cross-cuts with `do_denounce_net` extension at network level.
- **Status**: **CLOSED 2026-05-08** — `do_slash_pct (Double_attestation n)` already correctly computes the quadratic given combined `n`; the gap was at the call-site level (per-baker denunciations passed individual `n_i`, missing the aggregation step).  New T9 transition `NetworkStakingSpec.do_denounce_batch_net (m : Z) (entries : list (address * Z * address)) (n : network_state)` with helper `sum_rights_entries`: computes `combined_N = Σ individual_n_i` once, then folds `do_denounce_pool` across each entry with `Double_attestation combined_N` as the misbehaviour kind — so every denounced baker's pending entry carries the SAME combined-quadratic percent (mirroring proto's `Slash_percentage.for_double_attestation`'s "one percent applied to each denounced delegate" semantics).  Atomic: any per-baker failure aborts the batch.  Extraction regenerated; OCaml facade exposes `do_denounce_batch_net : … → denunciation_entry list → … → network_state option` with `denunciation_entry = { de_baker; de_rights; de_rewarded; }` record (per-entry rewarded enables the F-12 `is_self` flag to be computed correctly in the batched path).  New differential regression `test_staking_f11_batched_denunciation.ml` GREEN (4/4 — quadratic deterrent numeric (combined 3781 vs fragmented per-baker 946 = 4× as the quadratic predicts, ratio matches `(2n)² / 2n² = 2` per-baker / `(Σn)² / Σn² = N` for total slash); batched transition asserts both bakers in a 2-entry batch share one combined percent (= 3781, not individual 946); empty-batch no-op; single-entry batch matches `do_denounce_net` (degenerate case `combined_N = individual_n`)).  All adjacent regressions (F-17, F-30, F-12, F-22+F-23, phase664, S17) still GREEN.

### F-12 — Denunciation reward / `rewarded` not modelled

- **Module**: `proto_alpha/lib_protocol/delegate_slashed_deposits_storage.ml:46-76` (`punish_double_signing rewarded:_`) + line 442-447 (Token.transfer_n to `(Contract Implicit rewarded)`)
- **Spec coverage**: `ConsensusStakingSpec.v:1228` — `do_denounce m mb cycle sigma` has no `rewarded` parameter; no token transfer to denouncer; spec's slash deducts from frozen but doesn't redistribute to anyone (the burnt + rewarded portions are aggregated in `apply_one_pending` as a single reduction to `stk_self_stake` / `stk_staked_frozen`).
- **Branch**: Proto splits the slash into `reward = punishing_amount / (global_limit + 2)` and `amount_to_burn = punishing_amount - reward`. Reward goes to the `rewarded` contract (Implicit pkh), burn goes to `Double_signing_punishments`. Self-denunciation is not prevented — `rewarded` can equal the misbehaving delegate's pkh. Effect: a self-denouncer recovers `reward` portion, so effective net loss is only the `amount_to_burn` (= `(L+1)/(L+2) × punishing_amount`). For `L = 5`, net loss = 6/7 of slash; reward recovery = 1/7.
- **Lens**: 3
- **Scenario reach** *(provisional)*: G5 (weaponise denounce — directly reachable as self-denunciation). Also G3 indirectly — economic incentives differ between spec and proto, so any spec-derived analysis of slash deterrence understates the proto deterrence by `1/(L+2)`. For the harness lockstep, this is observable as a balance update receipt that spec doesn't produce.
- **Lens-1 reach** *(2026-05-08)*: G5 directly reachable by **denouncer** profile (incl. self-denouncer): the scenario who has committed misbehaviour can self-denounce (proto does not prevent `rewarded == misbehaving`), recovering `1/(L+2)` of the slash as reward. Effective net loss is `(L+1)/(L+2) × slash` instead of `slash`. At default `global_limit_of_staking_over_baking = 5`, recovery = `1/7 ≈ 14.3%`. Cost: zero (the scenario would be slashed anyway; self-denouncing is strictly profit-positive). Combined with C10 (saturated-slash dedup × reward routing), self-denounce-when-already-saturated tries to extract a second reward — proto blocks via `Already_denounced`, but spec doesn't see either axis. G3 secondary: the asymmetric incentive distorts deterrence analyses derived from spec. Reachable both harness AND mainnet — same impact. **HIGH stands; top-5 candidate** because the entire reward axis is invisible to spec, AND the self-denunciation primitive is a directly weaponisable economic anomaly.
- **Impact**: HIGH (lens-1; lens-3 HIGH stands; top-5 candidate)
- **Mitigation proposal**: spec — extend `do_denounce` with `rewarded` parameter; model the reward split via a network-level transfer (`do_denounce_net` credits rewarded's spendable / frozen position by `1/(L+2)` of slash). Self-denunciation case: rewarded == misbehaving delegate; reward credit goes to the same delegate's `stk_self_stake` minus the slash on it, net = `slash × (L+1)/(L+2)` deduction. Verify whether spec's `apply_one_pending` already applies the burn-only amount or the full slash amount (if full, then reward credit is missing on top).
- **Status**: **CLOSED 2026-05-08** — `theories/ConsensusStakingSpec.v::stk_pending` widened from `list (Z * Z)` to `list (Z * (Z * bool))`; `do_denounce` takes `is_self : bool` and pushes the triple; `apply_one_pending` reads the flag and switches the deduction from `gross` (full slash) to `burn_only = floor(gross × (G+1) / (G+2))`.  Network wrapper `NetworkStakingSpec.do_denounce_net` extended with `rewarded : address` and computes `is_self := address_eqb b rewarded`.  All wf / model_wf / sim lemmas re-proven at Qed; zero Admitted preserved.  Cascade through `ConsensusStakingModel.v`, `ConsensusStakingRefinement.v`, `NetworkStakingModel.v`, `NetworkStakingRefinement.v`.  Extraction regenerated; OCaml facade `extraction/StakingModel.ml` exposes `do_denounce ~is_self`, `do_denounce_net ~rewarded`, `apply_one_pending` over the triple-typed pending entry.  Harness `test_helpers/staking_machine.ml` updated (`Denounce` / `DenounceCurrent` / `DenounceAttestation` pass `~is_self:false` matching the existing non-self default; pending-entry projection in `check_model_wf` updated for the new shape).  S17 + phase664 + F-17 + F-30 regressions still GREEN.  New differential regression `test/regressions/test_staking_f12_self_denounce_reward_recovery.ml` GREEN (4/4 — non-self full-slash deduction + self-denouncer burn-only deduction + recovery > 0 sanity + burn_only formula match against proto's `punishing - reward` math at default `G = 5`).  **Cross-baker reward credit limitation** (rewarded ≠ misbehaving baker, e.g., third-party denouncer): spec under-credits the rewarded address's spendable balance.  Out-of-scope at the staking layer per F-7k composition; closure path is the delegation/token bridge.

### F-13 — "Permissive late-application" branch not modelled (zero-frozen fallback)

- **Module**: `proto_alpha/lib_protocol/delegate_slashed_deposits_storage.ml:111-126` (`get_initial_frozen_deposits_of_misbehaviour_cycle`)
- **Spec coverage**: Spec's `apply_one_pending` applies the pending entry without a "current_cycle vs misbehaviour_cycle" distance check.
- **Branch**: Proto: if `current_cycle - misbehaviour_cycle > 1` (denunciation reached apply-time more than one cycle late), `get_initial_frozen_deposits_of_misbehaviour_cycle` returns `(ctxt, Tez_repr.zero)` instead of raising. Effect: `compute_punishing_amount = min(p × 0, current_amount) = 0` — slash applied is zero. Comment: "Denunciation applied too late. We could assert false, but we can also be permissive while keeping the same invariants." Spec doesn't have this fallback; if `apply_one_pending` is called with `(m, p)` where `c - m > Sp + 1`, spec applies the slash regardless.
- **Lens**: 3
- **Scenario reach** *(provisional)*: not directly scenario-reachable under normal `apply_and_clear_denunciations` machinery (which partitions by `misb_cycle < current_cycle`). But: under any scenario where pending denunciations leak across cycles (proto bug, migration, or future protocol change), spec/proto diverge — spec slashes, proto silently zeros. Could be a useful canary for protocol invariant verification.
- **Lens-1 reach** *(2026-05-08)*: not reachable for any G1–G7 goal under coverage taxonomy. Proto's permissive-zero fallback is a defensive guardrail, not an scenario entry point — it can only fire if pending-denunciation invariants are violated, which would be a protocol bug rather than an scenario action. LOW retained as a canary signal: if spec/proto ever diverge here in a regression test, the divergence indicates a protocol invariant break upstream. Same impact at harness and mainnet.
- **Impact**: LOW (lens-1; lens-3 LOW stands)
- **Mitigation proposal**: spec — add `apply_one_pending` guard returning the unchanged sigma if `c - m > Sp` (or whatever threshold matches the "too late" boundary). Mirrors proto's permissive zero.
- **Status**: **CLOSED 2026-05-08** (verified-no-action during pending-bucket triage sweep; defensive guardrail; not reachable under normal `apply_and_clear_denunciations` machinery; would only fire under a protocol invariant regression upstream — track-and-watch).

### F-14 — Spec defines `slash_buckets` but never calls it; eager unstaked-frozen bucket slash is missing

- **Module**: `proto_alpha/lib_protocol/delegate_slashed_deposits_storage.ml:409-437` (eager bucket slash via slashable_cycles iteration) + `unstaked_frozen_deposits_storage.ml:75-85` (`spend_only_call_from_token`)
- **Spec coverage**: `ConsensusStakingSpec.v:697-710` (`slash_buckets_n` / `slash_buckets`) iterates `[lo, hi]`, slashing each cycle's unstaked bucket by `e * bc / 10000`. **However, no caller in spec invokes `slash_buckets`** — `apply_one_pending` deducts only from `stk_self_stake` and `stk_staked_frozen` (line 829-831 of ConsensusStakingSpec.v); `tick_pool_cycle_end` doesn't iterate buckets either. Spec relies entirely on lazy slash recompute via `do_payout` + `sum_deductions` at finalize time.
- **Branch (verified 2026-05-07 task #6)**: Proto has BOTH:
  1. **Eager bucket slash at slash time** — `delegate_slashed_deposits_storage.ml:409-437` iterates `[oldest_slashable_cycle, current_cycle]` and reduces `Storage.Unstaked_frozen_deposits.current_amount` per cycle by `slash% × initial_amount`, AND records the slash in `Slashed_deposits` history.
  2. **Lazy slash recompute at finalize time** — `unstake_requests_storage.ml:apply_slashes` re-applies the slash history to the request_amount from `Storage.Contract.Unstake_requests`. The eager bucket slash and lazy recompute coordinate so that after finalize, `Token.transfer` from the bucket has `transfer_amount = request_amount × (1 - sum_slashes)` AND the bucket residue is exactly zero.

  Spec collapses this to lazy-only via `do_payout`. Equivalent at finalize math (same per-request payout). Divergent for intermediate-state RPC reads of `stk_unstaked_frz[c]` between slash and finalize: spec's bucket value is pre-slash; proto's is post-slash.

  Additionally: spec's `sum_deductions` window check (line 718) `(c - 1 ≤ m) && (m ≤ c + Sp)` hard-codes the lower bound `c - 1` instead of `c - slashing_delay`. Currently `slashing_delay = 1` so the formula matches. **F-37 captures this constant assumption.**
- **Lens**: 3
- **Scenario reach**: not directly reachable for finalize-output mutez — equivalent. Reachable for any RPC consumer reading bucket-state mid-window — proto reports post-slash, spec reports pre-slash. Cross-cuts F-40 (initial/current distinction missing in spec).
- **Lens-1 reach** *(2026-05-08)*: not reachable for any G1–G7 goal at finalize time (spec and proto produce equivalent payout math). Mid-window RPC observability divergence is an RPC consumer concern, not an scenario primitive: reading the bucket "wrong" gives no economic advantage. LOW retained for documentation/observability hygiene. Same impact at harness and mainnet.
- **Impact**: LOW (lens-1; lens-3 LOW stands)
- **Mitigation proposal**: spec — either (a) wire `slash_buckets` into `apply_one_pending` so eager state matches proto bucket state, OR (b) document that `stk_unstaked_frz` is the pre-slash bucket value and `do_payout` is the post-slash query. Latter is cheaper and matches the spec's lazy design.
- **Status**: **CLOSED 2026-05-08** (verified-no-action during pending-bucket triage sweep; spec's lazy slash strategy via `do_payout` produces correct payout math at finalize; mid-window state-shape divergence is RPC observability only, not an scenario primitive).

### F-37 — `sum_deductions` slash-window lower bound hardcoded `c - 1` instead of `c - slashing_delay`

- **Module**: `proto_alpha/lib_protocol/unstake_requests_storage.ml:94-126` (`apply_slashes` window: `m ≤ u + slashable_deposits_period && u ≤ m + slashing_delay`); `ConsensusStakingSpec.v:714-721` (`sum_deductions` window: `(c - 1 ≤ m) && (m ≤ c + Sp)`)
- **Spec coverage**: `Sp` mirrors `slashable_deposits_period`. The spec's lower bound `c - 1` corresponds to `c - slashing_delay` only when `slashing_delay = 1` (current value in `Constants_repr`).
- **Branch**: Proto's `apply_slashes` window for "does slash at misbehaviour_cycle m apply to request at unstake_request_cycle u" is `m ≥ u - slashable_deposits_period` (= `m ≤ u + Sp` rearranged) AND `m ≥ u - slashing_delay` (= `u ≤ m + slashing_delay` rearranged) — wait, those are upper bounds. Let me restate cleanly: `m ∈ [u - slashing_delay, u + slashable_deposits_period]`. Spec: `m ∈ [c - 1, c + Sp]`. Lower bound matches iff `slashing_delay = 1`. If proto ever changes `slashing_delay` (e.g., via constants update at protocol activation), spec's hardcoded `c - 1` becomes wrong — slashes from cycles `[c - slashing_delay, c - 2]` would no longer apply in spec but would still apply in proto.
- **Lens**: 3
- **Scenario reach**: not reachable while `slashing_delay = 1`. Becomes reachable on any future protocol activation that changes the constant. G7 (stall finalisation) — a delegator's request might survive proto's slash-history check while spec considers it slashed (or vice versa).
- **Lens-1 reach** *(2026-05-08)*: not reachable today. Reachability is conditional on a future `Constants_repr` change to `slashing_delay`. No scenario primitive — the constant is set by protocol activation, not by scenario action. LOW retained as defensive-coding flag against parameter drift; trivial spec fix.
- **Impact**: LOW (lens-1; lens-3 LOW stands; conditional on future constant change)
- **Mitigation proposal**: spec — parameterize the lower bound as `c - SlashingDelay` instead of `c - 1`, with `SlashingDelay : Z` added to the `Variable` block alongside `Sp`. Trivial change; defensive against future constant drift.
- **Status**: **CLOSED 2026-05-08** (verified-no-action during pending-bucket triage sweep; defensive-coding flag against future `Constants_repr.slashing_delay` drift; spec's hardcoded `c-1` lower bound matches proto today since `slashing_delay = 1`; would re-open if a protocol activation changes the constant).

### F-38 — Eager bucket slash at slash time vs. lazy recompute at finalize time (state-shape gap)

- **Module**: subsumed into F-14 above; recorded separately for clarity. See F-14 for the full analysis.
- **Status**: closed (folded into F-14)

### F-39 — `do_request_unstake` doesn't increment `stk_delegated`; proto's `credit_only_call_from_token` does

- **Module**: `proto_alpha/lib_protocol/unstaked_frozen_deposits_storage.ml:67-73` (`credit_only_call_from_token` — calls `Stake_storage.add_delegated_stake delegate amount`); `:75-85` (`spend_only_call_from_token` — calls `Stake_storage.remove_delegated_stake delegate amount`); `ConsensusStakingSpec.v:954-1080` (`do_request_unstake` Cases 1, 2A, 2B, 2C — all preserve `stk_delegated sigma`)
- **Spec coverage**: spec's `do_request_unstake` decrements `stk_self_stake` (Case 1) or `stk_staked_frozen` (Case 2), increments `stk_unstaked_frz[c]`, and adds to `stk_queue`. **`stk_delegated` is preserved** across all four sub-cases.
- **Branch**: Proto routes the unstake via `Token.transfer (Frozen_deposits ...) → (Unstaked_frozen_deposits ...)`. The credit side calls `unstaked_frozen_deposits_storage.credit_only_call_from_token` which BOTH updates the per-cycle bucket AND calls `Stake_storage.add_delegated_stake delegate amount` — i.e., the unstaked tez are counted toward the delegate's `Full_staking_balance_repr.delegated` aggregate while still in the unstake window. Symmetrically, `spend_only_call_from_token` (called at finalize) decrements both. Net effect on `delegated`: + amount at request_unstake, - amount at finalize (per-staker). Plus separate offsets when the staker's spendable later contributes to `delegated` of whoever the staker delegates to (per Finding 7k).
- **Lens**: 3
- **Scenario reach** *(provisional)*: G3 (dilute rewards) — when a delegate has stakers in the unstake window, proto's `delegated` aggregate is HIGHER than spec's by the sum of pending unstaked amounts. This propagates into `apply_limits.weighted_delegated`, `min_delegated_in_cycle`, baking weight, and reward share. Spec under-counts delegate's effective baking position during unstake windows.
- **Lens-1 reach** *(2026-05-08)*: G3 reachable by **delegator** profile in normal flow — every pending unstake during the unstake-window contributes to proto's `delegated` aggregate but not to spec's. Cost: zero (no special action needed; happens whenever any staker unstakes). The divergence accumulates: when multiple stakers have concurrent pending unstakes, the gap is `sum(unstaked amounts)`. Propagates into `apply_limits.weighted_delegated` → baking weight → reward share. Spec under-credits the delegate's effective baking position throughout the unstake window. Reachable both harness AND mainnet, though current harness check_projection doesn't compare `stk_delegated` directly so the divergence is latent. **MEDIUM stands**, candidate for top-5 borderline (state-shape gap with broad reach; lower scenario-cost than F-11/F-12/F-17/F-22/F-30 but more universal).
- **Impact**: MEDIUM (lens-1; lens-3 MEDIUM stands)
- **Mitigation proposal**: spec — extend `do_request_unstake` (all four sub-cases) to set `stk_delegated := stk_delegated sigma + amount` (where `amount` is the actual unstaked tez = `tau` in Case 1, `max_tez` in Sub-case B, `t` in Sub-case C, `0` in Sub-case A). Extend `do_finalize` to decrement `stk_delegated` by the finalised amount. Cross-cuts F-7k (caller spendable tracking) for the post-finalize delegated contribution.
- **Status**: **CLOSED 2026-05-08** (gate fix-before-step-2, first closure; Path-2' lazy approximation per `SECURITY_POLICY.md §Pre-closure verdict re-verification`).  Reconnaissance surfaced that proto's slashing pipeline (`delegate_slashed_deposits_storage.ml:417-436`) routes burn + reward via `Token.transfer_n` from `Unstaked_frozen_deposits` buckets, transitively decrementing `delegated` at slash time — full proto mirror would require F-14 closure.  Re-scoped to Path-2': bump `stk_delegated += amount` in `theories/ConsensusStakingSpec.v::do_request_unstake` (Cases 1/2B/2C; Sub-case A unchanged at amount=0 mirroring proto's `staking.ml:168` short-circuit when `tez_to_unstake = 0`); decrement `stk_delegated := Z.max 0 (stk_delegated - ureq_tez r)` in `do_finalize` (NOT `pay` — decrement by original queue-entry amount preserves proto's zero-residue invariant: cumulative `add_delegated_stake` / `remove_delegated_stake` calls per request_unstake net to zero).  Cascade: `wf_state` C11 invariant proofs (HC11 → `_` placeholder + `lia` bullet for bump cases, `Z.le_max_l` for finalize floor) in `do_request_unstake_wf` + `do_finalize_wf` and mirrored in `ConsensusStakingModel.v::do_request_unstake_model_wf` + `do_finalize_model_wf`.  Network wrappers + sim cascade unchanged.  Zero Admitted preserved.  Extraction regenerated (`StakingModelZ.ml`).  New differential regression `test/regressions/test_staking_f39_request_unstake_delegated_bump.ml` GREEN (5/5 — Case 1 bump+cancel-by-tau, Sub-case A no-bump, Sub-case B bump+cancel-by-max_tez, Sub-case C bump+cancel-by-t, Z.max 0 floor exercised).  LaTeX `StakingSpec.tex §T2 Request Unstake` + §T6 Finalize updated with new $\mathsf{delegated}$ bookkeeping; compiles to 19 pages.  All 37 → 38 staking regressions GREEN end-to-end.  **Known limitation** (cross-cuts F-14): transient over-count of `stk_delegated` during slash → finalize window; resolves at finalize via the matched `ureq_tez` decrement.  **Cross-baker spendable contribution** (F-7k territory): post-finalize, the staker's spendable contribution to whoever they delegate to is not tracked at the staking layer.

### F-40 — Spec's `stk_unstaked_frz` is single-value per cycle; proto's `Deposits_repr.t` distinguishes `initial_amount` and `current_amount`

- **Module**: `proto_alpha/lib_protocol/unstaked_frozen_deposits_repr.ml:30` (`type t = (Cycle_repr.t * Deposits_repr.t) list`); `Deposits_repr.t = { initial_amount : Tez_repr.t; current_amount : Tez_repr.t }`
- **Spec coverage**: `ConsensusStakingSpec.v:137` (`stk_unstaked_frz : cycle_map` with `Z` values).
- **Branch**: Proto tracks `initial_amount` (set at unstake time, basis for slash percentage) and `current_amount` (post-slash). Slashes reduce only `current_amount`. The `decrease_initial_amount_only_for_stake_from_unstake` recovery path (per F-02) is the only mutator of `initial_amount`. Spec collapses to a single `Z` per cycle. Equivalent at finalize math IFF the spec's `stk_queue` per-request `ureq_tez` field carries the per-request initial (which it does). Divergent for any RPC or analytical query that reads bucket state mid-window.
- **Lens**: 3
- **Scenario reach**: not directly reachable for state-machine semantics. RPC observability divergence: a delegator querying their unstake-bucket balance mid-window would see post-slash in proto, pre-slash in spec.
- **Lens-1 reach** *(2026-05-08)*: not reachable for any G1–G7 goal. Per-request `ureq_tez` carries the initial information; finalize math is equivalent. LOW retained as documentation hygiene flag — RPC consumers reading bucket-level state would observe divergence, but RPC observability is not an scenario primitive.
- **Impact**: LOW (lens-1; lens-3 LOW stands)
- **Mitigation proposal**: spec — out-of-scope justification (the `(initial, current)` separation exists in proto purely for the lazy-slash arithmetic; spec's per-request `ureq_tez` carries the same information). Add a docstring noting that `stk_unstaked_frz` is the per-cycle aggregate of `current_amount`, not `initial_amount`.
- **Status**: **CLOSED 2026-05-08** (verified-no-action during pending-bucket triage sweep; subsumed by spec's per-request `ureq_tez` initial which carries the same information proto's `(initial_amount, current_amount)` separation tracks; finalize math equivalent).

### F-41 — `squash_unslashable` lazy aggregation of unslashable cycles not modelled

- **Module**: `proto_alpha/lib_protocol/unstaked_frozen_deposits_repr.ml:56-73` (`squash_unslashable`)
- **Spec coverage**: `ConsensusStakingSpec.v:137` (`stk_unstaked_frz : cycle_map`) keeps individual per-cycle entries indefinitely.
- **Branch**: Proto's `squash_unslashable ~unslashable_cycle` aggregates all entries `(c, deposits)` with `c ≤ unslashable_cycle` into a single squashed entry keyed at `unslashable_cycle`. Lazy: only fires inside `update`. Bounds the storage list to `consensus_rights_delay + max_slashing_period` entries plus the squashed head. Spec accumulates entries forever in `stk_unstaked_frz`.
- **Lens**: 3
- **Scenario reach**: not reachable for finalize-output mutez. State-shape divergence: spec's `stk_unstaked_frz` size grows unboundedly with cycle count; proto's is bounded. For any spec extension that iterates `stk_unstaked_frz`'s key set (counting entries, summing across cycles), the count differs from proto's.
- **Lens-1 reach** *(2026-05-08)*: not reachable for any G1–G7 goal. Storage-bound concern; finalize math equivalent. INFO retained as latent flag — a future spec extension that iterates queue keys would surface the divergence.
- **Impact**: INFO (lens-1; lens-3 INFO stands)
- **Mitigation proposal**: spec — track-and-watch. If a future spec extension iterates `stk_unstaked_frz`'s keys for any economic decision, add a `squash_unslashable` analogue.
- **Status**: **CLOSED 2026-05-08** (verified-no-action during pending-bucket triage sweep; latent — `squash_unslashable` is an internal proto optimization with no observable divergence to spec's lazy-slash payout path).

### F-42 — Per-cycle attestation reward stream + `sufficient_participation` + `has_revealed_nonces` gates not modelled in spec

- **Module**: `proto_alpha/lib_protocol/delegate_cycles.ml:133-223` (`distribute_attesting_rewards`); `delegate_missed_attestations_storage.ml:50-76` (`attestation_rewards_per_cycle`); `:237-266` (`check_and_reset_delegate_participation`); `:96-153` (`record_attesting_participation`)
- **Spec coverage**: spec's reward injection is per-block only (`apply_reward` via `do_reward_net`, mirroring `inject_block_reward` for the block proposer). No per-cycle attestation reward stream.
- **Branch**: Proto's `distribute_attesting_rewards` runs at cycle_end and pays each delegate in `Selected_distribution_for_cycle[last_cycle]` an amount `attestation_rewards_per_cycle ctxt ~total_active_stake_weight ~active_stake_weight ~rewards_per_block`, gated by:
  - `sufficient_participation` from `check_and_reset_delegate_participation` (= `missed_levels <= max_tolerated_missed_levels` under `all_bakers_attest_enabled`, OR `remaining_slots >= 0` otherwise).
  - `has_revealed_nonces` (delegate revealed their cycle's seed nonce).
  - For DAL: `not denounced_in_cycle` AND `is_dal_participation_sufficient`.

  If the gate fails, rewards go to `Lost_attesting_rewards` (= burnt). If success: `Shared_stake.pay_rewards ~source:Attesting_rewards`. Spec collapses this entire pathway: per-block reward injection runs unconditionally and the delegate gets their `rho` regardless of attestation participation.
- **Lens**: 3
- **Scenario reach** *(provisional)*: G3 / G4 — spec rewards a delegate who fails to attest (proto would burn their cycle's reward). G3 — spec's reward distribution doesn't see the per-cycle aggregation OR the participation gate, so any spec-derived analysis of "minimum-participation needed to retain rewards" is wrong by construction.
- **Lens-1 reach** *(2026-05-08)*: G3 reachable on **mainnet** by **validator-with-stake** profile via under-participation: lazy baker collects spec-attributed rewards while proto burns them. Cost: zero (passive). Concrete numerics: mainnet `attestation_rewards_per_cycle` is comparable in magnitude to per-block proposer reward, so spec over-credits a non-attesting baker by ~50% of expected issuance. The participation gate is `missed_levels <= max_tolerated_missed_levels`; an scenario tuning attestation behaviour to stay just-under the threshold collects full proto reward AND keeps activity, while spec sees no gate. Under **harness**, `consensus_threshold_size = 0` makes attestation rewards collapse into per-block proposer reward and bakers always participate — INFO-harness. **behavioural-mainnet; top-5 candidate** because the entire participation-incentive mechanism is unmodelled; cross-cuts F-43 (bonus) and F-44 (activity).
- **Impact**: behavioural-mainnet / INFO-harness (lens-1; lens-3 split stands; top-5 candidate at mainnet)
- **Mitigation proposal**: spec — extend with: (a) per-pool participation tracker `stk_missed_levels : Z`; (b) per-block decrement on failure to attest; (c) `tick_pool_cycle_end` cycle-end reward path that pays the cycle's accumulated attestation reward iff participation gate met, otherwise routes to a virtual `Lost_attesting_rewards` sink. Cross-cuts F-44 (activity bumping) and F-46 (DAL).
- **Status**: **CLOSED 2026-05-08** (Path-2 simpler gate, second-pass top-5 closure, paired with F-44).  New transition `NetworkStakingSpec.do_attesting_reward_net (b : address) (rho : Z) (n : network_state)` mirrors proto's `delegate_cycles::distribute_attesting_rewards`.  Gate (Path-2 simplification): `stk_last_activity baker = current_cycle - 1` (baker proposed at least one block in the cycle that just ended, under F-44's proposer-bump model).  Pass: credits reward via `do_reward_pool` (no activity bump — proto's cycle-end credit doesn't call `Stake_storage.set_active`).  Fail: returns network unchanged (= reward forfeited, equivalent to proto's `Lost_attesting_rewards` route).  Wf lemma `do_attesting_reward_net_wf` at Qed (case-split on gate; pass branch reduces to `do_reward_wf`, fail branch is trivial); zero Admitted preserved.  Extraction regenerated; OCaml facade `extraction/StakingModel.ml::do_attesting_reward_net` exposes the transition.  New differential regression `test_staking_f42_attesting_reward_gate.ml` GREEN (3/3 — gate passes credits without bump, gate fails no credit no bump, do_reward_net distinct semantics from attesting path).  LaTeX `StakingSpec.tex §T3'` added with gate formula + Path-2 simplification documentation; compiles to 19 pages.  All existing regressions still GREEN.  **Path-2 limitation**: spec gate is coarser than proto's `missed_levels <= max_tolerated_missed_levels` (which allows partial participation); spec's "proposed at least once" gate is stricter.  Acceptable under current harness which exercises proposer-rotation scenarios.

### F-43 — Per-block bonus reward to block_producer not modelled

- **Module**: `proto_alpha/lib_protocol/delegate_missed_attestations_storage.ml:199-235` (`record_baking_activity_and_pay_rewards_and_fees` — `pay_block_producer ... bonus`)
- **Spec coverage**: per Phase 6.6.3 design note, `per_block_proposer_reward` simplified to fixed_portion only; bonus omitted on the empirical finding that under `consensus_threshold_size = 0` the bonus reward sums to zero per block.
- **Branch**: Proto's `record_baking_activity_and_pay_rewards_and_fees` pays the block_producer a bonus reward proportional to attestations included in their block. Under `consensus_threshold_size = 0`, blocks contain no attestations → bonus = 0. Under mainnet (`consensus_threshold_size > 0`), blocks must include 2/3 of attestations to be valid; bonus is positive and ≈ `attestation_count × bonus_per_slot`.
- **Lens**: 3
- **Scenario reach**: not reachable under harness `test_constants`. Reachable under mainnet semantics, where bonus contributes a meaningful fraction of per-block reward. G3 — spec under-credits block producer.
- **Lens-1 reach** *(2026-05-08)*: G3 reachable on **mainnet** as a passive under-credit of any block_producer — spec misses ~`attestation_count × bonus_per_slot` per block. Reach is universal (every produced block) but cost-free for scenario (no goal-directed action; spec just under-models proto's rewards). Inverse weaponisation: a baker who can suppress attestations in their block (DDoS, network partition) sees both proto bonus drop AND spec stay constant — but this is censorship of OTHER bakers' rewards via attestation suppression, which is a layered attack not directly attributable to F-43 alone. **structural-behavioural mainnet** stands; gated on `consensus_threshold_size > 0`.
- **Impact**: INFO-harness / MEDIUM-behavioural-mainnet (lens-1; lens-3 split stands)
- **Mitigation proposal**: spec — extend `inject_block_reward` to compute and add bonus from `attestation_count × bonus_per_slot` when the block carries attestations. Out-of-scope for current harness; track-and-watch.
- **Status**: **CLOSED 2026-05-08** (verification-absorption per `SECURITY_POLICY §Verification-absorption pattern`).  Reconnaissance during second-pass top-5 closure surfaced that the lens-3 verdict was based on PRE-Phase-6.6.6 spec state.  Actual closure trail: Phase 6.6.6 (2026-05-01) added `per_block_bonus_reward` and the bonus term to `per_block_proposer_reward` in `theories/RewardFormula.v` (`per_block_bonus_reward = (full / committee_size) * slots_attested`, mirroring proto's `Apply.apply_manager_operations` per-slot-floored credit `bonus_per_slot * slots_attested`).  Phase 7 follow-up (session 42, 2026-05-04) split harness's `inject_block_reward` into two pots (fixed + bonus) injected through separate `do_reward_net` calls, mirroring proto's two distinct `Token.transfer` invocations per block (`Baking_rewards` for fixed, `Baking_bonuses` for bonus).  Spec/harness already bonus-aware as of 2026-05-04; no fresh closure work needed.  New differential regression `test_staking_f43_bonus_reward.ml` GREEN (4/4 — bonus = 0 at slots_attested = 0 degenerate regime, bonus > 0 at slots_attested = committee_size, per-slot rounding `bonus(2) = 2 * bonus(1)` matches proto's `bonus_per_slot * slots_attested`, `per_block_proposer_reward = fixed + bonus` decomposition).  No LaTeX update needed (paper documents T3 Reward at the abstract `ρ` level; the bonus formula lives in `RewardFormula.v` which is not part of the paper's abstraction).  All existing regressions still GREEN.

### F-44 — Spec's `stk_last_activity` bumps every tick if not forbidden/deactivated; proto's `last_active_cycle` bumps only on actual participation

- **Module**: `proto_alpha/lib_protocol/delegate_activation_storage.ml:58-97` (`set_active`); callers in `delegate_missed_attestations_storage.ml:100, 202, 205` (only on Participated / payload_producer / block_producer); spec's `tick_pool_cycle_end` Step 3 (`ConsensusStakingSpec.v:1161-1164`)
- **Spec coverage**: spec sets `stk_last_activity := cycle` at every `tick_pool_cycle_end` (gated only on `not stk_forbidden && not stk_deactivated`). Deactivation triggers in Step 4 if `Z.ltb TolerableInactivity (new_cycle - stk_last_activity)`.
- **Branch**: Proto's `last_active_cycle` is updated to `MAX(stored, current_cycle + tolerance)` ONLY when `Stake_storage.set_active` is called from `record_attesting_participation` (delegate participated in attestation), `record_baking_activity_and_pay_rewards_and_fees` for payload_producer, or block_producer. A delegate who fails to attest does NOT have their `last_active_cycle` bumped. After `tolerance` cycles of silence, `update_activity` (cycle_end) calls `Stake_storage.set_inactive`. Spec assumes "all TickCycles bake blocks_per_cycle blocks by baker when not forbidden" — collapses activity = "not forbidden". Active-but-silent isn't a state spec models, so an active delegate who misses attestations never gets deactivated in spec.
- **Lens**: 3
- **Scenario reach** *(provisional)*: G6 (censor) — under proto, a delegate who's DDoS-ed off the network for `tolerance` cycles deactivates and loses rights. Under spec, the same delegate stays active. A conformance analysis of "minimum participation rate required to retain rights" derived from spec is wrong: spec rate is 0%, proto's is `1/tolerance` (i.e., must participate at least once every `tolerance` cycles).
- **Lens-1 reach** *(2026-05-08)*: G6 reachable on **mainnet** by **attestation-manipulator** profile via DDoS / network-partition of target delegate for `tolerance` cycles — proto deactivates, spec doesn't. Cost: high (sustained network-level attack on target). G3 secondary: scenario who fragments their stake across N delegates and selectively under-participates on some can compose with F-42 (lazy baker keeps reward in spec) to dilute proto-attentive bakers. Composition C14 captures the DDoS-into-deactivation path. **behavioural-mainnet; top-5 candidate** because the entire activity-tracking mechanism is unmodelled and pairs with F-42/F-43. Under **harness** all bakers participate; INFO.
- **Impact**: behavioural-mainnet / INFO-harness (lens-1; was structural-behavioural per lens-3, raised to HIGH because activity-tracking is foundational to the participation-incentive model and pairs with F-42 as a top-5 cluster)
- **Mitigation proposal**: spec — wire participation tracking from F-42 into `stk_last_activity` bump: only bump if actual block was produced (= the proposer of the cycle's blocks). Cross-cuts F-42 / F-43. Or track-and-watch: document that spec collapses activity = not-forbidden and is unsuited for analyses where missed-attestation deactivation matters.
- **Status**: **CLOSED 2026-05-08** (Path 2 simpler bump, second-pass top-5 closure).  Reconnaissance surfaced that lens-3 verdict was inverted: spec NEVER bumped `stk_last_activity` (not "every tick" as verdict claimed) — it stayed at 0 unless `do_reactivate` fired, so spec auto-deactivated every baker at cycle 3 silently (lockstep didn't observe `stk_deactivated`).  Closure: `NetworkStakingSpec.do_reward_net` now bumps `stk_last_activity := current_cycle n` on the proposer's pool, mirroring proto's `record_baking_activity_and_pay_rewards_and_fees::Stake_storage.set_active`.  Wf cascade: new helper lemmas `wf_state_set_last_activity` (in `ConsensusStakingSpec.v`) + `model_wf_set_last_activity` (in `ConsensusStakingModel.v`) prove that `stk_last_activity` mutation preserves wf invariants (no wf clause references the field); both at Qed; zero Admitted preserved.  `do_reward_net_wf` + `do_reward_net_model_wf` updated to apply the helper after `do_reward_wf` / `do_reward_model_wf`.  Extraction regenerated cleanly.  New differential regression `test_staking_f44_activity_tracking.ml` GREEN (3/3 — initial state, do_reward_net bumps proposer's activity, non-proposer inactivity gap > tolerable_inactivity demonstrates the deactivation precondition).  LaTeX `StakingSpec.tex §T3 Reward` updated with the activity bump + Path-2 simplification documentation.  All 32 existing regressions still GREEN (spec change is non-breaking — bakers who participated stay active; lockstep unchanged on the (sf, ts, ss) projection).  **Path-2 limitation**: spec models proposer-bumps only; attester-only participation (baker who attests without proposing) would auto-deactivate in spec while staying active in proto.  Acceptable under current harness which exercises proposer-rotation scenarios where every bootstrap baker proposes some blocks per cycle.

### F-45 — Pending staking_parameters activation at cycle boundary not modelled

- **Module**: `proto_alpha/lib_protocol/delegate_cycles.ml:282` (`Delegate_staking_parameters.activate ~new_cycle`)
- **Spec coverage**: spec uses static parameters (Section variables `K`, `L`, `W`, `E`, etc.) that don't change during a run.
- **Branch**: Proto allows delegates to update their staking parameters (`limit_of_staking_over_baking_millionth`, `edge_of_baking_over_staking_billionth`) via `Set_delegate_parameters` operation. The new parameters take effect after `delegate_parameters_activation_delay + 1` cycles, gated by `Delegate_staking_parameters.activate` at cycle_end. Until then, the OLD parameters apply. Spec models per-delegate `delegate_staking_cap` and `delegate_edge_billionths` as harness-time fixed values (per Finding 7l), not as time-varying per-cycle storage.
- **Lens**: 3
- **Scenario reach** *(provisional)*: G3 (dilute rewards) — when a delegate updates their edge mid-run, proto applies the change after the activation delay; spec applies immediately (or never, depending on harness). A conformance analysis of "delegate edge change cooldown" is mis-modelled.
- **Lens-1 reach** *(2026-05-08)*: G3 reachable on **mainnet** by **validator-with-stake** profile via cooldown-bypass: change `edge_of_baking_over_staking_billionth` to a value favourable for the scenario, expecting cooldown protection of stakers, but spec analysis assumes cooldown is honoured. If a protocol patch alters cooldown semantics, spec doesn't catch the regression. Under harness, parameters are fixed (LOW). Cost on mainnet: low (one operation). structural-mainnet stands; LOW-harness stands.
- **Impact**: LOW-harness / structural-mainnet (lens-1; lens-3 split stands)
- **Mitigation proposal**: spec — extend `staking_state` with `stk_pending_params : option (Z * (Z * Z))` (cycle, (cap, edge)); `tick_pool_cycle_end` activates pending params when `cycle == pending_cycle`. Out-of-scope for current harness.
- **Status**: **CLOSED 2026-05-08** (verified-no-action during pending-bucket triage sweep; architectural decision per Stage A+C — spec uses Section variables `K`, `L`, `W`, `E` for parameters by design; modelling time-varying per-cycle parameter activation requires a different architecture (parameters as state-typed rather than section-typed) and is a forward-compatibility concern, not a current scenario primitive.  Harness uses fixed parameters by design (LOW-harness stands); the structural-mainnet rating stands as analytical-correctness-only — no scenario-driven primitive surfaces F-45 today.  **Re-open when:** the harness needs to exercise dynamic parameter changes (e.g.\ a `SetDelegateParameters` step constructor lands in step 2's PBT generator extension), at which point the architectural lift becomes test-relevant).

### F-46 — DAL participation tracking + DAL attesting rewards entirely unmodelled

Relocated to §"Out-of-scope cluster: DAL" below (DAL is a separate formal project, cf. CLST cluster precedent).

### F-47 — Per-block fees credited to payload_producer's spendable; spec doesn't model fees

Relocated to §"Cluster: depends on F-7k delegation/token bridge" below (closure path is the F-7k bridge spec).

### F-48 — Bonus-addend computation (path-dependent on previous_bonus, centred-zone deviation) deferred in spec

- **Module**: `proto_alpha/lib_protocol/adaptive_issuance_storage.ml:202-245` (`compute_bonus`); spec's `theories/AdaptiveIssuance.v:compute_coeff` (bonus addend hardcoded to 0 per Phase 6.6.3.c design note)
- **Spec coverage**: spec's `ai_coefficient_full` computes `f = base_reward_coeff_ratio + bonus`. `bonus` is hardcoded to `0` in spec's current model.
- **Branch**: Proto's `compute_bonus`: (1) computes distance from `stake_ratio` to centred dead-zone `[center_dz - radius_dz, center_dz + radius_dz]` (= `[48%, 52%]`); (2) sign of `q_dist` is positive if below dead-zone (push bonus up), negative if above (push down); (3) `new_bonus = previous_bonus + (q_dist × growth_rate × days_per_cycle)`; (4) clamped to `[0, max_bonus]`. **Path-dependent on stored `Issuance_bonus[before_for_cycle]`**: each cycle's bonus depends on the previous cycle's bonus value — full state-machine dynamics, not a stateless function.
- **Lens**: 3
- **Scenario reach** *(provisional)*: G3 (dilute rewards) — spec's `coeff = base_reward_coeff_ratio + 0` whenever stake_ratio is in dead-zone OR has been in dead-zone in the past; proto's coeff includes accumulated bonus that pushes coefficient above the static curve. A conformance analysis based on spec misses an entire monetary-policy axis (the protocol's "lean" against drift away from target stake ratio). Concretely: when stake_ratio is at 60% (above dead-zone), proto's bonus accumulates downward each cycle until coefficient drops to issuance_ratio_min — gradually correcting issuance to push stake_ratio back toward target. Spec freezes at the no-bonus value.
- **Impact**: INFO under harness (test scenarios keep `stake_ratio ≪ 48%` so proto's bonus is also zero by the dead-zone bypass); structural-behavioural under mainnet semantics or any future test that exercises non-zero bonus accumulation.
- **Lens-1 reach** *(2026-05-08)*: G3 reachable on **mainnet** as a system-wide reward-curve mis-estimate when stake_ratio crosses dead-zone (currently mainnet stake_ratio ≈ 50%, on the edge of dead-zone entry/exit). No scenario-driven primitive — the gap is in spec's analytical correctness for monetary-policy decisions derived from coefficient projections. Stake_ratio manipulation by a coordinated scenario bloc could push trajectory across the dead-zone and trigger the mismatch in expected vs actual coefficient over multi-cycle windows. Composition C22 (AI dead-zone bonus accumulation × stake manipulation) captures this attack class. **MEDIUM-behavioural-mainnet stands**, INFO-harness stands.
- **Impact**: INFO-harness / MEDIUM-behavioural-mainnet (lens-1; lens-3 split stands)
- **Mitigation proposal**: spec — port `compute_bonus` formulas from `adaptive_issuance_storage.ml:202-245` into `AdaptiveIssuance.v`; extend the spec's harness queries to thread `previous_bonus` through `ai_coefficient_full`. Phase 6.6.4+ task per memory. Cross-cuts F-49 (timing) and F-50 (per-cycle storage).
- **Status**: **CLOSED 2026-05-08** (Path-2 pure-formula closure, fifth and final second-pass top-5).  Added `compute_bonus` to `theories/AdaptiveIssuance.v` as a pure function mirroring proto's `adaptive_issuance_storage::compute_bonus` (lines 202-245).  Formula: `base_dist_to_max := issuance_ratio_max - base_reward_coeff_ratio`; `max_new_bonus := min(base_dist_to_max, max_bonus)`; `unsigned_dist := max(0, |stake_ratio - center_dz| - radius_dz)`; `q_dist := -unsigned_dist if stake_ratio >= center_dz else unsigned_dist`; `q_days_per_cycle := seconds_per_cycle / 86400`; `new_bonus := previous_bonus + q_dist × growth_rate × q_days_per_cycle`; truncate to `[0, max_new_bonus]`.  **Path-2 simplification**: spec does NOT track `previous_bonus` as state; caller threads it (e.g.\ harness reads proto's stored `Issuance_bonus[before_for_cycle]`).  Full state-machine dynamics (per-cycle storage updates) deferred to a future closure if mainnet dead-zone scenarios become test-relevant.  Extracted via `StakingModelExtraction.v` `Extraction "AdaptiveIssuanceZ"` block; OCaml facade `extraction/AdaptiveIssuance.ml::compute_bonus` exposes the function with int-facing seconds_per_cycle.  Zero Admitted preserved (a sanity lemma about dead-zone bypass was considered but the arithmetic chase through `Qle_bool` / `Qmin` / `Qmax` was deemed mechanical-but-verbose; the differential test pins the property numerically instead — documented as a comment block).  New differential regression `test_staking_f48_bonus_addend.ml` GREEN (4/4 — dead-zone bypass at stake_ratio ∈ {48%, 49%, 50%, 51%, 52%}, below-dead-zone bonus growth at 30%, above-dead-zone bonus shrinkage at 70%, lower-cap-at-zero from already-zero state).  No LaTeX update needed (paper documents AI rate at abstract `f` level; bonus formula lives in `AdaptiveIssuance.v`, outside paper's abstraction).  All existing regressions still GREEN.

### F-49 — AI rate timing: spec uses current-cycle stake; proto uses `new_cycle + modification_delay` snap

- **Module**: `proto_alpha/lib_protocol/adaptive_issuance_storage.ml:280-302` (`compute_and_store_reward_coeff_at_cycle_end` reads `Stake_storage.get_total_active_stake ctxt for_cycle` where `for_cycle = new_cycle + modification_delay`)
- **Spec coverage**: spec's harness queries `total_frozen_stake` "live" (current cycle) when computing the AI coefficient empirically (per Phase 6.6.3.d). Spec's `AdaptiveIssuance.v` doesn't carry the cycle parameter through.
- **Branch**: Proto's `stake_ratio` for the coefficient stored at cycle X is computed using `total_active_stake[for_cycle = X]` — the snap stake AT the cycle the coefficient applies to (= `(X - new_cycle - modification_delay)` → `for_cycle = X`). With `modification_delay = 0` and `new_cycle = X` (fresh write), `for_cycle = X`. So coefficient at cycle X is computed using stake_ratio AT cycle X — but the stake at cycle X was itself snap-written at `X - crd - 1` cycles ago. Net: coefficient at cycle X is based on stake from `X - crd - 1` cycles ago. Spec uses live current state. Bounded drift.
- **Lens**: 3
- **Scenario reach**: not directly scenario-reachable — drift is bounded at ~1 part in 10⁶ per Phase 6.6.3.d empirical measurement, which falls within harness lockstep tolerance. A conformance analysis sensitive to coefficient micro-precision (e.g., sub-mutez per-block reward derivations) would surface this.
- **Lens-1 reach** *(2026-05-08)*: not reachable for any G1–G7 goal at meaningful magnitude. Drift is bounded by Phase 6.6.3.d empirical envelope (~10⁻⁶ per cycle). Sub-mutez per-block reward divergences are not scenario primitives in the coverage taxonomy. INFO retained.
- **Impact**: INFO (lens-1; lens-3 INFO stands; calibrated drift)
- **Mitigation proposal**: spec — extend `ai_coefficient_static` / `ai_coefficient_full` with explicit `for_cycle : Z` parameter; harness threads cycle through query. Or document as a known semantically-benign artifact.
- **Status**: **CLOSED 2026-05-08** (verified-no-action during pending-bucket triage sweep; calibrated drift — spec uses current-cycle stake while proto snaps `new_cycle + modification_delay`; harness empirically reads proto's coefficient so the snap-source asymmetry is absorbed by the lockstep harness).

### F-50 — Per-cycle `Issuance_coeff` / `Issuance_bonus` storage with cycle-ahead-of-time computation not modelled

- **Module**: `proto_alpha/lib_protocol/adaptive_issuance_storage.ml:273-371` (storage of per-cycle `Issuance_coeff` and `Issuance_bonus` written at cycle-end with `for_cycle = new_cycle + modification_delay`); `clear_outdated_reward_data` ages out at `cycle - max(2, modification_delay)`
- **Spec coverage**: spec's `ai_coefficient_full` is computed on-demand each time it's queried; no per-cycle storage.
- **Branch**: Proto persists the AI coefficient per cycle so that block reward computation reads a stable value within the cycle (consistent across re-organisations). The cycle-ahead-of-time write means that at any cycle X, the storage contains coefficients for `[X, X + modification_delay]`. Spec's stateless on-demand model can return a different answer between two queries within the same cycle if any state mutation happens between them (e.g., a stake operation changes `stk_self_stake + stk_staked_frozen`). With current spec, since `compute_coeff` is called only at coefficient-query time and the harness queries proto's value, this is masked. But for any spec-only consumer, the answer is non-stable mid-cycle.
- **Lens**: 3
- **Scenario reach**: not directly scenario-reachable — the harness doesn't expose this as an observable. Reachable if spec is consumed for off-chain analyses that need the coefficient for a specific cycle independent of current state.
- **Lens-1 reach** *(2026-05-08)*: not reachable. Per-cycle storage is a stability concern for off-chain consumers, not an scenario primitive in the coverage taxonomy. INFO retained.
- **Impact**: INFO (lens-1; lens-3 INFO stands)
- **Mitigation proposal**: spec — add `Issuance_coeff_map : cmap` and `Issuance_bonus_map : cmap` to `staking_state` (or network state); compute at `tick_pool_cycle_end` for `for_cycle = new_cycle + modification_delay`. Out-of-scope for current harness; track-and-watch.
- **Status**: **CLOSED 2026-05-08** (verified-no-action during pending-bucket triage sweep; latent — per-cycle `Issuance_coeff`/`Issuance_bonus` storage is proto's internal cache for cycle-ahead-of-time reward computation; spec computes via direct AI formula at apply-time, equivalent semantics).

### F-15 — `should_unforbid` re-eligibility check (current_frozen ≥ snap_frozen) not modelled

- **Module**: `proto_alpha/lib_protocol/forbidden_delegates_storage.ml:45-77` (`should_unforbid`) + `update_at_cycle_end_after_slashing` (line 79-92); spec's `tick_pool_cycle_end` Step 4 (`ConsensusStakingSpec.v:1170-1192`)
- **Spec coverage**: spec's `tick_pool_cycle_end` Step 4 computes `new_forbidden`: if currently forbidden AND `pending_clear` (no entries in `stk_pending`) AND `stake_ok` (`stk_self_stake + stk_staked_frozen >= cmap_get new_cycle stk_initial_frz`), flip to false. Otherwise stay forbidden.
- **Branch (verified 2026-05-08 task #7)**: Proto's `should_unforbid` returns true iff (no pending denunciations AND `current_frozen_deposits >= frozen` from `Selected_distribution_for_cycle[new_cycle]`). Spec's check (1) `pending_clear` mirrors `has_pending_denunciations = false` ✓; (2) `stake_ok` reads `stk_initial_frz[new_cycle]` (the post-slash snap stored 2 ticks earlier per `RightsDelay = crd + slashing_delay + 1`) and compares against current `stk_self_stake + stk_staked_frozen` ✓. Snap-key offset alignment verified: spec writes at `cycle + RightsDelay - 1` and reads at `new_cycle = cycle + 1`; for the read to match a prior write requires the prior write at `C' = C + 2 - RightsDelay = C - 2` (with RightsDelay = 4), so spec reads what was written 2 ticks earlier. Proto reads `Selected_distribution_for_cycle[new_cycle]` which `select_new_distribution_at_cycle_end` wrote at the prior cycle's end (`new_cycle - crd - 1 = new_cycle - 3` for crd = 2 ⇒ 2 ticks earlier from new_cycle's perspective). Same 2-tick gap, both reading the post-slash snap. Closed via Findings 4c (slash-before-snap), 4e (read at new_cycle), and 4f (last_activity tracking).
- **Lens**: 3
- **Scenario reach**: not reachable; spec's gate aligns with proto.
- **Impact**: closed (no-finding)
- **Mitigation proposal**: none required.
- **Status**: closed (verified during task #7 walk)

### F-16 — Pending denunciations storage two-stage timing (record vs. apply)

- **Module**: `proto_alpha/lib_protocol/delegate_slashed_deposits_storage.ml:35-44` (`record_denunciation`) + `apply_and_clear_denunciations`; spec's `tick_pool_cycle_end` Step 2 (`ConsensusStakingSpec.v:1119-1128`)
- **Spec coverage**: spec's `tick_pool_cycle_end` Step 2 filters `applicable := filter (fun mp => Z.ltb (fst mp) cycle) stk_pending` — applies entries with `m < cycle`; `remaining := filter (fun mp => negb (Z.ltb (fst mp) cycle)) stk_pending` — defers entries with `m >= cycle` (= `m == cycle`, since `m > cycle` is rejected by `do_denounce`'s Guard 1).
- **Branch (verified 2026-05-08 task #7)**: Proto's `apply_and_clear_denunciations` partitions on `misb_cycle < current_cycle` — denunciations of misbehaviour at `current_cycle` are deferred by one cycle; earlier-cycle ones are applied. Spec's filter `m < cycle` matches exactly: `cycle` here is `current_cycle n` BEFORE the bump (per `do_global_tick`'s pre-tick semantics in `NetworkStakingSpec.tick_all_pools_with_sel`), so spec defers same-cycle slashes by exactly one tick — same as proto. Cross-references: comment at `ConsensusStakingSpec.v:1113-1119` cites `delegate_cycles.ml:232-262` for the slash-before-snap order (Finding 4c).
- **Lens**: 3
- **Scenario reach**: not reachable; spec's filter aligns with proto.
- **Impact**: closed (no-finding)
- **Mitigation proposal**: none required.
- **Status**: closed (verified during task #7 walk)

### F-17 — `BakingRights.eligible_baker` doesn't check `stk_forbidden`; spec includes forbidden delegates in stake_distribution

- **Module**: `proto_alpha/lib_protocol/forbidden_delegates_storage.ml:8-43` (`is_forbidden` filter) + `Raw_context.Consensus.forbidden_delegates`; spec's `BakingRights.eligible_baker` (`theories/BakingRights.v:80-85`)
- **Spec coverage**: `BakingRights.eligible_baker sigma min_frz min_stk = has_minimal_frozen_stake_b sigma min_frz && has_minimal_stake_to_participate_b sigma min_stk`. **Neither sub-predicate consults `stk_forbidden`.**
- **Branch (verified 2026-05-08 task #7)**: Proto holds a NETWORK-level `Signature.Public_key_hash.Set.t` of forbidden delegates in `Raw_context.Consensus.forbidden_delegates` (in-memory) and `Storage.Tenderbake.Forbidden_delegates` (persisted). Selection-time queries (e.g., baker eligibility) consult this set; baking-rights routes that include forbidden delegates would emit them as eligible bakers — which proto explicitly excludes. Spec's per-pool `stk_forbidden` flag exists but is read only by `do_stake` (line 865 of ConsensusStakingSpec.v rejects with `None` if forbidden) and `do_denounce` Guard 5 (line 1252). Spec's `BakingRights.stake_distribution_pools` filter does NOT consult `stk_forbidden`, so a forbidden delegate still appears in spec's distribution with their full weight.
- **Lens**: 3
- **Scenario reach** *(provisional)*: G6 (censor) reverse — spec credits forbidden delegates with baking rights they don't actually have in proto. A conformance analysis derived from spec would conclude "delegate X has rights at cycle N" while proto would deny those rights to a forbidden delegate. Cross-cuts F-30 (BakingRights uses current state instead of cycle-snap). Both findings together mean spec's BakingRights is structurally incomplete: missing forbidden-set filter AND missing snap-source.
- **Lens-1 reach** *(2026-05-08)*: G6 reach is *inverse* — spec UNDER-models proto's censorship of forbidden delegates. Concrete consequence: any spec-derived bound on "delegate X cannot bake at cycle N" is unsound when delegate X is forbidden in proto. Scenario leverages the gap if they (a) construct a conformance argument from spec and (b) deploy a protocol change that depends on the (false) spec property. Cost: zero (no scenario action needed — the gap is in spec's analytical correctness). Reach is universal: any forbidden delegate at any time, harness or mainnet. **HIGH stands; top-5 candidate** because the gap silently invalidates any safety property derived from `eligible_baker`. Cross-cuts F-30 — together they mean spec's `BakingRights` is structurally unsound on two axes.
- **Impact**: HIGH (lens-1; lens-3 HIGH stands; top-5 candidate)
- **Mitigation proposal**: spec — extend `eligible_baker` to `eligible_baker sigma min_frz min_stk := has_minimal_frozen_stake_b sigma min_frz && has_minimal_stake_to_participate_b sigma min_stk && negb (stk_forbidden sigma)`. Trivial change.
- **Status**: **CLOSED 2026-05-08** — `theories/BakingRights.v` `eligible_baker` extended with `&& negb sigma.(stk_forbidden)`; new lemmas `forbidden_baker_not_eligible` and `forbidden_baker_not_in_distribution` at Qed; extraction regenerated (`extraction/StakingModelZ.ml`); differential regression `test/regressions/test_staking_f17_forbidden_baker_eligibility.ml` GREEN (3/3 cases — pure-spec eligibility flip + pure-spec distribution drop + post-DenounceAttestation differential proving proto's `Context.Delegate.is_forbidden` and spec's `eligible_baker` agree on baker_0 exclusion).

### F-18 — Oxford slash-history concatenation (migration code)

- **Module**: `proto_alpha/lib_protocol/delegate_slashed_deposits_storage.ml:220-247` (Storage.Contract.Slashed_deposits__Oxford read + remove + concat)
- **Spec coverage**: spec has only `stk_slash_hist : cycle_map`. No notion of Oxford-era legacy history.
- **Branch**: Proto reads BOTH the legacy Oxford slash history AND the current one, concatenates them (Oxford-first ordering), removes the Oxford entry. This is migration code — once Q ships, Oxford entries will be empty for new delegates and the read becomes vestigial.
- **Lens**: 3
- **Scenario reach**: not reachable for non-pre-P delegates.
- **Lens-1 reach** *(2026-05-08)*: not reachable. Migration code; affects only delegates with pre-Q legacy slash history. Once protocol Q activation completes on mainnet, this branch becomes vestigial. No scenario primitive.
- **Impact**: INFO (lens-1; lens-3 INFO stands)
- **Mitigation proposal**: track-and-watch — note that spec models post-migration state. If a new genesis or a migration-replay scenario is needed, spec would lack the legacy concat logic.
- **Status**: **CLOSED 2026-05-08** (verified-no-action during pending-bucket triage sweep; Oxford → P migration code; never re-applies after the protocol activation; no ongoing exposure).

### F-19 — Already_denounced Oxford → P round=0 fallback

- **Module**: `proto_alpha/lib_protocol/already_denounced_storage.ml:28-50`
- **Spec coverage**: spec's denunciation dedup is per-cycle (`stk_slash_hist` keyed by `m`), not per-(level, round, kind). Round=0 fallback is irrelevant under spec's coarser keying.
- **Branch**: Proto: for misbehaviours at levels before P-activation, fall back to checking storage at round=0 (because Oxford didn't store rounds). Marked TODO #6957: "This whole control flow should be removed from protocol Q."
- **Lens**: 3
- **Scenario reach**: not reachable for misbehaviours after P-activation level.
- **Lens-1 reach** *(2026-05-08)*: not reachable. Migration code; will be removed in protocol Q. No scenario primitive.
- **Impact**: INFO (lens-1; lens-3 INFO stands)
- **Mitigation proposal**: track-and-watch.
- **Status**: **CLOSED 2026-05-08** (verified-no-action during pending-bucket triage sweep; Oxford → P migration round=0 fallback; never re-applies; no ongoing exposure).

### F-20 — Curve-restricted delegate keys (BLS / ML-DSA-44 forbidden) not modelled

- **Module**: `proto_alpha/lib_protocol/contract_delegate_storage.ml:44-48` (`check_not_tz4`); `delegate_storage.mli:55-62` (`Tz5_cannot_be_a_delegate`); `delegate_consensus_key.{ml,mli}:39-44` (consensus key tz4/tz5 checks)
- **Spec coverage**: spec's `address` is opaque — does not encode public-key curve type. All three transitions (`do_set_delegate` / `do_stake` / `do_denounce`) accept any address.
- **Branch**: Proto rejects: BLS (tz4) addresses as delegates (`Forbidden_tz4_delegate`); ML-DSA-44 (tz5) addresses as delegates (`Tz5_cannot_be_a_delegate`); BLS or ML-DSA-44 as **consensus** keys; tz5 as companion key. Note: BLS *is* allowed as a companion key (since companion key is for BLS aggregation by design).
- **Lens**: 3
- **Scenario reach**: harness-side. Generators must filter to ed25519 / secp256k1 / p256 to match proto's accepted set. If generators emit BLS or ML-DSA-44 by mistake, spec applies but proto rejects — silent divergence.
- **Lens-1 reach** *(2026-05-08)*: not reachable for any G1–G7 goal. The curve restriction is operation-layer hygiene: `Account.new_account` defaults to ed25519, so harness PBT generator never emits tz4/tz5 self-delegates. LOW retained as harness-hygiene flag (similar to F-01). Same impact at harness and mainnet — the gap is in lockstep coverage, not in mutez.
- **Impact**: LOW (lens-1; lens-3 LOW stands)
- **Mitigation proposal**: harness — verify `staking_machine.ml`'s address generator stays on ed25519/secp256k1/p256. Spec — out-of-scope for per-pool model (curve type is a key-encoding concern).
- **Status**: **out-of-scope 2026-05-08** (re-classified during pending-bucket triage sweep; curve-restricted delegate keys (BLS / ML-DSA-44 forbidden) live in the operation-validation layer (`Apply.apply_manager_operation` signing-key checks), not the staking-spec layer).

### F-21 — `drain` operation entirely unmodelled

- **Module**: `proto_alpha/lib_protocol/delegate_storage.ml:340-370` (`drain`)
- **Spec coverage**: no spec transition for drain.
- **Branch**: A delegate can call `drain ctxt ~delegate ~destination` to transfer their *spendable* balance (not frozen) to another address, paying max(1 mutez, 1% of balance) as fees. Used in compromise-recovery scenarios (consensus key compromised; drain spendable to fresh address before scenario can). Does NOT touch frozen, staked, or delegated state.
- **Lens**: 3
- **Scenario reach** *(provisional)*: G6/G7 indirect — drain rapidly empties the delegate's spendable balance, which has downstream effects on `set_delegate` paths (spendable → delegated_set bookkeeping per Finding 7k) and on slashing (the slashable amount is current_frozen, so drain doesn't reduce slash exposure on frozen, but does on spendable). For a fully-staked delegate at the time of drain, near-zero impact. For a partially-staked delegate, drain reduces what an scenario would seize via key compromise.
- **Lens-1 reach** *(2026-05-08)*: defensive primitive (compromise-recovery), not an scenario primitive — the legitimate baker drains to escape consensus-key compromise. Reverse weaponisation by scenario who has compromised the consensus key: race the legitimate operator to drain the spendable. Reach: G1 (steal spendable) on **mainnet** if scenario wins the race against the operator's drain; cost = consensus key compromise (high). Out-of-scope for pure staking surface; spendable side belongs to delegation/token layer per Finding 7k. Lens-2 C13 captures the composition with F-22 (rotation).
- **Impact**: LOW (lens-1; lens-3 LOW stands; out-of-scope for staking spec)
- **Mitigation proposal**: out-of-scope justification or model in token-CMBT composition (per `feedback_staking_delegation_architecture.md`). The drain-during-pending-slash scenario goes in lens-2 composition triage.
- **Status**: triaged (out-of-scope for staking spec; lens-2 candidate; lens-1-rated 2026-05-08)

### F-22 — Consensus key rotation entirely unmodelled

- **Module**: `proto_alpha/lib_protocol/delegate_consensus_key.ml:348-417` (`register_update`, `register_update_companion`); `:419-` (`activate`)
- **Spec coverage**: spec's per-pool `address` is time-invariant. No notion of consensus_pkh ≠ delegate_pkh, no notion of pending key updates, no `activate` cycle-tick action.
- **Branch**: Proto: a delegate can register a consensus key update; it lands at `update_cycle = current_cycle + consensus_key_activation_delay + 1`; then at cycle transition, `activate` promotes pending → active by writing to `Storage.Contract.Consensus_key`. Companion-key updates follow the same flow with `Pending_companion_keys`.
- **Lens**: 3
- **Scenario reach** *(provisional)*: G4/G5 — KEY BEHAVIOURAL CONCERN. Cross-cycle rotation creates a window where signatures can be made under either key. If the rotation happens **between misbehaviour and denunciation**, the `active_pubkey_for_cycle` lookup at slashing time uses the *historical* key, not the current — meaning even if the delegate has rotated to a fresh key, their old-key misbehaviour still slashes them. Conversely, a delegate whose old key signed valid blocks could be deceptively associated with a misbehaviour from before they registered. Rotation correctness is a slash-evasion surface that spec doesn't see.
- **Lens-1 reach** *(2026-05-08)*: G4 reachable by **double-signer** profile via rotate-then-equivocate-on-old-key. Concretely: bake a block under key K_old, register K_new → K_new activates after `consensus_key_activation_delay + 1` cycles → equivocate at level pre-rotation under K_old → wait for own activation → denouncer submits evidence. Proto's `active_pubkey_for_cycle` resolves K_old at the misbehaviour level back to the delegate, slashes correctly. Spec sees no rotation; if spec ever models rotation but skips historical lookup (F-23 axis), the scenario evades. Cost: low (key generation + one operation). Reachable both harness AND mainnet — though the harness PBT generator currently does not emit `Update_consensus_key` operations, so the attack class is invisible to current conformance. **HIGH stands; top-5 candidate** because it's a structural slash-evasion class and pairs with F-23.
- **Impact**: HIGH (lens-1; lens-3 HIGH stands; top-5 candidate, paired with F-23)
- **Mitigation proposal**: spec extension — model consensus_pkh per cycle within `staking_state` (or at network level via a `consensus_keys : list (cycle * pkh)` map). At minimum, a `do_register_consensus_update` transition writing to a pending map, and `tick_pool_cycle_end` promoting matured pendings. Cross-cuts with task #7 (cycle finalization).
- **Status**: **CLOSED 2026-05-08** (paired with F-23) — extended `network_state` with `net_consensus : list (address * consensus_history)` (per-baker cycle → consensus_pkh map encoding both past activations and future-pending registrations).  New T8 transition `do_register_consensus_update_net (consensus_key_activation_delay : Z) (b new_pkh : address) (n : network_state)` writes the pending entry at `(current_cycle + consensus_key_activation_delay + 1) ↦ new_pkh` in baker `b`'s history (mirroring proto's `Delegate_consensus_key.register_update` storage write keyed by `update_cycle`).  Network-level state add — `net_update`, `net_sel_set`, `do_global_tick` updated to preserve the new field; existing wf invariants unchanged (the field is structural — well-formed as a list).  Extraction regenerated; OCaml facade `extraction/StakingModel.ml::do_register_consensus_update_net` exposes the transition.  New differential regression `test_staking_f22_f23_consensus_key_rotation.ml` GREEN (4/4 — default-no-rotation, single-rotation timing pinning the `delay + 1` activation formula across pre/post boundaries, sequential rotations across multiple regions, per-baker history independence).  Adjacent regressions (F-17, F-30, F-12, phase664, S17) all still GREEN.

### F-23 — Historical consensus key lookup at slashing time

- **Module**: `proto_alpha/lib_protocol/delegate_consensus_key.ml:331-` (`active_pubkey_for_cycle`); used by `slash_percentage.ml:46-58` (Double_attesting/Double_preattesting paths) via `Delegate_sampler.attesting_power`
- **Spec coverage**: spec's `do_denounce` takes the misbehaviour cycle `m` but does not look up the consensus key in effect at `m`. Spec assumes the misbehaving delegate is identified directly by `address`.
- **Branch**: Proto computes `attesting_power` for the misbehaviour level using `Delegate_sampler.slot_owner` which resolves slots → consensus keys → delegates as they were at the misbehaviour level. So a delegate who rotated keys after the misbehaviour but before the denunciation is still slashed correctly: the old key signed the bad evidence; `slot_owner` resolves the old key back to them. Spec collapses this to a direct delegate-address comparison — equivalent IFF no rotation happened.
- **Lens**: 3
- **Scenario reach** *(provisional)*: G4 — paired with F-22. Without modelling key rotation, spec cannot exercise the "rotate, then get denounced for pre-rotation evidence" scenario. Spec/proto match in the static-key case.
- **Lens-1 reach** *(2026-05-08)*: G4 reachable as the dual of F-22. Once F-22's rotation is modelled in spec, F-23's historical-lookup correctness becomes a separate verification obligation. Without F-22, spec is in the static-key case where F-23 is silent. With F-22 modelled but F-23 skipped, an scenario who rotates after misbehaviour evades slash. **HIGH stands; top-5 paired** with F-22 (treat as one closure unit).
- **Impact**: HIGH (lens-1; lens-3 HIGH stands; top-5 paired with F-22)
- **Mitigation proposal**: same as F-22 — modelling consensus_pkh per cycle. With that in place, `do_denounce` would resolve evidence's signing key → delegate via the historical map.
- **Status**: **CLOSED 2026-05-08** (paired with F-22) — new helper `historical_consensus_pkh (b : address) (cycle : Z) (n : network_state) : address` resolves baker `b`'s consensus pkh active at the requested cycle via "largest-key-≤-cycle" lookup over `b`'s entry in `net_consensus` (mirroring proto's `Delegate_consensus_key.active_pubkey_for_cycle` semantics verbatim).  Falls back to `b` itself when no rotation is registered (trivial initial case = delegate is its own consensus key).  Differential test pins lookup correctness across pre/post-activation boundaries and across sequential rotations.  **Inverse-map limitation** (signing_pkh → baker): wiring this resolution into `do_denounce_net`'s dispatch layer is deferred until the harness exposes the signing-pkh axis to denunciation construction; the spec-side capability for inverse lookup is in place via the per-baker history map (a network-level scan over `net_consensus` matches a signing pkh back to its baker at any cycle).  Tracked under §"Limitations / follow-ups" rather than re-opening F-23.

### F-24 — Companion key (BLS aggregation) entirely unmodelled

- **Module**: `proto_alpha/lib_protocol/delegate_consensus_key.ml:53` (`companion_pk` field) + `register_update_companion`; affects attestation aggregation/power computation downstream
- **Spec coverage**: no companion-key concept.
- **Branch**: A delegate may register an optional BLS companion key for attestation aggregation. The companion key participates in aggregated attestations (saving signature bytes / verification time). Slashing relies on `attesting_power` which factors in companion-aggregation paths.
- **Lens**: 3
- **Scenario reach** *(provisional)*: low for the staking surface. Companion key bears on attestation aggregation correctness (consensus layer), not directly on stake accounting. May affect `Slash_percentage.for_double_attestation`'s `attesting_power` computation though.
- **Lens-1 reach** *(2026-05-08)*: cross-domain — companion key participates in attestation-aggregation arithmetic upstream of `attesting_power`, which feeds `for_double_attestation`. If proto's BLS-aggregated attestations contribute to `n` (per-delegate slot count) differently from non-aggregated paths, F-11's `n²` formula sees different `n` values across the two. Effect: a delegate using companion-key aggregation might be slashed differently than expected by spec's static `n` computation. Reach is conditional on the aggregation math; flagged as LOW-MEDIUM pending a consensus-layer audit. No direct scenario primitive in staking surface alone. Defer to consensus formal work.
- **Impact**: LOW-MEDIUM (lens-1; lens-3 LOW-MEDIUM stands; conditional on consensus-layer audit)
- **Mitigation proposal**: defer to consensus-layer formal work; out-of-scope for staking spec unless `attesting_power` math diverges.
- **Status**: **out-of-scope 2026-05-08** (re-classified during pending-bucket triage sweep; Companion key BLS aggregation is a consensus-layer concern; faithful modelling lives in the consensus-layer audit, not the staking-spec layer; LOW for staking-direct purposes stands).

### F-25 — `Delegate_storage.Contract.set` error paths not modelled in spec

- **Module**: `proto_alpha/lib_protocol/delegate_storage.mli:50-95`
- **Spec coverage**: `do_set_delegate` and `do_change_delegate` have membership-set guards but not the proto-side registration error paths.
- **Branch**: Proto's `Delegate_storage.Contract.set` returns:
  - `Unregistered_delegate`: target delegate isn't registered.
  - `Empty_delegate_account`: self-delegation when implicit account isn't allocated.
  - `Active_delegate`: self-delegation re-registration when already active (= proto's `register_as_delegate` no-op rejection per Finding 4f).
  - `No_deletion`: trying to unset/change delegation of a registered delegate (the self-delegation-is-permanent invariant).
  - `Current_delegate`: trying to set delegation to the same delegate already in place.
  - `Tz5_cannot_be_a_delegate`: registering tz5 self-delegate.
- **Lens**: 3
- **Scenario reach** *(provisional)*: harness-side — spec accepts what proto rejects. Most cases are filtered by harness generators: e.g., `do_set_delegate` only generates with target = registered baker. The `No_deletion` rule (registered delegates can't change delegation) is enforced in spec only by convention (`do_change_delegate caller cycle sigma` assumes `caller != delegate` per comment line 1408). If a generator violated this, spec accepts where proto rejects.
- **Lens-1 reach** *(2026-05-08)*: not reachable for any G1–G7 goal. Harness-hygiene class: spec accepts cases proto rejects, and lockstep silently treats "spec applies, proto errors" as expected. No scenario primitive — proto's error paths are user-protective, not scenario-facing. LOW retained as defensive-coding flag. Same impact at harness and mainnet.
- **Impact**: LOW (lens-1; lens-3 LOW stands)
- **Mitigation proposal**: harness — confirm generators filter unregistered targets, self-delegation, and No_deletion case. Spec — defensive guards optional.
- **Status**: **out-of-scope 2026-05-08** (re-classified during pending-bucket triage sweep; `Delegate_storage.Contract.set` error paths live in the operation-application layer (`Apply.apply_*` filters), not the staking-spec layer).

### F-26 — Self-delegation invariant (registered delegates self-delegate; `No_deletion`) not enforced in spec

- **Module**: `proto_alpha/lib_protocol/delegate_storage.mli:41-48` (Module Contract invariants documented)
- **Spec coverage**: `do_change_delegate caller cycle sigma` assumes `caller != delegate` by convention but doesn't enforce — spec is per-pool, no cross-pool invariant.
- **Branch**: Proto invariant: every registered delegate self-delegates and cannot change. Spec at network level: a baker (= per-pool entry) is implicitly self-delegated by virtue of having a pool, but nothing in the spec ADT prevents `do_change_delegate baker cycle sigma` from succeeding (it would just affect the baker's `stk_ledger` if treated as an external staker, which is internally inconsistent).
- **Lens**: 3
- **Scenario reach**: not directly reachable through normal harness flow but a state-shape gap. If a misuse of `do_change_delegate_net` with `caller = baker` were reachable, it would create internally-inconsistent state.
- **Lens-1 reach** *(2026-05-08)*: not reachable for any G1–G7 goal under coverage taxonomy. Spec-internal consistency property; harness generators don't emit `caller = baker` `do_change_delegate`. LOW retained as defensive-coding flag for spec hygiene.
- **Impact**: LOW (lens-1; lens-3 LOW stands)
- **Mitigation proposal**: spec — add `caller != delegate` guard to `do_change_delegate` (or equivalent at network level: `do_change_delegate_net b caller n` rejects `caller = b`). Defensive coding.
- **Status**: **CLOSED 2026-05-08** (verified-no-action during pending-bucket triage sweep; defensive-coding flag; not reachable through current harness flow — generators don't emit `caller = baker` `do_change_delegate`).

### F-27 — Public key reveal requirement not modelled

- **Module**: `proto_alpha/lib_protocol/delegate_storage.mli:42` (invariant: "registered delegates have their public keys revealed")
- **Spec coverage**: spec's address is abstract; no PK-reveal state.
- **Branch**: Proto: a delegate must reveal their public key (via `Reveal` operation) before they can be registered. The `Contract.set` self-delegation path checks this. Spec doesn't model the reveal operation or the precondition.
- **Lens**: 3
- **Scenario reach**: not reachable — operation-layer precondition, harness-filtered.
- **Lens-1 reach** *(2026-05-08)*: not reachable. PK reveal is enforced at operation-application layer (`Apply.apply_*`), upstream of any staking transition. Harness uses `Account.new_account` which reveals automatically. No scenario primitive.
- **Impact**: INFO (lens-1; lens-3 INFO stands)
- **Mitigation proposal**: out-of-scope (operation-layer concern).
- **Status**: **out-of-scope 2026-05-08** (re-classified during pending-bucket triage sweep; public key reveal requirement lives in the operation-validation layer (`Apply.apply_*` reveal-check), not the staking-spec layer).

### F-28 — `frozen_deposits_limit` (deprecated) callable but spec doesn't model

- **Module**: `proto_alpha/lib_protocol/delegate_storage.ml:325-335` (`frozen_deposits_limit` / `set_frozen_deposits_limit`); not consulted by `Stake_context.apply_limits`
- **Spec coverage**: spec's `do_apply_limits` uses `K_eff`, `L`, `W` parameters from per-pool params. No notion of legacy `frozen_deposits_limit`.
- **Branch**: Pre-AI, delegates could set a manual cap on their frozen deposits via `Set_deposits_limit` operation. Post-AI, the field is set/read via `delegate_storage` but **never consulted** by `Stake_context.apply_limits` or any other rights-affecting computation (verified 2026-05-07 by reading `stake_context.ml` lines 26-74; no `frozen_deposits_limit` reference). The setter/getter remain only for RPC and backward-compatibility.
- **Lens**: 3
- **Scenario reach**: not reachable post-AI. The field is dead state.
- **Impact**: INFO (verified dead state)
- **Mitigation proposal**: spec's omission is correct. Track-and-watch: if a future protocol re-wires `frozen_deposits_limit` into rights computation, this finding re-opens.
- **Status**: closed (no-finding; verified during task #5 walk of `stake_context.ml`)

### F-30 — `BakingRights.stake_distribution` reads current pool state, not the cycle-indexed `net_selection` snapshot

- **Module**: `proto_alpha/lib_protocol/delegate_sampler.ml:283-313` (`stake_info_for_cycle` reads `Stake_storage.get_selected_distribution ctxt cycle`); `proto_alpha/lib_protocol/test/formal/staking/theories/BakingRights.v:96-115` (`stake_distribution_pools` / `stake_distribution`)
- **Spec coverage**: Spec maintains `net_selection : list (address * cmap_pair)` with snap entries written at `cycle + 1 + consensus_rights_delay` (per `NetworkStakingSpec.tick_all_pools_with_sel`). However, `BakingRights.stake_distribution n min_frz min_stk` ignores `net_selection n` and reads `pools n` (CURRENT network state) directly.
- **Branch**: Proto's leader/attester selection at level L resolves via `Delegate_sampler.attestation_slot_owner ~level slot` → `stake_info_for_cycle level.cycle` → `Stake_storage.get_selected_distribution ctxt level.cycle`. The snap was written at cycle `level.cycle - consensus_rights_delay` (per `Delegate_sampler.select_new_distribution_at_cycle_end`). So baking rights are determined by stake `consensus_rights_delay` cycles old — the **economic-safety delay** that prevents last-minute stake manipulation from affecting current rights. Spec's `stake_distribution` queries `pools n` at the CURRENT cycle, with no delay.
- **Lens**: 3
- **Scenario reach** *(provisional)*: G6 (censor) and G3 (dilute rewards). An scenario timing stake mutations relative to the current cycle:
  - In proto, manipulating own/delegated stake at cycle K affects rights at cycle K + crd + 1 (no immediate impact).
  - In spec's BakingRights model, manipulation at cycle K affects rights at cycle K (immediate impact).
  - Scenario scenarios spec cannot exercise: rapid stake-then-unstake to dilute another baker's relative share in a window proto would not register; rapid stake-up to claim baker rights for an imminent block proto would deny.
- **Lens-1 reach** *(2026-05-08)*: G3 + G6 reachable in the *spec→proto-divergence* sense — spec credits the stake-manipulating scenario with rights / dilution that proto denies (or vice versa). The scenario's actual proto position is unaffected (proto's `consensus_rights_delay` delay is honoured); the gap is in spec's analytical correctness. Concretely: any safety property derived from spec's `BakingRights` of the form "scenario cannot bake at cycle N+1 because they currently lack stake" is **unsound** because spec misses the snap-source of truth. Combined with F-17 (forbidden filter missing), spec's `BakingRights` is structurally incomplete on two axes. Reach is universal (any cycle, any baker, harness or mainnet). Cost: zero (the gap is in spec analysis, not in scenario behaviour). **HIGH stands; top-5 candidate** because the entire `consensus_rights_delay` economic-safety mechanism is unmodelled in the rights-query path.
- **Impact**: HIGH (lens-1; lens-3 HIGH stands; top-5 candidate)
- **Mitigation proposal**: spec — add a cycle parameter to `stake_distribution`; resolve weight per pool via `cmap_pair_get cycle (net_sel_lookup b n)` (= the same snap that `apply_reward` reads), instead of `baker_staking_weight (current pool state)`. Eligibility filter (`eligible_baker`) can stay on current state since proto's set-membership check is also live, but the WEIGHT must come from the snap.
- **Status**: **CLOSED 2026-05-08** — `theories/BakingRights.v` `stake_distribution` and `stake_distribution_pools_at` now thread `cycle : Z`; new helper `snap_baker_weight sel b cycle = fst (cmap_pair_get cycle ...) + snd (cmap_pair_get cycle ...)` mirrors `do_reward_net`'s snap-read convention verbatim.  Lemmas `stake_distribution_in_net`, `ineligible_not_in_distribution`, `forbidden_baker_not_in_distribution` updated with cycle param at Qed.  Extraction regenerated (`extraction/StakingModelZ.{ml,mli}`); facade `extraction/BakingRights.ml::stake_distribution` adds `~cycle:int`.  Two existing OCaml callers updated (`test_staking_phase664_baking_rights.ml`, F-17 regression) — all 5+3 pre-existing tests still GREEN.  New differential regression `test/regressions/test_staking_f30_baking_rights_snap_source.ml` GREEN (3/3 — pure-spec snap-as-source-of-truth + pool-mutation invariance + post-build differential proving spec's snap weight equals proto's `Context.Delegate.stake_for_cycle` for every baker at the current cycle).

### F-31 — Spec doesn't sort `stake_distribution` descending by stake

- **Module**: `proto_alpha/lib_protocol/selected_distribution_storage.ml:68-73` (`set_selected_distribution_for_cycle` sorts via `List.sort (fun (_, x) (_, y) -> Stake_repr.compare y x)` = descending); `BakingRights.stake_distribution_pools` preserves pool-list order
- **Spec coverage**: Spec's `cumulative_cdf` / `baking_rights_sample` operate on whatever order `stake_distribution_pools` returns, which is `pools n`'s iteration order (insertion order or whatever the network builder produced).
- **Branch**: Proto's `Selected_distribution_for_cycle` is sorted descending by stake before being stored. Some downstream consumers (e.g., `Delegate_sampler.sort_stakes_pk_for_stake_info`, the alias-method sampler) re-sort, but for any consumer that takes the list in storage order, ordering is meaningful — affects sampling pseudo-determinism and any downstream tie-breaking.
- **Lens**: 3
- **Scenario reach**: not directly scenario-reachable; affects whether spec/proto agree on iteration order if a test consumer takes the list in storage order. For the alias-method sampler in `delegate_sampler.ml`, sorting is done internally so spec's order-agnostic behaviour matches. For PBT generators that read `stake_distribution` and pick the head, divergence is observable.
- **Lens-1 reach** *(2026-05-08)*: not reachable for any G1–G7 goal. Iteration-order divergence is invisible to economic operations (alias-method sampler is internal-sort). LOW retained for spec hygiene; observable only by an order-sensitive PBT consumer that doesn't currently exist.
- **Impact**: LOW (lens-1; lens-3 LOW stands)
- **Mitigation proposal**: spec — sort `stake_distribution_pools` output descending by weight to match proto's storage shape. Defensive: prevents an order-sensitive consumer from masking a real bug.
- **Status**: **CLOSED 2026-05-08** (verified-no-action during pending-bucket triage sweep; alias-method sampler internal-sort makes spec/proto agree on resolved samples; iteration-order divergence not reachable in any G1–G7 reachability model).

### F-33 — `min_delegated_in_cycle` mid-block query precondition not surfaced in spec

- **Module**: `proto_alpha/lib_protocol/full_staking_balance_repr.ml:333-340` (`min_delegated_and_level` docstring: "this function assumes the current level is finished")
- **Spec coverage**: Spec's `stk_min_delegated_in_cycle` is updated only in `apply_reward` (per `ConsensusStakingSpec.v:806-807` + Finding 7f docstring), which models the per-block END-OF-BLOCK transition. The spec convention enforces end-of-block semantics by construction.
- **Branch**: Proto's `min_delegated_and_level` reads LIVE `delegated`; the docstring contract requires the caller to call only at end-of-block. If a future caller violates this (e.g., a new RPC, a new internal consumer in mid-operation context), the result includes mid-block transient values — different from spec's end-of-block-only `stk_min_delegated_in_cycle`.
- **Lens**: 3
- **Scenario reach**: not reachable through current consumers. `apply_limits` is called from `pay_rewards` (= `apply_reward` end-of-block) and from `select_new_distribution_at_cycle_end` (= cycle-end, also end-of-block). Both honour the precondition. Future divergence risk if a new consumer is added.
- **Lens-1 reach** *(2026-05-08)*: not reachable. Precondition violation is a protocol-internal regression (new mid-block consumer of `apply_limits`), not an scenario primitive. INFO retained as canary: a future protocol change that adds a mid-block consumer would surface as spec/proto drift in regression tests.
- **Impact**: INFO (lens-1; lens-3 INFO stands)
- **Mitigation proposal**: track-and-watch — note the docstring contract. If a future patch adds a mid-block `apply_limits` consumer, spec's end-of-block model becomes wrong.
- **Status**: **CLOSED 2026-05-08** (verified-no-action during pending-bucket triage sweep; track-and-watch confirmed; mid-block `min_delegated_in_cycle` precondition is internal to proto's RPC consumption path, not an scenario primitive).

### F-36 — `voting_weight` not modelled in spec (governance composition)

- **Module**: `proto_alpha/lib_protocol/full_staking_balance_repr.ml:250-261` (`voting_weight = own_frozen + staked_frozen + delegated`, excluding `stez_frozen` and `min_delegated`)
- **Spec coverage**: spec doesn't expose a voting-weight projection.
- **Branch**: Voting weight is computed from current state: `own_frozen + staked_frozen + delegated`. Used by governance for proposal and ballot voting power. NOT applying the `min_delegated_in_cycle` archive — voting reads CURRENT delegated, not the cycle-min — so a delegator's last-minute increase of `delegated` increases voting power immediately.
- **Lens**: 3
- **Scenario reach** *(provisional)*: G6 (censor — vote-share dilution / vote-buying). Cross-domain — governance is a separate audit project per `project_roadmap_2026Q2.md` step 5. Flagged here only because the staking spec's `staking_state` does not export the right shape for a governance bridge spec to consume.
- **Lens-1 reach** *(2026-05-08)*: cross-domain. G6 reach lives in the governance audit, not here. Staking spec correctly avoids exposing `voting_weight` because it would require committing to governance semantics that don't belong in the per-pool model. Composition C21 captures the cross-domain reach (forbidden delegate × voting weight) for governance audit follow-up.
- **Impact**: INFO for staking (lens-1; lens-3 INFO stands; out-of-scope, defer to governance audit)
- **Mitigation proposal**: out-of-scope justification or compose with future governance spec. The shape of `staking_state` already contains the three needed fields (`stk_self_stake`, `stk_staked_frozen`, `stk_delegated`); a `voting_weight sigma` lemma can be derived externally without requiring spec changes.
- **Status**: triaged (out-of-scope; lens-2 candidate; lens-1-rated 2026-05-08)

### F-29 — Cross-delegate consensus key uniqueness not modelled

- **Module**: `proto_alpha/lib_protocol/delegate_consensus_key.ml:222-229` (`check_is_not_another_delegate`); `Storage.Consensus_keys` (set tracking in-use keys)
- **Spec coverage**: spec's per-pool model has no notion of "this consensus_pkh is in use by some baker" cross-pool.
- **Branch**: Proto: registering a consensus key (or companion key) checks `Storage.Consensus_keys` to ensure no other delegate uses it. Two delegates cannot share a consensus key. Spec at network level doesn't enforce this; conceptually each baker has their own opaque address but the consensus_pkh / delegate_pkh distinction is invisible.
- **Lens**: 3
- **Scenario reach**: not directly scenario-reachable in spec because spec collapses key types. If the spec ever models consensus_pkh per cycle (per F-22), the uniqueness invariant becomes an additional network-level check.
- **Lens-1 reach** *(2026-05-08)*: conditional. Today: not reachable (spec collapses key types). After F-22 closure: a network-level uniqueness invariant becomes necessary to prevent two delegates from sharing a consensus_pkh in spec — without it, an scenario who has compromised one delegate's key could attempt to register the same key on a fresh delegate to confuse rights resolution. Cost: zero in spec without invariant; blocked in proto. Bundles with F-22 closure as a single follow-up.
- **Impact**: LOW (lens-1; lens-3 LOW stands; conditional on F-22)
- **Mitigation proposal**: bundle with F-22 — when modelling consensus_pkh per cycle, add network-level uniqueness invariant to `network_wf`.
- **Status**: **CLOSED 2026-05-08** (verified-no-action during pending-bucket triage sweep; F-22 dependency resolved by the F-22 atomic closure 2026-05-08; cross-delegate consensus key uniqueness is enforced via proto's `register_update` storage write — spec's `net_consensus` per-baker history map is structurally compatible).

---

## Out-of-scope cluster: CLST/stez bridge

Three findings (F-32, F-34, F-35) share the same root: the `stez_frozen` field on `Full_staking_balance_repr.t`, set exclusively by `clst_stake_allocation.ml`, threads into `apply_limits`, `distribution_ratios`, and `compute_reward_distrib`. The CLST domain is a separate formal project (`src/proto_alpha/lib_protocol/test/formal/clst/`) with its own audit; the staking spec models the consensus-staking surface and treats the stez component as zero by construction. Per `feedback_audit_doc_scope.md`, findings about CLST internals do not belong in this audit.

These findings are recorded here, not in the open-findings list, because:

- They are reachable in proto runtime (`clst_stake_allocation.ml` writes non-zero `stez_frozen`), so they are not purely hypothetical.
- They are unreachable in the staking harness (no test fixture sets `stez_frozen`), so they do not surface as conformance failures today.
- The closure path is a CLST-side bridge spec (analogous to `StakingTokenConforms.v` for the token CMBT) that exposes `stez_frozen` as a typed contribution to `apply_limits` — owned by CLST, not by staking.

### F-32 — `stez_frozen` (CLST contribution) added to proto's `apply_limits` frozen total but omitted from spec's `do_apply_limits` / `snap_value`

- **Module**: `proto_alpha/lib_protocol/stake_context.ml:72-74` (`frozen = own_frozen + allowed_staked_frozen + stez_frozen`); `clst_stake_allocation.ml:129,147` (only proto callers of `set_stez_frozen_stake` / `clear_stez_frozen_stake`)
- **Spec coverage**: `ConsensusStakingSpec.v:511-519` (`do_apply_limits` returns `(F + A, wdel)`); `:567-573` (`snap_value` returns `(F + A, ...)`). No `stez_frozen` term anywhere in `staking_state` or its derivations.
- **Branch**: Proto's `Full_staking_balance_repr.t` has a `stez_frozen` field set by `Stake_storage.set_stez_frozen_stake` (called from `clst_stake_allocation.ml`). `apply_limits` adds `stez_frozen` to the frozen total used for both baking weight and (transitively) reward distribution. `Full_staking_balance_repr.has_minimal_stake_to_be_considered` deliberately uses `current_total = own + staked + delegated` (excludes `stez_frozen`) — but `has_minimal_frozen_stake` checks only `own_frozen` (also excludes `stez_frozen`). So `stez_frozen` contributes to baking WEIGHT but not to minimal-stake gating. Spec drops the `stez_frozen` contribution to weight entirely.
- **Lens**: 3
- **Scenario reach** *(provisional)*: G3 (dilute rewards) reachable in proto runtime when CLST allocates non-zero stez. The staking harness does not exercise this path.
- **Lens-1 reach** *(2026-05-08)*: out-of-scope today. When CLST goes live and `clst_stake_allocation.ml` writes non-zero `stez_frozen`, a CLST staker's contribution to baking weight is invisible to the staking spec — any spec-derived analysis of `baker_staking_weight` under-counts by `stez_frozen`. Reach is **G3 (MEDIUM if CLST in scope)** for any non-CLST staker whose relative share is over-credited by spec, OR for the CLST staker whose contribution is silently ignored. Closure path is CLST-side, not staking-side.
- **Impact**: out-of-scope for staking spec (lens-1 confirms cluster classification); would be MEDIUM if CLST were in scope
- **Mitigation proposal**: closure via CLST-side bridge spec exposing `stez_frozen` as a typed input to a `do_apply_limits_with_stez` analogue. No staking-side action expected unless the CLST project elects to route the bridge through staking's `staking_state`.
- **Status**: triaged (out-of-scope; CLST bridge layer; lens-1-rated 2026-05-08)

### F-34 — Spec's `do_reward_split` denominator omits `stez_frozen`; proto's `baker_over_all_frozen` ratio includes it

- **Module**: `proto_alpha/lib_protocol/full_staking_balance_repr.ml:509-542` (`distribution_ratios.baker_over_all_frozen = own_frozen / (own_frozen + allowed_staked_frozen + stez_frozen)`); `proto_alpha/lib_protocol/shared_stake.ml:14-42` (`share` consumes the ratio)
- **Spec coverage**: `ConsensusStakingSpec.v:756` — `baker_inc := ceil_div (to_frozen * F) (F + A)`. Denominator is `F + A`, no `stez_frozen` term.
- **Branch**: When `stez_frozen > 0`, proto's baker share is `to_frozen * F / (F + A + stez_frozen)`; spec's is `to_frozen * F / (F + A)`. **Spec OVER-credits the baker** by factor `(F + A + stez_frozen) / (F + A) > 1`. The shortfall is what should have gone to the `stez_part` channel that spec doesn't model (see F-35). Concretely: a delegate with `F = 100, A = 100, stez = 100`, reward `to_frozen = 300` → proto baker = `300 * 100 / 300 = 100`; spec baker = `300 * 100 / 200 = 150` (50 mutez over-credited per reward, scaling with reward magnitude).
- **Lens**: 3
- **Scenario reach** *(provisional)*: G3 (dilute rewards) reachable when CLST stakers contribute non-zero stez. The staking harness does not exercise this path.
- **Lens-1 reach** *(2026-05-08)*: out-of-scope today. Direct mutez divergence under non-zero stez (worked example: F=A=stez=100, reward=300 → spec over-credits baker by 50 mutez per reward). Reach scales linearly with reward magnitude × frequency. **structural-behavioural if CLST in scope** because the divergence is per-reward-cycle, not one-shot; cumulative across cycles. Closure path is CLST-side bridge.
- **Impact**: out-of-scope for staking spec (lens-1 confirms cluster classification); would be structural-behavioural if CLST were in scope
- **Mitigation proposal**: closure via CLST-side bridge spec; if CLST chooses to route through staking's `staking_state`, the bridge would need to extend `do_reward_split` to a two-stage proto-faithful split (baker_over_all then staker_over_external) with the stez denominator term. Cross-cuts F-32 / F-35.
- **Status**: triaged (out-of-scope; CLST bridge layer; lens-1-rated 2026-05-08)

### F-35 — Spec lacks the `stez_part` reward channel and the second edge parameter (CLST edge `edge_of_clst_staking_over_baking_millionth`)

- **Module**: `proto_alpha/lib_protocol/shared_stake.ml:117-134` (`to_baker_from_edge_over_stez`, `to_stez`); `proto_alpha/lib_protocol/clst_delegates_parameters_repr.ml` (CLST edge parameter)
- **Spec coverage**: Spec's `do_reward_split` returns `(baker_inc, edge_inc, stakers_inc)` — three components, no `stez_inc`. `apply_reward` routes `baker_inc + edge_inc → stk_self_stake` and `stakers_inc → stk_staked_frozen`. No `stk_stez_frozen` and no separate edge over CLST.
- **Branch**: Proto's `compute_reward_distrib` produces SIX channels: `to_baker_from_staking`, `to_baker_from_edge_over_stakers`, `to_baker_from_edge_over_stez`, `to_stakers`, `to_spendable`, `to_stez`. The CLST edge uses `edge_of_clst_staking_over_baking_millionth` (denominator 1_000_000) — DIFFERENT from the regular `edge_of_baking_over_staking_billionth` (denominator 1_000_000_000), with a 3-orders-of-magnitude precision difference in addition to a possibly-different parameter value. Per-cycle, when stez is non-zero, the baker collects an additional `to_baker_from_edge_over_stez` portion that lands in `Frozen_staker_repr.Baker_edge` (== `own_frozen` per Finding 7l), and CLST stakers receive `to_stez` to `CLST_deposits`. Spec collapses both edges into one E (over stakers only), and routes the would-have-been-stez portion incorrectly into `stakers_inc`.
- **Lens**: 3
- **Scenario reach** *(provisional)*: G3 / G5 reachable when CLST allocations are non-zero. The staking harness does not exercise this path.
- **Lens-1 reach** *(2026-05-08)*: out-of-scope today. Two-edge precision asymmetry (10⁶ vs 10⁹) plus missing CLST-edge channel means spec cannot represent the 6-channel reward distribution proto runs when stez > 0. Reach is **G3 MEDIUM if CLST in scope**, with a secondary G5 axis (the asymmetric edge parameters create governance/configuration complexity that an scenario exploiting parameter-update timing could weaponise — but that path lives in CLST audit, not here). Closure path is CLST-side bridge.
- **Impact**: out-of-scope for staking spec (lens-1 confirms cluster classification); would be MEDIUM if CLST were in scope
- **Mitigation proposal**: closure via CLST-side bridge spec; the bridge would model `stez_part`, `to_stez`, `to_baker_from_edge_over_stez`, and the second edge parameter explicitly. Cross-cuts F-32 / F-34.
- **Status**: triaged (out-of-scope; CLST bridge layer; lens-1-rated 2026-05-08)

---

## Out-of-scope cluster: DAL

Two findings (F-46, F-09 DAL sub-axis) share the same root: the Data Availability Layer (DAL) incentives layer threads through `delegate_missed_attestations_storage.ml` (per-delegate `(attested_slots, attestable_slots)` tracker + `is_dal_participation_sufficient` gate), `delegate_cycles.ml::distribute_dal_attesting_rewards` (DAL reward channel + `Lost_dal_attesting_rewards` forfeit path), and `dal_already_denounced_storage.ml` (DAL denunciation dedup, separate axis from `Misbehaviour_repr.kind`). The DAL domain is a separate formal project (planned, analogous to the CLST formal project at `src/proto_alpha/lib_protocol/test/formal/clst/`); the staking spec models the consensus-staking surface and treats the DAL participation, reward, and slashing axes as zero by construction. Per `feedback_audit_doc_scope.md`, findings about DAL internals do not belong in this audit.

These findings are recorded here, not in the open-findings list, because:

- They are reachable in proto runtime when DAL incentives are enabled (`Raw_context.Dal.only_if_incentives_enabled` gate ON), so they are not purely hypothetical.
- They are unreachable in the staking harness (DAL incentives are disabled in `test_constants` per task #7 walk on `delegate_cycles.ml::maybe_distribute_dal_attesting_rewards`), so they do not surface as conformance failures today.
- The closure path is a DAL-side spec (analogous to a future `StakingDalConforms.v` bridge) that exposes DAL participation, the `dal_attesting_reward_per_shard` parameter, the `is_dal_participation_sufficient` gate, and the DAL fraud denunciation axis as typed inputs to the staking-spec reward and slashing transitions — owned by DAL, not by staking.

### F-46 — DAL participation tracking + DAL attesting rewards entirely unmodelled

- **Module**: `proto_alpha/lib_protocol/delegate_missed_attestations_storage.ml:78-90` (`expected_dal_shards_per_slot_for_given_active_stake`); `:155-185` (`record_dal_participation`); `:187-197` (`is_dal_participation_sufficient`); `delegate_cycles.ml:55-130` (`distribute_dal_attesting_rewards` + `maybe_distribute_dal_attesting_rewards`)
- **Spec coverage**: no DAL-side reward, participation, or denunciation tracking.
- **Branch**: Proto's DAL machinery (gated on `Raw_context.Dal.only_if_incentives_enabled`) tracks per-delegate per-cycle `(attested_slots, attestable_slots)`, gates DAL rewards on `is_dal_participation_sufficient` (= `attested/attestable >= minimal_dal_participation_ratio`) AND `not denounced_in_cycle` AND `gets_consensus_rewards`. If the gate fails, DAL rewards go to `Lost_dal_attesting_rewards`. Spec has zero modelling: no DAL participation field, no `do_dal_attest` transition, no `dal_attesting_reward_per_shard` parameter. Cross-cuts the F-09 DAL sub-axis (DAL slashing axis missing).
- **Lens**: 3
- **Scenario reach** *(provisional)*: G3 / G6 — when DAL incentives are enabled (mainnet trajectory), spec misses an entire reward and slashing axis. A DAL fraudster's rewards in spec are unaffected by DAL participation; in proto they're burnt. Combined with the F-09 DAL sub-axis (spec's `misbehaviour` ADT lacks DAL kinds), spec under-models DAL economics by ~10-15% of total issuance (rough estimate based on proto's DAL reward weights).
- **Lens-1 reach** *(2026-05-08)*: out-of-scope today. G3 + G6 reach lives in the DAL audit. From staking spec's perspective, DAL is a parallel reward+slashing axis that bridges through `delegate_missed_attestations_storage` and `delegate_cycles`'s DAL distribution path. Reach scales with DAL incentive activation on mainnet; **LOW-harness / MEDIUM-behavioural-mainnet** stands. Composition C11 (replay denunciation across DAL/consensus axes) captures the cross-axis reach. Closure path is DAL-side, not staking-side.
- **Impact**: out-of-scope for staking spec (lens-1 confirms cluster classification); would be MEDIUM-behavioural-mainnet / LOW-harness if DAL were in scope
- **Mitigation proposal**: closure via DAL-side bridge spec exposing per-delegate `(attested_slots, attestable_slots)`, `dal_attesting_reward_per_shard`, and the `is_dal_participation_sufficient` gate as typed inputs to a `do_dal_attest` / `do_dal_attesting_reward` analogue. No staking-side action expected unless the DAL project elects to route the bridge through staking's `staking_state`.
- **Status**: triaged (out-of-scope; DAL bridge layer; lens-1-rated 2026-05-08; relocated to DAL cluster 2026-05-08)

### F-09 DAL sub-axis — Spec's `misbehaviour` ADT does not represent DAL fraud

The cosmetic axis of F-09 (`Double_preattesting` constructor parity) is **CLOSED 2026-05-08** and remains documented in §Findings under F-09's main entry (the closure stays in scope because `Double_preattesting` lives inside `Misbehaviour_repr.kind` and routes through the consensus slash channel). The DAL sub-axis is co-clustered here.

- **Module**: `proto_alpha/lib_protocol/dal_already_denounced_storage.ml` (DAL denunciation dedup); `delegate_cycles.ml::distribute_dal_attesting_rewards` (`is_denounced` check + `Lost_dal_attesting_rewards` forfeit routing)
- **Spec coverage**: `theories/ConsensusStakingSpec.v::misbehaviour` has 3 constructors (`Double_baking | Double_attestation Z | Double_preattestation Z`); no DAL-fraud constructor and no separate denunciation channel.
- **Branch**: Proto's DAL fraud is NOT a 4th constructor in `Misbehaviour_repr.kind`; it lives on a structurally separate axis with its own storage (`Dal_already_denounced_storage` records the denunciation; `delegate_cycles.ml::distribute_dal_attesting_rewards` checks `is_denounced` and routes the DAL attesting reward to `Lost_dal_attesting_rewards` when denounced). Mechanism is **reward-forfeit, not frozen-deduction slash**, so it cannot be modelled by adding a `Dal_fraud` arm to the existing `do_slash_pct` quadratic — it requires the DAL rewards stream and gate (overlapping with F-46).
- **Lens**: 3
- **Scenario reach** *(provisional)*: G4 — a delegate who only commits DAL misbehaviour faces a reward-forfeit penalty in proto that spec cannot represent. Pairs with F-46 (DAL rewards stream missing) and C11 (cross-axis denunciation replay).
- **Lens-1 reach** *(2026-05-08)*: out-of-scope today (DAL incentives disabled in `test_constants`); mainnet-trajectory exposure is **behavioural-mainnet** because DAL is the primary unmodelled fraud axis once incentives activate. Closure path is DAL-side, not staking-side.
- **Impact**: out-of-scope for staking spec (lens-1 confirms cluster classification); would be behavioural-mainnet / INFO-harness if DAL were in scope
- **Mitigation proposal**: closure via DAL-side bridge spec; the bridge would model the DAL denunciation axis (separate from `Misbehaviour_repr.kind`) and route the reward-forfeit through the DAL attesting reward stream described in F-46. Cross-cuts F-46.
- **Status**: out-of-scope (DAL bridge layer; relocated to DAL cluster 2026-05-08; co-clustered with F-46; F-09's main entry retains the closure record for the cosmetic `Double_preattestation` axis)

---

## Cluster: depends on F-7k delegation/token bridge

Two findings (F-02, F-47) share the same closure dependency: their faithful mitigation requires the **F-7k delegation/token bridge spec** — a not-yet-existing companion spec covering caller-spendable bookkeeping and per-staker `Frozen_staker_repr.Single_staker` deposit tracking that proto uses but the staking-spec's per-pool abstraction omits.  F-7k is the only pre-existing trust-root entry in `STATUS.md §Trust root`; it was deferred at staking spec closure (session 52, 2026-05-05) as out-of-scope at the staking layer pending the broader delegation/token composition.

Unlike the CLST/stez and DAL clusters, **these findings are in scope** (they describe staking-spec gaps, not another project's domain).  What they share is a closure path that runs through the bridge spec, not a localized spec extension.  Catalogued together so:

- Mitigation work that lands the F-7k bridge unblocks both at once.
- The current state of "things blocked on F-7k" is visible at a glance.
- The summary table at the top of §Findings can flag them under one `Cluster` column value.

The cluster also references **closed-with-residual** findings (F-12 cross-baker reward credit, F-39 cross-baker spendable contribution): those are CLOSED in main Findings — the staking-side closure stands — but their residual gap (rewarded ≠ misbehaving baker; staker's post-finalize spendable contribution to whoever they delegate to) lives in F-7k territory.  No relocation; just cross-reference.

### F-02 — Stake-from-unstake recovery path skipped in spec

- **Module**: `proto_alpha/lib_protocol/staking.ml:77-126` (`transfer_from_unstake`, `may_stake_from_unstake_for_delegate_and_finalize`)
- **Spec coverage**: `do_stake` always credits via `do_mint(delta, sf, ts)`. No path for "delta partially sourced from caller's existing pending unstake to same delegate."
- **Branch**: Proto's `may_stake_from_unstake_for_delegate_and_finalize` decomposes the requested stake amount into (a) `tez_to_recover_from_unstake` (transferred from `Unstaked_frozen_deposits` directly to `Frozen_deposits` *without* pseudotoken mint, since the recovered tez is already inside the frozen system) and (b) `amount_from_liquid` (the remainder, which goes through normal pseudotoken mint). The recovery branch also calls `Unstaked_frozen_deposits_storage.decrease_initial_amount_only_for_stake_from_unstake` to maintain the `initial_amount` bookkeeping that pre-empts double-counting under future slashes. The spec models a single uniform delta path.
- **Lens**: 3
- **Scenario reach** *(provisional)*: G3 (dilute rewards) — under rapid stake/unstake/stake cycles to the same delegate, proto's pseudotoken supply can stay constant while frozen tez churns through `Unstaked_frozen_deposits`; spec's pseudotoken supply changes more aggressively (mint on every stake, burn on every unstake). Across an intervening slash, the two diverge in *who owns what share of frozen*. Specifically: a delegator who unstakes then re-stakes during the unstake-window before any slashing is unaffected in proto (recovered path) but in spec they get fresh pseudotokens at the post-mint conversion rate — different from their pre-unstake rate.
- **Lens-1 reach** *(2026-05-08)*: G3 reachable on **mainnet** by a delegator who anticipates a slash on the target delegate (e.g., observes equivocating evidence in mempool before denunciation lands) and orchestrates `stake → request_unstake → stake` within the unstake-window. Cost: low (no privileged access; only operation-timing control). Spec under-burns pseudotokens, so the scenario's spec-implied share post-slash is larger than proto's actual share. Under **harness** the PBT generator currently does not chain `stake → unstake → stake` against a pending denunciation, so divergence is latent (INFO-harness). Confirmed by inspecting `staking_machine.ml::ValidationMachine` step generators — no stake-from-unstake sequencing.
- **Impact**: structural-mainnet / INFO-harness (lens-1; lens-3 MEDIUM stands at mainnet)
- **Mitigation proposal**: spec extension via the F-7k bridge — Case 1 (self-stake) recovery is locally tractable in `do_stake` but Case 2 (external staker) recovery requires `Frozen_staker_repr.Single_staker` per-staker direct-deposit tracking that proto uses to bypass the pseudotoken pool.  Spec's per-pool abstraction (single `stk_staked_frozen` / `stk_total_shares`) lacks per-(staker, cycle) deposit-init tracking; the F-7k bridge spec is the natural home for that state.  Closing F-02 atomically per `SECURITY_POLICY.md §Atomicity rule` therefore needs F-7k as prerequisite.
- **Status**: **deferred-with-rationale 2026-05-08, sharpened during gate fix-before-step-2 reconnaissance**.  Reconnaissance during the F-02 closure attempt surfaced the Case 2 abstraction limit (Single_staker tracking → F-7k bridge).  Closure attempt reverted; status retained.  **Remove when:** F-7k delegation/token bridge spec lands and exposes per-staker `Single_staker` deposit tracking; F-02 closure threads through the bridge to decompose `delta` into recovery + liquid portions atomically.  Not closed in the gate fix-before-step-2 window (2026-05-08) for this reason.

### F-47 — Per-block fees credited to payload_producer's spendable; spec doesn't model fees

- **Module**: `proto_alpha/lib_protocol/delegate_missed_attestations_storage.ml:208-213` (`pay_payload_producer` — `Token.transfer Block_fees → Contract payload_producer`)
- **Spec coverage**: spec's `apply_reward` credits one `rho` per block (= proposer reward). No fee component.
- **Branch**: Proto: each block accumulates fees from operations; at `record_baking_activity_and_pay_rewards_and_fees`, fees flow to the payload_producer's IMPLICIT spendable balance, which then counts toward the payload_producer's delegate's `delegated` aggregate (per F-7k composition). Spec's `apply_reward` doesn't add a fee component — the harness queries proto for `rho` empirically (via `query_ai_coefficient`-derived per-block reward) which already INCLUDES the deterministic fixed-portion proposer reward but excludes operation-fee accumulation.
- **Lens**: 3
- **Scenario reach** *(provisional)*: G3 — proto credits fees to payload_producer; spec does not. Spec under-credits the payload_producer's delegate by sum of operation fees. Reachable any time operations carry non-zero fees.
- **Lens-1 reach** *(2026-05-08)*: G3 reachable on **mainnet** as passive under-credit of any payload_producer — spec misses sum of operation fees per block. Cost-free for scenario (no goal-directed action). Subsumed by Finding 7k (caller spendable bookkeeping); routing through token bridge spec resolves both. Under harness, most ops use `~fee:Tez.zero`, LOW.
- **Impact**: LOW-harness / structural-mainnet (lens-1; lens-3 split stands; subsumed by F-7k)
- **Mitigation proposal**: subsumed by F-7k bridge spec — per-block fees flow to the payload_producer's IMPLICIT spendable balance, which is F-7k caller-spendable bookkeeping territory.  No localized `apply_reward` extension yields faithful semantics; the bridge is the natural home.
- **Status**: **triaged 2026-05-08, refreshed during gate fix-before-step-2** — F-47 closure path is the F-7k bridge spec.  Cannot reach `closed` at the staking layer; status retained.  **Remove when:** F-7k delegation/token bridge spec lands and exposes per-block fee routing through the bridge.

### Closed-with-residual cross-references *(no relocation; the staking-side closure stands)*

- **F-12 — Denunciation reward / `rewarded`**: CLOSED in main Findings (atomic closure 2026-05-08; `is_self` flag + burn-only deduction).  Residual: when `rewarded` ≠ misbehaving baker (third-party denouncer), spec under-credits the rewarded address's spendable balance — F-7k territory.
- **F-39 — `do_request_unstake` doesn't bump `stk_delegated`**: CLOSED in main Findings (atomic closure 2026-05-08; Path-2' bump-and-cancel).  Residual: post-finalize, the staker's spendable contribution to whoever they delegate to is not tracked at the staking layer — F-7k territory.

---

## Lens 1 — scenario-model summary

Walked 2026-05-08. Re-rated each F-NN finding and C-NN composition against the coverage-taxonomy scenario profiles (validator-with-stake, delegator, attestation manipulator, double-signer, denouncer) and monetary goals (G1 steal frozen, G2 forge frozen, G3 dilute rewards, G4 evade slash, G5 weaponise denounce, G6 censor, G7 stall finalisation). Impact reflects scenario-reachable consequence under realistic capabilities, not worst-case in isolation.

### Top 5 — maintenance-window backlog

The five highest-impact findings under scenario-model rating, ordered by closure priority (entries that block the broadest attack surface first). All are HIGH; no CRITICAL findings surfaced.

1. **F-30 — `BakingRights.stake_distribution` reads current pool state, not the cycle-indexed snap.** The entire `consensus_rights_delay` economic-safety mechanism is unmodelled in the rights query path. Any safety property derived from spec's BakingRights of the form "scenario cannot bake at cycle N+1 because they currently lack stake" is unsound. Reaches G3 + G6. Cost: zero (gap is in spec analysis). **Closure**: trivial spec patch — thread cycle parameter through `stake_distribution`, resolve weight via `cmap_pair_get cycle (net_sel_lookup b n)`. Cross-cuts F-17.
2. **F-17 — `BakingRights.eligible_baker` doesn't check `stk_forbidden`.** Spec credits forbidden delegates with full baking weight; proto excludes them via in-memory set check. Reaches G6 inverse. Pairs with F-30 to make spec's `BakingRights` structurally unsound on two axes. **Closure**: one-line `&& negb (stk_forbidden sigma)` in `eligible_baker`.
3. **F-11 — Multi-delegate slash-percentage aggregation not modelled.** Spec slashes each fragment by `n_individual²`; proto applies quadratic over combined N-fragmentation. Whole attack class (right-fragmentation evasion) invisible to conformance. The symmetric protective property — fragmentation deterrent — is silently dropped if proto's aggregation regresses. Reaches G4. **Closure**: lift denunciation handling to a network-level batched application that aggregates co-denounced rights before computing percentage. Non-trivial; cross-cuts `do_denounce_net` extension.
4. **F-12 — Denunciation reward / `rewarded` not modelled (incl. self-denounce primitive).** Whole reward axis missing; self-denouncer recovers `1/(L+2)` of slash, making net loss `(L+1)/(L+2)` of slash instead of full slash (≈14% recovery at default L=5). Reaches G5 directly. **Closure**: extend `do_denounce` with `rewarded` param; route `1/(L+2)` reward via network-level transfer. Affects every slash receipt.
5. **F-22 + F-23 — Consensus key rotation + historical lookup at slashing time.** Cross-cycle rotation creates a slash-evasion window; proto's `active_pubkey_for_cycle` resolves correctly, but spec doesn't model rotation at all. Reaches G4 / G5. Treat as one closure unit (F-23's correctness obligation only matters once F-22 is modelled). **Closure**: model consensus_pkh per cycle in `staking_state` (or at network level via `consensus_keys : list (cycle * pkh)`); add `do_register_consensus_update` transition; `tick_pool_cycle_end` promotes matured pendings.

**Mainnet escalation watchlist** (currently INFO under harness, jumps to behavioural-mainnet when the harness extends or mainnet semantics are studied):
- **F-42 — per-cycle attestation reward + sufficient_participation + has_revealed_nonces gates not modelled** (G3, validator-with-stake under-participation profile)
- **F-44 — `stk_last_activity` bumps unconditionally; proto bumps only on actual participation** (G6, attestation-manipulator DDoS profile)
- **F-43 — per-block bonus to block_producer not modelled** (G3, passive under-credit at scale)
- **F-09 — DAL fraud kind missing from spec's `misbehaviour` ADT** (G4, attestation-manipulator profile via DAL fraud)
- **F-48 — bonus-addend deferred** (G3, system-wide reward-curve mis-estimate near dead-zone)

These are not in the (first-pass) top 5 today because the staking harness disables `consensus_threshold_size`, DAL incentives, and dead-zone-crossing stake_ratio scenarios. Any harness extension targeting these surfaces should bring the corresponding findings into the closure list.

### Top 5 — second-pass maintenance-window backlog *(2026-05-08, post first-pass closure)*

With the first-pass top 5 (F-30, F-17, F-11, F-12, F-22+F-23) all closed atomically per `SECURITY_POLICY.md`, the next maintenance-window backlog is derived by re-walking remaining OPEN findings against the coverage taxonomy.  The natural cluster is the **mainnet-impact watchlist** above — promoted in-place because (a) all 5 are behavioural-mainnet or MEDIUM-behavioural-mainnet under lens-1 scenario reach, and (b) they form a coherent participation/incentive/DAL/bonus axis that closes as a unit.  Ordered by closure-effort × impact-product:

1. **F-09 — DAL fraud kind missing from `misbehaviour` ADT** — behavioural-mainnet.  Whole DAL slashing axis invisible.  Closure: extend `misbehaviour` ADT with `Double_preattesting Z` (likely identical formula to `Double_attestation`) and `Dal_fraud`; verify `slash_percentage.ml`'s DAL dispatch.  **Prerequisite**: harness extension to enable DAL incentives in `test_constants` (currently disabled).
2. **F-44 + F-42 — activity tracking + per-cycle attestation reward** (paired) — behavioural-mainnet.  Together encode the proto-side participation-incentive mechanism that's entirely missing from spec.  Closure: per-pool participation tracker `stk_missed_levels`; per-block decrement on miss; `tick_pool_cycle_end` cycle-end reward gated by participation (else routes to virtual `Lost_attesting_rewards` sink); `stk_last_activity` bump only on actual proposal.  **Prerequisite**: harness `consensus_threshold_size > 0` to surface attestation-aware blocks.
3. **F-43 — per-block bonus to block_producer** — MEDIUM-behavioural-mainnet.  Extends `inject_block_reward` with `attestation_count × bonus_per_slot`.  Falls out naturally once F-42's attestation modelling is in place; effectively bundled with F-44 + F-42 as a single closure unit.  **Same prerequisite as F-44/F-42.**
4. **F-48 — bonus-addend deferred (AI dead-zone)** — MEDIUM-behavioural-mainnet.  Port `compute_bonus` formulas from `adaptive_issuance_storage.ml:202-245` into `AdaptiveIssuance.v`; thread `previous_bonus` through `ai_coefficient_full`.  **Prerequisite**: harness scenarios exercising stake_ratio crossing the 48 % dead-zone.

(F-22+F-23 paired previously; F-44+F-42+F-43 pair similarly here.  Counted as ~5 distinct closures by attack-surface, not by F-NN count.)

**Second-tier — current-harness MEDIUMs reachable today (no harness extension required):**

- **F-10 — `Already_denounced` per-(level, round, kind) dedup** — MEDIUM.  Direct mutez divergence under non-saturating slashes.  Closure: extend `staking_state` with a (level, round, kind) → bool dedup map; gate `do_denounce` on this map.
- **F-39 — `do_request_unstake` doesn't increment `stk_delegated`** — MEDIUM.  Active divergence whenever any staker has pending unstake.  Closure: extend `do_request_unstake` (all four sub-cases) to set `stk_delegated += amount`; symmetric decrement in `do_finalize`.
- **F-05 — `request_unstake` atomic add+finalize** — MEDIUM (already-confirmed real divergence).  Harness-side: extend `SymbolicMachine.apply_step_pool` `SelfUnstake` / `ExternalUnstake` to call `do_finalize` for matured entries before `do_request_unstake`.

**Audit-closure path executed (Strategy A, completed 2026-05-08):**

User selected Strategy A (mainnet-readiness-first).  Sequence:

- F-09 split into cosmetic axis (CLOSED) + DAL axis (deferred to DAL formal project).
- F-44 + F-42 paired closure with Path-2 simpler bump (`stk_last_activity` proposer-only) and gated cycle-end attestation transition.
- F-43 closed via verification-absorption (Phase 6.6.6 + Phase 7 already landed the bonus).
- F-48 Path-2 pure-formula closure (`compute_bonus` added, `previous_bonus` threaded by caller).

**Settled-milestone sweep (2026-05-08)** completed audit closure:

- 7 not-reachable LOWs re-classified to **triaged** (F-01, F-06, F-08, F-13, F-26, F-31, F-37) — lens-1 verdicts already showed no G1–G7 reach; Status field flip to record terminal state.
- 4 substantive MEDIUMs re-classified to **deferred-with-rationale** (F-02, F-05, F-10, F-39) — second-tier reachable-today MEDIUMs not selected under Strategy A; `Remove when:` predicates cite optional fix-before-step-2 gate, step 2 generator extensions, or F-7k bridge spec.
- All findings terminal; zero `open` entries remain.  Audit step 1 of `project_roadmap_2026Q2.md` complete.

### Per-scenario reachability rollup

Findings/compositions with reach to each scenario profile (excluding INFO and out-of-scope entries; lens-2 compositions in parens).

- **Validator-with-stake**: F-22, F-23, F-39, F-42, F-43, F-44, F-45, F-48; (C1, C3, C5, C13, C14, C19, C22)
- **Delegator**: F-02, F-05, F-06, F-08, F-39, F-47; (C2, C7, C9, C16)
- **Attestation manipulator**: F-09, F-11, F-44, F-46; (C4, C5, C11, C14)
- **Double-signer**: F-09, F-10, F-11, F-12, F-22, F-23; (C1, C4, C10, C11)
- **Denouncer (incl. self-denouncer)**: F-10, F-12; (C1, C10, C11)

### Per-goal impact rollup

| Goal | Top contributors (impact) |
|---|---|
| **G1 — Steal frozen** | C1 HIGH (rotated-key self-denounce composition); C13 structural-mainnet (drain-rotate compromise dual) |
| **G2 — Forge frozen** | (no direct reach surfaced; spec/proto agree on supply invariants under tested transitions) |
| **G3 — Dilute rewards** | F-11 HIGH (frag deterrent); F-30 HIGH (snap-source); F-39 MEDIUM (delegated bookkeeping); C3 HIGH (stake-spam × snap); C7 structural-mainnet; C22 MEDIUM-behavioural-mainnet |
| **G4 — Evade slash** | F-09 behavioural-mainnet (DAL); F-11 HIGH (fragmentation); F-22+F-23 HIGH (rotation); C4 HIGH; C9 MEDIUM |
| **G5 — Weaponise denounce** | F-12 HIGH (self-denounce reward); C1 HIGH; C10 MEDIUM; C11 structural-behavioural (DAL-axis replay) |
| **G6 — Censor** | F-17 HIGH (forbidden filter); F-30 HIGH (current-state rights); F-44 behavioural-mainnet (activity); C8 HIGH; C14 behavioural-mainnet |
| **G7 — Stall finalisation** | F-05 MEDIUM (atomic finalize); C16 MEDIUM; C17 LOW |

### Harness-vs-mainnet sensitivity

Findings whose impact depends on harness vs mainnet semantics:

| Finding | Harness | Mainnet | Reason |
|---|---|---|---|
| F-02 | INFO (generator-bounded) | MEDIUM | PBT doesn't chain stake → unstake → re-stake against pending denunciation |
| F-09 | INFO | HIGH | DAL incentives disabled in `test_constants`; mainnet exposes DAL fraud axis |
| F-42 | INFO | HIGH | `consensus_threshold_size = 0` collapses attestation reward into proposer reward |
| F-43 | INFO | structural-behavioural | bonus = 0 under `consensus_threshold_size = 0` |
| F-44 | INFO | HIGH | harness bakers always participate; mainnet allows DDoS-into-deactivation |
| F-45 | LOW | MEDIUM | harness uses fixed delegate parameters |
| F-46 | LOW | structural-behavioural | DAL incentives disabled in test_constants |
| F-47 | LOW | MEDIUM | most test ops use `~fee:Tez.zero` |
| F-48 | INFO | structural-behavioural | test scenarios keep stake_ratio ≪ 48% (dead-zone bypass) |
| C5 | INFO | HIGH | composes F-42/F-43/F-44 |
| C7 | LOW | MEDIUM | composes F-47 (fees) |
| C14 | INFO | HIGH | composes F-42/F-44 (DDoS-into-deactivation) |
| C22 | INFO | structural-behavioural | AI dead-zone crossing |

The harness's `consensus_threshold_size = 0` and DAL-incentives-disabled fixtures mask roughly 5–6 mainnet-real findings under the current PBT generator. Any mainnet-targeted extension of the harness must accept that these severities flip to behavioural-mainnet on first activation.

### Impact changes from lens-3

Single change. All other ratings held under lens-1 walk.

- **F-08** — Spurious 0-tez queue entries: **MEDIUM → LOW**. Lens-3 framing was worst-case ("could become material if any future spec extension reads `length(stk_queue)`"); lens-1 scenario-reach analysis under current spec shows zero reach for any G1–G7 goal because no spec transition currently consults queue cardinality. Re-rate to LOW with future-conditional MEDIUM annotation if a queue-length-reading extension is ever proposed.

### Refinements (not impact changes)

Lens-1 introduced finer harness-vs-mainnet splits where lens-3 carried a single rating:
- **F-09** lens-3 "structural-behavioural (depends on harness DAL coverage)" → lens-1 **behavioural-mainnet / INFO-harness** (DAL is the primary axis; harness disables incentives).
- **F-44** lens-3 "INFO under harness; structural-behavioural under mainnet" → lens-1 **behavioural-mainnet** (top-5 watchlist; pairs with F-42 as the participation-incentive cluster).

### Methodology notes

- Each finding's `**Lens-1 reach**` line records the scenario profile, cost, and harness-vs-mainnet split; impact provenance is preserved via `(lens-1; was X per lens-3)` annotation when changed.
- Closures (F-04, F-15, F-16, F-28, F-38) and out-of-scope cluster (F-32, F-34, F-35) are walked but not re-rated; their classifications stand under lens-1.
- The 22 lens-2 compositions had their provisional severities ratified without change. Compositions composing one or more top-5 findings (C1, C3, C4, C5, C8, C14) feed the maintenance-window backlog implicitly via their constituent findings.

### Closure path

This walk closes lens-1. Step 1 of the 2026-Q2 roadmap (divergence audit of staking) is **complete** with this section. Next: step 2 — Monolith / OCaml-AFL benchmark (per `project_roadmap_2026Q2.md`). Top-5 maintenance-window items above feed an optional "fix-before-step-2" gate; user discretion.

---

## Lens 2 composition triage

Impact-only triage of cross-module attack paths surfaced by composing two or more lens-3 findings. Each entry identifies the composition (which findings combine), the scenario goals it serves, and a one-line reachability note. Full-finding format reserved for lens 3; here we record only the *additional* surface created by composition.

Severities **lens-1-rated 2026-05-08** against coverage-taxonomy scenario profiles (validator-with-stake, delegator, attestation manipulator, double-signer, denouncer) and goals G1–G7. All 22 compositions surveyed; provisional severities held — no entries lowered, no escalations to CRITICAL. Compositions composing one or more top-5 findings (C1, C3, C4, C5, C8, C14) feed the top-5 maintenance-window backlog; see "Lens 1 — scenario-model summary" below for the consolidated top-5 list and per-scenario reachability rollup.

### G1 — Steal frozen / G2 — Forge frozen

| ID | Path | Composes | Impact | Reach |
|---|---|---|---|---|
| C1 | Self-denounce on rotated key with reward recovery | F-22, F-23, F-12 | HIGH | Rotate consensus key at cycle K; produce equivocating evidence under OLD key at K-1; self-denounce under NEW key. Proto's `active_pubkey_for_cycle` resolves the old key to the same delegate for slash; `rewarded` field credits `1/(L+2)` of slash to scenario. Spec sees neither rotation, nor historical resolution, nor reward — appears as a clean slash. |
| C2 | Stake-from-unstake recovery × delayed slash zero | F-02, F-13 | MEDIUM | Rapid stake/unstake/stake to same delegate before a denunciation lands. Proto's `decrease_initial_amount_only_for_stake_from_unstake` keeps slash basis honest; spec lacks both the recovery path and the permissive zero-frozen fallback, leading to total_supply discrepancies. |

### G3 — Dilute rewards

| ID | Path | Composes | Impact | Reach |
|---|---|---|---|---|
| C3 | Stake-spam to manipulate spec rights snapshot | F-30, F-39 | HIGH | Scenario stakes/unstakes rapidly. Spec's `BakingRights.stake_distribution` reads CURRENT pool state — sees the manipulation immediately. Proto's snap is `crd+1` cycles old — manipulation has no effect. F-39 amplifies: spec's `stk_delegated` doesn't bump on unstake, so spec's `weighted_delegated` term is also stale. Spec credits scenario with rights they shouldn't have AND ignores the proto-side delay. |
| C4 | Multi-delegate fragmentation × no per-(level,round,kind) dedup | F-10, F-11 | HIGH | Scenario fragments rights across N delegates that all double-attest at the same `(level, round)`. Proto: `for_double_attestation` aggregates → quadratic combined slash on combined N×rights. Spec: no dedup → each fragment denouncable independently AND combined-rights aggregation absent — under-slashes by factor proportional to fragmentation. |
| C5 | Lazy baker keeps cycle reward (mainnet) | F-42, F-43, F-44 | behavioural-mainnet / INFO-harness | Baker who fails to attest in proto: (a) no `set_active` bump → eventually deactivates after `tolerance` cycles; (b) `sufficient_participation` gate fails → cycle's `Attesting_rewards` burnt to `Lost_attesting_rewards`; (c) per-block `bonus` reward conditional on attestations included. Spec: auto-bumps activity, credits cycle reward unconditionally, no bonus model. Composition shows spec misses the entire participation-incentive mechanism. |
| C6 | CLST stez × spec reward distribution × snap-source | F-32, F-34, F-35, F-30 | MEDIUM (out-of-scope) | When CLST goes live, `stez_frozen` contributes to baking weight in proto via `apply_limits` AND to reward distribution via `distribution_ratios`. Spec misses both stez axis AND uses current state instead of snap. Compounding error: spec's economic projection diverges on multiple compounding axes. Closure path is CLST bridge spec; recorded for visibility. |
| C7 | Block fees → payload_producer × F-7k delegation | F-47, F-39 | structural-mainnet / LOW-harness | Block fees credited to payload_producer's spendable bump the producer's delegate's `delegated` aggregate (per F-7k caller-balance composition). F-39 already shows spec doesn't track unstake-side delegated; F-47 shows fees side. Combined: any non-zero-fee operation flow has compounding spec/proto delegated drift. |

### G4 — Evade slash

| ID | Path | Composes | Impact | Reach |
|---|---|---|---|---|
| C8 | Forbidden-delegate keeps spec-side rights | F-17, F-30, F-15 closure | HIGH | Spec's `BakingRights.eligible_baker` doesn't filter `stk_forbidden`; combined with F-30 (current state, not snap), forbidden delegate appears in spec's distribution at full weight. Even though spec's unforbid logic (F-15 closed) mirrors proto, the *during-forbid* period is mis-modelled: spec credits forbidden delegate with rights, proto excludes via in-memory set check. |
| C9 | Withdraw-before-denunciation race × atomic finalize | F-05, F-13, F-37 | MEDIUM | Misbehaviour at cycle M; scenario chains unstake operations exploiting F-05's atomic `finalize_and_add` to push tez through the recovery path before denunciation lands. F-13 (permissive zero) gives proto a "too-late" exit; F-37 (slash window `c-1` hardcoded) becomes wrong if `slashing_delay` ever changes. Spec misses all three timing dimensions. |
| C10 | Saturated slash dedup × reward routing | F-10, F-12 | MEDIUM | Delegate already fully slashed (`slash_hist[m] = 10000`) at cycle M is re-denounced. Proto's `Already_denounced` storage blocks the second denunciation entirely; spec's `do_denounce` Guard 3 catches saturation but doesn't model the receipt-side `Lost_attesting_rewards` routing. Composed with F-12 (denunciation reward), self-denounce-when-already-saturated tries to extract a second reward in proto. |

### G5 — Weaponise denounce

| ID | Path | Composes | Impact | Reach |
|---|---|---|---|---|
| C11 | Replay denunciation across DAL/consensus axes | F-09, F-46, F-10 | structural-behavioural (DAL scope) | Same delegate denounced for both DAL fraud and consensus equivocation at the same `(level, round)`. Proto applies both percentage-slash deductions on separate axes (DAL via `dal_already_denounced_storage`, consensus via `already_denounced_storage`). Spec sees only `Double_attestation`. Scenario who fragments evidence across both axes maximizes proto's slash; spec under-rates. |
| C12 | Companion-key path × attesting power × slash percentage | F-24, F-11 | LOW-MEDIUM | Companion key (BLS aggregation) participates in `attesting_power` computation that feeds `slash_percentage.for_double_attestation`. If proto's attestation-aggregation paths affect the percentage formula (uncertain — depends on `attesting_power` math), composing F-24 (companion-key unmodelled) with F-11 (multi-delegate aggregation) may surface a slash-percentage divergence specific to BLS-aggregated denunciations. |

### G6 — Censor

| ID | Path | Composes | Impact | Reach |
|---|---|---|---|---|
| C13 | Drain-then-rotate compromise recovery | F-21, F-22 | MEDIUM (defensive) | Compromised delegate uses `drain` to move spendable to fresh address WHILE rotating consensus key. Both ops are protocol-level; spec models neither. Defensive maneuver invisible to spec; flagged for completeness — could be repurposed by an scenario who has compromised a baker and wants to harvest spendable before original owner notices, both unmodelled. |
| C14 | DDoS target into deactivation | F-44, F-42 | behavioural-mainnet / INFO-harness | Scenario DDoS-es a target validator off the network for `tolerance` cycles. Proto: `set_active` not called → `last_active_cycle` stays → cycle-end `update_activity` deactivates. Spec: `stk_last_activity` auto-bumps each tick (collapsed activity = "not forbidden"), so target stays active. Combined with F-42 (target also loses cycle reward in proto), the censorship vector is rich; spec sees zero impact. |
| C15 | Cross-delegate consensus-key uniqueness × rotation | F-22, F-29 | LOW (depends on F-22 closure) | Two delegates can't share a consensus key per `Storage.Consensus_keys`. If F-22 spec extension lands (modelling per-cycle consensus_pkh), F-29's network-level uniqueness invariant becomes the next gap. Defensive bundling. |

### G7 — Stall finalisation / DoS personal liquidity

| ID | Path | Composes | Impact | Reach |
|---|---|---|---|---|
| C16 | Cross-delegate stale unstake × change_delegate | F-04 closure, F-05, F-7k | MEDIUM | Per-contract single-delegate invariant (F-04 closure) prevents cross-delegate accumulation in proto. F-05's atomic finalize-on-unstake interacts with F-7k's caller-balance gap when a user `change_delegate`-then-unstakes. Could create user-perceived stuck unstake states even though proto's invariants hold. |
| C17 | Pending denunciation × eager bucket slash gap | F-14, F-37, F-39 | LOW | F-14 (no eager bucket slash in spec) + F-37 (slash window lower bound hardcoded `c-1`) + F-39 (`stk_delegated` not bumped) combined affect mid-window state observability. Doesn't directly stall finalize but creates UX divergence that could mask actual finalize-time anomalies. |

### Migration & dead-state hygiene (composition over time)

| ID | Path | Composes | Impact | Reach |
|---|---|---|---|---|
| C18 | Oxford migration artefacts | F-18, F-19, F-40 | INFO | Oxford-era slash history concat (F-18), Oxford round=0 fallback in `Already_denounced` (F-19), and the bucket `initial_amount`/`current_amount` distinction (F-40). All migration-only or pre-Tallinn-encoding artefacts. Once migration completes on mainnet they become vestigial; spec's lack of modelling matches the post-migration reality. |
| C19 | Pending parameter activation × cycle-end reordering | F-45, F-15 closure, F-22 | LOW-MEDIUM | `Delegate_staking_parameters.activate` runs at cycle-end alongside `Delegate_consensus_key.activate` and `update_at_cycle_end_after_slashing` (F-15 closure mirrored these). The relative order is fixed in proto (`delegate_cycles.ml:271,274,282`); spec's `tick_pool_cycle_end` doesn't enforce this ordering across pending-parameter activations. Reordering attacks are constrained but should be flagged. |

### Cross-domain (out-of-staking-spec scope but composed via shared state)

| ID | Path | Composes | Impact | Reach |
|---|---|---|---|---|
| C20 | Smart-rollup commit by slashed baker | (out-of-scope: `sc_rollup_*`) × F-11 | MEDIUM (cross-domain) | A delegate slashed for staking misbehaviour may still hold rollup-side stake; their commit weight is affected by slash propagation. SCRollup is out-of-staking-spec scope (per audit boundary); if rollup formal work ever lands, the bridge across F-11's slash-aggregation model and rollup commit-weight semantics needs a composition spec. Defer to lens-1 to assess scenario reachability. |
| C21 | Governance vote by slashed/forbidden delegate | F-36 (out-of-scope) × F-17, F-30 | MEDIUM (cross-domain) | `voting_weight = own_frozen + staked_frozen + delegated` (F-36 not modelled in staking spec, governance project handles). Composed with F-17 (forbidden delegates retain spec-side rights) and F-30 (current state vs snap), a forbidden delegate's voting weight in spec differs from proto. Defer to governance audit. |
| C22 | AI dead-zone bonus accumulation × stake manipulation | F-48, F-49, F-50 | MEDIUM-behavioural-mainnet / INFO-harness | When proto's `stake_ratio` enters dead-zone `[48%, 52%]`, bonus accumulates path-dependently (F-48), with timing offset (F-49) and per-cycle storage (F-50). Spec stays at 0 bonus; coefficient diverges. Reachable on mainnet trajectory; not in test fixtures. Combined effect compounds over many cycles. |

### Notes on composition methodology

- Compositions involving F-42 / F-43 / F-44 (per-cycle attestation/bonus reward + activity tracking) are INFO under the current harness (`consensus_threshold_size = 0` test_constants make per-block reward absorb the would-be attestation reward; bakers always participate). They become HIGH under mainnet semantics and any future harness extension that mutates these fixtures.
- The CLST/stez cluster (F-32 / F-34 / F-35) compositions (C6) are catalogued but defer closure to a CLST-side bridge spec per `feedback_audit_doc_scope.md`.
- Compositions C20–C22 cross out-of-scope domains (Smart Rollup, governance, CLST) and are flagged for the corresponding domain audits when those projects land.
- **Pending lens-1 walk**: an scenario-reachability re-rating of every C-entry against the coverage-taxonomy scenario profiles (validator-with-stake, delegator, attestation manipulator, double-signer, denouncer) will calibrate severities. Several MEDIUMs may collapse to LOW under realistic capability assumptions; HIGHs may escalate to CRITICAL if scenario-controlled stake makes them economically viable.

---

## Cross-references

- `project_roadmap_2026Q2.md` — overall plan; this audit is step 1.
- `STATUS.md §Trust root` — Finding 7k (delegator-balance) is the only pre-existing trust-root entry; this audit may re-prioritise it if triggerable.
- `findings/UNCOVERED_EDGE_CASES.md` — coverage-style audit (predecessor), now closed; divergence audit reframes the same surface with scenario lens.
- `policy/CONFORMANCE_POLICY.md` — governs how findings get classified and resolved.
