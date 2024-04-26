(*****************************************************************************)
(*                                                                           *)
(* SPDX-License-Identifier: MIT                                              *)
(* Copyright (c) 2024 Nomadic Labs <contact@nomadic-labs.com>                *)
(*                                                                           *)
(*****************************************************************************)

(** Testing
    -------
    Component:    Brassaia
    Invocation:   dune exec brassaia/test/brassaia/generic-key/main.exe
    Subject:      This file is the entrypoint of all Brassaia generic-key
                  Tezt tests. It dispatches to other files.
*)

let () =
  Test_store_offset.register ();
  Test_inlined_contents.register ()
