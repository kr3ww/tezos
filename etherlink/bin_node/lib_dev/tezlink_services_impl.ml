(*****************************************************************************)
(*                                                                           *)
(* SPDX-License-Identifier: MIT                                              *)
(* Copyright (c) 2025 Nomadic Labs <contact@nomadic-labs.com>                *)
(*                                                                           *)
(*****************************************************************************)

let data_model = Tezlink_durable_storage.Path

let make (ctxt : Evm_ro_context.t) =
  (module struct
    type block_param =
      [ `Head of int32
      | `Level of int32
      | `Hash of Ethereum_types.block_hash * int32 ]

    let shell_block_param_to_block_number =
      let open Lwt_result_syntax in
      let compute_offset (Ethereum_types.Qty block_number) offset =
        let result = Int32.sub (Z.to_int32 block_number) offset in
        return (max 0l result)
      in
      function
      | `Head offset ->
          let* current_block_number =
            Evm_ro_context.block_param_to_block_number
              ctxt
              ~chain_family:L2_types.Michelson
              (Ethereum_types.Block_parameter.Block_parameter Latest)
          in
          compute_offset current_block_number offset
      | `Hash (hash, offset) ->
          let* current_block_number =
            Evm_ro_context.block_param_to_block_number
              ctxt
              ~chain_family:L2_types.Michelson
              (Ethereum_types.Block_parameter.Block_hash
                 {hash; require_canonical = false})
          in
          compute_offset current_block_number offset
      | `Level l -> return l

    let shell_block_param_to_eth_block_param =
      let open Lwt_result_syntax in
      function
      | `Head 0l ->
          return
          @@ Ethereum_types.Block_parameter.Block_parameter
               Ethereum_types.Block_parameter.Latest
      | `Hash (hash, 0l) ->
          return
          @@ Ethereum_types.Block_parameter.Block_hash
               {hash; require_canonical = false}
      | block ->
          let* num = shell_block_param_to_block_number block in
          return
          @@ Ethereum_types.Block_parameter.Block_parameter
               (Number (Ethereum_types.quantity_of_z (Z.of_int32 num)))

    let current_level chain block ~offset =
      let open Lwt_result_syntax in
      let `Main = chain in

      let* offset =
        (* Tezos l1 requires non-negative offset #7845 *)
        if offset >= 0l then return offset
        else failwith "The specified level offset should be positive."
      in

      let* block_number = shell_block_param_to_block_number block in

      let constants = Tezlink_constants.all_constants in
      let level = Int32.add block_number offset in
      return
        Tezos_types.
          {
            level;
            cycle =
              Int32.(div (sub level 1l) constants.parametric.blocks_per_cycle);
            cycle_position =
              Int32.(rem (sub level 1l) constants.parametric.blocks_per_cycle);
          }

    let constants chain (_block : block_param) =
      let open Lwt_result_syntax in
      let `Main = chain in
      return Tezlink_constants.all_constants

    let read ~block p =
      let open Lwt_result_syntax in
      let* block = shell_block_param_to_eth_block_param block in
      let* state = Evm_ro_context.get_state ctxt ~block () in
      Evm_ro_context.read_state state p

    let subkeys ~block p =
      let open Lwt_result_syntax in
      let* block = shell_block_param_to_eth_block_param block in
      let* state = Evm_ro_context.get_state ctxt ~block () in
      Evm_ro_context.subkeys state p

    let balance chain block c =
      let `Main = chain in
      Tezlink_durable_storage.balance (read ~block) ~data_model c

    let list_contracts chain block =
      let open Lwt_result_syntax in
      let `Main = chain in
      let+ contracts_keys =
        subkeys ~block Tezlink_durable_storage.Path.accounts_index
      in
      List.filter_map
        (fun k ->
          let open Option_syntax in
          let* bytes = Hex.to_string (`Hex k) in
          Data_encoding.Binary.of_string_opt Tezos_types.Contract.encoding bytes)
        contracts_keys

    let bootstrap_accounts () =
      let open Lwt_result_syntax in
      (* We call bootstrap accounts those that were present in durable storage
         at the start of the chain. *)
      let block = `Level 0l in
      let chain = `Main in
      let* contracts_keys =
        subkeys ~block Tezlink_durable_storage.Path.accounts_index
      in
      let contracts =
        List.filter_map Tezlink_durable_storage.contract_of_path contracts_keys
      in
      List.map_es
        (fun c ->
          let* balance =
            balance chain block (Tezos_types.Contract.of_implicit c)
          in
          return (c, balance))
        contracts

    let get_storage chain block c =
      (* TODO: #7986
         Support unparsing_mode argument. *)
      let `Main = chain in
      Lwt_result.map (Option.value ~default:None)
      @@ Durable_storage.inspect_durable_and_decode_opt
           (read ~block)
           (Tezlink_durable_storage.Path.storage c)
           (Data_encoding.Binary.of_bytes_opt
              Tezlink_imports.Imported_context.Script.expr_encoding)

    let get_code chain block c =
      (* TODO: #7986
         Support unparsing_mode argument. *)
      let `Main = chain in
      Lwt_result.map (Option.value ~default:None)
      @@ Durable_storage.inspect_durable_and_decode_opt
           (read ~block)
           (Tezlink_durable_storage.Path.code c)
           (Data_encoding.Binary.of_bytes_opt
              Tezlink_imports.Imported_context.Script.expr_encoding)

    let get_script chain block c =
      let open Lwt_result_syntax in
      match Tezlink_mock.mocked_script c with
      | Some c -> return_some c
      | None -> (
          let* code = get_code chain block c in
          let* storage = get_storage chain block c in
          match (code, storage) with
          | Some code, Some storage ->
              return
              @@ Some
                   Tezlink_imports.Imported_context.Script.
                     {code = lazy_expr code; storage = lazy_expr storage}
          | _ -> return_none)

    let manager_key chain block c =
      let open Lwt_result_syntax in
      (* TODO: #7831 !17664
         Support non-default chain and block parameters. *)
      let `Main = chain in
      let* manager_opt =
        Tezlink_durable_storage.manager (read ~block) ~data_model c
      in
      match manager_opt with
      | Some (Public_key k) -> return_some k
      | _ -> return_none

    let counter chain block c =
      (* TODO: #7831 !17664
         Support non-default chain and block parameters. *)
      let `Main = chain in
      Tezlink_durable_storage.counter (read ~block) ~data_model c

    let big_map_get chain block id key_hash =
      let `Main = chain in
      Tezlink_durable_storage.big_map_get (read ~block) id key_hash

    let big_map_raw_info chain block id =
      let open Lwt_result_syntax in
      let `Main = chain in
      let read = read ~block in
      let* key_type = Tezlink_durable_storage.big_map_key_type read id in
      let* value_type = Tezlink_durable_storage.big_map_value_type read id in
      match (key_type, value_type) with
      | Some kt, Some vt ->
          (* TODO: https://gitlab.com/tezos/tezos/-/issues/8229
             - total_bytes:
               Not yet implemented, requires kernel-side tracking
               (L1 stores this at /big_maps/index/<id>/total_bytes)
             - contents: intentionally empty, consistent with L1 raw context
               behavior (L1 never returns big_map contents in this RPC) *)
          return_some (kt, vt, Z.zero, [])
      | _ -> return_none

    let block chain block =
      let open Lwt_result_syntax in
      let `Main = chain in
      let* block_number = shell_block_param_to_block_number block in
      Evm_ro_context.tezlink_nth_block ctxt (Z.of_int32 block_number)

    let monitor_heads chain query =
      (* TODO: #7831
         take chain into account
         For the moment this implementation only supports the main chain, once
         the rpc support of tezlink is more stable, we can add support for other chains *)
      ignore (chain, query) ;

      let blueprint_stream, stopper = Broadcast.create_blueprint_stream () in

      let retry_delays_ms = [0.; 50.; 100.; 500.] in

      (* Convert blueprint notifications into full blocks, giving the store a
         short grace period if the block is not yet written.
         Note that this delay does not correspond to the time between blueprint production
         and block application, but rather from the time the Database says the data has been
         written in the storage and the moment it actually becomes available to be read. *)
      let rec fetch_block level =
        let open Lwt_syntax in
        function
        | [] ->
            (* After all retries failed, emit warning event. *)
            let* () = Events.missing_block @@ Z.to_int32 level in
            return_none
        | delay_ms :: rest -> (
            let* () = Lwt_unix.sleep (delay_ms /. 1000.) in
            let* block_result = Evm_ro_context.tezlink_nth_block ctxt level in
            match block_result with
            | Ok block -> return_some block
            | Error _ -> fetch_block level rest)
      in

      let block_stream =
        Lwt_stream.filter_map_s
          (fun (bp_with_events : Blueprint_types.Legacy.with_events) ->
            (* Extract the level from the blueprint. *)
            let (Ethereum_types.Qty level) = bp_with_events.blueprint.number in
            fetch_block level retry_delays_ms)
          blueprint_stream
      in
      (block_stream, stopper)

    (* TODO: #7963 Support Observer Mode
       Here the catchup mechanism to fetch blueprints is not taken into account as
       the observer mode is not supported yet *)
    let bootstrapped () =
      let open Lwt_result_syntax in
      let* (Qty current_block_number) =
        Evm_ro_context.block_param_to_block_number
          ctxt
          ~chain_family:L2_types.Michelson
          (Ethereum_types.Block_parameter.Block_parameter Latest)
      in
      let* (block : L2_types.Tezos_block.t) =
        Evm_ro_context.tezlink_nth_block ctxt current_block_number
      in
      return (block.hash, block.timestamp)

    let block_hash chain block =
      let open Lwt_result_syntax in
      let `Main = chain in
      let* number = shell_block_param_to_block_number block in
      Evm_ro_context.tezlink_nth_block_hash ctxt (Z.of_int32 number)

    let simulate_operation ~chain_id ~simulator_mode op hash block =
      let open Lwt_result_syntax in
      let* () =
        match block with
        | `Head 0l -> return_unit
        | _ ->
            failwith "operation simulation is only possible on the head block"
      in
      let block = Ethereum_types.Block_parameter.(Block_parameter Latest) in
      Simulator.Tezlink.simulate_operation
        ctxt
        ~chain_id
        ~simulator_mode
        op
        hash
        block

    let get_entrypoints chain block contract ~normalize_types =
      let open Lwt_result_syntax in
      let* code = get_code chain block contract in
      match code with
      | None -> return_none
      | Some code -> Tezlink_mock.list_entrypoints code normalize_types

    let single_sapling_get_diff chain block (contract : Tezos_types.Contract.t)
        ?offset_commitment ?offset_nullifier () =
      let open Lwt_result_syntax in
      let `Main = chain in
      let module S = Tezlink_imports.Imported_context.Sapling in
      (* Read the contract storage to extract the sapling state ID.
         The storage type is sapling_state, serialized as Int(id) in Micheline. *)
      let* storage_opt = get_storage chain block contract in
      let sapling_id =
        match storage_opt with
        | Some expr -> (
            (* The storage is a Micheline canonical expression.
               For sapling_state, it's Int(id).
               For pair(sapling_state, mutez), unwrap the Pair. *)
            let node = Tezos_micheline.Micheline.root expr in
            match node with
            | Tezos_micheline.Micheline.Int (_, z) -> Z.to_int z
            | Tezos_micheline.Micheline.Prim
                (_, _, [Tezos_micheline.Micheline.Int (_, z); _], _) ->
                Z.to_int z
            | _ -> 0)
        | None -> 0
      in
      let offset_cm =
        Option.value ~default:0L offset_commitment |> Int64.to_int
      in
      let offset_nf =
        Option.value ~default:0L offset_nullifier |> Int64.to_int
      in
      (* Read the latest root from the circular buffer.
         roots_pos is the NEXT write position, so the latest root
         is at (roots_pos - 1) mod buffer_size. *)
      let roots_pos_path =
        Tezlink_durable_storage.Path.sapling_roots_pos sapling_id
      in
      let* roots_pos =
        Durable_storage.inspect_durable_and_decode_opt
          (read ~block)
          roots_pos_path
          (fun bytes ->
            if Bytes.length bytes >= 4 then
              Some (Bytes.get_int32_le bytes 0 |> Int32.to_int)
            else None)
      in
      let roots_pos = Option.value ~default:0 @@ Option.join roots_pos in
      (* Read root_buffer_size from durable storage, fallback to L1 default (120).
         Must match SaplingConfig::DEFAULT_ROOT_BUFFER_SIZE on the Rust side. *)
      let* root_buffer_size_opt =
        Durable_storage.inspect_durable_and_decode_opt
          (read ~block)
          ( Tezlink_durable_storage.Path.sapling_id 0 |> fun _ ->
            "/tezlink/sapling/config/sapling_root_buffer_size" )
          (fun bytes ->
            if Bytes.length bytes >= 4 then
              Some (Bytes.get_int32_le bytes 0 |> Int32.to_int)
            else None)
      in
      let root_buffer_size =
        Option.value ~default:120 @@ Option.join root_buffer_size_opt
      in
      let latest_root_idx =
        if roots_pos = 0 then 0 else (roots_pos - 1) mod root_buffer_size
      in
      let root_path =
        Tezlink_durable_storage.Path.sapling_id sapling_id
        ^ "/roots/buffer/"
        ^ string_of_int latest_root_idx
      in
      let* root_bytes_opt =
        Durable_storage.inspect_durable_and_decode_opt
          (read ~block)
          root_path
          (fun bytes ->
            if Bytes.length bytes >= 32 then Some (Bytes.sub bytes 0 32)
            else None)
      in
      let root_bytes =
        Option.value ~default:(Bytes.make 32 '\000')
        @@ Option.join root_bytes_opt
      in
      let root = Data_encoding.Binary.of_bytes_exn S.root_encoding root_bytes in
      (* Read tree_size to know how many commitments exist *)
      let tree_size_path =
        Tezlink_durable_storage.Path.sapling_tree_size sapling_id
      in
      let* tree_size =
        Durable_storage.inspect_durable_and_decode_opt
          (read ~block)
          tree_size_path
          (fun bytes ->
            if Bytes.length bytes >= 8 then
              Some (Bytes.get_int64_le bytes 0 |> Int64.to_int)
            else None)
      in
      let tree_size = Option.value ~default:0 @@ Option.join tree_size in
      (* Read commitments and ciphertexts from offset_cm to tree_size *)
      let* commitments_and_ciphertexts =
        let rec read_entries acc pos =
          if pos >= tree_size then return (List.rev acc)
          else
            let cm_path =
              Tezlink_durable_storage.Path.sapling_tree_node sapling_id pos
            in
            let ct_path =
              Tezlink_durable_storage.Path.sapling_ciphertext sapling_id pos
            in
            let* cm_opt =
              Durable_storage.inspect_durable_and_decode_opt
                (read ~block)
                cm_path
                (fun bytes -> Some bytes)
            in
            let* ct_opt =
              Durable_storage.inspect_durable_and_decode_opt
                (read ~block)
                ct_path
                (fun bytes -> Some bytes)
            in
            match (Option.join cm_opt, Option.join ct_opt) with
            | Some cm_bytes, Some ct_bytes ->
                let cm =
                  Data_encoding.Binary.of_bytes_exn
                    Tezos_sapling.Core.Client.Commitment.encoding
                    cm_bytes
                in
                let ct =
                  Data_encoding.Binary.of_bytes_exn
                    Tezos_sapling.Core.Client.Ciphertext.encoding
                    ct_bytes
                in
                read_entries ((cm, ct) :: acc) (pos + 1)
            | _ -> return (List.rev acc)
        in
        read_entries [] offset_cm
      in
      (* Read nullifiers from offset_nf *)
      let nf_size_path =
        Tezlink_durable_storage.Path.sapling_nullifiers_size sapling_id
      in
      let* nf_size =
        Durable_storage.inspect_durable_and_decode_opt
          (read ~block)
          nf_size_path
          (fun bytes ->
            if Bytes.length bytes >= 8 then
              Some (Bytes.get_int64_le bytes 0 |> Int64.to_int)
            else None)
      in
      let nf_size = Option.value ~default:0 @@ Option.join nf_size in
      let* nullifiers =
        let rec read_nfs acc idx =
          if idx >= nf_size then return (List.rev acc)
          else
            let nf_path =
              Tezlink_durable_storage.Path.sapling_nullifier_ordered
                sapling_id
                idx
            in
            let* nf_opt =
              Durable_storage.inspect_durable_and_decode_opt
                (read ~block)
                nf_path
                (fun bytes -> Some bytes)
            in
            match Option.join nf_opt with
            | Some nf_bytes ->
                let nf =
                  Data_encoding.Binary.of_bytes_exn
                    Tezos_sapling.Core.Client.Nullifier.encoding
                    nf_bytes
                in
                read_nfs (nf :: acc) (idx + 1)
            | None -> return (List.rev acc)
        in
        read_nfs [] offset_nf
      in
      (* Build the diff binary encoding manually:
         obj2(list(tup2(commitment, ciphertext)), list(nullifier))
         Each list is prefixed with a 4-byte BE length *)
      let buf = Buffer.create 1024 in
      (* commitments_and_ciphertexts list *)
      let cc_bytes = Buffer.create 512 in
      List.iter
        (fun (cm, ct) ->
          Buffer.add_bytes
            cc_bytes
            (Data_encoding.Binary.to_bytes_exn
               Tezos_sapling.Core.Client.Commitment.encoding
               cm) ;
          Buffer.add_bytes
            cc_bytes
            (Data_encoding.Binary.to_bytes_exn
               Tezos_sapling.Core.Client.Ciphertext.encoding
               ct))
        commitments_and_ciphertexts ;
      let cc_len = Buffer.length cc_bytes in
      Buffer.add_bytes
        buf
        (Bytes.init 4 (fun i -> Char.chr ((cc_len lsr ((3 - i) * 8)) land 0xFF))) ;
      Buffer.add_buffer buf cc_bytes ;
      (* nullifiers list *)
      let nf_bytes = Buffer.create 256 in
      List.iter
        (fun nf ->
          Buffer.add_bytes
            nf_bytes
            (Data_encoding.Binary.to_bytes_exn
               Tezos_sapling.Core.Client.Nullifier.encoding
               nf))
        nullifiers ;
      let nf_len = Buffer.length nf_bytes in
      Buffer.add_bytes
        buf
        (Bytes.init 4 (fun i -> Char.chr ((nf_len lsr ((3 - i) * 8)) land 0xFF))) ;
      Buffer.add_buffer buf nf_bytes ;
      let diff =
        Data_encoding.Binary.of_bytes_exn S.diff_encoding (Buffer.to_bytes buf)
      in
      return (root, diff)
  end : Tezlink_backend_sig.S)
