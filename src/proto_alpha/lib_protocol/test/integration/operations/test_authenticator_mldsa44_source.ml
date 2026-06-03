(*****************************************************************************)
(*                                                                           *)
(* SPDX-License-Identifier: MIT                                              *)
(* SPDX-FileCopyrightText: 2026 Nomadic Labs <contact@nomadic-labs.com>      *)
(*                                                                           *)
(*****************************************************************************)

(** Testing
    -------
    Component:    Authenticator-contract PoC — Mldsa44 (tz5) source coverage
    Invocation:   dune exec src/proto_alpha/lib_protocol/test/integration/operations/main.exe \
                  -- --file test_authenticator_mldsa44_source.ml
    Subject:      Pin that a fresh Mldsa44 (tz5) implicit account, after
                  reveal, routes through the authenticator hook end to
                  end. Reveal auto-originates the per-account
                  authenticator KT1 with the tz5 pk under [default]; a
                  subsequent manager op signed with the tz5 key passes
                  validate (per-algo [Mldsa44_cap] is sized for one
                  [CHECK_SIGNATURE]) and apply records the counter
                  advance. Cheap regression catcher for the tz5 leg of
                  the per-algo gas-cap dispatch and the [%authenticate_manager]
                  view's Mldsa44 verification path; the canary lives at
                  [tezt/tests/authenticator_contract.ml] for the full
                  client/wallet flow.
*)

open Protocol
open Alpha_context

let test_mldsa44_source_transfer_through_hook () =
  let open Lwt_result_wrap_syntax in
  let* blk, bootstrap =
    Context.init1 ~tz5_account_enable:true ~consensus_threshold_size:0 ()
  in
  let {Account.pkh = tz5_pkh; pk = tz5_pk; _} =
    Account.new_account ~algo:Mldsa44 ()
  in
  let tz5_contract =
    Contract.Implicit (Implicit_account_repr.Forbidden.of_pkh tz5_pkh)
  in
  (* Fund the fresh tz5 account from the Ed25519 bootstrap. *)
  let* op =
    Op.transaction
      (B blk)
      bootstrap
      tz5_contract
      (Tez.of_mutez_exn 100_000_000L)
  in
  let* blk = Block.bake ~operation:op blk in
  (* Reveal the tz5 account. The reveal's apply path runs
     [Authenticator.apply_reveal], which auto-originates the source's
     per-account authenticator KT1 with [(("default", tz5_pk))] as its
     keys list. *)
  let* op = Op.revelation (B blk) tz5_pk in
  let* blk = Block.bake ~operation:op blk in
  (* Assert the authenticator is now installed at the tz5 source's
     implicit address (SA-V1 item 9 / C2b: no KT1 indirection). *)
  let* alpha_ctxt = Context.get_alpha_ctxt (B blk) in
  let*@ installed =
    Internal_for_authenticator_contract.is_installed
      alpha_ctxt
      (Implicit_account_repr.Forbidden.of_pkh tz5_pkh)
  in
  let* () =
    if installed then return_unit
    else
      failwith
        "expected the fresh tz5 account to have an authenticator installed at \
         the implicit address after reveal"
  in
  (* Manager op from the tz5 source: at validate, the per-algo cap
     dispatch sees [Signature_alone] + tz5 pkh and pre-charges
     [Mldsa44_cap]; at apply, the [%authenticate_manager] view's
     [CHECK_SIGNATURE] runs against the tz5 pk under [default]. *)
  let* counter_before = Context.Contract.counter (B blk) tz5_contract in
  let* op = Op.transaction (B blk) tz5_contract bootstrap Tez.one_mutez in
  let* blk = Block.bake ~operation:op blk in
  let* counter_after = Context.Contract.counter (B blk) tz5_contract in
  Assert.equal
    ~loc:__LOC__
    Manager_counter.( = )
    "Expected counter to advance by exactly one"
    Manager_counter.pp
    counter_after
    (Manager_counter.succ counter_before)

let tests =
  [
    Tztest.tztest
      "tz5 source: reveal auto-originates the authenticator and a subsequent \
       transfer routes through the hook"
      `Quick
      test_mldsa44_source_transfer_through_hook;
  ]

let () =
  Alcotest_lwt.run
    ~__FILE__
    Protocol.name
    [("authenticator-contract Mldsa44 source", tests)]
  |> Lwt_main.run
