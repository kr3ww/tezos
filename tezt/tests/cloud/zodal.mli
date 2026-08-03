(*****************************************************************************)
(*                                                                           *)
(* SPDX-License-Identifier: MIT                                              *)
(* SPDX-FileCopyrightText: 2026 Nomadic Labs <contact@nomadic-labs.com>       *)
(*                                                                           *)
(*****************************************************************************)

(** Post-quantum (ZODA) DAL tezt-cloud scenario — a sandbox-only MVP sibling of
    {!Dal}, driving the ZODA DAL node ([octez-dal-node]). See
    [dal-pq-notes/cloud-dal-zodal-port.md].

    Run with: [dune exec tezt/tests/cloud/main.exe -- ZODAL --help]. *)

val register : (module Scenarios_cli.Dal) -> unit
