(*****************************************************************************)
(*                                                                           *)
(* SPDX-License-Identifier: MIT                                              *)
(* SPDX-FileCopyrightText: 2026 Nomadic Labs <contact@nomadic-labs.com>      *)
(*                                                                           *)
(*****************************************************************************)

(** Finding F-11 — multi-delegate slash-percentage aggregation
    (lens-1 top-5).

    Closure: new T9 transition `do_denounce_batch_net` aggregates
    co-denounced rights before applying `do_slash_pct`, mirroring
    proto's `Slash_percentage.for_double_attestation` which sums
    attesting rights across all delegates in a single denunciation
    batch and applies the quadratic formula on the combined total.
    The fragmentation deterrent property — `(Σn_i)² ≥ Σ(n_i²)`,
    strict for non-trivial fragmentation — is preserved at the
    spec level: every baker in a batch shares the SAME combined
    percent in their pending entry, so spec/proto agree on the
    economic deterrent against right-fragmentation evasion.

    This regression exercises both axes of the closure:

    - **Quadratic deterrent (numeric)**: at committee size N=67
      (T_thrs=23, T_thrs²=529) and max-slashing P=5000 (= 50% at
      0.01% precision), single-baker individual slash for n=10
      computes to 946 (= ceil(100·5000/529)); combined slash for
      N=20 (= 2 bakers × 10 rights) computes to 3781
      (= ceil(400·5000/529)) — exactly 4× the per-baker
      fragmented value as the quadratic predicts.

    - **Batched transition shares one combined percent**: after
      `do_denounce_batch_net` runs on a 2-baker batch with
      individual rights [10, 10], BOTH bakers' pending entries
      carry the SAME combined percent (= 3781), not each baker's
      individual quadratic (= 946).  This is the load-bearing
      F-11 closure.

    Status: GREEN expected.  On RED: re-open F-11 (likely the
    `sum_rights_entries` aggregation drifted, or the per-pool
    fold passes individual `n_i` instead of the combined `N`). *)

(* -------------------------------------------------------------------------- *)
(*  Setup                                                                     *)
(* -------------------------------------------------------------------------- *)

let baker_a : StakingModel.address = [1]

let baker_b : StakingModel.address = [2]

let denouncer : StakingModel.address = [99]

let cycle_misbehaviour = 3

let cycle_current = 4 (* m < current_cycle, so denunciation deferred per F-16 *)

let own_frozen = 1_000_000 (* per-baker initial frozen at cycle_misbehaviour *)

let r_test = 20 (* slashable_deposits_period *)

let p_test = 5000 (* max_slashing percentage at 0.01% precision *)

let n_committee = 67 (* committee size — T_thrs = 1 + 66/3 = 23 *)

let mk_pool : StakingModel.staking_state =
  let cycle_z = StakingModel.Cycle.of_int cycle_misbehaviour in
  let own_z = StakingModel.Mutez.of_int own_frozen in
  {
    StakingModel.initial_staking_state with
    stk_self_stake = own_z;
    stk_initial_frz = [(cycle_z, own_z)];
  }

let build_2_baker_network () : StakingModel.network_state =
  {
    StakingModel.bakers = [(baker_a, mk_pool); (baker_b, mk_pool)];
    current_cycle = StakingModel.Cycle.of_int cycle_current;
    net_selection = [];
    net_consensus = [];
  }

(* -------------------------------------------------------------------------- *)
(*  Quadratic deterrent — numeric                                             *)
(* -------------------------------------------------------------------------- *)

(** Compute proto-faithful quadratic slash percent at 0.01% precision:
    [ceil((n × n × P) / (T_thrs × T_thrs))], capped at [P].  Mirrors
    `do_slash_pct (Double_attestation n)` from the spec. *)
let quadratic_slash_pct ~committee_size ~p_max n =
  let t_thrs = 1 + ((committee_size - 1) / 3) in
  let t_sq = t_thrs * t_thrs in
  let raw_num = n * n * p_max in
  let ceil_div = (raw_num + t_sq - 1) / t_sq in
  Stdlib.min p_max ceil_div

let tc_quadratic_deterrent_at_n10 () =
  let frag_pct =
    quadratic_slash_pct ~committee_size:n_committee ~p_max:p_test 10
  in
  let comb_pct =
    quadratic_slash_pct ~committee_size:n_committee ~p_max:p_test 20
  in
  Alcotest.(check int)
    "fragmented per-baker percent at n=10 (T_thrs=23, P=5000)"
    946
    frag_pct ;
  Alcotest.(check int)
    "combined percent at N=20 (T_thrs=23, P=5000) = 4 × fragmented"
    3781
    comb_pct ;
  (* Combined > 2 × fragmented: this is the load-bearing deterrent.
     The factor of 2 here is conservative; the actual ratio at this
     n is ≈ 4 (3781 / 946 ≈ 3.997), reflecting the quadratic. *)
  Alcotest.(check bool)
    "combined > 2 × fragmented (deterrent property)"
    true
    (comb_pct > 2 * frag_pct)

(* -------------------------------------------------------------------------- *)
(*  Batched transition shares one combined percent                            *)
(* -------------------------------------------------------------------------- *)

let tc_batch_shares_combined_percent () =
  let n_initial = build_2_baker_network () in
  let entries =
    [
      {
        StakingModel.de_baker = baker_a;
        de_rights = 10;
        de_rewarded = denouncer;
      };
      {
        StakingModel.de_baker = baker_b;
        de_rights = 10;
        de_rewarded = denouncer;
      };
    ]
  in
  let n_after =
    match
      StakingModel.do_denounce_batch_net
        r_test
        (StakingModel.Pct.of_int p_test)
        (StakingModel.Pct.of_int p_test)
        n_committee
        (StakingModel.Cycle.of_int cycle_misbehaviour)
        ~level:cycle_misbehaviour
        ~round:0
        entries
        n_initial
    with
    | Some n -> n
    | None -> Alcotest.fail "do_denounce_batch_net returned None"
  in
  let pool_a = StakingModel.net_lookup baker_a n_after in
  let pool_b = StakingModel.net_lookup baker_b n_after in
  let expected_combined =
    quadratic_slash_pct ~committee_size:n_committee ~p_max:p_test 20
  in
  let expected_fragmented =
    quadratic_slash_pct ~committee_size:n_committee ~p_max:p_test 10
  in
  match
    (pool_a.StakingModel.stk_pending, pool_b.StakingModel.stk_pending)
  with
  | [(_m_a, (p_a, _is_self_a))], [(_m_b, (p_b, _is_self_b))] ->
      Alcotest.(check int)
        "baker_a pending percent = combined N quadratic (= 3781, NOT \
         individual 946)"
        expected_combined
        (StakingModel.Pct.to_int p_a) ;
      Alcotest.(check int)
        "baker_b pending percent = combined N quadratic (= same as baker_a)"
        expected_combined
        (StakingModel.Pct.to_int p_b) ;
      Alcotest.(check bool)
        "combined percent ≠ fragmented per-baker percent (F-11 closure \
         load-bearing assertion)"
        true
        (StakingModel.Pct.to_int p_a <> expected_fragmented) ;
      (* Both bakers are now forbidden post-denunciation. *)
      Alcotest.(check bool)
        "baker_a is forbidden post-batch"
        true
        pool_a.StakingModel.stk_forbidden ;
      Alcotest.(check bool)
        "baker_b is forbidden post-batch"
        true
        pool_b.StakingModel.stk_forbidden
  | _ ->
      Alcotest.failf
        "F-11: unexpected pending shape — pool_a has %d entries, pool_b has \
         %d entries (expected 1 each)"
        (List.length pool_a.StakingModel.stk_pending)
        (List.length pool_b.StakingModel.stk_pending)

(* -------------------------------------------------------------------------- *)
(*  Empty batch is a no-op                                                    *)
(* -------------------------------------------------------------------------- *)

let tc_empty_batch_is_noop () =
  let n_initial = build_2_baker_network () in
  let n_after =
    match
      StakingModel.do_denounce_batch_net
        r_test
        (StakingModel.Pct.of_int p_test)
        (StakingModel.Pct.of_int p_test)
        n_committee
        (StakingModel.Cycle.of_int cycle_misbehaviour)
        ~level:cycle_misbehaviour
        ~round:0
        []
        n_initial
    with
    | Some n -> n
    | None -> Alcotest.fail "empty batch returned None"
  in
  Alcotest.(check int)
    "empty batch leaves baker_a's pending unchanged (= 0 entries)"
    0
    (List.length
       (StakingModel.net_lookup baker_a n_after).StakingModel.stk_pending) ;
  Alcotest.(check bool)
    "empty batch leaves baker_a not-forbidden"
    false
    (StakingModel.net_lookup baker_a n_after).StakingModel.stk_forbidden

(* -------------------------------------------------------------------------- *)
(*  Single-entry batch matches do_denounce_net behavior on its own n          *)
(* -------------------------------------------------------------------------- *)

let tc_single_entry_batch_uses_individual_n () =
  (* With one entry, combined_N = individual_n, so a single-entry batch
     and a regular do_denounce_net should yield identical pending percents. *)
  let n_initial = build_2_baker_network () in
  let single_n = 10 in
  let n_batched =
    match
      StakingModel.do_denounce_batch_net
        r_test
        (StakingModel.Pct.of_int p_test)
        (StakingModel.Pct.of_int p_test)
        n_committee
        (StakingModel.Cycle.of_int cycle_misbehaviour)
        ~level:cycle_misbehaviour
        ~round:0
        [
          {
            StakingModel.de_baker = baker_a;
            de_rights = single_n;
            de_rewarded = denouncer;
          };
        ]
        n_initial
    with
    | Some n -> n
    | None -> Alcotest.fail "single-entry batch returned None"
  in
  let n_separate =
    match
      StakingModel.do_denounce_net
        r_test
        (StakingModel.Pct.of_int p_test)
        (StakingModel.Pct.of_int p_test)
        n_committee
        baker_a
        (StakingModel.Cycle.of_int cycle_misbehaviour)
        ~level:cycle_misbehaviour
        ~round:0
        (StakingModel.Double_attestation single_n)
        ~rewarded:denouncer
        n_initial
    with
    | Some n -> n
    | None -> Alcotest.fail "single do_denounce_net returned None"
  in
  let p_batched =
    match
      (StakingModel.net_lookup baker_a n_batched).StakingModel.stk_pending
    with
    | [(_, (p, _))] -> StakingModel.Pct.to_int p
    | _ -> Alcotest.fail "expected one pending entry (batched)"
  in
  let p_separate =
    match
      (StakingModel.net_lookup baker_a n_separate).StakingModel.stk_pending
    with
    | [(_, (p, _))] -> StakingModel.Pct.to_int p
    | _ -> Alcotest.fail "expected one pending entry (separate)"
  in
  Alcotest.(check int)
    "single-entry batch matches single do_denounce_net (combined_N = \
     individual_n)"
    p_separate
    p_batched

let () =
  Alcotest.run
    "staking-regressions-f11"
    [
      ( "f11_batched_denunciation",
        [
          Alcotest.test_case
            "quadratic deterrent: combined > 2 × fragmented (numeric)"
            `Quick
            tc_quadratic_deterrent_at_n10;
          Alcotest.test_case
            "batched transition: both bakers share combined percent"
            `Quick
            tc_batch_shares_combined_percent;
          Alcotest.test_case
            "empty batch is a no-op"
            `Quick
            tc_empty_batch_is_noop;
          Alcotest.test_case
            "single-entry batch matches do_denounce_net (degenerate case)"
            `Quick
            tc_single_entry_batch_uses_individual_n;
        ] );
    ]
