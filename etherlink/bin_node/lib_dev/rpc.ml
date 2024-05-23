(*****************************************************************************)
(*                                                                           *)
(* SPDX-License-Identifier: MIT                                              *)
(* Copyright (c) 2024 Nomadic Labs <contact@nomadic-labs.com>                *)
(*                                                                           *)
(*****************************************************************************)

type t = {
  preimages : string;
  preimages_endpoint : Uri.t option;
  data_dir : string;
  store : Evm_store.t;
  smart_rollup_address : Tezos_crypto.Hashed.Smart_rollup_address.t;
}

let store_path ~data_dir = Filename.Infix.(data_dir // "store")

let load ~data_dir ~preimages ?preimages_endpoint () =
  let open Lwt_result_syntax in
  let* store =
    Evm_store.init ~read_only:true ~data_dir ~sqlite_journal_mode:`Identity ()
  in
  let* store = Evm_store.open_connection store in
  let+ smart_rollup_address = Evm_store.Metadata.get store in
  {store; data_dir; preimages; preimages_endpoint; smart_rollup_address}

let find_evm_state ctxt hash =
  let open Lwt_result_syntax in
  let* index =
    Irmin_context.load
      ~cache_size:100_000
      Read_only
      (store_path ~data_dir:ctxt.data_dir)
  in
  let*! context = Irmin_context.checkout_exn index hash in
  let*! res = Irmin_context.PVMState.get context in
  return res

let rec find_irmin_hash ctxt (block : Ethereum_types.Block_parameter.extended) =
  let open Lwt_result_syntax in
  match block with
  | Block_parameter Latest -> (
      let* res = Evm_store.Context_hashes.find_latest ctxt.store in
      match res with
      | Some (_, hash) -> return hash
      | None -> failwith "No state available")
  | Block_parameter Earliest -> (
      let* res = Evm_store.Context_hashes.find_earliest ctxt.store in
      match res with
      | Some (_, hash) -> return hash
      | None -> failwith "No state available")
  | Block_parameter Pending ->
      failwith "Block parameter pending is not supported"
  | Block_parameter (Number number) -> (
      let* res = Evm_store.Context_hashes.find ctxt.store number in
      match res with
      | Some hash -> return hash
      | None ->
          failwith
            "No state available for block %a"
            Ethereum_types.pp_quantity
            number)
  | Block_hash {hash; require_canonical = _} -> (
      (* we use the latest state to read the contents of the block *)
      let* latest_hash = find_irmin_hash ctxt (Block_parameter Latest) in
      let* evm_tree = find_evm_state ctxt latest_hash in
      let*! res =
        Evm_state.inspect evm_tree Durable_storage_path.Block.(by_hash hash)
      in
      match res with
      | Some block_bytes ->
          let block = Ethereum_types.block_from_rlp block_bytes in
          find_irmin_hash ctxt (Block_parameter (Number block.number))
      | None -> failwith "Unknown block %a" Ethereum_types.pp_block_hash hash)

module MakeBackend (Ctxt : sig
  val ctxt : t

  val evm_node_endpoint : Uri.t

  val keep_alive : bool
end) =
struct
  module Reader = struct
    open Ethereum_types.Block_parameter

    let read ?(block = Block_parameter Latest) path =
      let open Lwt_result_syntax in
      let* hash = find_irmin_hash Ctxt.ctxt block in
      let* tree = find_evm_state Ctxt.ctxt hash in
      let*! res = Evm_state.inspect tree path in
      return res
  end

  module TxEncoder = struct
    type transactions = string list

    type messages = string list

    let encode_transactions ~smart_rollup_address:_ ~transactions =
      let open Result_syntax in
      let hashes =
        List.map
          (fun transaction ->
            let tx_hash_str = Ethereum_types.hash_raw_tx transaction in
            Ethereum_types.(
              Hash Hex.(of_string tx_hash_str |> show |> hex_of_string)))
          transactions
      in
      return (hashes, transactions)
  end

  module Publisher = struct
    type messages = TxEncoder.messages

    let check_response =
      let open Rpc_encodings.JSONRPC in
      let open Lwt_result_syntax in
      function
      | {value = Ok _; _} -> return_unit
      | {value = Error {message; _}; _} ->
          failwith "Send_raw_transaction failed with message \"%s\"" message

    let check_batched_response =
      let open Services in
      function
      | Batch l -> List.iter_es check_response l
      | Singleton r -> check_response r

    let send_raw_transaction_method txn =
      let open Rpc_encodings in
      let message =
        Hex.of_string txn |> Hex.show |> Ethereum_types.hex_of_string
      in
      JSONRPC.
        {
          method_ = Send_raw_transaction.method_;
          parameters =
            Some
              (Data_encoding.Json.construct
                 Send_raw_transaction.input_encoding
                 message);
          id = None;
        }

    let publish_messages ~timestamp:_ ~smart_rollup_address:_ ~messages =
      let open Rollup_services in
      let open Lwt_result_syntax in
      let methods = List.map send_raw_transaction_method messages in

      let* response =
        call_service
          ~keep_alive:Ctxt.keep_alive
          ~base:Ctxt.evm_node_endpoint
          (Services.dispatch_service ~path:Resto.Path.root)
          ()
          ()
          (Batch methods)
      in

      let* () = check_batched_response response in

      return_unit
  end

  module SimulatorBackend = struct
    open Ethereum_types.Block_parameter

    let simulate_and_read ?(block = Block_parameter Latest) ~input () =
      let open Lwt_result_syntax in
      let* hash = find_irmin_hash Ctxt.ctxt block in
      let* tree = find_evm_state Ctxt.ctxt hash in
      let config =
        Config.config
          ~preimage_directory:Ctxt.ctxt.preimages
          ?preimage_endpoint:Ctxt.ctxt.preimages_endpoint
          ~kernel_debug:false
          ~destination:Ctxt.ctxt.smart_rollup_address
          ()
      in
      let* raw_insights =
        Evm_state.execute_and_inspect
          ~config
          ~data_dir:Ctxt.ctxt.data_dir
          ~input
          tree
      in
      match raw_insights with
      | [Some bytes] -> return bytes
      | _ -> Error_monad.failwith "Invalid insights format"
  end

  let smart_rollup_address =
    Tezos_crypto.Hashed.Smart_rollup_address.to_string
      Ctxt.ctxt.smart_rollup_address

  let block_param_to_block_number
      (block_param : Ethereum_types.Block_parameter.extended) =
    let open Lwt_result_syntax in
    match block_param with
    | Block_parameter (Number n) -> return n
    | Block_parameter Latest -> (
        let* res = Evm_store.Context_hashes.find_latest Ctxt.ctxt.store in
        match res with
        | Some (latest, _) -> return latest
        | None -> failwith "The EVM node does not have any state available")
    | Block_parameter Earliest -> (
        let* res = Evm_store.Context_hashes.find_earliest Ctxt.ctxt.store in
        match res with
        | Some (earliest, _) -> return earliest
        | None -> failwith "The EVM node does not have any state available")
    | Block_parameter Pending ->
        failwith "Pending block parameter is not supported"
    | Block_hash {hash; _} -> (
        let* irmin_hash = find_irmin_hash Ctxt.ctxt block_param in
        let* evm_state = find_evm_state Ctxt.ctxt irmin_hash in
        let*! bytes =
          Evm_state.inspect evm_state Durable_storage_path.(Block.by_hash hash)
        in
        match bytes with
        | Some bytes ->
            let block = Ethereum_types.block_from_rlp bytes in
            return block.number
        | None -> failwith "Missing block %a" Ethereum_types.pp_block_hash hash)
end

module Make (Base : sig
  val ctxt : t

  val evm_node_endpoint : Uri.t

  val keep_alive : bool
end) =
  Services_backend_sig.Make (MakeBackend (Base))

let rpc_start
    ({rpc_addr; rpc_port; cors_origins; cors_headers; max_active_connections; _} :
      Configuration.t) ~directory =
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
  (* TODO: metrics *)
  let*! () = RPC_server.launch ~max_active_connections ~host server node in
  let*! () = Events.is_ready ~rpc_addr ~rpc_port in
  return server

let install_finalizer_rpc server =
  let open Lwt_syntax in
  Lwt_exit.register_clean_up_callback ~loc:__LOC__ @@ fun exit_status ->
  let* () = Events.shutdown_node ~exit_status in
  let* () = Tezos_rpc_http_server.RPC_server.shutdown server in
  let* () = Events.shutdown_rpc_server ~private_:false in
  Helpers.unwrap_error_monad @@ fun () -> Tx_pool.shutdown ()

let main ~data_dir ~(config : Configuration.t) =
  let open Lwt_result_syntax in
  let* () =
    when_ (config.experimental_features.sqlite_journal_mode <> Wal) @@ fun () ->
    failwith
      "Experimental mode RPC requires the SQLite journal mode \
       (experimental_features.sqlite_journal_mode) to be set to \"wal\""
  in
  (* TODO: better UX than defaulting on the observer node *)
  let*? observer = Configuration.observer_config_exn config in
  let* ctxt =
    load
      ~data_dir
      ~preimages:observer.preimages
      ?preimages_endpoint:observer.preimages_endpoint
      ()
  in
  let rpc_backend =
    (module Make (struct
      let ctxt = ctxt

      let evm_node_endpoint = observer.evm_node_endpoint

      let keep_alive = config.keep_alive
    end) : Services_backend_sig.S)
  in

  (*   let* () = *)
  (*     Tx_pool.start *)
  (*       { *)
  (*         rollup_node = rpc_backend; *)
  (*         smart_rollup_address = *)
  (*           Tezos_crypto.Hashed.Smart_rollup_address.to_b58check *)
  (*             ctxt.smart_rollup_address; *)
  (*         mode = Relay; *)
  (*         tx_timeout_limit = config.tx_pool_timeout_limit; *)
  (*         tx_pool_addr_limit = Int64.to_int config.tx_pool_addr_limit; *)
  (*         tx_pool_tx_per_addr_limit = *)
  (*           Int64.to_int config.tx_pool_tx_per_addr_limit; *)
  (*         max_number_of_chunks = None; *)
  (*       } *)
  (*   in *)
  let directory =
    Services.directory config (rpc_backend, ctxt.smart_rollup_address)
  in
  let directory =
    directory |> Evm_services.register ctxt.smart_rollup_address
  in
  let* server = rpc_start config ~directory in

  let (_ : Lwt_exit.clean_up_callback_id) = install_finalizer_rpc server in

  (*   let* () = *)
  (*     Evm_store.L1_latest_known_level.store ctxt.store (Qty (Z.of_int 10)) 10l *)
  (*   in *)

  (* infinite loop *)
  let p, _ = Lwt.task () in
  p
