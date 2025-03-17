(*****************************************************************************)
(*                                                                           *)
(* SPDX-License-Identifier: MIT                                              *)
(* SPDX-FileCopyrightText: 2025 Nomadic Labs <contact@nomadic-labs.com>      *)
(*                                                                           *)
(*****************************************************************************)

val number_of_assigned_shards :
  number_of_shards:int -> total_weight:int64 -> weight:int64 -> int

(** Invariants:
    - each shard index is assigned to at least one attester
    - each shard index is assigned [number_of_assigned_shards] *)
type t

val encoding : t Data_encoding.t

(* [get assignment ~shard_index] returns the public key hashes assigned to
   [shard_index] in [assignment]. *)
val get : t -> shard_index:int -> Signature.Public_key_hash.Set.t

(* Runs in O(number_of_shards). (To be) used by RPCs only. *)
val as_pkh_map : t -> int list Signature.Public_key_hash.Map.t

val init :
  number_of_shards:int ->
  total_weight:int64 ->
  weights:(Signature.public_key_hash * int64) list ->
  t

val update :
  t ->
  total_weight:int64 ->
  weights:(Signature.public_key_hash * int64) list ->
  t

module Internal_for_tests : sig
  (* In contrast to [as_pkh_map] gets all assigned indexes, even if bigger than
     [number_of_shards]. *)
  val get_assigned_indexes_map : t -> int list Signature.Public_key_hash.Map.t
end
