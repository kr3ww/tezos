(*****************************************************************************)
(*                                                                           *)
(* SPDX-License-Identifier: MIT                                              *)
(* Copyright (c) 2024 TriliTech <contact@trili.tech>                         *)
(*                                                                           *)
(*****************************************************************************)

type state

(** [init ~timeout ~sidecar_endpoint ~time_between_blocks] initializes the
    threshold encryption preblocks monitor. *)
val init :
  timeout:float ->
  sidecar_endpoint:Uri.t ->
  time_between_blocks:Configuration.time_between_blocks ->
  state tzresult Lwt.t

val start : state -> unit tzresult Lwt.t

val shutdown : state -> unit
