(*****************************************************************************)
(*                                                                           *)
(* SPDX-License-Identifier: MIT                                              *)
(* Copyright (c) 2026 Nomadic Labs, <contact@nomadic-labs.com>               *)
(*                                                                           *)
(*****************************************************************************)

(* CLST stake allocation — cycle-end computation of per-delegate allocations.

   At each cycle boundary, allocations are recomputed from scratch:

   1. Compute each registered delegate's target allocation via [compute_cap].
   2. Greedily allocate from the pool in public-key-hash order.
   3. Clear allocations for unregistered delegates.

   Allocations are pure accounting: no tez is physically moved from
   [CLST_deposits].  The per-delegate amounts in [Clst.Allocated_stake] are
   used by the baking-rights computation to include CLST stake, but the tez
   remains in the pool so that stakers can always redeem their tokens.

   Slashing of CLST allocations is deferred to a later MR. *)

(* --- Cap computation --- *)

(* [compute_cap] determines the maximum tez that CLST can allocate to a
   delegate, based on the delegate's own frozen stake and two parameters:

     cap = own_frozen
           * (limit_of_staking_over_baking_millionth / 1_000_000)
           * (ratio_of_clst_staking_over_direct_staking_billionth / 1_000_000_000)

   Example: own_frozen = 200k tez, limit_of_staking_over_baking = 5
   (i.e. 5_000_000 millionths), ratio = 20% (i.e. 200_000_000 billionths):
     max_staked = 200k * 5_000_000 / 1_000_000 = 1M tez
     cap        = 1M  * 200_000_000 / 1_000_000_000 = 200k tez *)
let compute_cap ~own_frozen ~limit_of_staking_over_baking_millionth
    ~ratio_of_clst_staking_over_direct_staking_billionth =
  let open Result_syntax in
  let* max_staked =
    Tez_repr.mul_ratio
      ~rounding:`Down
      own_frozen
      ~num:(Int64.of_int32 limit_of_staking_over_baking_millionth)
      ~den:1_000_000L
  in
  Tez_repr.mul_ratio
    ~rounding:`Down
    max_staked
    ~num:(Int64.of_int32 ratio_of_clst_staking_over_direct_staking_billionth)
    ~den:1_000_000_000L

(* [compute_target ctxt delegate params] returns the target allocation for a
   registered delegate based on its current staking parameters and CLST
   registration parameters. *)
let compute_target ctxt delegate params =
  let open Lwt_result_syntax in
  let* staking_balance = Stake_storage.get_full_staking_balance ctxt delegate in
  let own_frozen = Full_staking_balance_repr.own_frozen staking_balance in
  let* staking_params = Delegate_staking_parameters.of_delegate ctxt delegate in
  let limit_of_staking_over_baking_millionth =
    staking_params
      .Staking_parameters_repr.limit_of_staking_over_baking_millionth
  in
  let ratio_of_clst_staking_over_direct_staking_billionth =
    params
      .Clst_delegates_parameters_repr
       .ratio_of_clst_staking_over_direct_staking_billionth
  in
  Lwt.return
    (compute_cap
       ~own_frozen
       ~limit_of_staking_over_baking_millionth
       ~ratio_of_clst_staking_over_direct_staking_billionth)

(* --- Rebalancing --- *)

(* [rebalance ctxt] recomputes CLST allocations for all registered delegates.

   Allocations are pure accounting: the per-delegate entries in
   [Clst.Allocated_stake] record how much of the pool is attributed to each
   delegate for baking rights, but no tez is transferred.

   NOTE: the allocation algorithm (greedy in pkh order) is not definitive and
   may be replaced by a fairer or more balanced strategy in the future. *)
let rebalance ctxt =
  let open Lwt_result_syntax in
  (* Step 1: collect registered delegates into a pkh-ordered map *)
  let* registered =
    Storage.Clst.Registered_delegates.fold
      ctxt
      ~order:`Undefined
      ~init:(Ok Signature.Public_key_hash.Map.empty)
      ~f:(fun contract params acc ->
        let*? acc in
        match contract with
        | Contract_repr.Implicit delegate ->
            return (Signature.Public_key_hash.Map.add delegate params acc)
        | Contract_repr.Originated _ -> return acc)
  in
  (* Step 2: clear allocations for unregistered delegates *)
  let* ctxt =
    Storage.Clst.Allocated_stake.fold
      ctxt
      ~order:`Undefined
      ~init:(Ok ctxt)
      ~f:(fun contract _amount acc ->
        let*? ctxt = acc in
        match contract with
        | Contract_repr.Implicit delegate
          when not (Signature.Public_key_hash.Map.mem delegate registered) ->
            let*! ctxt = Storage.Clst.Allocated_stake.remove ctxt contract in
            return ctxt
        | _ -> return ctxt)
  in
  (* Step 3: compute targets and greedily allocate from pool (pkh order) *)
  let* available = Clst_storage.get_deposits_balance ctxt in
  let* ctxt, _remaining =
    Signature.Public_key_hash.Map.fold_es
      (fun delegate params (ctxt, remaining) ->
        let* target = compute_target ctxt delegate params in
        let allocation = Tez_repr.min target remaining in
        let contract = Contract_repr.Implicit delegate in
        if Tez_repr.(allocation = zero) then
          let*! ctxt = Storage.Clst.Allocated_stake.remove ctxt contract in
          return (ctxt, remaining)
        else
          let*! ctxt =
            Storage.Clst.Allocated_stake.add ctxt contract allocation
          in
          let*? remaining = Tez_repr.(remaining -? allocation) in
          return (ctxt, remaining))
      registered
      (ctxt, available)
  in
  return (ctxt, [])

let allocated_tez_of_delegate ctxt delegate =
  let open Lwt_result_syntax in
  let contract = Contract_repr.Implicit delegate in
  let* amount_opt = Storage.Clst.Allocated_stake.find ctxt contract in
  return (Option.value ~default:Tez_repr.zero amount_opt)

let total_allocated_tez ctxt =
  let open Lwt_result_syntax in
  Storage.Clst.Allocated_stake.fold
    ctxt
    ~order:`Undefined
    ~init:(Ok Tez_repr.zero)
    ~f:(fun _contract amount acc ->
      let*? total = acc in
      Lwt.return Tez_repr.(total +? amount))
