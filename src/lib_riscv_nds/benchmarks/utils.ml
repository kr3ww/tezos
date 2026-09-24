(*****************************************************************************)
(*                                                                           *)
(* SPDX-License-Identifier: MIT                                              *)
(* SPDX-FileCopyrightText: 2026 Functori <contact@functori.com>              *)
(* SPDX-FileCopyrightText: 2026 Nomadic Labs <contact@nomadic-labs.com>      *)
(* SPDX-FileCopyrightText: 2026 Trilitech <contact@trili.tech>               *)
(*                                                                           *)
(*****************************************************************************)

(** Small filesystem helpers for the benchmark harness. *)

(** [mkdir_p dir] creates [dir] and all its missing parents, like
    [mkdir -p]. Existing directories are left untouched. *)
let rec mkdir_p dir =
  if dir = "" || dir = "/" || Sys.file_exists dir then ()
  else (
    mkdir_p (Filename.dirname dir) ;
    try Unix.mkdir dir 0o755 with Unix.Unix_error (Unix.EEXIST, _, _) -> ())

(** [rm_rf dir] recursively removes [dir] if it exists. *)
let rm_rf dir =
  if Sys.file_exists dir then
    ignore (Sys.command (Printf.sprintf "rm -rf %s" (Filename.quote dir)))
