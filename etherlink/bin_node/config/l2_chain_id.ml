(*****************************************************************************)
(*                                                                           *)
(* SPDX-License-Identifier: MIT                                              *)
(* Copyright (c) 2024 Nomadic Labs <contact@nomadic-labs.com>                *)
(*                                                                           *)
(*****************************************************************************)

type t = int

let encoding = Data_encoding.uint8

let pp = Format.pp_print_int

let equal = Compare.Int.equal

let hash = Hashtbl.hash

let from_int x = x
