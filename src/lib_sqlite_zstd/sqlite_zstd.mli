(*****************************************************************************)
(*                                                                           *)
(* SPDX-License-Identifier: MIT                                              *)
(* SPDX-FileCopyrightText: 2026 Functori <contact@functori.com>              *)
(*                                                                           *)
(*****************************************************************************)

(** Register sqlite-zstd extension functions (including
    [zstd_enable_transparent]) on the given SQLite connection. *)
val register : Sqlite3.db -> unit
