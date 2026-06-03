(*****************************************************************************)
(*                                                                           *)
(* SPDX-License-Identifier: MIT                                              *)
(* SPDX-FileCopyrightText: 2026 Nomadic Labs <contact@nomadic-labs.com>      *)
(*                                                                           *)
(*****************************************************************************)

(** Teztale-compatible JSON read API. *)

(** [serve ~pool ~port] runs the HTTP server forever on the given TCP port,
    binding to all interfaces.  Routes are documented at the top of
    [server.ml]. *)
val serve : pool:Db.t -> port:int -> unit Lwt.t
