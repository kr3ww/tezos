(*****************************************************************************)
(*                                                                           *)
(* SPDX-License-Identifier: MIT                                              *)
(* Copyright (c) 2023 Nomadic Labs <contact@nomadic-labs.com>                *)
(*                                                                           *)
(*****************************************************************************)

type t = Blueprint_types.payload

(** [create ~secret_key ~timestamp ~smart_rollup_address ~number
    ~parent_hash ~delayed_transactions ~transactions]
    creates a sequencer blueprint at [timestamp] with a given [number]
    containing [transactions], signed with [secret_key].  Returns
    valid list of external messages inputs to put in the inbox.
*)
val create :
  cctxt:#Client_context.wallet ->
  sequencer_key:Client_keys.sk_uri ->
  timestamp:Time.Protocol.t ->
  smart_rollup_address:string ->
  number:Ethereum_types.quantity ->
  parent_hash:Ethereum_types.block_hash ->
  delayed_transactions:Ethereum_types.hash list ->
  transactions:string list ->
  t tzresult Lwt.t

(** [maximum_usable_size_in_blueprint chunks_count] returns the available space
    for transactions in a blueprint composed of [chunks_count] chunks. *)
val maximum_usable_space_in_blueprint : int -> int

(** [maximum_chunks_per_l1_level] is the maximum number of chunks a L1 block can
    hold at once.
    The value of [maximum_chunks_per_l1_level] mirrors the constant
    [MAXIMUM_NUMBER_OF_CHUNKS] defined in blueprint_storage.rs on the kernel side.
    We cant remove it until all kernels have been upgraded to a version that actually
    stores [MAXIMUM_NUMBER_OF_CHUNKS] under the [EVM_MAXIMUM_NUMBER_OF_CHUNKS] path.
    Once this is the case, we could safely remove [maximum_chunks_per_l1_level] (issue #7370).
*)
val maximum_chunks_per_l1_level : int
