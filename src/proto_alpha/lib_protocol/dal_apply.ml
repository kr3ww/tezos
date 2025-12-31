(*****************************************************************************)
(*                                                                           *)
(* Open Source License                                                       *)
(* Copyright (c) 2022 Nomadic Labs <contact@nomadic-labs.com>                *)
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

(* Every function of this file should check the feature flag. *)

open Alpha_context
open Dal_errors

(* Use this function to select the pkh used in the DAL committee. As long as an
   epoch does not span across multiple cycles, we could use as well the pkh of
   the consensus key. *)
let pkh_of_consensus_key (consensus_key : Consensus_key.pk) =
  consensus_key.delegate

let validate_attestations ctxt level slot consensus_key attestations =
  let open Lwt_result_syntax in
  let*? () = Dal.assert_feature_enabled ctxt in
  let number_of_slots = Constants.dal_number_of_slots ctxt in
  let number_of_lags = Constants.dal_number_of_lags ctxt in
  let maximum_size =
    Dal.Attestations.expected_max_size_in_bits ~number_of_slots ~number_of_lags
  in
  let size = Dal.Attestations.occupied_size_in_bits attestations in
  let*? () =
    error_unless
      Compare.Int.(size <= maximum_size)
      (Dal_attestation_size_limit_exceeded {maximum_size; got = size})
  in
  let number_of_shards = Constants.dal_number_of_shards ctxt in
  fail_when
    Compare.Int.(Slot.to_int slot >= number_of_shards)
    (let attester = pkh_of_consensus_key consensus_key in
     Dal_data_availibility_attester_not_in_committee {attester; level; slot})

let apply_attestations ctxt ~delegate ~attested_level attestations ~tb_slot
    ~power =
  let open Result_syntax in
  let* () = Dal.assert_feature_enabled ctxt in
  let ctxt =
    Dal.only_if_incentives_enabled
      ctxt
      ~default:(fun ctxt -> ctxt)
      (fun ctxt ->
        Dal.Attestations.record_attestation ctxt ~tb_slot attestations)
  in
  let number_of_slots = Constants.dal_number_of_slots ctxt in
  let lags = Constants.dal_attestation_lags ctxt in
  return
    (Dal.Attestations.record_number_of_attested_shards
       ctxt
       ~number_of_slots
       ~lags
       ~delegate
       ~attested_level
       attestations
       power)

(* This function should fail if we don't want the operation to be
   propagated over the L1 gossip network. Because this is a manager
   operation, there are already checks to ensure the source of
   operation has enough fees. Among the various checks, there are
   checks that cannot fail unless the source of the operation is
   malicious (or if there is a bug). In that case, it is better to
   ensure fees will be taken. *)
let validate_publish_commitment ctxt _operation =
  Dal.assert_feature_enabled ctxt

let apply_publish_commitment ctxt operation ~source =
  let open Result_syntax in
  let* ctxt = Gas.consume ctxt Dal_costs.cost_Dal_publish_commitment in
  let number_of_slots = Constants.dal_number_of_slots ctxt in
  let* ctxt, cryptobox = Dal.make ctxt in
  let current_level = (Level.current ctxt).level in
  let* slot_header =
    Dal.Operations.Publish_commitment.slot_header
      ~cryptobox
      ~number_of_slots
      ~current_level
      operation
  in
  let* ctxt = Dal.Slot.register_slot_header ctxt slot_header ~source in
  return (ctxt, slot_header)

let record_participation ctxt delegate tb_slot ~dal_power slot_availability =
  let open Lwt_result_syntax in
  let*? () = Dal.assert_feature_enabled ctxt in
  Dal.only_if_incentives_enabled
    ctxt
    ~default:(fun ctxt -> return ctxt)
    (fun ctxt ->
      if Compare.Int.(dal_power = 0) then
        (* the delegate is not in the DAL committee, there is no need to update
           the participation *)
        return ctxt
      else
        let attestation_lag = Constants.dal_attestation_lag ctxt in
        let attestation_lags = Constants.dal_attestation_lags ctxt in
        let number_of_slots = Constants.dal_number_of_slots ctxt in
        let number_of_slots_attested_by_delegate =
          match
            Slot.Map.find_opt tb_slot (Dal.Attestations.attestations ctxt)
          with
          | None -> 0
          | Some delegate_attestations ->
              (* Note: there is no double-counting because [dal_attestations] are
                 different in each block. *)
              Dal.Slot_availability.(
                intersection
                  slot_availability
                  delegate_attestations
                  ~number_of_slots
                  ~attestation_lags
                |> number_of_attested_slots ~number_of_lags:attestation_lag)
        in
        let number_of_protocol_attested_slots =
          Dal.Slot_availability.number_of_attested_slots
            slot_availability
            ~number_of_lags:attestation_lag
        in
        (* TODO-DL: [number_of_protocol_attested_slots] may include slots at
           levels which are MAYBE not attestable by the delegate because he's not
           in the committee?? *)
        Delegate.record_dal_participation
          ctxt
          ~delegate
          ~number_of_slots_attested_by_delegate
          ~number_of_protocol_attested_slots)

(* Build a map from delegate to dal_power from a slot map *)
let build_delegate_dal_power_map slot_map =
  Slot.Map.fold
    (fun _slot (power : Consensus_key.power) acc ->
      Signature.Public_key_hash.Map.add
        power.consensus_key.delegate
        power.dal_power
        acc)
    slot_map
    Signature.Public_key_hash.Map.empty

(* Compute dal_power for all delegates at a given attested_level.
   dal_power = number of consensus slots < number_of_shards assigned to delegate.
   This replicates the logic from Baking.attesting_rights_by_first_slot. *)
let compute_dal_power_for_level ctxt ~attested_level =
  let open Lwt_result_syntax in
  let number_of_shards = Constants.dal_number_of_shards ctxt in
  let consensus_committee_size = Constants.consensus_committee_size ctxt in
  let*? slots = Slot.Range.create ~min:0 ~count:consensus_committee_size in
  (* Iterate through all slots and count slots < number_of_shards per delegate *)
  Slot.Range.fold_es
    (fun (ctxt, acc) slot ->
      let*? round = Round.of_slot slot in
      let* ctxt, _, consensus_pk =
        Stake_distribution.baking_rights_owner ctxt attested_level ~round
      in
      let delegate = consensus_pk.delegate in
      let in_dal_committee =
        if Compare.Int.(Slot.to_int slot < number_of_shards) then 1 else 0
      in
      let acc =
        Signature.Public_key_hash.Map.update
          delegate
          (function
            | None -> Some in_dal_committee
            | Some count -> Some (count + in_dal_committee))
          acc
      in
      return (ctxt, acc))
    (ctxt, Signature.Public_key_hash.Map.empty)
    slots

let finalisation ctxt =
  let open Lwt_result_syntax in
  Dal.only_if_feature_enabled
    ctxt
    ~default:(fun ctxt -> return (ctxt, Dal.Slot_availability.empty))
    (fun ctxt ->
      let*! ctxt = Dal.Slot.finalize_current_slot_headers ctxt in
      (* The fact that slots confirmation is done at finalization is very
         important for the assumptions made by the Dal refutation game. In fact:
         - {!Dal.Slot.finalize_current_slot_headers} updates the Dal skip list
         at block finalization, by inserting newly confirmed slots;
         - {!Sc_rollup.Game.initial}, called when applying a manager operation
         that starts a refutation game, makes a snapshot of the Dal skip list
         to use it as a reference if the refutation proof involves a Dal input.

         If confirmed Dal slots are inserted into the skip list during operations
         application, adapting how refutation games are made might be needed
         to e.g.,
         - use the same snapshotted skip list as a reference by L1 and rollup-node;
         - disallow proofs involving pages of slots that have been confirmed at the
           level where the game started.
      *)
      let number_of_slots = Constants.dal_number_of_slots ctxt in
      let current_level = (Level.current ctxt).level in
      let current_shard_assignment_level =
        match Raw_level.pred current_level with
        | None -> assert false (* Unreachable: we're past level 0 *)
        | Some prev -> prev
      in
      (* Build a map from delegate to dal_power for the current level
         (from the consensus attestations map which is already available). *)
      let current_level_dal_power =
        match Consensus.allowed_attestations ctxt with
        | None -> Signature.Public_key_hash.Map.empty
        | Some slot_map -> build_delegate_dal_power_map slot_map
      in
      (* For multi-lag scenarios, we may need to look up dal_power for
         shard assignment levels other than current_shard_assignment_level.
         We precompute dal_power for all levels that might be needed.

         For a slot published at level L, the shard_assignment_level is
         L + attestation_lag - 1. With multiple lags, we need to cover
         all possible shard assignment levels. *)
      let attestation_lag = Constants.dal_attestation_lag ctxt in
      let attestation_lags = Constants.dal_attestation_lags ctxt in
      (* Compute all unique shard assignment levels we might need *)
      let shard_assignment_levels =
        List.filter_map
          (fun lag ->
            (* published_level = current_level - lag *)
            match Raw_level.sub current_level lag with
            | None -> None
            | Some published_level ->
                (* shard_assignment_level = published_level + attestation_lag - 1 *)
                Some (Raw_level.add published_level (attestation_lag - 1)))
          attestation_lags
        |> List.sort_uniq Raw_level.compare
        (* Remove current_shard_assignment_level since we already have it *)
        |> List.filter (fun lvl ->
               not (Raw_level.equal lvl current_shard_assignment_level))
      in
      (* Precompute dal_power maps for all other shard assignment levels *)
      let* ctxt, other_levels_dal_power =
        List.fold_left_es
          (fun (ctxt, acc) shard_assignment_level ->
            (* attested_level = shard_assignment_level + 1 *)
            let attested_level =
              Level.from_raw ctxt (Raw_level.succ shard_assignment_level)
            in
            let* ctxt, dal_power_map =
              compute_dal_power_for_level ctxt ~attested_level
            in
            return
              (ctxt, Raw_level.Map.add shard_assignment_level dal_power_map acc))
          (ctxt, Raw_level.Map.empty)
          shard_assignment_levels
      in
      (* Build the lookup function for attester shard counts (dal_power) *)
      let get_attester_shards ~shard_assignment_level delegate =
        let dal_power_map =
          if Raw_level.(shard_assignment_level = current_shard_assignment_level)
          then current_level_dal_power
          else
            match
              Raw_level.Map.find shard_assignment_level other_levels_dal_power
            with
            | Some map -> map
            | None ->
                (* This should not happen if we precomputed correctly *)
                Signature.Public_key_hash.Map.empty
        in
        match Signature.Public_key_hash.Map.find delegate dal_power_map with
        | Some dal_power -> dal_power
        | None ->
            (* Delegate not in the map means they have 0 dal_power for this level *)
            0
      in
      let+ ctxt, slot_availability =
        Dal.Slot.finalize_pending_slot_headers
          ctxt
          ~number_of_slots
          ~get_attester_shards
      in
      (ctxt, slot_availability))
