(*****************************************************************************)
(*                                                                           *)
(* SPDX-License-Identifier: MIT                                              *)
(* Copyright (c) 2023 Nomadic Labs. <contact@nomadic-labs.com>               *)
(*                                                                           *)
(*****************************************************************************)

(* Define [stages:]

   The "manual" stage exists to fix a UI problem that occurs when mixing
   manual and non-manual jobs. *)
let start = Stage.register "start"

let sanity = Stage.register "sanity"

let build = Stage.register "build"

let test = Stage.register "test"

let packaging = Stage.register "packaging"

let publish = Stage.register "publish"

let publishing_tests = Stage.register "publishing_tests"

let manual = Stage.register "manual"
