(** ValidationExtraction — Extract the validation model to OCaml.

    Extracts [validate_all] and [apply_all] (and their supporting
    definitions) to OCaml, mapping Rocq's [Z] to OCaml's [int] and
    [nat] to [int].  The result is [validation_model.ml] in
    [extraction/]. *)

From Stdlib Require Import ZArith List Bool Extraction ExtrOcamlBasic
  ExtrOcamlNativeString ExtrOcamlZInt.
From ValidationSpec Require Import
  ValidationTypes ValidationSemantics ValidationProofs.

(** Map [nat] (used for consensus slot) to [int]. *)
Extract Inductive nat => "int"
  [ "0" "succ" ]
  "(fun fO fS n -> if n = 0 then fO () else fS (n - 1))".

(** Map [bool] to OCaml [bool] (already handled by ExtrOcamlBasic). *)

(** Map [list] to OCaml [list] (already handled by ExtrOcamlBasic). *)

(** Map [prod] to OCaml pairs (already handled by ExtrOcamlBasic). *)

(** Map [option] to OCaml [option] (already handled by ExtrOcamlBasic). *)

(** Extract to the [extraction/] subdirectory. *)
Set Extraction Output Directory "../extraction".
Extraction "validation_model"
  empty_conflict_state
  solvable
  no_conflict
  record_op
  validate_op
  validate_all
  stage1_apply
  apply_op
  apply_all
  is_pass_ordered
  validate_all_apply_all.
