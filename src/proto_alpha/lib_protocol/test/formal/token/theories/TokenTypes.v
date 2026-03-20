(* =========================================================================
   TokenTypes.v — Abstract type taxonomy for Token.transfer
   =========================================================================

   This file defines the abstract Rocq model of the token participant types
   from src/proto_alpha/lib_protocol/token.ml.

   Naming conventions:
   - [minter]   mirrors OCaml [infinite_source]: entities that create tez
   - [burner]   mirrors OCaml [infinite_sink]:   entities that destroy tez
   - [giver]    mirrors OCaml [giver]:   minter | container
   - [receiver] mirrors OCaml [receiver]: burner | container

   The [container] type is left abstract (a Section variable) so that:
   1. The proofs are generic over any container representation.
   2. Extraction can be instantiated with a concrete OCaml type.
*)

From Stdlib Require Import ZArith List.
Open Scope Z_scope.

(* =========================================================================
   Minters (infinite_source in OCaml)
   =========================================================================

   Each constructor mirrors one polymorphic variant of [infinite_source].
   When [spend] is called with a minter, the protocol increments
   [Total_supply] by the transferred amount.
*)

Inductive minter :=
  | Invoice
      (* Tokens minted during a protocol upgrade *)
  | Bootstrap
      (* Bootstrap accounts funding *)
  | Initial_commitments
      (* Funding of genesis prefunded accounts requiring activation *)
  | Revelation_rewards
      (* Seed nonce revelation rewards *)
  | Attesting_rewards
      (* Consensus attesting rewards *)
  | Baking_rewards
      (* Consensus baking fixed rewards *)
  | Baking_bonuses
      (* Consensus baking variable bonus *)
  | Dal_attesting_rewards
      (* DAL attesting rewards *)
  | Minted
      (* Generic source for test purposes *)
  | Liquidity_baking_subsidies
      (* Subsidy for the liquidity-baking contract *)
  | Sc_rollup_refutation_rewards
      (* Sc_rollup refutation rewards — slashing redistribution anti-pattern *).

(* =========================================================================
   Burners (infinite_sink in OCaml)
   =========================================================================

   Each constructor mirrors one polymorphic variant of [infinite_sink].
   When [credit] is called with a burner, the protocol decrements
   [Total_supply] by the transferred amount.
*)

Inductive burner :=
  | Storage_fees
      (* Fees burnt to compensate storage usage *)
  | Double_signing_punishments
      (* Consensus double-signing slashing *)
  | Lost_attesting_rewards
      (* Rewards withheld due to low participation *)
  | Lost_dal_attesting_rewards
      (* DAL rewards withheld due to low participation *)
  | Sc_rollup_refutation_punishments
      (* Smart rollup refutation slashing *)
  | Burned
      (* Generic sink for test purposes *).

(* =========================================================================
   Giver and Receiver — parameterized by container type
   =========================================================================

   [giver C] and [receiver C] mirror the OCaml polymorphic variant unions
   [giver = [infinite_source | container]] and
   [receiver = [infinite_sink | container]].

   We parameterize over C so the theory is independent of the specific
   container representation used in the protocol.
*)

Section TokenTypes.

Variable C : Type.

Inductive giver :=
  | From_minter   : minter -> giver
  | From_container : C      -> giver.

Inductive receiver :=
  | To_burner    : burner -> receiver
  | To_container : C      -> receiver.

(* =========================================================================
   Predicates for classification
   =========================================================================*)

Definition is_from_minter (g : giver) : bool :=
  match g with
  | From_minter _    => true
  | From_container _ => false
  end.

Definition is_to_burner (r : receiver) : bool :=
  match r with
  | To_burner _    => true
  | To_container _ => false
  end.

Definition giver_container_opt (g : giver) : option C :=
  match g with
  | From_minter _    => None
  | From_container c => Some c
  end.

Definition receiver_container_opt (r : receiver) : option C :=
  match r with
  | To_burner _    => None
  | To_container c => Some c
  end.

(* =========================================================================
   Ledger — abstract balance state
   =========================================================================

   A [ledger] maps every container to its current tez balance.
   Balances are represented as [Z]; the [ledger_non_neg] predicate captures
   the protocol invariant that no balance is negative.

   [total_supply] is a separate tracked value (mirrors
   [Storage.Contract.Total_supply]).  The central invariant proved in
   TokenProofs.v is that [total_supply] equals the sum of all ledger
   balances over any finite cover.
*)

Definition ledger := C -> Z.

Definition ledger_non_neg (l : ledger) : Prop :=
  forall c : C, 0 <= l c.

(* =========================================================================
   Token state
   =========================================================================

   [token_state] bundles the ledger and the explicit total-supply counter,
   mirroring the protocol context.
*)

Record token_state := mk_state {
  ts_supply : Z;   (* Storage.Contract.Total_supply *)
  ts_ledger : ledger
}.

Definition state_non_neg (s : token_state) : Prop :=
  0 <= s.(ts_supply) /\ ledger_non_neg s.(ts_ledger).

End TokenTypes.

Arguments From_minter    {C}.
Arguments From_container {C}.
Arguments To_burner      {C}.
Arguments To_container   {C}.
Arguments is_from_minter {C}.
Arguments is_to_burner   {C}.
Arguments giver_container_opt   {C}.
Arguments receiver_container_opt {C}.
Arguments mk_state  {C}.
Arguments ts_supply {C}.
Arguments ts_ledger {C}.
