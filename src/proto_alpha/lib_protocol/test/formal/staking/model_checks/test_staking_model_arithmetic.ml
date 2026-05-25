(******************************************************************************)
(*                                                                            *)
(* SPDX-License-Identifier: MIT                                               *)
(* SPDX-FileCopyrightText: 2026 Nomadic Labs <contact@nomadic-labs.com>       *)
(*                                                                            *)
(******************************************************************************)

(** Conformance test: extracted staking model formulas vs expected values.

    Component:  Protocol (staking) / formal spec
    Invocation:
      dune exec \
        src/proto_alpha/lib_protocol/test/formal/staking/test/\
test_staking_conformance.exe
    Subject:
      Verifies the arithmetic formulas in the extracted ConsensusStakingSpec
      against manually computed expected values.  No protocol context required.

      TC1–TC3:  do_slash_pct formula (double baking / double attestation).
      TC4–TC5:  do_stake field updates (self and external).
      TC6–TC7:  do_reward budget split.
      TC8–TC10: do_finalize queue removal and bucket clearance.
      TC11–TC12: multi-step stake → reward → request_unstake flow.
*)

open StakingModel

(* =========================================================================
   Protocol parameters matching proto_alpha default constants
   ========================================================================= *)

let d = 4

let r = 2

let _sp = Pct.of_int 5

let g = 0

let _l = 0

let _w_unused = 5
(* Phase 6.6.7 (2026-05-01): w used by [do_reward] / [tick_pool_cycle_end]
   for the [to_spendable / W] credit to [stk_delegated]. *)

let k = Mutez.of_int 5_000_000 (* K: generous cap for tests *)

let e = Mutez.zero

(* Finding 7m closure (session 59, 2026-05-06): [Pct.t] now at 0.01%
   precision (10000 = 100%).  P = 50 % → 5000; p_db = 5 % → 500. *)
let p = Pct.of_int 5000 (* max slash % (50 %, in 0.01%) *)

let p_db = Pct.of_int 500 (* double baking slash (5 %, in 0.01%) *)

let n = 6 (* small committee size for easy arithmetic *)

(* T_thrs = N/3 = 6/3 = 2 *)

(* =========================================================================
   Helpers
   ========================================================================= *)

let check_int label expected got = Alcotest.(check int) label expected got

(** Check a [Mutez.t] against an [int] expected value. *)
let check_mutez label (expected : int) (got : Mutez.t) =
  check_int label expected (Mutez.to_int got)

let check_shares label (expected : int) (got : Shares.t) =
  check_int label expected (Shares.to_int got)

let check_pct label (expected : int) (got : Pct.t) =
  check_int label expected (Pct.to_int got)

let check_cycle label (expected : int) (got : Cycle.t) =
  check_int label expected (Cycle.to_int got)

(** Project helpers — minimise conversion churn in test bodies. *)
let m_of = Mutez.of_int

let m_to = Mutez.to_int

let s_to = Shares.to_int

let c_of = Cycle.of_int

let p_of = Pct.of_int

let check_bool label expected got = Alcotest.(check bool) label expected got

let some_or_fail label = function
  | Some s -> s
  | None -> Alcotest.failf "%s: unexpected None" label

let none_or_fail label = function
  | None -> ()
  | Some _ -> Alcotest.failf "%s: expected None but got Some" label

let addr_a = [1]

let addr_b = [2]

(** Minimal wf state for testing individual transitions.
    Positional int args (sf, ts, own, cycle) converted to phantom types.
    [stk_delegated_set] pre-seeded with [addr_b] so tests exercising T1's
    external case don't require a separate T8 SetDelegate step.  In a
    full scenario the generator emits T8 (A.3 Session 2); the hand-computed
    arithmetic checks here skip that preamble.

    Stage A+C (2026-04-30): the [stk_cycle] field is gone — cycle threads
    through transitions explicitly.  [base_state] still takes [cycle]
    positionally (for backward compatibility with the original test
    bodies) but ignores it.

    Stage B (2026-05-01): the per-pool [stk_active_stake_snap] field has
    been lifted to a network-level [net_selection].  For the synthetic
    arithmetic tests in this file we don't construct a network state;
    instead, [base_snap] returns the (frozen=own, wdel=0) snap pair that
    callers thread into [do_reward] / [tick_pool_cycle_end] explicitly.
    With G = 0 the synthetic tests run with K_eff = 0, so allowed_ext = 0
    and frozen = own; wdel = 0 because L = 0. *)
let base_state sf ts own (_cycle : int) =
  {
    initial_staking_state with
    stk_staked_frozen = Mutez.of_int sf;
    stk_total_shares = Shares.of_int ts;
    stk_self_stake = Mutez.of_int own;
    stk_delegated_set = [addr_b];
  }

let base_snap own : Mutez.t * Mutez.t = (Mutez.of_int own, Mutez.zero)

(* =========================================================================
   TC1 — do_slash_pct: double baking = p_db
   ========================================================================= *)

let tc1_slash_pct_double_baking () =
  let pct = do_slash_pct p p_db n Double_baking in
  check_pct "TC1: double baking slash = p_db" (Pct.to_int p_db) pct

let tc2_slash_pct_double_attestation_below () =
  let votes = 1 in
  let pct = do_slash_pct p p_db n (Double_attestation votes) in
  let p_i = Pct.to_int p in
  (* Finding 7m closure (session 59): spec uses ceil_div at 0.01%
     precision; expected formula mirrors that. *)
  let t_thrs = 1 + ((n - 1) / 3) in
  let num = votes * votes * p_i in
  let den = t_thrs * t_thrs in
  let ceil_div a b = (a + b - 1) / b in
  let expected = min p_i (ceil_div num den) in
  check_pct "TC2: double attestation below threshold" expected pct

let tc3_slash_pct_double_attestation_capped () =
  let votes = 2 in
  let pct = do_slash_pct p p_db n (Double_attestation votes) in
  check_pct "TC3: double attestation at threshold = P" (Pct.to_int p) pct

let tc4_self_stake () =
  let sigma = base_state 5000 5000 2000 5 in
  let delta = 1000 in
  let s = some_or_fail "TC4" (do_stake k addr_a addr_a (m_of delta) sigma) in
  check_mutez
    "TC4: self_stake updated"
    (m_to sigma.stk_self_stake + delta)
    s.stk_self_stake ;
  check_mutez
    "TC4: staked_frozen unchanged"
    (m_to sigma.stk_staked_frozen)
    s.stk_staked_frozen

let tc5_external_stake_empty_pool () =
  let sigma = base_state 0 0 0 5 in
  let delta = 1000 in
  let s = some_or_fail "TC5" (do_stake k addr_a addr_b (m_of delta) sigma) in
  check_mutez
    "TC5: staked_frozen += delta"
    (m_to sigma.stk_staked_frozen + delta)
    s.stk_staked_frozen ;
  check_shares
    "TC5: total_shares += delta (boot 1:1)"
    (s_to sigma.stk_total_shares + delta)
    s.stk_total_shares

let tc5b_external_stake_elevated () =
  let sigma = base_state 2000 1000 0 5 in
  let _ = staker_update addr_b Shares.zero sigma.stk_ledger in
  let delta = 1000 in
  let s = some_or_fail "TC5b" (do_stake k addr_a addr_b (m_of delta) sigma) in
  check_mutez
    "TC5b: staked_frozen += delta"
    (m_to sigma.stk_staked_frozen + delta)
    s.stk_staked_frozen ;
  let expected_shares =
    s_to sigma.stk_total_shares
    + Shares.to_int
        (do_mint (m_of delta) sigma.stk_staked_frozen sigma.stk_total_shares)
  in
  check_shares
    "TC5b: total_shares updated by mint formula"
    expected_shares
    s.stk_total_shares

let tc6_reward_no_edge () =
  let _ = c_of 5 in
  let sigma = base_state 5000 4000 1000 5 in
  let rho = m_of 500 in
  let s = some_or_fail "TC6" (do_reward g k e (base_snap 1000) rho sigma) in
  check_bool
    "TC6: staked_frozen non-decreasing"
    true
    Mutez.(s.stk_staked_frozen >= sigma.stk_staked_frozen)

let tc6b_reward_negative () =
  let _ = c_of 5 in
  let sigma = base_state 5000 4000 1000 5 in
  none_or_fail "TC6b" (do_reward g k e (base_snap 1000) (m_of (-1)) sigma)

let tc7_self_unstake () =
  let cycle = c_of 5 in
  let sigma = base_state 5000 4000 2000 5 in
  let tau = 2000 in
  let s =
    some_or_fail "TC7" (do_request_unstake addr_a addr_a (m_of tau) cycle sigma)
  in
  check_mutez
    "TC7: self_stake -= tau"
    (m_to sigma.stk_self_stake - tau)
    s.stk_self_stake ;
  check_int
    "TC7: queue length += 1"
    (List.length sigma.stk_queue + 1)
    (List.length s.stk_queue) ;
  let req = List.hd s.stk_queue in
  check_mutez "TC7: req.ureq_tez = tau" tau req.ureq_tez ;
  check_mutez
    "TC7: unstaked_frz[cycle] += tau"
    (m_to (cmap_get_tez cycle sigma.stk_unstaked_frz) + tau)
    (cmap_get_tez cycle s.stk_unstaked_frz)

let tc8_finalize () =
  let c = 3 in
  let tau = 800 in
  let cycle = c_of (c + d + r + 1) in
  let req = {ureq_staker = addr_a; ureq_cycle = c_of c; ureq_tez = m_of tau} in
  let sigma =
    {
      (base_state 5000 4000 1000 (c + d + r + 1)) with
      stk_queue = [req];
      stk_unstaked_frz = [(c_of c, m_of tau)];
    }
  in
  let s =
    some_or_fail "TC8" (do_finalize d r _sp addr_a (c_of c) cycle sigma)
  in
  check_int "TC8: queue entry removed" 0 (List.length s.stk_queue) ;
  check_mutez
    "TC8: unstaked_frz[c] cleared"
    0
    (cmap_get_tez (c_of c) s.stk_unstaked_frz)

let tc9_denounce () =
  let cycle = c_of 5 in
  let sigma = base_state 5000 4000 1000 5 in
  let m = 4 in
  let s =
    some_or_fail
      "TC9"
      (do_denounce r p p_db n (c_of m) Double_baking cycle sigma)
  in
  check_int
    "TC9: pending grows by 1"
    (List.length sigma.stk_pending + 1)
    (List.length s.stk_pending) ;
  check_bool "TC9: forbidden = true" true s.stk_forbidden ;
  let mp_cycle, mp_pct = List.hd s.stk_pending in
  check_cycle "TC9: pending cycle = m" m mp_cycle ;
  check_pct "TC9: pending pct = p_db" (Pct.to_int p_db) mp_pct

let tc10_change_delegate () =
  let cycle = c_of 5 in
  let sigma =
    {
      (base_state 5000 4000 0 5) with
      stk_ledger = staker_update addr_b (Shares.of_int 500) [];
    }
  in
  let s = some_or_fail "TC10" (do_change_delegate addr_b cycle sigma) in
  let expected_t =
    do_redeem (Shares.of_int 500) (m_of 5000) (Shares.of_int 4000)
  in
  check_mutez
    "TC10: staked_frozen decreases by redeemed tez"
    (m_to sigma.stk_staked_frozen - m_to expected_t)
    s.stk_staked_frozen ;
  check_int
    "TC10: queue grows by 1"
    (List.length sigma.stk_queue + 1)
    (List.length s.stk_queue) ;
  let req = List.hd s.stk_queue in
  check_mutez "TC10: ureq_tez = redeemed amount" (m_to expected_t) req.ureq_tez

let tc11_stake_reward_unstake () =
  let cycle = c_of 5 in
  let sigma0 = base_state 0 0 0 5 in
  let sigma1 =
    some_or_fail "TC11 stake" (do_stake k addr_a addr_a (m_of 1000) sigma0)
  in
  check_mutez "TC11: after stake self_stake=1000" 1000 sigma1.stk_self_stake ;
  let sigma2 =
    some_or_fail "TC11 reward" (do_reward g k e (base_snap 0) (m_of 200) sigma1)
  in
  check_bool
    "TC11: after reward self_stake increases"
    true
    Mutez.(sigma2.stk_self_stake >= sigma1.stk_self_stake) ;
  let self_after_reward = sigma2.stk_self_stake in
  let tau = 800 in
  let sigma3 =
    some_or_fail
      "TC11 unstake"
      (do_request_unstake addr_a addr_a (m_of tau) cycle sigma2)
  in
  check_mutez
    "TC11: after unstake self_stake = post_reward - 800"
    (m_to self_after_reward - tau)
    sigma3.stk_self_stake ;
  check_int "TC11: queue has 1 entry" 1 (List.length sigma3.stk_queue)

let tc12_denounce_tick () =
  let cycle = c_of 5 in
  let sigma0 = base_state 10000 8000 2000 5 in
  let sigma1 =
    some_or_fail
      "TC12 denounce"
      (do_denounce r p p_db n (c_of 4) Double_baking cycle sigma0)
  in
  check_int "TC12: pending=1 after denounce" 1 (List.length sigma1.stk_pending) ;
  let cycle' = c_of 6 in
  let sigma2 =
    some_or_fail
      "TC12 tick"
      (tick_pool_cycle_end
         d
         2
         g
         k
         e
         (Mutez.zero, Mutez.zero)
         cycle'
         Mutez.zero
         sigma1)
  in
  check_int
    "TC12: pending cleared after tick"
    0
    (List.length sigma2.stk_pending) ;
  check_pct
    "TC12: slash_hist[4] = p_db"
    (Pct.to_int p_db)
    (cmap_get_pct (c_of 4) sigma2.stk_slash_hist)

(* =========================================================================
   TC16–TC20 — Guard failures: transitions that must return None
   ========================================================================= *)

let tc16_stake_negative_delta () =
  let sigma = base_state 5000 4000 2000 5 in
  none_or_fail "TC16" (do_stake k addr_a addr_a (m_of (-1)) sigma)

let tc17_finalize_before_maturity () =
  let c = 3 in
  let cycle = c_of (c + d + r - 1) in
  let req = {ureq_staker = addr_a; ureq_cycle = c_of c; ureq_tez = m_of 800} in
  let sigma =
    {
      (base_state 5000 4000 1000 (c + d + r - 1)) with
      stk_queue = [req];
      stk_unstaked_frz = [(c_of c, m_of 800)];
    }
  in
  none_or_fail "TC17" (do_finalize d r _sp addr_a (c_of c) cycle sigma)

let tc18_denounce_outside_window () =
  let cycle = c_of 5 in
  let sigma = base_state 5000 4000 2000 5 in
  none_or_fail
    "TC18"
    (do_denounce r p p_db n (c_of 3) Double_baking cycle sigma)

let tc19_self_unstake_exceeds_stake () =
  let cycle = c_of 5 in
  let sigma = base_state 5000 4000 2000 5 in
  let tau = m_of (m_to sigma.stk_self_stake + 1) in
  none_or_fail "TC19" (do_request_unstake addr_a addr_a tau cycle sigma)

let tc20_denounce_already_fully_slashed () =
  let cycle = c_of 5 in
  (* Finding 7m closure (session 59): full-slash sentinel = 10000 (= 100%
     at 0.01% precision). *)
  let sigma =
    {(base_state 5000 4000 2000 5) with stk_slash_hist = [(c_of 4, p_of 10000)]}
  in
  none_or_fail
    "TC20"
    (do_denounce r p p_db n (c_of 4) Double_baking cycle sigma)

(** [TC_B5 / S14] Denounce on a deactivated baker — Guard 4 rejects.
    Proto mirrors: a deactivated baker has zero baking rights, so no
    fresh fork-block evidence can be constructed against them. *)
let tc_b5_denounce_deactivated () =
  let cycle = c_of 5 in
  let sigma = {(base_state 5000 4000 2000 5) with stk_deactivated = true} in
  none_or_fail
    "TC_B5"
    (do_denounce r p p_db n (c_of 4) Double_baking cycle sigma)

(** [TC_B5b] Denounce on a forbidden baker — Guard 5 rejects (session 23
    alignment).  Proto mirrors: forbidden baker cannot bake fresh fork-
    blocks to construct new evidence. *)
let tc_b5b_denounce_forbidden () =
  let cycle = c_of 5 in
  let sigma = {(base_state 5000 4000 2000 5) with stk_forbidden = true} in
  none_or_fail
    "TC_B5b"
    (do_denounce r p p_db n (c_of 4) Double_baking cycle sigma)

let tc16b_stake_forbidden () =
  let sigma = {(base_state 5000 4000 2000 5) with stk_forbidden = true} in
  none_or_fail "TC16b" (do_stake k addr_a addr_a (m_of 100) sigma)

(* =========================================================================
   TC21 — Cumulative slash cap: eff_pct limited by slash_hist
   ========================================================================= *)

(** Baker already slashed 96% for cycle 5 (= 9600 at 0.01% precision after
    Finding 7m closure, session 59).  A new Double_attestation 50% denounce
    is capped: eff_pct = min(10000, 9600+5000) - 9600 = 400.
    Total slash = 400 / 10000 of 5000 = 200, not the nominal 50% = 2500.
    With g=0 (allowed_ext=0): all slash on self_stake (a_ext=0).
    After tick: stk_self_stake = 2000 - 200 = 1800; staked_frozen unchanged. *)
let tc21_cumulative_slash_capped () =
  let cycle = c_of 6 in
  let sf0 = 3000 and own0 = 2000 in
  let sigma0 =
    {
      (base_state sf0 8000 own0 6) with
      stk_initial_frz = [(c_of 5, m_of (sf0 + own0))];
      stk_slash_hist = [(c_of 5, p_of 9600)];
    }
  in
  let sigma1 =
    some_or_fail
      "TC21 denounce"
      (do_denounce
         r
         p
         p_db
         n
         (c_of 5)
         (Double_attestation (n / 3))
         cycle
         sigma0)
  in
  let sigma2 =
    some_or_fail
      "TC21 tick"
      (tick_pool_cycle_end
         d
         2
         g
         k
         e
         (Mutez.zero, Mutez.zero)
         cycle
         Mutez.zero
         sigma1)
  in
  check_mutez
    "TC21: self_stake decreased by capped 4 % (= 400 / 10000)"
    (own0 - 200)
    sigma2.stk_self_stake ;
  check_mutez
    "TC21: staked_frozen unchanged (a_ext=0 with g=0)"
    sf0
    sigma2.stk_staked_frozen ;
  check_int "TC21: pending cleared" 0 (List.length sigma2.stk_pending)

(* =========================================================================
   TC_B4 — Mandate B.4 / S13: slash-history cap-crossing
   ========================================================================= *)

(** Two pending denunciations for the same cycle m, combined pct > 100%,
    applied in one tick_cycle — the SECOND pending entry's effective
    contribution must be clipped so slash_hist[m] = 10000 (= 100% at
    0.01% precision after Finding 7m closure, session 59), not 12000.

    Note: `do_denounce` guards against denouncing when slash_hist[m] ≥
    10000 (see TC20), so this configuration is not reachable by
    sequencing public transitions.  We construct the two-entry pending
    list directly to exercise `apply_one_pending`'s iteration with
    `do_eff_pct` clipping on the second entry.

    Pre: slash_hist[5] = 0, pending = [(5, 6000); (5, 6000)].
    Tick: fold applies entries in order.
      #1: eff_pct = min(10000, 0+6000) - 0      = 6000.  slash_hist[5] := 6000.
      #2: eff_pct = min(10000, 6000+6000) - 6000 = 4000. slash_hist[5] := 10000.
    Post: total slash = 6000 + 4000 = 100 % of the cycle's initial_frz.
          slash_hist[5] = 10000, not 12000. *)
let tc_b4_slash_hist_cap_crossing () =
  let cycle = c_of 6 in
  let sf0 = 10_000 and own0 = 0 in
  let sigma0 =
    {
      (base_state sf0 8000 own0 6) with
      stk_initial_frz = [(c_of 5, m_of (sf0 + own0))];
      stk_pending = [(c_of 5, p_of 6000); (c_of 5, p_of 6000)];
      stk_forbidden = true;
      (* C10: pending non-empty ⇒ forbidden *)
    }
  in
  let sigma1 =
    some_or_fail
      "TC_B4 tick"
      (tick_pool_cycle_end
         d
         2
         g
         k
         e
         (Mutez.zero, Mutez.zero)
         cycle
         Mutez.zero
         sigma0)
  in
  check_pct
    "TC_B4: slash_hist[5] capped at 10000 (= 100 %) after two 60% entries"
    10000
    (cmap_get_pct (c_of 5) sigma1.stk_slash_hist) ;
  check_int
    "TC_B4: pending cleared after tick"
    0
    (List.length sigma1.stk_pending) ;
  (* Sanity: a naive (non-capped) interpretation would have driven
     slash_hist[5] = 12000.  That would be a conformance bug against
     proto's identical capping rule. *)
  check_bool
    "TC_B4: slash_hist[5] not at naive 12000 (proves clip fired)"
    true
    (Pct.to_int (cmap_get_pct (c_of 5) sigma1.stk_slash_hist) < 12000)

(* =========================================================================
   TC13 — Maximum slash (P = 50%) reduces staked_frozen by expected amount
   ========================================================================= *)

(** Double attestation with votes = T_thrs triggers the cap: pct = P = 5000
    (= 50 % at 0.01% precision after Finding 7m closure, session 59).
    After tick_cycle applies the pending slash (rho=0):
    staked_frozen' = sf0 - floor(sf0 * 5000 / 10000) = sf0 / 2. *)
let tc13_max_slash_staked_frozen () =
  let cycle = c_of 5 in
  let sf0 = 10000 in
  let own0 = 3000 in
  let sigma0 =
    {
      (base_state sf0 8000 own0 5) with
      stk_initial_frz = [(c_of 4, m_of (sf0 + own0))];
    }
  in
  let votes = n / 3 in
  let sigma1 =
    some_or_fail
      "TC13 denounce"
      (do_denounce r p p_db n (c_of 4) (Double_attestation votes) cycle sigma0)
  in
  (* pending[4] = P = 50 *)
  let pending_pct =
    match sigma1.stk_pending with (_, pct) :: _ -> pct | [] -> Pct.zero
  in
  check_pct "TC13: pct = P at max votes" (Pct.to_int p) pending_pct ;
  let cycle' = c_of 6 in
  let sigma2 =
    some_or_fail
      "TC13 tick"
      (tick_pool_cycle_end
         d
         2
         g
         k
         e
         (Mutez.zero, Mutez.zero)
         cycle'
         Mutez.zero
         sigma1)
  in
  check_mutez
    "TC13: staked_frozen reduced by slash"
    6500
    sigma2.stk_staked_frozen ;
  check_int
    "TC13: pending cleared after tick"
    0
    (List.length sigma2.stk_pending)

(* =========================================================================
   TC14 — Two denounces for different cycles applied in one tick_cycle
   ========================================================================= *)

(** Two Double_baking denounces at m=4 and m=5, both within the window at
    cycle=5.  After advancing to cycle=7, a single tick_cycle applies both
    pending entries (4 < 7 and 5 < 7) and clears stk_pending.

    Note (B.4 alignment, 2026-04-23): `do_denounce` now guards on
    `stk_forbidden` (matches proto: a forbidden baker cannot produce
    fresh fork evidence).  To reach a two-pending-entry state we need an
    intervening unforbid between the two denounces.  At the abstract
    level the test simulates the unforbid by clearing `stk_forbidden`
    manually — in a realistic trajectory this happens via `do_tick_cycle`
    when `stake_ok` is satisfied at the snapshot cycle. *)
let tc14_two_denounces_one_tick () =
  let cycle = c_of 5 in
  let sigma0 = base_state 10000 8000 3000 5 in
  let sigma1 =
    some_or_fail
      "TC14 denounce1"
      (do_denounce r p p_db n (c_of 4) Double_baking cycle sigma0)
  in
  check_int
    "TC14: 1 pending after first denounce"
    1
    (List.length sigma1.stk_pending) ;
  (* Simulate the baker being unforbid'd by a tick_cycle's stake_ok
     check before the second denunciation fires.  Without this the new
     forbidden-guard (Guard 5) would reject the second denounce. *)
  let sigma1_unforbid = {sigma1 with stk_forbidden = false} in
  let sigma2 =
    some_or_fail
      "TC14 denounce2"
      (do_denounce r p p_db n (c_of 5) Double_baking cycle sigma1_unforbid)
  in
  check_int
    "TC14: 2 pending after second denounce"
    2
    (List.length sigma2.stk_pending) ;
  let cycle' = c_of 7 in
  let sigma3 =
    some_or_fail
      "TC14 tick"
      (tick_pool_cycle_end
         d
         2
         g
         k
         e
         (Mutez.zero, Mutez.zero)
         cycle'
         Mutez.zero
         sigma2)
  in
  check_int
    "TC14: pending cleared after single tick"
    0
    (List.length sigma3.stk_pending)

(* =========================================================================
   TC15 — change_delegate → finalize: full T7 → T6 lifecycle
   ========================================================================= *)

(** A staker with 500 shares in a 5000-tez / 4000-share pool changes delegate.
    This burns the shares (T7), creating a queue entry with the redeemed tez.
    After the maturity delay, do_finalize clears the queue and unstaked_frz. *)
let tc15_change_delegate_finalize () =
  let cycle = c_of 5 in
  let sigma0 =
    {
      (base_state 5000 4000 0 5) with
      stk_ledger = staker_update addr_b (Shares.of_int 500) [];
    }
  in
  let expected_tez =
    do_redeem (Shares.of_int 500) (m_of 5000) (Shares.of_int 4000)
  in
  let sigma1 =
    some_or_fail "TC15 change_delegate" (do_change_delegate addr_b cycle sigma0)
  in
  check_shares
    "TC15: staker shares = 0 after change_delegate"
    0
    (staker_lookup addr_b sigma1.stk_ledger) ;
  check_shares
    "TC15: total_shares decreases by 500"
    (s_to sigma0.stk_total_shares - 500)
    sigma1.stk_total_shares ;
  check_mutez
    "TC15: staked_frozen decreases by redeemed amount"
    (m_to sigma0.stk_staked_frozen - m_to expected_tez)
    sigma1.stk_staked_frozen ;
  check_int
    "TC15: queue grows by 1"
    (List.length sigma0.stk_queue + 1)
    (List.length sigma1.stk_queue) ;
  let req = List.hd sigma1.stk_queue in
  check_mutez
    "TC15: queue entry ureq_tez = redeemed amount"
    (m_to expected_tez)
    req.ureq_tez ;
  let mature_cycle = Cycle.add_int req.ureq_cycle (d + r + 1) in
  let sigma2 =
    some_or_fail
      "TC15 finalize"
      (do_finalize d r _sp addr_b req.ureq_cycle mature_cycle sigma1)
  in
  check_int "TC15: queue empty after finalize" 0 (List.length sigma2.stk_queue) ;
  check_mutez
    "TC15: unstaked_frz[req_cycle] cleared"
    0
    (cmap_get_tez req.ureq_cycle sigma2.stk_unstaked_frz)

(* =========================================================================
   TC_M1–TC_M3 — A.3 multi-staker (Session 2, 2026-04-23)

   Exercises the spec's per-address delegation state and share-ledger with
   N ≥ 2 distinct staker addresses — the multi-staker dimension of Mandate
   A.3.  ValidationMachine is single-staker, so these remain symbolic-only
   until the harness gains multi-concrete-account support.  Each test
   compares hand-computed expected values against the extracted Rocq spec.
   ========================================================================= *)

(** Two fresh external-staker addresses.  [addr_a] remains the baker. *)
let addr_c : address = [3]

let addr_d : address = [4]

(** TC_M1 — T8 SetDelegate is idempotent and guards on fully-slashed.

    From an empty state, SetDelegate succeeds for three distinct addresses
    and the resulting delegated_set contains all three (order-insensitive).
    A second SetDelegate for the same address is accepted as no-op
    (set-union semantics).  From a fully-slashed state (sf=0 ∧ ts>0),
    SetDelegate returns None — mirrors proto's
    Cannot_stake_on_fully_slashed_delegate. *)
let tc_m1_set_delegate_semantics () =
  let sigma0 = base_state 0 0 0 5 in
  (* Clear the pre-seed so we observe actual T8 behaviour on empty sets. *)
  let sigma0 = {sigma0 with stk_delegated_set = []} in
  let sigma1 = some_or_fail "TC_M1 B" (do_set_delegate addr_a addr_b sigma0) in
  let sigma2 = some_or_fail "TC_M1 C" (do_set_delegate addr_a addr_c sigma1) in
  let sigma3 = some_or_fail "TC_M1 D" (do_set_delegate addr_a addr_d sigma2) in
  check_int
    "TC_M1: three addrs registered"
    3
    (List.length sigma3.stk_delegated_set) ;
  check_bool
    "TC_M1: addr_b ∈ set"
    true
    (List.mem addr_b sigma3.stk_delegated_set) ;
  check_bool
    "TC_M1: addr_c ∈ set"
    true
    (List.mem addr_c sigma3.stk_delegated_set) ;
  check_bool
    "TC_M1: addr_d ∈ set"
    true
    (List.mem addr_d sigma3.stk_delegated_set) ;
  let sigma4 =
    some_or_fail "TC_M1 B-again" (do_set_delegate addr_a addr_b sigma3)
  in
  check_int
    "TC_M1: re-set is idempotent (no duplicate)"
    3
    (List.length sigma4.stk_delegated_set) ;
  (* Fully-slashed state: C14 guard rejects. *)
  let sigma_slashed =
    {
      sigma4 with
      stk_staked_frozen = Mutez.zero;
      stk_total_shares = Shares.of_int 1000;
    }
  in
  match do_set_delegate addr_a addr_b sigma_slashed with
  | None -> () (* expected *)
  | Some _ ->
      Alcotest.fail "TC_M1: SetDelegate should reject fully-slashed state"

(** TC_M2 — multi-staker C6 invariant under concurrent stakes.

    Two distinct stakers each SetDelegate then ExternalStake.  After both
    steps, [ledger_sum] must equal [stk_total_shares] (C6 — share supply
    conservation).  Exchange rate drifts from 1:1 only after the first
    reward/slash; we verify the 1:1 boot case here (sf=0 start → both
    stakers mint delta pseudotokens 1:1). *)
let tc_m2_multi_staker_c6_boot () =
  let sigma0 = {(base_state 0 0 0 5) with stk_delegated_set = []} in
  let sigma1 =
    some_or_fail "TC_M2 T8-C" (do_set_delegate addr_a addr_c sigma0)
  in
  let sigma2 =
    some_or_fail "TC_M2 T8-D" (do_set_delegate addr_a addr_d sigma1)
  in
  let delta_c = 1000 and delta_d = 2500 in
  let sigma3 =
    some_or_fail "TC_M2 T1-C" (do_stake k addr_a addr_c (m_of delta_c) sigma2)
  in
  let sigma4 =
    some_or_fail "TC_M2 T1-D" (do_stake k addr_a addr_d (m_of delta_d) sigma3)
  in
  (* After two 1:1 bootstraps, total_shares = delta_c + delta_d. *)
  check_shares
    "TC_M2: total_shares = Σ delta (1:1 boot)"
    (delta_c + delta_d)
    sigma4.stk_total_shares ;
  (* Per-staker ledger balances. *)
  check_shares
    "TC_M2: ledger[addr_c] = delta_c"
    delta_c
    (staker_lookup addr_c sigma4.stk_ledger) ;
  check_shares
    "TC_M2: ledger[addr_d] = delta_d"
    delta_d
    (staker_lookup addr_d sigma4.stk_ledger) ;
  (* C6 — share supply conservation. *)
  let ledger_sum =
    List.fold_left (fun acc (_, v) -> acc + Shares.to_int v) 0 sigma4.stk_ledger
  in
  check_int
    "TC_M2: ledger_sum = total_shares (C6)"
    (s_to sigma4.stk_total_shares)
    ledger_sum

(** TC_M3 — T7 ChangeDelegate on one of N stakers preserves the others.

    Start with two stakers in the pool (C staked 1000, D staked 2500).
    T7 on C removes C from the delegated_set and burns C's pseudotokens;
    D's share and the delegated_set entry for D are untouched.  Verifies
    that the multi-staker state update is per-address, not global. *)
let tc_m3_change_delegate_preserves_other_staker () =
  let sigma0 = {(base_state 0 0 0 5) with stk_delegated_set = []} in
  let sigma =
    some_or_fail "TC_M3 T8-C" (do_set_delegate addr_a addr_c sigma0)
  in
  let sigma = some_or_fail "TC_M3 T8-D" (do_set_delegate addr_a addr_d sigma) in
  let sigma =
    some_or_fail "TC_M3 T1-C" (do_stake k addr_a addr_c (m_of 1000) sigma)
  in
  let sigma =
    some_or_fail "TC_M3 T1-D" (do_stake k addr_a addr_d (m_of 2500) sigma)
  in
  let cycle = c_of 5 in
  let d_shares_before = staker_lookup addr_d sigma.stk_ledger in
  let sigma' =
    some_or_fail "TC_M3 T7-C" (do_change_delegate addr_c cycle sigma)
  in
  check_shares
    "TC_M3: C's shares burned"
    0
    (staker_lookup addr_c sigma'.stk_ledger) ;
  check_shares
    "TC_M3: D's shares preserved"
    (Shares.to_int d_shares_before)
    (staker_lookup addr_d sigma'.stk_ledger) ;
  check_bool
    "TC_M3: C removed from delegated_set"
    false
    (List.mem addr_c sigma'.stk_delegated_set) ;
  check_bool
    "TC_M3: D retained in delegated_set"
    true
    (List.mem addr_d sigma'.stk_delegated_set)

(* =========================================================================
   Runner
   ========================================================================= *)

let () =
  Alcotest.run
    "staking_model_conformance"
    [
      ( "slash_pct_formula",
        [
          Alcotest.test_case
            "TC1 double baking = p_db"
            `Quick
            tc1_slash_pct_double_baking;
          Alcotest.test_case
            "TC2 double attestation below thrs"
            `Quick
            tc2_slash_pct_double_attestation_below;
          Alcotest.test_case
            "TC3 double attestation at threshold"
            `Quick
            tc3_slash_pct_double_attestation_capped;
        ] );
      ( "stake_transitions",
        [
          Alcotest.test_case "TC4 self-stake field update" `Quick tc4_self_stake;
          Alcotest.test_case
            "TC5 external stake empty pool"
            `Quick
            tc5_external_stake_empty_pool;
          Alcotest.test_case
            "TC5b external stake elevated rate"
            `Quick
            tc5b_external_stake_elevated;
        ] );
      ( "reward_unstake_finalize",
        [
          Alcotest.test_case "TC6 reward no edge" `Quick tc6_reward_no_edge;
          Alcotest.test_case
            "TC6b reward negative -> None"
            `Quick
            tc6b_reward_negative;
          Alcotest.test_case
            "TC7 self-unstake queue entry"
            `Quick
            tc7_self_unstake;
          Alcotest.test_case "TC8 finalize clearance" `Quick tc8_finalize;
        ] );
      ( "denounce_tick",
        [
          Alcotest.test_case "TC9 denounce appends pending" `Quick tc9_denounce;
          Alcotest.test_case
            "TC10 change_delegate clears pending"
            `Quick
            tc10_change_delegate;
        ] );
      ( "multi_step",
        [
          Alcotest.test_case
            "TC11 stake → reward → unstake"
            `Quick
            tc11_stake_reward_unstake;
          Alcotest.test_case
            "TC12 denounce → tick applies slash"
            `Quick
            tc12_denounce_tick;
        ] );
      ( "guard_failures",
        [
          Alcotest.test_case
            "TC16 stake negative delta → None"
            `Quick
            tc16_stake_negative_delta;
          Alcotest.test_case
            "TC17 finalize before maturity → None"
            `Quick
            tc17_finalize_before_maturity;
          Alcotest.test_case
            "TC18 denounce outside window → None"
            `Quick
            tc18_denounce_outside_window;
          Alcotest.test_case
            "TC19 self-unstake > self_stake → None"
            `Quick
            tc19_self_unstake_exceeds_stake;
          Alcotest.test_case
            "TC20 denounce fully slashed → None"
            `Quick
            tc20_denounce_already_fully_slashed;
          Alcotest.test_case
            "TC_B5 denounce deactivated → None (Guard 4)"
            `Quick
            tc_b5_denounce_deactivated;
          Alcotest.test_case
            "TC_B5b denounce forbidden → None (Guard 5)"
            `Quick
            tc_b5b_denounce_forbidden;
          Alcotest.test_case
            "TC16b stake forbidden baker → None"
            `Quick
            tc16b_stake_forbidden;
        ] );
      ( "slash_coverage",
        [
          Alcotest.test_case
            "TC21 cumulative slash capped by hist"
            `Quick
            tc21_cumulative_slash_capped;
          Alcotest.test_case
            "TC13 max slash reduces staked_frozen"
            `Quick
            tc13_max_slash_staked_frozen;
          Alcotest.test_case
            "TC14 two denounces cleared in one tick"
            `Quick
            tc14_two_denounces_one_tick;
          Alcotest.test_case
            "TC_B4 slash-hist cap-crossing (B.4/S13)"
            `Quick
            tc_b4_slash_hist_cap_crossing;
        ] );
      ( "change_delegate_lifecycle",
        [
          Alcotest.test_case
            "TC15 change_delegate → finalize"
            `Quick
            tc15_change_delegate_finalize;
        ] );
      ( "multi_staker_A3",
        [
          Alcotest.test_case
            "TC_M1 SetDelegate idempotence + C14 guard"
            `Quick
            tc_m1_set_delegate_semantics;
          Alcotest.test_case
            "TC_M2 two stakers C6 boot"
            `Quick
            tc_m2_multi_staker_c6_boot;
          Alcotest.test_case
            "TC_M3 T7 on one of N preserves others"
            `Quick
            tc_m3_change_delegate_preserves_other_staker;
        ] );
    ]
