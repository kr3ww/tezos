(*****************************************************************************)
(*                                                                           *)
(* SPDX-License-Identifier: MIT                                              *)
(* Copyright (c) 2024 Nomadic Labs <contact@nomadic-labs.com>                *)
(*                                                                           *)
(*****************************************************************************)

let patch_da_fees evm_state =
  Evm_state.modify
    ~key:"/evm/world_state/fees/da_fee_per_byte"
    ~value:(Int.to_string 0)
    evm_state

let patch_kernel ~kernel evm_state =
  let open Lwt_result_syntax in
  let* content, binary = Pvm.Kernel.read_kernel kernel in
  let*! kernel =
    if binary then Lwt.return content else Wasm_utils_functor.wat2wasm content
  in
  let*! evm_state =
    Evm_state.modify ~key:"/kernel/boot.wasm" ~value:kernel evm_state
  in
  return evm_state

let patch_verbosity ~kernel_verbosity evm_state =
  let open Lwt_result_syntax in
  let*! evm_state =
    Evm_state.modify
      ~key:Durable_storage_path.kernel_verbosity
      ~value:(Events.string_from_kernel_log_level kernel_verbosity)
      evm_state
  in
  return evm_state

let alter_evm_state ~disable_da_fees ~kernel ~kernel_verbosity evm_state =
  let open Lwt_result_syntax in
  let*! evm_state =
    if disable_da_fees then patch_da_fees evm_state else Lwt.return evm_state
  in
  let* evm_state =
    match kernel with
    | None -> return evm_state
    | Some kernel -> patch_kernel ~kernel evm_state
  in
  match kernel_verbosity with
  | None -> return evm_state
  | Some kernel_verbosity -> patch_verbosity ~kernel_verbosity evm_state

let make_executor ro_ctxt ~disable_da_fees ~kernel ~kernel_verbosity ?profile ()
    =
  let base_alter = alter_evm_state ~disable_da_fees ~kernel ~kernel_verbosity in
  (module struct
    let replay ?log_file ?profile:p ?alter_evm_state number =
      let open Lwt_result_syntax in
      let profile = match p with Some _ -> p | None -> profile in
      let composed evm_state =
        let* evm_state = base_alter evm_state in
        match alter_evm_state with
        | None -> return evm_state
        | Some f -> f evm_state
      in
      let+ result =
        Evm_ro_context.replay
          ro_ctxt
          ?log_file
          ?profile
          ~alter_evm_state:composed
          Blueprint
          number
      in
      match result with
      | Replay_success {block; evm_state; tezos_block; _} ->
          Evm_state.Apply_success {block; evm_state; tezos_block}
      | Replay_failure -> Apply_failure

    let execute ?alter_evm_state:_ _ _ =
      failwith "execute not supported in trace mode"
  end : Evm_execution.S)

let trace_block ~tracer_kind ~disable_da_fees ?kernel ?kernel_verbosity ~number
    ?profile config =
  let open Lwt_result_syntax in
  let pool = Lwt_domain.setup_pool 1 in
  let* ro_ctxt = Evm_ro_context.load ~pool config in
  Block_storage_setup.enable
    ~keep_alive:config.keep_alive
    ~timeout:config.rpc_timeout
    ro_ctxt.store ;
  let executor =
    make_executor ro_ctxt ~disable_da_fees ~kernel ~kernel_verbosity ?profile ()
  in
  let module Storage : Block_storage_sig.S = struct
    let current_block_number () =
      failwith "current_block_number not supported in trace mode"

    let nth_block ~full_transaction_object level =
      let open Lwt_result_syntax in
      Evm_store.use ro_ctxt.store @@ fun conn ->
      let* block_opt =
        Evm_store.Blocks.find_with_level
          ~full_transaction_object
          conn
          (Qty level)
      in
      match block_opt with
      | None -> failwith "Block %a not found" Z.pp_print level
      | Some block -> return block

    let block_by_hash ~full_transaction_object:_ _ =
      failwith "block_by_hash not supported in trace mode"

    let block_receipts _ = failwith "block_receipts not supported in trace mode"

    let block_range_receipts ?mask:_ _ _ =
      failwith "block_range_receipts not supported in trace mode"

    let transaction_receipt hash =
      Evm_store.use ro_ctxt.store @@ fun conn ->
      Evm_store.Transactions.find_receipt conn hash

    let transaction_object _ =
      failwith "transaction_object not supported in trace mode"
  end in
  let tracer_config = Tracer_types.default_config in
  let config = {tracer_config with tracer = tracer_kind} in
  let* output =
    Tracer.trace_block executor (module Storage) ~block_number:number ~config
  in
  let json =
    Data_encoding.Json.construct Tracer_types.block_output_encoding output
  in
  Format.printf "%a@." Data_encoding.Json.pp json ;
  return_unit

let trace_transaction ~tracer_kind ~disable_da_fees ?kernel ?kernel_verbosity
    ~tx_hash ?profile config =
  let open Lwt_result_syntax in
  let pool = Lwt_domain.setup_pool 1 in
  let* ro_ctxt = Evm_ro_context.load ~pool config in
  Block_storage_setup.enable
    ~keep_alive:config.keep_alive
    ~timeout:config.rpc_timeout
    ro_ctxt.store ;
  let* receipt =
    Evm_store.use ro_ctxt.store @@ fun conn ->
    Evm_store.Transactions.find_receipt conn tx_hash
  in
  let* block_number =
    match receipt with
    | None ->
        let (Ethereum_types.Hash (Hex h)) = tx_hash in
        failwith "Transaction %s not found" h
    | Some Transaction_receipt.{blockNumber; _} -> return blockNumber
  in
  let executor =
    make_executor ro_ctxt ~disable_da_fees ~kernel ~kernel_verbosity ?profile ()
  in
  let tracer_config = Tracer_types.default_config in
  let config = {tracer_config with tracer = tracer_kind} in
  let* output =
    Tracer.trace_transaction
      executor
      ~block_number
      ~transaction_hash:tx_hash
      ~config
  in
  let json = Data_encoding.Json.construct Tracer_types.output_encoding output in
  Format.printf "%a@." Data_encoding.Json.pp json ;
  return_unit

(** [slim_replay_blueprint ~number ?upto config] re-executes each blueprint
    from [number] to [upto] (inclusive) using the WASM kernel, carrying the EVM
    state forward in memory between levels. After each execution the state is
    slimmed (blueprints, transaction receipts, transaction objects removed) and
    the slim result is committed back to the same Irmin store, overwriting the
    [context_hashes] entry in SQLite for that level.

    Only a single Irmin checkout is performed (for the state at level
    [number - 1]); all subsequent levels use the in-memory carry-forward state,
    avoiding the O(N) random-read pattern of the checkout-per-level approach.

    Note: this operation leaves the old fat Irmin objects unreferenced in the
    pack file. A subsequent pack compaction step is required to reclaim disk
    space. *)
let slim_replay_blueprint ~number ?upto config =
  let open Lwt_result_syntax in
  let pool = Lwt_domain.setup_pool 1 in
  let data_dir = config.Configuration.data_dir in
  let* up_to_level =
    match upto with
    | None -> return number
    | Some v ->
        if v < number then
          failwith
            "'upto' must be a level succeeding the initial replayed level"
        else return v
  in
  (* Open Irmin store read-write. *)
  let irmin_path = Evm_state.irmin_store_path ~data_dir in
  let* index =
    Pvm.Context.load
      (module Pvm.Irmin_context)
      ~cache_size:100_000
      ~async_domain:true
      Read_write
      irmin_path
  in
  (* Open SQLite store read-write to update context_hashes. *)
  let* store =
    Evm_store.init ~chain_family:L2_types.EVM ~data_dir ~perm:Read_write ()
  in
  (* Retrieve smart_rollup_address for PVM config. *)
  let* metadata = Evm_store.(use store Metadata.get) in
  let pvm_config =
    Pvm.Kernel.config
      ~destination:metadata.smart_rollup_address
      ~preimage_directory:(Configuration.preimages_path config)
      ?preimage_endpoint:config.kernel_execution.preimages_endpoint
      ~kernel_debug:true
      ()
  in
  let native_execution_policy =
    config.Configuration.kernel_execution.native_execution_policy
  in
  (* Single Irmin checkout: load state at (number - 1). *)
  let starting_level = Ethereum_types.Qty.(pred number) in
  let* starting_hash =
    let* h =
      Evm_store.(
        use store @@ fun conn -> Context_hashes.find conn starting_level)
    in
    match h with
    | Some hash -> return hash
    | None ->
        failwith
          "No context hash for starting level %a"
          Ethereum_types.pp_quantity
          starting_level
  in
  let*! starting_context = Pvm.Context.checkout_exn index starting_hash in
  let*! starting_evm_state = Pvm.State.get starting_context in
  Format.eprintf
    "Slim replay from %a to %a@."
    Ethereum_types.pp_quantity
    number
    Ethereum_types.pp_quantity
    up_to_level ;
  (* Write context holds the mutable Irmin context for slim commits.
     [Pvm.State.set] returns a new context value, so it is threaded through
     the loop as a parameter. *)
  let write_context = Pvm.Context.empty index in
  let rec loop write_context evm_state current =
    if current > up_to_level then return_unit
    else
      let* blueprint =
        Evm_store.(
          use store @@ fun conn -> Blueprints.get_with_events conn current)
      in
      let*? chunks =
        Sequencer_blueprint.chunks_of_external_messages
          blueprint.Blueprint_types.blueprint.payload
      in
      let chunks = Sequencer_blueprint.unsafe_drop_signatures chunks in
      let* apply_result =
        Evm_state.apply_unsigned_chunks
          ~pool
          ~data_dir
          ~chain_family:L2_types.EVM
          ~config:pvm_config
          ~native_execution_policy
          evm_state
          chunks
      in
      match apply_result with
      | Apply_failure ->
          failwith
            "Could not replay blueprint %a"
            Ethereum_types.pp_quantity
            current
      | Apply_success {evm_state = new_evm_state; _} ->
          (* Capture the current block blob before slimming so that it can be
             re-injected into the carry state.  [slim] removes it from the
             Irmin commit, but the kernel needs it to derive the parent hash
             when processing the next blueprint.
             Even when starting from a V<41 state, the kernel runs all pending
             migrations (including V41) inside [apply_unsigned_chunks], which
             moves the block from [blocks/<hash>] to [blocks/current/block].
             So [block_bytes_opt] is always [Some bytes] for normal blocks; the
             [None] branch is only a safety fallback for the genesis state. *)
          let*! block_bytes_opt =
            Evm_state.inspect new_evm_state Evm_state.current_block_path
          in
          let* slim_evm_state = Evm_state.slim new_evm_state in
          let*! write_context = Pvm.State.set write_context slim_evm_state in
          let*! new_hash = Pvm.Context.commit write_context in
          let* () =
            Evm_store.(
              use store @@ fun conn ->
              Context_hashes.store conn current new_hash)
          in
          let (Qty n) = current in
          if Z.rem n (Z.of_int 10_000) = Z.zero then
            Format.eprintf
              "  processed level %a@."
              Ethereum_types.pp_quantity
              current ;
          (* Re-inject block bytes into the carry state for the next iteration.
             The slim commit stored to Irmin has no block blob; the in-memory
             carry state must have it so the kernel can produce the next block. *)
          let*! carry_evm_state =
            match block_bytes_opt with
            | Some bytes ->
                Evm_state.write
                  ~path:Evm_state.current_block_path
                  slim_evm_state
                  bytes
            | None ->
                (* Genesis or empty state: no block blob to re-inject. *)
                Lwt.return slim_evm_state
          in
          loop write_context carry_evm_state Ethereum_types.Qty.(next current)
  in
  loop write_context starting_evm_state number

let replay_blueprint ~strategy ~disable_da_fees ?kernel ?kernel_verbosity
    ~number ?profile ?upto config =
  let open Lwt_result_syntax in
  let pool = Lwt_domain.setup_pool 1 in
  let* up_to_level =
    match upto with
    | None -> return number
    | Some v ->
        if v < number then
          failwith
            "'upto' must be a level succeeding the initial replayed level"
        else return v
  in
  let* ro_ctxt = Evm_ro_context.load ~pool config in
  Block_storage_setup.enable
    ~keep_alive:config.keep_alive
    ~timeout:config.rpc_timeout
    ro_ctxt.store ;
  let alter_evm_state =
    alter_evm_state ~disable_da_fees ~kernel ~kernel_verbosity
  in
  let rec replay_upto ?evm_state current =
    if current > up_to_level then return_unit
    else
      let* apply_result =
        Evm_ro_context.replay
          ?evm_state
          ro_ctxt
          ?profile
          ~alter_evm_state
          strategy
          current
      in
      match apply_result with
      | Replay_success {diverged; process_time; execution_gas; evm_state; _} ->
          let*! () =
            Blueprint_events.blueprint_replayed
              ~execution_gas
              ~process_time
              ~diverged
              current
          in
          replay_upto ~evm_state Ethereum_types.Qty.(next current)
      | Replay_failure ->
          failwith
            "Could not replay blueprint %a"
            Ethereum_types.pp_quantity
            current
  in
  replay_upto number
