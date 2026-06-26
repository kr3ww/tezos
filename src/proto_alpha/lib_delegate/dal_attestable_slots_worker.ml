(*****************************************************************************)
(*                                                                           *)
(* SPDX-License-Identifier: MIT                                              *)
(* Copyright (c) 2025 Trilitech <contact@trili.tech>                         *)
(*                                                                           *)
(*****************************************************************************)

open Baking_state_types

(* ZODA (HLP step 10, Track C): the attestable-slots stream comes from the ZODA
   DAL node, whose [Attestable_event] reports a per-dimension {row; col} verdict
   (and uses [No_assignment] / [published_level] / [no_assignment_committee_levels]
   where the KZG node used [No_shards_assigned] / [slot_level] / shards). *)
open Tezos_zodal_node_services

module Profiler =
  (val Profiler.wrap Baking_profiler.dal_attestable_slots_worker_profiler)

module Events = struct
  include Internal_event.Simple

  let section = [Protocol.name; "baker"; "dal_attestable_slots_worker"]

  let consumed_backfill_stream =
    declare_1
      ~section
      ~name:"consumed_backfill_stream"
      ~level:Info
      ~msg:"Consumed backfill stream for {delegate_id}"
      ("delegate_id", Delegate_id.encoding)

  let monitor_attestable_slots_failed =
    declare_2
      ~section
      ~name:"monitor_attestable_slots_failed"
      ~level:Error
      ~msg:
        "Unable to subscribe to monitor attestable slots stream for {delegate} \
         -- {trace}"
      ("delegate", Delegate_id.encoding)
      ~pp2:Error_monad.pp_print_trace
      ("trace", Error_monad.trace_encoding)

  let stream_ended =
    declare_1
      ~section
      ~name:"dal_stream_ended"
      ~level:Notice
      ~msg:"DAL monitor stream ended for {delegate_id}"
      ("delegate_id", Delegate_id.encoding)

  let consume_streams_ended =
    declare_1
      ~section
      ~name:"consume_streams_ended"
      ~level:Error
      ~msg:"consume_streams ended with error {stacktrace}"
      ("stacktrace", Data_encoding.string)

  let dal_worker_started =
    declare_2
      ~section
      ~name:"dal_worker_started"
      ~level:Info
      ~msg:
        "DAL worker started for automaton {automaton_name} with DAL endpoint \
         {dal_endpoint}"
      ("automaton_name", Data_encoding.string)
      ("dal_endpoint", Data_encoding.string)

  (* Debug observability for the attestable-slots stream (mirrors what the
     [dal_slots_worker] profiler records, but as Internal_events so it is visible
     with [TEZOS_LOG] without activating the profiler). *)

  let dal_stream_attestable_slot_received =
    declare_5
      ~section
      ~name:"dal_stream_attestable_slot_received"
      ~level:Debug
      ~msg:
        "DAL stream: attestable_slot received for {delegate_id} at \
         published_level {published_level}, slot_index {slot_index} \
         (row={row}, col={col})"
      ("delegate_id", Delegate_id.encoding)
      ("published_level", Data_encoding.int32)
      ("slot_index", Data_encoding.int31)
      ("row", Data_encoding.bool)
      ("col", Data_encoding.bool)

  let dal_stream_no_assignment_received =
    declare_2
      ~section
      ~name:"dal_stream_no_assignment_received"
      ~level:Debug
      ~msg:
        "DAL stream: no_assignment received for {delegate_id} at \
         committee_level {committee_level}"
      ("delegate_id", Delegate_id.encoding)
      ("committee_level", Data_encoding.int32)

  let dal_stream_trap_received =
    declare_3
      ~section
      ~name:"dal_stream_trap_received"
      ~level:Debug
      ~msg:
        "DAL stream: slot_has_trap received for {delegate_id} at \
         published_level {published_level}, slot_index {slot_index}"
      ("delegate_id", Delegate_id.encoding)
      ("published_level", Data_encoding.int32)
      ("slot_index", Data_encoding.int31)

  let dal_stream_backfill_received =
    declare_4
      ~section
      ~name:"dal_stream_backfill_received"
      ~level:Debug
      ~msg:
        "DAL stream: backfill received for {delegate_id} ({attestable_slots} \
         attestable slots, {trap_slots} traps, {no_assignment_levels} \
         no-assignment levels)"
      ("delegate_id", Delegate_id.encoding)
      ("attestable_slots", Data_encoding.int31)
      ("trap_slots", Data_encoding.int31)
      ("no_assignment_levels", Data_encoding.int31)

  let dal_attestable_slots_lookup =
    declare_3
      ~section
      ~name:"dal_attestable_slots_lookup"
      ~level:Debug
      ~msg:
        "DAL cache lookup for {delegate_id} at published_level \
         {published_level}: {result}"
      ("delegate_id", Delegate_id.encoding)
      ("published_level", Data_encoding.int32)
      ("result", Data_encoding.string)
end

module DelegateSet = Set.Make (Delegate_id)

(** A handle to a single delegate’s DAL monitoring subscription. *)
type stream_handle = {
  stream : Types.Attestable_event.t Lwt_stream.t;
  stopper : Tezos_rpc.Context.stopper;
}

(* The node's per-dimension verdict for one slot (design §3): [Attestable
   {row; col}] says whether the node can vouch for the row and/or the column
   dimension. [Trap] (step 11) and [Unknown] (no verdict yet) are dimension-less. *)
type slot_attestation_status =
  | Attestable of Types.Attestable_event.dimension_attestation
  | Trap
  | Unknown

type slots_by_delegate = slot_attestation_status array Delegate_id.Table.t

module Level_map =
  Aches.Vache.Map (Aches.Vache.FIFO_Precise) (Aches.Vache.Strong)
    (struct
      include Int32

      let hash = Hashtbl.hash
    end)

(** Set of levels for committee tracking. *)
module LevelSet = Set.Make (Int32)

type t = {
  automaton_name : string;
  attestation_lag : int;
  attestation_lags : int list;
  number_of_slots : int;
  streams : stream_handle Delegate_id.Table.t;
      (** Active per-delegate subscriptions. *)
  slots_cache : slots_by_delegate Level_map.t;
      (** Bounded FIFO cache of attestable slots, keyed by published levels.
          Attestable slots are represented by a list of booleans, with
          slots_cache[published_level][delegate][slot_index] = whether slot at
          [slot_index] is attestable by [delegate] for [published_level]. *)
  committee_cache : LevelSet.t Delegate_id.Table.t;
      (** Cache of committee_level where delegates are NOT in the committee. *)
  subscriptions_lock : Lwt_mutex.t;  (** Lock for streams subscriptions. *)
}

let create_delegate_table () = Delegate_id.Table.create 10

(** [get_or_create_bit_array state ~published_level ~delegate_id] returns
    the bitset for the given [~delegate_id] at the given [~published_level],
    creating empty entries (all false) if needed. *)
let get_or_create_bit_array state ~published_level ~delegate_id =
  let slots_by_delegate =
    match Level_map.find_opt state.slots_cache published_level with
    | Some slots_by_delegate -> slots_by_delegate
    | None ->
        let slots_by_delegate = create_delegate_table () in
        Level_map.replace state.slots_cache published_level slots_by_delegate ;
        slots_by_delegate
  in
  match Delegate_id.Table.find_opt slots_by_delegate delegate_id with
  | Some slots_array -> slots_array
  | None ->
      let slots_array = Array.make state.number_of_slots Unknown in
      Delegate_id.Table.replace slots_by_delegate delegate_id slots_array ;
      slots_array

(** [update_slots_cache state ~delegate_id ~slot_id ~status] records [~status]
    for [~slot_id] in the cache, keyed by the slot's [published_level] and
    [~delegate_id]. *)
let update_slots_cache state ~delegate_id ~slot_id ~status =
  let Types.{published_level; slot_index} = slot_id in
  let bitset = get_or_create_bit_array state ~published_level ~delegate_id in
  bitset.(slot_index) <- status

(** [update_committee_cache state ~delegate_id ~committee_level] records that
    the [~delegate_id] is NOT in the committee at the given [~committee_level]. *)
let update_committee_cache state ~delegate_id ~committee_level =
  let level_set =
    match Delegate_id.Table.find_opt state.committee_cache delegate_id with
    | Some set -> set
    | None -> LevelSet.empty
  in
  let level_set = LevelSet.add committee_level level_set in
  Delegate_id.Table.replace state.committee_cache delegate_id level_set

(** [update_cache_backfill_payload state ~delegate_id ~backfill_payload]
    merges a DAL [Backfill] event for [~delegate_id] into the in-memory cache. *)
let update_cache_backfill_payload state ~delegate_id ~backfill_payload =
  let module E = Types.Attestable_event in
  let E.{attestable_slots; trap_slot_ids; no_assignment_committee_levels} =
    backfill_payload
  in
  (* The backfill carries the per-dimension verdict for each replayed slot, just
     like a live [Attestable_slot]; we record it as-is so a slot the node can only
     vouch for in one dimension is never promoted to both. *)
  List.iter
    (fun (slot_id, dimensions) ->
      (update_slots_cache
         state
         ~delegate_id
         ~slot_id
         ~status:(Attestable dimensions)
       [@profiler.record_f {verbosity = Debug} "update_slots_cache"]))
    attestable_slots ;
  List.iter
    (fun slot_id ->
      (update_slots_cache
         state
         ~delegate_id
         ~slot_id
         ~status:Trap
       [@profiler.record_f {verbosity = Debug} "update_slots_cache"]))
    trap_slot_ids ;
  List.iter
    (fun committee_level ->
      update_committee_cache state ~delegate_id ~committee_level)
    no_assignment_committee_levels

(** [consume_stream state stream_handler ~delegate_id] consumes [~delegate_id]'s stream
    continuously, updating the [state] cache accordingly. *)
let rec consume_stream state stream_handle ~delegate_id =
  let open Lwt_syntax in
  let module E = Types.Attestable_event in
  let* attestable_event_opt = Lwt_stream.get stream_handle.stream in
  match attestable_event_opt with
  | None ->
      (* Stream gets closed, as we deliberately drop the subscription here; the consumer
         will detect (e.g. via [update_streams_subscriptions]) the missing entry and
         re-subscribe with backfill on the next level. *)
      let* () = Events.(emit stream_ended delegate_id) in
      Lwt_mutex.with_lock state.subscriptions_lock @@ fun () ->
      Delegate_id.Table.remove state.streams delegate_id ;
      return_unit
  | Some (E.Attestable_slot {slot_id; dimensions}) ->
      update_slots_cache
        state
        ~delegate_id
        ~slot_id
        ~status:(Attestable dimensions)
      [@profiler.aggregate_f {verbosity = Debug} "update_slots_cache"] ;
      let Types.{published_level; slot_index} = slot_id in
      let E.{row; col} = dimensions in
      let* () =
        Events.(
          emit
            dal_stream_attestable_slot_received
            (delegate_id, published_level, slot_index, row, col))
      in
      consume_stream state ~delegate_id stream_handle
  | Some (No_assignment {committee_level}) ->
      update_committee_cache state ~delegate_id ~committee_level ;
      let* () =
        Events.(
          emit dal_stream_no_assignment_received (delegate_id, committee_level))
      in
      consume_stream state ~delegate_id stream_handle
  | Some (Slot_has_trap {slot_id}) ->
      update_slots_cache state ~delegate_id ~slot_id ~status:Trap ;
      let Types.{published_level; slot_index} = slot_id in
      let* () =
        Events.(
          emit
            dal_stream_trap_received
            (delegate_id, published_level, slot_index))
      in
      consume_stream state ~delegate_id stream_handle
  | Some (Backfill {backfill_payload}) ->
      (* The ZODA node does not (yet) prepend a [Backfill] to a fresh
         subscription — it streams live [Attestable_slot] events — so, unlike the
         KZG worker, we handle a [Backfill] wherever it appears rather than
         requiring it first. *)
      update_cache_backfill_payload state ~delegate_id ~backfill_payload ;
      let E.{attestable_slots; trap_slot_ids; no_assignment_committee_levels} =
        backfill_payload
      in
      let* () =
        Events.(
          emit
            dal_stream_backfill_received
            ( delegate_id,
              List.length attestable_slots,
              List.length trap_slot_ids,
              List.length no_assignment_committee_levels ))
      in
      let* () = Events.(emit consumed_backfill_stream delegate_id) in
      consume_stream state ~delegate_id stream_handle

(** [subscribe_to_new_streams state dal_node_rpc_ctxt ~delegate_ids_to_add]
    opens new monitoring DAL streams for each entry in [~delegate_ids_to_add],
    and starts consuming from them, to populate the internal [state] cache. *)
let subscribe_to_new_streams state dal_node_rpc_ctxt ~delegate_ids_to_add =
  let open Lwt_syntax in
  let* new_streams =
    List.filter_map_p
      (fun delegate_id ->
        let* res =
          (Node_rpc.monitor_attestable_slots
             dal_node_rpc_ctxt
             ~delegate_id
           [@profiler.record_s
             {verbosity = Info}
               (Format.asprintf
                  "monitor_attestable_slots : %a"
                  Delegate_id.pp
                  delegate_id)])
        in
        match res with
        | Ok (stream, stopper) -> return_some (delegate_id, {stream; stopper})
        | Error trace ->
            let* () =
              Events.(emit monitor_attestable_slots_failed (delegate_id, trace))
            in
            return_none)
      delegate_ids_to_add
  in
  let* () =
    Lwt_mutex.with_lock state.subscriptions_lock @@ fun () ->
    List.iter
      (fun (delegate_id, stream_handle) ->
        Delegate_id.Table.replace state.streams delegate_id stream_handle)
      new_streams ;
    return_unit
  in
  List.iter
    (fun (delegate_id, stream_handle) ->
      Lwt.dont_wait
        (fun () -> consume_stream state ~delegate_id stream_handle)
        (fun exn ->
          Events.(
            emit__dont_wait__use_with_care
              consume_streams_ended
              (Printexc.to_string exn))))
    new_streams ;
  return_unit

let update_streams_subscriptions state dal_node_rpc_ctxt ~delegate_ids =
  let open Lwt_syntax in
  let* delegate_ids_to_add =
    Lwt_mutex.with_lock state.subscriptions_lock @@ fun () ->
    let new_delegate_ids = DelegateSet.of_list delegate_ids in
    let current_delegate_ids =
      DelegateSet.of_seq @@ Delegate_id.Table.to_seq_keys state.streams
    in
    return
    @@ DelegateSet.(elements (diff new_delegate_ids current_delegate_ids))
  in
  subscribe_to_new_streams state dal_node_rpc_ctxt ~delegate_ids_to_add

let get_dal_attestable_slots state ~delegate_id ~published_level =
  let open Lwt_syntax in
  () [@profiler.stop] ;
  ()
  [@profiler.record
    {verbosity = Notice}
      (Format.sprintf "published_level : %ld" published_level)] ;
  match Level_map.find_opt state.slots_cache published_level with
  | None ->
      let* () =
        Events.(
          emit
            dal_attestable_slots_lookup
            ( delegate_id,
              published_level,
              "miss: no cache entry for this published_level" ))
      in
      return_none
  | Some slots_by_delegate -> (
      match Delegate_id.Table.find_opt slots_by_delegate delegate_id with
      | None ->
          let* () =
            Events.(
              emit
                dal_attestable_slots_lookup
                ( delegate_id,
                  published_level,
                  "miss: published_level present but no entry for this delegate"
                ))
          in
          return_none
      | Some slots ->
          let attestable_count =
            Array.fold_left
              (fun acc s -> match s with Attestable _ -> acc + 1 | _ -> acc)
              0
              slots
          in
          let* () =
            Events.(
              emit
                dal_attestable_slots_lookup
                ( delegate_id,
                  published_level,
                  Format.asprintf
                    "hit: %d attestable of %d slots"
                    attestable_count
                    (Array.length slots) ))
          in
          return_some @@ Array.to_list slots)

let is_not_in_committee state ~delegate_id ~committee_level =
  match Delegate_id.Table.find_opt state.committee_cache delegate_id with
  | None -> false
  | Some level_set -> LevelSet.mem committee_level level_set

let create ~automaton_name ~attestation_lag ~attestation_lags ~number_of_slots =
  {
    automaton_name;
    attestation_lag;
    attestation_lags;
    number_of_slots;
    streams = create_delegate_table ();
    slots_cache =
      (* a [2 * lag] size should be enough; we use more for safety *)
      Level_map.create (3 * attestation_lag);
    committee_cache = create_delegate_table ();
    subscriptions_lock = Lwt_mutex.create ();
  }

let shutdown_worker state =
  let open Lwt_syntax in
  let* stoppers =
    let stoppers =
      Delegate_id.Table.to_seq state.streams
      |> Seq.map (fun (_delegate_id, {stopper; _}) -> stopper)
      |> List.of_seq
    in
    Delegate_id.Table.clear state.streams ;
    Level_map.clear state.slots_cache ;
    Delegate_id.Table.clear state.committee_cache ;
    return stoppers
  in
  List.iter (fun stopper -> stopper ()) stoppers ;
  return_unit

let get_automaton_name state = state.automaton_name

let emit_dal_worker_started automaton_name dal_endpoint =
  Events.(emit dal_worker_started (automaton_name, dal_endpoint))

module Internal_for_tests = struct
  let update_cache_backfill_payload = update_cache_backfill_payload
end
