(*****************************************************************************)
(*                                                                           *)
(* SPDX-License-Identifier: MIT                                              *)
(* Copyright (c) 2024 Nomadic Labs <contact@nomadic-labs.com>                *)
(*                                                                           *)
(*****************************************************************************)

val register_test :
  ?tags:string list ->
  __FILE__:string ->
  title:string ->
  (unit -> unit Lwt.t) ->
  unit

val register_tests :
  ?tags:string list ->
  ?section:string ->
  __FILE__:string ->
  (string * (unit -> unit Lwt.t)) list ->
  unit
