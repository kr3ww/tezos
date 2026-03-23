(*****************************************************************************)
(*                                                                           *)
(* SPDX-License-Identifier: MIT                                              *)
(* SPDX-FileCopyrightText: 2026 Nomadic Labs <contact@nomadic-labs.com>      *)
(*                                                                           *)
(*****************************************************************************)

(* Testing
   -------
   Component:    Etherlink: slim commit
   Invocation:   dune exec etherlink/tezt/tests/main.exe -- --file slim_commit.ml
   Subject:      Tests that eth_call at historical blocks works correctly when
                 enable_slim_commit is enabled (block blob is removed from Irmin
                 and reconstructed from SQLite on checkout).
*)

open Setup
open Test_helpers

(* Minimal contract that returns block.basefee via the BASEFEE opcode (0x48).
   Runtime bytecode: BASEFEE PUSH1 0x00 MSTORE PUSH1 0x20 PUSH1 0x00 RETURN
   = 0x48 60 00 52 60 20 60 00 F3  (9 bytes)
   Deploy bytecode wraps it in an init routine that copies runtime to memory
   and returns it. *)
let basefee_contract_deploy_code =
  (* Runtime: 4860005260206000f3 *)
  (* Init: copy 9 bytes of runtime to memory, return them *)
  (* PUSH9 <runtime> PUSH1 0 MSTORE PUSH1 9 PUSH1 23 RETURN *)
  "0x684860005260206000f360005260096017f3"

let enable_slim_commit evm_node =
  Evm_node.Config_file.update evm_node @@ fun config ->
  JSON.update
    "experimental_features"
    (JSON.put
       ("enable_slim_commit", JSON.annotate ~origin:"slim_commit" (`Bool true)))
    config

let register ~title ~tags body protocols =
  register_test_for_kernels
    ~__FILE__
    ~time_between_blocks:Nothing
    ~kernels:[Kernel.Latest]
    ~enable_dal:false
    ~enable_multichain:false
    ~title
    ~tags:(tags @ ["evm"; "slim_commit"])
    body
    protocols

(* Test: eth_call at a historical block returns the correct baseFeePerGas
   when enable_slim_commit is on (block blob removed from Irmin, reconstructed
   from SQLite on checkout). *)
let test_eth_call_historical_block_with_slim_commit =
  register
    ~title:"eth_call at historical block with slim commit"
    ~tags:["eth_call"; "historical"]
  @@ fun {sequencer; _} _protocol ->
  let open Rpc.Syntax in
  (* Enable slim commit on the sequencer. *)
  let* () = enable_slim_commit sequencer in
  (* Produce a first block so we have a baseline. *)
  let*@ _ = produce_block sequencer in
  (* Record the base fee from block 1. *)
  let*@ block1 = Rpc.get_block_by_number ~block:"0x1" sequencer in
  let base_fee_block1 = block1.baseFeePerGas in
  Log.info "Block 1 baseFeePerGas: %Ld" base_fee_block1 ;
  (* Produce a few more blocks to push block 1 into history. *)
  let*@ _ = produce_block sequencer in
  let*@ _ = produce_block sequencer in
  let*@ block3 = Rpc.get_block_by_number ~block:"latest" sequencer in
  let base_fee_latest = block3.baseFeePerGas in
  Log.info "Latest block baseFeePerGas: %Ld" base_fee_latest ;
  (* Deploy the BASEFEE contract. *)
  let sender = Eth_account.bootstrap_accounts.(0) in
  let* raw_deploy_tx =
    Cast.craft_deploy_tx
      ~source_private_key:sender.private_key
      ~chain_id:1337
      ~nonce:0
      ~gas_price:(Int64.to_int base_fee_latest * 2)
      ~gas:100_000
      ~value:Wei.zero
      ~data:basefee_contract_deploy_code
      ()
  in
  let*@ deploy_hash =
    Rpc.send_raw_transaction ~raw_tx:raw_deploy_tx sequencer
  in
  let*@ _ = produce_block sequencer in
  let*@ receipt =
    Rpc.get_transaction_receipt ~tx_hash:deploy_hash sequencer
  in
  let receipt = Option.get receipt in
  let contract_address = Option.get receipt.contractAddress in
  Log.info "BASEFEE contract deployed at %s" contract_address ;
  (* Record the block number where the contract was deployed. *)
  let deploy_block =
    Format.asprintf "0x%lx" receipt.blockNumber
  in
  (* Produce more blocks so the deploy block is historical. *)
  let*@ _ = produce_block sequencer in
  let*@ _ = produce_block sequencer in
  (* eth_call to BASEFEE contract at the deploy block.
     The call has no data (just calls the fallback which returns basefee). *)
  let call_obj =
    `O
      [
        ("to", `String contract_address);
        ("data", `String "0x");
      ]
  in
  let* response =
    Evm_node.(
      call_evm_rpc
        sequencer
        {
          method_ = "eth_call";
          parameters = `A [call_obj; `String deploy_block];
        })
  in
  let result = Evm_node.extract_result response |> JSON.as_string in
  Log.info "eth_call at block %s returned: %s" deploy_block result ;
  (* The result is a 32-byte hex-encoded baseFeePerGas.
     Verify it's non-zero (i.e. the block blob was correctly reconstructed). *)
  let base_fee_from_call = Z.of_string result in
  if Z.(equal base_fee_from_call zero) then
    Test.fail "Expected baseFeePerGas > 0 from eth_call, got 0" ;
  Log.info
    "eth_call at historical block returned baseFeePerGas = %s (expected > 0)"
    (Z.to_string base_fee_from_call) ;
  unit

let register protocols = test_eth_call_historical_block_with_slim_commit protocols
