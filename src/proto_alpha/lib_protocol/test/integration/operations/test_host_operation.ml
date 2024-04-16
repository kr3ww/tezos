(*****************************************************************************)
(*                                                                           *)
(* SPDX-License-Identifier: MIT                                              *)
(* Copyright (c) 2024 Marigold <contact@marigold.dev>                        *)
(* Copyright (c) 2024 Nomadic Labs, <contact@nomadic-labs.com>               *)
(*                                                                           *)
(*****************************************************************************)

open Protocol
open Alpha_context

(** Testing
    -------
    Component:    Host operation
    Invocation:   dune exec src/proto_alpha/lib_protocol/test/integration/operations/main.exe \
                   -- --file test_host_operation.ml
    Subject:      Test the host manager operation.
*)

(** Injects empty batch :
    {
    Hosted by [host]
    }

    Expects: [Validate_errors.Manager.Sponsored_transaction_feature_disabled].
    Note: this test would NOT be valid if the feature flag is enabled.
 *)
let test_disable_feature_flag_simple () =
  let open Lwt_result_syntax in
  let* b, (host, guest) =
    Context.init2 ~consensus_threshold:0 ~sponsored_operations_enable:false ()
  in
  let ctxt = Context.B b in
  let* guest = Context.Contract.manager ctxt guest in
  let* to_sign_op =
    Op.manager_operation
      ~source:host
      ctxt
      (Host {guest = guest.pkh; guest_signature = Signature.zero})
  in
  let* account = Context.Contract.manager ctxt host in
  let op = Op.sign account.sk (Context.branch ctxt) to_sign_op in
  let*! b = Block.bake ~operation:op b in
  Assert.proto_error ~loc:__LOC__ b (function
      | Validate_errors.Manager.Sponsored_transaction_feature_disabled -> true
      | _ -> false)

(** Injects one [batch] :
    {
    Hosted by [host]
      {
        [guest] calls [Op.dummy_script]
      }
    }

    Expects: [Validate_errors.Manager.Sponsored_transaction_feature_disabled].
    Note: this test would be valid if the feature flag is enabled.
 *)
let test_disable_feature_flag () =
  let open Lwt_result_syntax in
  let* b, (host, guest) =
    Context.init2 ~consensus_threshold:0 ~sponsored_operations_enable:false ()
  in
  let fee = Tez_helpers.of_int 10 in
  let* op, contract =
    Op.contract_origination (B b) host ~fee ~script:Op.dummy_script
  in
  let* b = Block.bake b ~operation:op in
  let* op1 = Op.transaction (B b) ~fee guest contract Tez.zero in
  let* batch = Op.host (B b) ~host ~guest ~ops:[op1] in
  let*! b = Block.bake ~operation:batch b in
  Assert.proto_error ~loc:__LOC__ b (function
      | Validate_errors.Manager.Sponsored_transaction_feature_disabled -> true
      | _ -> false)

let tests =
  Tztest.
    [
      tztest
        "Check feature flag is disabled (empty batch)"
        `Quick
        test_disable_feature_flag_simple;
      tztest
        "Check feature flag is disabled (Op.host)"
        `Quick
        test_disable_feature_flag;
    ]

let () =
  Alcotest_lwt.run ~__FILE__ Protocol.name [("Host operation", tests)]
  |> Lwt_main.run
