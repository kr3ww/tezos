(*****************************************************************************)
(*                                                                           *)
(* SPDX-License-Identifier: MIT                                              *)
(* Copyright (c) 2025 Nomadic Labs, <contact@nomadic-labs.com>               *)
(*                                                                           *)
(*****************************************************************************)

(** Testing
    -------
    Component:    Protocol (CLST)
    Invocation:   dune exec src/proto_alpha/lib_protocol/test/integration/main.exe \
                  -- --file test_clst.ml
    Subject:      CLST contract
*)

open Protocol
open Alpha_context

let register_test ~title =
  Tezt_helpers.register_test_es
    ~__FILE__
    ~file_tags:["clst"]
    ~title:("CLST: " ^ title)

let run_view ~contract ~view_name ~input (block : Block.t) =
  let chain_id = Chain_id.of_block_hash block.hash in
  Plugin.RPC.Scripts.run_script_view
    ~gas:None
    ~other_contracts:None
    ~extra_big_maps:None
    ~contract
    ~view:view_name
    ~input
    ~unlimited_gas:true
    ~now:None
    ~chain_id
    ~level:None
    ~sender:None
    ~payer:None
    ~unparsing_mode:Script_ir_unparser.Readable
    Block.rpc_ctxt
    block

let run_tzip4_view ~contract ~entrypoint_name ~input (block : Block.t) =
  let chain_id = Chain_id.of_block_hash block.hash in
  Plugin.RPC.Scripts.run_tzip4_view
    ~gas:None
    ~other_contracts:None
    ~extra_big_maps:None
    ~contract
    ~entrypoint:entrypoint_name
    ~input
    ~now:None
    ~chain_id
    ~level:None
    ~sender:None
    ~payer:None
    ~unparsing_mode:Script_ir_unparser.Readable
    Block.rpc_ctxt
    block

let get_clst_hash ctxt =
  let open Lwt_result_wrap_syntax in
  let* alpha_ctxt = Context.get_alpha_ctxt ctxt in
  let*@ hash = Contract.get_clst_contract_hash alpha_ctxt in
  return hash

let total_amount_of_tez ctxt =
  let open Lwt_result_wrap_syntax in
  let* alpha_ctxt = Context.get_alpha_ctxt ctxt in
  let*@ amount = Clst.total_amount_of_tez alpha_ctxt in
  return amount

let get_allowance ~owner ~spender b =
  let open Lwt_result_wrap_syntax in
  let* clst_hash = get_clst_hash (B b) in
  let* allowance =
    run_view
      ~contract:clst_hash
      ~view_name:"get_allowance"
      ~input:
        Environment.Micheline.(
          Prim
            ( dummy_location,
              Script.D_Pair,
              [
                String (dummy_location, Contract.to_b58check owner);
                String (dummy_location, Contract.to_b58check spender);
                Int (dummy_location, Z.zero);
              ],
              [] )
          |> strip_locations)
      b
  in
  let allowance =
    match allowance |> Environment.Micheline.root with
    | Environment.Micheline.Int (_, allowance_z) -> allowance_z |> Z.to_int64
    | _ -> Test.fail "Unexpected output"
  in
  return allowance

let create_funded_account ~funder ~amount_mutez b =
  let open Lwt_result_wrap_syntax in
  let account = Account.new_account () in
  let account = Contract.Implicit account.Account.pkh in
  let* op =
    Op.transaction (B b) funder account (Tez.of_mutez_exn amount_mutez)
  in
  let* b = Block.bake ~operation:op b in
  return (account, b)

let check_clst_balance_diff ~loc initial_balance_mutez diff_mutez b account =
  let open Lwt_result_syntax in
  let* balance =
    Plugin.Contract_services.clst_balance Block.rpc_ctxt b account
  in
  let balance =
    Option.value_f
      ~default:(fun () -> assert false)
      (Script_int.to_int64 balance)
  in
  let expected_balance = Int64.add initial_balance_mutez diff_mutez in
  Assert.equal_int64 ~loc expected_balance balance

(* Checks the block's balance updates contains the given balance updates, in the
   given order. *)
let check_balance_updates full_metadata expected_balance_updates =
  let balance_updates = Block.get_balance_updates_from_metadata full_metadata in
  (* The encoding for the single balance update is not exported, so
     balance_update_item are wrapped as a singleton. *)
  let pp_balance_update ppf bal =
    Format.fprintf
      ppf
      "%s"
      Data_encoding.Json.(
        to_string (construct Receipt.balance_updates_encoding [bal]))
  in
  Assert.assert_is_subset_list
    ~loc:__LOC__
    ( = )
    "Unexpected balance update"
    pp_balance_update
    expected_balance_updates
    balance_updates

let check_expected_parameters ~loc expected parameters =
  let open Lwt_result_syntax in
  let* () =
    Assert.equal_int32
      ~loc
      expected
        .Clst_delegates_parameters_repr
         .edge_of_clst_staking_over_baking_millionth
      parameters
        .Clst_delegates_parameters_repr
         .edge_of_clst_staking_over_baking_millionth
  in
  Assert.equal_int32
    ~loc
    expected.ratio_of_clst_staking_over_direct_staking_billionth
    parameters
      .Clst_delegates_parameters_repr
       .ratio_of_clst_staking_over_direct_staking_billionth

let check_expected_pending_parameters ~loc expected parameters =
  let open Lwt_result_syntax in
  match (expected, parameters) with
  | ( Clst_delegates_parameters_repr.Update expected,
      Clst_delegates_parameters_repr.Update parameters ) ->
      check_expected_parameters ~loc expected parameters
  | ( Clst_delegates_parameters_repr.Unregister,
      Clst_delegates_parameters_repr.Unregister ) ->
      return_unit
  | _, _ ->
      let parameter_to_string parameters =
        Data_encoding.Json.construct
          Clst_delegates_parameters_repr.update_encoding
          parameters
        |> Data_encoding.Json.to_string
      in
      Test.fail
        ~__LOC__:loc
        "Expected parameter:\n%s\ngot:\n%s"
        (parameter_to_string expected)
        (parameter_to_string parameters)

let test_deposit =
  register_test ~title:"Test deposit of a non null amount" @@ fun () ->
  let open Lwt_result_wrap_syntax in
  let* b, sender = Context.init1 () in
  let amount = Tez.of_mutez_exn 100000000L in
  let* deposit_tx = Op.clst_deposit (Context.B b) sender amount in
  let* b, full_metadata = Block.bake_with_metadata ~operation:deposit_tx b in
  let* () =
    check_clst_balance_diff ~loc:__LOC__ 0L (Tez.to_mutez amount) b sender
  in
  let* clst_contract_hash = get_clst_hash (Context.B b) in
  let expected_balance_updates =
    [
      Alpha_context.Receipt.(
        item
          (Contract (Originated clst_contract_hash))
          (Debited amount)
          Block_application);
      Receipt.(item CLST_deposits (Credited amount) Block_application);
    ]
  in
  check_balance_updates full_metadata expected_balance_updates

let test_deposit_zero =
  register_test ~title:"Test depositing 0 tez amount is forbidden" @@ fun () ->
  let open Lwt_result_wrap_syntax in
  let* b, sender = Context.init1 () in
  let amount = Tez.of_mutez_exn 0L in
  let* deposit_tx = Op.clst_deposit (Context.B b) sender amount in
  let*! b = Block.bake ~operation:deposit_tx b in
  match b with
  | Ok _ ->
      Test.fail "Empty deposits on CLST are forbidden and expected to fail"
  | Error trace -> Error_helpers.expect_clst_empty_transfer ~loc:__LOC__ trace

(*
   Contract taking a contract (or <contract>%<entrypoint>) as parameter, and
   transfers it any tez it has received with the initial contract call.

{ storage unit;
  parameter (contract unit);
  code
    {
      UNPAIR ;
      AMOUNT;
      UNIT;
      TRANSFER_TOKENS ;
      NIL operation ;
      SWAP ;
      CONS ;
      PAIR ;
    };
}
*)
let proxy_contract =
  let open Environment.Micheline in
  let open Script in
  {
    code =
      lazy_expr
        (strip_locations
           (Seq
              ( (),
                [
                  Prim ((), K_storage, [Prim ((), T_unit, [], [])], []);
                  Prim
                    ( (),
                      K_parameter,
                      [Prim ((), T_contract, [Prim ((), T_unit, [], [])], [])],
                      [] );
                  Prim
                    ( (),
                      K_code,
                      [
                        Seq
                          ( (),
                            [
                              Prim ((), I_UNPAIR, [], []);
                              Prim ((), I_AMOUNT, [], []);
                              Prim ((), I_UNIT, [], []);
                              Prim ((), I_TRANSFER_TOKENS, [], []);
                              Prim
                                ((), I_NIL, [Prim ((), T_operation, [], [])], []);
                              Prim ((), I_SWAP, [], []);
                              Prim ((), I_CONS, [], []);
                              Prim ((), I_PAIR, [], []);
                            ] );
                      ],
                      [] );
                ] )));
    storage = lazy_expr (strip_locations (Prim ((), D_Unit, [], [])));
  }

let test_deposit_from_originated_contract =
  register_test ~title:"Test contract depositing is forbidden" @@ fun () ->
  let open Lwt_result_wrap_syntax in
  let* b, sender = Context.init1 () in
  let* origination_op, proxy_hash =
    Op.contract_origination ~script:proxy_contract (Context.B b) sender
  in
  let* b = Block.bake ~operation:origination_op b in
  let* clst_hash = get_clst_hash (Context.B b) in
  let* operation =
    let open Environment.Micheline in
    let open Script in
    Op.transaction
      ~parameters:
        (lazy_expr
           (strip_locations
              (String ((), Contract_hash.to_b58check clst_hash ^ "%deposit"))))
      (Context.B b)
      sender
      proxy_hash
      Tez.one
  in
  let*! b = Block.bake ~operation b in
  match b with
  | Ok _ ->
      Test.fail
        "Deposits from smart contracts are forbidden and expected to fail"
  | Error trace ->
      Error_helpers.expect_clst_non_implicit_depositer ~loc:__LOC__ trace

let () =
  register_test ~title:"Test simple redeem" @@ fun () ->
  let open Lwt_result_wrap_syntax in
  let* b, funder = Context.init1 ~consensus_threshold_size:0 () in
  let initial_bal_mutez = 300_000_000L in
  let* account, b =
    create_funded_account ~funder ~amount_mutez:initial_bal_mutez b
  in
  let initial_clst_bal_mutez = 100_000_000L in
  let* deposit_tx =
    Op.clst_deposit
      ~force_reveal:true
      ~fee:Tez.zero
      (B b)
      account
      (Tez.of_mutez_exn initial_clst_bal_mutez)
  in
  let* b = Block.bake ~operation:deposit_tx b in
  let* () =
    check_clst_balance_diff ~loc:__LOC__ 0L initial_clst_bal_mutez b account
  in

  let* frozen_redeemed_balance_before =
    Context.CLST.redeemed_frozen_balance (B b) account
  in
  let frozen_redeemed_balance_before =
    Option.value ~default:Tez.zero frozen_redeemed_balance_before
  in
  let redeemed_amount_mutez = 30_000_000L in
  let redeemed_amount = Tez.of_mutez_exn redeemed_amount_mutez in
  let* redeem_tx =
    Op.clst_redeem ~fee:Tez.zero (B b) account redeemed_amount_mutez
  in
  let* b, full_metadata = Block.bake_with_metadata ~operation:redeem_tx b in
  let* () =
    Assert.clst_frozen_redeemed_balance_was_credited
      ~loc:__LOC__
      (B b)
      account
      frozen_redeemed_balance_before
      redeemed_amount
  in
  let* () =
    check_clst_balance_diff
      ~loc:__LOC__
      initial_clst_bal_mutez
      (Int64.neg redeemed_amount_mutez)
      b
      account
  in
  let cycle = Block.current_cycle b in
  let expected_balance_updates =
    [
      Alpha_context.Receipt.(
        item CLST_deposits (Debited redeemed_amount) Block_application);
      Receipt.(
        item
          (CLST_redeemed_deposits (account, cycle))
          (Credited redeemed_amount)
          Block_application);
    ]
  in
  let* () = check_balance_updates full_metadata expected_balance_updates in
  return_unit

let () =
  register_test ~title:"Test overredeem" @@ fun () ->
  let open Lwt_result_wrap_syntax in
  let* b, funder = Context.init1 ~consensus_threshold_size:0 () in
  let initial_bal_mutez = 300_000_000L in
  let* account, b =
    create_funded_account ~funder ~amount_mutez:initial_bal_mutez b
  in
  let redeemed_amount_mutez = 30_000_000L in
  let* redeem_tx =
    Op.clst_redeem
      ~force_reveal:true
      ~fee:Tez.zero
      (B b)
      account
      redeemed_amount_mutez
  in
  let*! b = Block.bake ~operation:redeem_tx b in
  match b with
  | Ok _ ->
      Test.fail "Redeeming more clst tokens than the contract has is forbidden"
  | Error trace -> Error_helpers.expect_clst_balance_too_low ~loc:__LOC__ trace

let () =
  register_test ~title:"Test zero redeem" @@ fun () ->
  let open Lwt_result_wrap_syntax in
  let* b, funder = Context.init1 ~consensus_threshold_size:0 () in
  let initial_bal_mutez = 300_000_000L in
  let* account, b =
    create_funded_account ~funder ~amount_mutez:initial_bal_mutez b
  in
  let redeemed_amount_mutez = 0L in
  let* redeem_tx =
    Op.clst_redeem
      ~force_reveal:true
      ~fee:Tez.zero
      (B b)
      account
      redeemed_amount_mutez
  in
  let*! b = Block.bake ~operation:redeem_tx b in
  match b with
  | Ok _ -> Test.fail "Redeeming 0 tez is forbidden"
  | Error trace -> Error_helpers.expect_clst_empty_transfer ~loc:__LOC__ trace

let () =
  register_test ~title:"Test redeem with non-zero transfer" @@ fun () ->
  let open Lwt_result_wrap_syntax in
  let* b, funder = Context.init1 ~consensus_threshold_size:0 () in
  let initial_bal_mutez = 300_000_000L in
  let* account, b =
    create_funded_account ~funder ~amount_mutez:initial_bal_mutez b
  in
  let* clst_hash = get_clst_hash (Context.B b) in
  let redeemed_amount_mutez = 10L in
  let* withdraw_tx =
    Op.transaction
      ~force_reveal:true
      ~fee:Tez.zero
      (B b)
      account
      (Contract.Originated clst_hash)
      (Tez.of_mutez_exn 30_000L)
      ~entrypoint:(Entrypoint.of_string_strict_exn "redeem")
      ~parameters:
        (Alpha_context.Script.lazy_expr
           (Expr.from_string (Int64.to_string redeemed_amount_mutez)))
  in
  let*! b = Block.bake ~operation:withdraw_tx b in
  match b with
  | Ok _ -> Test.fail "Transferring to redeem is forbidden"
  | Error trace ->
      Error_helpers.expect_clst_non_empty_transfer ~loc:__LOC__ trace

let () =
  register_test ~title:"Test get_balance view" @@ fun () ->
  let open Lwt_result_wrap_syntax in
  let* b, sender = Context.init1 () in
  let* clst_hash = get_clst_hash (B b) in
  let amount = Tez.of_mutez_exn 100000000L in
  let* deposit_tx = Op.clst_deposit (B b) sender amount in
  let* b = Block.bake ~operation:deposit_tx b in
  let* balance =
    run_view
      ~contract:clst_hash
      ~view_name:"get_balance"
      ~input:
        Environment.Micheline.(
          Prim
            ( dummy_location,
              Script.D_Pair,
              [
                String (dummy_location, Contract.to_b58check sender);
                Int (dummy_location, Z.zero);
              ],
              [] )
          |> strip_locations)
      b
  in
  let balance =
    match balance |> Environment.Micheline.root with
    | Environment.Micheline.Int (_, balance_z) -> balance_z |> Z.to_int64
    | _ -> Test.fail "Unexpected output"
  in
  let amount = Tez.to_mutez amount in
  let* () = Assert.equal_int64 ~loc:__LOC__ amount balance in
  return_unit

let test_total_supply (total_supply_f : Block.t -> int64 tzresult Lwt.t) =
  let open Lwt_result_wrap_syntax in
  let check_rpcs ~loc b expected_in_mutez =
    (* total_supply = total_amount_of_tez
       exchange_rate = 1 *)
    let* total_supply = total_supply_f b in
    let* total_amount_of_tez =
      Plugin.Contract_services.clst_total_amount_of_tez Block.rpc_ctxt b
    in
    let* exchange_rate =
      Plugin.Contract_services.clst_exchange_rate Block.rpc_ctxt b
    in
    let* () = Assert.equal_int64 ~loc total_supply expected_in_mutez in
    let* () =
      Assert.equal_int64
        ~loc
        (Tez.to_mutez total_amount_of_tez)
        expected_in_mutez
    in
    let* () = Assert.is_true ~loc (Q.equal exchange_rate Q.one) in
    return_unit
  in
  let* b, funder = Context.init1 ~consensus_threshold_size:0 () in
  let initial_bal_mutez = 300_000_000L in
  let* account_a, b =
    create_funded_account ~funder ~amount_mutez:initial_bal_mutez b
  in
  let* account_b, b =
    create_funded_account ~funder ~amount_mutez:initial_bal_mutez b
  in
  let initial_clst_bal_mutez_a = 200_000_000L in
  let initial_clst_bal_mutez_b = 50_000_000L in
  let* deposit_a_tx =
    Op.clst_deposit
      ~force_reveal:true
      ~fee:Tez.zero
      (B b)
      account_a
      (Tez.of_mutez_exn initial_clst_bal_mutez_a)
  in
  let* deposit_b_tx =
    Op.clst_deposit
      ~force_reveal:true
      ~fee:Tez.zero
      (B b)
      account_b
      (Tez.of_mutez_exn initial_clst_bal_mutez_b)
  in
  let* b = Block.bake ~operations:[deposit_a_tx; deposit_b_tx] b in
  let expected_total_supply =
    Int64.add initial_clst_bal_mutez_a initial_clst_bal_mutez_b
  in
  let* () = check_rpcs ~loc:__LOC__ b expected_total_supply in
  let redeemed_amount_mutez = 40_000_000L in
  let* withdraw_tx =
    Op.clst_redeem ~fee:Tez.zero (B b) account_a redeemed_amount_mutez
  in
  let* b = Block.bake ~operation:withdraw_tx b in
  let expected_total_supply =
    Int64.sub expected_total_supply redeemed_amount_mutez
  in
  check_rpcs ~loc:__LOC__ b expected_total_supply

let () =
  register_test ~title:"Test get_total_supply view" @@ fun () ->
  test_total_supply (fun b ->
      let open Lwt_result_wrap_syntax in
      let* clst_hash = get_clst_hash (B b) in
      let* total_supply =
        run_view
          ~contract:clst_hash
          ~view_name:"get_total_supply"
          ~input:
            Environment.Micheline.(
              Prim (dummy_location, Script.D_Unit, [], []) |> strip_locations)
          b
      in
      let total_supply =
        match total_supply |> Environment.Micheline.root with
        | Environment.Micheline.Int (_, balance_z) -> balance_z |> Z.to_int64
        | _ -> Test.fail "Unexpected output"
      in
      return total_supply)

let () =
  register_test ~title:"Test total_supply RPC" @@ fun () ->
  test_total_supply (fun b ->
      let open Lwt_result_syntax in
      let* total_supply =
        Plugin.Contract_services.clst_total_supply Block.rpc_ctxt b
      in
      let total_supply =
        Option.value_f
          ~default:(fun () -> assert false)
          (Script_int.to_int64 total_supply)
      in
      return total_supply)

let () =
  register_test ~title:"Test is_token view" @@ fun () ->
  let open Lwt_result_wrap_syntax in
  let* b, _ = Context.init1 () in
  let* clst_hash = get_clst_hash (B b) in
  let* is_token_0 =
    run_view
      ~contract:clst_hash
      ~view_name:"is_token"
      ~input:
        Environment.Micheline.(Int (dummy_location, Z.zero) |> strip_locations)
      b
  in
  let () =
    match is_token_0 |> Environment.Micheline.root with
    | Environment.Micheline.Prim (_, Script.D_True, [], []) -> ()
    | _ -> Test.fail "Unexpected output"
  in
  let* is_token_positive =
    run_view
      ~contract:clst_hash
      ~view_name:"is_token"
      ~input:
        Environment.Micheline.(Int (dummy_location, Z.one) |> strip_locations)
      b
  in
  let () =
    match is_token_positive |> Environment.Micheline.root with
    | Environment.Micheline.Prim (_, Script.D_False, [], []) -> ()
    | _ -> Test.fail "Unexpected output"
  in
  return_unit

let () =
  register_test ~title:"Deposits are not spendable" @@ fun () ->
  let open Lwt_result_wrap_syntax in
  let* b, sender = Context.init1 () in
  let* clst_contract = get_clst_hash (Context.B b) in
  let amount = Tez.of_mutez_exn 100000000L in
  let* deposit_tx = Op.clst_deposit (Context.B b) sender amount in
  let* b = Block.bake ~operation:deposit_tx b in
  (* The balance as retrieved from the context is the spendable balance, the one
     the contract can transfer directly. Since deposits move all the transferred
     assets to the 'deposits balance', it should always be empty. *)
  let* spendable_balance =
    Context.Contract.balance (B b) (Contract.Originated clst_contract)
  in
  let* () = Assert.equal_tez ~loc:__LOC__ spendable_balance Tez.zero in
  (* The deposits balance should contain the total amount of tez transferred
     during the deposit. *)
  let* deposited_balance = total_amount_of_tez (Context.B b) in
  Assert.equal_tez ~loc:__LOC__ deposited_balance amount

let () =
  register_test ~title:"Initial exchange_rate is one" @@ fun () ->
  let open Lwt_result_wrap_syntax in
  let* b, _funder = Context.init1 ~consensus_threshold_size:0 () in
  let* exchange_rate =
    Plugin.Contract_services.clst_exchange_rate Block.rpc_ctxt b
  in
  let* () = Assert.is_true ~loc:__LOC__ (Q.equal exchange_rate Q.one) in
  return_unit

let () =
  register_test ~title:"Simple deposit-redeem-finalize flow" @@ fun () ->
  let open Lwt_result_wrap_syntax in
  (* Ensures that neither storage cost nor issuance will modify the balance,
     making it easier to check. *)
  let* b, sender =
    Context.init1
      ~consensus_threshold_size:0
      ~cost_per_byte:Tez.zero
      ~issuance_weights:
        {
          Default_parameters.constants_test.issuance_weights with
          base_total_issued_per_minute = Tez.zero;
        }
      ()
  in

  (* First deposit 100_000_000 mutez *)
  let amount = Tez.of_mutez_exn 100_000_000L in
  let* deposit_tx = Op.clst_deposit (Context.B b) sender amount in
  let* b = Block.bake ~operation:deposit_tx b in

  (* Then redeem 30_000_000 mutez *)
  let redeemed_amount_mutez = 30_000_000L in
  let redeemed_amount = Tez.of_mutez_exn redeemed_amount_mutez in
  let* redeem_tx =
    Op.clst_redeem ~fee:Tez.zero (B b) sender redeemed_amount_mutez
  in
  let* b = Block.bake ~operation:redeem_tx b in
  let redemption_cycle = Block.current_cycle b in

  (* Wait for the redemption request to be finalizable *)
  let* b = Block.bake_until_cycle_end b in
  let finalization_delay =
    b.constants.consensus_rights_delay + Protocol.Constants_repr.slashing_delay
    + 1
  in
  let* b = Block.bake_until_n_cycle_end finalization_delay b in

  (* Finalize, and look at the balance, and ensure it is:
     <amount before finalization> + <redeemed amount>
  *)
  let* balance_before_finalization = Context.Contract.balance (B b) sender in
  let* finalize_tx = Op.clst_finalize ~fee:Tez.zero (Context.B b) sender in
  let* b, full_metadata = Block.bake_with_metadata b ~operation:finalize_tx in
  let* balance_after_finalization = Context.Contract.balance (B b) sender in

  let*?@ expected_balance =
    Tez.(balance_before_finalization +? redeemed_amount)
  in
  let* () =
    Assert.equal_tez ~loc:__LOC__ expected_balance balance_after_finalization
  in

  (* Check the balance updates, showing that the redeemed tez have been moved to
     CLST balance before being sent to the sender.

     Note that for some reasons, internal operations (that sends the tez from
     the contract to the staker) updates appear before the transfer from the
     redeemed deposits to CLST balance, hence we cannot rely on their order and
     need to check them separately. *)
  let* clst_contract_hash = get_clst_hash (Context.B b) in
  let expected_balance_updates_container_to_contract =
    [
      (* First, tez are moved from the redeemed deposits to CLST balance *)
      Alpha_context.Receipt.(
        item
          (CLST_redeemed_deposits (sender, redemption_cycle))
          (Debited redeemed_amount)
          Block_application);
      Receipt.(
        item
          (Contract (Originated clst_contract_hash))
          (Credited redeemed_amount)
          Block_application);
    ]
  in
  let* () =
    check_balance_updates
      full_metadata
      expected_balance_updates_container_to_contract
  in
  let expected_balance_updates_contract_to_staker =
    [
      (* Then transfered to the staker *)
      Alpha_context.Receipt.(
        item
          (Contract (Originated clst_contract_hash))
          (Debited redeemed_amount)
          Block_application);
      Receipt.(
        item (Contract sender) (Credited redeemed_amount) Block_application);
    ]
  in
  let* () =
    check_balance_updates
      full_metadata
      expected_balance_updates_contract_to_staker
  in
  return_unit

let () =
  register_test ~title:"Test redeemed balance with non finalizable requests"
  @@ fun () ->
  let open Lwt_result_wrap_syntax in
  (* Ensures that neither storage cost nor issuance will modify the balance,
     making it easier to check. *)
  let* b, sender =
    Context.init1
      ~consensus_threshold_size:0
      ~cost_per_byte:Tez.zero
      ~issuance_weights:
        {
          Default_parameters.constants_test.issuance_weights with
          base_total_issued_per_minute = Tez.zero;
        }
      ()
  in

  (* First deposit 100_000_000 mutez *)
  let amount = Tez.of_mutez_exn 100_000_000L in
  let* deposit_tx = Op.clst_deposit (Context.B b) sender amount in
  let* b = Block.bake ~operation:deposit_tx b in

  (* Then redeem 30_000_000 mutez *)
  let first_redeemed_amount_mutez = 30_000_000L in
  let first_redeemed_amount = Tez.of_mutez_exn first_redeemed_amount_mutez in
  let* first_redeem_tx =
    Op.clst_redeem ~fee:Tez.zero (B b) sender first_redeemed_amount_mutez
  in
  let* b = Block.bake ~operation:first_redeem_tx b in

  let first_redeem_cycle = Block.current_cycle b in
  let* b = Block.bake_until_cycle_end b in

  (* Now, let's redeem 10_000_000 mutez at the next cycle *)
  let second_redeemed_amount_mutez = 10_000_000L in
  let second_redeemed_amount = Tez.of_mutez_exn second_redeemed_amount_mutez in
  let* second_redeem_tx =
    Op.clst_redeem ~fee:Tez.zero (B b) sender second_redeemed_amount_mutez
  in
  let* b = Block.bake ~operation:second_redeem_tx b in
  let _second_redeem_cycle = Block.current_cycle b in
  let* b = Block.bake_until_cycle_end b in

  (* Wait for the first redemption request to be finalizable *)
  let* b = Block.bake_until_cycle_end b in
  let finalization_delay =
    b.constants.consensus_rights_delay + Protocol.Constants_repr.slashing_delay
    + 1
  in
  let* b =
    Block.bake_until_cycle Cycle.(add first_redeem_cycle finalization_delay) b
  in

  (* Let's check the frozen and finalizable balances *)
  let* () =
    Assert.clst_frozen_redeemed_balance_is
      ~loc:__LOC__
      b
      sender
      second_redeemed_amount
  in
  let* () =
    Assert.clst_finalizable_redeemed_balance_is
      ~loc:__LOC__
      b
      sender
      first_redeemed_amount
  in

  (* Finalize, and look at the balance, and ensure it is:
     <amount before finalization> + <first redeemed amount>
  *)
  let* balance_before_finalization = Context.Contract.balance (B b) sender in
  let* finalize_tx = Op.clst_finalize ~fee:Tez.zero (Context.B b) sender in
  let* b = Block.bake b ~operation:finalize_tx in
  let* balance_after_finalization = Context.Contract.balance (B b) sender in

  let*?@ expected_balance =
    Tez.(balance_before_finalization +? first_redeemed_amount)
  in
  let* () =
    Assert.equal_tez ~loc:__LOC__ expected_balance balance_after_finalization
  in

  (* Let's check the frozen and finalizable balances again, frozen shouldn't
     have changed, but there shouldn't be any finalizable balance anymore. *)
  let* () =
    Assert.clst_frozen_redeemed_balance_is
      ~loc:__LOC__
      b
      sender
      second_redeemed_amount
  in
  Assert.clst_finalizable_redeemed_balance_is ~loc:__LOC__ b sender Tez.zero

let () =
  register_test ~title:"Test allowance entrypoint and get_allowance view"
  @@ fun () ->
  let open Lwt_result_wrap_syntax in
  let* b, (owner, spender) = Context.init2 ~consensus_threshold_size:0 () in
  let amount = Tez.of_mutez_exn 100_000_000L in
  let* deposit_tx = Op.clst_deposit (B b) owner amount in
  let* b = Block.bake ~operation:deposit_tx b in

  let* allowance = get_allowance ~owner ~spender b in
  let* () = Assert.equal_int64 ~loc:__LOC__ 0L allowance in

  let amount_incr_allowance = 40_000L in
  let* approve_tx =
    Op.clst_approve (B b) ~src:owner ~spender amount_incr_allowance
  in
  let* b = Block.bake ~operation:approve_tx b in
  let* allowance = get_allowance ~owner ~spender b in
  let* () = Assert.equal_int64 ~loc:__LOC__ amount_incr_allowance allowance in

  let amount_decr_allowance = -30_000L in
  let* approve_tx =
    Op.clst_approve (B b) ~src:owner ~spender amount_decr_allowance
  in
  let* b = Block.bake ~operation:approve_tx b in
  let* allowance = get_allowance ~owner ~spender b in
  let* () = Assert.equal_int64 ~loc:__LOC__ 10_000L allowance in

  let* approve_tx =
    Op.clst_approve (B b) ~src:spender ~owner ~spender amount_incr_allowance
  in
  let*! b = Block.bake ~operation:approve_tx b in
  match b with
  | Ok _ -> Test.fail "Only owner can change the allowance."
  | Error trace ->
      Error_helpers.expect_clst_only_owner_can_change_operator
        ~loc:__LOC__
        trace

let () =
  register_test ~title:"Test update_operator entrypoint and is_operator view"
  @@ fun () ->
  let open Lwt_result_wrap_syntax in
  let is_operator_view ~owner ~operator b =
    let* clst_hash = get_clst_hash (B b) in
    let* is_operator =
      run_view
        ~contract:clst_hash
        ~view_name:"is_operator"
        ~input:
          Environment.Micheline.(
            Prim
              ( dummy_location,
                Script.D_Pair,
                [
                  String (dummy_location, Contract.to_b58check owner);
                  String (dummy_location, Contract.to_b58check operator);
                  Int (dummy_location, Z.zero);
                ],
                [] )
            |> strip_locations)
        b
    in
    let is_operator =
      match is_operator |> Environment.Micheline.root with
      | Environment.Micheline.Prim (_, Script.D_True, [], []) -> true
      | Environment.Micheline.Prim (_, Script.D_False, [], []) -> false
      | _ -> Test.fail "Unexpected output"
    in
    return is_operator
  in

  let* b, (owner, operator) = Context.init2 ~consensus_threshold_size:0 () in
  let amount = Tez.of_mutez_exn 100_000_000L in
  let* deposit_tx = Op.clst_deposit (B b) owner amount in
  let* b = Block.bake ~operation:deposit_tx b in

  let* is_operator = is_operator_view ~owner ~operator b in
  let* () = Assert.equal_bool ~loc:__LOC__ false is_operator in

  let* update_operator_tx =
    Op.clst_update_operator (B b) ~src:owner ~operator `Add
  in
  let* b = Block.bake ~operation:update_operator_tx b in
  let* is_operator = is_operator_view ~owner ~operator b in
  let* () = Assert.equal_bool ~loc:__LOC__ true is_operator in

  let* update_operator_tx =
    Op.clst_update_operator (B b) ~src:owner ~operator `Remove
  in
  let* b = Block.bake ~operation:update_operator_tx b in
  let* is_operator = is_operator_view ~owner ~operator b in
  let* () = Assert.equal_bool ~loc:__LOC__ false is_operator in

  let* update_operator_tx =
    Op.clst_update_operator (B b) ~src:operator ~owner ~operator `Add
  in
  let*! b = Block.bake ~operation:update_operator_tx b in
  match b with
  | Ok _ -> Test.fail "Only owner can change the allowance."
  | Error trace ->
      Error_helpers.expect_clst_only_owner_can_change_operator
        ~loc:__LOC__
        trace

let () =
  register_test ~title:"Test balance_of entrypoint" @@ fun () ->
  let open Lwt_result_wrap_syntax in
  let* b, sender = Context.init1 () in
  let* clst_hash = get_clst_hash (B b) in
  let amount = Tez.of_mutez_exn 100000000L in
  let* deposit_tx = Op.clst_deposit (B b) sender amount in
  let* b = Block.bake ~operation:deposit_tx b in
  let* balance =
    let elm =
      Environment.Micheline.(
        Prim
          ( dummy_location,
            Script.D_Pair,
            [
              String (dummy_location, Contract.to_b58check sender);
              Int (dummy_location, Z.zero);
            ],
            [] ))
    in
    run_tzip4_view
      ~contract:clst_hash
      ~entrypoint_name:(Entrypoint.of_string_strict_exn "balance_of")
      ~input:
        Environment.Micheline.(Seq (dummy_location, [elm]) |> strip_locations)
      b
  in
  let balance =
    match balance |> Environment.Micheline.root with
    | Environment.Micheline.Seq
        (_, [Prim (_, Script.D_Pair, [_; Int (_, balance_z)], [])]) ->
        balance_z |> Z.to_int64
    | _ -> Test.fail "Unexpected output"
  in
  let amount = Tez.to_mutez amount in
  let* () = Assert.equal_int64 ~loc:__LOC__ amount balance in
  return_unit

let register_delegate_and_bake
    ?(edge_of_clst_staking_over_baking_millionth = 50_000l)
    ?(ratio_of_clst_staking_over_direct_staking_billionth = 200_000_000l) b
    delegate =
  let open Lwt_result_wrap_syntax in
  let*?@ parameters =
    Clst_delegates_parameters_repr.make
      ~edge_of_clst_staking_over_baking_millionth
      ~ratio_of_clst_staking_over_direct_staking_billionth
  in
  let* register_tx =
    Op.clst_register_delegate
      (Context.B b)
      delegate
      ~edge_of_clst_staking_over_baking_millionth:
        (Z.of_int32 parameters.edge_of_clst_staking_over_baking_millionth)
      ~ratio_of_clst_staking_over_direct_staking_billionth:
        (Z.of_int32
           parameters.ratio_of_clst_staking_over_direct_staking_billionth)
  in
  let* b = Block.bake b ~operation:register_tx in
  return (b, parameters)

let check_pending_parameters_and_return_next_activation_cycle ~loc b
    delegate_pkh expected_parameters_list =
  let open Lwt_result_syntax in
  let* pending_parameters_list =
    Delegate_services.pending_clst_staking_parameters
      Block.rpc_ctxt
      b
      delegate_pkh
  in
  let rec check_and_return_earliest_cycle expected_parameters_list
      pending_parameters_list first_cycle =
    match (pending_parameters_list, expected_parameters_list) with
    | [], [] -> return first_cycle
    | [], _ :: _ -> Test.fail ~loc:__LOC__ "Expected pending CLST parameters"
    | ( (activation_cycle, pending_parameters) :: pending_parameters_list',
        expected_parameters :: expected_parameters_list' ) ->
        let* () =
          check_expected_pending_parameters
            ~loc
            expected_parameters
            pending_parameters
        in
        let first_cycle =
          match first_cycle with
          | None -> Some activation_cycle
          | Some _ -> first_cycle
        in
        check_and_return_earliest_cycle
          expected_parameters_list'
          pending_parameters_list'
          first_cycle
    | _ :: _, [] ->
        Test.fail
          ~loc:__LOC__
          "There shouldn't be more than one pending parameter"
  in
  check_and_return_earliest_cycle
    expected_parameters_list
    pending_parameters_list
    None

let () =
  register_test ~title:"Test baker registration" @@ fun () ->
  let open Lwt_result_wrap_syntax in
  (* Ensures that neither storage cost nor issuance will modify the balance,
     making it easier to check. *)
  let* b, delegate =
    Context.init1
      ~consensus_threshold_size:0
      ~cost_per_byte:Tez.zero
      ~issuance_weights:
        {
          Default_parameters.constants_test.issuance_weights with
          base_total_issued_per_minute = Tez.zero;
        }
      ()
  in
  let delegate_pkh =
    match delegate with
    | Contract.Implicit pkh -> pkh
    | Contract.Originated _ -> assert false
  in
  let* registered =
    Delegate_services.clst_registered Block.rpc_ctxt b delegate_pkh
  in
  let* () = Assert.is_true ~loc:__LOC__ (not registered) in
  let* b, parameters = register_delegate_and_bake b delegate in

  (* Check that the baker is considered registered. *)
  let* registered =
    Delegate_services.clst_registered Block.rpc_ctxt b delegate_pkh
  in
  let* () = Assert.is_true ~loc:__LOC__ registered in

  (* Check that the pending parameters are the only parameters registered, and
     bake until the cycle where these parameters will be activated. *)
  let* activation_cycle =
    check_pending_parameters_and_return_next_activation_cycle
      ~loc:__LOC__
      b
      delegate_pkh
      [Clst_delegates_parameters_repr.Update parameters]
  in
  let activation_cycle =
    Option.value_f ~default:(fun _ -> assert false) activation_cycle
  in
  let* b = Block.bake_until_cycle activation_cycle b in

  (* Now, check that the parameters have been activated. *)
  let* active_parameters =
    Delegate_services.active_clst_staking_parameters
      Block.rpc_ctxt
      b
      delegate_pkh
  in
  match active_parameters with
  | None -> Test.fail ~loc:__LOC__ "Delegate has no active parameters"
  | Some active_parameters ->
      check_expected_parameters ~loc:__LOC__ parameters active_parameters

let () =
  register_test ~title:"Test non delegate cannot register" @@ fun () ->
  let open Lwt_result_wrap_syntax in
  (* Ensures that neither storage cost nor issuance will modify the balance,
     making it easier to check. *)
  let* b, delegate =
    Context.init1
      ~consensus_threshold_size:0
      ~cost_per_byte:Tez.zero
      ~issuance_weights:
        {
          Default_parameters.constants_test.issuance_weights with
          base_total_issued_per_minute = Tez.zero;
        }
      ()
  in
  let account = Account.new_account () in
  let pk = account.Account.pk in
  let account = Contract.Implicit account.Account.pkh in
  let* funding =
    Op.transaction
      (Context.B b)
      delegate
      account
      (Tez.of_mutez_exn 1_000_000_000L)
  in
  let* b = Block.bake ~operation:funding b in
  let* reveal = Op.revelation (Context.B b) pk in
  let* b = Block.bake ~operation:reveal b in
  let*! b_and_parameters = register_delegate_and_bake b account in
  match b_and_parameters with
  | Ok _ ->
      Test.fail ~__LOC__ "A non delegate account shouldn't be able to register"
  | Error e ->
      Error_helpers.expect_clst_contract_is_not_a_delegate ~loc:__LOC__ e

let () =
  register_test ~title:"Test baker parameters update" @@ fun () ->
  let open Lwt_result_wrap_syntax in
  (* Ensures that neither storage cost nor issuance will modify the balance,
     making it easier to check. *)
  let* b, delegate =
    Context.init1
      ~consensus_threshold_size:0
      ~cost_per_byte:Tez.zero
      ~issuance_weights:
        {
          Default_parameters.constants_test.issuance_weights with
          base_total_issued_per_minute = Tez.zero;
        }
      ()
  in
  let delegate_pkh =
    match delegate with
    | Contract.Implicit pkh -> pkh
    | Contract.Originated _ -> assert false
  in
  let* b, parameters = register_delegate_and_bake b delegate in

  (* Check that the pending parameters are the only parameters registered, and
     bake until the cycle where these parameters will be activated. *)
  let* first_params_activation_cycle =
    check_pending_parameters_and_return_next_activation_cycle
      ~loc:__LOC__
      b
      delegate_pkh
      [Clst_delegates_parameters_repr.Update parameters]
  in
  let first_params_activation_cycle_minus_one =
    Option.value_f
      ~default:(fun _ -> assert false)
      (Option.bind first_params_activation_cycle Cycle.pred)
  in
  let* b = Block.bake_until_cycle first_params_activation_cycle_minus_one b in

  (* Now let's register with new parameters, before the previous one are activated *)
  let* b, next_parameters =
    register_delegate_and_bake
      ~edge_of_clst_staking_over_baking_millionth:0l
      b
      delegate
  in
  let* first_params_activation_cycle =
    check_pending_parameters_and_return_next_activation_cycle
      ~loc:__LOC__
      b
      delegate_pkh
      [Update parameters; Update next_parameters]
  in
  let first_params_activation_cycle =
    Option.value_f
      ~default:(fun _ -> assert false)
      first_params_activation_cycle
  in
  let* b = Block.bake_until_cycle first_params_activation_cycle b in

  (* Now, check that the parameters have been activated. *)
  let* active_parameters =
    Delegate_services.active_clst_staking_parameters
      Block.rpc_ctxt
      b
      delegate_pkh
  in
  let* () =
    match active_parameters with
    | None -> Test.fail ~loc:__LOC__ "Delegate has no active parameters"
    | Some active_parameters ->
        check_expected_parameters ~loc:__LOC__ parameters active_parameters
  in

  (* Check the new parameters are still pending. *)
  let* next_params_activation_cycle =
    check_pending_parameters_and_return_next_activation_cycle
      ~loc:__LOC__
      b
      delegate_pkh
      [Update next_parameters]
  in
  let next_params_activation_cycle =
    Option.value_f ~default:(fun _ -> assert false) next_params_activation_cycle
  in
  let* b = Block.bake_until_cycle next_params_activation_cycle b in

  (* Finally, check that the second parameters have been activated. *)
  let* active_parameters =
    Delegate_services.active_clst_staking_parameters
      Block.rpc_ctxt
      b
      delegate_pkh
  in
  match active_parameters with
  | None -> Test.fail ~loc:__LOC__ "Delegate has no active parameters"
  | Some active_parameters ->
      check_expected_parameters ~loc:__LOC__ next_parameters active_parameters

let () =
  register_test ~title:"Test baker unregistration with active parameters"
  @@ fun () ->
  let open Lwt_result_wrap_syntax in
  (* Ensures that neither storage cost nor issuance will modify the balance,
     making it easier to check. *)
  let* b, delegate =
    Context.init1
      ~consensus_threshold_size:0
      ~cost_per_byte:Tez.zero
      ~issuance_weights:
        {
          Default_parameters.constants_test.issuance_weights with
          base_total_issued_per_minute = Tez.zero;
        }
      ()
  in
  let delegate_pkh =
    match delegate with
    | Contract.Implicit pkh -> pkh
    | Contract.Originated _ -> assert false
  in
  let* registered =
    Delegate_services.clst_registered Block.rpc_ctxt b delegate_pkh
  in
  let* () = Assert.is_true ~loc:__LOC__ (not registered) in
  let open Lwt_result_wrap_syntax in
  (* Ensures that neither storage cost nor issuance will modify the balance,
     making it easier to check. *)
  let* b, delegate =
    Context.init1
      ~consensus_threshold_size:0
      ~cost_per_byte:Tez.zero
      ~issuance_weights:
        {
          Default_parameters.constants_test.issuance_weights with
          base_total_issued_per_minute = Tez.zero;
        }
      ()
  in
  let delegate_pkh =
    match delegate with
    | Contract.Implicit pkh -> pkh
    | Contract.Originated _ -> assert false
  in
  let* b, parameters = register_delegate_and_bake b delegate in

  (* Check that the pending parameters are the only parameters registered, and
     bake until the cycle where these parameters will be activated. *)
  let* activation_cycle =
    check_pending_parameters_and_return_next_activation_cycle
      ~loc:__LOC__
      b
      delegate_pkh
      [Clst_delegates_parameters_repr.Update parameters]
  in
  let activation_cycle =
    Option.value_f ~default:(fun _ -> assert false) activation_cycle
  in
  let* b = Block.bake_until_cycle activation_cycle b in

  (* Parameters should have been activated. *)
  let* active_parameters =
    Delegate_services.active_clst_staking_parameters
      Block.rpc_ctxt
      b
      delegate_pkh
  in
  let* () =
    match active_parameters with
    | None -> Test.fail ~loc:__LOC__ "Delegate has no active parameters"
    | Some _ -> return_unit
  in

  (* Let's send an unregister operation *)
  let* unregister_tx = Op.clst_unregister_delegate (Context.B b) delegate in
  let* b = Block.bake ~operation:unregister_tx b in
  let* unregister_activation_cycle =
    check_pending_parameters_and_return_next_activation_cycle
      ~loc:__LOC__
      b
      delegate_pkh
      [Clst_delegates_parameters_repr.Unregister]
  in
  let unregister_activation_cycle =
    Option.value_f ~default:(fun _ -> assert false) unregister_activation_cycle
  in
  let* b = Block.bake_until_cycle unregister_activation_cycle b in

  (* Parameters should be unregistered by now, so it doesn't have parameters anymore. *)
  let* active_parameters =
    Delegate_services.active_clst_staking_parameters
      Block.rpc_ctxt
      b
      delegate_pkh
  in
  match active_parameters with
  | None -> return_unit
  | Some _ -> Test.fail ~loc:__LOC__ "Delegate shouldn't have parameters"

let () =
  register_test
    ~title:"Test baker unregistration with pending parameters at the same cycle"
  @@ fun () ->
  let open Lwt_result_wrap_syntax in
  (* Ensures that neither storage cost nor issuance will modify the balance,
     making it easier to check. *)
  let* b, delegate =
    Context.init1
      ~consensus_threshold_size:0
      ~cost_per_byte:Tez.zero
      ~issuance_weights:
        {
          Default_parameters.constants_test.issuance_weights with
          base_total_issued_per_minute = Tez.zero;
        }
      ()
  in
  let delegate_pkh =
    match delegate with
    | Contract.Implicit pkh -> pkh
    | Contract.Originated _ -> assert false
  in
  let* b, _parameters = register_delegate_and_bake b delegate in

  (* Let's send an unregister operation, this shouldn't fail *)
  let* unregister_tx = Op.clst_unregister_delegate (Context.B b) delegate in
  let* b = Block.bake ~operation:unregister_tx b in
  let* unregister_activation_cycle =
    check_pending_parameters_and_return_next_activation_cycle
      ~loc:__LOC__
      b
      delegate_pkh
      [Clst_delegates_parameters_repr.Unregister]
  in
  let unregister_activation_cycle =
    Option.value_f ~default:(fun _ -> assert false) unregister_activation_cycle
  in
  let* b = Block.bake_until_cycle unregister_activation_cycle b in

  (* Pending parameters shouln't have been registered, as they've been subsumed
     by the unregistration at the same cycle. *)
  let* active_parameters =
    Delegate_services.active_clst_staking_parameters
      Block.rpc_ctxt
      b
      delegate_pkh
  in
  match active_parameters with
  | None -> return_unit
  | Some _ -> Test.fail ~loc:__LOC__ "Delegate shouldn't have parameters"

let () =
  register_test ~title:"Test baker unregistration when not registered"
  @@ fun () ->
  let open Lwt_result_wrap_syntax in
  (* Ensures that neither storage cost nor issuance will modify the balance,
     making it easier to check. *)
  let* b, delegate =
    Context.init1
      ~consensus_threshold_size:0
      ~cost_per_byte:Tez.zero
      ~issuance_weights:
        {
          Default_parameters.constants_test.issuance_weights with
          base_total_issued_per_minute = Tez.zero;
        }
      ()
  in
  (* Let's send an unregister operation, which is expected to fail *)
  let* unregister_tx = Op.clst_unregister_delegate (Context.B b) delegate in
  let*! b = Block.bake ~operation:unregister_tx b in
  match b with
  | Ok _ ->
      Test.fail
        ~loc:__LOC__
        "Operation is invalid, a non registered delegate cannot unregister"
  | Error e -> Error_helpers.expect_clst_unregistered_delegate ~loc:__LOC__ e

(* --- Stake allocation tests --- *)

let pkh_of_contract = function
  | Contract.Implicit pkh -> pkh
  | Contract.Originated _ -> assert false

let clst_allocated_tez ctxt delegate_pkh =
  let open Lwt_result_wrap_syntax in
  let* alpha_ctxt = Context.get_alpha_ctxt ctxt in
  let raw_ctxt = Alpha_context.Internal_for_tests.to_raw alpha_ctxt in
  let*@ amount =
    Clst_stake_allocation.allocated_tez_of_delegate raw_ctxt delegate_pkh
  in
  (* Convert Tez_repr.t to Alpha_context.Tez.t via mutez *)
  return (Tez.of_mutez_exn (Tez_repr.to_mutez amount))

let setup_delegate_with_clst_deposit
    ?(limit_of_staking_over_baking = Q.of_int 5)
    ?(edge_of_clst_staking_over_baking_millionth = 50_000l)
    ?(ratio_of_clst_staking_over_direct_staking_billionth = 200_000_000l)
    ?(base_total_issued_per_minute = Tez.zero) ~deposit_mutez () =
  let open Lwt_result_wrap_syntax in
  let* b, delegate =
    Context.init1
      ~consensus_threshold_size:0
      ~cost_per_byte:Tez.zero
      ~issuance_weights:
        {
          Default_parameters.constants_test.issuance_weights with
          base_total_issued_per_minute;
        }
      ()
  in
  let delegate_pkh = pkh_of_contract delegate in
  (* Allow external staking — use Op.transaction directly with
     ~force_reveal:true because bootstrap accounts may be unrevealed. *)
  let limit_of_staking_over_baking_millionth =
    Q.mul limit_of_staking_over_baking (Q.of_int 1_000_000) |> Q.to_int
  in
  let edge_of_baking_over_staking_billionth =
    Q.mul Q.one (Q.of_int 1_000_000_000) |> Q.to_int
  in
  let set_params_parameters =
    Script.lazy_expr
      (Expr.from_string
         (Printf.sprintf
            "Pair %d (Pair %d Unit)"
            limit_of_staking_over_baking_millionth
            edge_of_baking_over_staking_billionth))
  in
  let* op =
    Op.transaction
      ~force_reveal:true
      ~entrypoint:Entrypoint.set_delegate_parameters
      ~parameters:set_params_parameters
      ~fee:Tez.zero
      (B b)
      delegate
      delegate
      Tez.zero
  in
  let* b = Block.bake ~operation:op b in
  (* Wait for staking parameters to activate *)
  let* b =
    Block.bake_until_n_cycle_end
      (Default_parameters.constants_test.delegate_parameters_activation_delay
     + 1)
      b
  in
  (* Register the delegate with CLST *)
  let* b, parameters =
    register_delegate_and_bake
      ~edge_of_clst_staking_over_baking_millionth
      ~ratio_of_clst_staking_over_direct_staking_billionth
      b
      delegate
  in
  (* Fund an account and deposit to CLST *)
  let* sender, b =
    create_funded_account ~funder:delegate ~amount_mutez:deposit_mutez b
  in
  let* deposit_tx =
    Op.clst_deposit
      ~force_reveal:true
      (Context.B b)
      sender
      (Tez.of_mutez_exn deposit_mutez)
  in
  let* b = Block.bake ~operation:deposit_tx b in
  (* Bake until one cycle before CLST parameters activation *)
  let* activation_cycle =
    check_pending_parameters_and_return_next_activation_cycle
      ~loc:__LOC__
      b
      delegate_pkh
      [Clst_delegates_parameters_repr.Update parameters]
  in
  let activation_cycle =
    Option.value_f ~default:(fun _ -> assert false) activation_cycle
  in
  return (b, delegate, delegate_pkh, activation_cycle)

let () =
  register_test ~title:"Test basic stake allocation" @@ fun () ->
  let open Lwt_result_wrap_syntax in
  let deposit_mutez = 100_000_000L in
  let* b, _delegate, delegate_pkh, activation_cycle =
    setup_delegate_with_clst_deposit ~deposit_mutez ()
  in
  (* Bake up to but not past the activation cycle — the first rebalance
     happens during the transition into activation_cycle. *)
  let* b =
    Block.bake_until_cycle
      (Option.value_f
         ~default:(fun _ -> assert false)
         (Cycle.pred activation_cycle))
      b
  in
  (* Record state BEFORE the first rebalance *)
  let* total_before = total_amount_of_tez (B b) in
  let* () =
    Assert.equal_tez ~loc:__LOC__ (Tez.of_mutez_exn deposit_mutez) total_before
  in
  let* alloc_before = clst_allocated_tez (B b) delegate_pkh in
  let* () = Assert.equal_tez ~loc:__LOC__ Tez.zero alloc_before in
  (* Bake until activation cycle — triggers first rebalance *)
  let* b = Block.bake_until_cycle_end b in
  (* Check: total_amount_of_tez is preserved (pure accounting) *)
  let* total_after = total_amount_of_tez (B b) in
  let* () = Assert.equal_tez ~loc:__LOC__ total_before total_after in
  (* Check: CLST allocated some tez to the delegate *)
  let* alloc_after = clst_allocated_tez (B b) delegate_pkh in
  let* () = Assert.is_true ~loc:__LOC__ Tez.(alloc_after > zero) in
  (* Bake another cycle: recomputation should yield same result *)
  let* b = Block.bake_until_cycle_end b in
  let* total_after_2 = total_amount_of_tez (B b) in
  let* () = Assert.equal_tez ~loc:__LOC__ total_before total_after_2 in
  (* Allocation should be the same (idempotent) *)
  let* alloc_after_2 = clst_allocated_tez (B b) delegate_pkh in
  Assert.equal_tez ~loc:__LOC__ alloc_after alloc_after_2

let () =
  register_test ~title:"Test no allocation when staking limit is zero"
  @@ fun () ->
  let open Lwt_result_wrap_syntax in
  let deposit_mutez = 100_000_000L in
  (* limit_of_staking_over_baking = 0 means no external staking allowed,
     so the CLST allocation cap is 0 and nothing should be allocated. *)
  let* b, _delegate, delegate_pkh, activation_cycle =
    setup_delegate_with_clst_deposit
      ~limit_of_staking_over_baking:Q.zero
      ~deposit_mutez
      ()
  in
  let* b =
    Block.bake_until_cycle
      (Option.value_f
         ~default:(fun _ -> assert false)
         (Cycle.pred activation_cycle))
      b
  in
  let* total_before = total_amount_of_tez (B b) in
  (* Bake past activation — rebalance runs but cap is 0 *)
  let* b = Block.bake_until_cycle_end b in
  (* total_amount_of_tez is preserved *)
  let* total_after = total_amount_of_tez (B b) in
  let* () = Assert.equal_tez ~loc:__LOC__ total_before total_after in
  (* CLST allocation is zero *)
  let* alloc = clst_allocated_tez (B b) delegate_pkh in
  Assert.equal_tez ~loc:__LOC__ Tez.zero alloc

let () =
  register_test ~title:"Test allocation is capped" @@ fun () ->
  let open Lwt_result_wrap_syntax in
  (* Use a small CLST ratio (0.1%) so the cap is much smaller than the
     deposit. With own_frozen ~200k tez, limit=5, ratio=0.1%:
     cap = own_frozen * 5 * 0.001 ~ 1000 tez, well below the 10k deposit. *)
  let deposit_mutez = 10_000_000_000L in
  let* b, _delegate, delegate_pkh, activation_cycle =
    setup_delegate_with_clst_deposit
      ~ratio_of_clst_staking_over_direct_staking_billionth:1_000_000l
      ~deposit_mutez
      ()
  in
  let* b =
    Block.bake_until_cycle
      (Option.value_f
         ~default:(fun _ -> assert false)
         (Cycle.pred activation_cycle))
      b
  in
  let* total_before = total_amount_of_tez (B b) in
  (* Bake past activation — rebalance runs with cap < deposit *)
  let* b = Block.bake_until_cycle_end b in
  let* total_after = total_amount_of_tez (B b) in
  let* () = Assert.equal_tez ~loc:__LOC__ total_before total_after in
  let* alloc = clst_allocated_tez (B b) delegate_pkh in
  (* Some allocation happened *)
  let* () = Assert.is_true ~loc:__LOC__ Tez.(alloc > zero) in
  (* But less than the full deposit was allocated — the cap was hit *)
  Assert.is_true ~loc:__LOC__ Tez.(alloc < Tez.of_mutez_exn deposit_mutez)

let () =
  register_test ~title:"Test deallocation after unregistration" @@ fun () ->
  let open Lwt_result_wrap_syntax in
  let deposit_mutez = 100_000_000L in
  let* b, delegate, delegate_pkh, activation_cycle =
    setup_delegate_with_clst_deposit ~deposit_mutez ()
  in
  (* Bake past activation — first rebalance allocates CLST stake *)
  let* b = Block.bake_until_cycle activation_cycle b in
  let* alloc_with_clst = clst_allocated_tez (B b) delegate_pkh in
  let* () = Assert.is_true ~loc:__LOC__ Tez.(alloc_with_clst > zero) in
  let* total_with_clst = total_amount_of_tez (B b) in
  (* Unregister the delegate from CLST *)
  let* unregister_tx = Op.clst_unregister_delegate (Context.B b) delegate in
  let* b = Block.bake ~operation:unregister_tx b in
  let* unregister_activation_cycle =
    check_pending_parameters_and_return_next_activation_cycle
      ~loc:__LOC__
      b
      delegate_pkh
      [Clst_delegates_parameters_repr.Unregister]
  in
  let unregister_activation_cycle =
    Option.value_f ~default:(fun _ -> assert false) unregister_activation_cycle
  in
  (* Bake until unregistration activates — rebalance clears allocation *)
  let* b = Block.bake_until_cycle unregister_activation_cycle b in
  let* b = Block.bake_until_cycle_end b in
  (* CLST allocation should be zero (immediately cleared, no unfreezing) *)
  let* alloc_after = clst_allocated_tez (B b) delegate_pkh in
  let* () = Assert.equal_tez ~loc:__LOC__ Tez.zero alloc_after in
  (* total_amount_of_tez is preserved *)
  let* total_after = total_amount_of_tez (B b) in
  Assert.equal_tez ~loc:__LOC__ total_with_clst total_after

let () =
  register_test ~title:"Test allocation across multiple delegates" @@ fun () ->
  let open Lwt_result_wrap_syntax in
  let* b, (d1, d2, d3) =
    Context.init3
      ~consensus_threshold_size:0
      ~cost_per_byte:Tez.zero
      ~issuance_weights:
        {
          Default_parameters.constants_test.issuance_weights with
          base_total_issued_per_minute = Tez.zero;
        }
      ()
  in
  let delegates = [d1; d2; d3] in
  (* Set staking parameters for all delegates *)
  let limit_of_staking_over_baking_millionth =
    Q.mul (Q.of_int 5) (Q.of_int 1_000_000) |> Q.to_int
  in
  let edge_of_baking_over_staking_billionth =
    Q.mul Q.one (Q.of_int 1_000_000_000) |> Q.to_int
  in
  let set_params_parameters =
    Script.lazy_expr
      (Expr.from_string
         (Printf.sprintf
            "Pair %d (Pair %d Unit)"
            limit_of_staking_over_baking_millionth
            edge_of_baking_over_staking_billionth))
  in
  let* b =
    List.fold_left_es
      (fun b d ->
        let* op =
          Op.transaction
            ~force_reveal:true
            ~entrypoint:Entrypoint.set_delegate_parameters
            ~parameters:set_params_parameters
            ~fee:Tez.zero
            (B b)
            d
            d
            Tez.zero
        in
        Block.bake ~operation:op b)
      b
      delegates
  in
  (* Wait for staking parameters to activate *)
  let* b =
    Block.bake_until_n_cycle_end
      (Default_parameters.constants_test.delegate_parameters_activation_delay
     + 1)
      b
  in
  (* Register all delegates with CLST (ratio = 20%) *)
  let clst_ratio = 200_000_000l in
  let clst_edge = 50_000l in
  let* b, clst_params =
    register_delegate_and_bake
      ~edge_of_clst_staking_over_baking_millionth:clst_edge
      ~ratio_of_clst_staking_over_direct_staking_billionth:clst_ratio
      b
      d1
  in
  let* b =
    List.fold_left_es
      (fun b d ->
        let* b, _params =
          register_delegate_and_bake
            ~edge_of_clst_staking_over_baking_millionth:clst_edge
            ~ratio_of_clst_staking_over_direct_staking_billionth:clst_ratio
            b
            d
        in
        return b)
      b
      [d2; d3]
  in
  (* Deposit an amount that exceeds 2 caps but not 3.
     Each delegate has ~200k tez own_frozen (default bootstrap balance ~4M).
     cap per delegate ~ 200k * 5 * 0.2 = 200k tez.
     Deposit 500k tez: enough for 2.5 delegates — first two get full cap,
     last one gets the remainder (~100k). *)
  let deposit_mutez = 500_000_000_000L in
  let* sender, b =
    create_funded_account ~funder:d1 ~amount_mutez:deposit_mutez b
  in
  let* deposit_tx =
    Op.clst_deposit
      ~force_reveal:true
      (Context.B b)
      sender
      (Tez.of_mutez_exn deposit_mutez)
  in
  let* b = Block.bake ~operation:deposit_tx b in
  let* total_before = total_amount_of_tez (B b) in
  let pkhs = List.map pkh_of_contract delegates in
  (* Bake until CLST params activate *)
  let first_pkh = pkh_of_contract d1 in
  let* activation_cycle =
    check_pending_parameters_and_return_next_activation_cycle
      ~loc:__LOC__
      b
      first_pkh
      [Clst_delegates_parameters_repr.Update clst_params]
  in
  let activation_cycle =
    Option.value_f ~default:(fun _ -> assert false) activation_cycle
  in
  let* b = Block.bake_until_cycle activation_cycle b in
  let* b = Block.bake_until_cycle_end b in
  (* Check: total_amount_of_tez is preserved *)
  let* total_after = total_amount_of_tez (B b) in
  let* () = Assert.equal_tez ~loc:__LOC__ total_before total_after in
  (* Check: all delegates received some CLST allocation *)
  let* allocs = List.map_es (fun pkh -> clst_allocated_tez (B b) pkh) pkhs in
  let* () =
    List.iter_es
      (fun alloc -> Assert.is_true ~loc:__LOC__ Tez.(alloc > zero))
      allocs
  in
  (* Sort delegates by pkh order (same as allocation order) *)
  let sorted =
    List.combine_drop pkhs allocs
    |> List.sort (fun (pkh1, _) (pkh2, _) ->
           Signature.Public_key_hash.compare pkh1 pkh2)
    |> List.map snd
  in
  let last_alloc = List.nth sorted 2 |> Option.value ~default:Tez.zero in
  let first_alloc = List.nth sorted 0 |> Option.value ~default:Tez.zero in
  (* The last delegate in allocation order received strictly less *)
  Assert.is_true ~loc:__LOC__ Tez.(last_alloc < first_alloc)

(* --- Rewards distribution tests --- *)

module Proto_Nonce = Tezos_alpha_test_helpers.Nonce

(* Bake a single block that includes an attestation for the previous block
   and any pending nonce revelations, so the baker gets full participation
   credit and keeps nonces revealed. *)
let bake_with_attestation_and_revelations ?policy ?(pending_nonces = [])
    ?(attesters = []) b =
  let open Lwt_result_wrap_syntax in
  let* atts =
    match attesters with
    | [] ->
        let* att = Op.attestation b in
        return [att]
    | pkhs -> List.map_es (fun pkh -> Op.attestation ~manager_pkh:pkh b) pkhs
  in
  let nonce_ops =
    List.filter_map
      (fun (level, nonce_hash) ->
        match Proto_Nonce.get nonce_hash with
        | Some nonce -> Some (Op.seed_nonce_revelation (B b) level nonce)
        | None -> None)
      pending_nonces
  in
  Block.bake ?policy ~operations:(atts @ nonce_ops) b

(* Extract the nonce commitment from a baked block, if any. *)
let get_committed_nonce (b : Block.t) =
  match b.header.protocol_data.contents.seed_nonce_hash with
  | Some hash ->
      let level = b.header.shell.level in
      Some (Raw_level.of_int32_exn level, hash)
  | None -> None

(* Bake blocks with attestations and nonce revelations until the end
   of the current cycle.  Collects nonce commitments and reveals them
   within the nonce_revelation_threshold window of the next cycle. *)
let bake_until_cycle_end_with_attestations ?prev_nonces ?(attesters = []) b =
  let open Lwt_result_wrap_syntax in
  let current_cycle = Block.current_cycle b in
  let pending = Option.value ~default:[] prev_nonces in
  let rec loop b pending committed =
    (* Include pending nonce revelations in the first few blocks *)
    let* b =
      bake_with_attestation_and_revelations ~attesters ~pending_nonces:pending b
    in
    (* Collect any nonce committed in this block *)
    let committed =
      match get_committed_nonce b with
      | Some entry -> entry :: committed
      | None -> committed
    in
    if Cycle.(Block.current_cycle b > current_cycle) then return (b, committed)
    else loop b [] committed
  in
  loop b pending []

(* Bake blocks with attestations until reaching the given cycle. *)
let bake_until_cycle_with_attestations ?(attesters = []) cycle b =
  let open Lwt_result_wrap_syntax in
  let rec loop b nonces =
    if Cycle.(Block.current_cycle b >= cycle) then return (b, nonces)
    else
      let* b, nonces' =
        bake_until_cycle_end_with_attestations ~attesters ~prev_nonces:nonces b
      in
      loop b nonces'
  in
  loop b []

let () =
  register_test ~title:"Test CLST rewards basic" @@ fun () ->
  let open Lwt_result_wrap_syntax in
  let deposit_mutez = 100_000_000L in
  let edge = 100_000l in
  let* b, _delegate, delegate_pkh, activation_cycle =
    setup_delegate_with_clst_deposit
      ~base_total_issued_per_minute:
        Default_parameters.constants_test.issuance_weights
          .base_total_issued_per_minute
      ~edge_of_clst_staking_over_baking_millionth:edge
      ~deposit_mutez
      ()
  in
  (* Bake until activation — triggers first rebalance, allocates CLST.
     Use attestations and nonce revelations so the delegate gets full
     participation credit. *)
  let* b, nonces = bake_until_cycle_with_attestations activation_cycle b in
  let* alloc = clst_allocated_tez (B b) delegate_pkh in
  let* () = Assert.is_true ~loc:__LOC__ Tez.(alloc > zero) in
  (* Record CLST deposits balance before the reward cycle *)
  let* deposits_before = total_amount_of_tez (B b) in
  (* Bake one full cycle with attestations — rewards distributed at cycle end *)
  let* b, _nonces =
    bake_until_cycle_end_with_attestations ~prev_nonces:nonces b
  in
  (* CLST deposits balance should have increased (staker share credited) *)
  let* deposits_after = total_amount_of_tez (B b) in
  Assert.is_true ~loc:__LOC__ Tez.(deposits_after > deposits_before)

let () =
  register_test ~title:"Test CLST rewards edge zero" @@ fun () ->
  let open Lwt_result_wrap_syntax in
  let deposit_mutez = 100_000_000L in
  (* Edge = 0: all CLST rewards go to the pool, none to the delegate *)
  let* b, _delegate, delegate_pkh, activation_cycle =
    setup_delegate_with_clst_deposit
      ~base_total_issued_per_minute:
        Default_parameters.constants_test.issuance_weights
          .base_total_issued_per_minute
      ~edge_of_clst_staking_over_baking_millionth:0l
      ~deposit_mutez
      ()
  in
  let* b, nonces = bake_until_cycle_with_attestations activation_cycle b in
  let* alloc = clst_allocated_tez (B b) delegate_pkh in
  let* () = Assert.is_true ~loc:__LOC__ Tez.(alloc > zero) in
  let* deposits_before = total_amount_of_tez (B b) in
  let* b, _nonces =
    bake_until_cycle_end_with_attestations ~prev_nonces:nonces b
  in
  let* deposits_after = total_amount_of_tez (B b) in
  (* With edge=0, the full CLST staker share goes to the pool *)
  Assert.is_true ~loc:__LOC__ Tez.(deposits_after > deposits_before)

let () =
  register_test ~title:"Test CLST rewards edge full" @@ fun () ->
  let open Lwt_result_wrap_syntax in
  let deposit_mutez = 100_000_000L in
  (* Edge = 1_000_000 (100%): all CLST rewards go to delegate, none to pool *)
  let* b, _delegate, delegate_pkh, activation_cycle =
    setup_delegate_with_clst_deposit
      ~base_total_issued_per_minute:
        Default_parameters.constants_test.issuance_weights
          .base_total_issued_per_minute
      ~edge_of_clst_staking_over_baking_millionth:1_000_000l
      ~deposit_mutez
      ()
  in
  let* b, nonces = bake_until_cycle_with_attestations activation_cycle b in
  let* alloc = clst_allocated_tez (B b) delegate_pkh in
  let* () = Assert.is_true ~loc:__LOC__ Tez.(alloc > zero) in
  let* deposits_before = total_amount_of_tez (B b) in
  let* b, _nonces =
    bake_until_cycle_end_with_attestations ~prev_nonces:nonces b
  in
  let* deposits_after = total_amount_of_tez (B b) in
  (* With edge=100%, staker_share=0 so pool balance doesn't change *)
  Assert.equal_tez ~loc:__LOC__ deposits_before deposits_after

let () =
  register_test ~title:"Test CLST rewards multiple delegates" @@ fun () ->
  let open Lwt_result_wrap_syntax in
  (* Two delegates with the same edge but potentially different CLST
     allocations (depending on their frozen deposits).  Both attest every
     block so both earn full participation rewards. *)
  let* b, (d1, d2) =
    Context.init2
      ~consensus_threshold_size:0
      ~cost_per_byte:Tez.zero
      ~issuance_weights:
        {
          Default_parameters.constants_test.issuance_weights with
          base_total_issued_per_minute =
            Default_parameters.constants_test.issuance_weights
              .base_total_issued_per_minute;
        }
      ()
  in
  let pkh1 = pkh_of_contract d1 in
  let pkh2 = pkh_of_contract d2 in
  let attesters = [pkh1; pkh2] in
  (* Set staking parameters for both delegates *)
  let limit_of_staking_over_baking_millionth =
    Q.mul (Q.of_int 5) (Q.of_int 1_000_000) |> Q.to_int
  in
  let edge_of_baking_over_staking_billionth =
    Q.mul Q.one (Q.of_int 1_000_000_000) |> Q.to_int
  in
  let set_params_parameters =
    Script.lazy_expr
      (Expr.from_string
         (Printf.sprintf
            "Pair %d (Pair %d Unit)"
            limit_of_staking_over_baking_millionth
            edge_of_baking_over_staking_billionth))
  in
  let* b =
    List.fold_left_es
      (fun b d ->
        let* op =
          Op.transaction
            ~force_reveal:true
            ~entrypoint:Entrypoint.set_delegate_parameters
            ~parameters:set_params_parameters
            ~fee:Tez.zero
            (B b)
            d
            d
            Tez.zero
        in
        Block.bake ~operation:op b)
      b
      [d1; d2]
  in
  (* Wait for staking parameters to activate *)
  let* b =
    Block.bake_until_n_cycle_end
      (Default_parameters.constants_test.delegate_parameters_activation_delay
     + 1)
      b
  in
  (* Register both delegates with CLST — same edge (10%) *)
  let clst_edge = 100_000l in
  let clst_ratio = 200_000_000l in
  let* b, clst_params =
    register_delegate_and_bake
      ~edge_of_clst_staking_over_baking_millionth:clst_edge
      ~ratio_of_clst_staking_over_direct_staking_billionth:clst_ratio
      b
      d1
  in
  let* b, _params2 =
    register_delegate_and_bake
      ~edge_of_clst_staking_over_baking_millionth:clst_edge
      ~ratio_of_clst_staking_over_direct_staking_billionth:clst_ratio
      b
      d2
  in
  (* Deposit enough tez for BOTH delegates to get allocation.
     Each delegate's cap ~ own_frozen * limit * ratio = ~200k * 5 * 0.2 = 200k.
     Rebalance is greedy in pkh order, so the first delegate may consume
     all available tez if deposit is too small. Use 500k to cover both. *)
  let deposit_mutez = 500_000_000_000L in
  let* sender, b =
    create_funded_account ~funder:d1 ~amount_mutez:deposit_mutez b
  in
  let* deposit_tx =
    Op.clst_deposit
      ~force_reveal:true
      (Context.B b)
      sender
      (Tez.of_mutez_exn deposit_mutez)
  in
  let* b = Block.bake ~operation:deposit_tx b in
  (* Bake until CLST params activate *)
  let* activation_cycle =
    check_pending_parameters_and_return_next_activation_cycle
      ~loc:__LOC__
      b
      pkh1
      [Clst_delegates_parameters_repr.Update clst_params]
  in
  let activation_cycle =
    Option.value_f ~default:(fun _ -> assert false) activation_cycle
  in
  (* Bake until activation cycle — triggers first rebalance, allocates CLST.
     Use plain baking (no attestations needed for allocation). *)
  let* b = Block.bake_until_cycle activation_cycle b in
  let* b = Block.bake_until_cycle_end b in
  (* Verify both got allocations *)
  let* alloc1 = clst_allocated_tez (B b) pkh1 in
  let* alloc2 = clst_allocated_tez (B b) pkh2 in
  let* () = Assert.is_true ~loc:__LOC__ Tez.(alloc1 > zero) in
  let* () = Assert.is_true ~loc:__LOC__ Tez.(alloc2 > zero) in
  (* Bake one block to enable attestations on it *)
  let* b = Block.bake b in
  (* Record CLST deposits before the reward cycle *)
  let* deposits_before = total_amount_of_tez (B b) in
  (* Bake one full cycle with both delegates attesting *)
  let* b, nonces = bake_until_cycle_end_with_attestations ~attesters b in
  (* Bake one more cycle to reveal nonces from the previous one *)
  let* b, _nonces =
    bake_until_cycle_end_with_attestations ~attesters ~prev_nonces:nonces b
  in
  (* CLST deposits balance should have increased (staker shares from both) *)
  let* deposits_after = total_amount_of_tez (B b) in
  Assert.is_true ~loc:__LOC__ Tez.(deposits_after > deposits_before)

let () =
  register_test ~title:"Test CLST rewards no allocation" @@ fun () ->
  let open Lwt_result_wrap_syntax in
  (* Delegate with no CLST registration — rewards are unaffected *)
  let* b, delegate =
    Context.init1
      ~consensus_threshold_size:0
      ~cost_per_byte:Tez.zero
      ~issuance_weights:
        {
          Default_parameters.constants_test.issuance_weights with
          base_total_issued_per_minute =
            Default_parameters.constants_test.issuance_weights
              .base_total_issued_per_minute;
        }
      ()
  in
  let delegate_pkh = pkh_of_contract delegate in
  (* Bake one block before starting attestation loop *)
  let* b = Block.bake b in
  (* No CLST deposit, no registration — just bake a few cycles *)
  let* b, nonces =
    bake_until_cycle_with_attestations (Cycle.add (Block.current_cycle b) 3) b
  in
  (* CLST allocation should be zero *)
  let* alloc = clst_allocated_tez (B b) delegate_pkh in
  let* () = Assert.equal_tez ~loc:__LOC__ Tez.zero alloc in
  (* Delegate should still earn rewards (frozen deposits increase) *)
  let* frozen_before =
    Context.Delegate.current_frozen_deposits (B b) delegate_pkh
  in
  let* b, _nonces =
    bake_until_cycle_end_with_attestations ~prev_nonces:nonces b
  in
  let* frozen_after =
    Context.Delegate.current_frozen_deposits (B b) delegate_pkh
  in
  (* Frozen deposits increased (regular attesting rewards) *)
  Assert.is_true ~loc:__LOC__ Tez.(frozen_after > frozen_before)
