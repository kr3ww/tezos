(*****************************************************************************)
(*                                                                           *)
(* SPDX-License-Identifier: MIT                                              *)
(* Copyright (c) 2024 Nomadic Labs <contact@nomadic-labs.com>                *)
(*                                                                           *)
(*****************************************************************************)

type t = Z.t

let encoding = Data_encoding.z

let pp = Z.pp_print

let equal = Z.equal

let hash = Hashtbl.hash

let from_int x = Z.of_int x

let to_z x = x

let from_z x = x

let to_string = Z.to_string
