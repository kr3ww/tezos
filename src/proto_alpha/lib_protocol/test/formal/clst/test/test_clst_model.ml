(** Test_clst_model — QCheck property-based tests for the extracted CLST model.

    Tests the extracted Rocq model against expected behaviors.
    Generates random operation sequences and verifies:
    1. Conservation invariant holds after every operation
    2. Non-negativity invariant holds after every operation
    3. Error conditions are correctly rejected
    4. Balance deltas match expectations *)

open Clst_model
open Clst_adapter

(** ========== Operation type ========== *)

type op =
  | OpDeposit of { sender : int ; amount : int64 }
  | OpRedeem of { sender : int ; amount : int64 }
  | OpTransfer of { sender : int ; from_ : int ; to_ : int ; amount : int64 }

let pp_op fmt = function
  | OpDeposit { sender ; amount } ->
    Format.fprintf fmt "Deposit(sender=%d, amount=%Ld)" sender amount
  | OpRedeem { sender ; amount } ->
    Format.fprintf fmt "Redeem(sender=%d, amount=%Ld)" sender amount
  | OpTransfer { sender ; from_ ; to_ ; amount } ->
    Format.fprintf
      fmt
      "Transfer(sender=%d, from=%d, to=%d, amount=%Ld)"
      sender
      from_
      to_
      amount

(** ========== Generators ========== *)

let num_accounts = 5

let gen_sender = QCheck.Gen.int_range 0 (num_accounts - 1)

let gen_amount = QCheck.Gen.map Int64.of_int (QCheck.Gen.int_range 0 1_000_000_000)

let gen_op =
  let open QCheck.Gen in
  frequency
    [
      ( 3,
        map2
          (fun sender amount -> OpDeposit { sender ; amount })
          gen_sender
          gen_amount ) ;
      ( 2,
        map2
          (fun sender amount -> OpRedeem { sender ; amount })
          gen_sender
          gen_amount ) ;
      ( 3,
        let* sender = gen_sender in
        let* from_ = return sender in
        let* to_ = gen_sender in
        let* amount = gen_amount in
        return (OpTransfer { sender ; from_ ; to_ ; amount }) ) ;
    ]

let gen_op_sequence =
  QCheck.Gen.(list_size (int_range 20 50) gen_op)

(** ========== Apply operation to model ========== *)

let apply_op (st : storage) (op : op) : storage result =
  match op with
  | OpDeposit { sender ; amount } -> execute_deposit sender amount st
  | OpRedeem { sender ; amount } -> execute_redeem sender amount 0L st
  | OpTransfer { sender ; from_ ; to_ ; amount } ->
    let dest = { txd_to = to_ ; txd_token_id = 0 ; txd_amount = amount } in
    let item = { txi_from = from_ ; txi_txs = [dest] } in
    execute_transfer_batch sender [item] 0L st

(** ========== Compute ledger_sum for runtime check ========== *)

let compute_ledger_sum (st : storage) : int64 =
  AddrMap.fold (fun _ bal acc -> Int64.add acc bal) st.st_ledger 0L

(** ========== Test 1: Conservation runtime check ========== *)

let test_conservation =
  QCheck.Test.make
    ~count:10_000
    ~name:"conservation holds after every op in sequence"
    (QCheck.make gen_op_sequence)
    (fun ops ->
      let initial = { st_ledger = AddrMap.empty ; st_total_supply = 0L } in
      let _final_st =
        List.fold_left
          (fun st op ->
            match apply_op st op with
            | Inl st' ->
              let sum = compute_ledger_sum st' in
              if st'.st_total_supply <> sum then
                QCheck.Test.fail_reportf
                  "Conservation violated: total_supply=%Ld, ledger_sum=%Ld after %a"
                  st'.st_total_supply
                  sum
                  pp_op
                  op ;
              st'
            | Inr _ -> st)
          initial
          ops
      in
      true)

(** ========== Test 2: Non-negativity runtime check ========== *)

let test_nonneg =
  QCheck.Test.make
    ~count:10_000
    ~name:"non-negativity holds after every op in sequence"
    (QCheck.make gen_op_sequence)
    (fun ops ->
      let initial = { st_ledger = AddrMap.empty ; st_total_supply = 0L } in
      let _final_st =
        List.fold_left
          (fun st op ->
            match apply_op st op with
            | Inl st' ->
              if st'.st_total_supply < 0L then
                QCheck.Test.fail_reportf
                  "Negative total_supply: %Ld after %a"
                  st'.st_total_supply
                  pp_op
                  op ;
              AddrMap.fold
                (fun addr bal () ->
                  if bal < 0L then
                    QCheck.Test.fail_reportf
                      "Negative balance for addr %d: %Ld after %a"
                      addr
                      bal
                      pp_op
                      op)
                st'.st_ledger
                () ;
              st'
            | Inr _ -> st)
          initial
          ops
      in
      true)

(** ========== Test 3: Deposit specifics ========== *)

let test_deposit_specifics =
  QCheck.Test.make
    ~count:1
    ~name:"deposit specific scenarios from test_clst.ml"
    QCheck.unit
    (fun () ->
      let st = { st_ledger = AddrMap.empty ; st_total_supply = 0L } in
      (* Deposit 100M mutez -> balance=100M, supply=100M *)
      (match execute_deposit 0 100_000_000L st with
      | Inl st' ->
        assert (get_balance 0 st'.st_ledger = 100_000_000L) ;
        assert (st'.st_total_supply = 100_000_000L) ;
        (* Deposit 0 -> ErrEmptyTransfer *)
        (match execute_deposit 0 0L st' with
        | Inr ErrEmptyTransfer -> ()
        | _ -> QCheck.Test.fail_report "Expected ErrEmptyTransfer for deposit 0") ;
        (* Redeem > balance -> ErrBalanceTooLow *)
        (match execute_redeem 0 200_000_000L 0L st' with
        | Inr ErrBalanceTooLow -> ()
        | _ ->
          QCheck.Test.fail_report "Expected ErrBalanceTooLow for redeem > balance") ;
        (* Transfer with token_id=1 -> ErrFA2TokenUndefined *)
        let bad_dest =
          { txd_to = 1 ; txd_token_id = 1 ; txd_amount = 10L }
        in
        let item = { txi_from = 0 ; txi_txs = [bad_dest] } in
        (match execute_transfer_batch 0 [item] 0L st' with
        | Inr ErrFA2TokenUndefined -> ()
        | _ ->
          QCheck.Test.fail_report
            "Expected ErrFA2TokenUndefined for token_id=1")
      | Inr e ->
        QCheck.Test.fail_reportf
          "Unexpected error on initial deposit: %s"
          (error_name e)) ;
      true)

(** ========== Test 4: Transfer preserves total supply ========== *)

let test_transfer_supply =
  QCheck.Test.make
    ~count:10_000
    ~name:"transfer never changes total_supply"
    (QCheck.make gen_op_sequence)
    (fun ops ->
      let initial = { st_ledger = AddrMap.empty ; st_total_supply = 0L } in
      let _final =
        List.fold_left
          (fun st op ->
            match op with
            | OpTransfer _ -> (
              match apply_op st op with
              | Inl st' ->
                if st'.st_total_supply <> st.st_total_supply then
                  QCheck.Test.fail_reportf
                    "Transfer changed supply: %Ld -> %Ld after %a"
                    st.st_total_supply
                    st'.st_total_supply
                    pp_op
                    op ;
                st'
              | Inr _ -> st)
            | _ -> (
              match apply_op st op with Inl st' -> st' | Inr _ -> st))
          initial
          ops
      in
      true)

(** ========== Test 5: Error agreement (redeem with attached tez) ========== *)

let test_redeem_with_tez =
  QCheck.Test.make
    ~count:100
    ~name:"redeem with attached tez always fails with ErrNonEmptyTransfer"
    (QCheck.make
       (QCheck.Gen.map2
          (fun sender amount -> (sender, amount))
          gen_sender
          gen_amount))
    (fun (sender, amount) ->
      let st = { st_ledger = AddrMap.empty ; st_total_supply = 0L } in
      match execute_redeem sender amount 1L st with
      | Inr ErrNonEmptyTransfer -> true
      | _ -> QCheck.Test.fail_report "Expected ErrNonEmptyTransfer")

(** ========== Test 6: Commutativity of independent transfers ========== *)

let test_commutative_transfers =
  QCheck.Test.make
    ~count:5_000
    ~name:"independent transfers commute"
    (QCheck.make
       (let open QCheck.Gen in
       let* a0 = gen_amount in
       let* a1 = gen_amount in
       let* t0_amount =
         map Int64.of_int (int_range 0 (Int64.to_int (Int64.div a0 2L)))
       in
       let* t1_amount =
         map Int64.of_int (int_range 0 (Int64.to_int (Int64.div a1 2L)))
       in
       return (a0, a1, t0_amount, t1_amount)))
    (fun (a0, a1, t0_amt, t1_amt) ->
      (* accounts 0,1 are senders; 2,3 are receivers *)
      let st = { st_ledger = AddrMap.empty ; st_total_supply = 0L } in
      match execute_deposit 0 a0 st with
      | Inr _ -> true (* skip if deposit fails *)
      | Inl st ->
        (match execute_deposit 1 a1 st with
        | Inr _ -> true
        | Inl st ->
          let d0 = { txd_to = 2 ; txd_token_id = 0 ; txd_amount = t0_amt } in
          let i0 = { txi_from = 0 ; txi_txs = [d0] } in
          let d1 = { txd_to = 3 ; txd_token_id = 0 ; txd_amount = t1_amt } in
          let i1 = { txi_from = 1 ; txi_txs = [d1] } in
          let order1 =
            match execute_transfer_batch 0 [i0] 0L st with
            | Inr _ -> None
            | Inl st' -> (
              match execute_transfer_batch 1 [i1] 0L st' with
              | Inr _ -> None
              | Inl st'' -> Some (snapshot_of_model st''))
          in
          let order2 =
            match execute_transfer_batch 1 [i1] 0L st with
            | Inr _ -> None
            | Inl st' -> (
              match execute_transfer_batch 0 [i0] 0L st' with
              | Inr _ -> None
              | Inl st'' -> Some (snapshot_of_model st''))
          in
          (match (order1, order2) with
          | Some s1, Some s2 ->
            if not (snapshots_equal s1 s2) then
              QCheck.Test.fail_reportf
                "Independent transfers did not commute:@.Order1: %a@.Order2: %a"
                pp_snapshot
                s1
                pp_snapshot
                s2 ;
            true
          | _ -> true)))

(** ========== Main ========== *)

let () =
  let suite =
    [
      test_conservation ;
      test_nonneg ;
      test_deposit_specifics ;
      test_transfer_supply ;
      test_redeem_with_tez ;
      test_commutative_transfers ;
    ]
  in
  let errcode = QCheck_runner.run_tests ~verbose:true suite in
  exit errcode
