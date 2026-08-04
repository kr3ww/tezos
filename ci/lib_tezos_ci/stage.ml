(*****************************************************************************)
(*                                                                           *)
(* SPDX-License-Identifier: MIT                                              *)
(* Copyright (c) 2023 Nomadic Labs. <contact@nomadic-labs.com>               *)
(*                                                                           *)
(*****************************************************************************)

open Util

type t = Stage of {name : string; index : int}

let stages : t list ref = ref []

let register name =
  let stage = Stage {name; index = List.length !stages} in
  if List.exists (fun (Stage {name = name'; index = _}) -> name' = name) !stages
  then failwith "[Stage.register] attempted to register stage %S twice" name
  else (
    stages := stage :: !stages ;
    stage)

let name (Stage {name; index = _}) = name

let index (Stage {name = _; index}) = index
