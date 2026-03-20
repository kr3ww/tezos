(* =========================================================================
   TokenExtraction.v — Rocq extraction to OCaml
   =========================================================================

   Extracts the token model to OCaml for use in the QCheck PBT harness.
   Output file: extraction/token_model.ml

   The extracted code provides:
   - [minter], [burner], [giver], [receiver] types
   - [spend], [credit], [transfer], [transfer_n] functions
   - [supply_delta], [sum_minted], [sum_amounts] helpers
*)

From Stdlib Require Import ZArith List ExtrOcamlBasic ExtrOcamlZInt.
From TokenSpec Require Import TokenTypes TokenSemantics TokenProofs.

(* =========================================================================
   Concrete container type for extraction
   =========================================================================

   We extract with an abstract [container_tag] type that mirrors the 8
   constructors of token.ml's [container] type.  The PBT shim maps
   between the protocol's concrete [container] values and these tags.
*)

Inductive container_tag :=
  | CT_Contract
  | CT_Collected_commitments
  | CT_Frozen_deposits
  | CT_Unstaked_frozen_deposits
  | CT_CLST_deposits
  | CT_CLST_redeemed_frozen_deposits
  | CT_Block_fees
  | CT_Frozen_bonds.

Lemma container_tag_eq_dec :
  forall c1 c2 : container_tag, {c1 = c2} + {c1 <> c2}.
Proof. decide equality. Qed.

(* =========================================================================
   Instantiate the parameterized module at container_tag
   =========================================================================*)

Definition ct_spend   := @spend   container_tag.
Definition ct_credit  := @credit  container_tag.
Definition ct_transfer := @transfer container_tag.
Definition ct_transfer_n :=
  @transfer_n container_tag container_tag_eq_dec.

Definition ct_state   := @token_state container_tag.
Definition ct_giver   := @giver   container_tag.
Definition ct_receiver := @receiver container_tag.

(* =========================================================================
   Extraction directives
   =========================================================================

   Do NOT extract [comparison] — Rocq's default generates the type correctly.
   Use ExtrOcamlZInt to map Z → int.
*)

Extraction Language OCaml.

(* Map Z to int (ExtrOcamlZInt handles this) *)
(* Map list to OCaml list (ExtrOcamlBasic handles this) *)

Set Extraction AccessOpaque.

Extraction "extraction/token_model"
  minter
  burner
  container_tag
  ct_state
  ct_giver
  ct_receiver
  ct_spend
  ct_credit
  ct_transfer
  ct_transfer_n
  supply_delta
  is_from_minter
  is_to_burner
  sum_minted
  sum_amounts.
