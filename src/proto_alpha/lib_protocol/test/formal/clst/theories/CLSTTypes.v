(** CLSTTypes — Abstract types for the CLST formal specification.

    Models the contract state abstractly: no Lwt, no gas, no big_map IDs.
    Mirrors [Script_native_types.CLST_types] and [Clst_contract_storage]. *)

From Stdlib Require Import ZArith List FMapList OrderedTypeEx.
Import ListNotations.

Open Scope Z_scope.

(** Addresses are abstract natural-number identifiers. *)
Definition address := nat.

(** Token amounts are integers (non-negative by invariant). *)
Definition amount := Z.

(** The single token id for CLST is always 0. *)
Definition clst_token_id : nat := 0.

(** Ledger: a finite map from address to amount. *)
Module AddrMap := FMapList.Make(Nat_as_OT).

Definition ledger := AddrMap.t amount.

(** Contract storage: ledger + total supply. *)
Record storage := mkStorage {
  st_ledger       : ledger;
  st_total_supply : amount;
}.

(** Transfer destination: (to_, token_id, amount). *)
Record tx_dest := mkTxDest {
  txd_to       : address;
  txd_token_id : nat;
  txd_amount   : amount;
}.

(** Transfer item: (from_, list of destinations). *)
Record tx_item := mkTxItem {
  txi_from : address;
  txi_txs  : list tx_dest;
}.

(** Entrypoint parameter — mirrors [CLST_types.entrypoint]. *)
Inductive entrypoint_param :=
  | Deposit                              (* unit — amount comes from context *)
  | Redeem  (amt : amount)               (* nat — amount of tokens to redeem *)
  | Transfer (batch : list tx_item).     (* FA2 transfer batch *)

(** Error type — mirrors the error constructors in [script_native.ml]. *)
Inductive clst_error :=
  | ErrEmptyTransfer
  | ErrNonEmptyTransfer
  | ErrNonImplicitContract
  | ErrBalanceTooLow
  | ErrAmountTooLarge
  | ErrFA2TokenUndefined
  | ErrFA2NotOperator
  | ErrFA2InsufficientBalance
  | ErrFA2InsufficientAllowance
  | ErrTotalSupplyUnderflow.

(** Result type — models [tzresult]. *)
Definition result (A : Type) := (A + clst_error)%type.

(** Smart constructors for results. *)
Definition Ok {A : Type} (a : A) : result A := inl a.
Definition Err {A : Type} (e : clst_error) : result A := inr e.

(** Monadic bind for result. *)
Definition bind {A B : Type} (r : result A) (f : A -> result B) : result B :=
  match r with
  | inl a => f a
  | inr e => inr e
  end.

Notation "'let*' x ':=' e1 'in' e2" :=
  (bind e1 (fun x => e2))
  (at level 60, x pattern, right associativity).

(** Helper: look up a balance in the ledger (default 0). *)
Definition get_balance (addr : address) (l : ledger) : amount :=
  match AddrMap.find addr l with
  | Some bal => bal
  | None     => 0
  end.

(** Helper: Int64.max_int as a Z constant. *)
Definition int64_max : Z := 9223372036854775807.
