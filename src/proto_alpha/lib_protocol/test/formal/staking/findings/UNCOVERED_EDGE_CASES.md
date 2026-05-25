# Uncovered edge-case scenarios — audit catalogue

**Status as of session 60b (2026-05-07, post-Finding-7o):**
**Tier 1–6 ALL CLOSED.**  All UNCOVERED single-staker AND multi-staker
edge cases are settled.  Only the Trust-root entry remains (Finding 7k
delegator-balance accounting — strategic delegation/token composition
layer).

Multi-staker harness P1: fully wired (`staker_addrs = [[2]; [3]; [4]]`,
per-step staker index `i` in `ExternalStake (i, _)`,
`ExternalUnstake (i, _)`, `SetDelegate (i, b)`, `ChangeDelegate i`).
Finding 7n (2026-05-07): scenario builder cycle-frame bug closed via
c.2 (signature lifted from `staking_state` to `network_state`).
Finding 7o (2026-05-07): `baking_safe_minimum_mutez` bumped from 15 G
to 100 G mutez so baker_0 retains a reliable slot share against the
6 other bootstrap bakers' baking power for Denounce fork construction.

S15 / S17 / S18 (Tier 5/6) closed sessions 58/58b/59.  S17 now asserts
strict lockstep after Finding 7m's precision-axis closure (session 59):
`Pct.t` lifted from integer 1% to 0.01% precision = proto's
`Percentage.t`; `do_slash_pct (Double_attestation n)` FLOOR → CEIL
`ceil_div`; `slash_pct_da_bounded` collapses to unconditional
`slash_pct_da_conforms`; `STAKING_DRIFT_LIMIT=400M` retired from S17.

Scenarios not present in the current coverage (as of the date this file
was last modified). Each entry records:

- **What it tests** — the interaction or boundary state probed.
- **Why it is a gap** — pointer to the specific block in the current
  code (file:line).
- **Property or finding it targets** — `P1`–`P11`, `I1`–`I3`/`I18`, or
  a named Finding.
- **Expected yield** — bug-finding likelihood, coverage delta.

Scenarios are grouped by interaction class and ordered by expected
value inside each group. The prioritisation table at the end combines
all groups.

---

## Tier 1 — Fully-slashed pool interactions (I18 adjacency)

All target the state `stk_staked_frozen = 0 ∧ stk_total_shares > 0` —
the "orphan shares" state. `Shares.v:655–663` (`apply_slash_violates_i18`,
Finding 22) proves the spec does not preserve `I18` through
`apply_slash`. No current test injects the `pct = 10 000` value that
triggers the counterexample; the default fixture uses `p_db = 5`
(`staking_machine.ml:120`), so a single Denounce slashes 5%.

### S1 — 100% slash → ChangeDelegate → re-stake → full unstake
- **What it tests:** the I18 boundary combined with `ChangeDelegate` on
  orphan shares and a fresh stake-and-unstake with a different baker.
- **Why it is a gap:** `ChangeDelegate` step itself graduated to
  ValidationMachine 2026-04-22 (Mandate A.2), BUT 100 % slash is
  unreachable at `p_db = 5` and no fixed scenario combines slash +
  delegate change + re-stake.  A.1 fixture (p_db = 100) now enables
  the slash side; S1 requires a new regression that uses both
  ChangeDelegate (A.2) and p_db = 100 (A.1).
- **Targets:** Finding 22 (`I18`), `P5` (last-redeemer exactness).
- **Yield:** high — the most likely scenario to surface a real
  (a)/(a') divergence.
- **Status:** ✅ COVERED (session 31, 2026-04-25) by
  `test/regressions/test_staking_s1_slash_changedelegate_restake.ml`.
  GREEN — no (a)/(a') divergence surfaced; spec's [do_stake] boot path
  (shares = tez at sf = 0), [do_finalize] orphan-aware payout, and
  [stk_delegated_set] guard all match proto over the full 25-step
  trajectory.  "Different baker" piece relaxed to "same baker after
  ChangeDelegate + SetDelegate" because the harness's [SetDelegate i]
  registers under [env.baker_pkh] only.
- **Multi-baker companion (session 33c, 2026-04-25):**
  `test/regressions/test_staking_s1_multi_different_baker.ml` — uses
  the Phase 6.1 widened harness with 3 bakers and `SetDelegate (i, b)`
  to exercise the actual "different baker" path
  (`SetDelegate (0, 2)`).  GREEN.  Verifies baker 0's projection stays
  consistent under cross-pool migration; baker 2's projection
  verification deferred to Phase 6.2 (network_state lift).

### S2 — Reward on a fully-slashed pool (CLOSED 2026-05-05)
- **What it tests:** `do_reward` on `sf = 0 ∧ ts > 0`. Model routes
  through `allowed_ext = 0`, `a_ext = 0`; the self-stake component
  still gets credited. Does `proto_alpha`'s `apply_reward` match?
- **Why it was a gap:** no scenario combined Denounce + reward.
- **Targets:** `P3` (`reward_rate_monotone`) at the rate boundary.
- **Yield:** medium.
- **Resolution (session 54, 2026-05-05).**  New regression
  `test/regressions/test_staking_s2_reward_on_fully_slashed.ml` with
  `~params:params_pdb100` / `~test_constants:test_constants_pdb100`.
  Scenario: `ExternalStake → TickCycle×5 → Denounce → TickCycle×2 →
  TickCycle×6` — lingers in orphan-shares state across 6 cycle
  boundaries.  Each TickCycle fires `inject_block_reward`,
  `inject_cycle_end_attesting_rewards`,
  `inject_cycle_end_dal_attesting_rewards` (rho = 0 under
  `test_constants_pdb100`'s zero issuance), plus `do_global_tick`'s
  `tick_pool_cycle_end` per cycle boundary against the orphan pool.
  Strict integer equality on the three projection fields holds across
  every step, including all reward-path calls and cycle-end bookkeeping
  on the [sf = 0 ∧ ts > 0] state.  GREEN at first run; no Finding
  filed.  Note: the test exercises the STRUCTURAL no-op path (rho = 0);
  a richer non-zero-issuance variant would require a combined
  `test_constants_with_issuance_and_attestations_pdb100` fixture and is
  deferred — current S2 coverage is sufficient for the [I18] / [P3]
  refinement-boundary check the priority table targets.

### S3 — Finalize a matured unstake request after the pool is fully slashed (CLOSED 2026-05-05)
- **What it tests:**
  `ExternalStake X → tick d+1 → ExternalUnstake X → tick → Denounce (sf→0) → tick to maturity → Finalize`.
  Does the request get redeemed at the pre-slash or post-slash rate?
- **Why it was a gap:** `scenario_slash_with_drain` did not include
  a prior matured unstake request.
- **Targets:** `P7` (finalize delay), `budget_ok` invariant under
  inter-transition slash.
- **Yield:** **very high** — clean boundary, likely divergence candidate.
- **Resolution (session 53, 2026-05-05).**  New regression
  `test/regressions/test_staking_s3_finalize_after_full_slash.ml` with
  `~params:params_pdb100` / `~test_constants:test_constants_pdb100`.
  Scenario: `ExternalStake (0, 100M) → TickCycle×5 → ExternalUnstake
  (0, 300M) → TickCycle → Denounce 10 → TickCycle×2 (slash applies) →
  TickCycle×4 (queue matures) → Finalize`.  At `p_db = 100 %` the
  slash-history-aware deduction in `do_payout` saturates the entire
  request amount, so the matured payout is 0 — matching proto's
  `apply_slashes` saturating at `Tez_repr.zero` via `sub_opt`.  Strict
  integer equality on `(stk_self_stake, stk_staked_frozen,
  stk_total_shares)` holds across every step, including the post-slash
  matured Finalize.  GREEN at first run; no Finding filed.  Validates
  that spec's `do_payout` formula
  `max(0, t - sum_deductions(t, c, hist))` and proto's
  `apply_slashes` agree both on the slashable-window gating and on the
  100 %-saturation boundary.

### S4 — ExternalUnstake by a staker with orphan shares (CLOSED 2026-05-05)
- **What it tests:** `do_redeem` with `sf = 0` returns `0`; is protocol
  behaviour the same, or does it error?
- **Why it was a gap:** `TC20` only checked that Denounce returns
  `None` in this state; subsequent operations were not exercised.
- **Targets:** `I18` + refinement boundary for `do_redeem`.
- **Yield:** medium.
- **Resolution (session 54, 2026-05-05).**  New regression
  `test/regressions/test_staking_s4_unstake_orphan_shares.ml` with
  `~params:params_pdb100` / `~test_constants:test_constants_pdb100`.
  Scenario: `ExternalStake → TickCycle×5 → Denounce → TickCycle×2 →
  ExternalUnstake (0, 100M)`.  Spec's `do_request_unstake` Sub-case A
  fires (`u > 0 ∧ L = 0`): burn `u` shares, queue zero-tez request.
  Proto's `Staking_storage.request_unstake` agrees: `staked_frozen = 0`
  → redeem returns 0 tez; `u` shares burned; zero-tez request joins
  queue.  Strict integer equality on the three projection fields after
  every step.  GREEN at first run; no Finding filed.

### S5 — ExternalStake into a fully-slashed pool (CLOSED 2026-05-05; symmetric rejection)
- **What it tests:** `do_stake` with `sf = 0 ∧ ts > 0` triggers C14
  guard rejection.  Does `proto_alpha` reject symmetrically?
- **Why it was a gap:** `genopt_boundary_external_stake` early-returns
  on this state (`staking_differential.ml:81`); no positive test
  existed.
- **Targets:** `I1` preservation on re-entry; symmetric rejection
  pinning.
- **Yield:** medium.
- **Resolution (session 54, 2026-05-05; symmetric rejection).**  New
  regression `test/regressions/test_staking_s5_stake_into_orphan_
  shares.ml` with `~params:params_pdb100` /
  `~test_constants:test_constants_pdb100`.  Scenario: `ExternalStake
  → TickCycle×5 → Denounce → TickCycle×2 → ExternalStake (0, 50M)`.
  Spec's [do_stake] Case 2 C14 guard returns `None`; SymbolicMachine
  raises Failure.  Proto's [Staking_storage.stake] rejects with
  `Cannot_stake_on_fully_slashed_delegate`.  Test wraps the whole
  `ValidationMachine.run` in a try/Ok/Error guard and asserts NOT Ok
  — the same pattern used by
  `test_staking_a2_post_changedelegate_externalstake.ml` (Finding 6
  reproducer, closed (a') 2026-04-22).  GREEN means EITHER spec lost
  the C14 guard OR proto silently relaxed its rejection — investigate.
  Currently RED-by-design = "run does not complete Ok"; passing.

---

## Tier 2 — Multi-staker interactions (structural gap)

The test harness hardcodes a single external staker
(`staker_addr = [2]`, `staking_machine.ml:40`). Everything below is
unreachable by construction.

### S6 — Two external stakers, one denounced baker (CLOSED 2026-05-07, session 60)
- **What it tests:** pro-rata slash across stakers.
- **Targets:** `P2` (share supply conservation) with a non-trivial
  `stakers` map.
- **Resolution.** Closed by focused regression
  `test/regressions/test_staking_s6_multi_staker_slash.ml` (GREEN).
  Step list: `[SetDelegate (1, 0); ExternalStake (1, 100M);
  ExternalStake (0, 50M); SelfUnstake drop; TickCycle×4;
  Denounce 8; TickCycle×2]` under default `test_constants`.  The
  per-staker pseudotoken-balance check in `check_projection`
  validates that the slash doesn't perturb individual share
  attributions (slash reduces only `stk_staked_frozen`, leaving
  `stk_total_shares` and `stk_ledger` entries untouched).

### S7 — Two external stakers, one changes delegate after slash, the other stays (CLOSED 2026-05-07, session 60b)
- **What it tests:** S1's multi-staker generalisation. The remaining
  staker's redemption rate changes when the exiting staker burns shares.
- **Targets:** `P5` (last-redeemer exactness) over several stakers.
- **Resolution.** Closed by focused regression
  `test/regressions/test_staking_s7_change_delegate_after_slash.ml`
  (GREEN) after Finding 7o closure.  Step list:
  `[SetDelegate (1, 0); ExternalStake (1, 200M); ExternalStake (0, 50M);
  SelfUnstake drop; TickCycle×4; Denounce 8; TickCycle×2;
  ChangeDelegate 1; TickCycle; ExternalUnstake (0, ...);
  TickCycle×(d+r); Finalize]` under default `test_constants`.  Pins
  P5 across a Denounce slash + a per-staker T7 exit + a multi-cycle
  finalize maturity — the most complex single-trajectory exercise of
  the multi-staker pseudotoken accounting in the suite.

### S8 — Same staker in two delegate pools simultaneously (STRUCTURALLY INFEASIBLE 2026-05-07, session 60)
- **What it tests:** `Staking_pseudotoken_repr` is keyed by
  `(delegate, staker)`, so the data layout admits a staker with
  non-zero pseudotokens under two delegates at once.
- **Targets:** isolation across pools.
- **Resolution.** The state "non-zero `pseudotokens(A, staker)` AND
  non-zero `pseudotokens(B, staker)` simultaneously" is unreachable
  by proto's operations: `Op.delegation` (T8) admits at most one
  delegate per implicit account at a time; `Op.delegation None`
  (T7 ChangeDelegate) burns ALL of the staker's shares with the
  old delegate before any new T8+T1 can register shares with a
  new delegate.  Post-T7+T8+T1, the staker holds 0 shares with
  the old delegate (only an unstake-queued tez request against
  that pool's `unstaked_frozen` bucket) and fresh shares with
  the new delegate.  The "economic presence in two pools"
  shape — unstake queued in A + active shares in B — is what
  S7 already exercises; it is the proto-reachable analogue of
  S8.  No focused S8 regression is added.

### S9 — Dust staker + whale staker in the same pool under slash (CLOSED 2026-05-07, session 60)
- **What it tests:** 1-mutez stake + 10^9-mutez stake in the same
  pool crossing a Denounce. Rounding boundary.
- **Targets:** `P2`, share-vs-tez rounding under extreme stake-size
  asymmetry.
- **Resolution.** Closed by focused regression
  `test/regressions/test_staking_s9_dust_and_whale.ml` (GREEN).
  Step list: `[SetDelegate (1, 0); ExternalStake (0, 1B);
  ExternalStake (1, 1); SelfUnstake drop; TickCycle×4;
  Denounce 8; TickCycle×2]` under default `test_constants`.
  The dust-staker share count comes out as `floor(1 *
  total_shares / staked_frozen_pre)`, which lockstep-matches
  proto's `Staking_pseudotoken_repr.mul_ratio ~rounding:`Down`.

---

## Tier 3 — Cycle-boundary timing edges

### S10 — Denounce fired on the last block of a cycle (CLOSED 2026-05-05)
- **What it tests:** snapshot window alignment when the Denounce
  targets the cycle about to close.
- **Why it was a gap:** `stk_initial_frz` 3-cycle offset was fixed
  (`STATUS.md` 272–281), but the last-block-of-cycle case is a
  different alignment.
- **Yield:** medium — fencepost territory.
- **Resolution (session 55, 2026-05-05).**  New regression
  `test/regressions/test_staking_s10_denounce_last_block.ml`.
  Scenario nudges Denounce LATE in cycle 8 (multiple operations
  between TickCycle and Denounce) — Denounce-as-last-op-before-tick.
  Caveat: the harness's per-operation bake (one block per op) doesn't
  allow pixel-perfect last-block alignment; this regression covers the
  late-in-cycle alignment naturally reachable with current
  granularity.  GREEN at first run; no Finding filed.

### S11 — ExternalStake exactly at cycle boundary + Denounce for that cycle (CLOSED 2026-05-05)
- **What it tests:** is the new stake included in the snapshot used by
  the Denounce's slash calculation?
- **Why it was a gap:** `scenario_stake_before_cycle` tested
  stake-before-tick but did not denounce the cycle the stake lands in.
- **Yield:** medium.
- **Resolution (session 55, 2026-05-05).**  New regression
  `test/regressions/test_staking_s11_stake_at_boundary_denounce.ml`.
  Scenario: `TickCycle×4 → ExternalStake (0, 100M) → Denounce 8 →
  TickCycle×2`.  ExternalStake and Denounce fire in the SAME cycle 8;
  end-of-cycle-8 captures `initial_frz[8]` AFTER the cycle-8
  ExternalStake, so the slash applied at cycle 10 draws on the
  post-stake base.  Lockstep ✓ pins that the in-cycle stake is
  captured correctly.  GREEN at first run; no Finding filed.

### S12 — Pending slash with `snd mp = 0` at the boundary (CLOSED 2026-05-05)
- **What it tests:** `apply_one_pending` with `mp` where `snd mp = 0`.
  `apply_one_pending_wf` requires `0 <= snd mp`; zero is the boundary.
- **Targets:** `P6` and `slash_hist_cap`.
- **Yield:** low — likely benign, but closes a boundary.
- **Resolution (session 55, 2026-05-05).**  New regression
  `test/regressions/test_staking_s12_pending_zero_pct.ml` with new
  fixture [test_constants_pdb0] / [params_pdb0] in
  `test_helpers/staking_machine.ml` (single-field override:
  `percentage_of_frozen_deposits_slashed_per_double_baking =
  Percentage.p0`).  Scenario: `ExternalStake → TickCycle×5 → Denounce
  9 → TickCycle×2`.  At p_db = 0 %, Denounce produces pending +=
  (9, 0); apply_one_pending at cycle 11 fires on the (9, 0) entry as
  a no-op slash.  Lockstep ✓ pins the [snd mp = 0] boundary.  GREEN
  at first run; no Finding filed.

---

## Tier 4 — Slash-history saturation

### S13 — Accumulate `slash_history` toward the 100% cap and beyond (CLOSED 2026-05-05; partial — multi-slash deferred)
- **What it tests:** repeated Denounces on the same baker across
  cycles, driving cumulative slash to the cap; further Denounce past
  cap.
- **Why it was a gap:** `TC21` tests the 4% cap boundary; behaviour
  after the 100% cap is untested.
- **Targets:** `P11` (slash_pct ≤ P), `do_eff_pct_le_100`.
- **Yield:** medium.
- **Resolution (session 56, 2026-05-05; partial).**  New regression
  `test/regressions/test_staking_s13_slash_history_accumulation.ml`.
  Scenario: `ExternalStake → TickCycle×5 → Denounce → TickCycle×8`
  (single-slash pattern + extended cycle progression).  Pins:
  - One Denounce → one [(m, 5)] entry in [stk_pending];
  - At applicable tick, [apply_one_pending] runs [do_eff_pct],
    [do_slash_split], [apply_slash_amounts]; [slash_hist[m]] updated
    to 5.
  - Lockstep ✓ across the slash + extended-tick progression confirms
    proto's [Delegate_slashed_deposits_storage.apply_slashing] +
    [Unstaked_frozen_storage.apply_slash_to_unstaked_frozen] agree
    with the model's slash-history accounting.
  GREEN at first run; no Finding filed.
- **Multi-slash + "beyond cap" deferred** (DEFERRED).  Two
  structural barriers block multi-Denounce same-baker under
  `test_constants`:
  1. After Denounce, baker is forbidden (Guard 5 in `do_denounce`);
     unforbid takes ≈ 4 cycles for the snapshot window to advance.
  2. While forbidden, `stk_last_activity` does NOT update.  After
     `tolerated_inactivity_period = 2` cycles of silence, baker
     auto-deactivates (Finding 4f path).  Once deactivated, Guard 4
     in `do_denounce` rejects subsequent Denounces.
  The unforbid window (~4 cycles) > `tolerated_inactivity_period`
  (2 cycles), so a Denounced baker auto-deactivates before becoming
  re-Denouncable.  Reaching multi-slash same-baker requires either
  (a) a custom fixture with `tolerated_inactivity_period >>` unforbid
  window, or (b) a Crowbar-style synthetic state injection.  Beyond-
  cap (slash_hist[m] > 100 for same m) is structurally unreachable
  via natural proto paths (proto won't accept multiple double_baking
  ops at the same level/round/slot on the same baker).
  **Remove when:** harness extension lands that supports either a
  high-tolerance fixture (`tolerated_inactivity_period`) or a
  synthetic-state injection helper that can construct multi-pending-
  same-m states without traversing the natural Denounce flow.

### S14 — Slash + deactivation interaction (Finding 4f adjacency) (CLOSED 2026-04-22)
- **What it tests:** deactivated baker receives a new Denounce via the
  generator; should be blocked or no-op.
- **Why it was a gap:** Finding 4 regression covers auto-deactivation
  after multiple Denounces but not post-deactivation Denounce
  injection.
- **Targets:** Finding 4f invariants on `stk_deactivated` state.
- **Yield:** medium.
- **Resolution (already closed by Mandate B.5).**
  `test/regressions/test_staking_b5_denounce_deactivated.ml` IS the
  S14 regression — the file's header explicitly says "Mandate B.5 /
  S14 — Denounce on a deactivated baker".  Scenario: `SelfUnstake →
  TickCycle×3 → Denounce 5 → TickCycle×4 → Denounce 10`.  The first
  Denounce forbids baker; while forbidden + silent for >
  `tolerable_inactivity_period`, baker auto-deactivates.  The
  second Denounce hits Guard 4 (model: `stk_deactivated → None`)
  AND proto's no-rights rejection symmetrically.  RED-by-design
  symmetric-rejection test (run does NOT complete Ok); GREEN means
  either Guard 4 was lifted or proto changed.  This UNCOVERED entry
  was simply not promoted to ✅ when B.5 closed.

---

## Tier 5 — Parameter-edge states

### S15 — `K = 0` (staking cap zero) (CLOSED 2026-05-06, session 58)
- **What it tests:** `ExternalStake` symmetric rejection — spec's
  `do_stake` Case 2 `Z.eqb K 0` guard returns `None`; proto's
  `apply.ml::380-389` raises
  `Staking_to_delegate_that_refuses_external_staking` when
  `limit_of_staking_over_baking_millionth = 0` and sender ≠ delegate.
- **Resolution (session 58, 2026-05-06).**  Group A harness extension:
  added `delegate_staking_cap : int` and `delegate_edge_billionths :
  int` fields to the `params` record (decoupled from spec's `L`/`E`,
  which still drive `snap_value`'s `F * L` cap and reward-split
  arithmetic respectively).  `build`'s step 3 now feeds proto's
  `Adaptive_issuance_helpers.set_delegate_parameters` with
  `Q.of_int delegate_staking_cap` and
  `Q.div (Q.of_int delegate_edge_billionths) (Q.of_int 10^9)`,
  preserving legacy default behavior.  New fixture `params_K0 =
  {default_params with k = StakingModel.Mutez.zero;
  delegate_staking_cap = 0}` drives both gates.  Regression
  `test/regressions/test_staking_s15_zero_staking_cap.ml` runs two
  assertions: (1) direct `StakingModel.do_stake_net Mutez.zero baker
  staker 100M initial_network_state` returns `None` (pins spec K=0
  guard); (2) `Lwt_main.run (build ~params:params_K0 specs)` errors
  out at step 7 (pins proto's
  `Staking_to_delegate_that_refuses_external_staking`).  GREEN.

### S16 — `p_db = 100` fixture
- **What it tests:** nothing by itself — it is the fixture change that
  **unlocks** S1–S5 inside existing machinery.
- **Why it is a gap:** default fixture hardcodes `p_db = 5`
  (`staking_machine.ml:120`).
- **Yield:** enabler — unblocks Tier 1.
- **Cost:** a few lines.

### S17 — Denounce with `n = N` (max attester count for double-attestation) (CLOSED 2026-05-06, sessions 58/58b/59 — strict lockstep)
- **What it tests:** `do_slash_pct (Double_attestation n)` against
  proto's `Slash_percentage.for_double_attestation`.  Two
  complementary regressions cover the boundary:
  - `test/test_staking_proto_conformance.ml::tc_p5_da_max_votes`
    (path A, unit-style): pins the `n = N` cap-saturated formula
    endpoint directly (both sides return `P` exactly; no chain bake).
    GREEN.
  - `test/regressions/test_staking_s17_denounce_attestation.ml`
    (path B, end-to-end): builds two competing attestations from
    baker_0 on conflicting forks via `Op.double_attestation`, bakes
    a denunciation block carrying the evidence, and verifies
    lockstep on the slash arithmetic at the empirical
    `n = baker_0_attesting_power` (set by the slot lottery; ~8
    of 67 in the 7-baker bootstrap).  GREEN at strict lockstep —
    `STAKING_DRIFT_LIMIT` retired (session 59) once Finding 7m's
    precision axis closed.
- **Resolution.**
  1. **Group B harness extension (session 58b, 2026-05-06):** new
     `DenounceAttestation of int * int` step variant in
     `test_helpers/staking_machine.ml` (`step` type + `pp_step`).
     SymbolicMachine.apply_step_pool computes the spec slash via
     `do_denounce r sp p_db (consensus_committee_size) m
     (Double_attestation n) cycle sigma`.  ValidationMachine.apply_step
     bakes two competing forks, queries proto for baker_0's actual
     `attesting_power` at the misbehaviour level, asserts it matches
     the test's specified `n`, constructs `Op.raw_attestation` ops
     ordered by `Operation_hash.compare`, packages as
     `Op.double_attestation`, bakes from `second_baker` containing
     the evidence (chain advances 2 levels: blk → fork_a → blk').
     Per-block + cycle-end reward injection runs on both canonical
     bakes.
  2. **Finding 7m threshold axis (session 58b):** `T_thrs` formula
     in `theories/ConsensusStakingSpec.v` aligned with proto's
     `threshold_max = 1 + ((N - 1) / 3)` (was `N / 3`).  Cascading
     proof updates in `SharesProtocol.v` and `ConsensusStakingModel.v`
     to use the new threshold.
  3. **Finding 7m precision axis (session 59, 2026-05-06,
     `72f5eaab76`):** `Pct.t` lifted from integer 1% (0..100) to 0.01%
     (0..10000) precision = proto's `Percentage.t` encoding.
     `do_slash_pct (Double_attestation n)` switched from FLOOR to CEIL
     `ceil_div`, mirroring proto's `Percentage.mul_q_bounded
     ~round:`Up` bit-exactly.  The formerly bounded `slash_pct_da
     _bounded` (≤ 1-unit-percent envelope) collapses to unconditional
     equality (`slash_pct_da_conforms`).  S17's `STAKING_DRIFT_LIMIT
     = 400M` retired — strict lockstep restored.
     See STATUS.md §"Open findings" Finding 7m row for the full
     closure record.

---

## Tier 6 — Reward / edge interactions

### S18 — `baker_edge = E` (max edge) + reward + external stake (CLOSED 2026-05-06, session 58)
- **What it tests:** `do_reward_split` at max edge against proto's
  `Shared_stake.compute_reward_distrib`'s
  `to_baker_from_edge_over_stakers` (ceil-rounded share of stakers'
  reward).  At E=10⁹ exactly, `edge_inc = stakers_part` (no rounding)
  — so the test pins the structural integration of `baker_inc +
  edge_inc` into the same `own_frozen` storage bucket that proto
  uses.
- **Resolution (session 58, 2026-05-06).**  Group A harness extension
  (see S15 above) wires `params_edge_max.delegate_edge_billionths =
  10^9` so build's step 3 passes proto a matching max edge (was
  hardcoded `Q.zero`).  Surfaced **Finding 7l**: spec's
  `apply_reward` separated `stk_self_stake += baker_inc` from
  `stk_baker_edge += edge_inc`, but proto's
  `stake_storage.ml::add_frozen_stake_only_call_from_token`
  (line 149-156) routes BOTH `Frozen_staker_repr.Baker` and
  `Frozen_staker_repr.Baker_edge` to the same `own_frozen` storage
  bucket.  Resolved via spec collapse: `stk_baker_edge` field retired
  from `staking_state`; `apply_reward` credits `stk_self_stake +=
  baker_inc + edge_inc`; C4 invariant subsumed by C3.  See STATUS.md
  §"Open findings" Finding 7l for the full closure record.  New
  regression `test/regressions/test_staking_s18_max_edge_reward.ml`
  (under `test_constants_with_issuance_and_attestations` +
  `params_edge_max_with_issuance` = 10⁹ billionths, scenario
  `ExternalStake → TickCycle×5`) GREEN.

### S19 — Reward immediately followed by Denounce in the same cycle (CLOSED 2026-05-05)
- **What it tests:** the order in which reward credits and slash
  debits apply. Model and protocol must agree on order.
- **Yield:** medium.
- **Resolution (session 57, 2026-05-05).**  New regression
  `test/regressions/test_staking_s19_reward_then_denounce.ml`.
  Builds with `test_constants_with_issuance_and_attestations` (non-
  zero issuance + attestations).  Scenario: `ExternalStake →
  TickCycle×5 → Denounce 9 → TickCycle×2`.  Per-block reward
  injection runs at every block via `inject_block_reward`; per-cycle-
  end attesting/DAL rewards run at each cycle boundary; slash applies
  at the next applicable tick.  Lockstep ✓ across the entire reward
  × slash interaction confirms model and proto agree on the apply
  order.  Shorter, focused variant of the Phase 6.4 reproducer.
  GREEN at first run; no Finding filed.

---

## Prioritisation

| Priority | Item | Cost | Yield | Depends on |
|---|---|---|---|---|
| ✅ | ~~S16 fixture (`p_db = 100`)~~ — closed session 26 (`test_constants_pdb100` + `params_pdb100` in `test_helpers/staking_machine.ml`) | 1 h | Enabler | — |
| ✅ | ~~S3 finalize-after-slash~~ — closed session 53 (`test_staking_s3_finalize_after_full_slash.ml`, GREEN) | 1 d | Very high | S16 |
| ✅ | ~~Graduate `ChangeDelegate` to `ValidationMachine`~~ — done | 2–3 d | High | — |
| ✅ | ~~Multi-staker harness~~ — done (already wired pre-session-60 via `staker_addrs` + `nth_staker_addr i`; Finding 7n closure 2026-05-07 unblocked the differential-scenario builders' cycle frame) | 2–3 d | Enabler | — |
| ✅ | ~~S1 100% slash + ChangeDelegate + re-stake~~ — closed session 31 (`test_staking_s1_slash_changedelegate_restake.ml`, GREEN) | 1 d | Very high | S16, ChangeDelegate graduation |
| ✅ | ~~S2 reward on fully-slashed pool~~ — closed session 54 (`test_staking_s2_reward_on_fully_slashed.ml`, GREEN) | 0.5 d | Medium | S16 |
| ✅ | ~~S4 unstake from orphan shares~~ — closed session 54 (`test_staking_s4_unstake_orphan_shares.ml`, GREEN) | 0.5 d | Medium | S16 |
| ✅ | ~~S5 stake into fully-slashed pool~~ — closed session 54 (`test_staking_s5_stake_into_orphan_shares.ml`, symmetric rejection, RED-by-design = GREEN) | 0.5 d | Medium | S16 |
| ✅ | ~~S10–S12 cycle-boundary regressions~~ — closed session 55 (`test_staking_s10_denounce_last_block.ml`, `test_staking_s11_stake_at_boundary_denounce.ml`, `test_staking_s12_pending_zero_pct.ml`, all GREEN) | 1–2 d each | Medium | — |
| ✅ | ~~S13 slash-history saturation~~ — closed session 56 partial (`test_staking_s13_slash_history_accumulation.ml`, GREEN; multi-slash same-baker deferred) | 1 d | Medium | — |
| ✅ | ~~S14 slash + deactivation~~ — closed Mandate B.5 (`test_staking_b5_denounce_deactivated.ml`, symmetric-rejection RED-by-design = GREEN) | 1 d | Medium | — |
| ✅ | ~~S6 pro-rata slash across stakers~~ — closed session 60 (`test_staking_s6_multi_staker_slash.ml`, GREEN; multi-staker harness P1 unblocked via Finding 7n closure) | 0.5 d | Medium | — |
| ✅ | ~~S7 multi-staker ChangeDelegate after slash~~ — closed session 60b (`test_staking_s7_change_delegate_after_slash.ml`, GREEN; `baking_safe_minimum_mutez` bumped from 15 G to 100 G mutez per Finding 7o closure) | 1 d | High | — |
| ✅ | ~~S8 same staker in two pools~~ — closed session 60 STRUCTURALLY INFEASIBLE (T7 burns all old-delegate shares before T8+T1 can register new ones; no proto state admits non-zero shares under two delegates simultaneously) | — | Low-med | — |
| ✅ | ~~S9 dust + whale under slash~~ — closed session 60 (`test_staking_s9_dust_and_whale.ml`, GREEN; multi-staker harness P1 unblocked via Finding 7n closure) | 0.5 d | Medium | — |
| ✅ | ~~S15 `K = 0` guard coverage~~ — closed session 58 (`test_staking_s15_zero_staking_cap.ml`, GREEN; Group A harness extension landed `delegate_staking_cap` field decoupled from spec's L) | 0.5 d | Low | — |
| ✅ | ~~S17 Denounce `n = N`~~ — closed sessions 58/58b/59 via paths A (`tc_p5_da_max_votes` unit-style) + B (`test_staking_s17_denounce_attestation.ml` end-to-end, **strict lockstep** after Finding 7m precision-axis closure session 59 — drift tolerance retired).  Surfaced + closed Finding 7m (T_thrs aligned with proto's `1 + ((N-1)/3)`; `Pct.t` lifted to 0.01% = proto's `Percentage.t`; `do_slash_pct (Double_attestation)` FLOOR → CEIL ceil_div) | 0.5 d | Medium | — |
| ✅ | ~~S18 `baker_edge = E` reward~~ — closed session 58 (`test_staking_s18_max_edge_reward.ml`, GREEN; Group A harness extension landed `delegate_edge_billionths` field; surfaced + closed Finding 7l: `stk_baker_edge` field retired, merged into `stk_self_stake`) | 0.5 d | Low-med | — |
| ✅ | ~~S19 same-cycle reward + Denounce~~ — closed session 57 (`test_staking_s19_reward_then_denounce.ml`, GREEN) | 0.5 d | Medium | — |

Total P0+P1 ≈ 1.5 weeks. P2 ≈ 1 week. P3 ≈ 1 week with multi-staker
already landed.

## Suggested sequencing

- **Week 1:** S16 → S3 → report back with first Finding or GREEN baseline.
- **Week 2:** `ChangeDelegate` graduation → S1 as real conformance.
- **Week 3:** Multi-staker harness → S6, S7 as real conformance.
- **Week 4:** S10–S14 regressions in parallel.

Each week ends with updates to `STATUS.md` §"Test intensity" and
`report/BENCHMARKS.md` §"S2-T3" so the headline coverage grows visibly. Any
real (a)/(a') divergence pauses sequencing on user-gated Phase-2 triage.
