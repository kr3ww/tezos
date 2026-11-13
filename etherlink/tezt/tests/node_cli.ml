(*****************************************************************************)
(*                                                                           *)
(* SPDX-License-Identifier: MIT                                              *)
(* Copyright (c) 2023 Nomadic Labs <contact@nomadic-labs.com>                *)
(* Copyright (c) 2024 Trilitech <contact@trili.tech>                         *)
(* Copyright (c) 2024-2026 Functori <contact@functori.com>                   *)
(*                                                                           *)
(*****************************************************************************)

(* Testing
   -------
   Component:    Smart Optimistic Rollups: Etherlink Sequencer
   Requirement:  make -f etherlink.mk build
                 npm install eth-cli solc@0.8.31
                 # Install cast or foundry (see: https://book.getfoundry.sh/getting-started/installation)
                 curl -L https://foundry.paradigm.xyz | bash
                 foundryup
                 make fa-bridge-watchtower
                 ./scripts/install_dal_trusted_setup.sh
                 # Install websocat (see: https://github.com/vi/websocat?tab=readme-ov-file#installation)
   Invocation:   dune exec etherlink/tezt/tests/main.exe -- --file node_cli.ml
   Subject:      The evm-node command line and configuration surface.
*)

open Sc_rollup_helpers
open Rpc.Syntax
open Test_helpers
open Setup

let test_make_l2_kernel_installer_config chain_family =
  Test.register
    ~__FILE__
    ~title:
      (Printf.sprintf
         "Test that the command make_l2_kernel_installer setup bootstrap \
          account at the right path with %s family"
         chain_family)
    ~tags:["evm"; "multichain"; "installer"]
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
  (* Random chain id, let's not take one that could have been set by default (1, 42, 1337) *)
  let chain_id_1 = 2988 in
  let chain_id_2 = 4571 in

  (* Configuration files for the two l2 chains and for the rollup *)
  let l2_config_1 = Temp.file "l2-chain-1-config.yaml" in
  let l2_config_2 = Temp.file "l2-chain-2-config.yaml" in
  let rollup_config = Temp.file "rollup-chain-config.yaml" in

  (* Argument for the l2 chain, a bootstrap account and a new world_state_path *)
  let world_state_path = "/test/chain/" in
  let address = Eth_account.bootstrap_accounts.(0).address in
  let*! () =
    Evm_node.make_l2_kernel_installer_config
      ~chain_id:chain_id_1
      ~chain_family
      ~world_state_path
      ~eth_bootstrap_accounts:[address]
      ~output:l2_config_1
      ()
  in
  let*! () =
    Evm_node.make_l2_kernel_installer_config
      ~chain_id:chain_id_2
      ~chain_family
      ~eth_bootstrap_accounts:[address]
      ~output:l2_config_2
      ()
  in
  let*! () =
    Evm_node.make_kernel_installer_config
      (Evm_node.make_kernel_setup (* No need for a real sequencer governance *)
         ~sequencer_governance:"KT1"
         ~l2_chain_ids:[chain_id_1; chain_id_2]
         ())
      ~output:rollup_config
      ()
  in

  let preimages_dir = Temp.dir "wasm_2_0_0" in
  let* {output = kernel; _} =
    prepare_installer_kernel_with_multiple_setup_file
      ~output:(Temp.file "kernel.hex")
      ~preimages_dir
      ~configs:[rollup_config; l2_config_1; l2_config_2]
      (Kernel.path Latest)
  in

  (* Setup a sequencer with a private rpc port to verify the durable storage. *)
  let sequencer_config : Evm_node.sequencer_config =
    {
      time_between_blocks = Some Nothing;
      genesis_timestamp = None;
      max_number_of_chunks = None;
      wallet_dir = None;
    }
  in
  let sequencer_mode =
    Evm_node.Sandbox
      {
        sequencer_config;
        sequencer_keys = [];
        funded_addresses = [];
        network = None;
        michelson_hard_gas_limit_per_block = None;
      }
  in
  let* sequencer =
    Evm_node.init
      ~node_setup:(Evm_node.make_setup ~initial_kernel:kernel ~preimages_dir ())
      ~mode:sequencer_mode
      ()
  in

  (* Verify the chain_family is properly set *)
  let*@ family_value = Rpc.get_chain_family sequencer chain_id_1 in
  Check.((family_value = chain_family) string)
    ~error_msg:"Expected chain_family to be %R, got %L" ;

  (* Verify the chain_family is properly set *)
  let*@ family_value = Rpc.get_chain_family sequencer chain_id_2 in
  Check.((family_value = chain_family) string)
    ~error_msg:"Expected chain_family to be %R, got %L" ;

  (* Verify that the balance of the bootstrap account is set by the command
     `make_l2_kernel_installer_config` *)
  let address_in_durable = remove_0x (String.lowercase_ascii address) in
  let address_balance =
    world_state_path ^ "eth_accounts/" ^ address_in_durable ^ "/balance"
  in
  let*@ rpc_balance = Rpc.state_value sequencer address_balance in
  let* _balance =
    match rpc_balance with
    | None ->
        Test.fail
          ~__LOC__
          "There should be a value at %s setup by the \
           make_l2_kernel_installer_config"
          address_balance
    | Some balance -> return balance
  in
  let chain_ids = "/evm/chain_ids" in
  let*@ rpc_chain_ids = Rpc.state_value sequencer chain_ids in
  let* chain_ids =
    match rpc_chain_ids with
    | None ->
        Test.fail
          ~__LOC__
          "There should be a value at %s setup by the \
           make_kernel_installer_config"
          chain_ids
    | Some chain_ids -> return chain_ids
  in
  let chain_ids_bytes = Hex.to_bytes (`Hex chain_ids) in

  match Evm_node_lib_dev_encoding.Rlp.decode chain_ids_bytes with
  | Ok
      Evm_node_lib_dev_encoding.Rlp.(
        List [Value rlp_chain_id_1; Value rlp_chain_id_2]) ->
      let str_chain_1 = Bytes.to_string rlp_chain_id_1 in
      Check.(string_of_int chain_id_1 = str_chain_1)
        Check.string
        ~error_msg:
          "Unexpected chain id from durable storage, expected: %L, got %R." ;
      let str_chain_2 = Bytes.to_string rlp_chain_id_2 in
      Check.(string_of_int chain_id_2 = str_chain_2)
        Check.string
        ~error_msg:
          "Unexpected chain id from durable storage, expected: %L, got %R." ;
      return ()
  | _ ->
      Test.fail
        ~__LOC__
        "Unexpected value decoded at path %s in durable storage"
        chain_ids

module Protocol = Test_helpers.Protocol_no_direct_register

let test_kernel_activation_dry_run_success =
  (* Add a delay between first block and activation timestamp. *)
  let genesis_timestamp_notation = "2020-01-01T00:00:00Z" in
  let genesis_timestamp =
    Client.(At (Time.of_notation_exn genesis_timestamp_notation))
  in
  let activation_timestamp = "2020-01-01T00:00:10Z" in
  register_all
    ~__FILE__
    ~sequencer:Constant.bootstrap1
    ~time_between_blocks:Nothing
    ~tags:["evm"; "sequencer"; "preimages_endpoint"]
    ~title:"Kernel activation dry-run success is advertised"
    ~kernels:[Mainnet]
    ~additional_uses:[Constant.WASM.evm_kernel]
    ~genesis_timestamp
  @@
  fun {
        sc_rollup_node;
        l1_contracts;
        sc_rollup_address;
        client;
        sequencer;
        observer = _;
        _;
      }
      _protocol
    ->
  let provider_port = Port.fresh () in
  Sc_rollup_helpers.serve_files
    ~name:"preimages_server"
    ~port:provider_port
    ~root:(Sc_rollup_node.data_dir sc_rollup_node // "wasm_2_0_0")
  @@ fun () ->
  let preimages_endpoint =
    sf "http://%s:%d" Constant.default_host provider_port
  in
  let* () = Evm_node.terminate sequencer in
  let* root_hash =
    upgrade
      ~sc_rollup_node
      ~sc_rollup_address
      ~admin:Constant.bootstrap2.public_key_hash
      ~admin_contract:l1_contracts.admin
      ~client
      ~upgrade_to:Constant.WASM.evm_kernel
      ~activation_timestamp
  in
  let* () =
    Evm_node.run
      ~extra_arguments:["--preimages-endpoint"; preimages_endpoint]
      sequencer
  in
  let success =
    Evm_node.wait_for_kernel_activation_dry_run sequencer ~root_hash
  in
  let failure =
    Evm_node.wait_for_kernel_activation_dry_run_failed sequencer ~root_hash
  in
  let* _ =
    repeat 2 (fun () ->
        let* _ = Rollup.next_rollup_node_level ~client ~sc_rollup_node in
        unit)
  in
  let* () =
    Lwt.pick
      [
        success;
        (let* () = failure in
         Test.fail "Should not have reported a failure");
      ]
  in
  (* Demonstrate the sequencer can still progress (i.e., the dry-run state is
     correctly thrown away) *)
  let* _ = Evm_node.wait_for_blueprint_applied sequencer 1
  and* _ = produce_block ~timestamp:genesis_timestamp_notation sequencer in
  unit

let test_kernel_activation_dry_run_failure =
  (* Add a delay between first block and activation timestamp. *)
  let genesis_timestamp_notation = "2020-01-01T00:00:00Z" in
  let genesis_timestamp =
    Client.(At (Time.of_notation_exn genesis_timestamp_notation))
  in
  let activation_timestamp = "2020-01-01T00:00:10Z" in
  register_all
    ~__FILE__
    ~sequencer:Constant.bootstrap1
    ~time_between_blocks:Nothing
    ~tags:["evm"; "sequencer"; "preimages_endpoint"]
    ~title:"Kernel activation dry-run failure is advertised"
    ~kernels:[Latest]
    ~additional_uses:[Constant.WASM.sink]
    ~genesis_timestamp
  @@
  fun {
        sc_rollup_node;
        l1_contracts;
        sc_rollup_address;
        client;
        sequencer;
        observer = _;
        _;
      }
      _protocol
    ->
  let provider_port = Port.fresh () in
  Sc_rollup_helpers.serve_files
    ~name:"preimages_server"
    ~port:provider_port
    ~root:(Sc_rollup_node.data_dir sc_rollup_node // "wasm_2_0_0")
  @@ fun () ->
  let preimages_endpoint =
    sf "http://%s:%d" Constant.default_host provider_port
  in
  let* () = Evm_node.terminate sequencer in
  let* root_hash =
    upgrade
      ~sc_rollup_node
      ~sc_rollup_address
      ~admin:Constant.bootstrap2.public_key_hash
      ~admin_contract:l1_contracts.admin
      ~client
      ~upgrade_to:Constant.WASM.sink
      ~activation_timestamp
  in
  let* () =
    Evm_node.run
      ~extra_arguments:["--preimages-endpoint"; preimages_endpoint]
      sequencer
  in
  let success =
    Evm_node.wait_for_kernel_activation_dry_run sequencer ~root_hash
  in
  let failure =
    Evm_node.wait_for_kernel_activation_dry_run_failed sequencer ~root_hash
  in
  let* _ =
    repeat 2 (fun () ->
        let* _ = Rollup.next_rollup_node_level ~client ~sc_rollup_node in
        unit)
  in
  let* () =
    Lwt.pick
      [
        failure;
        (let* () = success in
         Test.fail "Should not have reported a success");
      ]
  in
  (* Demonstrate the sequencer can still progress (i.e., the dry-run state is
     correctly thrown away) *)
  let* _ = Evm_node.wait_for_blueprint_applied sequencer 1
  and* _ = produce_block ~timestamp:genesis_timestamp_notation sequencer in
  unit

let test_preimages_endpoint =
  (* Add a delay between first block and activation timestamp. *)
  let genesis_timestamp =
    Client.(At (Time.of_notation_exn "2020-01-01T00:00:00Z"))
  in
  let activation_timestamp = "2020-01-01T00:00:10Z" in
  register_all
    ~__FILE__
    ~sequencer:Constant.bootstrap1
    ~time_between_blocks:Nothing
    ~tags:["evm"; "sequencer"; "preimages_endpoint"]
    ~title:"Sequencer use remote server to get preimages"
    ~kernels:[Mainnet]
    ~additional_uses:[Constant.WASM.evm_kernel]
    ~genesis_timestamp
  @@
  fun {
        sc_rollup_node;
        l1_contracts;
        sc_rollup_address;
        client;
        sequencer;
        observer = _;
        _;
      }
      _protocol
    ->
  let* () = bake_until_sync ~sc_rollup_node ~client ~sequencer () in
  let* () = Evm_node.terminate sequencer in
  (* Prepares the sequencer without [preimages-dir], to force the use of
     preimages endpoint. Not passing ~preimages_dir to create means it will be None. *)
  let sequencer_mode =
    match Evm_node.mode sequencer with
    | Evm_node.Sequencer config -> Evm_node.Sequencer config
    | _ -> assert false
  in
  let new_sequencer =
    Evm_node.create ~node_setup:(Evm_node.make_setup ()) ~mode:sequencer_mode ()
  in
  let* () = Process.check @@ Evm_node.spawn_init_config new_sequencer in
  (* Prepares the observer without [preimages-dir], to force the use of
     preimages endpoint. *)
  let observer_mode evm_node_endpoint =
    Evm_node.Observer {rollup_node_endpoint = None; evm_node_endpoint}
  in
  let new_observer =
    Evm_node.create ~mode:(observer_mode (Evm_node.endpoint new_sequencer)) ()
  in
  let new_observer2 =
    Evm_node.create ~mode:(observer_mode (Evm_node.endpoint new_observer)) ()
  in

  let* () = Process.check @@ Evm_node.spawn_init_config new_observer in
  let* () = Process.check @@ Evm_node.spawn_init_config new_observer2 in

  let* () =
    repeat 2 (fun () ->
        let* _ = Rollup.next_rollup_node_level ~sc_rollup_node ~client in
        unit)
  in
  let* () = Evm_node.init_from_rollup_node_data_dir new_sequencer sc_rollup_node
  and* () = Evm_node.init_from_rollup_node_data_dir new_observer sc_rollup_node
  and* () =
    Evm_node.init_from_rollup_node_data_dir new_observer2 sc_rollup_node
  in
  (* Sends an upgrade with new preimages. *)
  let* root_hash =
    upgrade
      ~sc_rollup_node
      ~sc_rollup_address
      ~admin:Constant.bootstrap2.public_key_hash
      ~admin_contract:l1_contracts.admin
      ~client
      ~upgrade_to:Constant.WASM.evm_kernel
      ~activation_timestamp
  in
  let* _ =
    repeat 2 (fun () ->
        let* _ = Rollup.next_rollup_node_level ~client ~sc_rollup_node in
        unit)
  in
  (* Create a file server that serves the preimages. *)
  let provider_port = Port.fresh () in
  let served = ref false in
  Sc_rollup_helpers.serve_files
    ~name:"preimages_server"
    ~port:provider_port
    ~root:(Sc_rollup_node.data_dir sc_rollup_node // "wasm_2_0_0")
    ~on_request:(fun _ -> served := true)
  @@ fun () ->
  let preimages_endpoint =
    sf "http://%s:%d" Constant.default_host provider_port
  in
  let kernel_downloaded =
    Lwt.join
      [
        Evm_node.wait_for_predownload_kernel new_sequencer ~root_hash;
        Evm_node.wait_for_predownload_kernel new_observer ~root_hash;
        Evm_node.wait_for_predownload_kernel new_observer2 ~root_hash;
      ]
  in
  let* () =
    Evm_node.run
      ~extra_arguments:["--preimages-endpoint"; preimages_endpoint]
      new_sequencer
  in
  let* () =
    Evm_node.run
      ~extra_arguments:["--preimages-endpoint"; preimages_endpoint]
      new_observer
  in
  let* () =
    Evm_node.run
      ~extra_arguments:["--preimages-endpoint"; preimages_endpoint]
      new_observer2
  in

  (* It won't upgrade, but both will download the preimages. *)
  let*@ _ = produce_block ~timestamp:"2020-01-01T00:00:09Z" new_sequencer in
  let* () = kernel_downloaded in
  (* Finally, do the upgrade. *)
  let*@ _ = produce_block ~timestamp:"2020-01-01T00:00:15Z" new_sequencer in
  Check.is_true
    !served
    ~error_msg:"The sequencer should have used the file server" ;
  unit

(* Prepares a fresh sequencer, with an empty preimages directory, whose store
   holds an upgrade that is announced but not activated yet. Returns the
   sequencer, the root hash of the announced kernel, and the port and endpoint
   its preimages are expected to be served on — no server listens there yet. *)
let setup_pending_upgrade ~sc_rollup_node ~l1_contracts ~sc_rollup_address
    ~client ~sequencer ~activation_timestamp () =
  let* () = bake_until_sync ~sc_rollup_node ~client ~sequencer () in
  let* () = Evm_node.terminate sequencer in
  let finalizeL1 () =
    repeat 2 (fun () ->
        let* _ = Rollup.next_rollup_node_level ~sc_rollup_node ~client in
        unit)
  in
  (* Prepares the sequencer without [preimages-dir], to force the use of the
     preimages endpoint. Not passing ~preimages_dir to create means it will be
     None. *)
  let sequencer_mode =
    match Evm_node.mode sequencer with
    | Evm_node.Sequencer _ as mode -> mode
    | _ -> Test.fail "the tests below need a sequencer"
  in
  let new_sequencer =
    Evm_node.create ~node_setup:(Evm_node.make_setup ()) ~mode:sequencer_mode ()
  in
  let* () = Process.check @@ Evm_node.spawn_init_config new_sequencer in
  let* () = finalizeL1 () in
  let* () =
    Evm_node.init_from_rollup_node_data_dir new_sequencer sc_rollup_node
  in
  (* Sends an upgrade with new preimages. *)
  let* root_hash =
    upgrade
      ~sc_rollup_node
      ~sc_rollup_address
      ~admin:Constant.bootstrap2.public_key_hash
      ~admin_contract:l1_contracts.admin
      ~client
      ~upgrade_to:Constant.WASM.evm_kernel
      ~activation_timestamp
  in
  let* () = finalizeL1 () in
  let provider_port = Port.fresh () in
  let preimages_endpoint =
    sf "http://%s:%d" Constant.default_host provider_port
  in
  return (new_sequencer, root_hash, provider_port, preimages_endpoint)

let test_preimages_endpoint_retry =
  (* Add a delay between first block and activation timestamp. *)
  let genesis_timestamp =
    Client.(At (Time.of_notation_exn "2020-01-01T00:00:00Z"))
  in
  let activation_timestamp = "2020-01-01T00:00:10Z" in
  register_all
    ~__FILE__
    ~sequencer:Constant.bootstrap1
    ~time_between_blocks:Nothing
    ~tags:["evm"; "sequencer"; "preimages_endpoint"; "retry"; Tag.slow]
    ~title:"Sequencer use remote server to get preimages with retries"
    ~kernels:[Mainnet]
    ~additional_uses:[Constant.WASM.evm_kernel]
    ~genesis_timestamp
  @@
  fun {sc_rollup_node; l1_contracts; sc_rollup_address; client; sequencer; _}
      _protocol
    ->
  let* new_sequencer, root_hash, provider_port, preimages_endpoint =
    setup_pending_upgrade
      ~sc_rollup_node
      ~l1_contracts
      ~sc_rollup_address
      ~client
      ~sequencer
      ~activation_timestamp
      ()
  in
  let* () =
    Evm_node.run
      ~extra_arguments:["--preimages-endpoint"; preimages_endpoint]
      new_sequencer
  in
  let* () =
    Evm_node.wait_for_predownload_kernel_failed
      ~timeout:120.
      new_sequencer
      ~root_hash
  in
  (* Create a file server that serves the preimages. *)
  let served = ref false in
  Sc_rollup_helpers.serve_files
    ~name:"preimages_server"
    ~port:provider_port
    ~root:(Sc_rollup_node.data_dir sc_rollup_node // "wasm_2_0_0")
    ~on_request:(fun _ -> served := true)
  @@ fun () ->
  let* () =
    Evm_node.wait_for_predownload_kernel ~timeout:90. new_sequencer ~root_hash
  in
  Check.is_true
    !served
    ~error_msg:"The sequencer should have used the file server" ;
  unit

let test_preimages_endpoint_restart =
  (* Add a delay between first block and activation timestamp. *)
  let genesis_timestamp =
    Client.(At (Time.of_notation_exn "2020-01-01T00:00:00Z"))
  in
  let activation_timestamp = "2020-01-01T00:00:10Z" in
  register_all
    ~__FILE__
    ~sequencer:Constant.bootstrap1
    ~time_between_blocks:Nothing
    ~tags:["evm"; "sequencer"; "preimages_endpoint"; "restart"]
    ~title:"Sequencer gets the preimages of a pending upgrade after a restart"
    ~kernels:[Mainnet]
    ~additional_uses:[Constant.WASM.evm_kernel]
    ~genesis_timestamp
  @@
  fun {sc_rollup_node; l1_contracts; sc_rollup_address; client; sequencer; _}
      _protocol
    ->
  let* new_sequencer, root_hash, provider_port, preimages_endpoint =
    setup_pending_upgrade
      ~sc_rollup_node
      ~l1_contracts
      ~sc_rollup_address
      ~client
      ~sequencer
      ~activation_timestamp
      ()
  in
  let run () =
    Evm_node.run
      ~extra_arguments:["--preimages-endpoint"; preimages_endpoint]
      new_sequencer
  in
  (* The node learns about the upgrade, but no server serves its preimages
     yet. *)
  let* () = run () in
  let* () =
    Evm_node.wait_for_predownload_kernel_failed
      ~timeout:120.
      new_sequencer
      ~root_hash
  in
  (* The requests of the node are processed one at a time, so a block produced
     now is produced after the announcement has been committed to the store.
     The restarted node therefore has a pending upgrade, and cannot apply the
     announcement a second time: the download it starts can only come from the
     restart. The block is produced before the activation timestamp, so the
     upgrade is not applied. *)
  let*@ _ = produce_block ~timestamp:"2020-01-01T00:00:09Z" new_sequencer in
  let* () = Evm_node.terminate new_sequencer in
  (* The preimages become available while the node is down. *)
  let served = ref false in
  Sc_rollup_helpers.serve_files
    ~name:"preimages_server"
    ~port:provider_port
    ~root:(Sc_rollup_node.data_dir sc_rollup_node // "wasm_2_0_0")
    ~on_request:(fun _ -> served := true)
  @@ fun () ->
  let* () = run () in
  let* () =
    Evm_node.wait_for_predownload_kernel ~timeout:90. new_sequencer ~root_hash
  in
  Check.is_true
    !served
    ~error_msg:"The sequencer should have used the file server" ;
  unit

let test_evm_node_flag =
  register_all
    ~__FILE__
    ~tags:["evm_node"; "flag"]
    ~title:"EVM node flag is set in durable storage"
    ~use_dal:Register_without_feature
  @@ fun {sequencer; kernel; _} _protocol ->
  let key = Durable_storage_path.evm_node_flag kernel in
  let*@ flag = Rpc.state_value sequencer key in
  Check.is_true
    (Option.is_some flag)
    ~error_msg:(sf "Expected evm_node flag to be set at %s" key) ;
  unit

(* Self test for sequencer in sandbox mode. *)
let test_sequencer_sandbox () =
  Test.register
    ~__FILE__
    ~title:"Sequencer in sandbox mode"
    ~tags:["sequencer"; "sandbox"]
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
  let* sequencer = init_sequencer_sandbox () in
  let*@ _ = produce_block sequencer in
  let* tx_hash =
    send_transaction_to_sequencer
      (Eth_cli.transaction_send
         ~source_private_key:Eth_account.bootstrap_accounts.(0).private_key
         ~to_public_key:"0xB7A97043983f24991398E5a82f63F4C58a417185"
         ~value:(Wei.of_eth_int 10)
         ~endpoint:(Evm_node.endpoint sequencer))
      sequencer
  in
  let*@! _receipt = Rpc.get_transaction_receipt ~tx_hash sequencer in
  unit

let test_debug_print_store_schemas () =
  Regression.register
    ~__FILE__
    ~title:"EVM Node: debug print store schemas"
    ~tags:["evm"; "store"; "schemas"]
    ~uses:[Constant.octez_evm_node]
    ~uses_node:false
    ~uses_client:false
    ~uses_admin_client:false
  @@ fun () ->
  let hooks = Tezos_regression.hooks in
  Evm_node.debug_print_store_schemas ~hooks ()

let test_man () =
  Regression.register
    ~__FILE__
    ~title:"EVM Node: man"
    ~tags:["evm"; "man"]
    ~uses:[Constant.octez_evm_node]
    ~uses_node:false
    ~uses_client:false
    ~uses_admin_client:false
  @@ fun () ->
  let hooks = Tezos_regression.hooks in
  Evm_node.man ~hooks ()

let test_describe_config () =
  Regression.register
    ~__FILE__
    ~title:"EVM Node: describe config"
    ~tags:["evm"; "config"]
    ~uses:[Constant.octez_evm_node]
    ~uses_node:false
    ~uses_client:false
    ~uses_admin_client:false
  @@ fun () ->
  let hooks = Tezos_regression.hooks in
  Evm_node.describe_config ~hooks ()

let test_configuration_service =
  Protocol.register_regression_test
    ~__FILE__
    ~tags:["evm"; "rpc"; "configuration"]
    ~title:"Configuration RPC"
    ~uses:(fun _protocol ->
      [
        Constant.octez_smart_rollup_node;
        Constant.octez_evm_node;
        Constant.smart_rollup_installer;
        Constant.WASM.evm_kernel;
      ])
  @@ fun protocol ->
  let* {sequencer; observer; _} =
    Setup.setup_sequencer ~enable_dal:false protocol
  in
  let* sequencer_config = Rpc.configuration sequencer in
  let* observer_config = Rpc.configuration observer in

  let remove_public_rpc_port json =
    JSON.update
      "public_rpc"
      (fun json ->
        JSON.update
          "port"
          (fun _ ->
            JSON.annotate
              ~origin:"remove_fresh_ports"
              (`String "hidden-for-regression-only"))
          json)
      json
  in

  Regression.capture (JSON.encode (remove_public_rpc_port @@ sequencer_config)) ;
  Regression.capture (JSON.encode (remove_public_rpc_port @@ observer_config)) ;

  unit

let test_init_config_network network =
  Regression.register
    ~__FILE__
    ~title:(sf "EVM Node: init config --network %s" network)
    ~tags:["evm"; "init"; "config"]
    ~uses:[Constant.octez_evm_node]
    ~uses_node:false
    ~uses_client:false
    ~uses_admin_client:false
  @@ fun () ->
  let data_dir = Temp.dir "fake-evm-node" in
  let config_file = data_dir // "config.json" in
  let* () =
    Process.check
    @@ Evm_node.spawn_init_config_minimal
         ~config_file
         ~extra_arguments:["--network"; network]
         ()
  in
  let config = read_file config_file in
  Regression.capture config ;
  unit

(* The kernel configurations of [etherlink/config], written by hand. *)
let kernel_config name =
  Uses.make ~tag:"kernel_config" ~path:(sf "etherlink/config/%s.yaml" name) ()

let dev_kernel_config = kernel_config "dev"

let sequencer_kernel_config = kernel_config "sequencer"

let benchmarking_kernel_config = kernel_config "benchmarking"

let benchmarking_sequencer_kernel_config =
  kernel_config "benchmarking_sequencer"

let dailynet_kernel_config = kernel_config "dailynet"

let ghostnet_kernel_config = kernel_config "ghostnet"

(* Captures the configuration that the node generates for the values of each
   hand-written kernel configuration, and fails when that configuration misses
   one of the generated paths. *)
let test_kernel_configs_use_node_paths () =
  Regression.register
    ~__FILE__
    ~title:"Kernel configurations use the paths of the node"
    ~tags:["evm"; "installer"; "config"]
    ~uses:
      [
        Constant.octez_evm_node;
        dev_kernel_config;
        sequencer_kernel_config;
        benchmarking_kernel_config;
        benchmarking_sequencer_kernel_config;
        dailynet_kernel_config;
        ghostnet_kernel_config;
      ]
    ~uses_node:false
    ~uses_client:false
    ~uses_admin_client:false
  @@ fun () ->
  let paths contents =
    String.split_on_char '\n' contents
    |> List.filter_map (fun line ->
           let line = String.trim line in
           if String.starts_with ~prefix:"to: " line then
             Some (String.sub line 4 (String.length line - 4))
           else None)
  in
  let check config args =
    let file = Uses.path config in
    let output = Temp.file (Filename.basename file) in
    let* () =
      Process.run
        (Uses.path Constant.octez_evm_node)
        (["make"; "kernel"; "installer"; "config"; output] @ args)
    in
    let generated = read_file output in
    Regression.capture (sf "%s:" file) ;
    Regression.capture generated ;
    let file_paths = paths (read_file file) in
    List.iter
      (fun path ->
        if not (List.mem path file_paths) then
          Test.fail
            "%s does not set %s, which the node writes for the same values"
            file
            path)
      (paths generated) ;
    unit
  in
  let ticketer = ["--ticketer"; "KT1DXADSWXucAJ6PujZeUSK9brpToFtC9fz6"] in
  let sequencer =
    ["--sequencer"; "edpkuBknW28nW72KG6RoHtYW7p12T6GKc7nAbwYX5m8Wd9sDVC9yav"]
  in
  let accounts addresses =
    List.concat_map (fun a -> ["--eth-bootstrap-account"; a]) addresses
  in
  let dev_accounts =
    [
      "0x6ce4d79d4e77402e1ef3417fdda433aa744c6e1c";
      "0xb53dc01974176e5dff2298c5a94343c2585e3c54";
      "0x9b49c988b5817be31dfb00f7a5a4671772dcce2b";
    ]
  in
  let benchmarking =
    accounts ["0xd9e5c94a12f78a96640757ac97ba0c257e8aa262"]
    @ ticketer @ ["--enable-fa-bridge"]
  in
  let* () = check dev_kernel_config (ticketer @ accounts dev_accounts) in
  let* () = check sequencer_kernel_config (accounts dev_accounts @ sequencer) in
  let* () = check benchmarking_kernel_config benchmarking in
  let* () =
    check benchmarking_sequencer_kernel_config (benchmarking @ sequencer)
  in
  let* () =
    check
      dailynet_kernel_config
      (["--ticketer"; "KT1FHqsvc7vRS3u54L66DdMX4gb6QKqxJ1JW"]
      @ accounts
          (dev_accounts
          @ [
              "0xb2f428baf0916d30af9fb9801e2a648667a0a3da";
              "0x021df5394494cd3485b7b12646448a0dc923dd4a";
              "0xcdac74220da1399a78c3c850d2ca4b24ac4051e1";
            ]))
  in
  check
    ghostnet_kernel_config
    [
      "--ticketer";
      "KT1Bp9YUvUBJgXxf5UrYTM2CGRUPixURqx4m";
      "--admin";
      "KT1Ewy8Thvqt6nFCWdGPAkCpN2tXmCXadwdF";
      "--chain-id";
      "128123";
    ]

(* Returns the root hash and the sorted file names of the pre-images of the
   kernel an upgrade to [kernel] installs. *)
let expected_kernel_preimages kernel =
  let preimages_dir = Temp.dir "expected_preimages" in
  let* {root_hash; _} = prepare_installer_kernel ~preimages_dir kernel in
  let files = Sys.readdir preimages_dir |> Array.to_list |> List.sort compare in
  return (root_hash, files)

let check_kernel_preimages ~rollup_node ~root_hash ~expected_root_hash
    ~expected_files =
  Check.((root_hash = expected_root_hash) string)
    ~error_msg:"Expected root hash %R, got %L" ;
  let preimages_dir = Sc_rollup_node.data_dir rollup_node // "wasm_2_0_0" in
  let missing =
    List.filter
      (fun file -> not (Sys.file_exists (preimages_dir // file)))
      expected_files
  in
  Check.((missing = []) (list string))
    ~error_msg:"Pre-images %L are missing from the pre-images directory"

(* A rollup node following the rollup of [sc_rollup_node]. With
   [copy_preimages], its pre-images directory starts with the pre-images
   [sc_rollup_node] has, so it can evaluate the original kernel without an
   endpoint. *)
let make_predownloading_rollup_node ?(copy_preimages = false) ~node ~client
    sc_rollup_node =
  let rollup_node =
    Sc_rollup_node.create
      ~name:"predownloading_rollup_node"
      Observer
      node
      ~base_dir:(Client.base_dir client)
      ~kind:"wasm_2_0_0"
  in
  let* () =
    if copy_preimages then
      let into = Sc_rollup_node.data_dir rollup_node // "wasm_2_0_0" in
      let* () = Process.run "mkdir" ["-p"; into] in
      Process.run
        "cp"
        [
          "-R";
          (Sc_rollup_node.data_dir sc_rollup_node // "wasm_2_0_0") ^ "/.";
          into;
        ]
    else unit
  in
  return rollup_node

let run_predownloading_rollup_node ?pre_images_endpoint ~sc_rollup_address
    rollup_node =
  let* () =
    Sc_rollup_node.run
      rollup_node
      sc_rollup_address
      (Sc_rollup_node.Etherlink
      :: Option.to_list
           (Option.map
              (fun e -> Sc_rollup_node.Pre_images_endpoint e)
              pre_images_endpoint))
  in
  let* _ = Sc_rollup_node.wait_sync rollup_node ~timeout:60. in
  unit

let announce_upgrade ?(upgrade_to = Constant.WASM.evm_kernel) ~sc_rollup_node
    ~sc_rollup_address ~l1_contracts ~client ~activation_timestamp () =
  upgrade
    ~sc_rollup_node
    ~sc_rollup_address
    ~admin:Constant.bootstrap2.public_key_hash
    ~admin_contract:l1_contracts.admin
    ~client
    ~upgrade_to
    ~activation_timestamp

(* A kernel the rollup running [kernel] does not have the pre-images of. *)
let upgrade_target : Kernel.t -> Uses.t = function
  | Latest -> Constant.WASM.debug_kernel
  | Mainnet | Previewnet -> Constant.WASM.evm_kernel

let durable_value rollup_node key =
  Sc_rollup_node.RPC.call rollup_node
  @@ Sc_rollup_rpc.get_global_block_durable_state_value
       ~pvm_kind:"wasm_2_0_0"
       ~operation:Sc_rollup_rpc.Value
       ~key
       ()

(* The latest kernel announces the upgrade in [/base], older ones in [/evm]. *)
let check_upgrade_pending ?kernel rollup_node =
  let* base = durable_value rollup_node "/base/kernel_upgrade" in
  let* evm = durable_value rollup_node "/evm/kernel_upgrade" in
  match ((kernel : Kernel.t option), base, evm) with
  | Some Latest, Some _, None -> unit
  | Some Latest, _, _ ->
      Test.fail "The upgrade should be pending in /base/kernel_upgrade only"
  | (None | Some (Mainnet | Previewnet)), Some _, None
  | (None | Some (Mainnet | Previewnet)), None, Some _ ->
      unit
  | (None | Some (Mainnet | Previewnet)), _, _ ->
      Test.fail "The upgrade should be pending in exactly one path"

let check_kernel_root_hash rollup_node ~expected_root_hash =
  let* base = durable_value rollup_node "/base/kernel_root_hash" in
  let* evm = durable_value rollup_node "/evm/kernel_root_hash" in
  let root_hash = match base with Some _ -> base | None -> evm in
  Check.((root_hash = Some expected_root_hash) (option string))
    ~error_msg:"Expected kernel root hash %R, got %L" ;
  unit

let register_rollup_node_predownload ?(kernels = [Kernel.Mainnet]) ~title ~tags
    f =
  register_all
    ~__FILE__
    ~sequencer:Constant.bootstrap1
    ~time_between_blocks:Nothing
    ~tags:(["evm"; "rollup_node"; "preimages_endpoint"; "predownload"] @ tags)
    ~title
    ~kernels
    ~additional_uses:[Constant.WASM.evm_kernel; Constant.WASM.debug_kernel]
    ~genesis_timestamp:Client.(At (Time.of_notation_exn "2020-01-01T00:00:00Z"))
    f

let activation_timestamp = "2020-01-01T00:00:10Z"

let test_rollup_node_predownload_kernel =
  register_rollup_node_predownload
    ~kernels:[Mainnet; Latest]
    ~title:"Rollup node predownloads the kernel of an announced upgrade"
    ~tags:[]
  @@
  fun {node; client; sc_rollup_node; sc_rollup_address; l1_contracts; kernel; _}
      _protocol
    ->
  let upgrade_to = upgrade_target kernel in
  let* expected_root_hash, expected_files =
    expected_kernel_preimages upgrade_to
  in
  let provider_port = Port.fresh () in
  let pre_images_endpoint =
    sf "http://%s:%d" Constant.default_host provider_port
  in
  Sc_rollup_helpers.serve_files
    ~name:"preimages_server"
    ~port:provider_port
    ~root:(Sc_rollup_node.data_dir sc_rollup_node // "wasm_2_0_0")
  @@ fun () ->
  (* The pre-images directory starts empty: the original kernel comes from the
     endpoint as well. *)
  let* rollup_node =
    make_predownloading_rollup_node ~node ~client sc_rollup_node
  in
  let* () =
    run_predownloading_rollup_node
      ~pre_images_endpoint
      ~sc_rollup_address
      rollup_node
  in
  let started =
    Sc_rollup_node.wait_for_predownload_kernel_started rollup_node
  in
  let downloaded =
    Sc_rollup_node.wait_for_predownload_kernel ~timeout:120. rollup_node
  in
  let* root_hash =
    announce_upgrade
      ~upgrade_to
      ~sc_rollup_node
      ~sc_rollup_address
      ~l1_contracts
      ~client
      ~activation_timestamp
      ()
  in
  Check.((root_hash = expected_root_hash) string)
    ~error_msg:"Expected upgrade to %R, got %L" ;
  let* started_root_hash, started_activation_timestamp = started in
  Check.((started_root_hash = expected_root_hash) string)
    ~error_msg:"Expected download of %R to start, got %L" ;
  Check.((started_activation_timestamp = activation_timestamp) string)
    ~error_msg:"Expected activation at %R, got %L" ;
  let* downloaded_root_hash = downloaded in
  let* () = check_upgrade_pending ~kernel rollup_node in
  check_kernel_preimages
    ~rollup_node
    ~root_hash:downloaded_root_hash
    ~expected_root_hash
    ~expected_files ;
  unit

let test_rollup_node_predownload_kernel_retry =
  register_rollup_node_predownload
    ~title:"Rollup node retries to predownload the kernel"
    ~tags:["retry"]
  @@
  fun {node; client; sc_rollup_node; sc_rollup_address; l1_contracts; _}
      _protocol
    ->
  let* expected_root_hash, expected_files =
    expected_kernel_preimages Constant.WASM.evm_kernel
  in
  let provider_port = Port.fresh () in
  let pre_images_endpoint =
    sf "http://%s:%d" Constant.default_host provider_port
  in
  let* rollup_node =
    make_predownloading_rollup_node
      ~copy_preimages:true
      ~node
      ~client
      sc_rollup_node
  in
  let* () =
    run_predownloading_rollup_node
      ~pre_images_endpoint
      ~sc_rollup_address
      rollup_node
  in
  let failed = Sc_rollup_node.wait_for_predownload_kernel_failed rollup_node in
  let* root_hash =
    announce_upgrade
      ~sc_rollup_node
      ~sc_rollup_address
      ~l1_contracts
      ~client
      ~activation_timestamp
      ()
  in
  let* failed_root_hash = failed in
  Check.((failed_root_hash = root_hash) string)
    ~error_msg:"Expected download of %R to fail, got %L" ;
  (* The endpoint comes back: the next attempt succeeds. *)
  Sc_rollup_helpers.serve_files
    ~name:"preimages_server"
    ~port:provider_port
    ~root:(Sc_rollup_node.data_dir sc_rollup_node // "wasm_2_0_0")
  @@ fun () ->
  let* downloaded_root_hash =
    Sc_rollup_node.wait_for_predownload_kernel ~timeout:120. rollup_node
  in
  let* () = check_upgrade_pending rollup_node in
  check_kernel_preimages
    ~rollup_node
    ~root_hash:downloaded_root_hash
    ~expected_root_hash
    ~expected_files ;
  unit

let test_rollup_node_predownload_kernel_restart =
  register_rollup_node_predownload
    ~title:"Rollup node predownloads the kernel of a pending upgrade on restart"
    ~tags:["restart"]
  @@
  fun {node; client; sc_rollup_node; sc_rollup_address; l1_contracts; _}
      _protocol
    ->
  let* expected_root_hash, expected_files =
    expected_kernel_preimages Constant.WASM.evm_kernel
  in
  let provider_port = Port.fresh () in
  let pre_images_endpoint =
    sf "http://%s:%d" Constant.default_host provider_port
  in
  let* rollup_node =
    make_predownloading_rollup_node
      ~copy_preimages:true
      ~node
      ~client
      sc_rollup_node
  in
  let* () =
    run_predownloading_rollup_node
      ~pre_images_endpoint
      ~sc_rollup_address
      rollup_node
  in
  let failed = Sc_rollup_node.wait_for_predownload_kernel_failed rollup_node in
  let* root_hash =
    announce_upgrade
      ~sc_rollup_node
      ~sc_rollup_address
      ~l1_contracts
      ~client
      ~activation_timestamp
      ()
  in
  let* failed_root_hash = failed in
  Check.((failed_root_hash = root_hash) string)
    ~error_msg:"Expected download of %R to fail, got %L" ;
  let* () = Sc_rollup_node.terminate rollup_node in
  (* The pre-images become available while the node is down. *)
  Sc_rollup_helpers.serve_files
    ~name:"preimages_server"
    ~port:provider_port
    ~root:(Sc_rollup_node.data_dir sc_rollup_node // "wasm_2_0_0")
  @@ fun () ->
  let downloaded =
    Sc_rollup_node.wait_for_predownload_kernel ~timeout:120. rollup_node
  in
  let* () =
    Sc_rollup_node.run
      rollup_node
      sc_rollup_address
      [Etherlink; Pre_images_endpoint pre_images_endpoint]
  in
  (* The restarted node reads the pending upgrade on the next head. *)
  let* _ = Rollup.next_rollup_node_level ~sc_rollup_node ~client in
  let* downloaded_root_hash = downloaded in
  let* () = check_upgrade_pending rollup_node in
  check_kernel_preimages
    ~rollup_node
    ~root_hash:downloaded_root_hash
    ~expected_root_hash
    ~expected_files ;
  unit

let test_rollup_node_predownload_kernel_no_endpoint =
  register_rollup_node_predownload
    ~title:"Rollup node without pre-images endpoint does not predownload"
    ~tags:["no_endpoint"]
  @@
  fun {node; client; sc_rollup_node; sc_rollup_address; l1_contracts; _}
      _protocol
    ->
  let* rollup_node =
    make_predownloading_rollup_node
      ~copy_preimages:true
      ~node
      ~client
      sc_rollup_node
  in
  let* () = run_predownloading_rollup_node ~sc_rollup_address rollup_node in
  let started = ref false in
  Sc_rollup_node.on_event rollup_node (fun {name; _} ->
      if name = "smart_rollup_node_predownload_kernel_started.v0" then
        started := true) ;
  let* root_hash =
    announce_upgrade
      ~sc_rollup_node
      ~sc_rollup_address
      ~l1_contracts
      ~client
      ~activation_timestamp
      ()
  in
  let* () =
    repeat 2 (fun () ->
        let* _ = Rollup.next_rollup_node_level ~sc_rollup_node ~client in
        unit)
  in
  let* _ = Sc_rollup_node.wait_sync rollup_node ~timeout:60. in
  let* () = check_upgrade_pending rollup_node in
  Check.is_false !started ~error_msg:"The rollup node should not predownload" ;
  Check.is_false
    (Sys.file_exists
       (Sc_rollup_node.data_dir rollup_node // "wasm_2_0_0" // root_hash))
    ~error_msg:"The root page of the new kernel should not be downloaded" ;
  unit

let test_rollup_node_predownload_kernel_replaced =
  register_rollup_node_predownload
    ~title:"Rollup node predownloads the kernel of a replaced upgrade"
    ~tags:["replaced"]
  @@
  fun {node; client; sc_rollup_node; sc_rollup_address; l1_contracts; _}
      _protocol
    ->
  let replacement = Constant.WASM.debug_kernel in
  let replacement_activation_timestamp = "2020-01-01T00:00:20Z" in
  let* expected_root_hash, expected_files =
    expected_kernel_preimages replacement
  in
  let provider_port = Port.fresh () in
  let pre_images_endpoint =
    sf "http://%s:%d" Constant.default_host provider_port
  in
  Sc_rollup_helpers.serve_files
    ~name:"preimages_server"
    ~port:provider_port
    ~root:(Sc_rollup_node.data_dir sc_rollup_node // "wasm_2_0_0")
  @@ fun () ->
  let* rollup_node =
    make_predownloading_rollup_node ~node ~client sc_rollup_node
  in
  let* () =
    run_predownloading_rollup_node
      ~pre_images_endpoint
      ~sc_rollup_address
      rollup_node
  in
  let first_downloaded =
    Sc_rollup_node.wait_for_predownload_kernel ~timeout:120. rollup_node
  in
  let* first_root_hash =
    announce_upgrade
      ~sc_rollup_node
      ~sc_rollup_address
      ~l1_contracts
      ~client
      ~activation_timestamp
      ()
  in
  let* first_downloaded_root_hash = first_downloaded in
  Check.((first_downloaded_root_hash = first_root_hash) string)
    ~error_msg:"Expected download of %R, got %L" ;
  let started =
    Sc_rollup_node.wait_for_predownload_kernel_started rollup_node
  in
  let downloaded =
    Sc_rollup_node.wait_for_predownload_kernel ~timeout:120. rollup_node
  in
  let* root_hash =
    announce_upgrade
      ~upgrade_to:replacement
      ~sc_rollup_node
      ~sc_rollup_address
      ~l1_contracts
      ~client
      ~activation_timestamp:replacement_activation_timestamp
      ()
  in
  Check.((root_hash <> first_root_hash) string)
    ~error_msg:"The replacement should be another kernel than %R" ;
  let* started_root_hash, started_activation_timestamp = started in
  Check.((started_root_hash = expected_root_hash) string)
    ~error_msg:"Expected download of %R to start, got %L" ;
  Check.(
    (started_activation_timestamp = replacement_activation_timestamp) string)
    ~error_msg:"Expected activation at %R, got %L" ;
  let* downloaded_root_hash = downloaded in
  check_kernel_preimages
    ~rollup_node
    ~root_hash:downloaded_root_hash
    ~expected_root_hash
    ~expected_files ;
  unit

let test_rollup_node_predownload_kernel_activation =
  register_rollup_node_predownload
    ~title:"Rollup node activates an upgrade from the predownloaded kernel"
    ~tags:["activation"]
  @@
  fun {
        node;
        client;
        sc_rollup_node;
        sc_rollup_address;
        l1_contracts;
        sequencer;
        _;
      }
      _protocol
    ->
  let provider_port = Port.fresh () in
  let pre_images_endpoint =
    sf "http://%s:%d" Constant.default_host provider_port
  in
  let* rollup_node, root_hash =
    Sc_rollup_helpers.serve_files
      ~name:"preimages_server"
      ~port:provider_port
      ~root:(Sc_rollup_node.data_dir sc_rollup_node // "wasm_2_0_0")
    @@ fun () ->
    let* rollup_node =
      make_predownloading_rollup_node ~node ~client sc_rollup_node
    in
    let* () =
      run_predownloading_rollup_node
        ~pre_images_endpoint
        ~sc_rollup_address
        rollup_node
    in
    let downloaded =
      Sc_rollup_node.wait_for_predownload_kernel ~timeout:120. rollup_node
    in
    let* root_hash =
      announce_upgrade
        ~sc_rollup_node
        ~sc_rollup_address
        ~l1_contracts
        ~client
        ~activation_timestamp
        ()
    in
    let* downloaded_root_hash = downloaded in
    Check.((downloaded_root_hash = root_hash) string)
      ~error_msg:"Expected download of %R, got %L" ;
    return (rollup_node, root_hash)
  in
  (* The endpoint is down: the activation reads the pre-images directory. *)
  let*@ _ = produce_block ~timestamp:"2020-01-01T00:00:15Z" sequencer in
  let* () = bake_until_sync ~sc_rollup_node ~client ~sequencer () in
  let* _ = Sc_rollup_node.wait_sync rollup_node ~timeout:120. in
  check_kernel_root_hash rollup_node ~expected_root_hash:root_hash

let test_rollup_node_download_kernel_command () =
  Test.register
    ~__FILE__
    ~title:"Rollup node download kernel command"
    ~tags:["rollup_node"; "preimages_endpoint"; "download_kernel"]
    ~uses_admin_client:false
    ~uses_client:false
    ~uses_node:false
    ~uses:
      [
        Constant.octez_smart_rollup_node;
        Constant.WASM.evm_kernel;
        Constant.smart_rollup_installer;
      ]
  @@ fun () ->
  let served_dir = Temp.dir "served_preimages" in
  let* {root_hash; _} =
    prepare_installer_kernel ~preimages_dir:served_dir Constant.WASM.evm_kernel
  in
  let expected_files =
    Sys.readdir served_dir |> Array.to_list |> List.sort compare
  in
  let provider_port = Port.fresh () in
  let pre_images_endpoint =
    sf "http://%s:%d" Constant.default_host provider_port
  in
  Sc_rollup_helpers.serve_files
    ~name:"preimages_server"
    ~port:provider_port
    ~root:served_dir
  @@ fun () ->
  let data_dir = Temp.dir "download_kernel" in
  let* () =
    Process.check
    @@ Sc_rollup_node.spawn_download_kernel
         ~pre_images_endpoint
         ~data_dir
         root_hash
  in
  let files =
    Sys.readdir (data_dir // "wasm_2_0_0") |> Array.to_list |> List.sort compare
  in
  Check.((files = expected_files) (list string))
    ~error_msg:"Expected pre-images %R, got %L" ;
  let upper_case_data_dir = Temp.dir "download_kernel_upper_case" in
  let* () =
    Process.check
    @@ Sc_rollup_node.spawn_download_kernel
         ~pre_images_endpoint
         ~data_dir:upper_case_data_dir
         (String.uppercase_ascii root_hash)
  in
  let files =
    Sys.readdir (upper_case_data_dir // "wasm_2_0_0")
    |> Array.to_list |> List.sort compare
  in
  Check.((files = expected_files) (list string))
    ~error_msg:"Expected pre-images %R from an upper-case root hash, got %L" ;
  let* () =
    Process.check_error
      ~msg:(rex "not a valid kernel root hash")
      (Sc_rollup_node.spawn_download_kernel
         ~pre_images_endpoint
         ~data_dir:(Temp.dir "download_invalid_kernel")
         "00abcd")
  in
  let unknown_root_hash = "00" ^ String.make 64 '0' in
  let* () =
    Process.check_error
      ~msg:(rex "answered 404")
      (Sc_rollup_node.spawn_download_kernel
         ~pre_images_endpoint
         ~data_dir:(Temp.dir "download_unknown_kernel")
         unknown_root_hash)
  in
  let* () =
    Process.check_error
      ~msg:(rex "No pre-images endpoint")
      (Sc_rollup_node.spawn_download_kernel
         ~data_dir:(Temp.dir "download_kernel_no_endpoint")
         root_hash)
  in
  unit

let protocols = [Protocol.Alpha]

let () =
  test_preimages_endpoint protocols ;
  test_preimages_endpoint_retry protocols ;
  test_preimages_endpoint_restart protocols ;
  test_rollup_node_predownload_kernel protocols ;
  test_rollup_node_predownload_kernel_retry protocols ;
  test_rollup_node_predownload_kernel_restart protocols ;
  test_rollup_node_predownload_kernel_no_endpoint protocols ;
  test_rollup_node_predownload_kernel_replaced protocols ;
  test_rollup_node_predownload_kernel_activation protocols ;
  test_rollup_node_download_kernel_command () ;
  test_evm_node_flag [Alpha] ;
  test_make_l2_kernel_installer_config "EVM" ;
  test_make_l2_kernel_installer_config "Michelson" ;
  test_kernel_configs_use_node_paths () ;
  test_sequencer_sandbox () ;
  test_debug_print_store_schemas () ;
  test_man () ;
  test_describe_config () ;
  test_configuration_service [Protocol.Alpha] ;
  test_init_config_network "mainnet" ;
  test_init_config_network "testnet" ;
  test_kernel_activation_dry_run_success [Alpha] ;
  test_kernel_activation_dry_run_failure [Alpha]
