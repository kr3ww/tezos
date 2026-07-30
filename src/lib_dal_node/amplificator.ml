(*****************************************************************************)
(*                                                                           *)
(* SPDX-License-Identifier: MIT                                              *)
(* SPDX-FileCopyrightText: 2025 Nomadic Labs <contact@nomadic-labs.com>      *)
(*                                                                           *)
(*****************************************************************************)

(* A Lwt worker maintaining a queue of calculation jobs to send to the crypto process *)
type query =
  | Query of {
      slot_id : Types.slot_id;
      commitment : Cryptobox.commitment;
      proto_parameters : Types.proto_parameters;
          (* Used, but not really necessary as long as parameters don't change. *)
      reconstruction_start_time : float;
    }

type query_msg =
  | Query_msg of {
      query_id : int;
      shards : Cryptobox.shard list;
      slot_level : Int32.t;
    }

module Query_store = Stdlib.Hashtbl

(* Shared with the rest of the node: see [Dal_task_worker] for why the functor
   must be applied only once. *)
module Task_worker = Dal_task_worker

type t = {
  node_ctxt : Node_context.t;
  mutable query_pipe : query_msg Lwt_pipe.Unbounded.t;
  mutable query_id : int;
  query_store : (int, query) Query_store.t;
  amplification_random_delay_min : float;
  amplification_random_delay_max : float;
      (* When receiving shards from the network, the DAL node does not
         perform the amplification as soon as it has enough shards to do
         the reconstruction but waits a bit in case the missing shards are
         received from the network. The duration of the delay is picked at
         random between [amplification_random_delay_min] and
         [amplification_random_delay_max]. *)
  mutable query_sender_job : unit tzresult Lwt.t option;
}

type error += Amplification_query_sender_job of string

let () =
  register_error_kind
    `Permanent
    ~id:"dal.node.query_sender_job"
    ~title:"Error with the amplification query sender job"
    ~description:"Error in the amplification query sender job"
    ~pp:(fun ppf msg ->
      Format.fprintf
        ppf
        "Error in the amplification query sender job. Reason: %s"
        msg)
    Data_encoding.(obj1 (req "error" string))
    (function Amplification_query_sender_job str -> Some str | _ -> None)
    (fun str -> Amplification_query_sender_job str)

(** [with_amplification_lock ready_ctxt slot_id ~on_error f] returns
    nothing if the amplification lock for [slot_id] is already taken,
    otherwise it acquires the lock and starts the [f ()] promise
    without waiting for its resolution.

    The promise can either succeed, return an error, or raise an
    exception. In any case, the amplification lock is released after
    the completion of the promise.

    If the promise returns an error, the error is passed to the
    [on_error] handler after the release of the lock.

    If the promise raises an exception, it is turned into an error
    using [Error_monad.fail_with_exn] and passed to the [on_error]
    handler after the release of the lock. *)
let with_amplification_lock (ctxt : Node_context.t) slot_id ~on_error
    (f : unit -> unit tzresult Lwt.t) =
  let open Lwt_result_syntax in
  let open Types.Slot_id.Set in
  let acquire_lock () =
    let ongoing_amplifications = Node_context.get_ongoing_amplifications ctxt in
    Node_context.set_ongoing_amplifications
      ctxt
      (add slot_id ongoing_amplifications)
  in
  let release_lock () =
    let ongoing_amplifications = Node_context.get_ongoing_amplifications ctxt in
    Node_context.set_ongoing_amplifications
      ctxt
      (remove slot_id ongoing_amplifications)
  in
  let ongoing_amplifications = Node_context.get_ongoing_amplifications ctxt in
  if mem slot_id ongoing_amplifications then return_unit
  else
    let () = acquire_lock () in
    let () =
      Lwt.dont_wait
        (fun () ->
          (* Convert any exception into an error *)
          let*! res = Lwt.catch f Error_monad.fail_with_exn in
          let () = release_lock () in
          match res with
          | Ok () -> Lwt_syntax.return_unit
          | Error err -> on_error err)
        (fun _exn ->
          (* This exception handler can only run if an exception was
             raised by the on_error call. In that edge case, we
             prefer to ignore the exception and let the DAL node
             continue to run. *)
          ())
    in
    return_unit

let reconstruct cryptobox precomputation shards =
  let open Result_syntax in
  let* polynomial = Slot_manager.polynomial_from_shards cryptobox shards in
  let shards =
    Cryptobox.shards_from_polynomial cryptobox polynomial |> List.of_seq
  in
  let shard_proofs =
    Cryptobox.prove_shards cryptobox ~precomputation ~polynomial
  in
  return (shards, shard_proofs)

(* Publishes the shards and proofs computed by [reconstruct] and updates the
   related metrics/events. This is the part of the former [reply_receiver_job]
   that is genuinely about what to do with a completed reconstruction, as
   opposed to how the result was transported. *)
let publish_reconstructed_shards node_context ~slot_id ~commitment
    ~proto_parameters ~reconstruction_start_time (shards, shard_proofs) =
  let open Lwt_result_syntax in
  let shards = List.to_seq shards in
  let node_store = Node_context.get_store node_context in
  let gs_worker = Node_context.get_gs_worker node_context in
  let* () =
    Store.Shards.write_all (Store.shards node_store) slot_id shards
    |> Errors.to_tzresult
  in
  let* () =
    Attestable_slots.may_notify_attestable_slot_or_trap node_context ~slot_id
  in
  let level_committee ~level =
    let* res = Node_context.fetch_committees node_context ~level in
    return (Signature.Public_key_hash.Map.map fst res)
  in
  let* () =
    Slot_manager.publish_proved_shards
      node_context
      slot_id
      ~level_committee
      proto_parameters
      commitment
      shards
      shard_proofs
      gs_worker
  in
  let*! () =
    Event.emit_reconstruct_finished
      ~level:slot_id.slot_level
      ~slot_index:slot_id.slot_index
  in
  let duration = Unix.gettimeofday () -. reconstruction_start_time in
  Dal_metrics.update_amplification_complete_duration duration ;
  Dal_metrics.reconstruction_done () ;
  return_unit

(* [on_completion] callback for the [reconstruct] task launched on the
   [Task_worker] pool. Runs on one of the pool's domains: bridged back onto
   the main domain's Lwt scheduler via [Hive.async_lwt] so it can touch
   [Query_store]/the store/gossipsub, all of which are Lwt-based. *)
let handle_reconstruction_result amplificator node_context ~query_id result =
  let open Lwt_syntax in
  let (Query {slot_id; commitment; proto_parameters; reconstruction_start_time})
      =
    Query_store.find amplificator.query_store query_id
  in
  Query_store.remove amplificator.query_store query_id ;
  let () =
    Dal_metrics.update_amplification_queue_length
      (Query_store.length amplificator.query_store)
  in
  match result with
  | Error (`Other err) ->
      let msg = Format.asprintf "%a" Error_monad.pp_print_trace err in
      Event.emit_main_process_received_reply_error ~query_id ~msg
  | Ok proved_shards -> (
      let* () = Event.emit_main_process_received_reply ~query_id in
      let* outcome =
        publish_reconstructed_shards
          node_context
          ~slot_id
          ~commitment
          ~proto_parameters
          ~reconstruction_start_time
          proved_shards
      in
      match outcome with
      | Ok () -> return_unit
      | Error err ->
          let msg = Format.asprintf "%a" Error_monad.pp_print_trace err in
          Event.emit_crypto_process_error ~msg)

(* Serialize queries to crypto worker process while the query queue is not
empty. Wait until the query queue contains anything. This function aims to be
   run by the main DAL node process. *)
let query_sender_job amplificator =
  let open Lwt_result_syntax in
  let l1_current_head =
    Node_context.get_l1_current_head_level amplificator.node_ctxt
  in
  (* This is not great, since the amplificator should not run forever with the same cryptobox. *)
  let*? cryptobox, shards_proofs_precomputation =
    Node_context.get_cryptobox_and_precomputations
      ~level:l1_current_head
      amplificator.node_ctxt
  in
  let* shards_proofs_precomputation =
    match shards_proofs_precomputation with
    | None -> fail [Errors.Amplificator_initialization_failed]
    | Some v -> return v
  in
  let rec loop () =
    let*! request = Lwt_pipe.Unbounded.pop amplificator.query_pipe in
    match request with
    | Query_msg {query_id; shards; slot_level} ->
        let*! () =
          Event.emit_main_process_sending_query ~query_id ~level:slot_level
        in
        let*! _ =
          Lwt_eio.run_eio (fun () ->
              Task_worker.Internal_test.launch_task_domains
                "reconstruct"
                (fun (cryptobox, precomputation, shards) ->
                  reconstruct cryptobox precomputation (List.to_seq shards))
                ~on_completion:(fun result ->
                  Tezos_bees.Hive.async_lwt (fun () ->
                      handle_reconstruction_result
                        amplificator
                        amplificator.node_ctxt
                        ~query_id
                        result))
                (cryptobox, shards_proofs_precomputation, shards)
                4)
        in
        loop ()
  in
  Lwt.catch loop (function exn ->
      (* Unknown exception *)
      let err = [error_of_exn exn] in
      Lwt.return (Error err))

let determine_amplification_delays node_ctxt =
  let open Result_syntax in
  let+ parameters = Node_context.get_proto_parameters ~level:`Head node_ctxt in
  (* TODO https://gitlab.com/tezos/tezos/-/issues/8138
     This comment is valid for protocol S and T bakers, not later ones.

     The propagation window is the attestation lag minus 3 levels, because:
     - the daemon waits 1 level for the head to be finalized
     - attestation operations are included in the block at the next level
     - the baker asks attestation information one level in advance *)
  let propagation_period =
    (parameters.attestation_lag - 3)
    * Int64.to_int parameters.minimal_block_delay
  in
  (* We split this window in 3: one third for the normal propagation round, one
     third for amplification; one third for the second propagation round. Note,
     currently for Mainnet: 4 * 8s = 32s, so roughly 10s; for Ghostnet: 16s, so
     roughly 5s. We round to the lowest integer. *)
  let amplification_period = float_of_int propagation_period /. 3. in
  let amplification_random_delay_min = amplification_period in
  let amplification_random_delay_max = amplification_random_delay_min in
  (amplification_random_delay_min, amplification_random_delay_max)

let start_jobs amplificator =
  let open Lwt_result_syntax in
  let amplificator_query_sender_job =
    let*! r = query_sender_job amplificator in
    match r with
    | Ok () -> return_unit
    | Error [Exn Lwt.Canceled] -> (* Graceful cancellation *) return_unit
    | Error e ->
        let msg =
          Format.asprintf "Unexpected error: %a" Error_monad.pp_print_trace e
        in
        let*! () = Event.emit_crypto_process_fatal ~msg in
        Lwt_result_syntax.fail
          (Amplification_query_sender_job "Error running query sender job" :: e)
  in
  amplificator.query_sender_job <- Some amplificator_query_sender_job

let stop_jobs amplificator =
  Option.iter Lwt.cancel amplificator.query_sender_job ;
  amplificator.query_sender_job <- None

let reset_query_state amplificator =
  amplificator.query_pipe <- Lwt_pipe.Unbounded.create () ;
  Query_store.clear amplificator.query_store ;
  amplificator.query_id <- 0 ;
  Dal_metrics.update_amplification_queue_length 0

let start_amplificator node_ctxt =
  let open Lwt_result_syntax in
  let*? amplification_random_delay_min, amplification_random_delay_max =
    determine_amplification_delays node_ctxt
  in
  (* let* process = start_process node_ctxt in *)
  let query_pipe = Lwt_pipe.Unbounded.create () in
  let query_store = Query_store.create 23 in
  let queue_length = Query_store.length query_store in
  let () = Dal_metrics.update_amplification_queue_length queue_length in
  let amplificator : t =
    {
      node_ctxt;
      query_pipe;
      query_store;
      query_id = 0;
      amplification_random_delay_min;
      amplification_random_delay_max;
      query_sender_job = None;
    }
  in
  let () = start_jobs amplificator in
  return amplificator

let restart amplificator =
  let open Lwt_result_syntax in
  stop_jobs amplificator ;
  let () = reset_query_state amplificator in
  let () = start_jobs amplificator in
  return_unit

let make node_ctxt =
  let open Lwt_result_syntax in
  let* amplificator = start_amplificator node_ctxt in
  let (_ : Lwt_exit.clean_up_callback_id) =
    Lwt_exit.register_clean_up_callback ~loc:__LOC__ (fun _exit_code ->
        stop_jobs amplificator ;
        Lwt.return_unit)
  in
  return amplificator

let enqueue_job_shards_proof amplificator commitment slot_id proto_parameters
    shards reconstruction_start_time =
  let open Lwt_result_syntax in
  let*! shards = Seq_s.fold_left (fun res it -> it :: res) [] shards in
  (* This get/set is safe with the current cooperative Lwt execution model:
     there is no yield point in this critical section.
     If this path becomes truly parallel in the future (e.g. multi-domain shared
     state), this code can race and should be replaced by serialized ownership
     of the state (or a proper synchronization strategy). *)
  let query_id = amplificator.query_id in
  amplificator.query_id <- amplificator.query_id + 1 ;
  (* Store some arguments in a query table, because they are necessary to publish, but not to calculate,
     so avoid the cost of serializing them *)
  let () =
    Query_store.add
      amplificator.query_store
      query_id
      (Query {slot_id; commitment; proto_parameters; reconstruction_start_time})
  in
  let length = Query_store.length amplificator.query_store in
  let slot_level = slot_id.slot_level in
  let () = Dal_metrics.update_amplification_queue_length length in
  let*! () = Event.emit_main_process_enqueue_query ~query_id in
  let () =
    Lwt_pipe.Unbounded.push
      amplificator.query_pipe
      (Query_msg {query_id; shards; slot_level})
  in
  return_unit

let amplify node_store commitment (slot_id : Types.slot_id)
    ~number_of_already_stored_shards ~number_of_shards ~number_of_needed_shards
    proto_parameters amplificator =
  let open Lwt_result_syntax in
  let reconstruction_start_time = Unix.gettimeofday () in
  Dal_metrics.reconstruction_started () ;
  let*! () =
    Event.emit_reconstruct_started
      ~level:slot_id.slot_level
      ~slot_index:slot_id.slot_index
      ~number_of_received_shards:number_of_already_stored_shards
      ~number_of_shards
  in
  let* shards =
    let* seq =
      Store.Shards.read_all (Store.shards node_store) slot_id ~number_of_shards
    in
    Seq_s.filter_map
      (function
        | _, index, Ok share -> Some Cryptobox.{index; share} | _ -> None)
      seq
    |> return
  in
  let*? shards =
    Seq_s.take
      ~when_negative_length:[error_of_exn (Invalid_argument "Seq_s.take")]
      number_of_needed_shards
      shards
  in
  (* Enqueue this reconstruction in a query_pipe to be sent to a reconstruction process *)
  let* () =
    enqueue_job_shards_proof
      amplificator
      commitment
      slot_id
      proto_parameters
      shards
      reconstruction_start_time
  in
  return_unit

let try_amplification commitment slot_metrics slot_id amplificator =
  let open Lwt_result_syntax in
  let node_ctxt = amplificator.node_ctxt in
  let node_store = Node_context.get_store node_ctxt in
  let*? proto_parameters =
    Node_context.get_proto_parameters
      node_ctxt
      ~level:(`Level slot_id.Types.Slot_id.slot_level)
  in
  let number_of_shards =
    proto_parameters.cryptobox_parameters.number_of_shards
  in
  let redundancy_factor =
    proto_parameters.cryptobox_parameters.redundancy_factor
  in
  let number_of_needed_shards = number_of_shards / redundancy_factor in
  let* number_of_already_stored_shards =
    Store.Shards.count_values (Store.shards node_store) slot_id
  in
  (* There are two situations where we don't want to reconstruct:
     if we don't have enough shards or if we already have all the
     shards. *)
  if
    number_of_already_stored_shards < number_of_needed_shards
    || number_of_already_stored_shards = number_of_shards
  then return_unit
  else
    (* We have enough shards to reconstruct the whole slot. *)
    with_amplification_lock node_ctxt slot_id ~on_error:(fun error ->
        Event.emit_reconstruct_error
          ~level:slot_id.slot_level
          ~slot_index:slot_id.slot_index
          ~error)
    @@ fun () ->
    (* Wait a random delay before starting the reconstruction; this is to give
       some slack to receive all the shards so that the reconstruction is not
       needed, and also avoids having multiple nodes reconstruct at once. *)
    let random_delay =
      amplificator.amplification_random_delay_min
      +. Random.float
           (amplificator.amplification_random_delay_max
          -. amplificator.amplification_random_delay_min)
    in
    let*! () =
      Event.emit_reconstruct_starting_in
        ~level:slot_id.slot_level
        ~slot_index:slot_id.slot_index
        ~delay:random_delay
    in
    let*! () = Lwt_unix.sleep random_delay in
    (* Count again the stored shards because we may have received
       more shards during the random delay. *)
    let* number_of_already_stored_shards =
      Store.Shards.count_values (Store.shards node_store) slot_id
    in
    let t = Unix.gettimeofday () in
    let duration = t -. slot_metrics.Dal_metrics.time_first_shard_received in
    (* There is no point trying a reconstruction if we have not received
       enough shards.
       If we have received all the shards while waiting the random
       delay, there is no point in reconstructing either. *)
    if
      number_of_already_stored_shards < number_of_needed_shards
      || number_of_already_stored_shards = number_of_shards
    then (
      Dal_metrics.update_amplification_abort_reconstruction_duration duration ;
      let*! () =
        Event.emit_reconstruct_no_missing_shard
          ~level:slot_id.slot_level
          ~slot_index:slot_id.slot_index
      in
      Dal_metrics.reconstruction_aborted () ;
      return_unit)
    else (
      Dal_metrics.update_amplification_start_reconstruction_duration duration ;
      amplify
        node_store
        commitment
        slot_id
        ~number_of_already_stored_shards
        ~number_of_shards
        ~number_of_needed_shards
        proto_parameters
        amplificator)
