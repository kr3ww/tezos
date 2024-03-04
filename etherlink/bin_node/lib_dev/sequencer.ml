(*****************************************************************************)
(*                                                                           *)
(* SPDX-License-Identifier: MIT                                              *)
(* Copyright (c) 2023 Nomadic Labs <contact@nomadic-labs.com>                *)
(*                                                                           *)
(*****************************************************************************)

module MakeBackend (Ctxt : sig
  val ctxt : Evm_context.t

  val cctxt : Client_context.wallet

  val sequencer_key : Client_keys.sk_uri
end) : Services_backend_sig.Backend = struct
  module READER = struct
    let read path =
      let open Lwt_result_syntax in
      let*! evm_state = Evm_context.evm_state Ctxt.ctxt in
      let*! res = Evm_state.inspect evm_state path in
      return res
  end

  module TxEncoder = struct
    type transactions = {
      raw : string list;
      delayed : Ethereum_types.Delayed_transaction.t list;
    }

    type messages = transactions

    let encode_transactions ~smart_rollup_address:_
        ~(transactions : transactions) =
      let open Result_syntax in
      let delayed_hashes =
        List.map Ethereum_types.Delayed_transaction.hash transactions.delayed
      in
      let hashes =
        List.map
          (fun transaction ->
            let tx_hash_str = Ethereum_types.hash_raw_tx transaction in
            Ethereum_types.(
              Hash Hex.(of_string tx_hash_str |> show |> hex_of_string)))
          transactions.raw
      in
      return (delayed_hashes @ hashes, transactions)
  end

  module Publisher = struct
    type messages = TxEncoder.messages

    let publish_messages ~timestamp ~smart_rollup_address ~messages =
      let open Lwt_result_syntax in
      (* Create the blueprint with the messages. *)
      let* blueprint =
        Sequencer_blueprint.create
          ~sequencer_key:Ctxt.sequencer_key
          ~cctxt:Ctxt.cctxt
          ~timestamp
          ~smart_rollup_address
          ~transactions:messages.TxEncoder.raw
          ~delayed_transactions:messages.TxEncoder.delayed
          ~parent_hash:Ctxt.ctxt.current_block_hash
          ~number:Ctxt.ctxt.next_blueprint_number
      in
      (* Apply the blueprint *)
      let* _ctxt =
        Evm_context.apply_and_publish_blueprint Ctxt.ctxt blueprint
      in
      return_unit
  end

  module SimulatorBackend = struct
    let simulate_and_read ~input =
      let open Lwt_result_syntax in
      let* raw_insights = Evm_context.execute_and_inspect Ctxt.ctxt ~input in
      match raw_insights with
      | [Some bytes] -> return bytes
      | _ -> Error_monad.failwith "Invalid insights format"
  end

  let inject_kernel_upgrade ~payload =
    let open Lwt_result_syntax in
    let*! evm_state = Evm_context.evm_state Ctxt.ctxt in
    let*! evm_state =
      Evm_state.modify
        ~key:Durable_storage_path.kernel_upgrade
        ~value:payload
        evm_state
    in
    let (Qty next) = Ctxt.ctxt.next_blueprint_number in
    let* () =
      Evm_context.commit ~number:(Qty Z.(pred next)) Ctxt.ctxt evm_state
    in
    return_unit

  let inject_sequencer_upgrade ~payload =
    let open Lwt_result_syntax in
    let*! evm_state = Evm_context.evm_state Ctxt.ctxt in
    let*! evm_state =
      Evm_state.modify
        ~key:Durable_storage_path.sequencer_upgrade
        ~value:payload
        evm_state
    in
    let (Qty next) = Ctxt.ctxt.next_blueprint_number in
    let* () =
      Evm_context.commit ~number:(Qty Z.(pred next)) Ctxt.ctxt evm_state
    in
    return_unit
end

module Make (Ctxt : sig
  val ctxt : Evm_context.t

  val cctxt : Client_context.wallet

  val sequencer_key : Client_keys.sk_uri
end) =
  Services_backend_sig.Make (MakeBackend (Ctxt))

let install_finalizer_seq server private_server =
  let open Lwt_syntax in
  Lwt_exit.register_clean_up_callback ~loc:__LOC__ @@ fun exit_status ->
  let* () = Events.shutdown_node ~exit_status in
  let* () = Tezos_rpc_http_server.RPC_server.shutdown server in
  let* () = Events.shutdown_rpc_server ~private_:false in
  let* () = Tezos_rpc_http_server.RPC_server.shutdown private_server in
  let* () = Events.shutdown_rpc_server ~private_:true in
  let* () = Tx_pool.shutdown () in
  let* () = Rollup_node_follower.shutdown () in
  let* () = Evm_events_follower.shutdown () in
  let* () = Blueprints_publisher.shutdown () in
  let* () = Delayed_inbox.shutdown () in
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
        mode = {private_rpc_port; _};
        max_active_connections;
        _;
      } ~directory ~private_directory =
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
  let private_node = `TCP (`Port private_rpc_port) in
  let private_server =
    RPC_server.init_server
      ~acl
      ~cors
      ~media_types:Media_type.all_media_types
      private_directory
  in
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
        RPC_server.launch
          ~max_active_connections
          ~host:Ipaddr.V4.(to_string localhost)
          private_server
          ~callback:(callback_log private_server)
          private_node
      in
      let*! () = Events.is_ready ~rpc_addr ~rpc_port in
      return (server, private_server))
    (fun _ -> return (server, private_server))

let loop_sequencer :
    Configuration.sequencer Configuration.t -> unit tzresult Lwt.t =
 fun config ->
  let open Lwt_result_syntax in
  let time_between_blocks = config.mode.time_between_blocks in
  let rec loop last_produced_block =
    match time_between_blocks with
    | Nothing ->
        (* Bind on a never-resolved promise ensures this call never returns,
           meaning no block will ever be produced. *)
        let task, _resolver = Lwt.task () in
        let*! () = task in
        return_unit
    | Time_between_blocks time_between_blocks ->
        let now = Helpers.now () in
        (* We force if the last produced block is older than [time_between_blocks]. *)
        let force =
          let diff = Time.Protocol.(diff now last_produced_block) in
          diff >= Int64.of_float time_between_blocks
        in
        let* nb_transactions = Tx_pool.produce_block ~force ~timestamp:now in
        let*! () = Lwt_unix.sleep 0.5 in
        if nb_transactions > 0 || force then loop now
        else loop last_produced_block
  in
  let now = Helpers.now () in
  loop now

let find_blueprints_payload store (Ethereum_types.Qty number) =
  let open Lwt_result_syntax in
  let* to_publish = Store.Publishable_blueprints.find store (Qty number) in
  let* to_execute = Store.Executable_blueprints.find store (Qty number) in
  match (to_publish, to_execute) with
  | Some to_publish, Some to_execute ->
      let*? _, delayed_transactions, transactions, timestamp =
        Sequencer_blueprint_decoder.decode_blueprint_from_payload to_publish
      in
      let*? _, _, executable_raw_transactions, _ =
        Sequencer_blueprint_decoder.decode_blueprint_from_payload to_execute
      in
      return
        ( delayed_transactions,
          transactions,
          executable_raw_transactions,
          timestamp )
  | None, Some to_execute ->
      let*! () = Blueprint_events.missing_publishable_blueprint number in
      let*? _, _, executable_raw_transactions, timestamp =
        Sequencer_blueprint_decoder.decode_blueprint_from_payload to_execute
      in
      return
        ([], executable_raw_transactions, executable_raw_transactions, timestamp)
  | _, _ -> failwith "Unrecoverable missing payloads"

let rebase_one_blueprint ~cctxt ~sequencer ~smart_rollup_address ~foreign_store
    (ctxt : Evm_context.t) number =
  let open Lwt_result_syntax in
  let qty_to_z Ethereum_types.(Qty i) = i in
  let*! () = Blueprint_events.rebasing_blueprint (qty_to_z number) in
  let* ( delayed_transactions,
         transactions,
         executable_raw_transactions,
         timestamp ) =
    find_blueprints_payload foreign_store number
  in

  (* Remove the delayed transactions that were already applied (they are not in
     the delayed inbox anymore). *)
  let* delayed_transactions =
    List.filter_map_es (fun (hash_, raw) ->
        let open Ethereum_types in
        let (`Hex hex) = Hex.of_string hash_ in
        let hash_ = Hash (Hex hex) in
        let path = Durable_storage_path.Delayed_transaction.transaction hash_ in
        let*! delayed_candidate = Evm_context.inspect ctxt path in
        if Option.is_some delayed_candidate then
          let*! () =
            Blueprint_events.including_delayed_transaction_during_rebase
              hash_
              (qty_to_z number)
          in
          return (Some Delayed_transaction.{kind = Deposit; hash = hash_; raw})
        else
          let*! () =
            Blueprint_events.dropping_delayed_transaction_during_rebase
              hash_
              (qty_to_z number)
          in
          return None)
    @@ List.take_n
         (List.length delayed_transactions)
         executable_raw_transactions
  in

  let* blueprint =
    Sequencer_blueprint.create
      ~cctxt
      ~sequencer_key:sequencer
      ~timestamp
      ~smart_rollup_address
      ~number:ctxt.next_blueprint_number
      ~parent_hash:ctxt.current_block_hash
      ~delayed_transactions
      ~transactions:(List.map snd transactions)
  in

  let* _ctxt = Evm_context.apply_and_publish_blueprint ctxt blueprint in

  return_unit

let rebase ?from_number ~data_dir ~cctxt ~sequencer ~smart_rollup_address
    ~sqlite_db_path () =
  let open Lwt_result_syntax in
  let* ctxt = Evm_context.load ~data_dir ~smart_rollup_address in
  let (Qty next_blueprint_number) = ctxt.next_blueprint_number in
  let (Qty local_head) = Ethereum_types.Qty (Z.pred next_blueprint_number) in

  let* foreign_store = Store.load (`Path sqlite_db_path) in
  let* foreign_head = Store.Context_hashes.find_latest foreign_store in
  match foreign_head with
  | Some (Qty foreign_head, _) ->
      Format.printf "Foreign head: %a\n%!" Z.pp_print foreign_head ;
      Format.printf "Local head: %a\n%!" Z.pp_print local_head ;

      let rec go number =
        let* () =
          rebase_one_blueprint
            ~cctxt
            ~sequencer
            ~smart_rollup_address
            ~foreign_store
            ctxt
            (Qty number)
        in
        if Z.Compare.(number = foreign_head) then return_unit
        else go Z.(succ number)
      in

      let start =
        match from_number with Some i -> Z.of_int i | None -> local_head
      in

      go start
  | None -> failwith "Nothing to replay"

let main ~data_dir ~rollup_node_endpoint ~max_blueprints_lag
    ~max_blueprints_catchup ~catchup_cooldown
    ?(genesis_timestamp = Helpers.now ()) ~cctxt ~sequencer
    ~(configuration : Configuration.sequencer Configuration.t) ?kernel () =
  let open Lwt_result_syntax in
  let open Configuration in
  let* smart_rollup_address =
    Rollup_services.smart_rollup_address rollup_node_endpoint
  in
  let* ctxt, loaded =
    Evm_context.init
      ?kernel_path:kernel
      ~data_dir
      ~preimages:configuration.mode.preimages
      ~preimages_endpoint:configuration.mode.preimages_endpoint
      ~smart_rollup_address
      ()
  in
  let* () =
    Blueprints_publisher.start
      ~rollup_node_endpoint
      ~max_blueprints_lag
      ~max_blueprints_catchup
      ~catchup_cooldown
      ctxt.store
  in

  let* ctxt =
    if not loaded then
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
      Evm_context.apply_and_publish_blueprint ctxt genesis
    else return ctxt
  in

  let module Sequencer = Make (struct
    let ctxt = ctxt

    let cctxt = cctxt

    let sequencer_key = sequencer
  end) in
  let* () =
    Tx_pool.start
      {rollup_node = (module Sequencer); smart_rollup_address; mode = Sequencer}
  in
  let* () =
    Delayed_inbox.start {rollup_node_endpoint; delayed_inbox_interval = 1}
  in
  let* () =
    Evm_events_follower.start
      {rollup_node_endpoint; backend = (module Sequencer)}
  in
  let* () = Rollup_node_follower.start {rollup_node_endpoint} in
  let directory =
    Services.directory configuration ((module Sequencer), smart_rollup_address)
  in
  let directory = directory |> Evm_services.register ctxt in
  let private_directory =
    Services.private_directory
      configuration
      ((module Sequencer), smart_rollup_address)
  in
  let* server, private_server =
    start_server configuration ~directory ~private_directory
  in
  let (_ : Lwt_exit.clean_up_callback_id) =
    install_finalizer_seq server private_server
  in
  let* () = loop_sequencer configuration in
  return_unit
