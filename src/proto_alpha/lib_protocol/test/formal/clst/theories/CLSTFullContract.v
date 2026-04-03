(** CLSTFullContract — Full whitepaper transitions at the contract level.

    Implements all transitions from the CLST whitepaper (Sections 2.2–2.6):
    1. Deposit  — variable exchange rate R = L/S (Section 2.2)
    2. Redeem   — burn tokens, freeze tez (Section 2.5)
    3. Finalize — move frozen bucket to finalizable (Section 2.5)
    4. Release  — release finalizable tez (Section 2.5)
    5. Reward   — accrue staking rewards, L += Δ (Section 2.4)
    6. Slash    — penalize: L -= p*L, F[k] -= p*F[k] (Section 2.6)
    7. Transfer — FA2.1 token transfer (allowance-aware; total_supply unchanged)
    8. Approve  — set/adjust finite allowance for a spender
    9. UpdateOperator — add/remove infinite operator permission
    10. ExportTicket — burn tokens to external tickets (ledger_sum decreases,
                       tickets increases; total_supply unchanged)
    11. ImportTicket — credit tokens from external tickets (ledger_sum increases,
                       tickets decreases; total_supply unchanged)
    12. RegisterDelegate — store delegate parameters (no-op on token storage)
    13. UpdateDelegateParameters — update delegate parameters (no-op on token storage)
    14. UnregisterDelegate — remove delegate registration (no-op on token storage)
    15. ImportTicketFromImplicit — same as ImportTicket, restricted to implicit senders *)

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
    (fst_finalizable st)
    (fst_allowances st)
    (fst_tickets st).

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
    (fst_finalizable st)
    (fst_allowances st)
    (fst_tickets st).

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
    (fst_finalizable st + bucket)
    (fst_allowances st)
    (fst_tickets st).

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
    (fst_finalizable st - a)
    (fst_allowances st)
    (fst_tickets st).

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
    (fst_finalizable st)
    (fst_allowances st)
    (fst_tickets st).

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
    (fst_finalizable st)
    (fst_allowances st)
    (fst_tickets st).

(** ================================================================= *)
(** 7. Transfer — FA2.1 token transfer (allowance-aware)               *)
(** ================================================================= *)

(** [check_and_consume_allowance sender from_ amount st]
    If sender = from_: no-op (owner self-transfer).
    If sender ≠ from_: look up allowance and:
      - Not found → ErrFA2NotOperator
      - Infinite (None) → OK, no state change
      - Finite (Some allowance):
          allowance < amount → ErrFA2InsufficientAllowance
          else → decrement allowance *)

Definition check_and_consume_allowance
  (sender from_ : address) (amount : amount) (st : full_storage)
  : result full_storage :=
  if Nat.eqb sender from_
  then Ok st
  else
    match get_allowance from_ sender (fst_allowances st) with
    | None => Err ErrFA2NotOperator
    | Some None => Ok st  (* infinite operator: no change *)
    | Some (Some allowance) =>
      if allowance <? amount
      then Err ErrFA2InsufficientAllowance
      else Ok (mkFullStorage
        (fst_ledger st) (fst_total_supply st) (fst_pool_tez st)
        (fst_frozen st) (fst_finalizable st)
        (set_allowance from_ sender (Some (Some (allowance - amount))) (fst_allowances st))
        (fst_tickets st))
    end.

(** [execute_one_full_transfer sender from_ dest st]
    Checks token_id, allowance, balance; debits from_, credits to_. *)

Definition execute_one_full_transfer
  (sender from_ : address) (dest : tx_dest) (st : full_storage)
  : result full_storage :=
  if negb (Nat.eqb (txd_token_id dest) clst_token_id)
  then Err ErrFA2TokenUndefined
  else
    let amount := txd_amount dest in
    let to_ := txd_to dest in
    let* st' := check_and_consume_allowance sender from_ amount st in
    let bal_from := get_balance from_ (fst_ledger st') in
    if bal_from <? amount
    then Err ErrFA2InsufficientBalance
    else
      let new_bal_from := bal_from - amount in
      let ledger1 := AddrMap.add from_ new_bal_from (fst_ledger st') in
      let bal_to := get_balance to_ ledger1 in
      let new_bal_to := bal_to + amount in
      let ledger2 := AddrMap.add to_ new_bal_to ledger1 in
      Ok (mkFullStorage ledger2 (fst_total_supply st') (fst_pool_tez st')
            (fst_frozen st') (fst_finalizable st') (fst_allowances st') (fst_tickets st')).

(** Process all destinations for one from_ address. *)

Fixpoint execute_full_txs
  (sender from_ : address) (dests : list tx_dest) (st : full_storage)
  : result full_storage :=
  match dests with
  | []        => Ok st
  | d :: rest =>
    let* st' := execute_one_full_transfer sender from_ d st in
    execute_full_txs sender from_ rest st'
  end.

Fixpoint execute_full_items
  (sender : address) (items : list tx_item) (st : full_storage)
  : result full_storage :=
  match items with
  | []        => Ok st
  | it :: rest =>
    let* st' := execute_full_txs sender (txi_from it) (txi_txs it) st in
    execute_full_items sender rest st'
  end.

(** [full_transfer_batch sender batch attached_tez st] processes
    the full FA2.1 transfer batch with allowance checks.
    Pool_tez, frozen, finalizable, tickets are unchanged. *)

Definition full_transfer_batch
  (sender : address) (batch : list tx_item) (attached_tez : amount)
  (st : full_storage) : result full_storage :=
  if negb (attached_tez =? 0)
  then Err ErrNonEmptyTransfer
  else execute_full_items sender batch st.

(** ================================================================= *)
(** 8. Approve — set/adjust allowance                                  *)
(** ================================================================= *)

(** Delta type for approve: increase or decrease by n. *)
Inductive approve_delta := Increase (n : amount) | Decrease (n : amount).

(** [full_approve owner spender d st]
    Adjusts the allowance of [spender] to spend [owner]'s tokens.
    - Infinite allowance stays infinite.
    - Finite allowance is adjusted up or down (clamped at 0).
    - No existing allowance + increase → Finite n.
    - No existing allowance + decrease → Finite 0. *)

Definition full_approve (owner spender : address) (d : approve_delta)
  (st : full_storage) : result full_storage :=
  let cur := get_allowance owner spender (fst_allowances st) in
  let new_av : allowance_value :=
    match (cur, d) with
    | (Some None, _)           => None  (* infinite stays infinite *)
    | (Some (Some a), Increase n) => Some (a + n)
    | (Some (Some a), Decrease n) => Some (if a <? n then 0 else a - n)
    | (None, Increase n)       => Some n
    | (None, Decrease _)       => Some 0
    end
  in
  Ok (mkFullStorage (fst_ledger st) (fst_total_supply st) (fst_pool_tez st)
        (fst_frozen st) (fst_finalizable st)
        (set_allowance owner spender (Some new_av) (fst_allowances st))
        (fst_tickets st)).

(** ================================================================= *)
(** 9. UpdateOperator — add/remove infinite operator permission         *)
(** ================================================================= *)

(** [full_update_operator owner spender add st]
    If [add]: sets spender as an infinite operator for owner.
    If not [add]: removes the spender entry entirely. *)

Definition full_update_operator (owner spender : address) (add : bool)
  (st : full_storage) : full_storage :=
  let new_allowances :=
    if add
    then set_allowance owner spender (Some None) (fst_allowances st)  (* infinite *)
    else set_allowance owner spender None (fst_allowances st)          (* remove *)
  in
  mkFullStorage (fst_ledger st) (fst_total_supply st) (fst_pool_tez st)
    (fst_frozen st) (fst_finalizable st) new_allowances (fst_tickets st).

(** ================================================================= *)
(** 10. ExportTicket — burn tokens to external FA2 tickets             *)
(** ================================================================= *)

(** [full_export_ticket sender from_ amount st]
    Checks allowance (same as transfer), then burns [amount] tokens from
    [from_]'s ledger balance. The tokens become external tickets:
    - ledger_sum decreases by amount
    - fst_tickets increases by amount
    - total_supply unchanged
    Conservation: total_supply = ledger_sum + fst_tickets (maintained). *)

Definition full_export_ticket (sender from_ : address) (amount : amount)
  (st : full_storage) : result full_storage :=
  let* st' := check_and_consume_allowance sender from_ amount st in
  let bal_from := get_balance from_ (fst_ledger st') in
  if bal_from <? amount
  then Err ErrFA2InsufficientBalance
  else
    let new_bal := bal_from - amount in
    let new_ledger := AddrMap.add from_ new_bal (fst_ledger st') in
    Ok (mkFullStorage new_ledger (fst_total_supply st') (fst_pool_tez st')
          (fst_frozen st') (fst_finalizable st') (fst_allowances st')
          (fst_tickets st' + amount)).

(** ================================================================= *)
(** 11. ImportTicket — credit tokens from external FA2 tickets          *)
(** ================================================================= *)

(** [full_import_ticket to_ amount st]
    Credits [amount] tokens to [to_]'s ledger balance from the ticket pool.
    - fst_tickets decreases by amount
    - ledger_sum increases by amount
    - total_supply unchanged
    Precondition: fst_tickets >= amount. *)

Definition full_import_ticket (to_ : address) (amount : amount)
  (st : full_storage) : result full_storage :=
  if fst_tickets st <? amount
  then Err ErrFA2InsufficientBalance
  else
    let bal_to := get_balance to_ (fst_ledger st) in
    let new_ledger := AddrMap.add to_ (bal_to + amount) (fst_ledger st) in
    Ok (mkFullStorage new_ledger (fst_total_supply st) (fst_pool_tez st)
          (fst_frozen st) (fst_finalizable st) (fst_allowances st)
          (fst_tickets st - amount)).

(** ================================================================= *)
(** 12. RegisterDelegate — store delegate parameters (no-op)           *)
(** ================================================================= *)

(** [full_register_delegate st] is a no-op on the token ledger storage.
    Delegate parameters (edge_over_baking, ratio_over_direct_staking) are
    stored in the protocol context, not in the CLST contract storage.
    All token invariants are trivially preserved. *)

Definition full_register_delegate (st : full_storage) : full_storage := st.

(** ================================================================= *)
(** 13. UpdateDelegateParameters — update delegate parameters (no-op)  *)
(** ================================================================= *)

(** [full_update_delegate_parameters st] is a no-op on the token ledger
    storage. Parameter updates modify the protocol context only. *)

Definition full_update_delegate_parameters (st : full_storage) : full_storage := st.

(** ================================================================= *)
(** 14. UnregisterDelegate — remove delegate registration (no-op)      *)
(** ================================================================= *)

(** [full_unregister_delegate st] is a no-op on the token ledger storage. *)

Definition full_unregister_delegate (st : full_storage) : full_storage := st.

(** ================================================================= *)
(** 15. ImportTicketFromImplicit — import ticket, implicit sender only  *)
(** ================================================================= *)

(** [full_import_ticket_from_implicit to_ amount st] is the same state
    transition as [full_import_ticket].  The implicit-account restriction
    on the sender is enforced at the protocol level; the abstract model
    treats it identically to ImportTicket. *)

Definition full_import_ticket_from_implicit :=
  full_import_ticket.
