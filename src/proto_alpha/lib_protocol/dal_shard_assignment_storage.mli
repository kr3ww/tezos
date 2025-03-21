(*****************************************************************************)
(*                                                                           *)
(* SPDX-License-Identifier: MIT                                              *)
(* SPDX-FileCopyrightText: 2025 Nomadic Labs <contact@nomadic-labs.com>      *)
(*                                                                           *)
(*****************************************************************************)

val get :
  Raw_context.t ->
  Cycle_repr.t ->
  shard_index:int ->
  Signature.Public_key_hash.Set.t tzresult Lwt.t

val as_pkh_map :
  Raw_context.t ->
  Cycle_repr.t ->
  int list Signature.Public_key_hash.Map.t tzresult Lwt.t

val new_for_cycle :
  Raw_context.t ->
  new_cycle:Cycle_repr.t ->
  total_weight:int64 ->
  weights:(Signature.public_key_hash * int64) list ->
  Raw_context.t tzresult Lwt.t

val clear_outdated_cycle :
  Raw_context.t -> new_cycle:Cycle_repr.t -> Raw_context.t tzresult Lwt.t
