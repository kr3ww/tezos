(* =========================================================================
   TokenProofs.v — Proofs of token conservation
   =========================================================================

   Theorems proved (zero Admitted):

   1. spend_supply_delta      — minter: ts_supply += amount; container: unchanged.
   2. credit_supply_delta     — burner: ts_supply -= amount; container: unchanged.
   3. transfer_supply_delta   — net change = mint - burn.
   4. transfer_balance_delta  — per-container balance characterisation.
   5. spend_all_supply_delta  — generalises (1) to spend_all.
   6. transfer_n_supply_delta — generalises (3) to transfer_n.
   7. transfer_supply_invariant — supply invariant is preserved by any transfer.
*)

From Stdlib Require Import ZArith List Lia.
From TokenSpec Require Import TokenTypes TokenSemantics.
Open Scope Z_scope.

Section TokenProofs.

Variable C : Type.
Hypothesis C_eq_dec : forall c1 c2 : C, {c1 = c2} + {c1 <> c2}.

(* Bind the section variables so function calls don't need @ syntax *)
Local Notation spend      := (@spend      C C_eq_dec).
Local Notation credit     := (@credit     C C_eq_dec).
Local Notation transfer   := (@transfer   C C_eq_dec).
Local Notation spend_all  := (@spend_all  C C_eq_dec).
Local Notation transfer_n := (@transfer_n C C_eq_dec).
Local Notation supply_delta := (@supply_delta C).
Local Notation total_from_ledger := (@total_from_ledger C).
Local Notation supply_invariant  := (@supply_invariant C).

(* =========================================================================
   Fold-sum helpers
   =========================================================================*)

(* Key identity: fold_left (acc + f x) l n = fold_left (acc + f x) l 0 + n
   General form works for any element type A. *)
Lemma fold_left_add_init_gen (A : Type) :
  forall (l : list A) (f : A -> Z) (n : Z),
    fold_left (fun acc x => acc + f x) l n =
    fold_left (fun acc x => acc + f x) l 0 + n.
Proof.
  induction l as [| a rest IH].
  - intros f n. cbn [fold_left]. ring.
  - intros f n. cbn [fold_left].
    rewrite (IH f (0 + f a)). rewrite (IH f (n + f a)). ring.
Qed.

(* Specialisation for lists of C (most common use case) *)
Lemma fold_left_add_init :
  forall (l : list C) (f : C -> Z) (n : Z),
    fold_left (fun acc c => acc + f c) l n =
    fold_left (fun acc c => acc + f c) l 0 + n.
Proof. exact (fold_left_add_init_gen C). Qed.

(* Pointwise-equal functions give equal fold sums (with same init) *)
Lemma fold_left_congr_gen :
  forall (l : list C) (f g : C -> Z) (n1 n2 : Z),
    n1 = n2 ->
    (forall c, In c l -> f c = g c) ->
    fold_left (fun acc c => acc + f c) l n1 =
    fold_left (fun acc c => acc + g c) l n2.
Proof.
  induction l as [| c rest IH]; intros f g n1 n2 Hn Hagree.
  - cbn [fold_left]. exact Hn.
  - cbn [fold_left].
    apply IH.
    + rewrite Hn. rewrite (Hagree c (or_introl eq_refl)). reflexivity.
    + intros c' Hc'. exact (Hagree c' (or_intror Hc')).
Qed.

Lemma fold_left_congr :
  forall (l : list C) (f g : C -> Z),
    (forall c, In c l -> f c = g c) ->
    fold_left (fun acc c => acc + f c) l 0 =
    fold_left (fun acc c => acc + g c) l 0.
Proof.
  intros l f g Hagree.
  exact (fold_left_congr_gen l f g 0 0 eq_refl Hagree).
Qed.

(* fold of (f + g) = fold of f + fold of g *)
Lemma fold_left_add_split :
  forall (l : list C) (f g : C -> Z),
    fold_left (fun acc c => acc + (f c + g c)) l 0 =
    fold_left (fun acc c => acc + f c) l 0 +
    fold_left (fun acc c => acc + g c) l 0.
Proof.
  induction l as [| c rest IH].
  - intros f g. cbn [fold_left]. ring.
  - intros f g. cbn [fold_left].
    rewrite fold_left_add_init with (n := 0 + (f c + g c)).
    rewrite fold_left_add_init with (f := f) (n := 0 + f c).
    rewrite fold_left_add_init with (f := g) (n := 0 + g c).
    rewrite IH. ring.
Qed.

(* fold of (f - g) = fold of f - fold of g *)
Lemma fold_left_sub_split :
  forall (l : list C) (f g : C -> Z),
    fold_left (fun acc c => acc + (f c - g c)) l 0 =
    fold_left (fun acc c => acc + f c) l 0 -
    fold_left (fun acc c => acc + g c) l 0.
Proof.
  induction l as [| c rest IH].
  - intros f g. cbn [fold_left]. ring.
  - intros f g. cbn [fold_left].
    rewrite fold_left_add_init with (n := 0 + (f c - g c)).
    rewrite fold_left_add_init with (f := f) (n := 0 + f c).
    rewrite fold_left_add_init with (f := g) (n := 0 + g c).
    rewrite IH. ring.
Qed.

(* fold of a zero function is zero *)
Lemma fold_left_zero :
  forall (l : list C),
    fold_left (fun acc (_ : C) => acc + 0) l 0 = 0.
Proof.
  induction l as [| c rest IH]; [reflexivity|].
  cbn [fold_left]. rewrite fold_left_add_init. rewrite IH. ring.
Qed.

(* Sum of a [c0]-indicator function over a NoDup list equals the value at c0 *)
Lemma fold_indicator_eq :
  forall (containers : list C) (c0 : C) (delta : Z),
    NoDup containers ->
    In c0 containers ->
    fold_left (fun acc c => acc + (if C_eq_dec c c0 then delta else 0))
              containers 0 = delta.
Proof.
  induction containers as [| c rest IH].
  - intros c0 delta _ Hin. inversion Hin.
  - intros c0 delta Hnd Hin.
    rewrite NoDup_cons_iff in Hnd. destruct Hnd as [Hnotin Hnd_rest].
    cbn [fold_left In] in *.
    destruct Hin as [Heq | Hin_rest].
    + (* c0 = c (head): head contributes delta, tail contributes 0 *)
      subst c0.
      destruct (C_eq_dec c c) as [_|Hne]; [|exfalso; exact (Hne eq_refl)].
      rewrite fold_left_add_init.
      assert (Hzero_tail :
        fold_left (fun acc c' => acc + (if C_eq_dec c' c then delta else 0)) rest 0 = 0).
      { assert (Hfz : fold_left (fun acc c' => acc + (if C_eq_dec c' c then delta else 0)) rest 0 =
                      fold_left (fun acc (_ : C) => acc + 0) rest 0).
        { apply fold_left_congr. intros c' Hc'_in.
          destruct (C_eq_dec c' c) as [Heq|_].
          - subst c'. exfalso. exact (Hnotin Hc'_in).
          - reflexivity. }
        rewrite Hfz. exact (fold_left_zero rest). }
      rewrite Hzero_tail. ring.
    + (* c0 in tail: head contributes 0, tail contributes delta (by IH) *)
      destruct (C_eq_dec c c0) as [Heq|Hne].
      * subst c0. exfalso. exact (Hnotin Hin_rest).
      * rewrite fold_left_add_init.
        rewrite (IH c0 delta Hnd_rest Hin_rest). ring.
Qed.

(* Alias with [amount] naming for readability *)
Lemma fold_indicator_eq_amount :
  forall (containers : list C) (c0 : C) (amount : Z),
    NoDup containers ->
    In c0 containers ->
    fold_left (fun acc c => acc + (if C_eq_dec c c0 then amount else 0))
              containers 0 = amount.
Proof. exact fold_indicator_eq. Qed.

(* Updating one element by [delta] increases the fold sum by [delta] *)
Lemma fold_left_update_one :
  forall (containers : list C) (f : C -> Z) (c0 : C) (delta : Z),
    NoDup containers ->
    In c0 containers ->
    fold_left
      (fun acc c => acc + (if C_eq_dec c c0 then f c + delta else f c))
      containers 0 =
    fold_left (fun acc c => acc + f c) containers 0 + delta.
Proof.
  intros containers f c0 delta Hnd Hin.
  (* Split: fold(if c=c0 then f c + delta else f c)
            = fold(f c + (if c=c0 then delta else 0))
            = fold(f c) + fold(if c=c0 then delta else 0)
            = fold(f c) + delta *)
  assert (Hstep :
    fold_left (fun acc c => acc + (if C_eq_dec c c0 then f c + delta else f c))
              containers 0 =
    fold_left (fun acc c => acc + (f c + (if C_eq_dec c c0 then delta else 0)))
              containers 0).
  { apply fold_left_congr. intros c _.
    destruct (C_eq_dec c c0); ring. }
  rewrite Hstep.
  rewrite fold_left_add_split.
  rewrite (fold_indicator_eq containers c0 delta Hnd Hin).
  ring.
Qed.

(* =========================================================================
   Theorem 1: spend_supply_delta
   =========================================================================*)

Lemma spend_supply_delta :
  forall (s s' : @token_state C) (g : @giver C) (amount : Z),
    spend s g amount = Some s' ->
    s'.(ts_supply) =
      s.(ts_supply) + (if is_from_minter g then amount else 0).
Proof.
  intros s s' g amount Hspend.
  unfold spend in Hspend.
  destruct (amount <? 0) eqn:Hneg; [discriminate|].
  destruct g as [m | c].
  - cbn [is_from_minter].
    injection Hspend as Hs'. subst s'. cbn [ts_supply]. ring.
  - cbn [is_from_minter].
    destruct (ts_ledger s c <? amount); [discriminate|].
    injection Hspend as Hs'. subst s'. cbn [ts_supply]. ring.
Qed.

(* =========================================================================
   Theorem 2: credit_supply_delta
   =========================================================================*)

Lemma credit_supply_delta :
  forall (s s' : @token_state C) (r : @receiver C) (amount : Z),
    credit s r amount = Some s' ->
    s'.(ts_supply) =
      s.(ts_supply) - (if is_to_burner r then amount else 0).
Proof.
  intros s s' r amount Hcredit.
  unfold credit in Hcredit.
  destruct (amount <? 0) eqn:Hneg; [discriminate|].
  destruct r as [b | c].
  - cbn [is_to_burner].
    destruct (ts_supply s <? amount); [discriminate|].
    injection Hcredit as Hs'. subst s'. cbn [ts_supply]. ring.
  - cbn [is_to_burner].
    injection Hcredit as Hs'. subst s'. cbn [ts_supply]. ring.
Qed.

(* =========================================================================
   Theorem 3: transfer_supply_delta  (+ corollaries)
   =========================================================================*)

Theorem transfer_supply_delta :
  forall (s s' : @token_state C) (g : @giver C) (r : @receiver C) (amount : Z),
    transfer s g r amount = Some s' ->
    s'.(ts_supply) = s.(ts_supply) + supply_delta g r amount.
Proof.
  intros s s' g r amount Htransfer.
  unfold transfer in Htransfer.
  destruct (spend s g amount) eqn:Hspend; [|discriminate].
  assert (Hsd := spend_supply_delta s t g amount Hspend).
  assert (Hcd := credit_supply_delta t s' r amount Htransfer).
  unfold supply_delta. rewrite Hcd. rewrite Hsd. ring.
Qed.

Corollary transfer_supply_conservation :
  forall (s s' : @token_state C) (c_src c_dst : C) (amount : Z),
    transfer s (From_container c_src) (To_container c_dst) amount = Some s' ->
    s'.(ts_supply) = s.(ts_supply).
Proof.
  intros s s' c_src c_dst amount Htransfer.
  apply transfer_supply_delta in Htransfer.
  unfold supply_delta in Htransfer. cbn [is_from_minter is_to_burner] in Htransfer.
  lia.
Qed.

Corollary transfer_supply_pure_mint :
  forall (s s' : @token_state C) (m : minter) (c_dst : C) (amount : Z),
    transfer s (From_minter m) (To_container c_dst) amount = Some s' ->
    s'.(ts_supply) = s.(ts_supply) + amount.
Proof.
  intros s s' m c_dst amount Htransfer.
  apply transfer_supply_delta in Htransfer.
  unfold supply_delta in Htransfer. cbn [is_from_minter is_to_burner] in Htransfer.
  lia.
Qed.

Corollary transfer_supply_pure_burn :
  forall (s s' : @token_state C) (c_src : C) (b : burner) (amount : Z),
    transfer s (From_container c_src) (To_burner b) amount = Some s' ->
    s'.(ts_supply) = s.(ts_supply) - amount.
Proof.
  intros s s' c_src b amount Htransfer.
  apply transfer_supply_delta in Htransfer.
  unfold supply_delta in Htransfer. cbn [is_from_minter is_to_burner] in Htransfer.
  lia.
Qed.

(* =========================================================================
   Theorem 4: transfer_balance_delta
   =========================================================================*)

Lemma spend_ledger_at :
  forall (s s' : @token_state C) (g : @giver C) (amount : Z) (c : C),
    spend s g amount = Some s' ->
    s'.(ts_ledger) c =
      s.(ts_ledger) c
      - (match giver_container_opt g with
         | Some c_src => if C_eq_dec c c_src then amount else 0
         | None       => 0
         end).
Proof.
  intros s s' g amount c Hspend.
  unfold spend in Hspend.
  destruct (amount <? 0); [discriminate|].
  destruct g as [m | c_src].
  - cbn [giver_container_opt].
    injection Hspend as Hs'. subst s'. cbn [ts_ledger]. ring.
  - cbn [giver_container_opt].
    destruct (ts_ledger s c_src <? amount); [discriminate|].
    injection Hspend as Hs'. subst s'. cbn [ts_ledger].
    unfold ledger_debit.
    destruct (C_eq_dec c c_src); ring.
Qed.

Lemma credit_ledger_at :
  forall (s s' : @token_state C) (r : @receiver C) (amount : Z) (c : C),
    credit s r amount = Some s' ->
    s'.(ts_ledger) c =
      s.(ts_ledger) c
      + (match receiver_container_opt r with
         | Some c_dst => if C_eq_dec c c_dst then amount else 0
         | None       => 0
         end).
Proof.
  intros s s' r amount c Hcredit.
  unfold credit in Hcredit.
  destruct (amount <? 0); [discriminate|].
  destruct r as [b | c_dst].
  - cbn [receiver_container_opt].
    destruct (ts_supply s <? amount); [discriminate|].
    injection Hcredit as Hs'. subst s'. cbn [ts_ledger]. ring.
  - cbn [receiver_container_opt].
    injection Hcredit as Hs'. subst s'. cbn [ts_ledger].
    unfold ledger_credit.
    destruct (C_eq_dec c c_dst); ring.
Qed.

Theorem transfer_balance_delta :
  forall (s s' : @token_state C) (g : @giver C) (r : @receiver C)
         (amount : Z) (c : C),
    transfer s g r amount = Some s' ->
    s'.(ts_ledger) c =
      s.(ts_ledger) c
      + (match receiver_container_opt r with
         | Some c_dst => if C_eq_dec c c_dst then amount else 0
         | None       => 0
         end)
      - (match giver_container_opt g with
         | Some c_src => if C_eq_dec c c_src then amount else 0
         | None       => 0
         end).
Proof.
  intros s s' g r amount c Htransfer.
  unfold transfer in Htransfer.
  destruct (spend s g amount) eqn:Hspend; [|discriminate].
  assert (Hsl := spend_ledger_at s t g amount c Hspend).
  assert (Hcl := credit_ledger_at t s' r amount c Htransfer).
  rewrite Hcl. rewrite Hsl. ring.
Qed.

(* =========================================================================
   Theorems 5 & 6: transfer_n_supply_delta
   =========================================================================*)

Definition minted_contrib (p : @giver C * Z) : Z :=
  let '(g, amt) := p in if is_from_minter g then amt else 0.

Definition amount_contrib (p : @giver C * Z) : Z :=
  let '(_, amt) := p in if amt =? 0 then 0 else amt.

Definition sum_minted (givers : list (@giver C * Z)) : Z :=
  List.fold_left (fun acc p => acc + minted_contrib p) givers 0.

Definition sum_amounts (givers : list (@giver C * Z)) : Z :=
  List.fold_left (fun acc p => acc + amount_contrib p) givers 0.

Lemma spend_all_supply_delta :
  forall (givers : list (@giver C * Z)) (s s' : @token_state C) (total : Z),
    spend_all s givers = Some (s', total) ->
    s'.(ts_supply) = s.(ts_supply) + sum_minted givers /\
    total = sum_amounts givers.
Proof.
  induction givers as [| p rest IH].
  - intros s s' total Hsa.
    cbn [spend_all] in Hsa. injection Hsa as Hs' Htotal. subst.
    split.
    + cbn [sum_minted fold_left]. ring.
    + cbn [sum_amounts fold_left]. reflexivity.
  - intros s s' total Hsa.
    destruct p as (g, amt).
    cbn [spend_all] in Hsa.
    destruct (amt =? 0) eqn:Hamt.
    + apply Z.eqb_eq in Hamt. subst amt.
      apply IH in Hsa. destruct Hsa as [Hsupp Htot].
      (* Auxiliary: zero-amount entry contributes 0 to sum_minted *)
      assert (Hminted_skip : sum_minted ((g, 0) :: rest) = sum_minted rest).
      { unfold sum_minted. cbn [fold_left].
        rewrite (fold_left_add_init_gen (giver C * Z)).
        assert (Hmc : minted_contrib (g, 0) = 0).
        { unfold minted_contrib. destruct (is_from_minter g); reflexivity. }
        rewrite Hmc. lia. }
      assert (Hamounts_skip : sum_amounts ((g, 0) :: rest) = sum_amounts rest).
      { unfold sum_amounts, amount_contrib. cbn [fold_left]. reflexivity. }
      split.
      * rewrite Hminted_skip. exact Hsupp.
      * rewrite Hamounts_skip. exact Htot.
    + destruct (spend s g amt) as [s_mid|] eqn:Hspend; [|discriminate].
      destruct (spend_all s_mid rest) as [(s'', total')|] eqn:Hsa_rest; [|discriminate].
      injection Hsa as Hs'eq Htotaleq.
      assert (Hstep := spend_supply_delta s s_mid g amt Hspend).
      assert (Hrest := IH s_mid s'' total' Hsa_rest).
      destruct Hrest as [Hsupp_rest Htot_rest].
      assert (Hminted_cons : sum_minted ((g, amt) :: rest) =
                             minted_contrib (g, amt) + sum_minted rest).
      { unfold sum_minted. cbn [fold_left].
        rewrite (fold_left_add_init_gen (giver C * Z)). lia. }
      assert (Hamounts_cons : sum_amounts ((g, amt) :: rest) =
                              amt + sum_amounts rest).
      { unfold sum_amounts, amount_contrib. cbn [fold_left].
        rewrite Hamt.
        rewrite (fold_left_add_init_gen (giver C * Z)). lia. }
      split.
      * rewrite <- Hs'eq. rewrite Hsupp_rest. rewrite Hstep.
        unfold minted_contrib in Hminted_cons. rewrite Hminted_cons. lia.
      * rewrite <- Htotaleq. rewrite Htot_rest. rewrite Hamounts_cons. lia.
Qed.

Theorem transfer_n_supply_delta :
  forall (s s' : @token_state C) (givers : list (@giver C * Z))
         (r : @receiver C),
    transfer_n s givers r = Some s' ->
    s'.(ts_supply) =
      s.(ts_supply)
      + sum_minted givers
      - (if is_to_burner r then sum_amounts givers else 0).
Proof.
  intros s s' givers r Htn.
  unfold transfer_n in Htn.
  destruct givers as [| head rest].
  - injection Htn as Hs'. subst s'.
    cbn [sum_minted sum_amounts fold_left]. destruct r; cbn [is_to_burner]; ring.
  - destruct (spend_all s (head :: rest)) eqn:Hsa; [|discriminate].
    destruct p as (s_mid, total).
    assert (Hmid := spend_all_supply_delta (head :: rest) s s_mid total Hsa).
    destruct Hmid as [Hsupp Htotal].
    assert (Hcredit := credit_supply_delta s_mid s' r total Htn).
    rewrite Hcredit. rewrite Hsupp. rewrite Htotal. ring.
Qed.

(* =========================================================================
   Theorem 7: transfer_supply_invariant
   =========================================================================*)

Lemma total_from_ledger_after_transfer :
  forall (s s' : @token_state C) (g : @giver C) (r : @receiver C)
         (amount : Z) (containers : list C),
    transfer s g r amount = Some s' ->
    NoDup containers ->
    (forall c_src, giver_container_opt g = Some c_src -> In c_src containers) ->
    (forall c_dst, receiver_container_opt r = Some c_dst -> In c_dst containers) ->
    total_from_ledger s'.(ts_ledger) containers =
    total_from_ledger s.(ts_ledger) containers
    + (match receiver_container_opt r with
       | Some c_dst => if in_dec C_eq_dec c_dst containers then amount else 0
       | None => 0
       end)
    - (match giver_container_opt g with
       | Some c_src => if in_dec C_eq_dec c_src containers then amount else 0
       | None => 0
       end).
Proof.
  intros s s' g r amount containers Htransfer Hnd Hg_in Hr_in.
  unfold total_from_ledger.
  assert (Hext :
    fold_left (fun acc c => acc + s'.(ts_ledger) c) containers 0 =
    fold_left (fun acc c => acc +
      (s.(ts_ledger) c
       + (match receiver_container_opt r with
          | Some c_dst => if C_eq_dec c c_dst then amount else 0
          | None => 0
          end)
       - (match giver_container_opt g with
          | Some c_src => if C_eq_dec c c_src then amount else 0
          | None => 0
          end))) containers 0).
  { apply fold_left_congr. intros c _.
    exact (transfer_balance_delta s s' g r amount c Htransfer). }
  (* Evaluate indicator folds before the split rewrites to avoid context specialization *)
  assert (Hfold_rcv :
    fold_left (fun acc c => acc +
      (match receiver_container_opt r with
       | Some c_dst => if C_eq_dec c c_dst then amount else 0
       | None => 0
       end)) containers 0 =
    match receiver_container_opt r with
    | Some c_dst => if in_dec C_eq_dec c_dst containers then amount else 0
    | None => 0
    end).
  { destruct (receiver_container_opt r) as [c_dst|] eqn:Hrdst.
    - assert (Hin_dst := Hr_in c_dst eq_refl).
      destruct (in_dec C_eq_dec c_dst containers) as [_|Habs]; [|contradiction].
      exact (fold_indicator_eq_amount containers c_dst amount Hnd Hin_dst).
    - exact (fold_left_zero containers). }
  assert (Hfold_gvr :
    fold_left (fun acc c => acc +
      (match giver_container_opt g with
       | Some c_src => if C_eq_dec c c_src then amount else 0
       | None => 0
       end)) containers 0 =
    match giver_container_opt g with
    | Some c_src => if in_dec C_eq_dec c_src containers then amount else 0
    | None => 0
    end).
  { destruct (giver_container_opt g) as [c_src|] eqn:Hgsrc.
    - assert (Hin_src := Hg_in c_src eq_refl).
      destruct (in_dec C_eq_dec c_src containers) as [_|Habs]; [|contradiction].
      exact (fold_indicator_eq_amount containers c_src amount Hnd Hin_src).
    - exact (fold_left_zero containers). }
  rewrite Hext.
  rewrite (fold_left_sub_split containers
    (fun c => s.(ts_ledger) c +
       match receiver_container_opt r with
       | Some c_dst => if C_eq_dec c c_dst then amount else 0
       | None => 0
       end)
    (fun c => match giver_container_opt g with
       | Some c_src => if C_eq_dec c c_src then amount else 0
       | None => 0
       end)).
  rewrite (fold_left_add_split containers
    s.(ts_ledger)
    (fun c => match receiver_container_opt r with
       | Some c_dst => if C_eq_dec c c_dst then amount else 0
       | None => 0
       end)).
  rewrite Hfold_rcv. rewrite Hfold_gvr. reflexivity.
Qed.

Theorem transfer_supply_invariant :
  forall (s s' : @token_state C) (g : @giver C) (r : @receiver C)
         (amount : Z) (containers : list C),
    transfer s g r amount = Some s' ->
    NoDup containers ->
    supply_invariant s containers ->
    (forall c_src, giver_container_opt g = Some c_src -> In c_src containers) ->
    (forall c_dst, receiver_container_opt r = Some c_dst -> In c_dst containers) ->
    supply_invariant s' containers.
Proof.
  intros s s' g r amount containers Htransfer Hnd Hinv Hg_in Hr_in.
  unfold supply_invariant in *.
  destruct Hinv as [Hcovers Hsum].
  split.
  - (* Out-of-cover balances remain zero *)
    intros c Hnotin.
    assert (Hdelta := transfer_balance_delta s s' g r amount c Htransfer).
    rewrite Hdelta. rewrite (Hcovers c Hnotin).
    destruct (giver_container_opt g) as [c_src|] eqn:Hgsrc;
    destruct (receiver_container_opt r) as [c_dst|] eqn:Hrdst.
    + assert (Hin_src := Hg_in c_src eq_refl).
      assert (Hin_dst := Hr_in c_dst eq_refl).
      destruct (C_eq_dec c c_src) as [Heq|_]; [subst; contradiction (Hnotin Hin_src)|].
      destruct (C_eq_dec c c_dst) as [Heq|_]; [subst; contradiction (Hnotin Hin_dst)|].
      ring.
    + assert (Hin_src := Hg_in c_src eq_refl).
      destruct (C_eq_dec c c_src) as [Heq|_]; [subst; contradiction (Hnotin Hin_src)|].
      ring.
    + assert (Hin_dst := Hr_in c_dst eq_refl).
      destruct (C_eq_dec c c_dst) as [Heq|_]; [subst; contradiction (Hnotin Hin_dst)|].
      ring.
    + ring.
  - (* Supply equals ledger sum *)
    assert (Hsupply := transfer_supply_delta s s' g r amount Htransfer).
    assert (Hledger := total_from_ledger_after_transfer
                         s s' g r amount containers
                         Htransfer Hnd Hg_in Hr_in).
    rewrite Hsupply. rewrite Hledger. rewrite <- Hsum.
    destruct g as [m | c_src]; destruct r as [b | c_dst];
    unfold supply_delta;
    cbn [giver_container_opt receiver_container_opt is_from_minter is_to_burner].
    + (* minter → burner: supply_delta = 0, rcv_match = 0, gvr_match = 0 *) lia.
    + (* minter → container: supply_delta = amount, rcv_match = amount, gvr_match = 0 *)
      assert (Hin_dst := Hr_in c_dst eq_refl).
      destruct (in_dec C_eq_dec c_dst containers); [|contradiction]. lia.
    + (* container → burner: supply_delta = -amount, rcv_match = 0, gvr_match = amount *)
      assert (Hin_src := Hg_in c_src eq_refl).
      destruct (in_dec C_eq_dec c_src containers); [|contradiction]. lia.
    + (* container → container: supply_delta = 0, rcv_match = amount, gvr_match = amount *)
      assert (Hin_src := Hg_in c_src eq_refl).
      assert (Hin_dst := Hr_in c_dst eq_refl).
      destruct (in_dec C_eq_dec c_src containers); [|contradiction].
      destruct (in_dec C_eq_dec c_dst containers); [|contradiction]. lia.
Qed.

End TokenProofs.
