(** CLSTExtraction — Extraction directives for OCaml code generation.

    Extracts the CLST model to [extraction/clst_model.ml].

    Extraction mappings:
    - Z -> int64 (via Clst_model_shims)
    - nat -> int
    - FMapList -> sorted association lists (default)
    - result -> ('a, 'b) result *)

From Stdlib Require Import ZArith List.
From Stdlib Require Import ExtrOcamlBasic.
From Stdlib Require Import Extraction.
From CLSTSpec Require Import CLSTTypes CLSTContract CLSTViews CLSTInvariants.

(** Extract [Z] as [int64] via shim. *)
Extract Inductive Z => "int64" ["0L" "" "Int64.neg"]
  "Clst_model_shims.z_case".

Extract Inductive positive => "int64"
  ["Clst_model_shims.pos_succ_double"
   "Clst_model_shims.pos_double"
   "1L"]
  "Clst_model_shims.pos_case".

(** Extract [Z] arithmetic to [Clst_model_shims] module. *)
Extract Inlined Constant Z.add => "Clst_model_shims.z_add".
Extract Inlined Constant Z.sub => "Clst_model_shims.z_sub".
Extract Inlined Constant Z.mul => "Clst_model_shims.z_mul".
Extract Inlined Constant Z.leb => "Clst_model_shims.z_leb".
Extract Inlined Constant Z.ltb => "Clst_model_shims.z_ltb".
Extract Inlined Constant Z.gtb => "Clst_model_shims.z_gtb".
Extract Inlined Constant Z.eqb => "Clst_model_shims.z_eqb".
Extract Inlined Constant Z.compare => "Clst_model_shims.z_compare".

(** Extract [nat] to [int]. *)
Extract Inductive nat => "int" ["0" "Stdlib.succ"]
  "(fun fO fS n -> if n=0 then fO () else fS (n-1))".

Extract Inlined Constant Nat.eqb => "(=)".

(** The main extraction. *)
Extraction "extraction/clst_model.ml"
  execute_deposit
  execute_redeem
  execute_transfer_batch
  get_balance
  get_balance_view
  get_total_supply_view
  is_token_view
  mkStorage
  mkTxItem
  mkTxDest
  conservation
  ledger_sum
  clst_token_id
  int64_max.
