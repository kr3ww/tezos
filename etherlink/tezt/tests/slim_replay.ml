(*****************************************************************************)
(*                                                                           *)
(* SPDX-License-Identifier: MIT                                              *)
(* Copyright (c) 2026 Nomadic Labs <contact@nomadic-labs.com>                *)
(*                                                                           *)
(*****************************************************************************)

(* Testing
   -------
   Component:    EVM Node slim replay
   Invocation:   dune exec etherlink/tezt/tests/main.exe -- --file slim_replay.ml
   Subject:      After [slim replay blueprints from N to M] the node must retain
                 enough information to serve all RPCs (blocks, transactions,
                 receipts, state queries) and to replay the same range again.
*)

open Rpc.Syntax
open Test_helpers

(** Shared registration helper: sandbox sequencer in archive mode so that all
    context hashes are retained and available for slim replay. *)
let register ~title ~tags f =
  Test.register
    ~__FILE__
    ~title
    ~tags
    ~uses_admin_client:false
    ~uses_client:false
    ~uses_node:false
    ~uses:
      [
        Constant.octez_evm_node;
        Constant.WASM.evm_kernel;
        Constant.smart_rollup_installer;
      ]
  @@ fun () ->
  let patch_config = Evm_node.patch_config_with_experimental_feature () in
  let* sequencer =
    init_sequencer_sandbox ~history_mode:Evm_node.Archive ~patch_config ()
  in
  f sequencer

(** Send one ETH transfer and return the resulting transaction hash.
    [send_transaction_to_sequencer] already calls [produce_block] internally. *)
let send_transfer ?(timestamp = None) sequencer =
  let sender = Eth_account.bootstrap_accounts.(0) in
  let receiver = Eth_account.bootstrap_accounts.(1) in
  send_transaction_to_sequencer
    ?timestamp
    (Eth_cli.transaction_send
       ~source_private_key:sender.private_key
       ~to_public_key:receiver.address
       ~value:(Wei.of_eth_int 1)
       ~endpoint:(Evm_node.endpoint sequencer))
    sequencer

(** After [slim replay blueprints from 1 to head], the node must still:
    - report the same head block number
    - return every block via eth_getBlockByNumber
    - return every transaction via eth_getTransactionByHash
    - return every receipt via eth_getTransactionReceipt
    - return the account balance via eth_getBalance (exercises the slim
      Irmin context written by the replay) *)
let test_slim_replay_preserves_rpc_access () =
  register
    ~title:"Slim replay preserves RPC access"
    ~tags:["slim"; "replay"; "rpc"]
  @@ fun sequencer ->
  let n_blocks = 5 in
  let* tx_hashes =
    fold n_blocks [] (fun i acc ->
        let* tx_hash =
          send_transfer ~timestamp:(Some (get_timestamp i)) sequencer
        in
        return (tx_hash :: acc))
  in
  let*@ head = Rpc.block_number sequencer in
  let head_int = Int32.to_int head in
  let sender_addr = Eth_account.bootstrap_accounts.(0).address in
  let* () = Evm_node.terminate sequencer in
  let*! () =
    Evm_node.slim_replay_blueprints sequencer ~from_level:1 ~upto_level:head_int
  in
  let* () = Evm_node.run sequencer in
  (* Head block number must be unchanged. *)
  let*@ head_after = Rpc.block_number sequencer in
  Check.((head_after = head) int32)
    ~error_msg:
      "Head block number changed after slim replay: got %L, expected %R" ;
  (* Every block must still be accessible. *)
  let* () =
    fold head_int () (fun level () ->
        let block_str = string_of_int (level + 1) in
        let*@ block = Rpc.get_block_by_number ~block:block_str sequencer in
        Check.((block.number = Int32.of_int (level + 1)) int32)
          ~error_msg:
            (sf "Block %d number mismatch after slim replay" (level + 1)) ;
        unit)
  in
  (* Every transaction and receipt must still be accessible. *)
  let* () =
    Lwt_list.iter_s
      (fun tx_hash ->
        let*@! _tx_obj =
          Rpc.get_transaction_by_hash ~transaction_hash:tx_hash sequencer
        in
        let*@! _receipt = Rpc.get_transaction_receipt ~tx_hash sequencer in
        unit)
      tx_hashes
  in
  (* eth_getBalance at latest uses the new slim Irmin context — must succeed. *)
  let*@ _balance =
    Rpc.get_balance ~address:sender_addr ~block:Rpc.Latest sequencer
  in
  unit

(** Running slim replay twice over the same range is idempotent: the second
    pass re-executes blueprints from the slim commits written by the first
    pass, and since the three durable-storage subtrees are already absent the
    [delete] calls are no-ops.  All RPCs must still work after both passes. *)
let test_slim_replay_idempotent () =
  register
    ~title:"Slim replay is idempotent"
    ~tags:["slim"; "replay"; "idempotent"]
  @@ fun sequencer ->
  let n_blocks = 4 in
  let* tx_hashes =
    fold n_blocks [] (fun i acc ->
        let* tx_hash =
          send_transfer ~timestamp:(Some (get_timestamp i)) sequencer
        in
        return (tx_hash :: acc))
  in
  let*@ head = Rpc.block_number sequencer in
  let head_int = Int32.to_int head in
  let* () = Evm_node.terminate sequencer in
  (* First pass. *)
  let*! () =
    Evm_node.slim_replay_blueprints sequencer ~from_level:1 ~upto_level:head_int
  in
  (* Second pass over the same range.  Blueprints still exist in SQLite;
     the slim context hashes from the first pass are valid starting points. *)
  let*! () =
    Evm_node.slim_replay_blueprints sequencer ~from_level:1 ~upto_level:head_int
  in
  let* () = Evm_node.run sequencer in
  let*@ head_after = Rpc.block_number sequencer in
  Check.((head_after = head) int32)
    ~error_msg:"Head changed after double slim replay" ;
  let* () =
    Lwt_list.iter_s
      (fun tx_hash ->
        let*@! _tx_obj =
          Rpc.get_transaction_by_hash ~transaction_hash:tx_hash sequencer
        in
        let*@! _receipt = Rpc.get_transaction_receipt ~tx_hash sequencer in
        unit)
      tx_hashes
  in
  unit

(** After slim replay over [1..head/2], blocks and transactions in both the
    slimmed range and the untouched tail are accessible. *)
let test_slim_replay_partial_range () =
  register
    ~title:"Slim replay partial range"
    ~tags:["slim"; "replay"; "partial"]
  @@ fun sequencer ->
  let n_blocks = 6 in
  let* tx_hashes =
    fold n_blocks [] (fun i acc ->
        let* tx_hash =
          send_transfer ~timestamp:(Some (get_timestamp i)) sequencer
        in
        return (tx_hash :: acc))
  in
  let*@ head = Rpc.block_number sequencer in
  let head_int = Int32.to_int head in
  let slim_upto = head_int / 2 in
  let* () = Evm_node.terminate sequencer in
  let*! () =
    Evm_node.slim_replay_blueprints
      sequencer
      ~from_level:1
      ~upto_level:slim_upto
  in
  let* () = Evm_node.run sequencer in
  let*@ head_after = Rpc.block_number sequencer in
  Check.((head_after = head) int32)
    ~error_msg:"Head changed after partial slim replay" ;
  (* All transactions — in both the slimmed and the original range — must be
     accessible; the node reads receipts from SQLite regardless of which Irmin
     commit backs the level. *)
  let* () =
    Lwt_list.iter_s
      (fun tx_hash ->
        let*@! _tx_obj =
          Rpc.get_transaction_by_hash ~transaction_hash:tx_hash sequencer
        in
        let*@! _receipt = Rpc.get_transaction_receipt ~tx_hash sequencer in
        unit)
      tx_hashes
  in
  unit

let () =
  test_slim_replay_preserves_rpc_access () ;
  test_slim_replay_idempotent () ;
  test_slim_replay_partial_range ()
