(*****************************************************************************)
(*                                                                           *)
(* SPDX-License-Identifier: MIT                                              *)
(* Copyright (c) 2025 Functori <contact@functori.com>                        *)
(* Copyright (c) 2025 Nomadic Labs <contact@nomadic-labs.com>                *)
(*                                                                           *)
(*****************************************************************************)

(** The Etherlink level of the state in [ctxt]. [None] for other rollups. *)
val current_level :
  (module Protocol_plugin_sig.S) -> 'a Context.t -> int option Lwt.t
