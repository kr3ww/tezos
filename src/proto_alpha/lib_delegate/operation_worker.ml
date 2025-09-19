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

open Protocol_client_context
open Protocol
open Alpha_context

(* TODO-SX: move some of this to operation_repr.mli *)
type packed_consensus_operation =
  | Consensus_op : 'a Kind.consensus operation -> packed_consensus_operation

type attesting_power = int64

module Profiler = (val Profiler.wrap Baking_profiler.operation_worker_profiler)

module Events = struct
  include Internal_event.Simple

  let section = [Protocol.name; "baker"; "operation_worker"]

  let loop_failed =
    declare_1
      ~section
      ~name:"loop_failed"
      ~level:Error
      ~msg:"loop failed with {trace}"
      ~pp1:Error_monad.pp_print_trace
      ("trace", Error_monad.trace_encoding)

  let ended =
    declare_1
      ~section
      ~name:"ended"
      ~level:Error
      ~msg:"ended with error {stacktrace}"
      ("stacktrace", Data_encoding.string)

  let starting_new_monitoring =
    declare_0
      ~section
      ~name:"starting_new_monitoring"
      ~level:Debug
      ~msg:"starting new monitoring"
      ()

  let resetting_monitoring =
    declare_0
      ~section
      ~name:"resetting_monitoring"
      ~level:Debug
      ~msg:"resetting monitoring after a mempool flush"
      ()

  let end_of_stream =
    declare_0
      ~section
      ~name:"end_of_stream"
      ~level:Debug
      ~msg:"end of stream"
      ()

  (* info messages *)
  let shutting_down =
    declare_0
      ~section
      ~name:"shutting_down"
      ~level:Info
      ~msg:"shutting down operation worker"
      ()
end

type candidate = {
  hash : Block_hash.t;
  level_watched : Int32.t;
  round_watched : Round.t;
  payload_hash_watched : Block_payload_hash.t;
  branch_watched : Block_hash.t option;
}

let candidate_encoding =
  let open Data_encoding in
  conv
    (fun {
           hash;
           level_watched;
           round_watched;
           payload_hash_watched;
           branch_watched;
         }
       ->
      (hash, level_watched, round_watched, payload_hash_watched, branch_watched))
    (fun ( hash,
           level_watched,
           round_watched,
           payload_hash_watched,
           branch_watched )
       ->
      {hash; level_watched; round_watched; payload_hash_watched; branch_watched})
    (obj5
       (req "hash" Block_hash.encoding)
       (req "level_watched" int32)
       (req "round_watched" Round.encoding)
       (req "payload_hash_watched" Block_payload_hash.encoding)
       (req "branch_watched" (option Block_hash.encoding)))

let as_consensus_operation_opt
    {shell; protocol_data = Operation_data ({contents; _} as protocol_data)} =
  match contents with
  | Single (Preattestation _) -> Some (Consensus_op {shell; protocol_data})
  | Single (Attestation _) -> Some (Consensus_op {shell; protocol_data})
  | Single (Preattestations_aggregate _) ->
      Some (Consensus_op {shell; protocol_data})
  | Single (Attestations_aggregate _) ->
      Some (Consensus_op {shell; protocol_data})
  | _ (*TODO-SX: exhaustive*) -> None

let filter_consensus_operations ops =
  List.filter_map as_consensus_operation_opt ops

type attesting_progress = {
  recorded_slots : Slot.Set.t;
      (* to avoid counting the power from the same slot multiple times *)
  total_attesting_power : attesting_power;
  op_count : int;
  ops : packed_consensus_operation list;
}

type watched = {
  level : Raw_level.t;
  round : Round.t;
  fast_cert_threshold : attesting_power;
      (* n-2f-p votes of a proposal or votes of bottom *)
  slow_cert_threshold : attesting_power;
      (* n-f-p votes of a proposal or finals of bottom *)
  fast_commit_threshold : attesting_power; (* n-p votes of a proposal *)
  slow_commit_threshold : attesting_power; (* n-f-p finals of a proposal *)
  get_slot_attesting_power : Slot.t -> attesting_power option;
  mutable preattestations_progress_per_proposal :
    attesting_progress Block_payload_hash.Map.t;
  mutable attestations_progress_per_proposal :
    attesting_progress Block_payload_hash.Map.t;
}

let make_watched level round ~get_slot_attesting_power ~consensus_committee_size
    ~consensus_committee_f ~consensus_committee_p =
  let n = consensus_committee_size
  and f = consensus_committee_f
  and p = consensus_committee_p in
  let ( - ) = Int64.sub in
  {
    level;
    round;
    fast_cert_threshold = n - f - f - p;
    slow_cert_threshold = n - f - p;
    fast_commit_threshold = n - p;
    slow_commit_threshold = n - f - p;
    get_slot_attesting_power;
    preattestations_progress_per_proposal = Block_payload_hash.Map.empty;
    attestations_progress_per_proposal = Block_payload_hash.Map.empty;
  }

(* [quorum_progression_increment] is a constant used to output an event only if
   the quorum progression has progressed of at least
   [quorum_progression_increment] since the last output *)
let _quorum_progression_increment = 10

type wakeup_stream = {stream : unit Lwt_stream.t; push : unit option -> unit}

type t = {
  mutable operation_pool : Operation_pool.pool;
  mutable canceler : Lwt_canceler.t;
  (* mutable proposal_watched : watch_kind option; *)
  mutable watched : watched option;
  wakeup_stream : wakeup_stream;
  lock : Lwt_mutex.t;
  monitor_node_operations : bool; (* Keep on monitoring node operations *)
}

let monitor_operations (cctxt : #Protocol_client_context.full) =
  let open Lwt_result_syntax in
  let* operation_stream, stream_stopper =
    (Alpha_block_services.Mempool.monitor_operations
       cctxt
       ~chain:cctxt#chain
       ~validated:true
       ~branch_delayed:true
       ~branch_refused:false
       ~refused:false
       () [@profiler.record_s {verbosity = Info} "monitor_operations RPC"])
  in
  let operation_stream =
    Lwt_stream.map
      (fun ops -> List.map (fun ((_, op), _) -> op) ops)
      operation_stream
  in
  let* shell_header =
    (Shell_services.Blocks.Header.shell_header
       cctxt
       ~chain:cctxt#chain
       ~block:(`Head 0)
       () [@profiler.record_s {verbosity = Info} "shell_header RPC"])
  in
  let round =
    match Fitness.(round_from_raw shell_header.fitness) with
    | Ok r -> r
    | Error _ -> Round.zero
  in
  return ((shell_header.level, round), operation_stream, stream_stopper)

let make_initial_state ?(monitor_node_operations = true) () =
  let wakeup_stream =
    let stream, push = Lwt_stream.create () in
    {stream; push}
  in
  let canceler = Lwt_canceler.create () in
  let operation_pool = Operation_pool.empty in
  let lock = Lwt_mutex.create () in
  {
    operation_pool;
    canceler;
    watched = None;
    wakeup_stream;
    lock;
    monitor_node_operations;
  }

let cancel_monitoring state = state.watched <- None

let reset_monitoring state =
  let open Lwt_syntax in
  Lwt_mutex.with_lock state.lock @@ fun () ->
  let* () = Events.(emit resetting_monitoring ()) in
  (* match state.proposal_watched with *)
  (* | None -> return_unit *)
  (* | Some (Pqc_watch pqc_watched) -> *)
  (*     pqc_watched.current_voting_power <- 0L ; *)
  (*     pqc_watched.preattestations_count <- 0 ; *)
  (*     pqc_watched.preattestations_received <- Preattestation_set.empty ; *)
  (*     pqc_watched.previous_prequorum_progression <- 0 ; *)
  (*     return_unit *)
  (* | Some (Qc_watch qc_watched) -> *)
  (*     qc_watched.current_voting_power <- 0L ; *)
  (*     qc_watched.attestations_count <- 0 ; *)
  (*     qc_watched.attestations_received <- Attestation_set.empty ; *)
  (*     qc_watched.previous_quorum_progression <- 0 ; *)
  (*     return_unit *)
  state.watched <- None ;
  return_unit

type kind = Preattestation | Attestation

let record_ops watched ops =
  let ops = filter_consensus_operations ops in
  let record kind (consensus_content : consensus_content) op =
    if
      Raw_level.equal consensus_content.level watched.level
      && Round.equal consensus_content.round watched.round
    then
      match watched.get_slot_attesting_power consensus_content.slot with
      | None ->
          (*TODO-SX warning? this should not be possible of ops are valid*) ()
      | Some attesting_power -> (
          let update_map map =
            Block_payload_hash.Map.update
              consensus_content.block_payload_hash
              (fun old ->
                let recorded_slots, total_attesting_power, op_count, ops =
                  match old with
                  | Some {recorded_slots; total_attesting_power; op_count; ops}
                    ->
                      (recorded_slots, total_attesting_power, op_count, ops)
                  | None -> (Slot.Set.empty, 0L, 0, [])
                in
                if Slot.Set.mem consensus_content.slot recorded_slots then old
                else
                  Some
                    {
                      recorded_slots =
                        Slot.Set.add consensus_content.slot recorded_slots;
                      total_attesting_power =
                        Int64.add total_attesting_power attesting_power;
                      op_count = op_count + 1;
                      ops = op :: ops;
                    })
              map
          in
          match kind with
          | Preattestation ->
              watched.preattestations_progress_per_proposal <-
                update_map watched.preattestations_progress_per_proposal
          | Attestation ->
              watched.attestations_progress_per_proposal <-
                update_map watched.attestations_progress_per_proposal)
  in
  List.iter
    (fun packed_op ->
      let (Consensus_op op) = packed_op in
      match op.protocol_data.contents with
      | Single (Preattestation consensus_content) ->
          record Preattestation consensus_content packed_op
      | Single (Attestation {consensus_content; dal_content = _}) ->
          record Attestation consensus_content packed_op
      | Single (Preattestations_aggregate _ | Attestations_aggregate _) ->
          (*TODO-SX for now cannot exist in the mempool, but we will need them to in the future*)
          ())
    ops

type level = Raw_level.t

type round = Round.t

type payload_hash = Block_payload_hash.t

type fast = TFast

type slow = TSlow

type 'speed fast_or_slow = Fast : fast fast_or_slow | Slow : slow fast_or_slow

type 'speed payload_cert = {
  payload_hash : payload_hash;
  round : round;
  fast_or_slow : 'speed fast_or_slow;
}

type any_payload_cert = Any : 'speed payload_cert -> any_payload_cert

type 'speed bottom_cert = {round : round; fast_or_slow : 'speed fast_or_slow}

type payload = TPayload

type bottom = TBottom

type ('speed, 'target) cert =
  | CertP : 'speed payload_cert -> ('speed, payload) cert
  | CertB : 'speed bottom_cert -> ('speed, bottom) cert

(* n-f-p Final(k,x) or n-p Vote(k,x) *)
type 'speed commit = {
  level : level;
  round : round;
  fast_or_slow : 'speed fast_or_slow;
  payload_hash : payload_hash;
}

type commit_or_cert =
  | Commit : 'speed commit -> commit_or_cert
  | Cert : ('speed, 'target) cert -> commit_or_cert

let make_cert payload_hash round fast_or_slow =
  if Block_payload_hash.(payload_hash = zero) then
    Cert (CertB {round; fast_or_slow})
  else Cert (CertP {payload_hash; round; fast_or_slow})

let identify_commit_or_cert (watched : watched) kind payload_hash
    attesting_progress =
  let make_cert speed = make_cert payload_hash watched.round speed in
  match kind with
  | Preattestation ->
      let slow_cert_opt =
        if
          attesting_progress.total_attesting_power
          >= watched.slow_cert_threshold
          && Block_payload_hash.(payload_hash <> zero)
          (* Note that while slow_cert_threshold preattestations for a
             proposal are a slow cert of this proposal, a slow cert of
             bottom requires slow_cert_threshold attestations
             instead. *)
        then Some (make_cert Slow)
        else None
      in
      let fast_cert_opt =
        if
          attesting_progress.total_attesting_power
          >= watched.fast_cert_threshold
        then Some (make_cert Fast)
        else None
      in
      let commit_opt =
        if
          attesting_progress.total_attesting_power
          >= watched.fast_commit_threshold
        then
          Some
            (Commit
               {
                 level = watched.level;
                 round = watched.round;
                 fast_or_slow = Fast;
                 payload_hash;
               })
        else None
      in
      List.filter_some [commit_opt; fast_cert_opt; slow_cert_opt]
  | Attestation ->
      let slow_cert_opt =
        if
          attesting_progress.total_attesting_power
          >= watched.slow_cert_threshold
          && Block_payload_hash.(payload_hash = zero)
        then Some (make_cert Slow)
        else None
      in
      let commit_opt =
        if
          attesting_progress.total_attesting_power
          >= watched.slow_commit_threshold
        then
          Some
            (Commit
               {
                 level = watched.level;
                 round = watched.round;
                 fast_or_slow = Slow;
                 payload_hash;
               })
        else None
      in
      List.filter_some [commit_opt; slow_cert_opt]

let all_commits_and_certs watched =
  Block_payload_hash.Map.fold
    (fun payload_hash attesting_progress acc ->
      identify_commit_or_cert
        watched
        Preattestation
        payload_hash
        attesting_progress
      @ acc)
    watched.preattestations_progress_per_proposal
    []
  |> Block_payload_hash.Map.fold
       (fun payload_hash attesting_progress acc ->
         identify_commit_or_cert
           watched
           Attestation
           payload_hash
           attesting_progress
         @ acc)
       watched.attestations_progress_per_proposal

(** [update_monitoring ?should_lock state ops] incorporates fresh
    consensus operations found in [ops] into [state.watched].
    If a (pre)quorum is reached, a new event is emitted through
    [state.quorum_event_stream].
    Does nothing if [state.watched] is None.
*)
let update_monitoring ?(should_lock = true) state ops =
  let open Lwt_syntax in
  (if should_lock then Lwt_mutex.with_lock state.lock else fun f -> f ())
  @@ fun () ->
  (* If no block is watched, don't do anything *)
  match state.watched with
  | None -> return_unit
  | Some watched ->
      let _commits_and_certs_before = all_commits_and_certs watched in
      record_ops watched ops ;
      let _commits_and_certs = all_commits_and_certs watched in
      if
        true
        (*TODO-SX: any commits or certs from after were not present before*)
      then state.wakeup_stream.push (Some ()) (*TODO-SX: wake up*) ;
      (*TODO-SX: progress events?*)
      return_unit

let monitor_commits_and_certs state level round ~get_slot_attesting_power
    ~consensus_committee_size ~consensus_committee_f ~consensus_committee_p =
  Lwt_mutex.with_lock state.lock @@ fun () ->
  (* if a previous monitoring was registered, we cancel it *)
  (* TODO-SX can probably remove this line *)
  if state.watched <> None then cancel_monitoring state ;
  state.watched <-
    Some
      (make_watched
         level
         round
         ~get_slot_attesting_power
         ~consensus_committee_size
         ~consensus_committee_f
         ~consensus_committee_p) ;
  let current_consensus_operations =
    Operation_pool.Operation_set.elements state.operation_pool.consensus
  in
  (* initialize with the currently present consensus operations
     (mutex is already locked above) *)
  update_monitoring ~should_lock:false state current_consensus_operations

let shutdown_worker state =
  let open Lwt_result_syntax in
  let*! () = Events.(emit shutting_down ()) in
  Lwt_canceler.cancel state.canceler

(* Each time a new head is received, the operation_pool field of the state is
   cleaned/reset by this function. Instead of emptying it completely, we keep
   the attestations of at most 5 rounds and 1 level in the past, to be able to
   include as much attestations as possible in the next block if this baker is
   the proposer. This allows to handle the following situations:

   - The baker observes an EQC for (L, R), but a proposal arrived for (L, R+1).
   After the flush, extra attestations on top of (L, R) are 'Branch_refused',
   and are not re-sent by the node. If the baker proposes at (L+1, 1), he should
   be able to include these extra attestations. Hence the cache for old rounds.

   - The baker receives a head at (L+1, 0) on top of (L, 0), but this head
   didn't reach consensus. If the baker who proposes at (L+1, 1) observed some
   extra attestations for (L, 0) that are not included in (L+1, 0), he may want
   to add them. But these attestations become 'Outdated' in the mempool once
   (L+1, 0) is received. Hence the cache for previous level.
*)
let flush_operation_pool state (head_level, head_round) =
  let attestations =
    let head_round_i32 = Round.to_int32 head_round in
    let head_level_i32 = head_level in
    Operation_pool.Operation_set.filter
      (function
        | {
            protocol_data =
              Operation_data
                {
                  contents =
                    Single
                      (Attestation {consensus_content = {round; level; _}; _});
                  _;
                };
            _;
          } ->
            let round_i32 = Round.to_int32 round in
            let level_i32 = Raw_level.to_int32 level in
            let delta_round = Int32.sub head_round_i32 round_i32 in
            let delta_level = Int32.sub head_level_i32 level_i32 in
            (* Only retain attestations that are maximum 5 rounds old and
               1 level in the last *)
            Compare.Int32.(delta_round <= 5l && delta_level <= 1l)
        | _ -> false)
      state.operation_pool.consensus
  in
  let operation_pool = {Operation_pool.empty with consensus = attestations} in
  state.operation_pool <- operation_pool

let run ?(monitor_node_operations = true)
    (cctxt : #Protocol_client_context.full) =
  let open Lwt_syntax in
  let state =
    (make_initial_state
       ~monitor_node_operations
       () [@profiler.record_f {verbosity = Notice} "make initial state"])
  in
  let rec worker_loop () =
    let* result =
      (* If the call to [monitor_operations] RPC fails, retry 5 times during 25
         seconds before crashing the worker . *)
      Utils.retry
        ~emit:(cctxt#message "%s")
        ~max_delay:10.
        ~delay:1.
        ~factor:2.
        ~tries:5
        ~is_error:(function _ -> true)
        ~msg:"unable to call monitor operations RPC."
        (fun () ->
          (monitor_operations
             cctxt
           [@profiler.record_s {verbosity = Notice} "monitor operations"]))
        ()
    in
    match result with
    | Error err -> Events.(emit loop_failed err)
    | Ok (head, operation_stream, op_stream_stopper) ->
        () [@profiler.stop] ;
        ()
        [@profiler.record
          {verbosity = Notice}
            (Format.sprintf
               "level : %ld, round : %s"
               (fst head)
               (Int32.to_string @@ Round.to_int32 @@ snd head))] ;
        let* () = Events.(emit starting_new_monitoring ()) in
        state.canceler <- Lwt_canceler.create () ;
        Lwt_canceler.on_cancel state.canceler (fun () ->
            op_stream_stopper
              () [@profiler.record_f {verbosity = Notice} "stream stopped"] ;
            cancel_monitoring
              state
            [@profiler.record_f {verbosity = Notice} "cancel monitoring state"] ;
            () [@profiler.stop] ;
            return_unit) ;
        flush_operation_pool
          state
          head
        [@profiler.record_f {verbosity = Notice} "update operations pool"] ;
        let rec loop () =
          let* ops = Lwt_stream.get operation_stream in
          match ops with
          | None ->
              (* When the stream closes, it means a new head has been set,
                 we reset the monitoring and flush current operations *)
              let* () = Events.(emit end_of_stream ()) in
              op_stream_stopper
                () [@profiler.record_f {verbosity = Info} "stream stopped"] ;
              let* () =
                (reset_monitoring
                   state
                 [@profiler.record_s
                   {verbosity = Info} "reset monitoring state"])
              in
              () [@profiler.stop] ;
              worker_loop ()
          | Some ops ->
              (state.operation_pool <-
                Operation_pool.add_operations state.operation_pool ops)
              [@profiler.aggregate_f {verbosity = Info} "add operations"] ;
              let* () =
                (update_monitoring
                   state
                   ops
                 [@profiler.aggregate_f
                   {verbosity = Info} "update monitoring state"])
              in
              loop ()
        in
        (loop
           () [@profiler.record_s {verbosity = Notice} "operations processing"])
  in
  Lwt.dont_wait
    (fun () ->
      Lwt.finalize
        (fun () ->
          if state.monitor_node_operations then worker_loop () else return_unit)
        (fun () ->
          let* _ = shutdown_worker state in
          return_unit))
    (fun exn ->
      Events.(emit__dont_wait__use_with_care ended (Printexc.to_string exn))) ;
  return state

let retrieve_pending_operations cctxt state =
  let open Lwt_result_syntax in
  let open Protocol_client_context in
  let* pending_mempool =
    Alpha_block_services.Mempool.pending_operations
      cctxt
      ~chain:cctxt#chain
      ~validated:true
      ~branch_delayed:true
      ~branch_refused:false
      ~refused:false
      ~outdated:false
      ()
  in
  state.operation_pool <-
    Operation_pool.add_operations state.operation_pool
    @@ List.rev_map snd pending_mempool.validated ;
  state.operation_pool <-
    Operation_pool.add_operations
      state.operation_pool
      (List.rev_map
         (fun (_, (op, _)) -> op)
         (Operation_hash.Map.bindings pending_mempool.branch_delayed)) ;
  return_unit

let get_current_operations state = state.operation_pool

let get_wakeup_stream state = state.wakeup_stream.stream

let get_commits_and_certs state =
  match state.watched with
  | None -> []
  | Some watched -> all_commits_and_certs watched
