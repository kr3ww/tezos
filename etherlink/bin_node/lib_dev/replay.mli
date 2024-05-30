(*****************************************************************************)
(*                                                                           *)
(* SPDX-License-Identifier: MIT                                              *)
(* Copyright (c) 2024 Nomadic Labs <contact@nomadic-labs.com>                *)
(*                                                                           *)
(*****************************************************************************)

(** [blueprint ~data_dir ~preimages ~preimages_endpoint ~smart_rollup_address level]
    replays the [level]th blueprint on top of the expected context. *)
val blueprint :
  ?profile:bool ->
  ?kernel_path:string ->
  data_dir:string ->
  preimages:string ->
  preimages_endpoint:Uri.t option ->
  ?smart_rollup_address:string ->
  Ethereum_types.quantity ->
  unit tzresult Lwt.t

(** [main ~data_dir ~preimages ~preimages_endpoint
    ~smart_rollup_address ~l1_level ~l2_level ~rollup_node_data_dir]
    replays the [level]th blueprint on top of the expected context. *)
val inbox_level :
  ?profile:bool ->
  ?kernel_path:string ->
  data_dir:string ->
  preimages:string ->
  preimages_endpoint:Uri.t option ->
  ?smart_rollup_address:string ->
  l1_level:int ->
  l2_level:Ethereum_types.quantity ->
  rollup_node_data_dir:string ->
  unit ->
  unit tzresult Lwt.t

(** [rpc block_number] replays the block and returns the block. *)
val rpc : Ethereum_types.quantity -> Ethereum_types.block tzresult Lwt.t
