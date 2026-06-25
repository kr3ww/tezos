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

(* This module manages the persistent storage for DAL (Data Availability Layer)
   slot headers and attestation tracking.

   == Storages used ==

   Storage.Dal.Slot.Headers : Raw_level -> (Header * Contract) list
     Path: /dal/level/<level>/slot_headers
     Purpose: Stores published slot headers with their publishers for each
     level. Used to verify DAL entrapment evidence and to build skip list
     cells. Kept for [(denunciation_period + 1) * blocks_per_cycle] levels, then
     pruned by [remove_old_headers].

   Storage.Dal.Slot.History : Zodal_slot_repr.History.t
     Path: /dal/slot_headers_history
     Purpose: Stores the head of the skip list tracking all slot attestation
     results. Updated at each block finalization with newly unpublished slots,
     attested slots and finalized unattested slots.

   Storage.Dal.Slot.LevelHistories : (hash * History.t) list
     Path: /dal/slot_headers_successive_histories_of_level
     Purpose: The skip list cells constructed during the current's block
     application. Used by the RPC [skip_list_cells_of_level], itself used by
     the DAL node to populate its skip-list store.

   Storage.Dal.AttestationHistory : Accountability.history
     Path: /dal/attestation_history
     Purpose: Tracks per-slot attestation progress (attested shards, attesters
     set, threshold status) for levels within the attestation window. Maps
     [published_level -> slot_index -> attestation_status]. Pruned to keep only
     levels where [published_level > current_level - attestation_lag].

   == Lifecycle ==

   At block finalization ([finalize_pending_slot_headers]):
   1. Current block's attestations are merged into [AttestationHistory]
   2. Slots crossing the attestation threshold are identified
   3. Skip list ([LevelHistory] and [History]) is updated with newly attested
      and finalized slots
   4. Old entries in [AttestationHistory] are pruned (after [attestation_lag] levels)
   5. Old [Headers] are removed (after [denunciation period + 1] cycles)
*)

let register_slot_header ctxt slot_header ~source =
  let open Result_syntax in
  let slot_fee_market = Raw_context.Dal.slot_fee_market ctxt in
  match
    Zodal_slot_repr.Slot_market.register slot_fee_market slot_header ~source
  with
  | None ->
      let length = Zodal_slot_repr.Slot_market.length slot_fee_market in
      tzfail
        (Dal_errors_repr.Dal_register_invalid_slot_header {length; slot_header})
  | Some (slot_fee_market, updated) ->
      if not updated then
        tzfail (Dal_errors_repr.Dal_publish_commitment_duplicate {slot_header})
      else return @@ Raw_context.Dal.record_slot_fee_market ctxt slot_fee_market

let find_slot_headers ctxt level = Storage.Dal.Slot.Headers.find ctxt level

let find_level_histories ctxt = Storage.Dal.Slot.LevelHistories.find ctxt

let finalize_current_slot_headers ctxt =
  Storage.Dal.Slot.Headers.add
    ctxt
    (Raw_context.current_level ctxt).level
    (Zodal_slot_repr.Slot_market.candidates
    @@ Raw_context.Dal.slot_fee_market ctxt)

let get_slot_headers_history ctxt =
  let open Lwt_result_syntax in
  let+ slots_history = Storage.Dal.Slot.History.find ctxt in
  match slots_history with
  | None -> Zodal_slot_repr.History.genesis
  | Some slots_history -> slots_history

(* TODO https://gitlab.com/tezos/tezos/-/issues/7647
   Consider if it is better to store commitments only for attestation lag
   levels, by:
   - either reducing the slashing period,
   - or adding commitments to accusations and using the skip list to check if
     the commitment was published.
*)
(* Commitments need to be stored for as long as a DAL entrapment evidence can be
   successfully emitted for a given published level. *)
let remove_old_headers ctxt ~published_level =
  let open Lwt_syntax in
  let denunciation_period =
    (Constants_repr.denunciation_period + 1)
    * (Int32.to_int @@ Constants_storage.blocks_per_cycle ctxt)
  in
  match Raw_level_repr.(sub published_level denunciation_period) with
  | None -> return ctxt
  | Some level -> Storage.Dal.Slot.Headers.remove ctxt level

(** [merge_attestation_history ~attestation_lag ~threshold_rows ~threshold_cols
    ~number_of_topics ~get_topics_map current_block_accountability
    stored_history] merges the current block's accountability data into the
    stored history.

    Data sources:
    - [current_block_accountability]: Data accumulated during THIS block only.
      For each (level, slot), contains the per-dimension sets of attesters who
      attested this block.
    - [stored_history]: Persistent data from PREVIOUS blocks. For each (level,
      slot), contains the per-dimension attester sets (and their distinct
      covered-topic counts) accumulated over the current attestation window.
    - [get_topics_map]: Lookup function returning the committee's per-delegate
      topic sets for a given committee level (used to count distinct covered
      topics). Resolved once per published level rather than once per delegate.
    - [number_of_topics]: the per-dimension threshold denominator.

    Returns [(updated_history, newly_attested_by_level)] where:
    - [updated_history] is the merged history with the newly finalized level
      dropped
    - [newly_attested_by_level] is a map from published_level to list of
      slot_indices for slots that crossed the attestation threshold during
      this merge *)
let merge_attestation_history ~attestation_lag ~threshold_rows ~threshold_cols
    ~number_of_topics ~get_topics_map current_block_accountability
    stored_history =
  let open Dal_attestations_repr.Accountability in
  (* Accumulate, for one dimension, the new attesters onto the stored dimension
     status, recomputing the number of *distinct* topics covered by the union
     (design §3: the committee assigns each topic to ~k delegates, so coverage
     is a union, not a sum). Returns [(merged_dimension_status, made_progress)]
     where [made_progress] is [true] iff there was at least one new attester. *)
  let merge_dimension ~delegate_to_topics ~current_attesters
      (stored_dimension : dimension_status) =
    let new_attesters =
      Implicit_account_repr.Set.diff
        current_attesters
        stored_dimension.attesters
    in
    if Implicit_account_repr.Set.is_empty new_attesters then
      (stored_dimension, false)
    else
      let attesters =
        Implicit_account_repr.Set.union stored_dimension.attesters new_attesters
      in
      ( {attesters; attested = covered_count ~delegate_to_topics ~attesters},
        true )
  in
  (* Merge a single slot's per-dimension attestation data from the current block
     into the stored history for that slot.

     The row and column dimensions are merged independently; a slot becomes
     [is_proto_attested] only when *both* clear their threshold (design §3). *)
  let merge_slot ~delegate_to_topics slot_index {row_attesters; col_attesters}
      (level_history, newly_attested_slots) =
    let stored_status =
      match Dal_slot_index_repr.Map.find slot_index level_history with
      | Some status -> status
      | None -> empty_status ~number_of_topics
    in
    let merged_rows, row_progress =
      merge_dimension
        ~delegate_to_topics
        ~current_attesters:row_attesters
        stored_status.rows
    in
    let merged_cols, col_progress =
      merge_dimension
        ~delegate_to_topics
        ~current_attesters:col_attesters
        stored_status.cols
    in
    if not (row_progress || col_progress) then
      (* All current attesters already attested before; nothing to add *)
      (level_history, newly_attested_slots)
    else
      let merged_status =
        mk_status
          ~threshold_rows
          ~threshold_cols
          ~number_of_topics
          ~rows:merged_rows
          ~cols:merged_cols
      in
      let level_history =
        Dal_slot_index_repr.Map.add slot_index merged_status level_history
      in
      let was_attested_before = stored_status.is_proto_attested in
      let newly_attested_slots =
        if (not was_attested_before) && merged_status.is_proto_attested then
          slot_index :: newly_attested_slots
        else newly_attested_slots
      in
      (level_history, newly_attested_slots)
  in
  (* Merge all slots for a single published level.
     - [current_slot_map]: attestation data from THIS block for this level
     - Returns updated history and newly attested slots map *)
  let merge_level published_level current_slot_map (history, newly_attested) =
    (* committee_level = published_level + attestation_lag - 1 *)
    let committee_level =
      Raw_level_repr.add published_level (attestation_lag - 1)
    in
    let delegate_to_topics =
      match get_topics_map ~committee_level with
      | None -> Implicit_account_repr.Map.empty
      | Some map -> map
    in
    let stored_level_history =
      match Raw_level_repr.Map.find published_level history with
      | Some lh -> lh
      | None -> Dal_slot_index_repr.Map.empty
    in
    let merged_level_history, level_newly_attested_slots =
      Dal_slot_index_repr.Map.fold
        (merge_slot ~delegate_to_topics)
        current_slot_map
        (stored_level_history, [])
    in
    let history =
      Raw_level_repr.Map.add published_level merged_level_history history
    in
    let newly_attested =
      if List.is_empty level_newly_attested_slots then newly_attested
      else
        Raw_level_repr.Map.add
          published_level
          level_newly_attested_slots
          newly_attested
    in
    (history, newly_attested)
  in
  (* Merge current block's accountability into stored history *)
  Raw_level_repr.Map.fold
    merge_level
    (get_shard_attestations current_block_accountability)
    (stored_history, Raw_level_repr.Map.empty)

(** [newly_attested_to_bitset ~number_of_slots ~attestation_lags ~current_level
    newly_attested_by_level] converts a map from published_level to slot_indices
    to a [Dal_attestations_repr.t] bitset. *)
let newly_attested_to_bitset ~number_of_slots ~attestation_lags ~current_level
    newly_attested_by_level =
  let number_of_lags = List.length attestation_lags in
  Raw_level_repr.Map.fold
    (fun published_level slot_indices bitset ->
      let lag = Raw_level_repr.diff current_level published_level in
      let lag_index =
        match List.find_index (Compare.Int32.equal lag) attestation_lags with
        | None ->
            (* By construction, [newly_attested_by_level] contains only valid
               level of the form [current_level + lag]), with [lag] in
               [attestation_lags]. *)
            assert false
        | Some i -> i
      in
      List.fold_left
        (fun bitset slot_index ->
          Dal_attestations_repr.Slot_availability.commit
            bitset
            ~number_of_slots
            ~number_of_lags
            ~lag_index
            slot_index)
        bitset
        slot_indices)
    newly_attested_by_level
    Dal_attestations_repr.Slot_availability.empty

let update_skip_list ctxt ~stored_history ~updated_history newly_attested
    ~current_level ~attestation_lag ~number_of_slots ~number_of_topics =
  let open Lwt_result_syntax in
  let* slots_history = get_slot_headers_history ctxt in
  (* We expect to put at most [attestation_lag * number_of_slots] cells in the
     cache. *)
  let cache =
    Zodal_slot_repr.History.History_cache.empty
      ~capacity:(Int64.of_int (attestation_lag * number_of_slots))
  in
  let find_slot ~published_level ~slot_index history =
    match Raw_level_repr.Map.find published_level history with
    | None -> None
    | Some level_map -> Dal_slot_index_repr.Map.find slot_index level_map
  in
  let finalized_level = Raw_level_repr.sub current_level attestation_lag in
  let newly_attested =
    (* Make sure there is a key in [newly_attested] for [finalized_level] *)
    match finalized_level with
    | None -> newly_attested
    | Some level -> (
        match Raw_level_repr.Map.find level newly_attested with
        | None -> Raw_level_repr.Map.add level [] newly_attested
        | Some _ -> newly_attested)
  in
  let* slots_history, cache =
    Raw_level_repr.Map.fold_es
      (fun published_level newly_attested_slot_indices (slots_history, cache) ->
        (* Get slot headers for this level *)
        let* published_slots_opt = find_slot_headers ctxt published_level in
        match published_slots_opt with
        | None ->
            (* No slots published at this level, nothing to update *)
            return (slots_history, cache)
        | Some published_slots ->
            let is_finalized_level =
              match finalized_level with
              | None -> false
              | Some level ->
                  assert (Raw_level_repr.(level <= published_level)) ;
                  Raw_level_repr.(level = published_level)
            in
            let slots =
              List.filter_map
                (fun (slot, slot_publisher) ->
                  let slot_index = slot.Zodal_slot_repr.Header.id.index in
                  let is_newly_attested =
                    List.exists
                      (fun idx -> Dal_slot_index_repr.equal idx slot_index)
                      newly_attested_slot_indices
                  in
                  (* Get/compute the new status if a cell is to be inserted, or
                     return [None] otherwise *)
                  let status_opt =
                    if is_newly_attested then
                      match
                        find_slot ~published_level ~slot_index updated_history
                      with
                      | None -> (* it was just added there... *) assert false
                      | v -> v
                    else if is_finalized_level then
                      (* We add a cell only if we didn't do it before. *)
                      match
                        find_slot ~published_level ~slot_index stored_history
                      with
                      | None ->
                          Some
                            (Dal_attestations_repr.Accountability.empty_status
                               ~number_of_topics)
                      | Some status -> (
                          if
                            status
                              .Dal_attestations_repr.Accountability
                               .is_proto_attested
                          then
                            (* It was previously attested, then it was already
                               inserted. *)
                            None
                          else
                            (* Fetch the updated status *)
                            match
                              find_slot
                                ~published_level
                                ~slot_index
                                updated_history
                            with
                            | None ->
                                (* If it was in the previous history, it should
                                   be in the current history. *)
                                assert false
                            | v -> v)
                    else None
                  in
                  match status_opt with
                  | None -> None
                  | Some status -> Some (slot, slot_publisher, Some status))
                published_slots
            in
            let actual_lag =
              Raw_level_repr.diff current_level published_level |> Int32.to_int
            in
            let*? slots_history, cache =
              Zodal_slot_repr.History.update_skip_list
                slots_history
                cache
                ~published_level
                ~number_of_slots
                ~attestation_lag:(Dynamic actual_lag)
                ~slots
                ~fill_unpublished_gaps:false
            in
            return (slots_history, cache))
      newly_attested
      (slots_history, cache)
  in
  let* published_slots_opt = find_slot_headers ctxt current_level in
  let published_headers =
    match published_slots_opt with None -> [] | Some v -> v
  in
  (* For newly published slots at [current_level], pass [status = None] so they
     are skipped. Unpublished slots at [current_level] will have cells added with
     [attestation_lag = 0], making their status immediately queryable. Published
     slots will have cells added later when their attestation status is known. *)
  let slots =
    List.map
      (fun (header, publisher) -> (header, publisher, None))
      published_headers
  in
  let*? slots_history, cache =
    Zodal_slot_repr.History.update_skip_list
      slots_history
      cache
      ~published_level:current_level
      ~number_of_slots
      ~attestation_lag:(Dynamic 0)
      ~slots
      ~fill_unpublished_gaps:true
  in
  let*! ctxt = Storage.Dal.Slot.History.add ctxt slots_history in
  let*! ctxt =
    Zodal_slot_repr.History.History_cache.(view cache |> Map.bindings)
    |> Storage.Dal.Slot.LevelHistories.add ctxt
  in
  return ctxt

let record_participation ctxt ~finalized_level ~attestation_lag updated_history
    =
  let finalized_level_map_opt =
    Raw_level_repr.Map.find finalized_level updated_history
  in
  match finalized_level_map_opt with
  | None -> return ctxt
  | Some finalized_level_map ->
      let delegate_map =
        Dal_slot_index_repr.Map.fold
          (fun _slot_index status delegate_map ->
            if not status.Dal_attestations_repr.Accountability.is_proto_attested
            then
              (* Slots that are not protocol-attested are not taken into account
                 when computing the DAL participation. *)
              delegate_map
            else
              (* First, we increase the [number_of_slots_attested_by_delegate] of all those that attested. *)
              let delegate_map =
                Implicit_account_repr.Set.fold
                  (fun attester delegate_map ->
                    Implicit_account_repr.Map.update
                      attester
                      (function
                        | None -> Some (1, 1)
                        | Some
                            ( number_of_slots_attested,
                              number_of_attestable_slots ) ->
                            Some
                              ( number_of_slots_attested + 1,
                                number_of_attestable_slots + 1 ))
                      delegate_map)
                  status.attesters
                  delegate_map
              in
              (* Second, we do not increase the participation of all those that
                 did not attest, while having assigned shards. *)
              let committee_level =
                (* same as [current_level - 1], but in this way we avoid a match *)
                Raw_level_repr.add finalized_level (attestation_lag - 1)
              in
              match
                Raw_context.Consensus.shard_count_map ctxt ~committee_level
              with
              | None ->
                  (* unreachable by construction of
                  [delegate_to_shard_count] *)
                  assert false
              | Some delegate_to_shard_count ->
                  Implicit_account_repr.Map.fold
                    (fun delegate _shard_count delegate_map ->
                      if
                        not
                        @@ Implicit_account_repr.Set.mem
                             delegate
                             status.attesters
                      then
                        Implicit_account_repr.Map.update
                          delegate
                          (function
                            | None -> Some (0, 1)
                            | Some
                                ( number_of_slots_attested,
                                  number_of_attestable_slots ) ->
                                Some
                                  ( number_of_slots_attested,
                                    number_of_attestable_slots + 1 ))
                          delegate_map
                      else delegate_map)
                    delegate_to_shard_count
                    delegate_map)
          finalized_level_map
          Implicit_account_repr.Map.empty
      in
      Implicit_account_repr.Map.fold_es
        (fun delegate
             ( number_of_slots_attested_by_delegate,
               number_of_protocol_attested_slots )
             ctxt
           ->
          Delegate_missed_attestations_storage.record_dal_participation
            ctxt
            ~delegate
            ~number_of_slots_attested_by_delegate
            ~number_of_protocol_attested_slots)
        delegate_map
        ctxt

(** Bitset-based storage utilities.

    These functions support a more compact storage format where attestations
    are represented as bitsets indexed by delegate position in the cycle's
    stake distribution. *)

(** [get_delegate_ordering ctxt ~committee_level] returns the ordered
    list of delegates for the cycle containing [committee_level].

    This ordering is derived from the stake distribution cached for that cycle
    and is used as the basis for bitset indices. The ordering is stable for
    all blocks within a cycle.

    @param committee_level The level used to determine delegate shard
           assignments, namely [published_level + attestation_lag - 1]
    @return The context and an ordered list of delegate public key hashes *)
let get_delegate_ordering ctxt ~committee_level =
  let open Lwt_result_syntax in
  (* Get the cycle for the shard assignment level *)
  let cycle_eras = Raw_context.cycle_eras ctxt in
  let cycle = Level_repr.cycle_from_raw ~cycle_eras committee_level in
  (* Load the stake distribution for that cycle *)
  let+ ctxt, distribution =
    Selected_distribution_storage.get_selected_distribution ctxt cycle
  in
  (* Extract delegate public key hashes in order *)
  let delegates = List.map fst distribution in
  (ctxt, delegates)

(** [ordered_delegates_for_levels ctxt ~committee_levels] retrieves the
    ordered delegate list for each shard assignment level in
    [committee_levels]. Returns a map from shard assignment level to the
    corresponding ordered delegate list. *)
let ordered_delegates_for_levels ctxt ~committee_levels =
  let open Lwt_result_syntax in
  List.fold_left_es
    (fun (ctxt, map) level ->
      let+ ctxt, ordered_delegates =
        get_delegate_ordering ctxt ~committee_level:level
      in
      (ctxt, Raw_level_repr.Map.add level ordered_delegates map))
    (ctxt, Raw_level_repr.Map.empty)
    committee_levels

(** [number_of_topics ctxt] is the ZODA topic-index space size
    [number_of_rows / lines_per_topic] (the per-dimension threshold denominator).
    Inlined here (rather than calling {!Dal_committee_storage}) to avoid a module
    cycle: {!Dal_committee_storage} depends on this module via
    {!Dal_committee_storage.line_assignment}. *)
let number_of_topics ctxt =
  let open Result_syntax in
  let* ctxt, cryptobox = Raw_context.Dal.make_zodal ctxt in
  let number_of_rows = Dal_zodal.number_of_rows cryptobox in
  let lines_per_topic = Constants_storage.dal_lines_per_topic ctxt in
  return (ctxt, number_of_rows / Compare.Int.max 1 lines_per_topic)

(** [delegate_to_topics_for_levels ctxt ~number_of_topics ~committee_levels]
    retrieves, for each committee level, the ZODA committee's per-delegate topic
    sets (used to count distinct covered topics in the per-dimension
    accountability). Returns a map from committee level to its
    [delegate -> topic indices] map. Computed from the pure
    {!Dal_committee_repr} core and the cycle stake distribution (again to avoid
    the {!Dal_committee_storage} cycle).

    The assignment depends only on the committee level's {e cycle} (the stake
    distribution is cycle-granular and stable across the cycle's levels), so each
    distinct cycle's per-delegate topic sets are computed once and reused for
    every committee level in that cycle. This matters on the block-finalisation
    hot path: the attestation window spans only a couple of cycles, so the
    per-delegate [topics_of_delegate] sweep ([O(number_of_topics)] hashes per
    delegate) runs a couple of times rather than once per level in the window. *)
let delegate_to_topics_for_levels ctxt ~number_of_topics ~committee_levels =
  let open Lwt_result_syntax in
  let k = Constants_storage.dal_topic_coverage ctxt in
  let topics_map_of_level ctxt level =
    let* ctxt, stake_info = Delegate_sampler.stake_info ctxt level in
    let total_stake_weight = stake_info.Raw_context.total_stake_weight in
    let topics_map =
      List.fold_left
        (fun acc {Raw_context.consensus_pk; stake_weight} ->
          let count =
            Dal_committee_repr.topics_count
              ~number_of_topics
              ~k
              ~total_stake_weight
              stake_weight
          in
          if Compare.Int.(count > 0) then
            let pkh =
              Implicit_account_repr.Forbidden.to_pkh
                consensus_pk.Raw_context.delegate
            in
            Implicit_account_repr.Map.add
              consensus_pk.Raw_context.delegate
              (Dal_committee_repr.topics_of_delegate
                 ~number_of_topics
                 ~count
                 pkh)
              acc
          else acc)
        Implicit_account_repr.Map.empty
        stake_info.Raw_context.delegates
    in
    return (ctxt, topics_map)
  in
  let* ctxt, _by_cycle, map =
    List.fold_left_es
      (fun (ctxt, by_cycle, map) committee_level ->
        let level = Level_storage.from_raw ctxt committee_level in
        let cycle = level.Level_repr.cycle in
        let* ctxt, topics_map =
          match Cycle_repr.Map.find cycle by_cycle with
          | Some topics_map -> return (ctxt, topics_map)
          | None -> topics_map_of_level ctxt level
        in
        return
          ( ctxt,
            Cycle_repr.Map.add cycle topics_map by_cycle,
            Raw_level_repr.Map.add committee_level topics_map map ))
      (ctxt, Cycle_repr.Map.empty, Raw_level_repr.Map.empty)
      committee_levels
  in
  return (ctxt, map)

(** [committee_level_of_published_levels ctxt published_levels] computes the
    committee level for each published level in [published_levels], using
    {!Dal_attestations_storage.committee_level_of} (which is protocol-change
    aware). Returns a map from published level to committee level. *)
let committee_level_of_published_levels ctxt published_levels =
  let open Lwt_result_syntax in
  List.fold_left_es
    (fun (ctxt, map) published_level ->
      let* committee_level =
        Dal_attestations_storage.committee_level_of ctxt ~published_level
      in
      return (ctxt, Raw_level_repr.Map.add published_level committee_level map))
    (ctxt, Raw_level_repr.Map.empty)
    published_levels

(** [unpack_history ctxt ~threshold ~number_of_shards stored_history]
    converts a {!Dal_attestations_repr.Accountability.packed_history} into an
    unpacked {!Dal_attestations_repr.Accountability.history} by resolving
    bitsets back into attester sets and computing attestation statuses.

    This involves:
    - computing committee levels for each published level,
    - fetching ordered delegates and shard counts for each committee level,
    - delegating to {!Dal_attestations_repr.Accountability.unpack_history}. *)
let unpack_history ctxt ~threshold_rows ~threshold_cols ~number_of_topics
    (stored_history : Dal_attestations_repr.Accountability.packed_history) :
    (Raw_context.t * Dal_attestations_repr.Accountability.history) tzresult
    Lwt.t =
  let open Lwt_result_syntax in
  let published_levels =
    Dal_attestations_repr.Accountability.levels_of_packed_history stored_history
  in
  let* ctxt, committee_level_map =
    committee_level_of_published_levels ctxt published_levels
  in
  let committee_levels =
    Raw_level_repr.Map.fold
      (fun _ level acc -> level :: acc)
      committee_level_map
      []
  in
  let* ctxt, ordered_delegates_for_level =
    ordered_delegates_for_levels ctxt ~committee_levels
  in
  let+ ctxt, delegate_to_topics =
    delegate_to_topics_for_levels ctxt ~number_of_topics ~committee_levels
  in
  let ordered_delegates_for_level ~committee_level =
    Raw_level_repr.Map.find committee_level ordered_delegates_for_level
  in
  let history =
    Dal_attestations_repr.Accountability.unpack_history
      ~delegate_to_topics
      ~ordered_delegates_for_level
      ~threshold_rows
      ~threshold_cols
      ~number_of_topics
      ~committee_level_map
      stored_history
  in
  (ctxt, history)

(** [pack_history ctxt history] converts an unpacked
    {!Dal_attestations_repr.Accountability.history} into a
    {!Dal_attestations_repr.Accountability.packed_history} by encoding each
    slot's attester set as a bitset.

    This involves:
    - computing committee levels for each published level,
    - fetching ordered delegates for each committee level,
    - delegating to {!Dal_attestations_repr.Accountability.pack_history}. *)
let pack_history ctxt history =
  let open Lwt_result_syntax in
  let published_levels =
    Raw_level_repr.Map.fold (fun level _ acc -> level :: acc) history []
  in
  let* ctxt, committee_level_map =
    committee_level_of_published_levels ctxt published_levels
  in
  let committee_levels =
    Raw_level_repr.Map.fold
      (fun _ level acc -> level :: acc)
      committee_level_map
      []
  in
  let+ ctxt, ordered_delegates_for_level =
    ordered_delegates_for_levels ctxt ~committee_levels
  in
  let ordered_delegates_for_level ~committee_level =
    Raw_level_repr.Map.find committee_level ordered_delegates_for_level
  in
  let history =
    Dal_attestations_repr.Accountability.pack_history
      ~ordered_delegates_for_level
      ~committee_level_map
      history
  in
  (ctxt, history)

(** [finalize_attestation_history ctxt] merges the current block's
    accountability with stored history, updates storage, and returns the newly
    attested slots as a bitset. *)
let finalize_attestation_history ctxt =
  let open Lwt_result_syntax in
  let {Level_repr.level = current_level; _} = Raw_context.current_level ctxt in
  let Constants_parametric_repr.{dal; _} = Raw_context.constants ctxt in
  let attestation_lag = dal.attestation_lag in
  (* Split per-dimension thresholds (ZODA, design §3). *)
  let threshold_rows = dal.attestation_threshold_rows in
  let threshold_cols = dal.attestation_threshold_cols in
  (* The threshold denominator is the topic-index space size; availability
     counts distinct covered topics (design §3, not a sum of per-delegate
     line counts). *)
  let*? ctxt, number_of_topics = number_of_topics ctxt in
  let current_block_accountability = Raw_context.Dal.get_accountability ctxt in
  let* stored_history_opt = Storage.Dal.AttestationHistory.find ctxt in
  let* ctxt, stored_history =
    match stored_history_opt with
    | None -> return (ctxt, Dal_attestations_repr.Accountability.empty_history)
    | Some stored_history ->
        unpack_history
          ctxt
          ~threshold_rows
          ~threshold_cols
          ~number_of_topics
          stored_history
  in
  (* Committee's per-delegate topic sets for every committee level touched by
     the current block or the stored history — used to count distinct covered
     topics during the merge. *)
  let committee_levels =
    let add m acc =
      Raw_level_repr.Map.fold
        (fun published_level _ acc ->
          Raw_level_repr.Map.add
            (Raw_level_repr.add published_level (attestation_lag - 1))
            ()
            acc)
        m
        acc
    in
    Raw_level_repr.Map.empty
    |> add
         (Dal_attestations_repr.Accountability.get_shard_attestations
            current_block_accountability)
    |> add stored_history
    |> fun set ->
    Raw_level_repr.Map.fold (fun level () acc -> level :: acc) set []
  in
  let* ctxt, topics_by_committee_level =
    delegate_to_topics_for_levels ctxt ~number_of_topics ~committee_levels
  in
  let get_topics_map ~committee_level =
    Raw_level_repr.Map.find committee_level topics_by_committee_level
  in
  let updated_history, newly_attested =
    merge_attestation_history
      ~attestation_lag
      ~threshold_rows
      ~threshold_cols
      ~number_of_topics
      ~get_topics_map
      current_block_accountability
      stored_history
  in
  let number_of_slots = dal.number_of_slots in
  let* ctxt =
    update_skip_list
      ctxt
      ~stored_history
      ~updated_history
      newly_attested
      ~current_level
      ~attestation_lag
      ~number_of_slots
      ~number_of_topics
  in
  let finalized_level_opt = Raw_level_repr.sub current_level attestation_lag in
  (* Record participation *)
  let* ctxt =
    match finalized_level_opt with
    | None -> return ctxt
    | Some finalized_level ->
        record_participation
          ctxt
          ~finalized_level
          ~attestation_lag
          updated_history
  in
  (* Drop finalized levels: those with [published_level
     <= current_level - attestation_lag] *)
  let pruned_history =
    match finalized_level_opt with
    | None ->
        updated_history (* [current_level < attestation_lag], keep everything *)
    | Some threshold_level ->
        Raw_level_repr.Map.filter
          (fun published_level _ ->
            Raw_level_repr.(published_level > threshold_level))
          updated_history
  in
  let* ctxt, pruned_history = pack_history ctxt pruned_history in
  let*! ctxt = Storage.Dal.AttestationHistory.add ctxt pruned_history in
  let*! ctxt =
    match Raw_level_repr.sub current_level attestation_lag with
    | Some published_level -> remove_old_headers ctxt ~published_level
    | None -> Lwt.return ctxt
  in
  let attestation_bitset =
    newly_attested_to_bitset
      ~number_of_slots
      ~attestation_lags:(List.map Int32.of_int dal.attestation_lags)
      ~current_level
      newly_attested
  in
  return (ctxt, attestation_bitset)

let finalize_pending_slot_headers ctxt = finalize_attestation_history ctxt

module Internal_for_tests = struct
  let get_delegate_ordering = get_delegate_ordering
end
