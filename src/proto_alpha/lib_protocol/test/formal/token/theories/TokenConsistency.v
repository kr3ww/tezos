(* =========================================================================
   TokenConsistency.v — Ground-term examples and Print Assumptions audit
   =========================================================================

   This file provides:
   1. Concrete ground-term property examples of each transfer case.
   2. Print Assumptions checks on all top-level theorems.
   3. A witness that the supply_invariant is satisfiable (non-vacuous).
*)

From Stdlib Require Import ZArith List Lia.
Import ListNotations.
From TokenSpec Require Import TokenTypes TokenSemantics TokenProofs.
Open Scope Z_scope.

(* =========================================================================
   Concrete container type for examples
   =========================================================================

   We use a small 3-element type: two user contracts and a block-fees bucket.
*)

Inductive example_container :=
  | Alice   (* spendable balance of Alice *)
  | Bob     (* spendable balance of Bob   *)
  | Fees.   (* block_fees bucket          *)

Lemma example_container_eq_dec :
  forall c1 c2 : example_container, {c1 = c2} + {c1 <> c2}.
Proof. decide equality. Qed.

(* Convenience notations for this module *)
Local Notation ec_transfer :=
  (@transfer example_container example_container_eq_dec).
Local Notation ec_supply_delta :=
  (@transfer_supply_delta example_container example_container_eq_dec).

Definition s0 : @token_state example_container :=
  mk_state 1000 (fun c => match c with Alice => 500 | Bob => 300 | Fees => 200 end).

(* =========================================================================
   Example 1: container → container (Alice pays Bob 100 mutez)
   Supply unchanged; Alice -100, Bob +100.
   =========================================================================*)

Example ex_alice_to_bob_succeeds :
  exists s', ec_transfer s0 (From_container Alice) (To_container Bob) 100 = Some s'.
Proof. eexists. reflexivity. Qed.

Example ex_alice_to_bob_supply :
  forall s',
    ec_transfer s0 (From_container Alice) (To_container Bob) 100 = Some s' ->
    s'.(ts_supply) = 1000.
Proof.
  intros s' Htransfer.
  apply ec_supply_delta in Htransfer.
  unfold supply_delta in Htransfer. cbn [is_from_minter is_to_burner] in Htransfer.
  unfold s0 in Htransfer; cbn [ts_supply] in Htransfer. lia.
Qed.

(* =========================================================================
   Example 2: minter → container (baking reward to Alice: +50 mutez)
   Supply increases by 50.
   =========================================================================*)

Example ex_mint_to_alice_supply :
  forall s',
    ec_transfer s0 (From_minter Baking_rewards) (To_container Alice) 50 = Some s' ->
    s'.(ts_supply) = 1050.
Proof.
  intros s' Htransfer.
  apply ec_supply_delta in Htransfer.
  unfold supply_delta in Htransfer. cbn [is_from_minter is_to_burner] in Htransfer.
  unfold s0 in Htransfer; cbn [ts_supply] in Htransfer. lia.
Qed.

(* =========================================================================
   Example 3: container → burner (storage fee: Alice pays 10 mutez)
   Supply decreases by 10.
   =========================================================================*)

Example ex_burn_supply :
  forall s',
    ec_transfer s0 (From_container Alice) (To_burner Storage_fees) 10 = Some s' ->
    s'.(ts_supply) = 990.
Proof.
  intros s' Htransfer.
  apply ec_supply_delta in Htransfer.
  unfold supply_delta in Htransfer. cbn [is_from_minter is_to_burner] in Htransfer.
  unfold s0 in Htransfer; cbn [ts_supply] in Htransfer. lia.
Qed.

(* =========================================================================
   Example 4: minter → burner (anti-pattern: mint then immediately burn)
   Supply net change = 0.
   =========================================================================*)

Example ex_mint_burn_net_zero :
  forall s' amount,
    ec_transfer s0 (From_minter Sc_rollup_refutation_rewards)
               (To_burner Double_signing_punishments) amount = Some s' ->
    s'.(ts_supply) = s0.(ts_supply).
Proof.
  intros s' amount Htransfer.
  apply ec_supply_delta in Htransfer.
  unfold supply_delta, s0 in *.
  cbn [is_from_minter is_to_burner ts_supply] in *. lia.
Qed.

(* =========================================================================
   Example 5: supply_invariant witness (the invariant is satisfiable)
   =========================================================================*)

Example supply_invariant_witness :
  supply_invariant s0 [Alice; Bob; Fees].
Proof.
  unfold supply_invariant, total_from_ledger. split.
  - intros c Hnotin. cbn [In] in Hnotin.
    destruct c; exfalso; apply Hnotin; auto.
  - reflexivity.
Qed.

(* =========================================================================
   Example 6: supply invariant preserved across alice→bob transfer
   =========================================================================*)

Example supply_invariant_preserved :
  forall s',
    ec_transfer s0 (From_container Alice) (To_container Bob) 100 = Some s' ->
    supply_invariant s' [Alice; Bob; Fees].
Proof.
  intros s' Htransfer.
  apply (@transfer_supply_invariant
    example_container example_container_eq_dec
    s0 s' (From_container Alice) (To_container Bob) 100
    [Alice; Bob; Fees]
    Htransfer).
  - (* NoDup [Alice; Bob; Fees] *)
    repeat constructor; intros H; cbn [In] in H; intuition discriminate.
  - exact supply_invariant_witness.
  - (* giver Alice is in the cover *)
    intros c_src Heq. cbn [giver_container_opt] in Heq.
    injection Heq as <-. cbn [In]; left; reflexivity.
  - (* receiver Bob is in the cover *)
    intros c_dst Heq. cbn [receiver_container_opt] in Heq.
    injection Heq as <-. cbn [In]; right; left; reflexivity.
Qed.

(* =========================================================================
   Print Assumptions audit
   =========================================================================

   All top-level theorems must be closed under the global context.
*)

Print Assumptions transfer_supply_delta.
Print Assumptions transfer_balance_delta.
Print Assumptions transfer_n_supply_delta.
Print Assumptions transfer_supply_invariant.
