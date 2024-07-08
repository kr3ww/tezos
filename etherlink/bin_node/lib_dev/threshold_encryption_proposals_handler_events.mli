(*****************************************************************************)
(*                                                                           *)
(* SPDX-License-Identifier: MIT                                              *)
(* Copyright (c) 2024 Nomadic Labs <contact@nomadic-labs.com>                *)
(*                                                                           *)
(*****************************************************************************)

val started : unit -> unit Lwt.t

val shutdown : unit -> unit Lwt.t

val proposal_is_locked : unit -> unit Lwt.t

val proposal_processed : unit -> unit Lwt.t
