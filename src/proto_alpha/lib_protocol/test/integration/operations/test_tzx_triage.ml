(*****************************************************************************)
(*                                                                           *)
(* SPDX-License-Identifier: MIT                                              *)
(* SPDX-FileCopyrightText: 2026 Nomadic Labs, <contact@nomadic-labs.com>     *)
(*                                                                           *)
(*****************************************************************************)

(** Testing
    -------
    Component:    Protocol (tzx account triage)
    Invocation:   dune exec src/proto_alpha/lib_protocol/test/integration/operations/main.exe \
                  -- --file test_tzx_triage.ml
    Subject:      SA-v2 triage behaviour ahead of [Init_account]: a
                  transfer to a fresh tzx address succeeds (pre-funding;
                  the allocation skips the [Manager] slot), and a
                  manager operation whose source is a tzx account is
                  rejected with [Unsupported_tzx_source]. *)

open Protocol
open Alpha_context

let tzx_account =
  Implicit_account_repr.hash_tzx
    [Bytes.of_string "test-template"; Bytes.of_string "test-salt"]

(* Pre-funding: a plain transfer to a never-seen tzx address must
   allocate the account (balance + counter, no [Manager] slot) and
   succeed. *)
let test_prefund_tzx_address () =
  let open Lwt_result_wrap_syntax in
  let* blk, bootstrap = Context.init1 ~consensus_threshold_size:0 () in
  let tzx_contract = Contract.Implicit tzx_account in
  let amount = Tez.of_mutez_exn 5_000_000L in
  let* op = Op.transaction (B blk) bootstrap tzx_contract amount in
  let* blk = Block.bake ~operation:op blk in
  Assert.balance_is ~loc:__LOC__ (B blk) tzx_contract amount

(* A manager operation sourced at a tzx account is rejected at
   validation with [Unsupported_tzx_source], whatever its kind and
   even if the account holds a balance. *)
let test_tzx_source_rejected () =
  let open Lwt_result_wrap_syntax in
  let* blk, bootstrap = Context.init1 ~consensus_threshold_size:0 () in
  let tzx_contract = Contract.Implicit tzx_account in
  (* Pre-fund so the rejection cannot be a trivial empty-account one. *)
  let* op =
    Op.transaction (B blk) bootstrap tzx_contract (Tez.of_mutez_exn 5_000_000L)
  in
  let* blk = Block.bake ~operation:op blk in
  let* counter = Context.Contract.counter (B blk) tzx_contract in
  let contents =
    Single
      (Manager_operation
         {
           source = tzx_account;
           fee = Tez.one_mutez;
           counter = Manager_counter.succ counter;
           operation =
             Transaction
               {
                 amount = Tez.one_mutez;
                 parameters = Script.unit_parameter;
                 entrypoint = Entrypoint.default;
                 destination = bootstrap;
               };
           gas_limit = Gas.Arith.integral_of_int_exn 10_000;
           storage_limit = Z.zero;
         })
  in
  let op =
    Op.pack_operation (B blk) (Some (Signature_alone Signature.zero)) contents
  in
  let* i = Incremental.begin_construction blk in
  let*! res = Incremental.add_operation i op in
  Assert.proto_error ~loc:__LOC__ res (function
    | Validate_errors.Manager.Unsupported_tzx_source {source} ->
        Implicit_account_repr.equal source tzx_account
    | _ -> false)

let tests =
  [
    Tztest.tztest
      "tzx pre-funding: transfer to a fresh tzx address succeeds"
      `Quick
      test_prefund_tzx_address;
    Tztest.tztest
      "tzx source: manager operation rejected with Unsupported_tzx_source"
      `Quick
      test_tzx_source_rejected;
  ]

let () =
  Alcotest_lwt.run ~__FILE__ Protocol.name [("tzx account triage", tests)]
  |> Lwt_main.run
