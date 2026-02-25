(*****************************************************************************)
(*                                                                           *)
(* SPDX-License-Identifier: MIT                                              *)
(* Copyright (c) 2025 Nomadic Labs <contact@nomadic-labs.com>                *)
(*                                                                           *)
(*****************************************************************************)

let install_finalizer finalizer_public_server finalizer_private_server
    telemetry_cleanup rollup_store =
  let open Lwt_syntax in
  Lwt_exit.register_clean_up_callback ~loc:__LOC__ @@ fun exit_status ->
  let* () = telemetry_cleanup () in
  let* () = Rollup_datadir_follower_mode_events.shutdown () in
  let* () = Events.shutdown_node ~exit_status in
  let* () = finalizer_public_server () in
  let* () = finalizer_private_server () in
  let* () = Rollup_node_datadir.close rollup_store in
  Misc.unwrap_error_monad @@ fun () -> Evm_events_follower.shutdown ()

(** Helper: read a value from a PVM state for use with
    [Etherlink_durable_storage] functions. *)
let read_from_state evm_state path =
  let open Lwt_result_syntax in
  let*! res = Evm_state.inspect evm_state path in
  return res

(** [store_block_data ~chain_family store evm_state block] extracts
    receipts and transaction objects from the PVM state and stores the
    block and its transactions in our SQLite store. *)
let store_block_data store evm_state block =
  let open Lwt_result_syntax in
  Evm_store.use store @@ fun conn ->
  let* () = Evm_store.Blocks.store conn block in
  match block.Ethereum_types.transactions with
  | Ethereum_types.TxHash hashes ->
      let* storage_version =
        Durable_storage.storage_version (read_from_state evm_state)
      in
      if not (Storage_version.legacy_storage_compatible ~storage_version) then
        let* receipts =
          Etherlink_durable_storage.current_transactions_receipts
            block.hash
            storage_version
            (read_from_state evm_state)
        in
        let* transaction_objects =
          Etherlink_durable_storage.current_transactions_objects
            ~block_hash:block.hash
            storage_version
            (read_from_state evm_state)
        in
        let mismatch_error =
          error_of_fmt
            "Inconsistent durable storage: %d receipts and %d transaction \
             objects for block %a"
            (List.length receipts)
            (List.length transaction_objects)
            Ethereum_types.pp_block_hash
            block.hash
        in
        let* receipts_and_objects =
          List.fold_left2_es
            ~when_different_lengths:(TzTrace.make mismatch_error)
            (fun acc receipt object_ -> return ((object_, receipt) :: acc))
            []
            receipts
            transaction_objects
        in
        List.iter_es
          (fun (object_, receipt) ->
            let info = Transaction_info.of_receipt_and_object receipt object_ in
            Evm_store.Transactions.store conn info)
          receipts_and_objects
      else
        List.iter_es
          (fun hash ->
            let* receipt =
              let* receipt_opt =
                Etherlink_durable_storage.transaction_receipt
                  (read_from_state evm_state)
                  ~block_hash:block.hash
                  hash
              in
              match receipt_opt with
              | Some receipt -> return receipt
              | None ->
                  failwith "Receipt missing for %a" Ethereum_types.pp_hash hash
            in
            let* object_ =
              let* object_opt =
                Etherlink_durable_storage.transaction_object
                  (read_from_state evm_state)
                  hash
              in
              match object_opt with
              | Some object_ -> return object_
              | None ->
                  failwith "Object missing for %a" Ethereum_types.pp_hash hash
            in
            let info = Transaction_info.of_receipt_and_object receipt object_ in
            Evm_store.Transactions.store conn info)
          hashes
  | TxFull _ -> assert false

(** [index_single_block ~chain_family ~store ~l1_level ~context_hash
    evm_state] extracts the current block from the PVM state and indexes
    it in the EVM node's SQLite store. *)
let index_single_block ~chain_family ~store ~l1_level ~context_hash evm_state =
  let open Lwt_result_syntax in
  let root = Durable_storage_path.root_of_chain_family chain_family in
  let* block_opt =
    Evm_state.retrieve_block_at_root ~chain_family ~root evm_state
  in
  match block_opt with
  | None ->
      failwith
        "Block expected in PVM state after execution at L1 level %ld"
        l1_level
  | Some block ->
      let block_number = L2_types.block_number block in
      let (Ethereum_types.Qty bn) = block_number in
      (* Store block data (block + transactions) *)
      let* () =
        match block with
        | L2_types.Eth eth_block -> store_block_data store evm_state eth_block
        | _ -> return_unit
      in
      (* Store context hash mapping *)
      let* () =
        Evm_store.(
          use store @@ fun conn ->
          Context_hashes.store conn block_number context_hash)
      in
      (* Store L1-L2 finalized level mapping *)
      let* () =
        Evm_store.(
          use store @@ fun conn ->
          L1_l2_finalized_levels.store
            conn
            ~l1_level
            ~start_l2_level:block_number
            ~end_l2_level:block_number)
      in
      (* Store L1-L2 levels relationship *)
      let* () =
        Evm_store.(
          use store @@ fun conn ->
          L1_l2_levels_relationships.store
            conn
            ~l1_level
            ~latest_l2_level:block_number)
      in
      let*! () =
        Rollup_datadir_follower_mode_events.block_indexed
          ~block_number:bn
          ~l1_level
      in
      return_unit

(** [apply_blueprints_iteratively ~chain_family ~store ~pool ~config ~data_dir
    ~native_execution_policy ~l1_level ~context_hash ~before_height
    ~blocks_produced evm_state blueprints] applies [blocks_produced]
    blueprints from [blueprints] iteratively on top of [evm_state], extracting
    and indexing each produced block.

    Only the last successfully applied block receives the rollup node's
    [context_hash] in Context_hashes. Blueprint payloads are stored for all
    blocks to enable on-demand state reconstruction. *)
let apply_blueprints_iteratively ~chain_family ~store ~pool ~config ~data_dir
    ~native_execution_policy ~l1_level ~context_hash ~before_height
    ~blocks_produced evm_state blueprints =
  let open Lwt_result_syntax in
  let (Ethereum_types.Qty before_h) = before_height in
  let start_l2_level = Ethereum_types.Qty (Z.succ before_h) in
  let blocks_to_apply = Z.to_int blocks_produced in
  let*! () =
    Rollup_datadir_follower_mode_events.multiple_blocks_produced
      ~blocks_produced
      ~l1_level
      ~start_block:(Z.succ before_h)
  in
  let rec apply_loop state remaining last_block_number = function
    | [] -> return last_block_number
    | _ when remaining <= 0 -> return last_block_number
    | (timestamp, payload) :: rest -> (
        let is_last = remaining = 1 || rest = [] in
        let*? chunks =
          Sequencer_blueprint.chunks_of_external_messages payload
        in
        let chunks = Sequencer_blueprint.unsafe_drop_signatures chunks in
        let* result =
          Evm_state.apply_unsigned_chunks
            ~pool
            ~data_dir
            ~chain_family
            ~config
            ~native_execution_policy
            state
            chunks
        in
        match result with
        | Evm_state.Apply_success {evm_state; block} ->
            let block_number = L2_types.block_number block in
            let (Ethereum_types.Qty bn) = block_number in
            (* Store block data (block + transactions) *)
            let* () =
              match block with
              | L2_types.Eth eth_block ->
                  store_block_data store evm_state eth_block
              | _ -> return_unit
            in
            (* Store blueprint payload for on-demand reconstruction *)
            let blueprint_t : Blueprint_types.t =
              {number = block_number; timestamp; payload}
            in
            let* () =
              Evm_store.(
                use store @@ fun conn -> Blueprints.store conn blueprint_t)
            in
            (* Store context hash only for the last block *)
            let* () =
              if is_last then
                Evm_store.(
                  use store @@ fun conn ->
                  Context_hashes.store conn block_number context_hash)
              else return_unit
            in
            let*! () =
              Rollup_datadir_follower_mode_events.block_indexed
                ~block_number:bn
                ~l1_level
            in
            apply_loop evm_state (remaining - 1) (Some block_number) rest
        | Evm_state.Apply_failure ->
            let error =
              Format.asprintf
                "Blueprint application failed at block %d/%d"
                (blocks_to_apply - remaining + 1)
                blocks_to_apply
            in
            let*! () =
              Rollup_datadir_follower_mode_events.iterative_application_error
                ~l1_level
                ~error
            in
            return last_block_number)
  in
  let* last_block_number =
    apply_loop evm_state blocks_to_apply None blueprints
  in
  (* Store L1-L2 mappings *)
  match last_block_number with
  | None -> return_unit
  | Some end_l2_level ->
      let* () =
        Evm_store.(
          use store @@ fun conn ->
          L1_l2_finalized_levels.store
            conn
            ~l1_level
            ~start_l2_level
            ~end_l2_level)
      in
      Evm_store.(
        use store @@ fun conn ->
        L1_l2_levels_relationships.store
          conn
          ~l1_level
          ~latest_l2_level:end_l2_level)

(** [bootstrap ~chain_family ~store ~irmin_index rollup_store] finds the
    rollup node's finalized L2 block, checks out its context, reads the
    current EVM block, and indexes it as our starting point. Returns the
    finalized L1 level and context hash. *)
let bootstrap ~chain_family ~store ~irmin_index rollup_store =
  let open Lwt_result_syntax in
  let open Octez_smart_rollup_node_store in
  let* finalized_block_opt = Store.L2_blocks.find_finalized rollup_store in
  match finalized_block_opt with
  | None -> failwith "No finalized L2 block found in rollup node store"
  | Some finalized_block ->
      let context_hash = finalized_block.header.context in
      let l1_level = finalized_block.header.level in
      (* Checkout the irmin context *)
      Pvm.Context.reload irmin_index ;
      let*! context = Pvm.Context.checkout_exn irmin_index context_hash in
      let*! evm_state = Pvm.State.get context in
      (* Read the current block number *)
      let root = Durable_storage_path.root_of_chain_family chain_family in
      let*! (Ethereum_types.Qty block_number) =
        Evm_state.current_block_height ~root evm_state
      in
      let*! () =
        Rollup_datadir_follower_mode_events.bootstrap_block block_number
      in
      (* Index the bootstrap block *)
      let* () =
        index_single_block
          ~chain_family
          ~store
          ~l1_level
          ~context_hash
          evm_state
      in
      return (l1_level, context_hash)

(** [make_on_new_head ...] returns a callback to be called after each
    finalized L1 level. It:
    1. Fetches the L2 block info (context hash + inbox messages) for the level
    2. Checks out the previous context from irmin
    3. Executes the kernel on the inbox messages
    4. Extracts and indexes any produced EVM blocks

    For Proxy mode (at most one block per L1 level), the block is extracted
    directly from the post-execution PVM state.

    For Sequencer mode (potentially multiple blocks per L1 level), blueprint
    chunks are parsed from the inbox messages and applied iteratively to
    extract each block's data. Blueprint payloads are stored for on-demand
    state reconstruction. *)
let make_on_new_head ~chain_family ~store ~irmin_index ~pool ~config ~data_dir
    ~native_execution_policy ~prev_context_hash_ref ~next_l1_level_ref
    rollup_store =
 fun () ->
  let open Lwt_result_syntax in
  let l1_level = !next_l1_level_ref in
  next_l1_level_ref := Int32.succ l1_level ;
  let*! res =
    protect @@ fun () ->
    let* info = Rollup_node_datadir.fetch_l2_block_info rollup_store l1_level in
    match info with
    | None ->
        let*! () =
          Rollup_datadir_follower_mode_events.no_block_produced l1_level
        in
        return_unit
    | Some (context_hash, messages) ->
        let prev_ctx_hash = !prev_context_hash_ref in
        (* Reload irmin index to see new commits *)
        Pvm.Context.reload irmin_index ;
        (* Checkout the previous context *)
        let*! prev_context =
          Pvm.Context.checkout_exn irmin_index prev_ctx_hash
        in
        let*! prev_evm_state = Pvm.State.get prev_context in
        (* Read height before execution *)
        let root = Durable_storage_path.root_of_chain_family chain_family in
        let*! before_height =
          Evm_state.current_block_height ~root prev_evm_state
        in
        (* Execute the kernel on the inbox messages *)
        let*! () =
          Rollup_datadir_follower_mode_events.kernel_execution_started l1_level
        in
        let* evm_state =
          Evm_state.execute
            ~pool
            ~data_dir
            ~config
            ~native_execution:false
            prev_evm_state
            (`Inbox messages)
        in
        let*! () =
          Rollup_datadir_follower_mode_events.kernel_execution_completed
            l1_level
        in
        (* Read height after execution *)
        let*! after_height = Evm_state.current_block_height ~root evm_state in
        let (Ethereum_types.Qty before_h) = before_height in
        let (Ethereum_types.Qty after_h) = after_height in
        let blocks_produced = Z.sub after_h before_h in
        if Z.leq blocks_produced Z.zero then (
          (* No block produced *)
          let*! () =
            Rollup_datadir_follower_mode_events.no_block_produced l1_level
          in
          prev_context_hash_ref := context_hash ;
          return_unit)
        else if Z.equal blocks_produced Z.one then (
          (* Single block produced — extract from final state.
             Works for both Proxy mode and single-blueprint Sequencer mode. *)
          let* () =
            index_single_block
              ~chain_family
              ~store
              ~l1_level
              ~context_hash
              evm_state
          in
          prev_context_hash_ref := context_hash ;
          return_unit)
        else
          (* Multiple blocks produced (Sequencer mode) — iterative
             blueprint application. Parse blueprint chunks from the inbox
             messages and apply each one individually to extract per-block
             data. *)
          let blueprints =
            Rollup_node_datadir.parse_and_group_blueprint_chunks messages
          in
          let* () =
            apply_blueprints_iteratively
              ~chain_family
              ~store
              ~pool
              ~config
              ~data_dir
              ~native_execution_policy
              ~l1_level
              ~context_hash
              ~before_height
              ~blocks_produced
              prev_evm_state
              blueprints
          in
          prev_context_hash_ref := context_hash ;
          return_unit
  in
  match res with
  | Ok () -> return_unit
  | Error err ->
      let error_str = Format.asprintf "%a" pp_print_trace err in
      let*! () =
        Rollup_datadir_follower_mode_events.store_read_error
          ~l1_level
          ~error:error_str
      in
      return_unit

let main ?network:_ ?kernel_path:_ ~rollup_node_data_dir
    ~(config : Configuration.t) ~init_from_snapshot:_ () =
  let open Lwt_result_syntax in
  let* telemetry_cleanup =
    Octez_telemetry.Opentelemetry_setup.setup
      ~data_dir:config.data_dir
      ~service_namespace:"evm_node"
      ~service_name:"rollup_datadir_follower"
      ~version:Tezos_version_value.Bin_version.octez_evm_node_version_string
      config.opentelemetry.config
  in
  let rollup_node_endpoint = config.rollup_node_endpoint in
  let* smart_rollup_address_str =
    Rollup_services.smart_rollup_address
      ~keep_alive:config.keep_alive
      ~timeout:config.rpc_timeout
      rollup_node_endpoint
  in
  let smart_rollup_address =
    Tezos_crypto.Hashed.Smart_rollup_address.of_string_exn
      smart_rollup_address_str
  in

  let (Ex_chain_family chain_family) =
    Configuration.retrieve_chain_family
      ~l2_chains:config.experimental_features.l2_chains
  in

  (* Open the rollup node's SQLite store *)
  let* rollup_store = Rollup_node_datadir.init ~rollup_node_data_dir in

  (* Open the rollup node's irmin context directory *)
  let* irmin_index =
    Rollup_node_datadir.open_irmin_context ~rollup_node_data_dir
  in

  (* Initialize EVM node's own SQLite store *)
  let* store =
    Evm_store.init
      ~chain_family:L2_types.EVM
      ~data_dir:config.data_dir
      ~perm:Read_write
      ()
  in

  (* Store metadata if not already present *)
  let* () =
    Evm_store.(
      use store @@ fun conn ->
      let* existing = Metadata.find conn in
      match existing with
      | Some _ -> return_unit
      | None ->
          Metadata.store conn {smart_rollup_address; history_mode = Archive})
  in

  (* Setup kernel execution pool *)
  let pool = Lwt_domain.setup_pool (max 1 (Misc.domain_count_cap () - 4)) in

  (* Get PVM config *)
  let pvm_config =
    Pvm.Kernel.config
      ~preimage_directory:(Configuration.preimages_path config)
      ?preimage_endpoint:config.kernel_execution.preimages_endpoint
      ~kernel_debug:true
      ~destination:smart_rollup_address
      ~trace_host_funs:config.opentelemetry.trace_host_functions
      ()
  in
  let data_dir = config.data_dir in

  (* Create kernel logs directory *)
  let*! () =
    Lwt_utils_unix.create_dir (Evm_state.kernel_logs_directory ~data_dir)
  in

  (* Bootstrap: find the rollup node's finalized L2 block and index it *)
  let* bootstrap_l1_level, initial_context_hash =
    bootstrap ~chain_family ~store ~irmin_index rollup_store
  in

  (* Mutable ref tracking the previous context hash *)
  let prev_context_hash_ref = ref initial_context_hash in

  (* Mutable ref tracking the next L1 level to process *)
  let next_l1_level_ref = ref (Int32.succ bootstrap_l1_level) in

  (* Setup read-only context for RPC serving.
     We point the irmin index at the rollup node's context directory
     and use our own local SQLite store. *)
  let ro_ctxt : Evm_ro_context.t =
    {
      preimages = Configuration.preimages_path config;
      preimages_endpoint = config.kernel_execution.preimages_endpoint;
      native_execution_policy = config.kernel_execution.native_execution_policy;
      data_dir = config.data_dir;
      store;
      smart_rollup_address;
      index = irmin_index;
      finalized_view = config.finalized_view;
      execution_pool = pool;
      trace_host_funs = config.opentelemetry.trace_host_functions;
    }
  in
  let* () = Evm_ro_context.preload_known_kernels ro_ctxt in

  let (module Rpc_backend) = Evm_ro_context.ro_backend ro_ctxt config in

  let* enable_multichain = Evm_ro_context.read_enable_multichain_flag ro_ctxt in
  let* l2_chain_id, _chain_family =
    Rpc_backend.single_chain_id_and_family ~config ~enable_multichain
  in

  Metrics.init
    ~mode:"rollup_datadir_follower"
    ~tx_pool_size_info:(fun () ->
      Lwt_result.return
        Metrics.Tx_pool.{number_of_addresses = 0; number_of_transactions = 0})
    ~smart_rollup_address
    () ;

  let* () =
    Prevalidator.start
      ~max_number_of_chunks:config.sequencer.max_number_of_chunks
      ~chain_family
      Full
      (module Rpc_backend)
  in
  let rpc_server_family = Rpc_types.Single_chain_node_rpc_server chain_family in
  let time_between_blocks = Configuration.Time_between_blocks 10. in
  let tick () = Lwt_result_syntax.return_unit in
  let* finalizer_public_server =
    Rpc_server.start_public_server
      ~mode:Rollup_datadir_follower
      ~l2_chain_id
      ~evm_services:
        Evm_ro_context.(evm_services_methods ro_ctxt time_between_blocks)
      ~rpc_server_family
      ~tick
      config
      ((module Rpc_backend), smart_rollup_address)
  in
  let* finalizer_private_server =
    Rpc_server.start_private_server
      ~mode:Rollup_datadir_follower
      ~rpc_server_family
      ~tick
      config
      ((module Rpc_backend), smart_rollup_address)
  in

  let* () =
    Evm_events_follower.start
      {
        rollup_node_endpoint;
        keep_alive = config.keep_alive;
        rpc_timeout = config.rpc_timeout;
        filter_event = (fun _ -> true);
      }
  in
  let on_new_head =
    make_on_new_head
      ~chain_family
      ~store
      ~irmin_index
      ~pool
      ~config:pvm_config
      ~data_dir
      ~native_execution_policy:config.kernel_execution.native_execution_policy
      ~prev_context_hash_ref
      ~next_l1_level_ref
      rollup_store
  in
  let () =
    Rollup_node_follower.start
      ~keep_alive:config.keep_alive
      ~on_new_head
      ~rollup_node_endpoint
      ~rollup_node_endpoint_timeout:config.rpc_timeout
      ()
  in

  let (_ : Lwt_exit.clean_up_callback_id) =
    install_finalizer
      finalizer_public_server
      finalizer_private_server
      telemetry_cleanup
      rollup_store
  in

  let*! () = Rollup_datadir_follower_mode_events.started () in

  let task, _resolver = Lwt.task () in
  let*! () = task in
  return_unit
