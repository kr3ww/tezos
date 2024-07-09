(*****************************************************************************)
(*                                                                           *)
(* SPDX-License-Identifier: MIT                                              *)
(* Copyright (c) 2024 Functori <contact@functori.com>                        *)
(*                                                                           *)
(* This interface defines how tezt tests will interact with cast client.     *)
(* Cast is an ethereum client to interact with the node provided by Foundry  *)
(* https://book.getfoundry.sh/cast                                           *)
(*                                                                           *)
(*****************************************************************************)

(** [version ()] returns the version of cast. *)
val version : unit -> string Lwt.t

(** [balance ~account ~endpoint] asks the balance of [account] to the
    JSON-RPC API server listening at [endpoint]. *)
val balance : account:string -> endpoint:string -> Wei.t Lwt.t

(** [get_receipt ~endpoint ~tx] returns the [transaction_receipt] objects of a
    mined transaction if it exists. *)
val get_receipt :
  endpoint:string -> tx:string -> Transaction.transaction_receipt option Lwt.t

(** [block_number ~endpoint] asks the current block number to the
    JSON-RPC API server listening at [endpoint]. *)
val block_number : endpoint:string -> int Lwt.t

(** [get_block ~block_id ~endpoint] asks the block [block_id] (it can be a
    hash or a number) to the JSON-RPC API server listening at [endpoint]. *)
val get_block : block_id:string -> endpoint:string -> Block.t Lwt.t

(** [transaction_get ~endpoint ~tx_hash] returns the transaction object
    of [tx_hash] if it exists. *)
val transaction_get :
  endpoint:string ->
  tx_hash:string ->
  Transaction.transaction_object option Lwt.t

(** [encode_method ~signature ~arguments] returns the data corresponding to
    a call with the [arguments] considering the method [signature]. *)
val encode_method : signature:string -> ?arguments:string list -> unit -> string Lwt.t
