(*****************************************************************************)
(*                                                                           *)
(* Open Source License                                                       *)
(* Copyright (c) 2022 Nomadic Labs, <contact@nomadic-labs.com>               *)
(*                                                                           *)
(* Permission is hereby granted, free of charge, to any person obtaining a   *)
(* copy of this software and associated documentation files (the "Software"),*)
(* to deal in the Software without restriction, including without limitation *)
(* the rights to use, copy, modify, merge, publish, distribute, sublicense,  *)
(* and/or sell copies of the Software, and to permit persons to whom the     *)
(* Software is furnished to do so, subject to the following conditions:      *)
(*                                                                           *)
(* The above copyright notice and this permission notice shall be included   *)
(* in all copies or substantial portions of the Software.                    *)
(*                                                                           *)
(* THE SOFTWARE IS PROVIDED "AS IS", WITHOUT WARRANTY OF ANY KIND, EXPRESS OR*)
(* IMPLIED, INCLUDING BUT NOT LIMITED TO THE WARRANTIES OF MERCHANTABILITY,  *)
(* FITNESS FOR A PARTICULAR PURPOSE AND NONINFRINGEMENT. IN NO EVENT SHALL   *)
(* THE AUTHORS OR COPYRIGHT HOLDERS BE LIABLE FOR ANY CLAIM, DAMAGES OR OTHER*)
(* LIABILITY, WHETHER IN AN ACTION OF CONTRACT, TORT OR OTHERWISE, ARISING   *)
(* FROM, OUT OF OR IN CONNECTION WITH THE SOFTWARE OR THE USE OR OTHER       *)
(* DEALINGS IN THE SOFTWARE.                                                 *)
(*                                                                           *)
(*****************************************************************************)

open Protocol
open Alpha_context

let wrap = Environment.wrap_tzresult

module Plugin = struct
  module Proto = Registerer.Registered

  type block_info = {
    infos : Protocol_client_context.Alpha_block_services.block_info;
    rpc_ctxt : Protocol_client_context.wrap_rpc_context;
    chain : Tezos_shell_services.Block_services.chain option;
    block : Tezos_shell_services.Block_services.block option;
  }

  (* TODO: This is a proof of concept hack. This encoding only works one way, one can print a block info, but not read one with this function. *)
  let block_info_encoding =
    Data_encoding.conv
      (fun (version, {infos; _}) -> (version, infos))
      (fun _ -> assert false)
      Protocol_client_context.Alpha_block_services.block_info_encoding

  type dal_attestation = Environment.Bitset.t

  type attestation_operation = Kind.attestation Alpha_context.operation

  let parametric_constants chain block ctxt =
    let cpctxt = new Protocol_client_context.wrap_rpc_context ctxt in
    Protocol.Constants_services.parametric cpctxt (chain, block)

  let get_constants chain block ctxt =
    let open Lwt_result_syntax in
    let* parametric = parametric_constants chain block ctxt in
    let {
      Constants.Parametric.feature_enable;
      incentives_enable;
      number_of_slots;
      attestation_lag;
      attestation_threshold;
      minimal_participation_ratio = _;
      rewards_ratio = _;
      traps_fraction;
      cryptobox_parameters;
    } =
      parametric.dal
    in
    return
      {
        Dal_plugin.feature_enable;
        incentives_enable;
        number_of_slots;
        attestation_lag;
        attestation_threshold;
        traps_fraction;
        cryptobox_parameters;
        sc_rollup_challenge_window_in_blocks =
          parametric.sc_rollup.challenge_window_in_blocks;
        commitment_period_in_blocks =
          parametric.sc_rollup.commitment_period_in_blocks;
        dal_attested_slots_validity_lag =
          parametric.sc_rollup.reveal_activation_level
            .dal_attested_slots_validity_lag;
        blocks_per_cycle = parametric.blocks_per_cycle;
      }

  (* We choose a previous offset (5 blocks from head) to ensure that the
     injected operation is branched from a valid
     predecessor. Denunciation operations can be emitted when the
     consensus is under attack and may occur so you want to inject the
     operation from a block which is considered "final". *)
  let get_block_offset ~offset level =
    let open Lwt_syntax in
    let offset_int32 = Raw_level.of_int32_exn (Int32.of_int offset) in
    let level_with_offset = Raw_level.diff level offset_int32 in
    if Compare.Int32.(level_with_offset >= 0l) then return (`Head offset)
    else return (`Head 0)

  let inject_entrapment_evidence cctxt ~attested_level
      (operation : attestation_operation) ~slot_index ~shard ~proof =
    let open Lwt_result_syntax in
    let cpctxt = new Protocol_client_context.wrap_rpc_context cctxt in
    let chain = `Main in
    let*? attested_level =
      Raw_level.of_int32 attested_level |> Environment.wrap_tzresult
    in
    let*! block = get_block_offset ~offset:5 attested_level in
    let* {dal = {number_of_slots; _}; _} =
      (* Let's use Head. In practice the number of slots of `Head will
         be greater. If the slot index is not valid, in any case it
         will be caught by the forge or during the injection. *)
      Protocol.Constants_services.parametric cpctxt (chain, `Head 0)
    in
    (* If the number of slots changes between two protocol, the call
       could fail while it should succeed. This is a corner case to
       solve in the future (or just apply a retry policy). *)
    let*? slot_index =
      Dal.Slot_index.of_int ~number_of_slots slot_index
      |> Environment.wrap_tzresult
    in
    let* block_hash =
      Protocol_client_context.Alpha_block_services.hash cctxt ~chain ~block ()
    in
    let shard_with_proof = Dal.Shard_with_proof.{shard; proof} in
    let protocol_data = operation.protocol_data in
    match operation.protocol_data.contents with
    | Single (Attestation _) ->
        let attestation : Kind.attestation Alpha_context.operation =
          {shell = operation.shell; protocol_data}
        in
        let* bytes =
          Plugin.RPC.Forge.dal_entrapment_evidence
            cpctxt
            (chain, block)
            ~branch:block_hash
            ~attestation
            ~slot_index
            ~shard_with_proof
        in
        let bytes = Signature.concat bytes Signature.zero in
        let* _op_hash = Shell_services.Injection.operation cctxt ~chain bytes in
        return_unit

  let block_info ?chain ?block ~metadata ctxt =
    let open Lwt_result_syntax in
    let cpctxt = new Protocol_client_context.wrap_rpc_context ctxt in
    let* infos =
      Protocol_client_context.Alpha_block_services.info
        cpctxt
        ?chain
        ?block
        ~metadata
        ()
    in
    return {infos; rpc_ctxt = cpctxt; chain; block}

  let block_shell_header (block_info : block_info) =
    block_info.infos.header.shell

  let get_round fitness =
    let open Result_syntax in
    let* round = Fitness.round_from_raw fitness |> wrap in
    return @@ Round.to_int32 round

  (* Turn the given value of type {!Protocol.Apply_operation_result.operation_result}
     into a value of type {!Dal_plugin.operation_application_result}. *)
  let status_of_result = function
    | Protocol.Apply_operation_result.Applied _ -> Dal_plugin.Succeeded
    | _ -> Dal_plugin.Failed

  type 'accu light_operation_processor = {
    apply :
      'kind.
      ('accu * int) * int ->
      source:public_key_hash ->
      'kind manager_operation ->
      ('accu, tztrace) result Lwt.t;
  }

  let process_retrieved_without_metadata_manager_operations accu operations
      (f : _ light_operation_processor) =
    let open Lwt_result_syntax in
    let rec on_operation_content :
        type kind.
        int -> int -> _ -> kind contents_list -> (_, tztrace) result Lwt.t =
     fun i j accu -> function
      | Single (Manager_operation {operation; source; _}) ->
          f.apply ((accu, i), j) ~source operation
      | Single _ -> return accu
      | Cons (Manager_operation {operation; source; _}, rest) ->
          let* accu = f.apply ((accu, i), j) ~source operation in
          on_operation_content i j accu rest
    in
    let process_contents j (accu, i)
        ({protocol_data = Operation_data {contents; _}; _} :
          Protocol_client_context.Alpha_block_services.operation) =
      let* accu = on_operation_content i j accu contents in
      return (accu, i + 1)
    in
    let process_operations (accu, j) op =
      let* accu, _ = List.fold_left_es (process_contents j) accu op in
      return ((accu, 0), j + 1)
    in
    List.fold_left_es process_operations ((accu, 0), 0) operations

  let get_published_slot_headers (block : block_info) =
    let open Lwt_result_syntax in
    let open Protocol.Alpha_context in
    let apply_with_meta (type kind) acc ~source:_ (op : kind manager_operation)
        (result : (kind, _, _) Protocol.Apply_operation_result.operation_result)
        =
      match op with
      | Dal_publish_commitment operation ->
          (operation.slot_index, operation.commitment, status_of_result result)
          :: acc
      | _ -> acc
    in
    let rec on_operation_and_result :
        type kind. _ -> kind Apply_results.contents_and_result_list -> _ =
     fun accu -> function
      | Single_and_result
          ( Manager_operation {operation; source; _},
            Manager_operation_result {operation_result; _} ) ->
          apply_with_meta accu ~source operation operation_result
      | Single_and_result (_, _) -> accu
      | Cons_and_result
          ( Manager_operation {operation; source; _},
            Manager_operation_result {operation_result; _},
            rest ) ->
          let accu = apply_with_meta accu ~source operation operation_result in
          on_operation_and_result accu rest
    in
    let process_with_meta accu
        ({protocol_data = Operation_data {contents; _}; receipt; _} :
          Protocol_client_context.Alpha_block_services.operation) =
      match receipt with
      | Empty | Too_large | Receipt No_operation_metadata ->
          (* This should case should not happen between [operations] is supposed
             to be retrieved with `force_metadata:true` and assuming that the
             tezos node is running in archive mode. *)
          assert false
      | Receipt (Operation_metadata {contents = results; _}) -> (
          match Apply_results.kind_equal_list contents results with
          | Some Eq ->
              on_operation_and_result accu
              @@ Apply_results.pack_contents_list contents results
          | None ->
              (* Should not happen *)
              assert false)
    in
    let apply (type kind) ((acc, i), j) ~source:_ (op : kind manager_operation)
        =
      match op with
      | Dal_publish_commitment _ ->
          let () =
            Format.printf
              "============== 0.1 OK = %i %i ==================@."
              j
              i
          in
          let* op_with_metadata =
            Protocol_client_context.Alpha_block_services.Operations.operation
              block.rpc_ctxt
              ~metadata:`Always
              ?chain:block.chain
              ?block:block.block
              j
              i
          in
          let s =
            Data_encoding.Json.to_string
            @@ Data_encoding.Json.construct
                 Protocol_client_context.Alpha_block_services.operation_encoding
                 op_with_metadata
          in
          let () =
            Format.printf "============== 0.2 OK = %s@. ==================" s
          in
          return @@ process_with_meta acc op_with_metadata
      | _ -> return acc
    in
    let* (dal_commitment_publication_ops, _), _ =
      process_retrieved_without_metadata_manager_operations
        []
        block.infos.operations
        {apply}
    in
    List.map_es
      (fun (slot_index, commitment, status) ->
        let published_level = block.infos.header.shell.level in
        let slot_index = Dal.Slot_index.to_int slot_index in
        return Dal_plugin.({published_level; slot_index; commitment}, status))
      dal_commitment_publication_ops

  let get_attestations (block : block_info) =
    let open Protocol.Alpha_context in
    let open Protocol_client_context.Alpha_block_services in
    let open Lwt_result_syntax in
    match block.infos.operations with
    | [consensus_ops; _anonymous; _votes; _managers] ->
        List.filter_map_i_es
          (fun i operation ->
            let (Operation_data operation_data) = operation.protocol_data in
            match operation_data.contents with
            | Single (Attestation attestation) -> (
                let packed_operation : Kind.attestation Alpha_context.operation
                    =
                  {
                    Alpha_context.shell = operation.shell;
                    protocol_data = operation_data;
                  }
                in
                let tb_slot = Slot.to_int attestation.consensus_content.slot in
                let dal_attestation : dal_attestation option =
                  Option.map
                    (fun x -> (x.attestation :> dal_attestation))
                    attestation.dal_content
                in
                let* {receipt; _} =
                  Operations.operation
                    block.rpc_ctxt
                    ~metadata:`Always
                    ?chain:block.chain
                    ?block:block.block
                    0
                    i
                in
                return
                @@
                match receipt with
                | Receipt (Operation_metadata operation_metadata) -> (
                    match operation_metadata.contents with
                    | Single_result (Attestation_result result) ->
                        Some
                          ( tb_slot,
                            Some result.delegate,
                            packed_operation,
                            dal_attestation )
                    | _ ->
                        Some (tb_slot, None, packed_operation, dal_attestation))
                | Empty | Too_large | Receipt No_operation_metadata ->
                    Some (tb_slot, None, packed_operation, dal_attestation))
            | _ -> return None)
          consensus_ops
    | _ ->
        (* that should be unreachable, as there are 4 operation passes *)
        return []

  let get_committee ctxt ~level =
    let open Lwt_result_syntax in
    let cpctxt = new Protocol_client_context.wrap_rpc_context ctxt in
    let*? level = Raw_level.of_int32 level |> wrap in
    let+ pkh_to_shards =
      Plugin.RPC.Dal.dal_shards cpctxt (`Main, `Head 0) ~level ()
    in
    List.fold_left
      (fun acc ({delegate; indexes} : Plugin.RPC.Dal.S.shards_assignment) ->
        Signature.Public_key_hash.Map.add delegate indexes acc)
      Signature.Public_key_hash.Map.empty
      pkh_to_shards

  let dal_attestation (block : block_info) =
    let open Result_syntax in
    let* metadata =
      Option.to_result
        block.infos.metadata
        ~none:
          (TzTrace.make
         @@ Layer1_services.Cannot_read_block_metadata block.infos.hash)
    in
    return (metadata.protocol_data.dal_attestation :> Environment.Bitset.t)

  let is_attested attestation slot_index =
    match Environment.Bitset.mem attestation slot_index with
    | Ok b -> b
    | Error _ -> false

  let is_delegate ctxt ~pkh =
    let open Lwt_result_syntax in
    let cpctxt = new Protocol_client_context.wrap_rpc_context ctxt in
    (* We just want to know whether <pkh> is a delegate. We call
       'context/delegates/<pkh>/deactivated' just because it should be cheaper
       than calling 'context/delegates/<pkh>/' (called [Delegate.info]). *)
    let*! res =
      Plugin.Alpha_services.Delegate.deactivated cpctxt (`Main, `Head 0) pkh
    in
    return @@ match res with Ok _deactivated -> true | Error _ -> false

  (* Section of helpers for Skip lists *)

  module Skip_list = struct
    type cell = Dal.Slots_history.t

    type hash = Dal.Slots_history.Pointer_hash.t

    let cell_encoding = Dal.Slots_history.encoding

    let hash_encoding = Dal.Slots_history.Pointer_hash.encoding

    let cell_equal = Dal.Slots_history.equal

    let hash_equal = Dal.Slots_history.Pointer_hash.equal

    let cell_hash = Dal.Slots_history.hash

    (* This function returns the list of cells of the DAL skip list constructed
       at the level of the block whose info are given. For that, it calls the
       {!Plugin.RPC.Dal.skip_list_cells_of_level} RPC that directly retrieves
       the list of cells from the L1 context. In case the entry in the context
       is not initialized yet, the empty list is returned.

       Compared to the old implementation in {!cells_of_level_legacy}, this
       version is much simpler as it doesn't redo the computations. On the
       contrary, the legacy version accesses published DAL commitments and the
       attestation bitset in the block's metadata, and then reconstructs the
       cells of the skip list by calling the appropriate DAL function in the
       protocol. *)

    let cells_of_level (block_info : block_info) ctxt ~dal_constants
        ~pred_publication_level_dal_constants:_ =
      let open Lwt_result_syntax in
      let cpctxt = new Protocol_client_context.wrap_rpc_context ctxt in
      let attested_level = block_info.infos.header.shell.level in
      let published_level =
        Int32.sub
          attested_level
          (Int32.of_int dal_constants.Dal_plugin.attestation_lag)
      in
      (* 1. There are no cells for [published_level = 0]. *)
      if published_level <= 0l then return []
      else
        Plugin.RPC.Dal.skip_list_cells_of_level
          cpctxt
          (`Main, `Level attested_level)
          ()
  end

  module RPC = struct
    let directory skip_list_cells_store =
      RPC_directory.directory skip_list_cells_store
  end
end

let () = Dal_plugin.register (module Plugin)
