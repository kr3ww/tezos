(** CLSTFullTypes — Extended types for the full whitepaper specification.

    Extends CLSTTypes with the complete system state from Section 2.1:
    - pool_tez (L_t): total tez backing all tokens in the staking pool
    - frozen (F_t): cycle-indexed frozen tez awaiting finalization
    - finalizable (E_t): tez ready for release to redeemers

    The token ledger (per-address balances) and total_supply (S_t) are
    inherited from CLSTTypes. *)

From Stdlib Require Import ZArith FMapList OrderedTypeEx.
From CLSTSpec Require Import CLSTTypes.

Open Scope Z_scope.

(** Cycle identifier — models time periods for frozen tez settlement. *)
Definition cycle := nat.

(** Extended contract storage — models the full whitepaper state.

    Whitepaper Section 2.1 state vector: {L_t, S_t, V_t, f(v), cap(v), F_t, E_t}
    Here we model {L_t, S_t (decomposed into ledger), F_t, E_t}.
    Validator assignment (V_t, f, cap) is modeled separately in Celestez.v. *)
Record full_storage := mkFullStorage {
  fst_ledger       : ledger;           (** per-address token balances *)
  fst_total_supply : amount;           (** S_t = sum of all balances *)
  fst_pool_tez     : amount;           (** L_t = total backing tez *)
  fst_frozen       : AddrMap.t amount; (** F_t : cycle -> frozen tez *)
  fst_finalizable  : amount;           (** E_t = tez ready for release *)
}.

(** Look up frozen tez for a given cycle (default 0). *)
Definition get_frozen (c : cycle) (f : AddrMap.t amount) : amount :=
  match AddrMap.find c f with
  | Some v => v
  | None   => 0
  end.

(** Helper: extract the simple (Level 1) storage from full storage. *)
Definition to_simple (st : full_storage) : storage :=
  mkStorage (fst_ledger st) (fst_total_supply st).

(** Helper: lift a simple storage back to full, preserving pool/frozen/finalizable. *)
Definition from_simple (simple : storage) (full : full_storage) : full_storage :=
  mkFullStorage
    (st_ledger simple) (st_total_supply simple)
    (fst_pool_tez full) (fst_frozen full) (fst_finalizable full).
