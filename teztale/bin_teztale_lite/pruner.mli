(*****************************************************************************)
(*                                                                           *)
(* SPDX-License-Identifier: MIT                                              *)
(* SPDX-FileCopyrightText: 2026 Nomadic Labs <contact@nomadic-labs.com>      *)
(*                                                                           *)
(*****************************************************************************)

(** Periodic retention pruner. *)

type t

val create :
  pool:Db.t ->
  headers:Header_store.t ->
  retention_days:int ->
  block_time_seconds:int ->
  interval_seconds:float ->
  t

(** [run_loop t] runs forever, periodically deleting rows below the
    retention horizon.  A no-op until [Header_store.current] returns
    [Some _]. *)
val run_loop : t -> unit Lwt.t
