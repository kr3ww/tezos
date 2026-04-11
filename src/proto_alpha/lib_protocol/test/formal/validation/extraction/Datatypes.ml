(******************************************************************************)
(*                                                                            *)
(* SPDX-License-Identifier: MIT                                               *)
(* SPDX-FileCopyrightText: 2026 Nomadic Labs <contact@nomadic-labs.com>       *)
(*                                                                            *)
(******************************************************************************)

(** Empty shim for Rocq's Datatypes module.

    Rocq's [Datatypes.v] defines [bool], [nat], [prod], [sum], [option], etc.
    All of these are mapped to native OCaml types via [ExtrOcamlBasic], so
    this module has no content.  It exists only so that the [open Datatypes]
    directive emitted by Rocq's [Extraction Library] compiles cleanly. *)
