(*****************************************************************************)
(*                                                                           *)
(* Open Source License                                                       *)
(* Copyright (c) 2021 Nomadic Labs <contact@nomadic-labs.com>                *)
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
module Profiler = Baking_profiler.Baker_profiler

type unsigned_block = {
  unsigned_block_header : Block_header.t;
  operations : Tezos_base.Operation.t list list;
  manager_operations_infos : Baking_state.manager_operations_infos option;
}

type simulation_kind =
  | Filter of Operation_pool.Prioritized.t
  | Apply of {
      ordered_pool : Operation_pool.ordered_pool;
      payload_hash : Block_payload_hash.t;
    }

(* [forge_faked_protocol_data ?payload_hash ~payload_round ~seed_nonce_hash
   ~liquidity_baking_toggle_vote] forges a fake [block_header_data] with
   [payload_hash] ([zero] by default), [payload_round], [seed_nonce_hash],
   [liquidity_baking_toggle_vote] and with an empty [proof_of_work_nonce] and a
   dummy [signature]. *)
let forge_faked_protocol_data ?(payload_hash = Block_payload_hash.zero)
    ~payload_round ~seed_nonce_hash ~liquidity_baking_toggle_vote () =
  Block_header.
    {
      contents =
        {
          payload_hash;
          payload_round;
          seed_nonce_hash;
          proof_of_work_nonce = Baking_pow.empty_proof_of_work_nonce ();
          per_block_votes =
            {liquidity_baking_vote = liquidity_baking_toggle_vote};
        };
      signature = Signature.zero;
    }

let convert_operation (op : packed_operation) : Tezos_base.Operation.t =
  {
    shell = op.shell;
    proto =
      Data_encoding.Binary.to_bytes_exn
        Alpha_context.Operation.protocol_data_encoding
        op.protocol_data;
  }

(* [finalize_block_header] updates the [shell_header] that was created
   with dummy fields at the beginning of the block construction. It
   increments the [level] and sets the actual [operations_hash],
   [fitness], [validation_passes], and [context] (the predecessor
   resulting context hash).

   When the operations from the block have been applied, the [fitness]
   is simply retrieved from the [validation_result]. Otherwise, the
   [fitness] is computed from the [round] and [locked_round]
   arguments. *)
let finalize_block_header ~shell_header ~validation_result ~operations_hash
    ~(pred_info : Baking_state_types.block_info) ~pred_resulting_context_hash
    ~round ~locked_round =
  let open Lwt_result_syntax in
  let* fitness =
    match validation_result with
    | Some {Tezos_protocol_environment.fitness; _} -> return fitness
    | None ->
        let*? level =
          Environment.wrap_tzresult @@ Raw_level.of_int32
          @@ Int32.succ shell_header.Tezos_base.Block_header.level
        in
        let*? fitness =
          Environment.wrap_tzresult
          @@ Fitness.create
               ~level
               ~round
               ~predecessor_round:pred_info.round
               ~locked_round
        in
        return (Fitness.to_raw fitness)
  in
  let validation_passes = List.length Main.validation_passes in
  let header =
    Tezos_base.Block_header.
      {
        shell_header with
        level = Int32.succ shell_header.level;
        validation_passes;
        operations_hash;
        fitness;
        context = pred_resulting_context_hash;
      }
  in
  return header

let retain_live_operations_only ~live_blocks operation_pool =
  Operation_pool.Prioritized.filter
    (fun ({shell; _} : packed_operation) ->
      Block_hash.Set.mem shell.branch live_blocks)
    operation_pool

(* [check_protocol_changed] checks whether the protocol will change with the current
   block. This function returns true if the block is the last of an [adoption]
   period. It can also return true if an [user_activated_upgrades] is given. *)
let check_protocol_changed ~user_activated_upgrades ~level
    ~(validation_result : Tezos_protocol_environment.validation_result option)
    ~(incremental : Baking_simulator.incremental) =
  let open Lwt_result_syntax in
  match
    Tezos_base.Block_header.get_forced_protocol_upgrade
      ~user_activated_upgrades
      ~level
  with
  | None -> (
      match validation_result with
      | None -> (
          let context = Validate.get_initial_ctxt (fst incremental.state) in
          let* voting_period =
            Lwt.map
              Environment.wrap_tzresult
              (Voting_period.get_current context)
          in
          match voting_period.kind with
          | Voting_period.Proposal | Exploration | Cooldown | Promotion ->
              return_false
          | Adoption ->
              Lwt.map
                Environment.wrap_tzresult
                (Voting_period.is_last_block context))
      | Some validation_result ->
          let*! next_protocol =
            Context_ops.get_protocol validation_result.context
          in
          return Protocol_hash.(Protocol.hash <> next_protocol))
  | Some next_protocol -> return Protocol_hash.(Protocol.hash <> next_protocol)

(* [filter_via_node] filters operations using
   {!Operation_selection.filter_operations_without_simulation} and then applies
   them in a block via {!Node_rpc.preapply_block}. [filter_via_node] returns a
   [shell_header], the list of operations that have been applied in the block
   and the [payload_hash] corresponding to these operations. *)
let filter_via_node ~chain_id ~fees_config ~hard_gas_limit_per_block
    ~faked_protocol_data ~timestamp ~(pred_info : Baking_state_types.block_info)
    ~payload_round ~operation_pool cctxt =
  let open Lwt_result_syntax in
  let chain = `Hash chain_id in
  let filtered_operations =
    (Operation_selection.filter_operations_without_simulation
       fees_config
       ~hard_gas_limit_per_block
       operation_pool
     [@profiler.record_f
       {verbosity = Debug} "filter operations without simulation"])
  in
  let* shell_header, preapply_result =
    (Node_rpc.preapply_block
       cctxt
       ~chain
       ~head:pred_info.hash
       ~timestamp
       ~protocol_data:faked_protocol_data
       filtered_operations
     [@profiler.record_s {verbosity = Debug} "Node: preapply block"])
  in
  (* only retain valid operations *)
  let operations =
    List.map (fun l -> List.map snd l.Preapply_result.applied) preapply_result
  in
  let payload_hash =
    let operation_hashes =
      Stdlib.List.tl operations |> List.flatten
      |> List.map Tezos_base.Operation.hash
    in
    Block_payload.hash
      ~predecessor_hash:shell_header.predecessor
      ~payload_round
      operation_hashes
  in
  let manager_operations_infos =
    None
    (* We do not compute operations infos from node results to avoid potential
       costly computation *)
  in
  return (shell_header, operations, manager_operations_infos, payload_hash)

(* [filter_with_context] filters operations using a local context via
   {!Operation_selection.filter_operations_with_simulation} and a fresh state
   from {!Baking_simulator.begin_construction}. [finalize_block_header] is then
   called and a [shell_header], the list of operations and the corresponding
   [payload_hash] are returned. If the block is a transition block,
   [filter_via_node] is called to return these values. *)
let filter_with_context ~chain_id ~fees_config ~hard_gas_limit_per_block
    ~faked_protocol_data ~user_activated_upgrades ~timestamp
    ~(pred_info : Baking_state_types.block_info) ~pred_resulting_context_hash
    ~force_apply ~round ~context_index ~payload_round ~operation_pool cctxt =
  let open Lwt_result_syntax in
  let* incremental =
    (Baking_simulator.begin_construction
       ~timestamp
       ~protocol_data:faked_protocol_data
       ~force_apply
       ~pred_resulting_context_hash
       context_index
       pred_info
       chain_id [@profiler.record_s {verbosity = Debug} "begin construction"])
  in
  let* {
         Operation_selection.operations;
         validation_result;
         operations_hash;
         manager_operations_infos;
         _;
       } =
    (Operation_selection.filter_operations_with_simulation
       incremental
       fees_config
       ~hard_gas_limit_per_block
       operation_pool
     [@profiler.record_s
       {verbosity = Debug} "filter operations with simulation"])
  in
  let* changed =
    check_protocol_changed
      ~level:(Int32.succ pred_info.shell.level)
      ~user_activated_upgrades
      ~validation_result
      ~incremental
  in
  if changed then
    (* Fallback to processing via node, which knows both old and new protocol. *)
    filter_via_node
      ~chain_id
      ~fees_config
      ~hard_gas_limit_per_block
      ~faked_protocol_data
      ~timestamp
      ~pred_info
      ~payload_round
      ~operation_pool
      cctxt [@profiler.record_s {verbosity = Debug} "filter via node"]
  else
    let* shell_header =
      (finalize_block_header
         ~shell_header:incremental.header
         ~validation_result
         ~operations_hash
         ~pred_info
         ~pred_resulting_context_hash
         ~round
         ~locked_round:None
       [@profiler.record_s {verbosity = Debug} "finalize block header"])
    in
    let operations = List.map (List.map convert_operation) operations in
    let payload_hash =
      let operation_hashes =
        Stdlib.List.tl operations |> List.flatten
        |> List.map Tezos_base.Operation.hash
      in
      Block_payload.hash
        ~predecessor_hash:shell_header.predecessor
        ~payload_round
        operation_hashes
    in
    return (shell_header, operations, manager_operations_infos, payload_hash)

(* [apply_via_node] applies already filtered and validated operations in a block
   via {!Node_rpc.preapply_block}. A [shell_header] is recovered from this call
   and returned alongside of the list of operations and the payload_hash. *)
let apply_via_node ~chain_id ~faked_protocol_data ~timestamp
    ~(pred_info : Baking_state_types.block_info) ~ordered_pool ~payload_hash
    cctxt =
  let open Lwt_result_syntax in
  let chain = `Hash chain_id in
  let operations = Operation_pool.ordered_to_list_list ordered_pool in
  let* shell_header, _preapply_result =
    (Node_rpc.preapply_block
       cctxt
       ~chain
       ~head:pred_info.hash
       ~timestamp
       ~protocol_data:faked_protocol_data
       operations
     [@profiler.record_s {verbosity = Debug} "Node: preapply block"])
  in
  let operations = List.map (List.map convert_operation) operations in
  let manager_operations_infos =
    None
    (* We do not compute operations infos from node results to avoid potential
       costly computation *)
  in
  return (shell_header, operations, manager_operations_infos, payload_hash)

(* [apply_with_context] is similar to [filter_with_context] but filters
   consensus operations only from an [ordered_pool] via
   {!Operation_selection.filter_consensus_operations_only}. *)
let apply_with_context ~chain_id ~faked_protocol_data ~user_activated_upgrades
    ~timestamp ~(pred_info : Baking_state_types.block_info)
    ~pred_resulting_context_hash ~force_apply ~round ~ordered_pool
    ~context_index ~payload_hash cctxt =
  let open Lwt_result_syntax in
  let* incremental =
    (Baking_simulator.begin_construction
       ~timestamp
       ~protocol_data:faked_protocol_data
       ~force_apply
       ~pred_resulting_context_hash
       context_index
       pred_info
       chain_id [@profiler.record_s {verbosity = Debug} "begin construction"])
  in
  (* We still need to filter attestations. Two attestations could be
     referring to the same slot. *)
  let* incremental, ordered_pool =
    (Operation_selection.filter_consensus_operations_only
       incremental
       ordered_pool
     [@profiler.record_s {verbosity = Debug} "filter consensus operations only"])
  in
  let operations = Operation_pool.ordered_to_list_list ordered_pool in
  let operations_hash =
    Operation_list_list_hash.compute
      (List.map
         (fun sl ->
           Operation_list_hash.compute (List.map Operation.hash_packed sl))
         operations)
  in
  (* We need to compute the final [operations_hash] before
     finalizing the block because it will be used in the cache's nonce. *)
  let incremental =
    {incremental with header = {incremental.header with operations_hash}}
  in
  let* validation_result =
    (Baking_simulator.finalize_construction
       incremental
     [@profiler.record_s {verbosity = Debug} "finalize construction"])
  in
  let validation_result = Option.map fst validation_result in
  let* changed =
    check_protocol_changed
      ~level:(Int32.succ pred_info.shell.level)
      ~user_activated_upgrades
      ~validation_result
      ~incremental
  in
  if changed then
    (* Fallback to processing via node, which knows both old and new protocol. *)
    apply_via_node
      ~chain_id
      ~faked_protocol_data
      ~timestamp
      ~pred_info
      ~ordered_pool
      ~payload_hash
      cctxt
  else
    let locked_round_when_no_validation_result =
      (* [locked_round] will not be used in [finalize_block_header] if there is
         a [validation_result] *)
      if Option.is_some validation_result then None
      else
        List.find_map
          (fun {protocol_data = Operation_data protocol_data; _} ->
            match protocol_data.contents with
            | Single (Preattestation {round; _}) -> Some round
            | _ -> None)
          (Option.value (List.hd operations) ~default:[])
    in
    let* shell_header =
      (finalize_block_header
         ~shell_header:incremental.header
         ~validation_result
         ~operations_hash
         ~pred_info
         ~pred_resulting_context_hash
         ~round
         ~locked_round:locked_round_when_no_validation_result
       [@profiler.record_s {verbosity = Debug} "finalize block header"])
    in
    let operations = List.map (List.map convert_operation) operations in
    let manager_operations_infos =
      None
      (* We do not compute operations infos from node results to avoid potential
         costly computation *)
    in
    return (shell_header, operations, manager_operations_infos, payload_hash)

(* [aggregate_preattestations preattestations] constructs a single
   Preattestations_aggregate operation from the given list of [preattestations].

   Each preattestation is assumed to carry a valid BLS signature. All
   preattestations are assumed to target the same branch, level, round, and
   block payload hash. The list is assumed to be conflict-free: i.e., each
   delegate contributes at most one preattestation. *)
let aggregate_preattestations eligible_preattestations =
  let open Result_syntax in
  let aggregate =
    List.fold_left
      (fun acc ({shell; protocol_data} : Kind.preattestation Operation.t) ->
        match (protocol_data.contents, protocol_data.signature) with
        | Single (Preattestation consensus_content), Some (Bls signature) -> (
            let {slot; level; round; block_payload_hash} = consensus_content in
            match acc with
            | None ->
                let consensus_content = {level; round; block_payload_hash} in
                Some (shell, consensus_content, [slot], [signature])
            | Some (shell, consensus_content, committee, signatures) ->
                let committee = slot :: committee in
                let signatures = signature :: signatures in
                Some (shell, consensus_content, committee, signatures))
        | _, _ -> assert false)
      None
      eligible_preattestations
  in
  match aggregate with
  | None -> return_none
  | Some (shell, consensus_content, committee, signatures) -> (
      (* We disable the subgroup check for better performance, as operations
         come from the mempool where it has already been checked. *)
      match
        Signature.Bls.aggregate_signature_opt ~subgroup_check:false signatures
      with
      | Some signature ->
          let contents =
            Single (Preattestations_aggregate {consensus_content; committee})
          in
          let protocol_data = {contents; signature = Some (Bls signature)} in
          return (Some {shell; protocol_data = Operation_data protocol_data})
      | None -> tzfail Baking_errors.Signature_aggregation_failure)

module SlotMap : Map.S with type key = Slot.t = Map.Make (Slot)

(* [filter_best_attestations_per_slot] deduplicates a list of attestation
   operations by selecting, for each slot, the attestation with the highest
   number of DAL-attested slots. *)
let filter_best_attestations_per_slot attestations =
  let dal_attested_slot_count = function
    | None -> 0
    | Some dal_content ->
        (* We use weight for comparison purposes - since all attestations have
           the same number_of_lags, the relative ordering is preserved *)
        Dal.Attestations.weight dal_content.attestations
  in
  let slot_map =
    List.fold_left
      (fun slot_map
           (({protocol_data; _} : Kind.attestation operation) as attestation)
         ->
        let slot, dal_count =
          match protocol_data.contents with
          | Single (Attestation {consensus_content; dal_content}) ->
              (consensus_content.slot, dal_attested_slot_count dal_content)
        in
        SlotMap.update
          slot
          (function
            | None -> Some attestation
            | Some ({protocol_data; _} : Kind.attestation operation) as
              current_value -> (
                match protocol_data.contents with
                | Single (Attestation {dal_content; _}) ->
                    let current_dal_count =
                      dal_attested_slot_count dal_content
                    in
                    if dal_count > current_dal_count then Some attestation
                    else current_value))
          slot_map)
      SlotMap.empty
      attestations
  in
  SlotMap.fold (fun _slot attestation acc -> attestation :: acc) slot_map []

(* [aggregate_attestations attestations] constructs a single
   Attestations_aggregate operation from the given list of [attestations].

   Each attestation is assumed to carry a valid BLS signature. All attestations
   are assumed to target the same branch, level, round, and block payload hash.
   The list is assumed to be conflict-free: i.e., each delegate contributes at
   most one attestation. *)
let aggregate_attestations eligible_attestations =
  let open Result_syntax in
  let aggregate =
    List.fold_left
      (fun acc ({shell; protocol_data} : Kind.attestation Operation.t) ->
        let (Single (Attestation {consensus_content; dal_content})) =
          protocol_data.contents
        in
        let signature =
          match protocol_data.signature with
          | Some (Bls signature) -> signature
          | _ -> assert false
          (* Should not happen because the precondition stipulates
             that eligible attestations only have BLS signatures. *)
        in
        let {slot; level; round; block_payload_hash} = consensus_content in
        match acc with
        | None ->
            let consensus_content = {level; round; block_payload_hash} in
            Some (shell, consensus_content, [(slot, dal_content)], [signature])
        | Some (shell, consensus_content, committee, signatures) ->
            let committee = (slot, dal_content) :: committee in
            let signatures = signature :: signatures in
            Some (shell, consensus_content, committee, signatures))
      None
      eligible_attestations
  in
  match aggregate with
  | None -> return_none
  | Some (shell, consensus_content, committee, signatures) -> (
      (* We disable the subgroup check for better performance, as operations
         come from the mempool where it has already been checked. *)
      match
        Signature.Bls.aggregate_signature_opt ~subgroup_check:false signatures
      with
      | Some signature ->
          let contents =
            Single (Attestations_aggregate {consensus_content; committee})
          in
          let protocol_data = {contents; signature = Some (Bls signature)} in
          return (Some {shell; protocol_data = Operation_data protocol_data})
      | None -> tzfail Baking_errors.Signature_aggregation_failure)

module SlotSet : Set.S with type elt = Slot.t = Set.Make (Slot)

(* The individual XMSS messages and the watermark bytes are reconstructed with
   [Operation.attestation_signing_message] / [preattestation_signing_message]
   and [Operation.consensus_watermark_bytes], the same protocol helpers the
   node uses to verify the aggregate (see [Validate]), so the proof the baker
   assembles here stays byte-identical to what validation reconstructs. *)

(* Reconstruct the [(public_key, message)] pairs and committee entries of a
   pre-existing Xmss_attestations_aggregate so it can be folded into a fresh
   aggregate as a recursive-aggregation child (see [Signature.Xmss.aggregate]
   [~children]). Each committee member's message is rebuilt exactly as the node
   does when verifying the proof. Returns [None] if any committee member's XMSS
   public key cannot be resolved — because the [get_validators] fetch failed,
   or because no fetch was made at all (the pool held no individual XMSS
   (pre)attestation, see [forge]). The caller must then pass the pre-existing
   aggregate through unchanged rather than merge without it, which would drop
   its committee. *)
let reconstruct_xmss_attestations_child
    ~(xmss_pk_of_slot : Raw_level.t -> Slot.t -> Signature.public_key option)
    ({protocol_data = Operation_data protocol_data; _} : packed_operation) =
  match protocol_data.contents with
  | Single
      (Xmss_attestations_aggregate
         {consensus_content = {level; _}; committee; proof}) ->
      (* A child proof carries the claims it covers, so folding it in needs
         nothing but the proof itself. Resolving every slot's key is kept as a
         gate: a child whose signers this node cannot name is one it cannot
         check either, so an unresolvable child makes the caller skip the
         merge and keep the pre-existing aggregate as-is. *)
      List.fold_left
        (fun acc (slot, dal_content) ->
          match acc with
          | None -> None
          | Some entries -> (
              match xmss_pk_of_slot level slot with
              | Some (Signature.Xmss _pk) ->
                  Some ((slot, dal_content) :: entries)
              | _ -> None))
        (Some [])
        committee
      |> Option.map (fun entries -> (entries, proof))
  | _ -> None

(* Building an XMSS aggregate proof is CPU-bound and can take seconds. The
   leanVM binding releases the OCaml runtime lock while proving, but the
   calling thread still blocks; run it on a preemptive worker so the baker's
   Lwt event loop keeps processing events (other delegates' consensus
   operations, the mempool, timeouts) meanwhile. *)
let detach_xmss_aggregate ~watermark ~children triples =
  Lwt_preemptive.detach
    (fun () -> Signature.Xmss.aggregate ~watermark ~children triples)
    ()

(* [filter_valid_xmss_signatures ~kind ~watermark triple_of ops] keeps the
   operations of [ops] whose XMSS signature checks.

   The baker's pool also holds branch_delayed operations, whose signatures the
   mempool never checked: a future-level consensus operation is classified
   before its signature is looked at. Any peer can therefore plant one with a
   garbage signature. leanVM fails the whole aggregate on a single invalid
   signature, which would fail every forge while that operation stays in the
   pool, so each signature is checked before aggregating and an invalid one is
   dropped.

   This must run before deduplicating by slot: otherwise a garbage operation
   for an honest attester's slot could displace the valid one and keep that
   attester out of the aggregate.

   [triple_of op] is [None] when [op]'s key cannot be resolved; such an
   operation is kept here and dropped by the caller as before. The checks run on
   a preemptive worker, like [detach_xmss_aggregate], to keep the event loop
   free. *)
let filter_valid_xmss_signatures ~kind ~watermark triple_of ops =
  let open Lwt_syntax in
  let* valid, invalid =
    Lwt_preemptive.detach
      (fun () ->
        List.partition
          (fun op ->
            match triple_of op with
            | None -> true
            | Some (pk, signature, message) ->
                Signature.Xmss.check ~watermark pk signature message)
          ops)
      ()
  in
  let* () =
    match invalid with
    | [] -> return_unit
    | _ :: _ ->
        Baking_events.Forge_worker.(
          emit xmss_invalid_signatures_dropped (List.length invalid, kind))
  in
  return valid

(* [aggregate_xmss_attestations ~chain_id ~xmss_pk_of_slot ?children attestations]
   constructs a single Xmss_attestations_aggregate operation. Unlike BLS,
   XMSS aggregation requires each signer's public key and signed message, so
   [xmss_pk_of_slot] must resolve the full XMSS consensus public key of each
   committee slot. Each attestation is assumed to target the same branch,
   level, round and block payload hash. Its signature is not assumed valid:
   one that fails to check is dropped (see [filter_valid_xmss_signatures]).

   [children] holds pre-existing Xmss_attestations_aggregate operations (from a
   reproposal pool) to fold in via recursive proof aggregation, so a single
   valid aggregate is produced rather than two conflicting ones. A merged
   aggregate is built only when at least one *fresh* attestation contributes a
   new signer; with no fresh signer to add, this returns [None] and the caller
   keeps the pre-existing aggregate(s) as-is rather than needlessly re-proving
   them. *)
let aggregate_xmss_attestations ~chain_id
    ~(xmss_pk_of_slot : Raw_level.t -> Slot.t -> Signature.public_key option)
    ?(children = []) eligible_attestations =
  let open Lwt_result_syntax in
  (* The pool may hold several attestations for the same slot, differing only
     in their [dal_content]. Keeping both would put the slot twice in the
     committee, and [Validate.handle_xmss_attestations_aggregate_conflicts]
     rejects the second occurrence with [Conflicting_consensus_operation] — the
     baker would forge a block failing its own validation. Deduplicate exactly
     as the BLS path does in [aggregate_attestations]. *)
  let watermark =
    Operation.consensus_watermark_bytes Operation.(Attestation chain_id)
  in
  let*! eligible_attestations =
    filter_valid_xmss_signatures
      ~kind:"attestations"
      ~watermark
      (fun ({shell; protocol_data} : Kind.attestation Operation.t) ->
        let (Single (Attestation {consensus_content; dal_content})) =
          protocol_data.contents
        in
        match
          ( protocol_data.signature,
            xmss_pk_of_slot consensus_content.level consensus_content.slot )
        with
        | Some (Signature.Xmss signature), Some (Signature.Xmss pk) ->
            Some
              ( pk,
                signature,
                Operation.attestation_signing_message
                  shell
                  consensus_content
                  dal_content )
        | _ -> None)
      eligible_attestations
  in
  let eligible_attestations =
    filter_best_attestations_per_slot eligible_attestations
  in
  let reconstructed_children =
    List.map (reconstruct_xmss_attestations_child ~xmss_pk_of_slot) children
  in
  (* Merging while a child could not be reconstructed would emit a fresh
     aggregate that silently omits that child's whole committee. On the
     predecessor quorum a block must embed, dropping a committee is exactly the
     below-threshold, hard-to-diagnose block this carry-over exists to prevent.
     Keep the pre-existing aggregate(s) untouched instead: the cost is the
     fresh individual attestations, which are the optional part, and the
     certified quorum survives. (When no key resolves at all — a failed
     [get_validators], already reported by
     [xmss_aggregation_disabled_fetch_failed] — no fresh signer is retained
     either, so this is the same outcome by a shorter route.) *)
  if not (List.for_all Option.is_some reconstructed_children) then return_none
  else
    let children = List.filter_map Fun.id reconstructed_children in
    let child_proofs = List.map snd children in
    let child_entries = List.concat_map fst children in
    let aggregated_slots =
      List.fold_left
        (fun set (slot, _) -> SlotSet.add slot set)
        SlotSet.empty
        child_entries
    in
    let*? acc =
      let open Result_syntax in
      List.fold_left_e
        (fun acc ({shell; protocol_data} : Kind.attestation Operation.t) ->
          let (Single (Attestation {consensus_content; dal_content})) =
            protocol_data.contents
          in
          let {slot; level; round; block_payload_hash} = consensus_content in
          if SlotSet.mem slot aggregated_slots then
            (* Already covered by a pre-existing aggregate child; skip to keep the
             committee duplicate-free. *)
            return acc
          else
            match (protocol_data.signature, xmss_pk_of_slot level slot) with
            | Some (Signature.Xmss signature), Some (Signature.Xmss pk) ->
                let message =
                  Operation.attestation_signing_message
                    shell
                    consensus_content
                    dal_content
                in
                let entry = (slot, dal_content) in
                let triple = (pk, signature, message) in
                return
                  (match acc with
                  | None ->
                      let consensus_content =
                        {level; round; block_payload_hash}
                      in
                      Some (shell, consensus_content, [entry], [triple])
                  | Some (shell, consensus_content, committee, triples) ->
                      Some
                        ( shell,
                          consensus_content,
                          entry :: committee,
                          triple :: triples ))
            | _ ->
                (* Cannot resolve this attester's XMSS public key — e.g. the
                 [get_validators] fetch failed, so [xmss_pk_of_slot] returns
                 [None] for every slot. Drop this attestation from the
                 aggregate: it was already removed from the block's other
                 operations during partitioning, so omitting it yields a valid
                 (smaller) block instead of failing the whole forge. The
                 committee entry and its proof triple are dropped together to
                 keep them in 1-to-1 correspondence. *)
                return acc)
        None
        eligible_attestations
    in
    match acc with
    | None ->
        (* No fresh signer to add: leave any pre-existing aggregate untouched. *)
        return_none
    | Some (shell, consensus_content, committee, triples) -> (
        let*! proof_opt =
          detach_xmss_aggregate ~watermark ~children:child_proofs triples
        in
        match proof_opt with
        | Some proof ->
            let contents =
              Single
                (Xmss_attestations_aggregate
                   {
                     consensus_content;
                     committee = committee @ child_entries;
                     proof;
                   })
            in
            let protocol_data = {contents; signature = None} in
            return (Some {shell; protocol_data = Operation_data protocol_data})
        | None -> tzfail Baking_errors.Signature_aggregation_failure)

(* Preattestation counterpart of {!reconstruct_xmss_attestations_child}; the
   committee is a plain slot list (no dal_content). *)
let reconstruct_xmss_preattestations_child
    ~(xmss_pk_of_slot : Raw_level.t -> Slot.t -> Signature.public_key option)
    ({protocol_data = Operation_data protocol_data; _} : packed_operation) =
  match protocol_data.contents with
  | Single
      (Xmss_preattestations_aggregate
         {consensus_content = {level; _}; committee; proof}) ->
      (* See [reconstruct_xmss_attestations_child]: the proof needs nothing
         alongside it, and the key resolution stays as a gate. *)
      List.fold_left
        (fun acc slot ->
          match acc with
          | None -> None
          | Some entries -> (
              match xmss_pk_of_slot level slot with
              | Some (Signature.Xmss _pk) -> Some (slot :: entries)
              | _ -> None))
        (Some [])
        committee
      |> Option.map (fun entries -> (entries, proof))
  | _ -> None

(* [aggregate_xmss_preattestations ~chain_id ~xmss_pk_of_slot ?children
   preattestations] constructs a single Xmss_preattestations_aggregate
   operation. See {!aggregate_xmss_attestations} for the preconditions and the
   [children] recursive-aggregation semantics. *)
let aggregate_xmss_preattestations ~chain_id
    ~(xmss_pk_of_slot : Raw_level.t -> Slot.t -> Signature.public_key option)
    ?(children = []) eligible_preattestations =
  let open Lwt_result_syntax in
  let watermark =
    Operation.consensus_watermark_bytes Operation.(Preattestation chain_id)
  in
  (* Before the fold below, which deduplicates by slot: see
     [filter_valid_xmss_signatures]. *)
  let*! eligible_preattestations =
    filter_valid_xmss_signatures
      ~kind:"preattestations"
      ~watermark
      (fun ({shell; protocol_data} : Kind.preattestation Operation.t) ->
        let (Single (Preattestation consensus_content)) =
          protocol_data.contents
        in
        match
          ( protocol_data.signature,
            xmss_pk_of_slot consensus_content.level consensus_content.slot )
        with
        | Some (Signature.Xmss signature), Some (Signature.Xmss pk) ->
            Some
              ( pk,
                signature,
                Operation.preattestation_signing_message shell consensus_content
              )
        | _ -> None)
      eligible_preattestations
  in
  let reconstructed_children =
    List.map (reconstruct_xmss_preattestations_child ~xmss_pk_of_slot) children
  in
  (* See [aggregate_xmss_attestations]: never merge at the cost of silently
     losing a child's committee. *)
  if not (List.for_all Option.is_some reconstructed_children) then return_none
  else
    let children = List.filter_map Fun.id reconstructed_children in
    let child_proofs = List.map snd children in
    let child_entries = List.concat_map fst children in
    let aggregated_slots =
      List.fold_left
        (fun set slot -> SlotSet.add slot set)
        SlotSet.empty
        child_entries
    in
    let*? _, acc =
      let open Result_syntax in
      List.fold_left_e
        (fun (aggregated_slots, acc)
             ({shell; protocol_data} : Kind.preattestation Operation.t)
           ->
          let (Single (Preattestation consensus_content)) =
            protocol_data.contents
          in
          let {slot; level; round; block_payload_hash} = consensus_content in
          if SlotSet.mem slot aggregated_slots then
            (* Already covered by a pre-existing aggregate child, or by an
               earlier preattestation for the same slot. Preattestations carry
               no [dal_content], so same-slot duplicates are interchangeable and
               the first one wins. Keeping both would put the slot twice in the
               committee, which
               [Validate.handle_xmss_preattestations_aggregate_conflicts]
               rejects with [Conflicting_consensus_operation]. *)
            return (aggregated_slots, acc)
          else
            match (protocol_data.signature, xmss_pk_of_slot level slot) with
            | Some (Signature.Xmss signature), Some (Signature.Xmss pk) ->
                let message =
                  Operation.preattestation_signing_message
                    shell
                    consensus_content
                in
                let triple = (pk, signature, message) in
                (* Mark the slot only once it actually joins the committee, so
                   that a duplicate is still considered when the first
                   occurrence was dropped for an unresolvable key. *)
                let aggregated_slots = SlotSet.add slot aggregated_slots in
                return
                  ( aggregated_slots,
                    match acc with
                    | None ->
                        let consensus_content =
                          {level; round; block_payload_hash}
                        in
                        Some (shell, consensus_content, [slot], [triple])
                    | Some (shell, consensus_content, committee, triples) ->
                        Some
                          ( shell,
                            consensus_content,
                            slot :: committee,
                            triple :: triples ) )
            | _ ->
                (* See [aggregate_xmss_attestations]: drop preattestations whose
                 XMSS public key cannot be resolved rather than failing the
                 whole forge. *)
                return (aggregated_slots, acc))
        (aggregated_slots, None)
        eligible_preattestations
    in
    match acc with
    | None ->
        (* No fresh signer to add: leave any pre-existing aggregate untouched. *)
        return_none
    | Some (shell, consensus_content, committee, triples) -> (
        let*! proof_opt =
          detach_xmss_aggregate ~watermark ~children:child_proofs triples
        in
        match proof_opt with
        | Some proof ->
            let contents =
              Single
                (Xmss_preattestations_aggregate
                   {
                     consensus_content;
                     committee = committee @ child_entries;
                     proof;
                   })
            in
            let protocol_data = {contents; signature = None} in
            return (Some {shell; protocol_data = Operation_data protocol_data})
        | None -> tzfail Baking_errors.Signature_aggregation_failure)

(* [partition_consensus_operations_on_proposal operations] partitions consensus
   operations as follows :
   - an optional pre-existing Attestations_aggregate
   - a list of tz4 attestations eligible for aggregation
   - a list of tz6 attestations eligible for aggregation
   - a list of pre-existing Xmss_attestations_aggregate operations
   - a Prioritized_operation_set of remaining operations

   A fresh proposal carries over the attestations of the proposal it replaces
   (see [State_transitions.propose_block_action]), so its pool can already hold
   an aggregate; like on a reproposal, it is folded into the fresh one rather
   than emitted next to it. *)
let partition_consensus_operations_on_proposal consensus_operations =
  let open Operation_pool in
  Prioritized_operation_set.fold
    (fun operation
         ( attestations_aggregate_opt,
           eligible_attestations,
           eligible_xmss_attestations,
           xmss_attestations_aggregates,
           remaining_operations )
       ->
      let ({shell; protocol_data = Operation_data protocol_data; _} as
           packed_operation) =
        Prioritized_operation.packed operation
      in
      match (protocol_data.contents, protocol_data.signature) with
      | Single (Attestation _), Some (Bls _) ->
          let attestation : Kind.attestation Operation.t =
            {shell; protocol_data}
          in
          let remaining_operations =
            Prioritized_operation_set.remove operation remaining_operations
          in
          ( attestations_aggregate_opt,
            attestation :: eligible_attestations,
            eligible_xmss_attestations,
            xmss_attestations_aggregates,
            remaining_operations )
      | Single (Attestation _), Some (Xmss _) ->
          let attestation : Kind.attestation Operation.t =
            {shell; protocol_data}
          in
          let remaining_operations =
            Prioritized_operation_set.remove operation remaining_operations
          in
          ( attestations_aggregate_opt,
            eligible_attestations,
            attestation :: eligible_xmss_attestations,
            xmss_attestations_aggregates,
            remaining_operations )
      | ( Single (Attestations_aggregate {consensus_content; committee}),
          Some (Bls signature) ) ->
          let attestations_aggregate_opt =
            Some
              (shell, consensus_content, committee, signature, packed_operation)
          in
          let remaining_operations =
            Prioritized_operation_set.remove operation remaining_operations
          in
          ( attestations_aggregate_opt,
            eligible_attestations,
            eligible_xmss_attestations,
            xmss_attestations_aggregates,
            remaining_operations )
      | Single (Xmss_attestations_aggregate _), _ ->
          let remaining_operations =
            Prioritized_operation_set.remove operation remaining_operations
          in
          ( attestations_aggregate_opt,
            eligible_attestations,
            eligible_xmss_attestations,
            packed_operation :: xmss_attestations_aggregates,
            remaining_operations )
      | _, _ ->
          ( attestations_aggregate_opt,
            eligible_attestations,
            eligible_xmss_attestations,
            xmss_attestations_aggregates,
            remaining_operations ))
    consensus_operations
    (None, [], [], [], consensus_operations)

(* [partition_consensus_operations_on_reproposal consensus_operations] partitions
   [consensus_operations] as follows :
   - an optional Attestations_aggregate
   - an optional Preattestations_aggregate
   - a list of attestations eligible for aggregation
   - a list of preattestations eligible for aggregation
   - a list containing all other remaining consensus operations *)
let partition_consensus_operations_on_reproposal consensus_operations =
  List.fold_left
    (fun ( attestations_aggregate_opt,
           preattestations_aggregate_opt,
           eligible_attestations,
           eligible_preattestations,
           other_operations )
         operation
       ->
      let {shell; protocol_data = Operation_data protocol_data} = operation in
      let {contents; signature} = protocol_data in
      match (contents, signature) with
      | Single (Preattestation _), Some (Bls _) ->
          let op : Kind.preattestation Operation.t = {shell; protocol_data} in
          let eligible_preattestations = op :: eligible_preattestations in
          ( attestations_aggregate_opt,
            preattestations_aggregate_opt,
            eligible_attestations,
            eligible_preattestations,
            other_operations )
      | Single (Attestation _), Some (Bls _) ->
          let op : Kind.attestation Operation.t = {shell; protocol_data} in
          let eligible_attestations = op :: eligible_attestations in
          ( attestations_aggregate_opt,
            preattestations_aggregate_opt,
            eligible_attestations,
            eligible_preattestations,
            other_operations )
      | ( Single (Preattestations_aggregate {consensus_content; committee}),
          Some (Bls signature) ) ->
          let preattestations_aggregate_opt =
            Some (shell, consensus_content, committee, signature, operation)
          in
          ( attestations_aggregate_opt,
            preattestations_aggregate_opt,
            eligible_attestations,
            eligible_preattestations,
            other_operations )
      | ( Single (Attestations_aggregate {consensus_content; committee}),
          Some (Bls signature) ) ->
          let attestations_aggregate_opt =
            Some (shell, consensus_content, committee, signature, operation)
          in
          ( attestations_aggregate_opt,
            preattestations_aggregate_opt,
            eligible_attestations,
            eligible_preattestations,
            other_operations )
      | _ ->
          let other_operations = operation :: other_operations in
          ( attestations_aggregate_opt,
            preattestations_aggregate_opt,
            eligible_attestations,
            eligible_preattestations,
            other_operations ))
    (None, None, [], [], [])
    consensus_operations

let aggregate_attestations aggregate_opt eligible_attestations =
  let open Result_syntax in
  let eligible_attestations =
    filter_best_attestations_per_slot eligible_attestations
  in
  match (aggregate_opt, eligible_attestations) with
  | None, [] -> return_none
  | None, _ :: _ ->
      (* The proposal did not contain an aggregate. Since additional eligible
         attestations are available, we must aggregate them and include the
         result in the reproposal. *)
      aggregate_attestations eligible_attestations
  | Some (_, _, _, _, operation), [] -> return_some operation
  | Some (shell, consensus_content, committee, signature, _), _ :: _ -> (
      (* The proposal already contains an aggregate.
         We must incorporate additional attestations *)
      let aggregated_slots =
        (* Build the set of aggregated slots for a logarithmic presence lookup *)
        SlotSet.of_list (Operation.committee_slots committee)
      in
      (* Gather slots and signatures incorporating fresh attestations. *)
      let committee, signatures =
        List.fold_left
          (fun ((slots, signatures) as acc)
               ({protocol_data; _} : Kind.attestation operation)
             ->
            match (protocol_data.contents, protocol_data.signature) with
            | ( Single (Attestation {consensus_content; dal_content}),
                Some (Bls signature) )
              when not (SlotSet.mem consensus_content.slot aggregated_slots) ->
                ( (consensus_content.slot, dal_content) :: slots,
                  signature :: signatures )
            | _ -> acc)
          (committee, [signature])
          eligible_attestations
      in
      (* We disable the subgroup check for better performance, as operations
         come from the mempool where it has already been checked. *)
      match
        Signature.Bls.aggregate_signature_opt ~subgroup_check:false signatures
      with
      | Some signature ->
          let contents =
            Single (Attestations_aggregate {consensus_content; committee})
          in
          let protocol_data = {contents; signature = Some (Bls signature)} in
          let attestations_aggregate =
            {shell; protocol_data = Operation_data protocol_data}
          in
          return_some attestations_aggregate
      | None -> tzfail Baking_errors.Signature_aggregation_failure)

(* [aggregate_attestations_on_proposal attestations] replaces all eligible
   attestations from [attestations] by a single Attestations_aggregate.

   All attestations are assumed to target the same branch, level, round and
   block_payload_hash.

   Eligible XMSS attestations are likewise replaced by a single
   Xmss_attestations_aggregate, into which a pre-existing one is folded; with
   no fresh XMSS signer, the pre-existing aggregate is passed through
   unchanged. *)
let aggregate_attestations_on_proposal ~chain_id ~xmss_pk_of_slot attestations =
  let open Lwt_result_syntax in
  let ( attestations_aggregate_opt,
        eligible_attestations,
        eligible_xmss_attestations,
        xmss_attestations_aggregates,
        remaining_attestations ) =
    partition_consensus_operations_on_proposal attestations
  in
  let add_opt set = function
    | Some aggregate ->
        let open Operation_pool in
        Prioritized_operation_set.add
          (Prioritized_operation.extern ~priority:1 aggregate)
          set
    | None -> set
  in
  let*? bls_aggregate_opt =
    aggregate_attestations attestations_aggregate_opt eligible_attestations
  in
  (* Same invariant as on a reproposal: a valid block carries at most one
     Xmss_attestations_aggregate, and both the merge below and the
     no-fresh-signer pass-through assume it. Fail with a diagnosable error
     rather than forge a block the protocol rejects. *)
  let* () =
    match xmss_attestations_aggregates with
    | [] | [_] -> return_unit
    | _ :: _ :: _ ->
        tzfail (Baking_errors.Multiple_xmss_aggregates {kind = "attestations"})
  in
  let* xmss_aggregate_opt =
    aggregate_xmss_attestations
      ~chain_id
      ~xmss_pk_of_slot
      ~children:xmss_attestations_aggregates
      eligible_xmss_attestations
  in
  (* A merged aggregate absorbed the pre-existing one as a child, so that one
     must not be re-included; when no fresh signer made a merge necessary, pass
     it through unchanged. *)
  let xmss_attestations_ops =
    match xmss_aggregate_opt with
    | Some op -> [op]
    | None -> xmss_attestations_aggregates
  in
  return
  @@ List.fold_left
       (fun set op -> add_opt set (Some op))
       (add_opt remaining_attestations bls_aggregate_opt)
       xmss_attestations_ops

let aggregate_preattestations_on_reproposal aggregate_opt
    eligible_preattestations =
  let open Result_syntax in
  match (aggregate_opt, eligible_preattestations) with
  | None, [] -> return_none
  | None, _ :: _ ->
      (* The proposal did not contain an aggregate. Since additional eligible
         preattestations are available, we must aggregate them and include the
         result in the reproposal. *)
      aggregate_preattestations eligible_preattestations
  | Some (_, _, _, _, operation), [] -> return_some operation
  | Some (shell, consensus_content, committee, signature, _), _ :: _ -> (
      (* The proposal already contains an aggregate.
         We must incorporate additional attestations *)
      let aggregated_slots =
        (* Build the set of aggregated slots for a logarithmic presence lookup *)
        SlotSet.of_list committee
      in
      (* Gather slots and signatures incorporating fresh attestations. *)
      let committee, signatures =
        List.fold_left
          (fun ((slots, signatures) as acc)
               ({protocol_data; _} : Kind.preattestation operation)
             ->
            match (protocol_data.contents, protocol_data.signature) with
            | Single (Preattestation consensus_content), Some (Bls signature)
              when not (SlotSet.mem consensus_content.slot aggregated_slots) ->
                (consensus_content.slot :: slots, signature :: signatures)
            | _ -> acc)
          (committee, [signature])
          eligible_preattestations
      in
      (* We disable the subgroup check for better performance, as operations
         come from the mempool where it has already been checked. *)
      match
        Signature.Bls.aggregate_signature_opt ~subgroup_check:false signatures
      with
      | Some signature ->
          let contents =
            Single (Preattestations_aggregate {consensus_content; committee})
          in
          let protocol_data = {contents; signature = Some (Bls signature)} in
          let preattestations_aggregate =
            {shell; protocol_data = Operation_data protocol_data}
          in
          return_some preattestations_aggregate
      | None -> tzfail Baking_errors.Signature_aggregation_failure)

(* [aggregate_consensus_operations_on_reproposal consensus_operations] replaces
   all eligible attestations in [consensus_operations] with a single
   Attestations_aggregate, and all eligible preattestation by a single
   Preattestations_aggregate.

   All operations are assumed to target the same branch, level, round and
   block_payload_hash.

   XMSS (pre)attestations are likewise replaced by a single
   Xmss_attestations_aggregate / Xmss_preattestations_aggregate, see below. *)
let aggregate_consensus_operations_on_reproposal ~chain_id ~xmss_pk_of_slot
    consensus_operations =
  let open Lwt_result_syntax in
  let ( attestations_aggregate_opt,
        preattestations_aggregate_opt,
        eligible_attestations,
        eligible_preattestations,
        other_operations ) =
    partition_consensus_operations_on_reproposal consensus_operations
  in
  let*? attestations_aggregate_opt =
    aggregate_attestations attestations_aggregate_opt eligible_attestations
  in
  let*? preattestations_aggregate_opt =
    aggregate_preattestations_on_reproposal
      preattestations_aggregate_opt
      eligible_preattestations
  in
  (* Individual XMSS (pre)attestations are not handled by the partition above;
     neither are pre-existing Xmss_*_aggregate operations carried over from the
     proposal being reproposed. Both land in [other_operations]; sort them out
     here. A pre-existing aggregate is folded into the fresh one via recursive
     proof aggregation (passed as a [child]) so the block carries a single
     aggregate of each kind — the protocol rejects two. When there is no fresh
     individual to add, the pre-existing aggregate is passed through unchanged
     (no needless re-prove); see [aggregate_xmss_(pre)attestations]. *)
  let ( xmss_eligible_attestations,
        xmss_eligible_preattestations,
        xmss_attestations_aggregates,
        xmss_preattestations_aggregates,
        other_operations ) =
    List.fold_left
      (fun (atts, preatts, att_aggs, preatt_aggs, others) operation ->
        let {shell; protocol_data = Operation_data protocol_data} = operation in
        match (protocol_data.contents, protocol_data.signature) with
        | Single (Attestation _), Some (Signature.Xmss _) ->
            let op : Kind.attestation Operation.t = {shell; protocol_data} in
            (op :: atts, preatts, att_aggs, preatt_aggs, others)
        | Single (Preattestation _), Some (Signature.Xmss _) ->
            let op : Kind.preattestation Operation.t = {shell; protocol_data} in
            (atts, op :: preatts, att_aggs, preatt_aggs, others)
        | Single (Xmss_attestations_aggregate _), _ ->
            (atts, preatts, operation :: att_aggs, preatt_aggs, others)
        | Single (Xmss_preattestations_aggregate _), _ ->
            (atts, preatts, att_aggs, operation :: preatt_aggs, others)
        | _ -> (atts, preatts, att_aggs, preatt_aggs, operation :: others))
      ([], [], [], [], [])
      other_operations
  in
  (* A valid block carries at most one Xmss_*_aggregate of each kind, so the
     reproposed pool — coming from a single block's operations — must hold at
     most one of each. The merge below ([children]) and the no-fresh-signer
     pass-through both assume this: with several children sharing a slot the
     merged committee would have a duplicate, and with no fresh signer all
     pre-existing aggregates would be re-emitted, yielding a block the protocol
     rejects. Rather than silently produce such an un-forgeable block, fail with
     a diagnosable error if the invariant is ever violated. *)
  let* () =
    match xmss_attestations_aggregates with
    | [] | [_] -> return_unit
    | _ :: _ :: _ ->
        tzfail (Baking_errors.Multiple_xmss_aggregates {kind = "attestations"})
  in
  let* () =
    match xmss_preattestations_aggregates with
    | [] | [_] -> return_unit
    | _ :: _ :: _ ->
        tzfail
          (Baking_errors.Multiple_xmss_aggregates {kind = "preattestations"})
  in
  let* xmss_attestations_aggregate_opt =
    aggregate_xmss_attestations
      ~chain_id
      ~xmss_pk_of_slot
      ~children:xmss_attestations_aggregates
      xmss_eligible_attestations
  in
  let* xmss_preattestations_aggregate_opt =
    aggregate_xmss_preattestations
      ~chain_id
      ~xmss_pk_of_slot
      ~children:xmss_preattestations_aggregates
      xmss_eligible_preattestations
  in
  (* When a merged aggregate was produced, the pre-existing ones it absorbed as
     children must not also be re-included; when none was produced, pass the
     pre-existing aggregate(s) through unchanged. *)
  let xmss_attestations_ops =
    match xmss_attestations_aggregate_opt with
    | Some op -> [op]
    | None -> xmss_attestations_aggregates
  in
  let xmss_preattestations_ops =
    match xmss_preattestations_aggregate_opt with
    | Some op -> [op]
    | None -> xmss_preattestations_aggregates
  in
  let prepend_opt opt l = match opt with Some op -> op :: l | None -> l in
  return
    (prepend_opt attestations_aggregate_opt
    @@ prepend_opt preattestations_aggregate_opt
    @@ xmss_attestations_ops @ xmss_preattestations_ops @ other_operations)

(* Cache of the per-level [attestation_slot -> consensus_pk] map used to resolve
   XMSS committee members when aggregating individual (pre)attestations.

   On an XMSS network every forged block calls [get_validators] to fetch the
   full committee (up to [consensus_committee_size] delegates) for the attested
   and block levels — a heavy RPC on the block-production critical path.
   Attesting rights are a deterministic function of the cycle's seed and stake
   snapshot, both fixed for the whole cycle, so the map for a given level never
   changes and is safe to reuse across blocks (this is the correctness argument
   for caching — it does not bound the cache size).

   The capacity does NOT need to scale with [blocks_per_cycle]: each forge only
   ever looks up the attested level and the block level (predecessor and
   predecessor + 1), which advance by one per block, so the working set is a
   handful of adjacent levels. Capacity 8 leaves ample headroom for
   reorgs/reproposals around the head; a miss merely triggers a refetch, so
   under-sizing costs an RPC but is never incorrect. *)
module Xmss_committee_cache =
  Aches.Vache.Map (Aches.Vache.FIFO_Precise) (Aches.Vache.Strong)
    (struct
      (* Keyed by the raw level as [int32]: [Raw_level.to_int32] is total, so we
         avoid threading the protocol error monad through [forge] just to build
         [Raw_level.t] keys. *)
      type t = int32

      let equal = Int32.equal

      let hash = Hashtbl.hash
    end)

let xmss_committee_cache : Signature.public_key SlotMap.t Xmss_committee_cache.t
    =
  Xmss_committee_cache.create 8

(* [forge] a new [unsigned_block] in accordance with [simulation_kind] and
   [simulation_mode] *)
let forge (cctxt : #Protocol_client_context.full) ~chain_id
    ~(pred_info : Baking_state_types.block_info) ~pred_resulting_context_hash
    ~pred_live_blocks ~timestamp ~round ~liquidity_baking_toggle_vote
    ~user_activated_upgrades fees_config ~force_apply ~seed_nonce_hash
    ~payload_round simulation_mode simulation_kind constants =
  let open Lwt_result_syntax in
  let hard_gas_limit_per_block =
    constants.Constants.Parametric.hard_gas_limit_per_block
  in
  (* Resolve the full committee XMSS consensus public keys: unlike BLS, XMSS
     aggregation needs each signer's public key. We fetch the attesting rights
     — which now carry the full [consensus_pk] — and index them per level by
     the delegate's (first) [attestation_slot], which is the slot individual
     (pre)attestations carry. Two levels are needed: attestations attest the
     predecessor's level, while preattestations (on reproposal) attest the
     block's own level.

     The fetch is performed only when the pool, before its live-operations
     filtering, holds individual XMSS (pre)attestations. Otherwise
     [xmss_pk_of_slot] resolves nothing, without any RPC: in the common
     all-BLS/ed25519 case, making block production depend on — and block on —
     the [get_validators] RPC would be both wasteful and fragile (e.g. it
     stalls in the forge-worker mockup, whose node only answers context RPCs).
     A pre-existing XMSS aggregate then fails its child reconstruction and is
     passed through unchanged. When the fetch is needed, a failure is
     non-fatal: [xmss_pk_of_slot] then resolves nothing for the levels not
     already cached, and [aggregate_xmss_(pre)attestations] drop the
     (pre)attestations they cannot resolve, so the block is still produced —
     without those (pre)attestations — rather than the forge failing
     outright. *)
  let pool_has_individual_xmss_consensus =
    let is_individual_xmss_consensus_op
        {protocol_data = Operation_data protocol_data; _} =
      match (protocol_data.contents, protocol_data.signature) with
      | Single (Attestation _), Some (Signature.Xmss _)
      | Single (Preattestation _), Some (Signature.Xmss _) ->
          true
      | _ -> false
    in
    match simulation_kind with
    | Filter prioritized_pool ->
        List.exists
          is_individual_xmss_consensus_op
          (Operation_pool.Prioritized_operation_set.operations
             prioritized_pool.consensus)
    | Apply {ordered_pool; _} ->
        List.exists is_individual_xmss_consensus_op ordered_pool.consensus
  in
  let* (xmss_pk_of_slot : Raw_level.t -> Slot.t -> Signature.public_key option)
      =
    if not pool_has_individual_xmss_consensus then
      return (fun (_ : Raw_level.t) (_ : Slot.t) -> None)
    else
      let attested_level = pred_info.shell.level in
      let block_level = Int32.succ attested_level in
      (* Fetch only the levels not already cached; the committee for a level is
         immutable within its cycle, so a hit is always valid. *)
      let missing_levels =
        List.filter
          (fun level ->
            Option.is_none
              (Xmss_committee_cache.find_opt xmss_committee_cache level))
          [attested_level; block_level]
      in
      let*! () =
        if missing_levels = [] then Lwt.return_unit
        else
          let*! validators_res =
            Node_rpc.get_validators
              cctxt
              ~chain:(`Hash chain_id)
              ~levels:missing_levels
              ()
          in
          match validators_res with
          | Error errs ->
              (* Non-fatal: uncached levels resolve to no committee below, so
                 the affected (pre)attestations are dropped and the block is
                 still forged. *)
              Baking_events.Forge_worker.(
                emit xmss_aggregation_disabled_fetch_failed errs)
          | Ok validators ->
              List.iter
                (fun (v : Plugin.RPC.Validators.t) ->
                  let map =
                    List.fold_left
                      (fun acc (d : Plugin.RPC.Validators.delegate) ->
                        SlotMap.add d.attestation_slot d.consensus_pk acc)
                      SlotMap.empty
                      v.delegates
                  in
                  Xmss_committee_cache.replace
                    xmss_committee_cache
                    (Raw_level.to_int32 v.level)
                    map)
                validators ;
              Lwt.return_unit
      in
      return (fun level slot ->
          match
            Xmss_committee_cache.find_opt
              xmss_committee_cache
              (Raw_level.to_int32 level)
          with
          | Some map -> SlotMap.find slot map
          | None -> None)
  in
  let* simulation_kind =
    match simulation_kind with
    | Filter operation_pool ->
        (* We cannot include operations that are not live with respect
           to our predecessor otherwise the node would reject the block. *)
        let filtered_pool =
          (retain_live_operations_only
             ~live_blocks:pred_live_blocks
             operation_pool
           [@profiler.record_f
             {verbosity = Debug} "retain live operations only"])
        in
        let* consensus =
          (aggregate_attestations_on_proposal
             ~chain_id
             ~xmss_pk_of_slot
             filtered_pool.consensus
           [@profiler.record_s
             {verbosity = Debug} "aggregate attestations on proposal"])
        in
        return (Filter {filtered_pool with consensus})
    | Apply {ordered_pool; payload_hash} ->
        let* consensus =
          (aggregate_consensus_operations_on_reproposal
             ~chain_id
             ~xmss_pk_of_slot
             ordered_pool.consensus
           [@profiler.record_s
             {verbosity = Debug} "aggregate consensus on reproposal"])
        in
        let ordered_pool = {ordered_pool with consensus} in
        return (Apply {ordered_pool; payload_hash})
  in
  let* shell_header, operations, manager_operations_infos, payload_hash =
    match (simulation_mode, simulation_kind) with
    | Baking_state.Node, Filter operation_pool ->
        let faked_protocol_data =
          forge_faked_protocol_data
            ~payload_round
            ~seed_nonce_hash
            ~liquidity_baking_toggle_vote
            ()
        in
        (filter_via_node
           ~chain_id
           ~faked_protocol_data
           ~fees_config
           ~hard_gas_limit_per_block
           ~timestamp
           ~pred_info
           ~payload_round
           ~operation_pool
           cctxt [@profiler.record_s {verbosity = Debug} "filter via node"])
    | Node, Apply {ordered_pool; payload_hash} ->
        let faked_protocol_data =
          forge_faked_protocol_data
            ~payload_hash
            ~payload_round
            ~seed_nonce_hash
            ~liquidity_baking_toggle_vote
            ()
        in
        (apply_via_node
           ~chain_id
           ~faked_protocol_data
           ~timestamp
           ~pred_info
           ~ordered_pool
           ~payload_hash
           cctxt [@profiler.record_s {verbosity = Debug} "apply via node"])
    | Local context_index, Filter operation_pool ->
        let faked_protocol_data =
          forge_faked_protocol_data
            ~payload_round
            ~seed_nonce_hash
            ~liquidity_baking_toggle_vote
            ()
        in
        (filter_with_context
           ~chain_id
           ~faked_protocol_data
           ~fees_config
           ~hard_gas_limit_per_block
           ~user_activated_upgrades
           ~timestamp
           ~pred_info
           ~pred_resulting_context_hash
           ~force_apply
           ~round
           ~context_index
           ~payload_round
           ~operation_pool
           cctxt [@profiler.record_s {verbosity = Debug} "filter with context"])
    | Local context_index, Apply {ordered_pool; payload_hash} ->
        let faked_protocol_data =
          forge_faked_protocol_data
            ~payload_hash
            ~payload_round
            ~seed_nonce_hash
            ~liquidity_baking_toggle_vote
            ()
        in
        (apply_with_context
           ~chain_id
           ~faked_protocol_data
           ~user_activated_upgrades
           ~timestamp
           ~pred_info
           ~pred_resulting_context_hash
           ~force_apply
           ~round
           ~ordered_pool
           ~context_index
           ~payload_hash
           cctxt [@profiler.record_s {verbosity = Debug} "apply with context"])
  in
  let* contents =
    (Baking_pow.mine
       ~proof_of_work_threshold:constants.proof_of_work_threshold
       shell_header
       (fun proof_of_work_nonce ->
         {
           Block_header.payload_hash;
           payload_round;
           seed_nonce_hash;
           proof_of_work_nonce;
           per_block_votes =
             {liquidity_baking_vote = liquidity_baking_toggle_vote};
         })
    [@profiler.record_s {verbosity = Debug} "Baking_pow mine"])
  in
  let unsigned_block_header =
    {
      Block_header.shell = shell_header;
      protocol_data = {contents; signature = Signature.zero};
    }
  in
  return {unsigned_block_header; operations; manager_operations_infos}
