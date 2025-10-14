(*****************************************************************************)
(*                                                                           *)
(* SPDX-License-Identifier: MIT                                              *)
(* Copyright (c) 2025 Nomadic Labs. <contact@nomadic-labs.com>               *)
(*                                                                           *)
(*****************************************************************************)

module Int_set : Set.S with type elt = int

module Int_map : Map.S with type key = int

module String_set : Set.S with type elt = string

module String_map : Map.S with type key = string

val ( // ) : string -> string -> string

val sf : ('a, unit, string) format -> 'a

val echo : ('a, unit, string, unit) format4 -> 'a

val echo_e : ('a, unit, string, unit) format4 -> 'a

val error : ('a, unit, string, unit) format4 -> 'a

val warning : ('a, unit, string, unit) format4 -> 'a

val default : 'a -> 'a option -> 'a

val range : int -> int -> int list

(* val find_project_root_and_relativize : string -> (string * string) option *)

(* val find_project_root : unit -> string option *)
