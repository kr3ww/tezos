(** CLSTViews — View functions for the CLST contract.

    Mirrors [script_native.ml] CLST_contract.Views (lines 350–413):
    - get_balance   : (address, token_id) -> nat
    - get_total_supply : unit -> nat
    - is_token      : nat -> bool *)

From Stdlib Require Import ZArith Bool.
From CLSTSpec Require Import CLSTTypes.

Open Scope Z_scope.

(** [get_balance_view addr token_id st] returns the balance of [addr]
    for [token_id]. Returns 0 if token_id <> 0.
    Mirrors script_native.ml lines 351–368. *)

Definition get_balance_view
  (addr : address) (token_id : nat) (st : storage) : amount :=
  if Nat.eqb token_id clst_token_id
  then get_balance addr (st_ledger st)
  else 0.

(** [get_total_supply_view st] returns the total supply.
    Mirrors script_native.ml lines 370–379. *)

Definition get_total_supply_view (st : storage) : amount :=
  st_total_supply st.

(** [is_token_view token_id] returns true iff token_id = 0.
    Mirrors script_native.ml lines 381–393. *)

Definition is_token_view (token_id : nat) : bool :=
  Nat.eqb token_id clst_token_id.
