let init_simple_etherlink agent =
  let open Tezos in
  let* node = Node.Agent.init agent in

  return node

let make_parameter name = function
  | None -> []
  | Some value -> [([name], `Int value)]

let make_bool_parameter name = function
  | None -> []
  | Some value -> [([name], `Bool value)]

let make_string_parameter name = function
  | None -> []
  | Some value -> [([name], `String value)]

let setup_l1 ?timestamp ?bootstrap_smart_rollups ?bootstrap_contracts
    ?commitment_period ?challenge_window ?timeout ?whitelist_enable
    ?(riscv_pvm_enable = false) ?minimal_block_delay protocol agent =
  let parameters =
    make_parameter "smart_rollup_commitment_period_in_blocks" commitment_period
    @ make_parameter "smart_rollup_challenge_window_in_blocks" challenge_window
    @ make_parameter "smart_rollup_timeout_period_in_blocks" timeout
    @ make_string_parameter
        "minimal_block_delay"
        (Option.map string_of_int minimal_block_delay)
    @ make_string_parameter
        "delay_increment_per_round"
        (Option.map string_of_int minimal_block_delay)
    @ (if Protocol.number protocol >= 018 then
         make_bool_parameter "smart_rollup_private_enable" whitelist_enable
       else [])
    @ [(["smart_rollup_arith_pvm_enable"], `Bool true)]
    @
    if riscv_pvm_enable then [(["smart_rollup_riscv_pvm_enable"], `Bool true)]
    else []
  in
  let base = Either.right (protocol, None) in
  let* parameter_file =
    Protocol.write_parameter_file
      ?bootstrap_smart_rollups
      ?bootstrap_contracts
      ~base
      parameters
  in
  let nodes_args =
    Node.[Synchronisation_threshold 0; History_mode Archive; No_bootstrap_peers]
  in
  Tezos.Client.Agent.init_with_protocol
    ?timestamp
    ~parameter_file
    `Client
    ~protocol
    ~nodes_args
    agent

type setup_mode =
  | Setup_sequencer of {
      return_sequencer : bool;
      time_between_blocks : Tezt_etherlink.Evm_node.time_between_blocks option;
      sequencer : Account.key;
      max_blueprints_ahead : int option;
      block_storage_sqlite3 : bool;
    }
  | Setup_proxy

type l1_contracts = {
  exchanger : string;
  bridge : string;
  admin : string;
  kernel_governance : string;
  kernel_security_governance : string;
  sequencer_governance : string option;
}

type full_evm_setup = {
  node : Node.t;
  client : Client.t;
  sc_rollup_node : Sc_rollup_node.t;
  sc_rollup_address : string;
  originator_key : string;
  rollup_operator_key : string;
  evm_node : Tezos.Evm_node.t;
  produce_block : unit -> (int, Tezt_etherlink.Rpc.error) result Lwt.t;
  endpoint : string;
  l1_contracts : l1_contracts option;
  kernel : string;
  kernel_root_hash : string;
}

let setup_l1_contracts ~admin ?sequencer_admin client =
  let open Tezt_etherlink.Contract_path in
  (* Originates the exchanger. *)
  let* exchanger =
    Client.originate_contract
      ~alias:"exchanger"
      ~amount:Tez.zero
      ~src:Constant.bootstrap1.public_key_hash
      ~init:"Unit"
      ~prg:(exchanger_path ())
      ~burn_cap:Tez.one
      client
  in
  (* Originates the bridge. *)
  let* bridge =
    Client.originate_contract
      ~alias:"evm-bridge"
      ~amount:Tez.zero
      ~src:Constant.bootstrap2.public_key_hash
      ~init:(sf "Pair %S None" exchanger)
      ~prg:(bridge_path ())
      ~burn_cap:Tez.one
      client
  (* Originates the administrator contract. *)
  and* admin_contract =
    Client.originate_contract
      ~alias:"evm-admin"
      ~amount:Tez.zero
      ~src:Constant.bootstrap3.public_key_hash
      ~init:(sf "%S" admin.Account.public_key_hash)
      ~prg:(admin_path ())
      ~burn_cap:Tez.one
      client
  (* Originates the governance contract (using the administrator contract). *)
  and* kernel_governance =
    Client.originate_contract
      ~alias:"kernel-governance"
      ~amount:Tez.zero
      ~src:Constant.bootstrap4.public_key_hash
      ~init:(sf "%S" admin.Account.public_key_hash)
      ~prg:(admin_path ())
      ~burn_cap:Tez.one
      client
  (* Originates the governance contract (using the administrator contract). *)
  and* kernel_security_governance =
    Client.originate_contract
      ~alias:"security-governance"
      ~amount:Tez.zero
      ~src:Constant.bootstrap5.public_key_hash
      ~init:(sf "%S" admin.Account.public_key_hash)
      ~prg:(admin_path ())
      ~burn_cap:Tez.one
      client
  in
  let* () = Client.bake_for_and_wait ~keys:[] client in

  (* Originates the sequencer administrator contract. *)
  let* sequencer_governance =
    match sequencer_admin with
    | Some sequencer_admin ->
        let* sequencer_admin =
          Client.originate_contract
            ~alias:"evm-sequencer-admin"
            ~amount:Tez.zero
            ~src:Constant.bootstrap1.public_key_hash
            ~init:(sf "%S" sequencer_admin.Account.public_key_hash)
            ~prg:(admin_path ())
            ~burn_cap:Tez.one
            client
        in
        let* () = Client.bake_for_and_wait ~keys:[] client in
        return (Some sequencer_admin)
    | None -> return None
  in
  return
    {
      exchanger;
      bridge;
      admin = admin_contract;
      kernel_governance;
      sequencer_governance;
      kernel_security_governance;
    }

let pvm_kind = "wasm_2_0_0"

let setup_evm_kernel ?additional_config ?(setup_kernel_root_hash = true)
    ?(kernel = Tezt_etherlink.Kernel.Latest)
    ?(originator_key = Constant.bootstrap1.public_key_hash)
    ?(rollup_operator_key = Constant.bootstrap1.public_key_hash) ?chain_id
    ?(bootstrap_accounts =
      List.map
        (fun account -> account.Tezt_etherlink.Eth_account.address)
        (Array.to_list Tezt_etherlink.Eth_account.bootstrap_accounts))
    ?(with_administrator = true) ?da_fee_per_byte ?minimum_base_fee_per_gas
    ~admin ?sequencer_admin ?commitment_period ?challenge_window ?timestamp
    ?tx_pool_timeout_limit ?tx_pool_addr_limit ?tx_pool_tx_per_addr_limit
    ?max_number_of_chunks ?(setup_mode = Setup_proxy)
    ?(force_install_kernel = true) ?whitelist ?maximum_allowed_ticks
    ?(enable_dal = false) ?dal_slots protocol agent =
  let _, kernel_installee = Tezt_etherlink.Kernel.to_uses_and_tags kernel in
  let* node, client =
    setup_l1 ?commitment_period ?challenge_window ?timestamp protocol agent
  in
  let* dal_node =
    if enable_dal then
      let* dal_node = Tezos.Dal_node.Agent.create ~node agent in
      let* () = Dal_node.init_config ?producer_profiles:dal_slots dal_node in
      let* () = Dal_node.run ~wait_ready:true dal_node in
      some dal_node
    else none
  in
  let client = Tezos.Client.with_dal_node client ?dal_node in
  let* l1_contracts =
    match admin with
    | Some admin ->
        let* res = setup_l1_contracts ~admin ?sequencer_admin client in
        return (Some res)
    | None -> return None
  in

  let* kernel_root_hash =
    if setup_kernel_root_hash then
      let* {root_hash; _} =
        Tezos.Sc_rollup_helpers.Agent.prepare_installer_kernel
          ~preimages_dir:(Temp.dir "ignored_preimages")
          kernel_installee
          agent
      in
      return (Some root_hash)
    else return None
  in
  (* If a L1 bridge was set up, we make the kernel aware of the address. *)
  let* base_config =
    let ticketer = Option.map (fun {exchanger; _} -> exchanger) l1_contracts in
    let administrator =
      if with_administrator then
        Option.map (fun {admin; _} -> admin) l1_contracts
      else None
    in
    let kernel_governance =
      Option.map (fun {kernel_governance; _} -> kernel_governance) l1_contracts
    in
    let kernel_security_governance =
      Option.map
        (fun {kernel_security_governance; _} -> kernel_security_governance)
        l1_contracts
    in
    let sequencer =
      match setup_mode with
      | Setup_proxy -> None
      | Setup_sequencer {sequencer; _} -> Some sequencer.public_key
    in
    let output_config = Temp.file "config.yaml" in
    let*! () =
      Tezt_etherlink.Evm_node.make_kernel_installer_config
        ?chain_id
        ~mainnet_compat:false
        ~remove_whitelist:Option.(is_some whitelist)
        ?kernel_root_hash
        ~bootstrap_accounts
        ?da_fee_per_byte
        ?minimum_base_fee_per_gas
        ?ticketer
        ?administrator
        ?kernel_governance
        ?kernel_security_governance
        ?sequencer
        ?sequencer_governance:
          (Option.bind l1_contracts (fun {sequencer_governance; _} ->
               sequencer_governance))
        ?maximum_allowed_ticks
        ~output:output_config
        ~enable_dal
        ?dal_slots
        ()
    in
    match additional_config with
    | Some config -> return @@ `Both (config, output_config)
    | None -> return @@ `Path output_config
  in
  let sc_rollup_node =
    Sc_rollup_node.create
      Operator
      node
      ~base_dir:(Client.base_dir client)
      ~default_operator:rollup_operator_key
      ?dal_node
  in
  (* Start a rollup node *)
  let preimages_dir =
    Filename.concat (Sc_rollup_node.data_dir sc_rollup_node) "wasm_2_0_0"
  in
  let* {output; root_hash; _} =
    Tezos.Sc_rollup_helpers.Agent.prepare_installer_kernel
      ~preimages_dir
      ~config:base_config
      kernel_installee
      agent
  in
  let* sc_rollup_address =
    Tezos.Sc_rollup_helpers.Agent.originate_sc_rollup
      ?whitelist
      ~kind:pvm_kind
      ~boot_sector:("file:" ^ output)
      ~parameters_ty:Tezt_etherlink.Helpers.evm_type
      ~src:originator_key
      client
  in
  let* () =
    Sc_rollup_node.run sc_rollup_node sc_rollup_address [Log_kernel_debug]
  in
  (* EVM Kernel installation level. *)
  let* () =
    if force_install_kernel then
      let* () = Client.bake_for_and_wait ~keys:[] client in
      let* level = Node.get_level node in
      let* _ =
        Sc_rollup_node.wait_for_level ~timeout:30. sc_rollup_node level
      in
      unit
    else unit
  in
  let patch_config =
    Tezos.Evm_node.patch_config_with_experimental_feature
      ~node_transaction_validation:true
      ()
  in
  let* produce_block, evm_node =
    match setup_mode with
    | Setup_proxy ->
        let mode = Tezos.Evm_node.Proxy in
        let* evm_node =
          Tezos.Evm_node.Agent.init
            ~patch_config
            ~mode
            (Sc_rollup_node.endpoint sc_rollup_node)
            agent
        in
        return
          ( (fun () ->
              let* l =
                Tezt_etherlink.Helpers.next_rollup_node_level
                  ~sc_rollup_node
                  ~client
              in
              return (Ok l)),
            evm_node )
    | Setup_sequencer
        {
          return_sequencer;
          time_between_blocks;
          sequencer;
          max_blueprints_ahead;
          block_storage_sqlite3;
        } ->
        let patch_config =
          Tezos.Evm_node.patch_config_with_experimental_feature
            ~node_transaction_validation:true
            ~block_storage_sqlite3
            ()
        in
        let private_rpc_port = Some (Port.fresh ()) in
        let sequencer_mode =
          Tezos.Evm_node.Sequencer
            {
              initial_kernel = output;
              preimage_dir = Some preimages_dir;
              private_rpc_port;
              time_between_blocks;
              sequencer = sequencer.alias;
              genesis_timestamp = None;
              max_blueprints_lag = None;
              max_blueprints_ahead;
              max_blueprints_catchup = None;
              catchup_cooldown = None;
              max_number_of_chunks;
              wallet_dir = Some (Client.base_dir client);
              tx_pool_timeout_limit;
              tx_pool_addr_limit;
              tx_pool_tx_per_addr_limit;
              dal_slots;
            }
        in
        let* sequencer =
          Tezos.Evm_node.Agent.init
            ~patch_config
            ~mode:sequencer_mode
            (Sc_rollup_node.endpoint sc_rollup_node)
            agent
        in
        let produce_block () = Tezt_etherlink.Rpc.produce_block sequencer in
        if return_sequencer then return (produce_block, sequencer)
        else
          let* evm_node =
            Tezos.Evm_node.Agent.create
              ~data_dir:(Tezos.Evm_node.data_dir sequencer)
              ~mode:(Rpc Tezos.Evm_node.(mode sequencer))
              (Tezos.Evm_node.endpoint sequencer)
              agent
          in
          let* () = Tezos.Evm_node.run evm_node in
          return (produce_block, evm_node)
  in
  let endpoint = Tezos.Evm_node.endpoint evm_node in
  return
    {
      node;
      client;
      sc_rollup_node;
      sc_rollup_address;
      originator_key;
      rollup_operator_key;
      evm_node;
      produce_block;
      endpoint;
      l1_contracts;
      kernel = output;
      kernel_root_hash = root_hash;
    }
