(*****************************************************************************)
(*                                                                           *)
(* SPDX-License-Identifier: MIT                                              *)
(* SPDX-FileCopyrightText: 2026 Nomadic Labs <contact@nomadic-labs.com>      *)
(* SPDX-FileCopyrightText: 2026 Functori <contact@functori.com>              *)
(*                                                                           *)
(*****************************************************************************)

(** [maybe_apply store ~data_dir ~reopen config] runs the optional
    compression migration if [config] is [Some]. It enables transparent
    compression on the specified columns, compresses all existing data,
    and vacuums the database to reclaim space. After vacuum, the store
    is closed and reopened via [reopen] since the database file was
    replaced.

    Returns the (potentially new) store.

    If [config] is [None], it checks that no columns have compression
    enabled in the database. If some do, it emits a fatal error. *)
val maybe_apply :
  Sqlite.t ->
  data_dir:string ->
  read_only:bool ->
  reopen:(unit -> Sqlite.t tzresult Lwt.t) ->
  Configuration.sqlite_compression_config option ->
  Sqlite.t tzresult Lwt.t
