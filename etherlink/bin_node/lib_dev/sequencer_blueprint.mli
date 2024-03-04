(*****************************************************************************)
(*                                                                           *)
(* SPDX-License-Identifier: MIT                                              *)
(* Copyright (c) 2023 Nomadic Labs <contact@nomadic-labs.com>                *)
(*                                                                           *)
(*****************************************************************************)

open Ethereum_types

(** Types representing the messages describing a blueprint.

    The sequencer has to produce two different versions of every blueprint.
    The first one is the version published to L1. In this one, only the hashes
    of delayed transactions are added, as the kernel already has the full
    transactions in the delayed inbox.
    The second one is the one the sequencer executes locally. In this case,
    instead of replicating the state of the delayed inbox, the full delayed
    transactions are added in the blueprint, respecting the same order as
    their corresponding hashes.
*)

type to_publish = {
  number : quantity;
  block_hash : block_hash;
      (** The block hash is for now an opt-in feature. The kernel will
          temporarily accept with and without block hash to facilitate
          the migration. *)
  parent_hash : block_hash;
  delayed_hashes : hash list;
  transactions : string list;
  timestamp : Time.Protocol.t;
}

type to_execute = {
  number : quantity;
  parent_hash : block_hash;
  delayed_transactions : Delayed_transaction.t list;
  transactions : string list;
  timestamp : Time.Protocol.t;
}

(** [create ~timestamp ~number ~parent_hash ~delayed_transactions
    ~transactions] creates a sequencer blueprint at [timestamp] with a
    given [number] containing [transactions]
*)
val create :
  timestamp:Time.Protocol.t ->
  number:quantity ->
  parent_hash:block_hash ->
  delayed_transactions:Delayed_transaction.t list ->
  transactions:string list ->
  to_execute

val encode_to_execute :
  cctxt:#Client_context.wallet ->
  sequencer_key:Client_keys.sk_uri ->
  smart_rollup_address:string ->
  to_execute ->
  Blueprint_types.payload tzresult Lwt.t

val encode_to_publish :
  cctxt:#Client_context.wallet ->
  sequencer_key:Client_keys.sk_uri ->
  smart_rollup_address:string ->
  to_publish ->
  Blueprint_types.payload tzresult Lwt.t

val to_publish_from_to_execute :
  block_hash:block_hash -> to_execute -> to_publish
