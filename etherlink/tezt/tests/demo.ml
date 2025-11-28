(*****************************************************************************)
(*                                                                           *)
(* SPDX-License-Identifier: MIT                                              *)
(* Copyright (c) 2025 Nomadic Labs <contact@nomadic-labs.com>                *)
(*                                                                           *)
(*****************************************************************************)

(* Testing
   -------
   Component:    Demo Tezos X runtime
   Requirement:  make -f etherlink.mk build
   Invocation:   dune exec etherlink/tezt/tests/main.exe -- --file demo.ml
*)

open Rpc.Syntax
open Test_helpers
open Setup
open Evm_node_lib_dev_encoding.L2_types.Demo
open Tezos_crypto

let register_demo_test ~title ~tags ?bootstrap_accounts scenario protocols =
  register_all
    ~__FILE__
    ~kernels:[Kernel.Latest]
    ~title
    ~tags:("demo" :: tags)
    ~l2_setups:
      [
        {
          (Evm_node.default_l2_setup ~l2_chain_id:12) with
          l2_chain_family = "Demo";
          demo_bootstrap_accounts = bootstrap_accounts;
        };
      ]
    ~use_multichain:Register_with_feature
    ~rpc_server:Evm_node.Resto
    scenario
    protocols

let get_balance ~sequencer account =
  let path =
    sf
      "/demo/%s/balance"
      (account
      |> Data_encoding.Binary.to_bytes_exn Signature.Public_key.encoding
      |> Hex.of_bytes |> Hex.show)
  in
  let*@ balance = Rpc.state_value sequencer path in
  match balance with
  | None -> return 0
  | Some b ->
      return @@ Z.to_int
      @@ Data_encoding.(Binary.of_bytes_exn n)
      @@ Hex.to_bytes @@ `Hex b

let test_demo_transfer =
  let bootstrap_balance = 1000000000000 in
  register_demo_test
    ~title:"Test Demo transfer"
    ~tags:["transfer"]
    ~bootstrap_accounts:[Constant.bootstrap1]
  @@ fun {sequencer; _} _protocol ->
  let bootstrap1_sk =
    match Constant.bootstrap1.secret_key with
    | Unencrypted k -> Signature.Secret_key.of_b58check_exn k
    | _ -> assert false
  in
  let bootstrap1_pk =
    Signature.Public_key.of_b58check_exn Constant.bootstrap1.public_key
  in
  let bootstrap2_pk =
    Signature.Public_key.of_b58check_exn Constant.bootstrap2.public_key
  in

  let* balance1 = get_balance ~sequencer bootstrap1_pk in
  let* balance2 = get_balance ~sequencer bootstrap2_pk in
  Check.((balance1 = bootstrap_balance) int)
    ~error_msg:"Wrong balance for bootstrap1: expected %R, actual %L" ;
  Check.((balance2 = 0) int)
    ~error_msg:"Wrong balance for bootstrap2: expected %R, actual %L" ;

  let amount = 1000 in

  let unsigned_transaction =
    Transaction.
      {
        sender = bootstrap1_pk;
        receiver = bootstrap2_pk;
        amount = Z.of_int amount;
        counter = Z.zero;
        chain_id = 12l;
      }
  in
  let transaction =
    Transaction.
      {
        tx = unsigned_transaction;
        signature =
          unsigned_transaction
          |> Data_encoding.Binary.to_bytes_exn unsigned_encoding
          |> Signature.sign bootstrap1_sk;
      }
    |> Data_encoding.Binary.to_bytes_exn Transaction.encoding
  in
  Log.info "Injecting transaction %s" (Hex.show (Hex.of_bytes transaction)) ;
  let*! hash =
    Curl.post
      (sf "%s/demo/inject" (Evm_node.endpoint sequencer))
      (JSON.parse ~origin:"" (sf "%S" (Hex.show (Hex.of_bytes transaction))))
  in
  Log.info "Transaction injected with hash %s" (JSON.encode hash) ;

  let*@ _ = produce_block sequencer in

  let* balance1 = get_balance ~sequencer bootstrap1_pk in
  let* balance2 = get_balance ~sequencer bootstrap2_pk in
  Check.((balance1 = bootstrap_balance - amount) int)
    ~error_msg:"Wrong balance for bootstrap1: expected %R, actual %L" ;
  Check.((balance2 = amount) int)
    ~error_msg:"Wrong balance for bootstrap2: expected %R, actual %L" ;
  unit

let () = test_demo_transfer [Alpha]
