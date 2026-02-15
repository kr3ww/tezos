(** CLSTFullContract — Full whitepaper transitions at the contract level.

    Implements all transitions from the CLST whitepaper (Sections 2.2–2.6):
    1. Deposit  — variable exchange rate R = L/S (Section 2.2)
    2. Redeem   — burn tokens, freeze tez (Section 2.5)
    3. Finalize — move frozen bucket to finalizable (Section 2.5)
    4. Release  — release finalizable tez (Section 2.5)
    5. Reward   — accrue staking rewards, L += Δ (Section 2.4)
    6. Slash    — penalize: L -= p*L, F[k] -= p*F[k] (Section 2.6)
    7. Transfer — FA2 token transfer (total_supply unchanged)

    All functions are total (no result/error type). Preconditions for
    validity are stated separately in the proof theorems. *)

From Stdlib Require Import ZArith List Bool.
From CLSTSpec Require Import CLSTTypes CLSTContract CLSTFullTypes.
Import ListNotations.

Open Scope Z_scope.

(** ================================================================= *)
(** 1. Deposit (Section 2.2) — Variable exchange rate                  *)
(** ================================================================= *)

(** [full_deposit sender Δ st] adds Δ tez to the pool and mints
    tokens to [sender].

    Exchange rate: R = L/S.
    - When L = 0 or S = 0 (first deposit): mint 1:1 (tokens = Δ)
    - Otherwise: tokens_minted = Δ * S / L  (= Δ / R in integers) *)

Definition full_deposit (sender : address) (Δ : amount)
  (st : full_storage) : full_storage :=
  let L := fst_pool_tez st in
  let S := fst_total_supply st in
  let tokens_minted :=
    if (L =? 0) || (S =? 0) then Δ
    else Δ * S / L
  in
  let cur_bal := get_balance sender (fst_ledger st) in
  mkFullStorage
    (AddrMap.add sender (cur_bal + tokens_minted) (fst_ledger st))
    (S + tokens_minted)
    (L + Δ)
    (fst_frozen st)
    (fst_finalizable st).

(** ================================================================= *)
(** 2. Redeem (Section 2.5) — Burn tokens, freeze tez                 *)
(** ================================================================= *)

(** [full_redeem sender u c st] burns [u] tokens from [sender] and
    freezes [u * L / S] tez into frozen bucket [c].

    Preconditions (stated in proofs):
    - u > 0
    - u <= balance(sender)
    - S > 0 *)

Definition full_redeem (sender : address) (u : amount) (c : cycle)
  (st : full_storage) : full_storage :=
  let L := fst_pool_tez st in
  let S := fst_total_supply st in
  let bal := get_balance sender (fst_ledger st) in
  let tez_value := u * L / S in
  mkFullStorage
    (AddrMap.add sender (bal - u) (fst_ledger st))
    (S - u)
    (L - tez_value)
    (AddrMap.add c (get_frozen c (fst_frozen st) + tez_value) (fst_frozen st))
    (fst_finalizable st).

(** ================================================================= *)
(** 3. Finalize (Section 2.5) — Move frozen bucket to finalizable      *)
(** ================================================================= *)

(** [full_finalize k st] moves frozen tez from cycle [k] to
    finalizable: E += F[k], F[k] := 0. *)

Definition full_finalize (k : cycle) (st : full_storage) : full_storage :=
  let bucket := get_frozen k (fst_frozen st) in
  mkFullStorage
    (fst_ledger st)
    (fst_total_supply st)
    (fst_pool_tez st)
    (AddrMap.add k 0 (fst_frozen st))
    (fst_finalizable st + bucket).

(** ================================================================= *)
(** 4. Release (Section 2.5) — Release finalizable tez                 *)
(** ================================================================= *)

(** [full_release a st] releases [a] tez from finalizable.
    Precondition: a <= finalizable. *)

Definition full_release (a : amount) (st : full_storage) : full_storage :=
  mkFullStorage
    (fst_ledger st)
    (fst_total_supply st)
    (fst_pool_tez st)
    (fst_frozen st)
    (fst_finalizable st - a).

(** ================================================================= *)
(** 5. Reward (Section 2.4) — Accrue staking rewards                   *)
(** ================================================================= *)

(** [full_reward Δ st] adds Δ tez to the pool (L += Δ).
    Token supply S unchanged, so R = L/S increases.
    Precondition: Δ >= 0, and S > 0 (rewards require stakers). *)

Definition full_reward (Δ : amount) (st : full_storage) : full_storage :=
  mkFullStorage
    (fst_ledger st)
    (fst_total_supply st)
    (fst_pool_tez st + Δ)
    (fst_frozen st)
    (fst_finalizable st).

(** ================================================================= *)
(** 6. Slash (Section 2.6) — Penalize for misbehavior                  *)
(** ================================================================= *)

(** [full_slash p_num p_den st] slashes the pool by fraction p_num/p_den:
    - L -= L * p_num / p_den
    - F[k] -= F[k] * p_num / p_den  for all k
    Token supply S unchanged.
    Precondition: 0 <= p_num <= p_den, p_den > 0. *)

Definition full_slash (p_num p_den : amount)
  (st : full_storage) : full_storage :=
  let penalty_L := fst_pool_tez st * p_num / p_den in
  mkFullStorage
    (fst_ledger st)
    (fst_total_supply st)
    (fst_pool_tez st - penalty_L)
    (AddrMap.map (fun v => v - v * p_num / p_den) (fst_frozen st))
    (fst_finalizable st).

(** ================================================================= *)
(** 7. Transfer — FA2 token transfer (reuses Level 1 logic)            *)
(** ================================================================= *)

(** [full_transfer_batch sender batch attached_tez st] applies an FA2
    transfer batch. Delegates to [execute_transfer_batch] from
    CLSTContract, lifting the result back to full_storage.
    Pool_tez, frozen, finalizable are unchanged. *)

Definition full_transfer_batch
  (sender : address) (batch : list tx_item) (attached_tez : amount)
  (st : full_storage) : result full_storage :=
  match execute_transfer_batch sender batch attached_tez (to_simple st) with
  | inl st' => inl (from_simple st' st)
  | inr e   => inr e
  end.
