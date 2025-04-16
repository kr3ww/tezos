(*****************************************************************************)
(*                                                                           *)
(* SPDX-License-Identifier: MIT                                              *)
(* Copyright (c) 2025 Nomadic Labs <contact@nomadic-labs.com>                *)
(*                                                                           *)
(*****************************************************************************)
open Tezlink_imports

module type Backend = sig
  include Durable_storage.READER

  val block_param_to_block_number :
    Ethereum_types.Block_parameter.extended ->
    Ethereum_types.quantity tzresult Lwt.t

  val tez_nth_block : Z.t -> L2_types.Tezos_block.block tzresult Lwt.t
end

module Mock = struct
  let proto_level = 1

  let validation_passes = 4

  let operations_hash =
    Operation_list_list_hash.of_bytes_exn (Bytes.make 32 '\000')

  let fitness = [Bytes.make 32 '\255']

  let context = Context_hash.of_bytes_exn (Bytes.make 32 '\255')

  let mock_contents : Imported_protocol.Block_header_repr.contents =
    {
      payload_hash = Imported_protocol.Block_payload_hash.zero;
      payload_round = Imported_protocol.Round_repr.zero;
      seed_nonce_hash = None;
      proof_of_work_nonce =
        Bytes.make
          Imported_protocol.Constants_repr.proof_of_work_nonce_size
          '\000';
      per_block_votes =
        {
          liquidity_baking_vote = Per_block_vote_pass;
          adaptive_issuance_vote = Per_block_vote_pass;
        };
    }

  let mock_signature : Imported_protocol.Alpha_context.signature =
    Unknown (Bytes.make Tezos_crypto.Signature.Ed25519.size '\000')

  let mock_protocol_data : Imported_protocol.Block_header_repr.protocol_data =
    {contents = mock_contents; signature = mock_signature}

  let chain_id = Chain_id.of_bytes_exn (Bytes.make Chain_id.size '\000')
end

module Make (Backend : Backend) : Tezlink_backend_sig.S = struct
  let current_level chain block ~offset =
    let open Lwt_result_syntax in
    let* offset =
      (* Tezos l1 requires non-negative offset #7845 *)
      if offset >= 0l then return offset
      else failwith "The specified level offset should be positive."
    in

    (* TODO: #7831
       take chain into account
       For the moment this implementation only supports the main chain, once
       the rpc support of tezlink is more stable, we can add support for other chains *)
    let* () =
      match chain with
      | `Main -> return_unit
      | _ -> failwith "Unsupported chain"
    in

    (* TODO: #7831
       take block into account
       For the moment this implementation only supports the head block, once
       the rpc support of tezlink is more stable, we can add support for other blocks *)
    let* () =
      match block with
      | `Head _ -> return_unit
      | _ -> failwith "Unsupported block"
    in

    let* (Qty current_block_number) =
      Backend.block_param_to_block_number (Block_parameter Latest)
    in

    let current_block_number = Z.to_int32 current_block_number in

    let constants = Tezlink_constants.mainnet in
    let level = Int32.add current_block_number offset in
    return
      Tezos_types.
        {
          level;
          cycle = Int32.div level constants.blocks_per_cycle;
          cycle_position = Int32.rem level constants.blocks_per_cycle;
        }

  let constants chain block =
    let open Lwt_result_syntax in
    (* TODO: #7831
       take chain into account
       For the moment this implementation only supports the main chain, once
       the rpc support of tezlink is more stable, we can add support for other chains *)
    let* () =
      match chain with
      | `Main -> return_unit
      | _ -> failwith "Unsupported chain"
    in

    (* TODO: #7831
       take block into account
       For the moment this implementation only supports the head block, once
       the rpc support of tezlink is more stable, we can add support for other blocks *)
    let* () =
      match block with
      | `Head _ -> return_unit
      | _ -> failwith "Unsupported block"
    in

    let fixed_values =
      Tezlink_constants.
        ( ( proof_of_work_nonce_size,
            nonce_length,
            max_anon_ops_per_block,
            max_operation_data_length,
            max_proposals_per_delegate,
            max_micheline_node_count,
            max_micheline_bytes_limit,
            max_allowed_global_constant_depth,
            cache_layout_size,
            michelson_maximum_type_size ),
          ( max_slashing_period,
            sc_max_wrapped_proof_binary_size,
            sc_rollup_message_size_limit,
            sc_rollup_max_number_of_messages_per_level ) )
    in

    let* fixed =
      match Tezlink_constants.values_to_fixed fixed_values with
      | Ok fixed -> return fixed
      | Error err ->
          failwith
            "Failed to get fixed constants: %a"
            Error_monad.pp_print_trace
            err
    in
    return Tezlink_constants.{fixed; parametric = Tezlink_constants.mainnet}

  let header chain block =
    let open Lwt_result_syntax in
    (* TODO: #7831
       take chain into account
       For the moment this implementation only supports the main chain, once
       the rpc support of tezlink is more stable, we can add support for other chains *)
    let* () =
      match chain with
      | `Main -> return_unit
      | _ -> failwith "Unsupported chain"
    in

    (* TODO: #7831
       take block into account
       For the moment this implementation only supports the head block, once
       the rpc support of tezlink is more stable, we can add support for other blocks *)
    let* () =
      match block with
      | `Head _ -> return_unit
      | _ -> failwith "Unsupported block"
    in

    let* (Qty current_block_number) =
      Backend.block_param_to_block_number (Block_parameter Latest)
    in

    let* block = Backend.tez_nth_block current_block_number in

    let shell_header : Block_header.shell_header =
      let (Ethereum_types.Qty number) = block.number in
      let (Ethereum_types.Qty timestamp) = block.timestamp in
      let predecessor =
        Block_hash.of_string_exn
        @@ Ethereum_types.block_hash_to_bytes block.parent_hash
      in
      {
        level = Z.to_int32 number;
        proto_level = Mock.proto_level;
        predecessor;
        timestamp = Time.Protocol.of_seconds @@ Z.to_int64 timestamp;
        validation_passes = Mock.validation_passes;
        operations_hash = Mock.operations_hash;
        fitness = Mock.fitness;
        context = Mock.context;
      }
    in

    let* mock_protocol_data =
      let converted_data =
        Tezos_types.convert_using_serialization
          ~name:"protocol_data"
          ~dst:Tezlink_imports.Imported_protocol.block_header_data_encoding
          ~src:Imported_protocol.Block_header_repr.protocol_data_encoding
          Mock.mock_protocol_data
      in
      match converted_data with
      | Ok data -> return data
      | Error err ->
          failwith
            "Failed to get protocol_data: %a"
            Error_monad.pp_print_trace
            err
    in

    let block_header : Tezlink_imports.Block_services.block_header =
      let hash =
        Block_hash.of_string_exn
        @@ Ethereum_types.block_hash_to_bytes block.hash
      in
      {
        chain_id = Mock.chain_id;
        hash;
        shell = shell_header;
        protocol_data = mock_protocol_data;
      }
    in
    return block_header

  let monitor_heads () chain block =
    (* TODO: #7831
       take chain into account
       For the moment this implementation only supports the main chain, once
       the rpc support of tezlink is more stable, we can add support for other chains *)
    (* TODO: #7831
       take block into account
       For the moment this implementation only supports the head block, once
       the rpc support of tezlink is more stable, we can add support for other blocks *)
    ignore (chain, block) ;

    let blueprint_watcher = Broadcast.create_blueprint_stream () in
    let blueprint_stream, stopper = blueprint_watcher in
    let shutdown () = Lwt_watcher.shutdown stopper in

    (* Note: no [let open Lwt_result_syntax] inside here so that
       [filter_map_s] remains purely Lwt-based. *)
    let block_stream =
      Lwt_stream.filter_map_s
        (fun blueprint_with_events ->
          let open Lwt.Syntax in
          let (Ethereum_types.Qty level) =
            (blueprint_with_events : Blueprint_types.with_events).blueprint
              .number
          in
          let () =
            Format.eprintf
              "MYDEBUG: Received blueprint number %a%!@."
              Z.pp_print
              level
          in
          let* () = Lwt_unix.sleep 1. in
          let* block_result = Backend.tez_nth_block level in
          match block_result with
          | Error tztrace ->
              let () =
                Format.eprintf
                  "MYDEBUG: Failed to get block at level %a, %a%!@."
                  Z.pp_print
                  level
                  Error_monad.pp_print_trace
                  tztrace
              in
              Lwt.return_none
          | Ok block ->
              let () =
                Format.eprintf
                  "MYDEBUG: Found Tez block number %a in store%!@."
                  Z.pp_print
                  level
              in
              let hash =
                Block_hash.of_string_exn
                @@ Ethereum_types.block_hash_to_bytes block.hash
              in
              let (Ethereum_types.Qty timestamp) = block.timestamp in
              let predecessor =
                Block_hash.of_string_exn
                @@ Ethereum_types.block_hash_to_bytes block.parent_hash
              in
              let shell_header : Block_header.shell_header =
                {
                  level = Z.to_int32 level;
                  proto_level = Mock.proto_level;
                  predecessor;
                  timestamp = Time.Protocol.of_seconds @@ Z.to_int64 timestamp;
                  validation_passes = Mock.validation_passes;
                  operations_hash = Mock.operations_hash;
                  fitness = Mock.fitness;
                  context = Mock.context;
                }
              in
              let block_header : Block_header.t =
                {
                  shell = shell_header;
                  protocol_data = Bytes.of_string "mock_protocol_data";
                }
              in
              Lwt.return_some (hash, block_header))
        blueprint_stream
    in

    let next () = Lwt_stream.get block_stream in
    Tezos_rpc.Answer.return_stream {next; shutdown}
end
