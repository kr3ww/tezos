(*****************************************************************************)
(*                                                                           *)
(* SPDX-License-Identifier: MIT                                              *)
(* Copyright (c) 2025 Nomadic Labs, <contact@nomadic-labs.com>               *)
(*                                                                           *)
(*****************************************************************************)

(** Model-implementation conformance tests for the CLST contract.

    Each scenario describes the outcome predicted by the abstract Rocq model
    (from src/proto_alpha/lib_protocol/test/formal/clst/), then verifies that
    the proto_alpha implementation produces an identical state.

    SCOPE — operations covered here:
      - Deposit (first deposit, 1:1 rate; variable R deferred to Phase J)
      - FA2.1 transfer (allowance-aware)
      - Approve + delegated transfer
      - UpdateOperator + infinite-operator transfer
      - ExportTicket → ImportTicket atomic round-trip
      - Delegate operations (register / update_params / unregister — all no-ops
        on token state)

    DEFERRED (Phase J — not yet implemented in proto_alpha):
      - Variable exchange rate (R = L/S)
      - Staking rewards (L += delta)
      - Slashing (L -= p*L, F[k] -= p*F[k])
      - Redeem / finalize / release (frozen/finalizable accounting) *)

open Protocol
open Alpha_context
open Lwt_result_wrap_syntax

(** ================================================================= *)
(** Helpers                                                            *)
(** ================================================================= *)

let register_test ~title f =
  Tezt_helpers.register_test_es
    ~__FILE__
    ~file_tags:["clst"; "conformance"]
    ~title:("CLST conformance: " ^ title)
    f

(** Read a CLST ledger balance as mutez (Int64). *)
let clst_balance_int64 b contract =
  let* bal = Plugin.Contract_services.clst_balance Block.rpc_ctxt b contract in
  let v =
    WithExceptions.Option.get ~loc:__LOC__ (Script_int.to_int64 bal)
  in
  return v

(** Read the total CLST token supply as Int64. *)
let total_supply_int64 b =
  let* sup = Plugin.Contract_services.clst_total_supply Block.rpc_ctxt b in
  let v =
    WithExceptions.Option.get ~loc:__LOC__ (Script_int.to_int64 sup)
  in
  return v

(** Read the active pool_tez (CLST deposits balance) in mutez. *)
let pool_tez_int64 b =
  let* tez = Plugin.Contract_services.clst_total_amount_of_tez Block.rpc_ctxt b in
  return (Tez.to_mutez tez)

(** Assert that the implementation state matches model-predicted values. *)
let check_state ~loc ~accounts ~expected_balances ~expected_total_supply
    ~expected_pool_tez b =
  (* Check per-account balances. *)
  let pairs = Stdlib.List.map2 (fun c e -> (c, e)) accounts expected_balances in
  let* () =
    List.fold_left_es
      (fun () (contract, expected) ->
        let* actual = clst_balance_int64 b contract in
        Assert.equal_int64 ~loc expected actual)
      ()
      pairs
  in
  (* Check total supply. *)
  let* actual_supply = total_supply_int64 b in
  let* () = Assert.equal_int64 ~loc expected_total_supply actual_supply in
  (* Check pool_tez. *)
  let* actual_pool = pool_tez_int64 b in
  Assert.equal_int64 ~loc expected_pool_tez actual_pool

(** Get CLST contract hash. *)
let get_clst_hash b =
  let* alpha_ctxt = Context.get_alpha_ctxt (Context.B b) in
  let*@ hash = Contract.get_clst_contract_hash alpha_ctxt in
  return hash

(** Create a funded implicit account. *)
let create_funded_account ~funder ~amount_mutez b =
  let open Lwt_result_syntax in
  let account = Account.new_account () in
  let pkh = account.pkh in
  let contract = Contract.Implicit pkh in
  let* fund_op =
    Op.transaction
      ~fee:Tez.zero
      (Context.B b)
      funder
      contract
      (Tez.of_mutez_exn amount_mutez)
  in
  let* b = Block.bake ~operation:fund_op b in
  return (contract, b)

(** ================================================================= *)
(** C1. Deposit conformance (first deposit, 1:1 rate)                 *)
(** ================================================================= *)

(** Model prediction:
    - tokens_minted = Δ (because S = 0 or L = 0 at first deposit)
    - balance(Alice) += Δ,  total_supply += Δ,  pool_tez += Δ
    Implementation must agree. *)
let () =
  register_test ~title:"[conformance] C1: deposit (1:1) matches model" @@ fun () ->
  let* b, alice = Context.init1 ~consensus_threshold_size:0 () in
  let deposit_mutez = 100_000_000L in
  let* deposit_op =
    Op.clst_deposit
      ~force_reveal:true
      ~fee:Tez.zero
      (Context.B b)
      alice
      (Tez.of_mutez_exn deposit_mutez)
  in
  let* b = Block.bake ~operation:deposit_op b in
  (* Model prediction: balance_alice = 100M, supply = 100M, pool = 100M *)
  check_state
    ~loc:__LOC__
    ~accounts:[alice]
    ~expected_balances:[deposit_mutez]
    ~expected_total_supply:deposit_mutez
    ~expected_pool_tez:deposit_mutez
    b

(** ================================================================= *)
(** C2. FA2.1 self-transfer and third-party transfer                  *)
(** ================================================================= *)

(** Model prediction for transfer of T tokens from Alice to Bob:
    - balance(Alice) -= T,  balance(Bob) += T
    - total_supply unchanged,  pool_tez unchanged *)
let () =
  register_test ~title:"[conformance] C2: FA2.1 transfer matches model" @@ fun () ->
  let* b, (alice, bob) = Context.init2 ~consensus_threshold_size:0 () in
  let deposit_mutez = 100_000_000L in
  let transfer_amt = 30_000_000L in
  (* Alice deposits 100M → 100M tokens *)
  let* deposit_op =
    Op.clst_deposit
      ~force_reveal:true
      ~fee:Tez.zero
      (Context.B b)
      alice
      (Tez.of_mutez_exn deposit_mutez)
  in
  let* b = Block.bake ~operation:deposit_op b in
  (* Alice transfers 30M tokens to Bob *)
  let* transfer_op =
    Op.clst_transfer
      ~fee:Tez.zero
      (Context.B b)
      ~sender:alice
      [(alice, [(bob, transfer_amt)])]
  in
  let* b = Block.bake ~operation:transfer_op b in
  (* Model prediction:
     balance_alice = 100M - 30M = 70M
     balance_bob   = 30M
     total_supply  = 100M (unchanged)
     pool_tez      = 100M (unchanged) *)
  check_state
    ~loc:__LOC__
    ~accounts:[alice; bob]
    ~expected_balances:
      [Int64.sub deposit_mutez transfer_amt; transfer_amt]
    ~expected_total_supply:deposit_mutez
    ~expected_pool_tez:deposit_mutez
    b

(** ================================================================= *)
(** C3. Approve + delegated transfer                                   *)
(** ================================================================= *)

(** Model prediction:
    - Approve(alice, charlie, 50M): finite allowance set
    - Transfer(sender=charlie, from=alice, to=bob, 50M): allowance consumed
    - balance(alice) -= 50M,  balance(bob) += 50M
    - total_supply and pool_tez unchanged *)
let () =
  register_test
    ~title:"[conformance] C3: approve then delegated transfer matches model"
  @@ fun () ->
  let* b, funder = Context.init1 ~consensus_threshold_size:0 () in
  let initial_mutez = 500_000_000L in
  let* alice, b =
    create_funded_account ~funder ~amount_mutez:initial_mutez b
  in
  let* bob, b =
    create_funded_account ~funder ~amount_mutez:initial_mutez b
  in
  let* charlie, b =
    create_funded_account ~funder ~amount_mutez:initial_mutez b
  in
  let deposit_mutez = 100_000_000L in
  let allowance_amt = 50_000_000L in
  (* Alice deposits 100M *)
  let* deposit_op =
    Op.clst_deposit
      ~force_reveal:true
      ~fee:Tez.zero
      (Context.B b)
      alice
      (Tez.of_mutez_exn deposit_mutez)
  in
  let* b = Block.bake ~operation:deposit_op b in
  (* Alice approves Charlie for 50M (finite allowance, increase; positive = increase) *)
  let* approve_op =
    Op.clst_approve
      ~force_reveal:true
      ~fee:Tez.zero
      (Context.B b)
      ~sender:alice
      [(alice, charlie, 50_000_000L)]
  in
  let* b = Block.bake ~operation:approve_op b in
  (* Charlie transfers 50M from Alice to Bob *)
  let* transfer_op =
    Op.clst_transfer
      ~force_reveal:true
      ~fee:Tez.zero
      (Context.B b)
      ~sender:charlie
      [(alice, [(bob, allowance_amt)])]
  in
  let* b = Block.bake ~operation:transfer_op b in
  (* Model prediction:
     balance_alice   = 100M - 50M = 50M
     balance_bob     = 50M
     balance_charlie = 0
     total_supply    = 100M
     pool_tez        = 100M *)
  check_state
    ~loc:__LOC__
    ~accounts:[alice; bob; charlie]
    ~expected_balances:
      [Int64.sub deposit_mutez allowance_amt; allowance_amt; 0L]
    ~expected_total_supply:deposit_mutez
    ~expected_pool_tez:deposit_mutez
    b

(** ================================================================= *)
(** C4. UpdateOperator + infinite-operator transfer                    *)
(** ================================================================= *)

(** Model prediction:
    - UpdateOperator(alice, add charlie): charlie becomes infinite operator
    - Transfer(sender=charlie, from=alice, to=bob, T): succeeds, no allowance consumed
    - balance(alice) -= T,  balance(bob) += T *)
let () =
  register_test
    ~title:"[conformance] C4: update_operator then operator transfer matches model"
  @@ fun () ->
  let* b, funder = Context.init1 ~consensus_threshold_size:0 () in
  let initial_mutez = 500_000_000L in
  let* alice, b =
    create_funded_account ~funder ~amount_mutez:initial_mutez b
  in
  let* bob, b =
    create_funded_account ~funder ~amount_mutez:initial_mutez b
  in
  let* charlie, b =
    create_funded_account ~funder ~amount_mutez:initial_mutez b
  in
  let deposit_mutez = 100_000_000L in
  let transfer_amt = 40_000_000L in
  let* deposit_op =
    Op.clst_deposit
      ~force_reveal:true
      ~fee:Tez.zero
      (Context.B b)
      alice
      (Tez.of_mutez_exn deposit_mutez)
  in
  let* b = Block.bake ~operation:deposit_op b in
  (* Alice adds Charlie as infinite operator *)
  let* update_op =
    Op.clst_update_operator
      ~force_reveal:true
      ~fee:Tez.zero
      (Context.B b)
      ~sender:alice
      [(alice, charlie, `Add)]
  in
  let* b = Block.bake ~operation:update_op b in
  (* Charlie transfers 40M from Alice to Bob with no prior allowance limit *)
  let* transfer_op =
    Op.clst_transfer
      ~force_reveal:true
      ~fee:Tez.zero
      (Context.B b)
      ~sender:charlie
      [(alice, [(bob, transfer_amt)])]
  in
  let* b = Block.bake ~operation:transfer_op b in
  (* Model prediction:
     balance_alice   = 100M - 40M = 60M
     balance_bob     = 40M
     total_supply    = 100M
     pool_tez        = 100M *)
  check_state
    ~loc:__LOC__
    ~accounts:[alice; bob]
    ~expected_balances:
      [Int64.sub deposit_mutez transfer_amt; transfer_amt]
    ~expected_total_supply:deposit_mutez
    ~expected_pool_tez:deposit_mutez
    b

(** ================================================================= *)
(** C5. ExportTicket → ImportTicket atomic round-trip                  *)
(** ================================================================= *)

(** When export_ticket is called with destination = %import_ticket the
    tokens are burned from the ledger, packaged as a Tezos ticket, and
    immediately re-credited to a destination address.  Net effect:

    Model prediction:
    - balance(alice) -= X
    - balance(bob)   += X
    - total_supply unchanged  (ledger_sum + outstanding_tickets = total_supply
      is preserved since ticket is created and consumed in same block)
    - pool_tez unchanged *)
let () =
  register_test
    ~title:"[conformance] C5: export_ticket → import_ticket round-trip matches model"
  @@ fun () ->
  let* b, (alice, bob) = Context.init2 ~consensus_threshold_size:0 () in
  let deposit_mutez = 100_000_000L in
  let export_amt = 35_000_000L in
  let* deposit_op =
    Op.clst_deposit
      ~force_reveal:true
      ~fee:Tez.zero
      (Context.B b)
      alice
      (Tez.of_mutez_exn deposit_mutez)
  in
  let* b = Block.bake ~operation:deposit_op b in
  (* Get CLST contract address for the import_ticket destination *)
  let* clst_hash = get_clst_hash b in
  let clst_import_ticket_entrypoint =
    Contract.to_b58check (Contract.Originated clst_hash) ^ "%import_ticket"
  in
  (* Alice exports 35M tokens → ticket → immediately imported to Bob *)
  let* export_op =
    Op.clst_export_ticket
      ~destination_contract:(Some clst_import_ticket_entrypoint)
      ~fee:Tez.zero
      (Context.B b)
      ~sender:alice
      [(bob, [(alice, export_amt)])]
  in
  let* b = Block.bake ~operation:export_op b in
  (* Model prediction:
     balance_alice  = 100M - 35M = 65M
     balance_bob    = 35M
     total_supply   = 100M (unchanged — ticket was created and consumed atomically)
     pool_tez       = 100M (unchanged) *)
  check_state
    ~loc:__LOC__
    ~accounts:[alice; bob]
    ~expected_balances:
      [Int64.sub deposit_mutez export_amt; export_amt]
    ~expected_total_supply:deposit_mutez
    ~expected_pool_tez:deposit_mutez
    b

(** ================================================================= *)
(** C6. Delegate operations are no-ops on token state                  *)
(** ================================================================= *)

(** Model prediction: register_delegate / update_delegate_parameters /
    unregister_delegate do not modify any token-ledger field.
    All balances, total_supply, and pool_tez are identical before and after. *)
let () =
  register_test
    ~title:"[conformance] C6: delegate ops are no-ops on token state"
  @@ fun () ->
  (* Delegate operations require a baker.  Context.init1 provides a bootstrap
     baker, which satisfies the protocol's baker-only guard. *)
  let* b, baker = Context.init1 ~consensus_threshold_size:0 () in
  let deposit_mutez = 100_000_000L in
  (* Baker deposits some tokens first so we can verify state is preserved *)
  let* deposit_op =
    Op.clst_deposit
      ~force_reveal:true
      ~fee:Tez.zero
      (Context.B b)
      baker
      (Tez.of_mutez_exn deposit_mutez)
  in
  let* b = Block.bake ~operation:deposit_op b in
  (* Snapshot before delegate ops *)
  let* bal_before = clst_balance_int64 b baker in
  let* sup_before = total_supply_int64 b in
  let* pool_before = pool_tez_int64 b in
  (* Baker registers, updates params, then unregisters.
     Use Clst_delegates_parameters_repr.make to get validated parameter values. *)
  let*?@ params1 =
    Clst_delegates_parameters_repr.make
      ~edge_of_clst_staking_over_baking_millionth:50_000l
      ~ratio_of_clst_staking_over_direct_staking_billionth:200_000_000l
  in
  let* register_op =
    Op.clst_register_delegate
      ~fee:Tez.zero
      (Context.B b)
      baker
      ~edge_of_clst_staking_over_baking_millionth:
        (Z.of_int32 params1.edge_of_clst_staking_over_baking_millionth)
      ~ratio_of_clst_staking_over_direct_staking_billionth:
        (Z.of_int32
           params1.ratio_of_clst_staking_over_direct_staking_billionth)
  in
  let* b = Block.bake ~operation:register_op b in
  let*?@ params2 =
    Clst_delegates_parameters_repr.make
      ~edge_of_clst_staking_over_baking_millionth:60_000l
      ~ratio_of_clst_staking_over_direct_staking_billionth:100_000_000l
  in
  let* update_op =
    Op.clst_update_delegate_parameters
      ~fee:Tez.zero
      (Context.B b)
      baker
      ~edge_of_clst_staking_over_baking_millionth:
        (Z.of_int32 params2.edge_of_clst_staking_over_baking_millionth)
      ~ratio_of_clst_staking_over_direct_staking_billionth:
        (Z.of_int32
           params2.ratio_of_clst_staking_over_direct_staking_billionth)
  in
  let* b = Block.bake ~operation:update_op b in
  let* unregister_op =
    Op.clst_unregister_delegate ~fee:Tez.zero (Context.B b) baker
  in
  let* b = Block.bake ~operation:unregister_op b in
  (* Model prediction: all token-state fields unchanged *)
  let* bal_after = clst_balance_int64 b baker in
  let* sup_after = total_supply_int64 b in
  let* pool_after = pool_tez_int64 b in
  let* () = Assert.equal_int64 ~loc:__LOC__ bal_before bal_after in
  let* () = Assert.equal_int64 ~loc:__LOC__ sup_before sup_after in
  Assert.equal_int64 ~loc:__LOC__ pool_before pool_after

(** ================================================================= *)
(** C7. Conservation invariant: total_supply = ledger_sum + tickets   *)
(** ================================================================= *)

(** Verify that after a sequence of operations the Rocq-proved conservation
    invariant holds in the implementation.  We compute ledger_sum by summing
    all known per-account balances; tickets = total_supply - ledger_sum. *)
let () =
  register_test
    ~title:"[conformance] C7: conservation (total_supply = ledger_sum + tickets)"
  @@ fun () ->
  let* b, funder = Context.init1 ~consensus_threshold_size:0 () in
  let initial_mutez = 500_000_000L in
  let* alice, b =
    create_funded_account ~funder ~amount_mutez:initial_mutez b
  in
  let* bob, b =
    create_funded_account ~funder ~amount_mutez:initial_mutez b
  in
  (* Alice deposits 100M *)
  let* b =
    let* op =
      Op.clst_deposit
        ~force_reveal:true
        ~fee:Tez.zero
        (Context.B b)
        alice
        (Tez.of_mutez_exn 100_000_000L)
    in
    Block.bake ~operation:op b
  in
  (* Alice transfers 30M to Bob *)
  let* b =
    let* op =
      Op.clst_transfer
        ~fee:Tez.zero
        (Context.B b)
        ~sender:alice
        [(alice, [(bob, 30_000_000L)])]
    in
    Block.bake ~operation:op b
  in
  (* Get CLST hash for import_ticket endpoint *)
  let* clst_hash = get_clst_hash b in
  let clst_import_ep =
    Contract.to_b58check (Contract.Originated clst_hash) ^ "%import_ticket"
  in
  (* Alice exports 10M tokens → re-imports to Bob *)
  let* b =
    let* op =
      Op.clst_export_ticket
        ~destination_contract:(Some clst_import_ep)
        ~fee:Tez.zero
        (Context.B b)
        ~sender:alice
        [(bob, [(alice, 10_000_000L)])]
    in
    Block.bake ~operation:op b
  in
  (* Read state *)
  let* bal_alice = clst_balance_int64 b alice in
  let* bal_bob   = clst_balance_int64 b bob in
  let* supply    = total_supply_int64 b in
  (* ticket_balance = supply - (bal_alice + bal_bob) — from conservation *)
  let ledger_sum = Int64.add bal_alice bal_bob in
  let implied_tickets = Int64.sub supply ledger_sum in
  (* For operations not involving external ticket holders, implied_tickets = 0 *)
  let* () = Assert.equal_int64 ~loc:__LOC__ 0L implied_tickets in
  (* Also verify using direct ticket balance queries *)
  let* tb_alice = Plugin.Contract_services.clst_ticket_balance Block.rpc_ctxt b alice in
  let* tb_bob   = Plugin.Contract_services.clst_ticket_balance Block.rpc_ctxt b bob in
  let total_tickets = Int64.add (Z.to_int64 tb_alice) (Z.to_int64 tb_bob) in
  let* () = Assert.equal_int64 ~loc:__LOC__ 0L total_tickets in
  return_unit
