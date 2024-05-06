(*****************************************************************************)
(*                                                                           *)
(* SPDX-License-Identifier: MIT                                              *)
(* Copyright (c) 2024 Nomadic Labs <contact@nomadic-labs.com>                *)
(*                                                                           *)
(*****************************************************************************)

type t

val main : data_dir:string -> config:Configuration.t -> unit tzresult Lwt.t

module Make (Base : sig
  val ctxt : t

  val evm_node_endpoint : Uri.t

  val keep_alive : bool
end) : Services_backend_sig.S
