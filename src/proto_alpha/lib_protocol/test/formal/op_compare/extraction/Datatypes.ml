(******************************************************************************)
(*                                                                            *)
(* SPDX-License-Identifier: MIT                                               *)
(* SPDX-FileCopyrightText: 2026 Nomadic Labs <contact@nomadic-labs.com>       *)
(*                                                                            *)
(******************************************************************************)

(** Shim: [comparison] type expected by Rocq-extracted code via [open Datatypes].

    Rocq's extraction emits [open Datatypes] when the [comparison] type is
    used.  Outside the Rocq opam switch the real [Datatypes] module does not
    exist; this file acts as a drop-in replacement. *)

type comparison = Eq | Lt | Gt
