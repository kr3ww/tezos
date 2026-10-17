(*****************************************************************************)
(*                                                                           *)
(* SPDX-License-Identifier: MIT                                              *)
(* SPDX-FileCopyrightText: 2026 Nomadic Labs <contact@nomadic-labs.com>      *)
(*                                                                           *)
(*****************************************************************************)

(* Testing
   -------
   Component:    Etherlink: compatibility of released EVM nodes
   Requirement:  make -f etherlink.mk build
                 npm install eth-cli
                 network access to gitlab.com, or a pre-populated
                 ETHERLINK_RELEASED_BINARIES_DIR
   Invocation:   dune exec etherlink/tezt/tests/main.exe -- --file release_compat.ml
   Subject:      A kernel upgrade is voted on L1 and applied by whichever EVM
                 node an operator happens to run, which is not necessarily the
                 one we are building. These tests run the released binaries we
                 still support against a kernel upgrade from the kernel
                 deployed on mainnet to the kernel built from the sources, and
                 check that each of the node's modes survives it.

                 The control case — the same upgrade with the binary built
                 from the sources — is [test_upgrade_kernel_auto_sync] in
                 [kernel_upgrades.ml], which runs on every merge request.
*)

open Rpc.Syntax
open Setup
open Test_helpers

(* Which mode of the EVM node the test is about.

   Every node in the test runs the released binary: an operator upgrades
   their whole stack at once, so a released observer follows a released
   sequencer and reads a store written by it. The mode decides which node
   is kept alive and asserted upon, so that a regression in one mode
   cannot turn the cells of the other modes red.

   Not covered yet, and worth a second axis rather than a change here: a
   released node following a *newer* sequencer, which is what an operator
   who has not upgraded actually faces on a live network. *)
type mode = Sequencer | Observer | Rpc

let all_modes = [Sequencer; Observer; Rpc]

let mode_tag = function
  | Sequencer -> "sequencer"
  | Observer -> "observer"
  | Rpc -> "rpc"

(* Same timeline as [kernel_upgrades.ml]: blocks stamped before
   [activation_timestamp] are produced by the kernel we start from, and
   the first block stamped after it triggers the upgrade. *)
let genesis_timestamp =
  Client.(At (Time.of_notation_exn "2020-01-01T00:00:00Z"))

let before_activation = "2020-01-01T00:00:05Z"

let activation_timestamp = "2020-01-01T00:00:10Z"

let after_activation = "2020-01-01T00:00:15Z"

let sender_private_key = Eth_account.(bootstrap_accounts.(0).private_key)

let receiver_address = Eth_account.(bootstrap_accounts.(1).address)

(** Transfer one wei and produce the block including it, then check the
    transaction was applied. Deliberately the most boring transaction we
    can make: what is under test is the node, not the EVM. *)
let transfer ~timestamp sequencer =
  let* tx_hash =
    send_transaction_to_sequencer
      ~timestamp
      (fun () ->
        Eth_cli.transaction_send
          ~source_private_key:sender_private_key
          ~to_public_key:receiver_address
          ~value:Wei.one
          ~endpoint:(Evm_node.endpoint sequencer)
          ())
      sequencer
  in
  let*@ receipt = Rpc.get_transaction_receipt ~tx_hash sequencer in
  match receipt with
  | Some receipt when receipt.status -> unit
  | Some _ -> Test.fail "Transfer %s failed" tx_hash
  | None -> Test.fail "Transfer %s has no receipt" tx_hash

let test_follows_kernel_upgrade version mode =
  let from = Kernel.Mainnet and to_ = Kernel.Latest in
  Protocol.register_test
    ~__FILE__
    ~uses:(fun protocol ->
      Setup.uses protocol @ [Kernel.to_uses from; Kernel.to_uses to_])
    ~title:
      (sf
         "EVM node %s in %s mode applies a %s -> %s kernel upgrade"
         (Evm_node_release.to_string version)
         (mode_tag mode)
         (Kernel.to_tag from)
         (Kernel.to_tag to_))
    ~tags:
      [
        "evm";
        "upgrade";
        "released_node";
        mode_tag mode;
        Evm_node_release.to_tag version;
        (* Runs in the dedicated [tezt:released_node] job only: it needs
           network access to fetch the released binaries, and its result
           is about what we have already shipped, not about the merge
           request at hand. *)
        Tag.ci_disabled;
      ]
  @@ fun protocol ->
  let* evm_node_path = Evm_node_release.path version in
  let* {
         sc_rollup_node;
         sc_rollup_address;
         l1_contracts;
         client;
         sequencer;
         observer;
         _;
       } =
    setup_sequencer
      ~evm_node_path
      ~kernel:from
      ~genesis_timestamp
      ~time_between_blocks:Nothing
      ~enable_dal:false
      protocol
  in
  (* [follower] is the node that reads what the sequencer writes: the
     observer over the blueprint stream, the RPC node over the store.
     Both must keep agreeing with the sequencer across the upgrade;
     [Sequencer] has no follower and keeps none alive. *)
  let* follower =
    match mode with
    | Sequencer ->
        let* () = Evm_node.terminate observer in
        return None
    | Observer -> return (Some observer)
    | Rpc ->
        let* () = Evm_node.terminate observer in
        let* rpc_node = run_new_rpc_endpoint sequencer in
        return (Some rpc_node)
  in
  (* Read state from the node the mode is about, so that the [rpc] cell
     really exercises the RPC node rather than the sequencer behind it. *)
  let node_under_test = Option.value ~default:sequencer follower in
  let check_follower_agrees ~stage =
    match follower with
    | None -> unit
    | Some follower ->
        check_block_consistency
          ~left:sequencer
          ~right:follower
          ~block:`Latest
          ~error_msg:
            (sf
               "%s the upgrade the sequencer is at %%L while the %s node is at \
                %%R"
               stage
               (mode_tag mode))
          ()
  in
  (* The node we are driving is the one we asked for, and it is running
     the kernel deployed on mainnet. *)
  let* () =
    match Kernel.commit_of from with
    | Some commit ->
        let* _ = check_kernel_version ~evm_node:sequencer ~equal:true commit in
        unit
    | None -> unit
  in
  let* () = transfer ~timestamp:before_activation sequencer in
  let* () = bake_until_sync ~sc_rollup_node ~client ~sequencer () in
  let* () = check_follower_agrees ~stage:"Before" in
  let*@ balance_before =
    Rpc.get_balance ~address:receiver_address node_under_test
  in
  let* () =
    check_rollup_head_consistency
      ~sc_rollup_node
      ~evm_node:sequencer
      ~error_msg:
        "Before the upgrade the sequencer is at %L while the rollup node is at \
         %R"
      ()
  in
  (* Vote the upgrade on L1, as a governance upgrade would. *)
  let* _root_hash =
    upgrade
      ~sc_rollup_node
      ~sc_rollup_address
      ~admin:Constant.bootstrap2.public_key_hash
      ~admin_contract:l1_contracts.admin
      ~client
      ~upgrade_to:(Kernel.to_uses to_)
      ~activation_timestamp
  in
  let* () =
    repeat 2 (fun () ->
        let*@ _ = produce_block ~timestamp:before_activation sequencer in
        unit)
  in
  let* () = bake_until_sync ~sc_rollup_node ~client ~sequencer ()
  and* _ = Evm_node.wait_for_pending_upgrade sequencer in
  (* Crossing the activation timestamp applies the upgrade, and with it
     any storage migration the new kernel carries -- there is none while
     [Kernel.storage_version] is equal for [from] and [to_], which is the
     case whenever the mainnet kernel has caught up with the sources. The
     observer applies the upgrade on its own, on replay. *)
  let wait_for_upgrades =
    match mode with
    | Observer ->
        let* _ = Evm_node.wait_for_successful_upgrade sequencer
        and* _ = Evm_node.wait_for_successful_upgrade observer in
        unit
    | Sequencer | Rpc ->
        let* _ = Evm_node.wait_for_successful_upgrade sequencer in
        unit
  in
  let* () =
    let*@ _ = produce_block ~timestamp:after_activation sequencer in
    unit
  and* () = wait_for_upgrades in
  let* () = bake_until_sync ~sc_rollup_node ~client ~sequencer () in
  (* The state the released node computed for the migrated kernel is the
     one the rollup node computed: this is the assertion the whole test
     exists for. *)
  let* () =
    check_rollup_head_consistency
      ~sc_rollup_node
      ~evm_node:sequencer
      ~error_msg:
        "After the upgrade the sequencer is at %L while the rollup node is at \
         %R"
      ()
  in
  let* () = check_follower_agrees ~stage:"After" in
  (* The migration preserved what the node had already applied, ... *)
  let*@ balance_after =
    Rpc.get_balance ~address:receiver_address node_under_test
  in
  Check.((balance_after = balance_before) Wei.typ)
    ~error_msg:
      "The recipient of the pre-upgrade transfer holds %L after the upgrade \
       but held %R before" ;
  (* ... and a transfer on the migrated kernel still moves value. The
     receipt checked by [transfer] only says the transaction was applied;
     reading the balance back is what shows the state actually changed,
     and that the node under test sees it. *)
  let* () = transfer ~timestamp:after_activation sequencer in
  let* () = bake_until_sync ~sc_rollup_node ~client ~sequencer () in
  let*@ balance_final =
    Rpc.get_balance ~address:receiver_address node_under_test
  in
  Check.((balance_final = Wei.(balance_after + one)) Wei.typ)
    ~error_msg:
      "After a transfer on the migrated kernel the recipient should hold %R \
       but holds %L" ;
  check_follower_agrees ~stage:"One block after"

(* The protocol Mainnet runs, rather than [Alpha]: what these cells claim
   is that versions already deployed keep working, and they are deployed
   against the protocol Mainnet is on. *)
let protocols = [Protocol.U025]

let () =
  List.iter
    (fun version ->
      List.iter
        (fun mode -> test_follows_kernel_upgrade version mode protocols)
        all_modes)
    (List.map
       (fun version -> Evm_node_release.Release version)
       Evm_node_release.supported_releases)
