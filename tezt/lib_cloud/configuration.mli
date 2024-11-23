(*****************************************************************************)
(*                                                                           *)
(* SPDX-License-Identifier: MIT                                              *)
(* SPDX-FileCopyrightText: 2024 Nomadic Labs <contact@nomadic-labs.com>      *)
(*                                                                           *)
(*****************************************************************************)

type t = private {tezt_cloud : string}

val filename : string

val make : tezt_cloud:string -> unit -> t

val load : unit -> t

val save : t -> unit Lwt.t
