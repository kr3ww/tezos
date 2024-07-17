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
val encode_method :
  signature:string -> ?arguments:string list -> unit -> string Lwt.t

(** [call ~endpoint ~address ~signature ~arguments ()]
    makes a call to a contract found at [address] on the method with this [signature].
    [arguments] are the arguments of the call, as a string list.

    This is a NOT transaction to be included in a block, but a simulation. It
    can be a state modifying transaction, in which case the modification are not
    included in a block. It can still be useful to test the result of a
    transaction before executing it "for real", however the result might be
    different as the state could change between testing and execution.

    example:
    [call
      ~endpoint
      ~address:"0xaaaa....aaaa"
      ~signature:"mint(uint256)"
      ~arguments:["42"]
      ()]*)
val call :
  ?expect_failure:bool ->
  endpoint:string ->
  address:string ->
  ?signature:string ->
  ?arguments:string list ->
  unit ->
  string Lwt.t

(** [send ?expect_failure ~source_private_key ~endpoint ?chain_id ?value ?gas ?gas_price
    ~address ?signature ?arguments ()]
    makes a call to a contract found at [address] on the method with this [signature],
    signed with a user's [source_private_key]. [arguments] are the arguments of the call,
    as a string list. If [gas] is specified, it will not try to estimate it.

    This is a transaction to be included in a block.

    example:
    [send
      ~source_private_key
      ~endpoint
      ~address:"0xaaaa....aaaa"
      ~signature:"set(uint256)"
      ~arguments:["42"]
      ()]*)
val send :
  ?expect_failure:bool ->
  source_private_key:string ->
  endpoint:string ->
  ?chain_id:int ->
  ?nonce:int ->
  ?value:Wei.t ->
  ?gas:int ->
  ?gas_price:int ->
  address:string ->
  ?signature:string ->
  ?arguments:string list ->
  unit ->
  string Lwt.t

val craft_tx :
  source_private_key:string ->
  chain_id:int ->
  nonce:int ->
  value:Wei.t ->
  gas:int ->
  gas_price:int ->
  address:string ->
  ?signature:string ->
  ?arguments:string list ->
  unit ->
  string Lwt.t

val craft_deploy : source_private_key:string -> string -> string Lwt.t

(** [deploy ~source_private_key ~endpoint ~bin] crafts and sign a
    transaction deploying [bin] and sends the raw transaction
    to the JSON-API server listening at [endpoint].
    [bin] is a path to the binary file.

    Returns a pair [(address, tx_hash)]. *)
val deploy :
  source_private_key:string ->
  endpoint:string ->
  bin:string ->
  (string * string) Lwt.t
