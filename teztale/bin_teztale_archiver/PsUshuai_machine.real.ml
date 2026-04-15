(*****************************************************************************)
(*                                                                           *)
(* SPDX-License-Identifier: MIT                                              *)
(* SPDX-FileCopyrightText: 2023 Nomadic Labs <contact@nomadic-labs.com>      *)
(*                                                                           *)
(*****************************************************************************)

module Block_services =
  Tezos_client_025_PsUshuai.Protocol_client_context.Alpha_block_services

open Lwt_result_syntax
open Tezos_protocol_025_PsUshuai
open Tezos_protocol_plugin_025_PsUshuai

module Services : Protocol_machinery.PROTOCOL_SERVICES = struct
  let hash = Protocol.hash

  type wrap_full = Tezos_client_025_PsUshuai.Protocol_client_context.wrap_full

  let wrap_full cctxt =
    new Tezos_client_025_PsUshuai.Protocol_client_context.wrap_full cctxt

  let slot_to_int x =
    (* YES this is Fun.x ! *)
    Data_encoding.Binary.of_bytes_exn
      Data_encoding.uint16
      (Data_encoding.Binary.to_bytes_exn Protocol.Alpha_context.Slot.encoding x)

  let attesting_rights cctxt ~reference_level level =
    let*? level =
      Environment.wrap_tzresult
      @@ Protocol.Alpha_context.Raw_level.of_int32 level
    in
    let* answers =
      Plugin.RPC.Attestation_rights.get
        cctxt
        ~levels:[level]
        (cctxt#chain, `Level reference_level)
    in
    match answers with
    | answer :: _ ->
        return
          (List.map
             (fun Plugin.RPC.Attestation_rights.
                    {delegate; first_slot; attesting_power; _}
                ->
               Consensus_ops.
                 {
                   address =
                     Tezos_crypto.Signature.Of_V3.public_key_hash delegate;
                   first_slot = slot_to_int first_slot;
                   power = attesting_power;
                 })
             answer.Plugin.RPC.Attestation_rights.delegates_rights)
    | [] -> return_nil

  type block_id = Protocol.Block_payload_hash.t

  module BlockIdMap = Map.Make (Protocol.Block_payload_hash)

  let extract_attestation
      (operation_content : Protocol.Alpha_context.packed_operation) =
    match operation_content with
    | {
     Protocol.Main.protocol_data =
       Protocol.Alpha_context.Operation_data
         {
           contents =
             Single
               (Attestation
                  {
                    consensus_content = {slot; level; round; block_payload_hash};
                    _;
                  });
           signature = _;
         };
     shell = _;
    } ->
        Some
          ( ( block_payload_hash,
              Protocol.Alpha_context.Raw_level.to_int32 level,
              Consensus_ops.Attestation,
              Some (Protocol.Alpha_context.Round.to_int32 round) ),
            slot_to_int slot )
    | {
     Protocol.Main.protocol_data =
       Protocol.Alpha_context.Operation_data
         {
           contents =
             Single (Preattestation {slot; level; round; block_payload_hash});
           signature = _;
         };
     shell = _;
    } ->
        Some
          ( ( block_payload_hash,
              Protocol.Alpha_context.Raw_level.to_int32 level,
              Consensus_ops.Preattestation,
              Some (Protocol.Alpha_context.Round.to_int32 round) ),
            slot_to_int slot )
    | _ -> None

  let consensus_operation_stream cctxt =
    let* ops_stream, stopper =
      Block_services.Mempool.monitor_operations
        cctxt
        ~chain:cctxt#chain
        ~validated:true
        ~refused:false
        ~branch_delayed:true
        ~branch_refused:true
        ~outdated:false
        ~validation_passes:[0]
        ()
    in
    let op_stream = Lwt_stream.flatten ops_stream in
    return
      ( Lwt_stream.filter_map
          (fun ((hash, op), errors) ->
            Option.map (fun x -> ((hash, x), errors)) (extract_attestation op))
          op_stream,
        stopper )

  let cycles_size =
    let ans = ref None in
    fun cctxt ref_block ->
      match !ans with
      | Some x -> return x
      | None ->
          let* constants =
            Plugin.Alpha_services.Constants.parametric cctxt ref_block
          in
          let out =
            constants
              .Protocol.Alpha_context.Constants.Parametric.blocks_per_cycle
          in
          ans := Some out ;
          return out

  let dal_params =
    let ans = ref None in
    fun cctxt ref_block ->
      match !ans with
      | Some x -> return x
      | None ->
          let* constants =
            Plugin.Alpha_services.Constants.parametric cctxt ref_block
          in
          let number_of_slots =
            constants.Protocol.Alpha_context.Constants.Parametric.dal
              .number_of_slots
          in
          let attestation_lags =
            constants.Protocol.Alpha_context.Constants.Parametric.dal
              .attestation_lags
          in
          let out = (number_of_slots, attestation_lags) in
          ans := Some out ;
          return out

  let cycle_info (metadata : Block_services.block_metadata) cctxt ref_block =
    let* cycle_size = cycles_size cctxt ref_block in
    return
      Data.
        {
          cycle =
            Protocol.Alpha_context.Cycle.to_int32
              metadata.protocol_data.level_info.cycle;
          cycle_position = metadata.protocol_data.level_info.cycle_position;
          cycle_size;
        }

  let baker_and_cycle cctxt hash =
    let* metadata =
      Block_services.metadata
        ~chain:cctxt#chain
        ~block:(`Hash (hash, 0))
        cctxt
        ()
    in
    let* cycle_info =
      cycle_info metadata cctxt (cctxt#chain, `Hash (hash, 0))
    in
    return
      ( Tezos_crypto.Signature.Of_V3.public_key_hash
          metadata.protocol_data.baker.delegate,
        cycle_info )

  let baking_rights cctxt level round =
    let* baking_rights =
      Plugin.RPC.Baking_rights.get
        ?levels:None
        ~max_round:round
        ~all:true
        cctxt
        (cctxt#chain, `Level (Int32.pred level))
    in
    match
      List.rev_map
        (fun ({delegate; round; _} : RPC.Baking_rights.t) ->
          {
            Data.delegate = Tezos_crypto.Signature.Of_V3.public_key_hash delegate;
            round = Protocol.Alpha_context.Round.to_int32 round;
          })
        baking_rights
    with
    | [] -> fail_with_exn Not_found
    | hd :: _ as baking_rights ->
        assert (Int32.of_int round = hd.round) ;
        return (hd.delegate, baking_rights)

  let dal_shards_of cctxt level =
    let raw_level = Protocol.Alpha_context.Raw_level.of_int32_exn level in
    let* shard_assignments =
      Plugin.RPC.Dal.dal_shards
        cctxt
        (cctxt#chain, `Level level)
        ~level:raw_level
        ()
    in
    return
    @@ List.map
         (fun Plugin.RPC.Dal.S.{delegate; indexes} ->
           let delegate =
             Tezos_crypto.Signature.Of_V3.public_key_hash delegate
           in
           Data.Dal.{delegate; assigned_shard_indices = indexes})
         shard_assignments

  let raw_block_round shell_header =
    let wrap = Environment.wrap_tzresult in
    let open Result_syntax in
    let* round =
      wrap
      @@ Protocol.Alpha_context.Fitness.round_from_raw
           shell_header.Block_header.fitness
    in
    wrap @@ Protocol.Alpha_context.Round.to_int round

  let block_round (header : Block_header.t) =
    raw_block_round header.Block_header.shell

  let get_attestation_round protocol_data =
    match protocol_data with
    | Protocol.Alpha_context.Operation_data {contents; _} -> (
        match contents with
        | Single (Attestation {consensus_content = {round; _}; _}) ->
            Protocol.Alpha_context.Round.to_int32 round
        | Single
            (Attestations_aggregate
               {consensus_content = {round; _}; committee = _}) ->
            Protocol.Alpha_context.Round.to_int32 round
        | _ -> assert false)

  let get_preattestation_round protocol_data =
    match protocol_data with
    | Protocol.Alpha_context.Operation_data {contents; _} -> (
        match contents with
        | Single (Preattestation {round; _}) ->
            Protocol.Alpha_context.Round.to_int32 round
        | Single
            (Preattestations_aggregate
               {consensus_content = {round; _}; committee = _}) ->
            Protocol.Alpha_context.Round.to_int32 round
        | _ -> assert false)

  let get_consensus_round protocol_data = function
    | Consensus_ops.Preattestation -> get_preattestation_round protocol_data
    | Attestation -> get_attestation_round protocol_data

  let logger = Log.logger ()

  let decode_dal_slots ~delegate ~number_of_slots ~attestation_lags = function
    | None -> []
    | Some Protocol.Alpha_context.{attestations} -> (
        match
          Environment.wrap_tzresult
            (Protocol.Alpha_context.Dal.Attestations.decode
               attestations
               ~number_of_slots
               ~number_of_lags:(List.length attestation_lags))
        with
        | Ok lags ->
            List.concat_map
              (fun Protocol.Alpha_context.Dal.Attestations.
                     {slot_indices; lag_index}
                 ->
                match Stdlib.List.nth_opt attestation_lags lag_index with
                | Some attestation_lag ->
                    List.map
                      (fun slot_index ->
                        Consensus_ops.{delegate; slot_index; attestation_lag})
                      slot_indices
                | None ->
                    Log.warning logger (fun () ->
                        Format.asprintf
                          "DAL: decoder returned out-of-range lag_index %d for \
                           delegate %a (number_of_lags=%d). Dropping this lag \
                           group."
                          lag_index
                          Tezos_crypto.Signature.Public_key_hash.pp
                          delegate
                          (List.length attestation_lags)) ;
                    [])
              lags
        | Error trace ->
            Log.warning logger (fun () ->
                Format.asprintf
                  "DAL: failed to decode attestations for delegate %a: %a. \
                   Dropping."
                  Tezos_crypto.Signature.Public_key_hash.pp
                  delegate
                  Error_monad.pp_print_trace
                  trace) ;
            [])

  let extract_dal_content_from_attestation = function
    | Protocol.Alpha_context.Operation_data
        {contents = Single (Attestation {dal_content; _}); _} ->
        dal_content
    | _ -> None

  let extract_dal_content_from_aggregate = function
    | Protocol.Alpha_context.Operation_data
        {contents = Single (Attestations_aggregate {committee; _}); _} ->
        List.map snd committee
    | _ -> []

  let consensus_ops_from_aggregate acc hash protocol_data committee dal_contents
      kind ~number_of_slots ~attestation_lags =
    let remaining_dal_contents = ref dal_contents in
    List.fold_left
      (fun acc ((ck : Protocol.Alpha_context.Consensus_key.t), power) ->
        let dal_content_opt, rest =
          match !remaining_dal_contents with
          | dal_content :: rest -> (dal_content, rest)
          | [] -> (None, [])
        in
        remaining_dal_contents := rest ;
        let delegate =
          Tezos_crypto.Signature.Of_V3.public_key_hash ck.delegate
        in
        Consensus_ops.
          {
            op =
              {
                hash;
                round = Some (get_consensus_round protocol_data kind);
                kind;
              };
            delegate;
            power =
              Protocol.Alpha_context.Attesting_power.get_slots_from_result power;
            is_aggregated = true;
            dal_attestations =
              decode_dal_slots
                ~delegate
                ~number_of_slots
                ~attestation_lags
                dal_content_opt;
          }
        :: acc)
      acc
      committee

  let consensus_ops_info_of_block cctxt hash =
    let* number_of_slots, attestation_lags =
      dal_params cctxt (cctxt#chain, `Hash (hash, 0))
    in
    let* ops =
      Block_services.Operations.operations_in_pass
        cctxt
        ~chain:cctxt#chain
        ~block:(`Hash (hash, 0))
        0
    in
    List.fold_left_es
      (fun acc Block_services.{hash; receipt; protocol_data; _} ->
        match receipt with
        | Receipt
            (Protocol.Apply_results.Operation_metadata
               {
                 contents =
                   Single_result
                     (Protocol.Apply_results.Preattestation_result
                        {delegate; consensus_power; _});
               }) ->
            return
            @@ Consensus_ops.
                 {
                   op =
                     {
                       hash;
                       round = Some (get_preattestation_round protocol_data);
                       kind = Consensus_ops.Preattestation;
                     };
                   delegate =
                     Tezos_crypto.Signature.Of_V3.public_key_hash delegate;
                   power =
                     Protocol.Alpha_context.Attesting_power
                     .get_slots_from_result
                       consensus_power;
                   is_aggregated = false;
                   dal_attestations = [];
                 }
               :: acc
        | Receipt
            (Protocol.Apply_results.Operation_metadata
               {
                 contents =
                   Single_result
                     (Protocol.Apply_results.Attestation_result
                        {delegate; consensus_power; _});
               }) ->
            let dal_content_opt =
              extract_dal_content_from_attestation protocol_data
            in
            let delegate =
              Tezos_crypto.Signature.Of_V3.public_key_hash delegate
            in
            return
            @@ Consensus_ops.
                 {
                   op =
                     {
                       hash;
                       round = Some (get_attestation_round protocol_data);
                       kind = Consensus_ops.Attestation;
                     };
                   delegate;
                   power =
                     Protocol.Alpha_context.Attesting_power
                     .get_slots_from_result
                       consensus_power;
                   is_aggregated = false;
                   dal_attestations =
                     decode_dal_slots
                       ~delegate
                       ~number_of_slots
                       ~attestation_lags
                       dal_content_opt;
                 }
               :: acc
        | Receipt
            (Protocol.Apply_results.Operation_metadata
               {
                 contents =
                   Single_result
                     (Protocol.Apply_results.Attestations_aggregate_result
                        {
                          committee;
                          total_consensus_power = _;
                          balance_updates = _;
                        });
               }) ->
            let dal_contents =
              extract_dal_content_from_aggregate protocol_data
            in
            return
            @@ consensus_ops_from_aggregate
                 acc
                 hash
                 protocol_data
                 committee
                 dal_contents
                 Consensus_ops.Attestation
                 ~number_of_slots
                 ~attestation_lags
        | Receipt
            (Protocol.Apply_results.Operation_metadata
               {
                 contents =
                   Single_result
                     (Protocol.Apply_results.Preattestations_aggregate_result
                        {
                          committee;
                          total_consensus_power = _;
                          balance_updates = _;
                        });
               }) ->
            return
            @@ consensus_ops_from_aggregate
                 acc
                 hash
                 protocol_data
                 committee
                 [] (* preattestations have no DAL content *)
                 Consensus_ops.Preattestation
                 ~number_of_slots
                 ~attestation_lags
        | _ -> return acc)
      []
      ops

  let get_block_info cctxt level =
    let* header =
      Block_services.header ~chain:cctxt#chain ~block:(`Level level) cctxt ()
    in
    let* metadata =
      Block_services.metadata ~chain:cctxt#chain ~block:(`Level level) cctxt ()
    in
    let*? round = raw_block_round header.shell in
    let* cycle_info = cycle_info metadata cctxt (cctxt#chain, `Level level) in
    return
      ( ( Tezos_crypto.Signature.Of_V3.public_key_hash
            metadata.protocol_data.baker.delegate,
          header.shell.timestamp,
          round,
          header.hash,
          Some header.shell.predecessor ),
        cycle_info )

  let extract_dal_commitments_from_contents hash protocol_data =
    match protocol_data with
    | Protocol.Alpha_context.Operation_data
        {contents = Single (Manager_operation {source; operation; _}); _} -> (
        match operation with
        | Dal_publish_commitment {slot_index; _} ->
            [
              Data.Dal.
                {
                  slot_index =
                    Protocol.Alpha_context.Dal.Slot_index.to_int slot_index;
                  publisher =
                    Tezos_crypto.Signature.Of_V3.public_key_hash source;
                  operation_hash = hash;
                };
            ]
        | _ -> [])
    | Protocol.Alpha_context.Operation_data
        {contents = Cons (Manager_operation {source; operation; _}, _); _} -> (
        match operation with
        | Dal_publish_commitment {slot_index; _} ->
            [
              Data.Dal.
                {
                  slot_index =
                    Protocol.Alpha_context.Dal.Slot_index.to_int slot_index;
                  publisher =
                    Tezos_crypto.Signature.Of_V3.public_key_hash source;
                  operation_hash = hash;
                };
            ]
        | _ -> [])
    | _ -> []

  let dal_commitments_of_block cctxt hash =
    let* ops =
      Block_services.Operations.operations_in_pass
        cctxt
        ~chain:cctxt#chain
        ~block:(`Hash (hash, 0))
        3
    in
    return
    @@ List.concat_map
         (fun Block_services.{hash; protocol_data; _} ->
           extract_dal_commitments_from_contents hash protocol_data)
         ops
end

module M = General_archiver.Define (Services)
