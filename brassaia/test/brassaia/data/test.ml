(*****************************************************************************)
(*                                                                           *)
(* SPDX-License-Identifier: MIT                                              *)
(* Copyright (c) 2024 Nomadic Labs <contact@nomadic-labs.com>                *)
(*                                                                           *)
(*****************************************************************************)

(** Testing
    -------
    Component:    Brassaia
    Invocation:   dune exec brassaia/test/brassaia/data/main.exe
    Subject:      This file is the entrypoint of all Brassaia data Tezt tests.
                  It dispatches to other files.
*)

let () = Test_fixed_size_string_set.register ()
