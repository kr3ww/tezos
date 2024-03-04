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

type t = {to_publish : to_publish; to_execute : to_execute}

type encoded = {
  to_publish : Blueprint_types.payload;
  to_execute : Blueprint_types.payload;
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
  t

(** [encode ~cctxt ~sequencer_key ~smart_rollup_address blueprint]
    signs [blueprint] with [secret_key].  Returns valid list of
    external messages inputs to put in the inbox. *)
val encode :
  cctxt:#Client_context.wallet ->
  sequencer_key:Client_keys.sk_uri ->
  smart_rollup_address:string ->
  t ->
  encoded tzresult Lwt.t
