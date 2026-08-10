(*****************************************************************************)
(*                                                                           *)
(* SPDX-License-Identifier: MIT                                              *)
(* Copyright (c) 2026 Nomadic Labs, <contact@nomadic-labs.com>               *)
(*                                                                           *)
(*****************************************************************************)

(** Testing
    -------
    Component:    Protocol (CLST) / formal spec
    Invocation:   dune exec src/proto_alpha/lib_protocol/test/integration/main.exe \
                  -- --file test_clst_conformance.ml
    Subject:      Conformance of the CLST contract with the Rocq formal model.

    Each test encodes one of the ground-term examples from
    src/proto_alpha/lib_protocol/test/formal/clst/theories/CLSTConsistency.v
    and verifies that the CLST contract produces the same balance/supply
    outcome as the extracted OCaml model predicts.

    All amounts are in mutez; the exchange rate is fixed at 1 throughout
    these tests.

    Formal model predictions (CLSTConsistency / CLSTTypes):

      C1  Deposit creates balance       — ex_deposit_ok
      C2  Deposit zero amount fails     — ex_deposit_neg (non-positive guard)
      C3  Redeem decreases balance      — ex_redeem_ok
      C4  Redeem insufficient fails     — ex_redeem_insufficient
      C5  Transfer shifts balances      — ex_transfer_ok
      C6  Transfer insufficient fails   — ex_transfer_insufficient
      C7  Finalize returns tez          — ex_finalize_ok + full cycle wait
*)

open Protocol
open Alpha_context
open Lwt_result_wrap_syntax

let register_test ~title =
  Tezt_helpers.register_test_es
    ~__FILE__
    ~file_tags:["clst"; "formal"]
    ~title:("CLST model conformance: " ^ title)

(* =========================================================================
   Helpers
   ========================================================================= *)

(** Read the CLST token balance of [account] in mutez. *)
let read_clst_balance b account =
  let* balance =
    Plugin.Contract_services.stez_balance Block.rpc_ctxt b account
  in
  return
    (Option.value_f ~default:(fun () -> assert false) (Script_int.to_int64 balance))

(** Read the CLST total token supply in mutez. *)
let read_clst_supply b =
  let* supply =
    Plugin.Contract_services.stez_total_supply Block.rpc_ctxt b
  in
  return
    (Option.value_f ~default:(fun () -> assert false) (Script_int.to_int64 supply))

(** Create a fresh funded account funded with [amount_mutez] from [funder]. *)
let funded_account ~funder ~amount_mutez b =
  let account = Account.new_account () in
  let contract = Contract.Implicit account.Account.pkh in
  let* op = Op.transaction (B b) funder contract (Tez.of_mutez_exn amount_mutez) in
  let* b = Block.bake ~operation:op b in
  return (contract, b)

(* =========================================================================
   C1 — Deposit creates CLST balance equal to the deposited amount
   Formal: do_deposit empty 1 100_000_000 =
     Some {cs_ledger=[(1,100_000_000)]; cs_supply=100_000_000; ...}
   ========================================================================= *)

let () =
  register_test ~title:"C1 deposit creates balance" @@ fun () ->
  let* b, funder = Context.init1 ~consensus_threshold_size:0 () in
  let deposit_mutez = 100_000_000L in
  let* account, b = funded_account ~funder ~amount_mutez:300_000_000L b in
  let* op =
    Op.clst_deposit
      ~force_reveal:true
      ~fee:Tez.zero
      (B b)
      account
      (Tez.of_mutez_exn deposit_mutez)
  in
  let* b = Block.bake ~operation:op b in
  (* Formal prediction: balance = 100_000_000, supply = 100_000_000 *)
  let* bal = read_clst_balance b account in
  let* sup = read_clst_supply b in
  let* () = Assert.equal_int64 ~loc:__LOC__ deposit_mutez bal in
  Assert.equal_int64 ~loc:__LOC__ deposit_mutez sup

(* =========================================================================
   C2 — Zero-amount deposit is rejected
   Formal: do_deposit s 1 0 = Some s  (zero is technically allowed, treated as
   no-op in the model), but the protocol enforces amount > 0 at the FA2 level.
   We verify the non-positive guard: depositing 0 tez must fail.
   ========================================================================= *)

let () =
  register_test ~title:"C2 zero deposit fails" @@ fun () ->
  let* b, sender = Context.init1 ~consensus_threshold_size:0 () in
  let* op =
    Op.clst_deposit (B b) sender (Tez.of_mutez_exn 0L)
  in
  let*! result = Block.bake ~operation:op b in
  match result with
  | Ok _ -> Test.fail "Zero deposit must be rejected"
  | Error _ -> return_unit

(* =========================================================================
   C3 — Redeem decreases balance and supply by the redeemed amount
   Formal:
     s := do_deposit empty 1 100_000_000 = {supply=100M; ledger=[(1,100M)]; ...}
     do_redeem s 1 30_000_000 5 =
       Some {supply=70M; ledger=[(1,70M)]; frozen=[(5,30M)]; ...}
   ========================================================================= *)

let () =
  register_test ~title:"C3 redeem decreases balance and supply" @@ fun () ->
  let* b, funder = Context.init1 ~consensus_threshold_size:0 () in
  let deposit_mutez = 100_000_000L in
  let redeem_mutez = 30_000_000L in
  let expected_bal = Int64.sub deposit_mutez redeem_mutez in (* 70_000_000L *)
  let* account, b = funded_account ~funder ~amount_mutez:300_000_000L b in
  (* T1 Deposit *)
  let* op =
    Op.clst_deposit
      ~force_reveal:true
      ~fee:Tez.zero
      (B b)
      account
      (Tez.of_mutez_exn deposit_mutez)
  in
  let* b = Block.bake ~operation:op b in
  (* T3 Redeem *)
  let* op = Op.clst_redeem ~fee:Tez.zero (B b) account redeem_mutez in
  let* b = Block.bake ~operation:op b in
  (* Formal prediction: balance = 70M, supply = 70M *)
  let* bal = read_clst_balance b account in
  let* sup = read_clst_supply b in
  let* () = Assert.equal_int64 ~loc:__LOC__ expected_bal bal in
  Assert.equal_int64 ~loc:__LOC__ expected_bal sup

(* =========================================================================
   C4 — Redeem with insufficient balance is rejected
   Formal: do_redeem empty 1 1 0 = None
   ========================================================================= *)

let () =
  register_test ~title:"C4 redeem insufficient balance fails" @@ fun () ->
  let* b, funder = Context.init1 ~consensus_threshold_size:0 () in
  let* account, b = funded_account ~funder ~amount_mutez:300_000_000L b in
  (* No deposit: account has 0 CLST; attempting to redeem 1 must fail *)
  let* op =
    Op.clst_redeem
      ~force_reveal:true
      ~fee:Tez.zero
      (B b)
      account
      1L
  in
  let*! result = Block.bake ~operation:op b in
  match result with
  | Ok _ -> Test.fail "Redeem with insufficient balance must be rejected"
  | Error _ -> return_unit

(* =========================================================================
   C5 — Transfer shifts balances between accounts; supply unchanged
   Formal:
     s := do_deposit empty 1 100_000_000 = {supply=100M; ledger=[(1,100M)]; ...}
     do_transfer s 1 2 30_000_000 =
       Some {supply=100M; ledger=[(2,30M);(1,70M)]; ...}
   ========================================================================= *)

let () =
  register_test ~title:"C5 transfer shifts balances, supply unchanged" @@ fun () ->
  let* b, (src, dst) = Context.init2 ~consensus_threshold_size:0 () in
  let deposit_mutez = 100_000_000L in
  let transfer_mutez = 30_000_000L in
  let expected_src = Int64.sub deposit_mutez transfer_mutez in (* 70M *)
  (* T1 Deposit into src *)
  let* op =
    Op.clst_deposit ~fee:Tez.zero (B b) src (Tez.of_mutez_exn deposit_mutez)
  in
  let* b = Block.bake ~operation:op b in
  let supply_before = deposit_mutez in
  (* FA2.1 Transfer src→dst *)
  let* op =
    Op.clst_transfer (B b) ~sender:src [(src, [(dst, transfer_mutez)])]
  in
  let* b = Block.bake ~operation:op b in
  let* src_bal = read_clst_balance b src in
  let* dst_bal = read_clst_balance b dst in
  let* sup = read_clst_supply b in
  let* () = Assert.equal_int64 ~loc:__LOC__ expected_src src_bal in
  let* () = Assert.equal_int64 ~loc:__LOC__ transfer_mutez dst_bal in
  Assert.equal_int64 ~loc:__LOC__ supply_before sup

(* =========================================================================
   C6 — Transfer with insufficient balance is rejected
   Formal: do_transfer empty 1 2 1 = None  (from_ has balance 0)
   ========================================================================= *)

let () =
  register_test ~title:"C6 transfer insufficient balance fails" @@ fun () ->
  let* b, (src, dst) = Context.init2 ~consensus_threshold_size:0 () in
  (* src has no CLST; transferring 1 must fail *)
  let* op =
    Op.clst_transfer (B b) ~sender:src [(src, [(dst, 1L)])]
  in
  let*! result = Block.bake ~operation:op b in
  match result with
  | Ok _ -> Test.fail "Transfer with insufficient balance must be rejected"
  | Error _ -> return_unit

(* =========================================================================
   C7 — Finalize returns redeemed tez to the account
   Formal:
     s_frozen := do_redeem (do_deposit empty 1 100M) 1 30M 5
               = {supply=70M; ledger=[(1,70M)]; frozen=[(5,30M)]}
     do_finalize s_frozen 5 = {cs_finalizable=30M; ...}
   In proto_alpha finalize also pays out the finalizable amount.
   We check the account's tez balance increases by the redeemed amount.
   ========================================================================= *)

let () =
  register_test ~title:"C7 finalize returns redeemed tez" @@ fun () ->
  let* b, funder =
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
  let deposit_mutez = 100_000_000L in
  let redeem_mutez = 30_000_000L in
  let redeemed_tez = Tez.of_mutez_exn redeem_mutez in
  let* account, b = funded_account ~funder ~amount_mutez:300_000_000L b in
  (* T1 Deposit *)
  let* op =
    Op.clst_deposit
      ~force_reveal:true
      ~fee:Tez.zero
      (B b)
      account
      (Tez.of_mutez_exn deposit_mutez)
  in
  let* b = Block.bake ~operation:op b in
  (* T3 Redeem *)
  let* op = Op.clst_redeem ~fee:Tez.zero (B b) account redeem_mutez in
  let* b = Block.bake ~operation:op b in
  (* Wait for finalization delay *)
  let* b = Block.bake_until_cycle_end b in
  let finalization_delay =
    b.constants.consensus_rights_delay + Protocol.Constants_repr.slashing_delay
    + 1
  in
  let* b = Block.bake_until_n_cycle_end finalization_delay b in
  (* T4 Finalize *)
  let* tez_before = Context.Contract.balance (B b) account in
  let* op =
    Op.clst_finalize_redeem
      ~fee:Tez.zero
      (B b)
      ~sender:account
      ~redeemer:(Context.Contract.pkh account)
  in
  let* b = Block.bake ~operation:op b in
  let* tez_after = Context.Contract.balance (B b) account in
  (* Formal prediction: tez_after = tez_before + redeemed_amount *)
  let*?@ expected = Tez.(tez_before +? redeemed_tez) in
  Assert.equal_tez ~loc:__LOC__ expected tez_after
