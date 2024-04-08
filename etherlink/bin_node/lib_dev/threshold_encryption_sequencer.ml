(*****************************************************************************)
(*                                                                           *)
(* SPDX-License-Identifier: MIT                                              *)
(* Copyright (c) 2023 Nomadic Labs <contact@nomadic-labs.com>                *)
(*                                                                           *)
(*****************************************************************************)

module MakeBackend (Ctxt : sig
  val smart_rollup_address : Tezos_crypto.Hashed.Smart_rollup_address.t
end) : Services_backend_sig.Backend = struct
  module Reader = struct
    let read path = Evm_context.inspect path
  end

  module TxEncoder = struct
    type transactions = string list

    type messages = transactions

    let encode_transactions ~smart_rollup_address:_ ~transactions:_ =
      assert false
  end

  module Publisher = struct
    type messages = TxEncoder.messages

    let publish_messages ~timestamp:_ ~smart_rollup_address:_ ~messages:_ =
      assert false
  end

  module SimulatorBackend = struct
    let simulate_and_read ~input =
      let open Lwt_result_syntax in
      let* raw_insights = Evm_context.execute_and_inspect input in
      match raw_insights with
      | [Some bytes] -> return bytes
      | _ -> Error_monad.failwith "Invalid insights format"
  end

  let smart_rollup_address =
    Tezos_crypto.Hashed.Smart_rollup_address.to_string Ctxt.smart_rollup_address
end

module Make (Ctxt : sig
  val smart_rollup_address : Tezos_crypto.Hashed.Smart_rollup_address.t
end) =
  Services_backend_sig.Make (MakeBackend (Ctxt))

let install_finalizer_seq server private_server =
  let open Lwt_syntax in
  Lwt_exit.register_clean_up_callback ~loc:__LOC__ @@ fun exit_status ->
  let* () = Events.shutdown_node ~exit_status in
  let* () = Tezos_rpc_http_server.RPC_server.shutdown server in
  let* () = Events.shutdown_rpc_server ~private_:false in
  let* () =
    Option.iter_s
      (fun private_server ->
        let* () = Tezos_rpc_http_server.RPC_server.shutdown private_server in
        Events.shutdown_rpc_server ~private_:true)
      private_server
  in
  Helpers.unwrap_error_monad @@ fun () ->
  let open Lwt_result_syntax in
  let* () = Tx_pool.shutdown () in
  let* () = Evm_events_follower.shutdown () in
  let* () = Blueprints_publisher.shutdown () in
  return_unit

let callback_log server conn req body =
  let open Cohttp in
  let open Lwt_syntax in
  let uri = req |> Request.uri |> Uri.to_string in
  let meth = req |> Request.meth |> Code.string_of_method in
  let* body_str = body |> Cohttp_lwt.Body.to_string in
  let* () = Events.callback_log ~uri ~meth ~body:body_str in
  Tezos_rpc_http_server.RPC_server.resto_callback
    server
    conn
    req
    (Cohttp_lwt.Body.of_string body_str)

let start_server
    Configuration.
      {
        rpc_addr;
        rpc_port;
        cors_origins;
        cors_headers;
        max_active_connections;
        _;
      } ~directory ~private_info =
  let open Lwt_result_syntax in
  let open Tezos_rpc_http_server in
  let p2p_addr = P2p_addr.of_string_exn rpc_addr in
  let host = Ipaddr.V6.to_string p2p_addr in
  let node = `TCP (`Port rpc_port) in
  let acl = RPC_server.Acl.allow_all in
  let cors =
    Resto_cohttp.Cors.
      {allowed_headers = cors_headers; allowed_origins = cors_origins}
  in
  let server =
    RPC_server.init_server
      ~acl
      ~cors
      ~media_types:Media_type.all_media_types
      directory
  in
  let private_info =
    Option.map
      (fun (private_directory, private_rpc_port) ->
        let private_server =
          RPC_server.init_server
            ~acl
            ~cors
            ~media_types:Media_type.all_media_types
            private_directory
        in
        (private_server, private_rpc_port))
      private_info
  in
  let private_server = Option.map fst private_info in
  Lwt.catch
    (fun () ->
      let*! () =
        RPC_server.launch
          ~max_active_connections
          ~host
          server
          ~callback:(callback_log server)
          node
      in
      let*! () =
        Option.iter_s
          (fun (private_server, private_rpc_port) ->
            let host = Ipaddr.V4.(to_string localhost) in
            let*! () =
              RPC_server.launch
                ~max_active_connections
                ~host
                private_server
                ~callback:(callback_log private_server)
                (`TCP (`Port private_rpc_port))
            in
            Events.private_server_is_ready
              ~rpc_addr:host
              ~rpc_port:private_rpc_port)
          private_info
      in
      let*! () = Events.is_ready ~rpc_addr ~rpc_port in
      return (server, private_server))
    (fun _ -> return (server, private_server))

let loop_sequencer
    (blueprint_watcher :
      (Blueprint_types.t * Ethereum_types.hash trace * int) Lwt_stream.t) =
  let open Lwt_result_syntax in
  let rec loop () =
    let*! ( {payload; number = Qty number; timestamp},
            delayed_transactions,
            _number_of_transactions ) =
      Lwt_stream.next blueprint_watcher
    in
    let* () =
      Evm_context.apply_blueprint timestamp payload delayed_transactions
    in
    let* () = Blueprints_publisher.publish number payload in
    loop ()
  in
  loop ()

let pull_block ~force ~timestamp blueprint_producer blueprint_watcher =
  let open Lwt_result_syntax in
  let* blueprint_opt =
    Blueprint_producer.Local_client.make_blueprint
      ~timestamp
      ~force
      blueprint_producer
  in
  let did_produce_blueprint = Option.is_some blueprint_opt in
  if did_produce_blueprint then
    let*! ( Blueprint_types.{payload; number = Qty number; timestamp},
            delayed_transactions,
            number_of_transactions ) =
      Lwt_stream.next blueprint_watcher
    in
    let* () =
      Evm_context.apply_blueprint timestamp payload delayed_transactions
    in
    let* () = Blueprints_publisher.publish number payload in
    return number_of_transactions
  else return 0

let main ~data_dir ~rollup_node_endpoint ~max_blueprints_lag
    ~max_blueprints_ahead ~max_blueprints_catchup ~catchup_cooldown
    ?(genesis_timestamp = Helpers.now ()) ~cctxt ~sequencer
    ~(configuration : Configuration.t) ?kernel () =
  let open Lwt_result_syntax in
  let open Configuration in
  let* smart_rollup_address =
    Rollup_services.smart_rollup_address rollup_node_endpoint
  in
  let*? sequencer_config = Configuration.sequencer_config_exn configuration in
  let* status =
    Evm_context.start
      ?kernel_path:kernel
      ~data_dir
      ~preimages:sequencer_config.preimages
      ~preimages_endpoint:sequencer_config.preimages_endpoint
      ~smart_rollup_address
      ~fail_on_missing_blueprint:true
      ()
  in
  let*! head = Evm_context.head_info () in
  let (Qty next_blueprint_number) = head.next_blueprint_number in
  let smart_rollup_address_typed =
    Tezos_crypto.Hashed.Smart_rollup_address.of_string_exn smart_rollup_address
  in
  let module Sequencer = Make (struct
    let smart_rollup_address = smart_rollup_address_typed
  end) in
  let blueprint_producer_parameters =
    Blueprint_producer.
      {
        rollup_node = (module Sequencer);
        smart_rollup_address;
        sequencer_sk = sequencer;
        cctxt;
        maximum_delayed_transaction_size = 4096;
        maximum_number_of_chunks = sequencer_config.max_number_of_chunks;
        tx_timeout_limit = configuration.tx_pool_timeout_limit;
        time_between_blocks = sequencer_config.time_between_blocks;
        min_time_between_blocks = 0.5;
      }
  in
  let blueprint_producer =
    Blueprint_producer.Local_client.init blueprint_producer_parameters
  in
  let* () =
    Blueprints_publisher.start
      ~rollup_node_endpoint
      ~max_blueprints_lag
      ~max_blueprints_ahead
      ~max_blueprints_catchup
      ~catchup_cooldown
      ~latest_level_seen:(Z.pred next_blueprint_number)
      ~lock_tx_pool:(fun () ->
        Blueprint_producer.Local_client.lock_tx_pool blueprint_producer)
      ~unlock_tx_pool:(fun () ->
        Blueprint_producer.Local_client.unlock_tx_pool blueprint_producer)
      ()
  in
  let* () =
    if status = Created then
      (* Create the first empty block. *)
      let* genesis =
        Sequencer_blueprint.create
          ~cctxt
          ~sequencer_key:sequencer
          ~timestamp:genesis_timestamp
          ~smart_rollup_address
          ~transactions:[]
          ~delayed_transactions:[]
          ~number:Ethereum_types.(Qty Z.zero)
          ~parent_hash:Ethereum_types.genesis_parent_hash
      in
      let* () = Evm_context.apply_blueprint genesis_timestamp genesis [] in
      Blueprints_publisher.publish Z.zero genesis
    else return_unit
  in
  let blueprint_watcher, _stopper =
    Blueprint_producer.Local_client.monitor_blueprints blueprint_producer
  in
  let* () = Blueprint_producer.Local_client.start blueprint_producer in
  let* () =
    Evm_events_follower.start
      {rollup_node_endpoint; filter_event = (fun _ -> true)}
  in
  let () = Rollup_node_follower.start ~proxy:false ~rollup_node_endpoint in
  let directory =
    Services.directory configuration ((module Sequencer), smart_rollup_address)
  in
  let directory =
    directory |> Evm_services.register smart_rollup_address_typed
  in
  let produce_block = pull_block blueprint_producer blueprint_watcher in
  let private_info =
    Option.map
      (fun private_rpc_port ->
        let private_directory =
          Services.private_directory
            configuration
            ((module Sequencer), smart_rollup_address)
            ~produce_block
        in
        (private_directory, private_rpc_port))
      sequencer_config.private_rpc_port
  in
  let* server, private_server =
    start_server configuration ~directory ~private_info
  in
  let (_ : Lwt_exit.clean_up_callback_id) =
    install_finalizer_seq server private_server
  in
  let* () = loop_sequencer blueprint_watcher in
  return_unit
