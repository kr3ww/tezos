(*****************************************************************************)
(*                                                                           *)
(* SPDX-License-Identifier: MIT                                              *)
(* SPDX-FileCopyrightText: 2025 Nomadic Labs <contact@nomadic-labs.com>      *)
(*                                                                           *)
(*****************************************************************************)

let get ctxt cycle ~shard_index =
  let open Lwt_result_syntax in
  let+ assignment = Storage.Dal.Shard_assignment.get ctxt cycle in
  Dal_shard_assignment_repr.get assignment ~shard_index

let as_pkh_map ctxt cycle =
  let open Lwt_result_syntax in
  let+ assignment = Storage.Dal.Shard_assignment.get ctxt cycle in
  Dal_shard_assignment_repr.as_pkh_map assignment

let new_for_cycle ctxt ~new_cycle ~total_weight ~weights =
  let open Lwt_result_syntax in
  let consensus_rights_delay = Constants_storage.consensus_rights_delay ctxt in
  let for_cycle = Cycle_repr.add new_cycle consensus_rights_delay in
  let prev_cycle =
    match Cycle_repr.pred for_cycle with
    | None -> (* unreachable *) assert false
    | Some cycle -> cycle
  in
  let* prev_shard_assignment =
    Storage.Dal.Shard_assignment.get ctxt prev_cycle
  in
  let assignment =
    Dal_shard_assignment_repr.update
      prev_shard_assignment
      ~total_weight
      ~weights
  in
  let*! ctxt = Storage.Dal.Shard_assignment.add ctxt for_cycle assignment in
  return ctxt

let clear_outdated_cycle ctxt ~new_cycle =
  let open Lwt_result_syntax in
  match Cycle_storage.cycle_to_clear_of_sampling_data ~new_cycle with
  | None -> return ctxt
  | Some cycle_to_clear ->
      let*! ctxt = Storage.Dal.Shard_assignment.remove ctxt cycle_to_clear in
      return ctxt
