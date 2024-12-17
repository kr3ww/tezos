(*****************************************************************************)
(*                                                                           *)
(* SPDX-License-Identifier: MIT                                              *)
(* SPDX-FileCopyrightText: 2024 Nomadic Labs <contact@nomadic-labs.com>      *)
(*                                                                           *)
(*****************************************************************************)

let create_dir ?runner dir =
  let* () = Process.spawn ?runner "rm" ["-rf"; dir] |> Process.check in
  let* () = Process.spawn ?runner "mkdir" ["-p"; dir] |> Process.check in
  Lwt.return_unit

module Node = struct
  include Tezt_tezos.Node

  module Agent = struct
    let create ?(arguments = []) ?data_dir
        ?(path = Uses.path Constant.octez_node) ?name agent =
      let* path = Agent.copy agent ~source:path in
      let runner = Agent.runner agent in
      let rpc_port = Agent.next_available_port agent in
      let net_port = Agent.next_available_port agent in
      let metrics_port = Agent.next_available_port agent in
      create
        ?data_dir
        ?name
        ~path
        ?runner
        ~rpc_port
        ~net_port
        ~metrics_port
        arguments
      |> Lwt.return

    let init ?(arguments = []) ?data_dir ?(path = Uses.path Constant.octez_node)
        ?name agent =
      let runner = Agent.runner agent in
      let* path = Agent.copy agent ~source:path in
      let rpc_port = Agent.next_available_port agent in
      let net_port = Agent.next_available_port agent in
      let metrics_port = Agent.next_available_port agent in
      init
        ?name
        ?data_dir
        ~path
        ?runner
        ~rpc_port
        ~net_port
        ~metrics_port
        ~event_level:`Notice
        arguments
  end
end

module Yes_wallet = struct
  include Tezt_tezos.Yes_wallet

  module Agent = struct
    let create ?(path = Uses.path Constant.yes_wallet) ?name agent =
      let* path = Agent.copy agent ~source:path in
      let runner = Agent.runner agent in
      Lwt.return (create ?runner ~path ?name ())
  end
end

module Dal_node = struct
  include Tezt_tezos.Dal_node

  module Agent = struct
    let create_from_endpoint ?net_port
        ?(path = Uses.path Constant.octez_dal_node |> Filename.basename) ?name
        ?rpc_port ~l1_node_endpoint agent =
      let* path = Agent.copy agent ~source:path in
      let runner = Agent.runner agent in
      let rpc_port =
        match rpc_port with
        | None -> Agent.next_available_port agent
        | Some rpc_port -> rpc_port
      in
      let net_port =
        match net_port with
        | None -> Agent.next_available_port agent
        | Some port -> port
      in
      let metrics_port = Agent.next_available_port agent in
      let metrics_addr = Format.asprintf "0.0.0.0:%d" metrics_port in
      let listen_addr = Format.asprintf "0.0.0.0:%d" net_port in
      create_from_endpoint
        ?name
        ~path
        ?runner
        ~rpc_port
        ~metrics_addr
        ~listen_addr
        ~l1_node_endpoint
        ()
      |> Lwt.return

    let create ?net_port ?path ?name ~node agent =
      create_from_endpoint
        ?net_port
        ?path
        ?name
        ~l1_node_endpoint:(Node.as_rpc_endpoint node)
        agent

    let run ?(memtrace = false) ?event_level dal_node =
      let name = name dal_node in
      let filename =
        Format.asprintf "%s/%s-trace.ctf" (Filename.get_temp_dir_name ()) name
      in
      let env =
        if memtrace then Some (String_map.singleton "MEMTRACE" filename)
        else None
      in
      run ?env ?event_level dal_node
  end
end

module Sc_rollup_node = struct
  include Tezt_tezos.Sc_rollup_node

  module Agent = struct
    let create ?(path = Uses.path Constant.octez_smart_rollup_node) ?name
        ?default_operator ?dal_node ~base_dir agent mode l1_node =
      let* path = Agent.copy agent ~source:path in
      let runner = Agent.runner agent in
      let rpc_port = Agent.next_available_port agent in
      let metrics_port = Agent.next_available_port agent in
      let metrics_addr = "0.0.0.0" in
      create
        ?name
        ?default_operator
        ?dal_node
        ~path
        ?runner
        ~rpc_port
        ~metrics_addr
        ~metrics_port
        ~base_dir
        mode
        l1_node
      |> Lwt.return
  end
end

module Sc_rollup_helpers = struct
  include Sc_rollup_helpers

  module Agent = struct
    let prepare_installer_kernel_with_arbitrary_file ~preimages_dir ?config
        installee agent =
      let* installee = Agent.copy agent ~source:installee in
      let* smart_rollup_installer_path =
        Agent.copy agent ~source:(Uses.path Constant.smart_rollup_installer)
      in
      let runner = Agent.runner agent in
      prepare_installer_kernel_with_arbitrary_file
        ~smart_rollup_installer_path
        ?runner
        ~boot_sector:`Filename
        ~preimages_dir
        ?config
        installee

    let prepare_installer_kernel ~preimages_dir ?config installee agent =
      prepare_installer_kernel_with_arbitrary_file
        ~preimages_dir
        ?config
        (Uses.path installee)
        agent

    let originate_sc_rollup ?hooks ?(burn_cap = Tez.(of_int 9999999)) ?whitelist
        ?(alias = "rollup") ?(src = Constant.bootstrap1.alias) ~kind
        ?(parameters_ty = "string") ~boot_sector client =
      let boot_sector =
        (* FIXME: This is not ideal. A better way would be to extend the
           originate command so that it takes a filename as input and read its
           content (actually maybe the feature already exists). *)
        "file:" ^ boot_sector
      in
      let* sc_rollup =
        Client.Sc_rollup.(
          originate
            ?hooks
            ~burn_cap
            ?whitelist
            ~alias
            ~src
            ~kind
            ~parameters_ty
            ~boot_sector
            client)
      in
      let* () = Lwt_unix.sleep 4. in
      return sc_rollup
  end
end

module Evm_node = struct
  include Tezt_etherlink.Evm_node

  module Agent = struct
    (* Use for compatibility with `tezt-cloud`. *)
    let create ?(path = Uses.path Constant.octez_evm_node) ?name ?data_dir ?mode
        endpoint agent =
      let* path = Agent.copy agent ~source:path in
      let runner = Agent.runner agent in
      let rpc_port = Agent.next_available_port agent in
      create ?name ~path ?runner ?data_dir ~rpc_port ?mode endpoint
      |> Lwt.return

    let init ?patch_config ?name ?mode ?data_dir rollup_node agent =
      let* evm_node = create ?name ?mode ?data_dir rollup_node agent in
      let* () = Process.check @@ spawn_init_config evm_node in
      let* () =
        match patch_config with
        | Some patch_config -> Config_file.update evm_node patch_config
        | None -> unit
      in
      let* () = run evm_node in
      return evm_node

    let make_kernel_installer_config agent =
      let runner = Agent.runner agent in
      make_kernel_installer_config ?runner
  end
end

module Client = struct
  include Client

  let next_name = ref 1

  let fresh_name () =
    let index = !next_name in
    incr next_name ;
    "client" ^ string_of_int index

  let () = Test.declare_reset_function @@ fun () -> next_name := 1

  let get_parameter_file ?additional_bootstrap_accounts
      ?default_accounts_balance ?additional_revealed_bootstrap_accounts
      ?parameter_file protocol =
    if
      Option.is_none additional_bootstrap_accounts
      && Option.is_none additional_revealed_bootstrap_accounts
    then return parameter_file
    else
      let additional_accounts acc ~revealed = function
        | None -> acc
        | Some accounts ->
            List.fold_left
              (fun acc x -> (x, default_accounts_balance, revealed) :: acc)
              acc
              accounts
      in
      let additional_unreveal_bootstrap_accounts =
        additional_accounts [] ~revealed:false additional_bootstrap_accounts
      in
      let additional_bootstrap_accounts =
        additional_accounts
          additional_unreveal_bootstrap_accounts
          ~revealed:true
          additional_revealed_bootstrap_accounts
      in
      let* parameter_file =
        Protocol.write_parameter_file
          ~additional_bootstrap_accounts
          ~base:
            (Option.fold
               ~none:(Either.right protocol)
               ~some:Either.left
               parameter_file)
          []
      in
      return (Some parameter_file)

  module Agent = struct
    let create_with_mode ?(path = Uses.path Constant.octez_client) ?admin_path
        ?name ?color ?base_dir ?dal_node mode agent =
      let* path = Agent.copy agent ~source:path in
      let runner = Agent.runner agent in
      create_with_mode
        ?runner
        ~path
        ?admin_path
        ?name
        ?color
        ?base_dir
        ?dal_node
        mode
      |> Lwt.return

    let create ?(path = Uses.path Constant.octez_client) ?name ?node agent =
      let* path = Agent.copy agent ~source:path in
      let runner = Agent.runner agent in
      let endpoint = Option.map (fun x -> Node x) node in
      create ?runner ?name ~path ?endpoint () |> Lwt.return

    let init_light ?path ?admin_path ?name ?color ?base_dir
        ?(min_agreement = 0.66) ?(nodes_args = []) ?dal_node agent =
      let filter_node_arg = function
        | Node.Connections _ | Synchronisation_threshold _ -> None
        | x -> Some x
      in
      let nodes_args =
        List.filter_map filter_node_arg nodes_args
        @ Node.[Connections 1; Synchronisation_threshold 0]
      in
      let* node1 = Node.Agent.init ~name:"node1" ~arguments:nodes_args agent
      and* node2 = Node.Agent.init ~name:"node2" ~arguments:nodes_args agent in
      let nodes = [node1; node2] in
      let* client =
        create_with_mode
          ?path
          ?admin_path
          ?name
          ?color
          ?base_dir
          ?dal_node
          (Light (min_agreement, List.map (fun n -> Node n) nodes))
          agent
      in
      let* () =
        write_sources_file
          ~min_agreement
          ~uris:
            (List.map
               (fun node ->
                 sf "http://%s:%d" (Node.rpc_host node) (Node.rpc_port node))
               nodes)
          client
      in

      let base_dir = Client.base_dir client in

      let sources_file = base_dir // "sources.json" in

      let json = JSON.parse_file sources_file in
      Log.info "%s" @@ JSON.encode json ;
      Log.info "Importing keys" ;
      Account.write Constant.all_secret_keys ~base_dir ;
      Log.info "Syncing peers" ;
      let* () =
        assert (nodes <> []) ;
        (* endpoint_arg is the first element of the list by default so we sync it
           with all other nodes. *)
        Lwt_list.iter_s
          (fun peer -> Admin.connect_address ~peer client)
          (List.tl nodes)
      in
      return (client, node1, node2)

    let init_with_node ?path ?admin_path ?name ?node_name ?color ?base_dir
        ?(nodes_args = Node.[Connections 0; Synchronisation_threshold 0])
        ?(keys = Constant.all_secret_keys) ?dal_node tag agent =
      match tag with
      | (`Client | `Proxy) as mode ->
          let* node =
            Node.Agent.init ?name:node_name ~arguments:nodes_args agent
          in

          let endpoint = Node node in
          let mode =
            match mode with
            | `Client -> Client (Some endpoint, None)
            | `Proxy -> Proxy endpoint
          in
          let* (client : Client.t) =
            create_with_mode
              ?path
              ?admin_path
              ?name
              ?color
              ?base_dir
              ?dal_node
              mode
              agent
          in

          let base_dir = Client.base_dir client in

          Account.write keys ~base_dir ;

          return (node, client)
      | `Light ->
          let* client, node1, _ =
            init_light
              ?path
              ?admin_path
              ?name
              ?color
              ?base_dir
              ?dal_node
              ~nodes_args
              agent
          in
          return (node1, client)

    let init_with_protocol ?path ?admin_path ?name ?node_name ?color ?base_dir
        ?nodes_args ?additional_bootstrap_account_count
        ?additional_revealed_bootstrap_account_count ?default_accounts_balance
        ?parameter_file ?timestamp ?keys ?dal_node tag ~protocol agent =
      let* node, client =
        init_with_node
          ?path
          ?admin_path
          ?name
          ?node_name
          ?color
          ?base_dir
          ?nodes_args
          ?keys
          ?dal_node
          tag
          agent
      in
      let* additional_bootstrap_accounts =
        match additional_bootstrap_account_count with
        | None -> return None
        | Some n ->
            let* r = stresstest_gen_keys n client in
            return (Some r)
      in
      let* additional_revealed_bootstrap_accounts =
        match additional_revealed_bootstrap_account_count with
        | None -> return None
        | Some n ->
            let* r = stresstest_gen_keys n client in
            return (Some r)
      in
      let* parameter_file =
        get_parameter_file
          ?additional_bootstrap_accounts
          ?default_accounts_balance
          ?additional_revealed_bootstrap_accounts
          ?parameter_file
          (protocol, None)
      in
      let* () = activate_protocol ?parameter_file ~protocol ?timestamp client in
      let* _ = Node.wait_for_level node 1 in
      return (node, client)
  end
end

module Baker = struct
  include Baker

  module Agent = struct
    let init ?env ?name ~delegates ~protocol
        ?(path = Uses.path (Protocol.baker protocol)) ~client ?dal_node
        ?dal_node_timeout_percentage node agent =
      let* path = Agent.copy agent ~source:path in
      let runner = Agent.runner agent in
      init
        ?env
        ?name
        ~event_level:`Notice
        ?runner
        ~path
        ~delegates
        ~protocol
        ?dal_node
        ?dal_node_timeout_percentage
        node
        client
  end
end

module Teztale = struct
  include Teztale

  module Server = struct
    include Teztale.Server

    let run agent ?(path = Uses.path Constant.teztale_server) ?address ?name
        ?port ?users ?admin ?public_directory () =
      let runner = Agent.runner agent in
      let port =
        match port with
        | Some port -> port
        | None -> Agent.next_available_port agent
      in
      let* path = Agent.copy agent ~source:path in
      Teztale.Server.run
        ?runner
        ~path
        ?address
        ~port
        ?name
        ?users
        ?admin
        ?public_directory
        ()
  end

  module Archiver = struct
    include Teztale.Archiver

    let run agent ?(path = Uses.path Constant.teztale_archiver) ?name ~node_port
        user feed =
      let runner = Agent.runner agent in
      let* path = Agent.copy agent ~source:path in
      Teztale.Archiver.run ?runner ~path ?name ~node_port user feed
  end

  type t = {
    agent : Agent.t;
    server : Server.t;
    address : string;
    mutable archivers : Archiver.t list;
  }

  let user ~agent_name ~node_name : user =
    let login = "teztale-archiver-" ^ agent_name ^ "-" ^ node_name in
    {login; password = login}

  let run_server
      ?(path =
        Uses.(path (make ~tag:"codec" ~path:"./octez-teztale-server" ()))) agent
      =
    let public_directory = "/tmp/teztale/public" in
    let* () = create_dir public_directory in
    let aliases_filename =
      Filename.concat public_directory "delegates-aliases.json"
    in
    write_file aliases_filename ~contents:"[]" ;
    let* _ =
      Agent.copy ~source:aliases_filename ~destination:aliases_filename agent
    in
    let* _ =
      Agent.copy
        ~source:"tezt/lib_cloud/teztale-visualisation/index.html"
        ~destination:(Format.asprintf "%s/index.html" public_directory)
        agent
    in
    let* _ =
      Agent.copy
        ~is_directory:true
        ~source:"tezt/lib_cloud/teztale-visualisation/assets"
        ~destination:public_directory
        agent
    in
    let* server = Server.run ~path ~public_directory agent () in
    let address =
      match Agent.point agent with
      | None -> "127.0.0.1"
      | Some point -> fst point
    in
    Lwt.return {agent; server; address; archivers = []}

  let wait_server t = Server.wait_for_readiness t.server

  let add_archiver
      ?(path =
        Uses.(path (make ~tag:"codec" ~path:"./octez-teztale-archiver" ()))) t
      agent ~node_name ~node_port =
    let user = user ~agent_name:(Agent.name agent) ~node_name in
    let feed : interface list =
      [{address = t.address; port = t.server.conf.interface.port}]
    in
    let* () =
      Lwt_result.get_exn
        (Server.add_user
           ?runner:(Agent.runner agent)
           ~public_address:t.address
           t.server
           user)
    in
    let* archiver = Archiver.run agent ~path user feed ~node_port in
    t.archivers <- archiver :: t.archivers ;
    Lwt.return_unit

  let update_alias t ~address ~alias =
    let dir = Option.get t.server.conf.public_directory in
    let filename = Filename.concat dir "delegates-aliases.json" in
    let aliases =
      match JSON.parse_file filename |> JSON.unannotate with
      | exception _ -> []
      | `A aliases -> aliases
      | _ -> assert false
    in
    let update = `O [("alias", `String alias); ("address", `String address)] in
    let aliases = update :: aliases in
    JSON.encode_to_file_u filename (`A aliases) ;
    let* _ =
      Agent.copy ~refresh:true ~source:filename ~destination:filename t.agent
    in
    Lwt.return_unit
end
