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

let test_deposit () =
  let open Lwt_result_wrap_syntax in
  let* b, (sender, _, _) = Context.init3 () in
  let* alpha_ctxt = Block.get_alpha_ctxt b in
  let*@ clst_hash = Contract.get_clst_contract_hash alpha_ctxt in
  let amount = Tez.of_mutez_exn 100000000L in
  let* deposit_tx =
    Op.transaction
      (B b)
      sender
      (Contract.Originated clst_hash)
      amount
      ~entrypoint:(Entrypoint.of_string_strict_exn "deposit")
  in
  let* b = Block.bake ~operation:deposit_tx b in
  let* balance =
    Plugin.Contract_services.clst_balance Block.rpc_ctxt b sender
  in
  let amount = Tez.to_mutez amount in
  let balance =
    Option.value_f
      ~default:(fun () -> assert false)
      (Script_int.to_int64 balance)
  in
  Check.((amount = balance) int64 ~error_msg:"Expected %L, got %R") ;
  return_unit

let () =
  Tezt_helpers.register_test_es
    ~__FILE__
    ~file_tags:["clst"]
    ~title:"Test CLST deposit"
    test_deposit
