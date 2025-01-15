(*****************************************************************************)
(*                                                                           *)
(* SPDX-License-Identifier: MIT                                              *)
(* Copyright (c) 2023 Nomadic Labs <contact@nomadic-labs.com>                *)
(*                                                                           *)
(*****************************************************************************)

(* A signed blueprint chunk *)
type t

val chunk_encoding : t Data_encoding.t

(** [chunk_to_rlp chunk] encodes a chunk into its RLP format. *)
val chunk_to_rlp : t -> Rlp.item

type chain_blueprint = {
  parent_hash : Ethereum_types.block_hash;
  delayed_transactions : Evm_events.Delayed_transaction.t list;
  transactions : string list;
}

val empty_chain_blueprint : Ethereum_types.block_hash -> chain_blueprint

val empty_blueprint : Ethereum_types.block_hash list -> chain_blueprint list

(** [prepare ~secret_key ~timestamp ~number ~parent_hash ~delayed_transactions
    ~transactions] creates a sequencer blueprint at [timestamp] with a given
    [number] containing [transactions], signed with [secret_key]. Returns the
    list of prepared chunks.
*)
val prepare :
  cctxt:#Client_context.wallet ->
  sequencer_key:Client_keys.sk_uri ->
  timestamp:Time.Protocol.t ->
  number:Ethereum_types.quantity ->
  chain_blueprints:chain_blueprint list ->
  t list tzresult Lwt.t

(** [create_inbox_payload ~smart_rollup_address ~chunks] encodes the chunks into
    message(s) that can be read from the inbox by the kernel. *)
val create_inbox_payload :
  smart_rollup_address:string -> chunks:t list -> Blueprint_types.payload

(** [create_dal_payloads chunks] encodes the chunks into messages that
    can be read from DAL slots by the kernel. The chunks are prefixed
    by a tag. *)
val create_dal_payloads : t list -> string list

(** [maximum_usable_size_in_blueprint chunks_count] returns the available space
    for transactions in a blueprint composed of [chunks_count] chunks. *)
val maximum_usable_space_in_blueprint : int -> int

(* [maximum_chunks_per_l1_level] is the maximum number of chunks the inbox of a L1 block can
   hold at once. *)
val maximum_chunks_per_l1_level : int

type kernel_blueprint = {
  chain_blueprints : chain_blueprint list;
  timestamp : Time.Protocol.t;
}

(** [kernel_blueprint_parent_hash_of_payload sequencer bytes]
    partially decodes fields of a {!kernel_blueprint} and return the
    {!kernel_blueprint.parent_hash}. Verify the signature of each
    chunk against public key [sequencer]. *)
val kernel_blueprint_parent_hashes_of_payload :
  Signature.public_key ->
  Blueprint_types.payload ->
  Ethereum_types.block_hash list option
