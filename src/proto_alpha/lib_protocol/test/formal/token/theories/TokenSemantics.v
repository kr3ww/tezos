(* =========================================================================
   TokenSemantics.v — Abstract transfer semantics
   =========================================================================

   This file defines the abstract [transfer] and [transfer_n] functions
   mirroring token.ml, and states the conservation predicates that
   TokenProofs.v will discharge.

   The [spend] and [credit] helpers mirror the internal functions of the
   same name in token.ml.  In the OCaml:
   - [spend   minter    amount]: Total_supply += amount  (mint)
   - [spend   container amount]: container_balance -= amount  (debit)
   - [credit  burner    amount]: Total_supply -= amount  (burn)
   - [credit  container amount]: container_balance += amount  (credit)
*)

From Stdlib Require Import ZArith List.
From TokenSpec Require Import TokenTypes.
Open Scope Z_scope.

Section TokenSemantics.

Variable C : Type.
Hypothesis C_eq_dec : forall c1 c2 : C, {c1 = c2} + {c1 <> c2}.

(* =========================================================================
   Ledger update helpers
   =========================================================================*)

(* [ledger_credit l c amount]: add [amount] to container [c]'s balance. *)
Definition ledger_credit (l : @ledger C) (c : C) (amount : Z) : @ledger C :=
  fun c' => if C_eq_dec c' c then l c' + amount else l c'.

(* [ledger_debit l c amount]: subtract [amount] from container [c]'s balance. *)
Definition ledger_debit (l : @ledger C) (c : C) (amount : Z) : @ledger C :=
  fun c' => if C_eq_dec c' c then l c' - amount else l c'.

(* =========================================================================
   spend — mirrors token.ml [spend]
   =========================================================================

   Returns [Some state'] on success, [None] on failure (insufficient balance
   when giver is a container).

   Note: this is a pure model — it does not perform gas accounting.
*)

Definition spend (s : @token_state C) (g : @giver C) (amount : Z)
    : option (@token_state C) :=
  if amount <? 0 then None   (* amounts are always non-negative *)
  else
    match g with
    | From_minter _ =>
        (* Mint: increment total_supply *)
        Some (mk_state
                (s.(ts_supply) + amount)
                s.(ts_ledger))
    | From_container c =>
        (* Debit: require sufficient balance *)
        if s.(ts_ledger) c <? amount then None
        else
          Some (mk_state
                  s.(ts_supply)
                  (ledger_debit s.(ts_ledger) c amount))
    end.

(* =========================================================================
   credit — mirrors token.ml [credit]
   =========================================================================*)

Definition credit (s : @token_state C) (r : @receiver C) (amount : Z)
    : option (@token_state C) :=
  if amount <? 0 then None
  else
    match r with
    | To_burner _ =>
        (* Burn: decrement total_supply; requires supply >= amount *)
        if s.(ts_supply) <? amount then None
        else
          Some (mk_state
                  (s.(ts_supply) - amount)
                  s.(ts_ledger))
    | To_container c =>
        (* Credit: add to container balance *)
        Some (mk_state
                s.(ts_supply)
                (ledger_credit s.(ts_ledger) c amount))
    end.

(* =========================================================================
   transfer — mirrors token.ml [transfer]
   =========================================================================

   Calls [spend] then [credit] sequentially, threading the state.
   Returns None if either step fails.
*)

Definition transfer (s : @token_state C) (g : @giver C) (r : @receiver C)
    (amount : Z) : option (@token_state C) :=
  match spend s g amount with
  | None    => None
  | Some s' => credit s' r amount
  end.

(* =========================================================================
   transfer_n — mirrors token.ml [transfer_n]
   =========================================================================

   Calls [spend] for each (giver, amount) pair, accumulating a total amount,
   then calls [credit] once for the receiver with the total.
   Filters out zero-amount entries (mirrors the [List.filter] in OCaml).
*)

Fixpoint spend_all (s : @token_state C)
    (givers : list (@giver C * Z)) : option (@token_state C * Z) :=
  match givers with
  | nil      => Some (s, 0)
  | p :: rest =>
      let '(g, amt) := p in
      if amt =? 0 then spend_all s rest  (* skip zero — mirrors OCaml filter *)
      else
        match spend s g amt with
        | None    => None
        | Some s' =>
            match spend_all s' rest with
            | None              => None
            | Some (s'', total) =>
                Some (s'', total + amt)
            end
        end
  end.

Definition transfer_n (s : @token_state C)
    (givers : list (@giver C * Z))
    (r : @receiver C) : option (@token_state C) :=
  match givers with
  | nil => Some s  (* empty list: no-op, mirrors OCaml early return *)
  | _   =>
      match spend_all s givers with
      | None             => None
      | Some (s', total) => credit s' r total
      end
  end.

(* =========================================================================
   Conservation predicates
   =========================================================================

   These state what the theorems in TokenProofs.v will prove.
*)

(* [supply_delta_of g r amount]: the net change in total_supply from a
   single transfer with giver [g] and receiver [r]. *)
Definition supply_delta (g : @giver C) (r : @receiver C) (amount : Z) : Z :=
  let mint  := if is_from_minter g then amount else 0 in
  let burn  := if is_to_burner   r then amount else 0 in
  mint - burn.

(* The central conservation invariant: [total_supply] equals the finite sum
   of all container balances.

   We state this with a [covers] witness: a list of containers that accounts
   for all non-zero balances.  This avoids requiring a globally finite domain
   while still giving a meaningful sum equality.
*)

Definition total_from_ledger (l : @ledger C) (containers : list C) : Z :=
  List.fold_left (fun acc c => acc + l c) containers 0.

Definition supply_invariant (s : @token_state C) (containers : list C) : Prop :=
  (* Every container not in [containers] has zero balance *)
  (forall c, ~In c containers -> s.(ts_ledger) c = 0) /\
  (* The explicit supply equals the sum of all container balances *)
  s.(ts_supply) = total_from_ledger s.(ts_ledger) containers.

End TokenSemantics.

Arguments ledger_credit    {C C_eq_dec}.
Arguments ledger_debit     {C C_eq_dec}.
Arguments spend            {C C_eq_dec}.
Arguments credit           {C C_eq_dec}.
Arguments transfer         {C C_eq_dec}.
Arguments transfer_n       {C C_eq_dec}.
Arguments spend_all        {C C_eq_dec}.
Arguments supply_delta     {C}.
Arguments total_from_ledger {C}.
Arguments supply_invariant  {C}.
