(*****************************************************************************)
(*                                                                           *)
(* SPDX-License-Identifier: MIT                                              *)
(* Copyright (c) 2023 Marigold, <contact@marigold.dev>                       *)
(*                                                                           *)
(*****************************************************************************)

(** Unplugged RPC client profiler. *)
val rpc_client_profiler : Profiler.profiler

(** Plug the RPC client profiler given its name and Profiler instance option. *)
val init : (name:string -> Profiler.instance option) -> unit
