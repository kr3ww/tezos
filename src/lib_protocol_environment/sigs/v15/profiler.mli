(*****************************************************************************)
(*                                                                           *)
(* SPDX-License-Identifier: MIT                                              *)
(* SPDX-FileCopyrightText: 2024 Nomadic Labs <contact@nomadic-labs.com>      *)
(*                                                                           *)
(*****************************************************************************)

type metadata = (string * string) list

type id = string * metadata

type ids = string list * metadata

type verbosity = Notice | Info | Debug

val record : verbosity -> id -> unit

val record_f : verbosity -> id -> (unit -> 'a) -> 'a

val record_s : verbosity -> id -> (unit -> 'a Lwt.t) -> 'a Lwt.t

val aggregate : verbosity -> id -> unit

val aggregate_f : verbosity -> id -> (unit -> 'a) -> 'a

val aggregate_s : verbosity -> id -> (unit -> 'a Lwt.t) -> 'a Lwt.t

val span_f : verbosity -> ids -> (unit -> 'a) -> 'a

val span_s : verbosity -> ids -> (unit -> 'a Lwt.t) -> 'a Lwt.t

val stop : unit -> unit

val stamp : verbosity -> id -> unit

val mark : verbosity -> ids -> unit
