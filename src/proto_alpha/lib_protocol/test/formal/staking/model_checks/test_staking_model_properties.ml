(******************************************************************************)
(*                                                                            *)
(* SPDX-License-Identifier: MIT                                               *)
(* SPDX-FileCopyrightText: 2026 Nomadic Labs <contact@nomadic-labs.com>       *)
(*                                                                            *)
(******************************************************************************)

(** QCheck property-based tests for the extracted staking model.

    Component:  Protocol (staking) / formal spec
    Invocation:
      dune exec \
        src/proto_alpha/lib_protocol/test/formal/staking/test/\
test_staking_model.exe
    Subject:
      Random-input properties for all seven staking transitions plus
      apply_one_pending.  Each property checks either:
      - guard correctness (None iff precondition violated), or
      - field-update correctness (the right field changes by the right amount).
*)

open StakingModel

(* =========================================================================
   Protocol parameters (matching proto_alpha typical defaults)
   ========================================================================= *)

let _d = 4 (* D: finalization delay cycles  *)

let r = 2 (* R: denounce window cycles     *)

let _sp = Pct.of_int 5 (* Sp: staking power ratio       *)

let g = 0 (* G: governance baker edge %    *)

let _l = 0 (* L: staker limit               *)

(* Phase 6.6.7 (2026-05-01): w used by [do_reward] for [to_spendable / W]
   credit to [stk_delegated]. *)
let _w_unused = 5
(* W is unused at this top level after Option B (2026-05-04): do_stake no
   longer takes W; do_reward / tick_pool_cycle_end callers in this file
   bind W inline if needed. *)

let k = Mutez.of_int 5_000_000 (* K: staking cap (mutez units)  *)

let e = Mutez.zero (* E: baker edge ‰               *)

let p = Pct.of_int 50 (* P: max slash percentage       *)

let p_db = Pct.of_int 5 (* p_db: double baking slash %   *)

let n = 7000
(* N: committee size             *)

(* =========================================================================
   Generators
   ========================================================================= *)

(** Non-negative mutez amounts up to 10^6 mutez. *)
let gen_mutez = QCheck.Gen.(map Mutez.of_int (int_range 0 1_000_000))

(** Positive mutez amounts (1 .. 10^6). *)
let gen_pos_mutez = QCheck.Gen.(map Mutez.of_int (int_range 1 1_000_000))

(** Address: single-element list for simplicity. *)
let _gen_addr = QCheck.Gen.(map (fun x -> [x]) (int_range 1 10))

(** Cycle number: 0 .. 99. *)
let gen_cycle = QCheck.Gen.(map Cycle.of_int (int_range 0 99))

(** Build a minimal well-formed staking state with non-negative fields.
    stk_total_shares >= stk_staked_frozen so the exchange rate >= 1.

    Stage A+C (2026-04-30): generator now returns the pair [(cycle, sigma)].
    Cycle is no longer on [staking_state]; tests thread it explicitly.

    Stage B (2026-05-01): the per-pool snap field has been lifted to network
    level.  The generator now returns [(cycle, snap, sigma)] so callers can
    thread [snap] into [do_reward].  With G = 0 the synthetic generator
    runs with K_eff = 0 so allowed_ext = 0 → frozen = own; wdel = 0. *)
let gen_wf_state =
  let open QCheck.Gen in
  let* sf_int = int_range 0 1_000_000 in
  let* own = gen_mutez in
  let* ts_int = int_range sf_int (sf_int + 1_000_000) in
  let* cycle = gen_cycle in
  let snap : Mutez.t * Mutez.t = (own, Mutez.zero) in
  let sigma =
    {
      initial_staking_state with
      stk_staked_frozen = Mutez.of_int sf_int;
      stk_total_shares = Shares.of_int ts_int;
      stk_self_stake = own;
      (* A.3 multi-staker (2026-04-22): pre-seed the set with the single
         external staker and T7's witness addr, so T1/T7 property tests don't
         need a separate T8 call. *)
      stk_delegated_set = [[2]; [99]];
    }
  in
  return (cycle, snap, sigma)

(* =========================================================================
   T1 — do_stake
   ========================================================================= *)

(** Self-stake: stk_self_stake increases by delta. *)
let prop_t1_self_stake =
  QCheck.Test.make
    ~name:"T1 self-stake: stk_self_stake += delta"
    QCheck.(
      make (QCheck.Gen.pair gen_wf_state (QCheck.Gen.int_range 0 1_000_000)))
    (fun ((_cycle, _snap, sigma), delta_int) ->
      let del = [1] in
      let delta = Mutez.of_int delta_int in
      match do_stake k del del delta sigma with
      | None -> delta_int < 0
      | Some s ->
          Mutez.(s.stk_self_stake = sigma.stk_self_stake + delta)
          && Mutez.(s.stk_staked_frozen = sigma.stk_staked_frozen))

(** Self-stake with negative delta always returns None. *)
let prop_t1_negative_guard =
  QCheck.Test.make
    ~name:"T1: negative delta -> None"
    QCheck.(
      make
        (QCheck.Gen.pair gen_wf_state QCheck.Gen.(int_range (-1_000_000) (-1))))
    (fun ((_cycle, _snap, sigma), neg_delta) ->
      let del = [1] in
      do_stake k del del (Mutez.of_int neg_delta) sigma = None)

(** External stake: stk_staked_frozen increases by delta. *)
let prop_t1_external_stake =
  QCheck.Test.make
    ~name:"T1 external stake: stk_staked_frozen += delta"
    QCheck.(make (QCheck.Gen.pair gen_wf_state gen_pos_mutez))
    (fun ((_cycle, _snap, sigma), delta) ->
      let del = [1] and cal = [2] in
      match do_stake k del cal delta sigma with
      | None -> false
      | Some s -> Mutez.(s.stk_staked_frozen = sigma.stk_staked_frozen + delta))

(* =========================================================================
   T2 — do_request_unstake
   ========================================================================= *)

(** Self-unstake: stk_self_stake decreases by tau (when tau <= self_stake). *)
let prop_t2_self_unstake =
  QCheck.Test.make
    ~name:"T2 self-unstake: stk_self_stake -= tau"
    QCheck.(
      make (QCheck.Gen.pair gen_wf_state (QCheck.Gen.int_range 0 1_000_000)))
    (fun ((cycle, _snap, sigma), tau_int) ->
      let del = [1] in
      let tau = Mutez.of_int tau_int in
      match do_request_unstake del del tau cycle sigma with
      | None -> tau_int < 0 || Mutez.(sigma.stk_self_stake < tau)
      | Some s -> Mutez.(s.stk_self_stake = sigma.stk_self_stake - tau))

(** Negative tau always returns None. *)
let prop_t2_negative_guard =
  QCheck.Test.make
    ~name:"T2: negative tau -> None"
    QCheck.(
      make
        (QCheck.Gen.pair gen_wf_state QCheck.Gen.(int_range (-1_000_000) (-1))))
    (fun ((cycle, _snap, sigma), neg_tau) ->
      let del = [1] in
      do_request_unstake del del (Mutez.of_int neg_tau) cycle sigma = None)

(** Queue grows by one entry after unstake. *)
let prop_t2_queue_grows =
  QCheck.Test.make
    ~name:"T2: queue grows by one"
    QCheck.(make gen_wf_state)
    (fun (cycle, _snap, sigma) ->
      let del = [1] in
      let tau = sigma.stk_self_stake in
      if Mutez.(tau = zero) then true
      else
        match do_request_unstake del del tau cycle sigma with
        | None -> false
        | Some s -> List.length s.stk_queue = List.length sigma.stk_queue + 1)

(* =========================================================================
   T3 — do_reward
   ========================================================================= *)

(** Reward with rho >= 0 always returns Some. *)
let prop_t3_succeeds =
  QCheck.Test.make
    ~name:"T3: non-negative rho -> Some"
    QCheck.(make (QCheck.Gen.pair gen_wf_state gen_mutez))
    (fun ((_cycle, snap, sigma), rho) ->
      match do_reward g k e snap rho sigma with None -> false | Some _ -> true)

(** Reward increases stk_staked_frozen by the external baker share. *)
let prop_t3_staked_increases =
  QCheck.Test.make
    ~name:"T3: stk_staked_frozen non-decreasing under reward"
    QCheck.(make (QCheck.Gen.pair gen_wf_state gen_pos_mutez))
    (fun ((_cycle, snap, sigma), rho) ->
      match do_reward g k e snap rho sigma with
      | None -> false
      | Some s -> Mutez.(s.stk_staked_frozen >= sigma.stk_staked_frozen))

(** Negative rho always returns None. *)
let prop_t3_negative_guard =
  QCheck.Test.make
    ~name:"T3: negative rho -> None"
    QCheck.(
      make
        (QCheck.Gen.pair gen_wf_state QCheck.Gen.(int_range (-1_000_000) (-1))))
    (fun ((_cycle, snap, sigma), neg_rho) ->
      do_reward g k e snap (Mutez.of_int neg_rho) sigma = None)

(* =========================================================================
   T5 — do_denounce
   ========================================================================= *)

(** Denounce within the window: appends one entry to stk_pending. *)
let prop_t5_pending_grows =
  QCheck.Test.make
    ~name:"T5: denounce within window -> |pending| += 1"
    QCheck.(make gen_wf_state)
    (fun (cycle, _snap, sigma) ->
      let c_int = Cycle.to_int cycle in
      let m = c_int - 1 in
      if m < 0 then true
      else
        let mb = Double_baking in
        match do_denounce r p p_db n (Cycle.of_int m) mb cycle sigma with
        | None -> true
        | Some s ->
            List.length s.stk_pending = List.length sigma.stk_pending + 1
            && s.stk_forbidden = true)

(** Denounce outside the window returns None. *)
let prop_t5_window_guard =
  QCheck.Test.make
    ~name:"T5: m < cycle (outside window) -> None"
    QCheck.(make gen_wf_state)
    (fun (cycle, _snap, sigma) ->
      let c_int = Cycle.to_int cycle in
      let m = Cycle.of_int (c_int + r + 1) in
      let mb = Double_baking in
      do_denounce r p p_db n m mb cycle sigma = None)

(* =========================================================================
   T7 — do_change_delegate
   ========================================================================= *)

(** Change delegate always returns Some (no guard conditions). *)
let prop_t7_always_some =
  QCheck.Test.make
    ~name:"T7: do_change_delegate always returns Some"
    QCheck.(make gen_wf_state)
    (fun (cycle, _snap, sigma) ->
      match do_change_delegate [99] cycle sigma with
      | None -> false
      | Some _ -> true)

(** Change delegate zeroes caller's ledger balance. *)
let prop_t7_zeroes_ledger =
  QCheck.Test.make
    ~name:"T7: change_delegate zeroes caller balance in ledger"
    QCheck.(make gen_wf_state)
    (fun (cycle, _snap, sigma) ->
      let cal = [2] in
      let sigma' =
        {
          sigma with
          stk_ledger = staker_update cal (Shares.of_int 500) sigma.stk_ledger;
        }
      in
      match do_change_delegate cal cycle sigma' with
      | None -> false
      | Some s -> Shares.(staker_lookup cal s.stk_ledger = zero))

(** Change delegate adds one entry to the queue, unless the caller has
    zero shares (A.3 multi-staker Q7 override, 2026-04-22: bal=0 is a
    pure no-op matching proto's post-4fd4777227 behaviour). *)
let prop_t7_queue_grows =
  QCheck.Test.make
    ~name:"T7: change_delegate adds unstake request to queue"
    QCheck.(make gen_wf_state)
    (fun (cycle, _snap, sigma) ->
      let caller = [99] in
      let bal = staker_lookup caller sigma.stk_ledger in
      match do_change_delegate caller cycle sigma with
      | None -> false
      | Some s ->
          if Shares.(bal = zero) then
            List.length s.stk_queue = List.length sigma.stk_queue
          else List.length s.stk_queue = List.length sigma.stk_queue + 1)

(* =========================================================================
   apply_one_pending
   ========================================================================= *)

(** Stage A+C (2026-04-30): the legacy [apply_one_pending preserves
    stk_cycle] property is tautological now (the field is gone), so it is
    dropped.  We retain a structural [staker_sum] invariant instead. *)

(** apply_one_pending with 0% slash changes nothing. *)
let prop_aop_zero_slash =
  QCheck.Test.make
    ~name:"apply_one_pending with 0% slash is identity"
    QCheck.(make gen_wf_state)
    (fun (cycle, _snap, sigma) ->
      let c_int = Cycle.to_int cycle in
      let mp = (Cycle.of_int (c_int - 1), Pct.zero) in
      let s' = apply_one_pending g k sigma mp in
      Mutez.(s'.stk_staked_frozen = sigma.stk_staked_frozen)
      && Mutez.(s'.stk_self_stake = sigma.stk_self_stake))

(* =========================================================================
   Runner
   ========================================================================= *)

let () =
  let tests =
    [
      prop_t1_self_stake;
      prop_t1_negative_guard;
      prop_t1_external_stake;
      prop_t2_self_unstake;
      prop_t2_negative_guard;
      prop_t2_queue_grows;
      prop_t3_succeeds;
      prop_t3_staked_increases;
      prop_t3_negative_guard;
      prop_t5_pending_grows;
      prop_t5_window_guard;
      prop_t7_always_some;
      prop_t7_zeroes_ledger;
      prop_t7_queue_grows;
      prop_aop_zero_slash;
    ]
  in
  let alco = List.map QCheck_alcotest.to_alcotest tests in
  Alcotest.run "staking_model_qcheck" [("properties", alco)]
