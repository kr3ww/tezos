(*****************************************************************************)
(*                                                                           *)
(* SPDX-License-Identifier: MIT                                              *)
(* Copyright (c) 2024 Nomadic Labs <contact@nomadic-labs.com>                *)
(*                                                                           *)
(*****************************************************************************)

(** [start ~proxy ~rollup_node_endpoint] starts the rollup node
    follower. In proxy mode does not try to catchup evm event. *)
val start : proxy:bool -> rollup_node_endpoint:Uri.t -> unit

(** [is_connected ()] returns [true] if the connection with the rollup node is
    still active. *)
val is_connected : unit -> bool
