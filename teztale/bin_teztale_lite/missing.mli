(*****************************************************************************)
(*                                                                           *)
(* SPDX-License-Identifier: MIT                                              *)
(* SPDX-FileCopyrightText: 2026 Nomadic Labs <contact@nomadic-labs.com>      *)
(*                                                                           *)
(*****************************************************************************)

(** Periodic scanner that populates the [missing_blocks] table. *)

val run_loop :
  pool:Db.t ->
  headers:Header_store.t ->
  rights:Rights.t ->
  self_node_name:string ->
  unit Lwt.t
