(*****************************************************************************)
(*                                                                           *)
(* SPDX-License-Identifier: MIT                                              *)
(* SPDX-FileCopyrightText: 2026 Nomadic Labs <contact@nomadic-labs.com>      *)
(*                                                                           *)
(*****************************************************************************)

(** Extraction of the comparison model to OCaml.

    Key choices:
    - [Z] → [int] via explicit [Extract Inductive Z] (not [ExtrOcamlZInt],
      which generates [open BinInt] / [open Datatypes] that don't exist
      outside the Rocq opam switch).
    - [comparison] stays as a generated OCaml type [comparison = Eq | Lt | Gt].
    - [ExtrOcamlBasic] handles [bool], [list], [option], [prod] without
      re-overriding. *)

From Stdlib Require Import ZArith List Extraction ExtrOcamlBasic.
Require Import OpCmpTypes OpCmpFunction.

(* ── Z → int ─────────────────────────────────────────────────────────────── *)

Extract Inductive Z => "int"
  [ "0" "(fun p -> p)" "(fun p -> -p)" ].
Extract Inductive positive => "int"
  [ "(fun p -> 2*p+1)" "(fun p -> 2*p)" "1" ].

Extract Constant Z.add    => "( + )".
Extract Constant Z.sub    => "( - )".
Extract Constant Z.mul    => "( * )".
Extract Constant Z.opp    => "(fun x -> -x)".
Extract Constant Z.abs    => "abs".
Extract Constant Z.compare => "Stdlib.compare".
Extract Constant Z.eqb    => "( = )".
Extract Constant Z.ltb    => "( < )".
Extract Constant Z.leb    => "( <= )".
Extract Constant Z.gtb    => "( > )".
Extract Constant Z.geb    => "( >= )".
Extract Constant Z.of_nat => "(fun n -> n)".
Extract Constant Z.succ   => "(fun n -> n + 1)".
Extract Constant Z.pred   => "(fun n -> n - 1)".
Extract Constant Z.max    => "max".
Extract Constant Z.min    => "min".

(* nat → int (used by Z.of_nat) *)
Extract Inductive nat => "int" [ "0" "(fun n -> n + 1)" ].
Extract Constant Nat.succ => "(fun n -> n + 1)".

(* ── Output ───────────────────────────────────────────────────────────────── *)

Set Extraction Output Directory "extraction".
Extraction Library OpCmpFunction.
