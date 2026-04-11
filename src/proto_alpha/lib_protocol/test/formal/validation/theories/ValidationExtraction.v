(*****************************************************************************)
(*                                                                           *)
(* SPDX-License-Identifier: MIT                                              *)
(* SPDX-FileCopyrightText: 2026 Nomadic Labs <contact@nomadic-labs.com>     *)
(*                                                                           *)
(*****************************************************************************)

(** ValidationExtraction — Extract ValidationTypes to OCaml.

    Extraction mappings:
    - [Z] → [int]  (explicit directives; avoids ExtrOcamlZInt / BinInt issues)
    - [sum] → [vres_result]  (custom shim; avoids result constructor mismatch)
    - [world] → OCaml record (automatic from Rocq record)
    - [op_kind] → OCaml variant (automatic)
    - [validate_error] → OCaml variant (automatic, now 11 constructors)
    - [lookup_z], [update_z] → plain OCaml functions (no special directives)
    - [bool], [list], [option], [prod] → via ExtrOcamlBasic (no override)

    The extracted [ValidationTypes.ml] is consumed by the OCaml PBT suite
    in [test/test_validation_model.ml].  Do not edit it by hand — regenerate
    with [make] in the [validation/] directory.
*)

From ValidationSpec Require Import ValidationTypes.
From Stdlib Require Import ZArith ExtrOcamlBasic.

(* Z → int *)
Extract Inductive Z => "int"
  [ "0" "(fun p -> p)" "(fun p -> - p)" ].
Extract Inductive positive => "int"
  [ "(fun p -> 2*p+1)" "(fun p -> 2*p)" "1" ].
Extract Inductive N => "int"
  [ "0" "(fun p -> p)" ].
Extract Inductive nat => "int"
  [ "0" "succ" ]
  "(fun fO fS n -> if n = 0 then fO () else fS (n-1))".

Extract Constant Z.add    => "(+)".
Extract Constant Z.sub    => "(-)".
Extract Constant Z.mul    => "( * )".
Extract Constant Z.opp    => "(fun x -> -x)".
Extract Constant Z.eqb    => "(=)".
Extract Constant Z.ltb    => "(<)".
Extract Constant Z.leb    => "(<=)".
Extract Constant Z.compare =>
  "(fun x y -> if x < y then Lt else if x > y then Gt else Eq)".
Extract Inlined Constant Z.succ => "(fun x -> x + 1)".
Extract Inlined Constant Z.pred => "(fun x -> x - 1)".
Extract Constant Z.max => "max".

(* bool helpers *)
Extract Inlined Constant negb => "(not)".
Extract Inlined Constant andb => "(&&)".
Extract Inlined Constant orb  => "(||)".

(* List.fold_right: Rocq is (f, init, list); OCaml is (f, list, init) *)
Extract Constant List.fold_right =>
  "(fun f a l -> List.fold_right f l a)".

(* sum → vres_result (avoids result constructor order mismatch) *)
Extract Inductive sum => "vres_result" [ "VErr" "VOk" ].

Extraction Library ValidationTypes.
