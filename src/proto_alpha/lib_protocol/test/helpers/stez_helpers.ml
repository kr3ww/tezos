(*****************************************************************************)
(*                                                                           *)
(* SPDX-License-Identifier: MIT                                              *)
(* Copyright (c) 2026 Nomadic Labs, <contact@nomadic-labs.com>               *)
(*                                                                           *)
(*****************************************************************************)

open Tez_staking_helpers

module STez = struct
  include Tez_helpers
  include Tez_helpers.Compare
end

type stez_contract_info = {
  total_tez : Tez.t;
  total_stez_issued : STez.t;
  rights_distrib : Tez.t String.Map.t;
  unstaked_frozen : Unstaked_frozen.t;
  unstaked_finalizable : Unstaked_finalizable.t;
  (* TODO: the edge is not fully implemented yet, it is constant right now for everyone *)
  stez_edge_global : Q.t;
}

type stez_parameters = {
  edge_of_clst_staking_over_baking : Q.t;
  ratio_of_clst_staking_over_direct_staking : Q.t;
}

let default_stez_parameters =
  let Protocol.Clst_delegates_parameters_repr.
        {
          edge_of_clst_staking_over_baking_millionth;
          ratio_of_clst_staking_over_direct_staking_billionth;
        } =
    Protocol.Clst_delegates_parameters_repr.default
  in
  {
    edge_of_clst_staking_over_baking =
      Q.(Int32.to_int edge_of_clst_staking_over_baking_millionth // 1_000_000);
    ratio_of_clst_staking_over_direct_staking =
      Q.(
        Int32.to_int ratio_of_clst_staking_over_direct_staking_billionth
        // 1_000_000_000);
  }

let empty_stez_contract_info =
  {
    total_tez = Tez.zero;
    total_stez_issued = STez.zero;
    rights_distrib = String.Map.empty;
    unstaked_frozen = Unstaked_frozen.zero;
    unstaked_finalizable = Unstaked_finalizable.zero;
    stez_edge_global = Q.(1 // 10);
  }

(** Returns the exchange rate: how much tez one stez is worth *)
let exchange_rate (info : stez_contract_info) : Q.t =
  if STez.(equal info.total_stez_issued zero) then Q.one
  else Tez.ratio info.total_tez info.total_stez_issued

(* Invariant for deposit/withdraw:
   the exchange rate must theoretically not change after a deposit or a mint.
   total_tez_deposited / total_stez_issued =
     (total_tez_deposited + A) / (total_stez_issued + B) *)

(* Given A (in tez), we have
   B = (total_tez_deposited + A) * total_stez_issued / total_tez_deposited.
   Rounded down: priority to the previous holders *)
let exchange_tez_to_stez (info : stez_contract_info) (qty : Tez.t) : STez.t =
  if Tez.(equal info.total_tez zero) then qty
  else
    let ratio = Tez.(ratio (info.total_tez +! qty) info.total_tez) in
    STez.mul_q info.total_stez_issued ratio |> STez.of_q ~round:`Down

(* Given B (in stez), we have
   A = (total_stez_issued + B) * total_tez_deposited / total_stez_issued.
   Rounded down: priority to the holders *)
let exchange_stez_to_tez (info : stez_contract_info) (qty : STez.t) : Tez.t =
  if Tez.(equal info.total_stez_issued zero) then qty
  else
    let ratio =
      STez.(ratio (info.total_stez_issued +! qty) info.total_stez_issued)
    in
    Tez.mul_q info.total_tez ratio |> Tez.of_q ~round:`Down

(** When rewards go to stez, they increase total_tez but NOT total_stez_issued.
    This changes the exchange rate. *)
let add_stez_rewards amount (info : stez_contract_info) : stez_contract_info =
  {info with total_tez = Tez.(info.total_tez +! amount)}

let remove_stez_slashed amount (info : stez_contract_info) : stez_contract_info
    =
  {info with total_tez = Tez.(info.total_tez -! amount)}

(** Same as [apply_unslashable_for_all] but for the stez contract's
    unstaked frozen deposits. *)
let apply_stez_unslashable cycle (info : stez_contract_info) :
    stez_contract_info =
  let amount_unslashable, unstaked_frozen =
    Unstaked_frozen.pop_cycle cycle info.unstaked_frozen
  in
  let unstaked_finalizable =
    Unstaked_finalizable.add_from_poped_ufd
      amount_unslashable
      info.unstaked_finalizable
  in
  {info with unstaked_frozen; unstaked_finalizable}

let get_stez_rights delegate_name (info : stez_contract_info) : Tez.t =
  String.Map.find_opt delegate_name info.rights_distrib
  |> Option.value ~default:Tez.zero

(* TODO once the edge is dynamic, this would need to be modified (depends on the cycle, etc) *)
let get_stez_edge stez_contract : Q.t = stez_contract.stez_edge_global
