(*****************************************************************************)
(*                                                                           *)
(* SPDX-License-Identifier: MIT                                              *)
(* Copyright (c) 2025 Trilitech <contact@trili.tech>                         *)
(*                                                                           *)
(*****************************************************************************)

open Baking_state_types
open Tezos_dal_node_services

module Events = struct
  include Internal_event.Simple

  let section = [Protocol.name; "baker"; "attestable_slots_worker"]

  let consumed_backfill_stream =
    declare_1
      ~section
      ~name:"consumed_backfill_stream"
      ~level:Info
      ~msg:"Consumed backfill stream for {delegate_id}"
      ("delegate_id", Delegate_id.encoding)

  let no_attestable_slot_at_level =
    declare_1
      ~section
      ~name:"no_attestable_slot_at_level"
      ~level:Warning
      ~msg:
        "No attestable slots found for attestation level {attestation_level} \
         in cache"
      ("attestation_level", Data_encoding.int32)

  let no_attestable_slot_at_level_for_delegate =
    declare_2
      ~section
      ~name:"no_attestable_slot_at_level_for_delegate"
      ~level:Warning
      ~msg:
        "No attestable slots found for level {attestation_level} and \
         {delegate_id}"
      ("attestation_level", Data_encoding.int32)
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
end

type dal_attestable_slots = (Delegate_id.t * Types.attestable_slots) list

module DelegateSet = Set.Make (Delegate_id)

(** A handle to a single delegate’s DAL monitoring subscription. *)
type stream_handle = {
  stream : Types.Attestable_event.t Lwt_stream.t;
  stopper : Tezos_rpc.Context.stopper;
}

type slots_by_delegate = Types.attestable_slots Delegate_id.Table.t

type t = {
  lock : Lwt_mutex.t;  (** Global mutex protecting [streams] and [cache]. *)
  attestation_lag : int;
  number_of_slots : int;
  streams : stream_handle Delegate_id.Table.t;
      (** Active per-delegate subscriptions. *)
  cache : (int32, slots_by_delegate) Stdlib.Hashtbl.t;
      (** Cache of attestable slots, keyed by attested levels. *)
}

(** [monitor_attestable_slots dal_node_rpc_ctxt ~delegate_id] opens a streamed RPC
    to the DAL node for the given [~delegate_id]. Each item emitted on the stream contains
    DAL attestable information for this delegate. *)
let monitor_attestable_slots (dal_node_rpc_ctxt : Tezos_rpc.Context.generic)
    ~delegate_id =
  let open Lwt_syntax in
  let pkh = Delegate_id.to_pkh delegate_id in
  let* result =
    Tezos_rpc.Context.make_streamed_call
      Services.monitor_attestable_slots
      dal_node_rpc_ctxt
      ((), Tezos_crypto.Signature.Of_V2.public_key_hash pkh)
      ()
      ()
  in
  match result with
  | Ok result -> return_ok result
  | Error trace ->
      let* () =
        Events.(emit monitor_attestable_slots_failed (delegate_id, trace))
      in
      Lwt.return_error trace

let get_slots_by_delegate state ~attestation_level =
  match Stdlib.Hashtbl.find_opt state.cache attestation_level with
  | Some slots_by_delegate -> slots_by_delegate
  | None ->
      let slots_by_delegate = Delegate_id.Table.create 10 in
      Stdlib.Hashtbl.add state.cache attestation_level slots_by_delegate ;
      slots_by_delegate

(** [update_cache_with_attestable_slot ~delegate_id ~slot_id] adds [~slot_id] into the cache,
    using the keys [attestation_level] = [slot_level] + [attestation_lag] - 1 and [~delegate_id].
    The function must be called under a lock, to avoid race conditions. *)
let update_cache_with_attestable_slot state ~delegate_id ~slot_id =
  let Types.Slot_id.{slot_level; slot_index} = slot_id in
  let attestation_level =
    Int32.(pred @@ add slot_level (of_int state.attestation_lag))
  in
  let slots_by_delegate = get_slots_by_delegate state ~attestation_level in
  let attestable_slots =
    match Delegate_id.Table.find_opt slots_by_delegate delegate_id with
    | Some (Types.Attestable_slots {slots; published_level}) ->
        let slots_array = Array.of_list slots in
        slots_array.(slot_id.slot_index) <- true ;
        let slots = Array.to_list slots_array in
        Types.Attestable_slots {slots; published_level}
    | Some Not_in_committee ->
        (* We should never reach this point, as the delegate should not have any attestable slot,
           as they are not in the committee. *)
        Types.Not_in_committee
    | None ->
        let slots = Array.make state.number_of_slots false in
        slots.(slot_index) <- true ;
        Types.Attestable_slots
          {slots = Array.to_list slots; published_level = slot_level}
  in
  Delegate_id.Table.replace slots_by_delegate delegate_id attestable_slots

(** [update_cache_no_shards_assigned state ~delegate_id ~attestation_level] adds a
    [Not_in_committee] element into the cache, using [~delegate_id] and
    [~attestation_level] as keys.  The function must be called under a lock, to avoid race
    conditions. *)
let update_cache_no_shards_assigned state ~delegate_id ~attestation_level =
  let slots_by_delegate = get_slots_by_delegate state ~attestation_level in
  Delegate_id.Table.replace slots_by_delegate delegate_id Types.Not_in_committee

(** [consume_stream state ~delegate_id stream_handler] consumes
    [~delegate_id]'s stream forever, updating the cache accordingly . *)
let rec consume_stream state ~delegate_id stream_handle =
  let open Lwt_syntax in
  let module E = Types.Attestable_event in
  let* attestable_event_opt = Lwt_stream.get stream_handle.stream in
  match attestable_event_opt with
  | None ->
      Lwt_mutex.with_lock state.lock @@ fun () ->
      let* () = Events.(emit stream_ended delegate_id) in
      Delegate_id.Table.remove state.streams delegate_id ;
      return_unit
  | Some (E.Attestable_slot {slot_id}) ->
      let* () =
        Lwt_mutex.with_lock state.lock @@ fun () ->
        update_cache_with_attestable_slot state ~delegate_id ~slot_id ;
        return_unit
      in
      consume_stream state ~delegate_id stream_handle
  | Some (No_shards_assigned {attestation_level}) ->
      let* () =
        Lwt_mutex.with_lock state.lock @@ fun () ->
        update_cache_no_shards_assigned state ~delegate_id ~attestation_level ;
        return_unit
      in
      consume_stream state ~delegate_id stream_handle
  | Some (Slot_has_trap _slot_id) ->
      (* In case of a trap, we do not need to update the cache with any information. *)
      consume_stream state ~delegate_id stream_handle
  | Some (Backfill _backfill_payload) ->
      (* This case should never be reachable, since we only backfill once, in a synchronous call. *)
      Lwt.fail_with
        "Backfill should never be done in consume_streams, as that is an \
         asynchronous function."

let update_cache_backfill_payload state ~delegate_id ~backfill_payload =
  let module E = Types.Attestable_event in
  let E.{slot_ids; no_shards_attestation_levels} = backfill_payload in
  Lwt_mutex.with_lock state.lock @@ fun () ->
  List.iter
    (fun slot_id ->
      update_cache_with_attestable_slot state ~delegate_id ~slot_id)
    slot_ids ;
  List.iter
    (fun attestation_level ->
      update_cache_no_shards_assigned state ~delegate_id ~attestation_level)
    no_shards_attestation_levels ;
  Lwt.return_unit

(** [consume_backfill_stream state ~delegate_id stream_handle] consumes the initial [Backfill]
    event from a freshly opened DAL monitoring stream. This function is meant to be called
    immediatelly after subscribing to the DAL node stream for a [~delegate_id] and before
    spawning the asynchronous consumer that handles live events. *)
let consume_backfill_stream state ~delegate_id stream_handle =
  let open Lwt_syntax in
  let module E = Types.Attestable_event in
  let* attestable_event_opt = Lwt_stream.get stream_handle.stream in
  match attestable_event_opt with
  | Some (E.Backfill {backfill_payload}) ->
      let* () =
        update_cache_backfill_payload state ~delegate_id ~backfill_payload
      in
      let* () = Events.(emit consumed_backfill_stream delegate_id) in
      return_unit
  | None ->
      Lwt_mutex.with_lock state.lock @@ fun () ->
      let* () = Events.(emit stream_ended delegate_id) in
      Delegate_id.Table.remove state.streams delegate_id ;
      return_unit
  | _ ->
      Lwt.fail_with
        "The stream must always start properly with a Backfill event."

let subscribe_to_new_streams state dal_node_rpc_ctxt ~delegate_ids_to_add =
  let open Lwt_syntax in
  let* new_streams =
    List.fold_left_s
      (fun acc delegate_id ->
        let* res = monitor_attestable_slots dal_node_rpc_ctxt ~delegate_id in
        match res with
        | Ok (stream, stopper) ->
            return ((delegate_id, {stream; stopper}) :: acc)
        | Error _trace -> return acc)
      []
      delegate_ids_to_add
  in
  let* () =
    Lwt_mutex.with_lock state.lock @@ fun () ->
    List.iter
      (fun (delegate_id, stream_handle) ->
        Delegate_id.Table.add state.streams delegate_id stream_handle)
      new_streams ;
    return_unit
  in
  let* () =
    List.iter_p
      (fun (delegate_id, stream_handle) ->
        consume_backfill_stream state ~delegate_id stream_handle)
      new_streams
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

(** [update_streams_subscriptions state dal_node_rpc_ctxt delegate_ids] reconciles
    the active set of streams using [delegate_ids] by computing the list of streams
    to subscribe to. *)
let update_streams_subscriptions state dal_node_rpc_ctxt delegate_ids =
  let open Lwt_syntax in
  let* delegate_ids_to_add =
    Lwt_mutex.with_lock state.lock @@ fun () ->
    let new_delegate_ids = DelegateSet.of_list delegate_ids in
    let current_delegate_ids =
      DelegateSet.of_seq @@ Delegate_id.Table.to_seq_keys state.streams
    in
    return DelegateSet.(elements (diff new_delegate_ids current_delegate_ids))
  in
  subscribe_to_new_streams state dal_node_rpc_ctxt ~delegate_ids_to_add

(** [prune_cache_before state ~prune_level] prunes all cache entries before
    [~prune_level]. This is called by the public getter once per level, keeping memory
    bounded without background maintenance. *)
let prune_cache_before state ~prune_level =
  Lwt_mutex.with_lock state.lock @@ fun () ->
  Stdlib.Hashtbl.filter_map_inplace
    (fun attestation_level slots_by_delegate ->
      if Int32.compare attestation_level prune_level < 0 then None
      else Some slots_by_delegate)
    state.cache ;
  Lwt.return_unit

(* PRINTING *)

(* Pretty-printers for debugging the DAL attestable-slots cache *)

let dump_cache (state : t) =
  let string_of_delegate (d : Delegate_id.t) =
    Signature.Public_key_hash.to_b58check (Delegate_id.to_pkh d)
  in
  let string_of_slots (slots : bool list) =
    let len = List.length slots in
    let b = Bytes.create len in
    let rec fill i = function
      | [] -> ()
      | true :: tl ->
          Bytes.set b i '1' ;
          fill (i + 1) tl
      | false :: tl ->
          Bytes.set b i '0' ;
          fill (i + 1) tl
    in
    fill 0 slots ;
    Bytes.unsafe_to_string b
  in
  Stdlib.Hashtbl.iter
    (fun attested_level (by_delegate : slots_by_delegate) ->
      Format.eprintf "attestation_level=%ld\n%!" attested_level ;
      Delegate_id.Table.iter
        (fun del v ->
          match v with
          | Types.Not_in_committee ->
              Format.eprintf
                "  %s: Not_in_committee\n%!"
                (string_of_delegate del)
          | Types.Attestable_slots {slots; published_level} ->
              Format.eprintf
                "  %s: published=%ld slots=%s\n%!"
                (string_of_delegate del)
                published_level
                (string_of_slots slots))
        by_delegate)
    state.cache

(* END PRINTING *)

let get_dal_attestable_slots state _dal_node_rpc_ctxt ~attestation_level
    delegate_ids =
  let open Lwt_syntax in
  Format.eprintf
    "Search in cache for attestation level : %ld@."
    attestation_level ;
  dump_cache state ;
  let* dal_attestable_slots =
    let empty_slots = Stdlib.List.init state.number_of_slots (fun _ -> false) in
    Lwt_mutex.with_lock state.lock @@ fun () ->
    match Stdlib.Hashtbl.find_opt state.cache attestation_level with
    | None ->
        let* () = Events.(emit no_attestable_slot_at_level attestation_level) in
        let published_level =
          Int32.(succ @@ sub attestation_level (of_int state.attestation_lag))
        in
        List.map_s
          (fun delegate_id ->
            return
              ( delegate_id,
                Types.Attestable_slots {slots = empty_slots; published_level} ))
          delegate_ids
    | Some slots_by_delegate ->
        List.map_s
          (fun delegate_id ->
            match Delegate_id.Table.find_opt slots_by_delegate delegate_id with
            | None ->
                let published_level =
                  Int32.(
                    succ @@ sub attestation_level (of_int state.attestation_lag))
                in
                let* () =
                  Events.(
                    emit
                      no_attestable_slot_at_level_for_delegate
                      (attestation_level, delegate_id))
                in
                return
                  ( delegate_id,
                    Types.Attestable_slots
                      {slots = empty_slots; published_level} )
            | Some slots -> return (delegate_id, slots))
          delegate_ids
  in
  let* () = prune_cache_before state ~prune_level:attestation_level in
  return dal_attestable_slots

let create ~attestation_lag ~number_of_slots =
  {
    lock = Lwt_mutex.create ();
    attestation_lag;
    number_of_slots;
    streams = Delegate_id.Table.create 10;
    cache = Stdlib.Hashtbl.create 16;
  }

let shutdown_worker state =
  let open Lwt_syntax in
  let* stoppers =
    Lwt_mutex.with_lock state.lock @@ fun () ->
    let stoppers =
      Delegate_id.Table.to_seq state.streams
      |> Seq.map (fun (_delegate_id, {stopper; _}) -> stopper)
      |> List.of_seq
    in
    Delegate_id.Table.clear state.streams ;
    Stdlib.Hashtbl.reset state.cache ;
    return stoppers
  in
  List.iter (fun stopper -> stopper ()) stoppers ;
  return_unit
