(** CLSTContract — State transition functions for CLST.

    Mirrors [script_native.ml] CLST_contract:
      - execute_deposit  (lines 43–103)
      - execute_redeem   (lines 105–185)
      - execute_transfer (lines 202–328)

    Uses 1:1 exchange rate: tokens_minted = tez_amount. *)

From Stdlib Require Import ZArith List Bool.
From CLSTSpec Require Import CLSTTypes.
Import ListNotations.

Open Scope Z_scope.

(** ========== Deposit ========== *)

(** [execute_deposit sender tez_amount st] mints [tez_amount] tokens
    to [sender]. 1:1 rate means tokens_minted = tez_amount.

    Mirrors script_native.ml lines 43–103:
    - Error if tez_amount <= 0
    - new_bal = current_balance(sender) + tez_amount
    - new_supply = total_supply + tez_amount *)

Definition execute_deposit
  (sender : address) (tez_amount : amount) (st : storage)
  : result storage :=
  if tez_amount <=? 0
  then Err ErrEmptyTransfer
  else
    let cur_bal := get_balance sender (st_ledger st) in
    let new_bal := cur_bal + tez_amount in
    let new_ledger := AddrMap.add sender new_bal (st_ledger st) in
    let new_supply := st_total_supply st + tez_amount in
    Ok (mkStorage new_ledger new_supply).

(** ========== Redeem ========== *)

(** [execute_redeem sender redeem_amt attached_tez st] burns [redeem_amt]
    tokens from [sender].

    Mirrors script_native.ml lines 105–185:
    - Error if attached_tez > 0
    - Error if redeem_amt <= 0
    - Error if redeem_amt > Int64.max_int
    - Error if balance < redeem_amt *)

Definition execute_redeem
  (sender : address) (redeem_amt : amount) (attached_tez : amount)
  (st : storage) : result storage :=
  if negb (attached_tez =? 0)
  then Err ErrNonEmptyTransfer
  else if redeem_amt <=? 0
  then Err ErrEmptyTransfer
  else if redeem_amt >? int64_max
  then Err ErrAmountTooLarge
  else
    let cur_bal := get_balance sender (st_ledger st) in
    if cur_bal <? redeem_amt
    then Err ErrBalanceTooLow
    else
      let new_bal := cur_bal - redeem_amt in
      let new_ledger := AddrMap.add sender new_bal (st_ledger st) in
      let new_supply := st_total_supply st - redeem_amt in
      Ok (mkStorage new_ledger new_supply).

(** ========== Transfer (single) ========== *)

(** Process a single transfer destination within a transfer item.
    Mirrors the inner loop [execute_one] in script_native.ml lines 212–314. *)

Definition execute_one_transfer
  (sender : address) (from_ : address) (dest : tx_dest) (st : storage)
  : result storage :=
  (* Check token_id = 0 *)
  if negb (Nat.eqb (txd_token_id dest) clst_token_id)
  then Err ErrFA2TokenUndefined
  (* Check from_ = sender *)
  else if negb (Nat.eqb from_ sender)
  then Err ErrFA2NotOperator
  else
    let amt := txd_amount dest in
    let bal_from := get_balance from_ (st_ledger st) in
    if bal_from <? amt
    then Err ErrFA2InsufficientBalance
    else
      let new_bal_from := bal_from - amt in
      let ledger1 := AddrMap.add from_ new_bal_from (st_ledger st) in
      let bal_to := get_balance (txd_to dest) ledger1 in
      let new_bal_to := bal_to + amt in
      let ledger2 := AddrMap.add (txd_to dest) new_bal_to ledger1 in
      Ok (mkStorage ledger2 (st_total_supply st)).

(** Process all destinations for one from_ address. *)

Fixpoint execute_txs
  (sender from_ : address) (dests : list tx_dest) (st : storage)
  : result storage :=
  match dests with
  | []        => Ok st
  | d :: rest =>
    let* st' := execute_one_transfer sender from_ d st in
    execute_txs sender from_ rest st'
  end.

(** ========== Transfer (batch) ========== *)

(** [execute_transfer_batch sender batch attached_tez st] processes
    the full FA2 transfer batch.

    Mirrors script_native.ml lines 202–328:
    - Error if attached_tez > 0
    - For each (from_, txs): for each (to_, token_id, amount):
      check token_id, operator, balance; debit from_, credit to_
    - Total supply unchanged *)

Fixpoint execute_items
  (sender : address) (items : list tx_item) (st : storage)
  : result storage :=
  match items with
  | []        => Ok st
  | it :: rest =>
    let* st' := execute_txs sender (txi_from it) (txi_txs it) st in
    execute_items sender rest st'
  end.

Definition execute_transfer_batch
  (sender : address) (batch : list tx_item) (attached_tez : amount)
  (st : storage) : result storage :=
  if negb (attached_tez =? 0)
  then Err ErrNonEmptyTransfer
  else execute_items sender batch st.
