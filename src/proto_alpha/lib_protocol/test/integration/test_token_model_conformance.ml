(*****************************************************************************)
(*                                                                           *)
(* SPDX-License-Identifier: MIT                                              *)
(* Copyright (c) 2025 Nomadic Labs, <contact@nomadic-labs.com>               *)
(*                                                                           *)
(*****************************************************************************)

(** Testing
    -------
    Component:    Protocol (token) / formal spec
    Invocation:   dune exec src/proto_alpha/lib_protocol/test/integration/main.exe \
                  -- --file test_token_model_conformance.ml
    Subject:      Conformance of token.ml with the Rocq formal model.

    Each test encodes one of the six ground-term examples from
    src/proto_alpha/lib_protocol/test/formal/token/theories/TokenConsistency.v
    and verifies that [Token.transfer] produces the same outcome (balance
    deltas, success/failure) as the Rocq model predicts.  Amounts are in
    mutez to match the integer model exactly.

    Rocq source: ex_mint_10, ex_burn_5, ex_move_3,
                 ex_burn_fails, ex_move_fails, ex_sequence.
*)

open Protocol
open Alpha_context
open Lwt_result_wrap_syntax

let register_test ~title =
  Tezt_helpers.register_test_es
    ~__FILE__
    ~file_tags:["token"; "formal"]
    ~title:("Token model conformance: " ^ title)

(* =========================================================================
   Helpers
   ========================================================================= *)

(** [tez n] converts [n] mutez (as [int]) to [Tez.t].  Amounts in the Rocq
    model are abstract integers; we interpret them as mutez here. *)
let tez n = Tez_helpers.of_mutez (Int64.of_int n)

let int_of_tez t = Int64.to_int (Tez.to_mutez t)

(** Bootstrap context with one dummy account (required for protocol init). *)
let make_context () =
  let account = Account.new_account () in
  let bootstrap = Account.make_bootstrap_account account in
  Block.alpha_context [bootstrap]

(** Mint [n] mutez from [`Minted] to a fresh unallocated account.
    Returns the updated context and the new contract. *)
let fresh_with_balance ctxt n =
  let acc = Account.new_account () in
  let contract = Contract.Implicit acc.pkh in
  let*@ ctxt', _ = Token.transfer ctxt `Minted (`Contract contract) (tez n) in
  return (ctxt', contract)

(** Read the balance of [c] in mutez.  Fails if the account is unallocated. *)
let read_balance ctxt c =
  let*@ _, bal = Token.Internal_for_tests.balance ctxt (`Contract c) in
  return (int_of_tez bal)

(** Read the global total supply in mutez. *)
let read_total_supply ctxt =
  let*@ ts = Contract.get_total_supply ctxt in
  return (int_of_tez ts)

(* =========================================================================
   TC1 — ex_mint_10
   Rocq: do_mint empty_state 0 10 = inr {balances=[(0,10)]; total_supply=10}
   ========================================================================= *)

(** Minting 10 mutez to a fresh account yields balance = 10 and increases
    total_supply by 10. *)
let tc1_ex_mint_10 () =
  let* ctxt = make_context () in
  let* ts_before = read_total_supply ctxt in
  let* ctxt', a = fresh_with_balance ctxt 10 in
  let* bal_a = read_balance ctxt' a in
  let* ts_after = read_total_supply ctxt' in
  let* () = Assert.equal_int ~loc:__LOC__ bal_a 10 in
  Assert.equal_int ~loc:__LOC__ ts_after (ts_before + 10)

(* =========================================================================
   TC2 — ex_burn_5
   Rocq: do_burn {(0,10)} 0 5 = inr {(0,5); ts=5}
   ========================================================================= *)

(** Burning 5 mutez from an account with balance 10 yields balance = 5 and
    decreases total_supply by 5. *)
let tc2_ex_burn_5 () =
  let* ctxt = make_context () in
  let* ctxt, a = fresh_with_balance ctxt 10 in
  let* ts_before = read_total_supply ctxt in
  let* bal_before = read_balance ctxt a in
  let* () = Assert.equal_int ~loc:__LOC__ bal_before 10 in
  let*@ ctxt', _ = Token.transfer ctxt (`Contract a) `Burned (tez 5) in
  let* bal_after = read_balance ctxt' a in
  let* ts_after = read_total_supply ctxt' in
  let* () = Assert.equal_int ~loc:__LOC__ bal_after 5 in
  Assert.equal_int ~loc:__LOC__ ts_after (ts_before - 5)

(* =========================================================================
   TC3 — ex_move_3
   Rocq: do_move {(0,10)} 0 1 3 = inr {(1,3);(0,7); ts=10}
   ========================================================================= *)

(** Moving 3 mutez from A (balance 10) to B (balance 0) yields A = 7,
    B = 3, and total_supply unchanged. *)
let tc3_ex_move_3 () =
  let* ctxt = make_context () in
  let* ctxt, a = fresh_with_balance ctxt 10 in
  let* ts_before = read_total_supply ctxt in
  let acc_b = Account.new_account () in
  let b = Contract.Implicit acc_b.pkh in
  let*@ ctxt', _ = Token.transfer ctxt (`Contract a) (`Contract b) (tez 3) in
  let* bal_a = read_balance ctxt' a in
  let* bal_b = read_balance ctxt' b in
  let* ts_after = read_total_supply ctxt' in
  let* () = Assert.equal_int ~loc:__LOC__ bal_a 7 in
  let* () = Assert.equal_int ~loc:__LOC__ bal_b 3 in
  Assert.equal_int ~loc:__LOC__ ts_after ts_before

(* =========================================================================
   TC4 — ex_burn_fails
   Rocq: do_burn {(0,3)} 0 5 = inl (InsufficientBalance 0 3 5)
   ========================================================================= *)

(** Burning 5 mutez from an account with balance 3 fails with
    [Balance_too_low]. *)
let tc4_ex_burn_fails () =
  let* ctxt = make_context () in
  let* ctxt, a = fresh_with_balance ctxt 3 in
  let*!@ res = Token.transfer ctxt (`Contract a) `Burned (tez 5) in
  Assert.proto_error_with_info ~loc:__LOC__ res "Balance too low"

(* =========================================================================
   TC5 — ex_move_fails
   Rocq: do_move {(0,2)} 0 1 5 = inl (InsufficientBalance 0 2 5)
   ========================================================================= *)

(** Moving 5 mutez from an account with balance 2 fails with
    [Balance_too_low]. *)
let tc5_ex_move_fails () =
  let* ctxt = make_context () in
  let* ctxt, a = fresh_with_balance ctxt 2 in
  let acc_b = Account.new_account () in
  let b = Contract.Implicit acc_b.pkh in
  let*!@ res = Token.transfer ctxt (`Contract a) (`Contract b) (tez 5) in
  Assert.proto_error_with_info ~loc:__LOC__ res "Balance too low"

(* =========================================================================
   TC6 — ex_sequence
   Rocq: mint 100 → move 40 → burn 40: ts=60, bal[0]=60
   ========================================================================= *)

(** Sequence: mint 100 to A, move 40 from A to B, burn 40 from B.
    Expected: A's balance = 60, total_supply = ts_initial + 60
    (net: +100 minted, −40 burned). *)
let tc6_ex_sequence () =
  let* ctxt = make_context () in
  let* ts_initial = read_total_supply ctxt in
  let* ctxt, a = fresh_with_balance ctxt 100 in
  let acc_b = Account.new_account () in
  let b = Contract.Implicit acc_b.pkh in
  let*@ ctxt, _ = Token.transfer ctxt (`Contract a) (`Contract b) (tez 40) in
  let*@ ctxt, _ = Token.transfer ctxt (`Contract b) `Burned (tez 40) in
  let* bal_a = read_balance ctxt a in
  let* ts_final = read_total_supply ctxt in
  let* () = Assert.equal_int ~loc:__LOC__ bal_a 60 in
  Assert.equal_int ~loc:__LOC__ ts_final (ts_initial + 60)

(* =========================================================================
   Registration
   ========================================================================= *)

let () =
  register_test ~title:"TC1 ex_mint_10 — minting credits receiver and increases supply"
    tc1_ex_mint_10 ;
  register_test ~title:"TC2 ex_burn_5 — burning debits sender and decreases supply"
    tc2_ex_burn_5 ;
  register_test ~title:"TC3 ex_move_3 — move debits sender, credits receiver, preserves supply"
    tc3_ex_move_3 ;
  register_test ~title:"TC4 ex_burn_fails — burn fails on insufficient balance"
    tc4_ex_burn_fails ;
  register_test ~title:"TC5 ex_move_fails — move fails on insufficient balance"
    tc5_ex_move_fails ;
  register_test ~title:"TC6 ex_sequence — mint→move→burn sequence preserves conservation"
    tc6_ex_sequence
