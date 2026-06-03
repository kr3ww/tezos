(*****************************************************************************)
(*                                                                           *)
(* SPDX-License-Identifier: MIT                                              *)
(* SPDX-FileCopyrightText: 2026 Nomadic Labs <contact@nomadic-labs.com>      *)
(*                                                                           *)
(*****************************************************************************)

(** SQLite persistence layer (teztale-compatible schema). *)

type t = (Caqti_lwt.connection, Caqti_error.t) Caqti_lwt_unix.Pool.t

(** [init ~uri ~self_node_name] opens (or creates) the database at [uri],
    bootstraps the schema (CREATE TABLE / INDEX IF NOT EXISTS), and inserts a
    single row in the [nodes] table for our own observer instance.  All
    subsequent writes attribute themselves to this node. *)
val init :
  uri:string -> self_node_name:string -> (t, Caqti_error.t) Lwt_result.t

val insert_delegate :
  t ->
  Tezos_crypto.Signature.Public_key_hash.t ->
  (unit, Caqti_error.t) Lwt_result.t

val insert_endorsing_right :
  t ->
  level:int32 ->
  delegate_pkh:Tezos_crypto.Signature.Public_key_hash.t ->
  first_slot:int ->
  endorsing_power:int ->
  (unit, Caqti_error.t) Lwt_result.t

val insert_cycle :
  t ->
  cycle:int32 ->
  start_level:int32 ->
  size:int32 ->
  (unit, Caqti_error.t) Lwt_result.t

val insert_block :
  t ->
  level:int32 ->
  timestamp:Tezos_base.Time.Protocol.t ->
  hash:Block_hash.t ->
  round:int32 ->
  predecessor:Block_hash.t option ->
  baker_pkh:Tezos_crypto.Signature.Public_key_hash.t ->
  (unit, Caqti_error.t) Lwt_result.t

val insert_block_reception :
  t ->
  iso_timestamp:string ->
  block_hash:Block_hash.t ->
  source:string ->
  (unit, Caqti_error.t) Lwt_result.t

val insert_operation :
  t ->
  level:int32 ->
  hash:Operation_hash.t ->
  endorsement:bool ->
  round:int32 option ->
  endorser_pkh:Tezos_crypto.Signature.Public_key_hash.t ->
  is_aggregated:bool ->
  (unit, Caqti_error.t) Lwt_result.t

val insert_operation_reception :
  t ->
  iso_timestamp:string ->
  op_hash:Operation_hash.t ->
  source:string ->
  (unit, Caqti_error.t) Lwt_result.t

val insert_operation_inclusion :
  t ->
  block_hash:Block_hash.t ->
  op_hash:Operation_hash.t ->
  (unit, Caqti_error.t) Lwt_result.t

val insert_aggregated_operation :
  t ->
  op_hash:Operation_hash.t ->
  delegate_pkh:Tezos_crypto.Signature.Public_key_hash.t ->
  (unit, Caqti_error.t) Lwt_result.t

val insert_missing_block :
  t ->
  source:string ->
  level:int32 ->
  round:int32 ->
  baker_pkh:Tezos_crypto.Signature.Public_key_hash.t ->
  (unit, Caqti_error.t) Lwt_result.t

val delete_missing_block :
  t ->
  source:string ->
  level:int32 ->
  round:int32 ->
  (unit, Caqti_error.t) Lwt_result.t
