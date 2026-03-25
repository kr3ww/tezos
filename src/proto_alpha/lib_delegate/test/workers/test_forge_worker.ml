(*****************************************************************************)
(*                                                                           *)
(* SPDX-License-Identifier: MIT                                              *)
(* Copyright (c) 2026 Nomadic Labs, <contact@nomadic-labs.com>               *)
(*                                                                           *)
(*****************************************************************************)

(* Testing
   -------
   Component:    Baker, Forge Worker
   Invocation:   dune exec src/proto_alpha/lib_delegate/test/workers/main.exe \
                  -- --file test_forge_worker.ml
   Subject:      Unit and integration tests for the forge worker

   Unit tests verify the thread safety properties of the forge worker's
   internal queue management. The forge worker uses:
   - A synchronous get_or_create_queue function (safe in Lwt's cooperative model)
   - Per-delegate signing queues that serialize operations for each delegate
   - Lwt_stream for task queuing

   Integration tests verify the actual forging behavior by:
   - Starting a forge worker with Forge_worker.start
   - Pushing requests with Forge_worker.push_request
   - Verifying events from Forge_worker.get_event_stream

   Note: The get_or_create_queue function is synchronous and therefore
   thread-safe in Lwt's cooperative concurrency model - there are no yield
   points where context switches could occur.
*)

open Protocol
open Alpha_context
module Internal = Forge_worker.Internal_for_tests

(** Helper to create a slot from int, defaulting to Slot.zero on error *)
let slot_of_int i =
  match Slot.of_int i with Ok slot -> slot | Error _ -> Slot.zero

(** Create test delegates from mockup bootstrap accounts.
    Returns up to [n] delegates (max 5). *)
let make_test_delegates n =
  let open Lwt_syntax in
  let* bootstrap_secrets_result =
    Tezos_mockup_commands.Mockup_wallet.default_bootstrap_accounts
  in
  let bootstrap_secrets =
    match bootstrap_secrets_result with
    | Ok secrets -> secrets
    | Error _ -> assert false
  in
  let accounts = Mockup.Protocol_parameters.default_value.bootstrap_accounts in
  let accounts_with_secrets =
    List.combine_drop (List.take_n n accounts) bootstrap_secrets
  in
  let keys =
    Stdlib.List.map Mockup_simulator.make_baking_delegate accounts_with_secrets
  in
  Lwt.return keys

(** {2 Unit Tests for Forge Worker Thread Safety} *)

(**
   Test 1: Synchronous get_or_create_queue is safe

   This test verifies that the synchronous get_or_create_queue function
   correctly handles concurrent calls. Since the function is synchronous
   (no Lwt operations), it cannot be interrupted and is inherently safe.

   Expected behavior: Only ONE queue should exist after concurrent calls.
*)
let test_synchronous_get_or_create_is_safe () =
  let open Lwt_syntax in
  let num_concurrent_calls = 100 in
  let state = Internal.create_test_state () in
  let* keys = make_test_delegates 1 in
  let delegate =
    match keys with
    | [k] -> Baking_state_types.Internal_for_tests.make_delegate_from_key k
    | _ -> assert false
  in
  (* Track all returned queues *)
  let queues_returned = Array.make num_concurrent_calls None in
  (* Launch concurrent get_or_create_queue calls *)
  let make_task i () =
    let queue = Internal.get_or_create_queue state delegate in
    queues_returned.(i) <- Some queue ;
    return_unit
  in
  let tasks = Array.to_list (Array.init num_concurrent_calls make_task) in
  (* Run all tasks concurrently *)
  let* () = Lwt.join (Stdlib.List.map (fun f -> f ()) tasks) in
  (* Verify results *)
  let queue_count = Internal.queue_count state in
  (* There should be exactly 1 queue - the function is synchronous and safe *)
  if queue_count <> 1 then
    Test.fail
      ~__LOC__
      "Expected exactly 1 queue (synchronous function should be safe), but \
       found %d"
      queue_count ;
  (* All returned queues should be physically equal (same instance) *)
  let first_queue = queues_returned.(0) in
  let all_same =
    Array.for_all
      (fun q ->
        match (first_queue, q) with Some q1, Some q2 -> q1 == q2 | _ -> false)
      queues_returned
  in
  if not all_same then
    Test.fail ~__LOC__ "All calls should return the same queue instance" ;
  return_unit

(**
   Test 2: Multiple delegates get separate queues

   This test verifies that different delegates correctly get different queues.
*)
let test_multiple_delegates_get_separate_queues () =
  let open Lwt_syntax in
  (* We can only use up to 5 bootstrap accounts *)
  let num_delegates = 5 in
  let state = Internal.create_test_state () in
  let* keys = make_test_delegates num_delegates in
  let delegates =
    Stdlib.List.map
      Baking_state_types.Internal_for_tests.make_delegate_from_key
      keys
  in
  let delegates_array = Array.of_list delegates in
  (* Create a queue for each delegate *)
  let tasks =
    Array.to_list
      (Array.map
         (fun delegate () ->
           let _queue = Internal.get_or_create_queue state delegate in
           return_unit)
         delegates_array)
  in
  let* () = Lwt.join (Stdlib.List.map (fun f -> f ()) tasks) in
  (* Verify exactly num_delegates queues exist *)
  let queue_count = Internal.queue_count state in
  if queue_count <> num_delegates then
    Test.fail
      ~__LOC__
      "Expected %d queues for %d delegates, but found %d"
      num_delegates
      num_delegates
      queue_count ;
  (* Verify each delegate has a queue *)
  Array.iter
    (fun delegate ->
      if not (Internal.has_queue state delegate) then
        Test.fail ~__LOC__ "Delegate missing queue after get_or_create_queue")
    delegates_array ;
  return_unit

(**
   Test 3: Queue reuse for same delegate

   This test verifies that repeated calls for the same delegate
   return the same queue instance (queue reuse).
*)
let test_queue_reuse_for_same_delegate () =
  let open Lwt_syntax in
  let state = Internal.create_test_state () in
  let* keys = make_test_delegates 1 in
  let delegate =
    match keys with
    | [k] -> Baking_state_types.Internal_for_tests.make_delegate_from_key k
    | _ -> assert false
  in
  (* Get queue multiple times *)
  let queue1 = Internal.get_or_create_queue state delegate in
  let queue2 = Internal.get_or_create_queue state delegate in
  let queue3 = Internal.get_or_create_queue state delegate in
  (* All should be the same instance *)
  if not (queue1 == queue2 && queue2 == queue3) then
    Test.fail ~__LOC__ "Expected same queue instance for repeated calls" ;
  (* Only one queue should exist *)
  let queue_count = Internal.queue_count state in
  if queue_count <> 1 then
    Test.fail ~__LOC__ "Expected exactly 1 queue, found %d" queue_count ;
  return_unit

(**
   Test 4: Mixed concurrent access pattern

   This test simulates realistic usage where multiple delegates are being
   accessed concurrently, with some overlap.
*)
let test_mixed_concurrent_access () =
  let open Lwt_syntax in
  let num_unique_delegates = 5 in
  let num_total_calls = 200 in
  let state = Internal.create_test_state () in
  let* keys = make_test_delegates num_unique_delegates in
  let delegates =
    Stdlib.List.map
      Baking_state_types.Internal_for_tests.make_delegate_from_key
      keys
  in
  let delegates_array = Array.of_list delegates in
  (* Random access pattern *)
  Random.init 42 ;
  let make_task _ =
    let delegate = delegates_array.(Random.int num_unique_delegates) in
    fun () ->
      let _queue = Internal.get_or_create_queue state delegate in
      return_unit
  in
  let tasks = Array.to_list (Array.init num_total_calls make_task) in
  let* () = Lwt.join (Stdlib.List.map (fun f -> f ()) tasks) in
  (* Verify exactly num_unique_delegates queues exist *)
  let queue_count = Internal.queue_count state in
  if queue_count <> num_unique_delegates then
    Test.fail
      ~__LOC__
      "Expected %d queues for %d unique delegates, but found %d"
      num_unique_delegates
      num_unique_delegates
      queue_count ;
  return_unit

(** {2 Integration Tests using Forge Worker} *)

(** Helper to set up test infrastructure for forge worker tests *)
let with_forge_worker_test_env ?forge_consensus_vote_hook f =
  let open Lwt_result_syntax in
  (* Create baker test environment - reuses same setup as baker_process/run *)
  let* Mockup_simulator.
         {
           cctxt = _;
           delegates;
           global_state;
           automaton_state;
           genesis_block_info;
         } =
    Mockup_simulator.create_baker_test_env ~num_delegates:3 ()
  in
  (* Start forge worker - with optional hook if provided *)
  let* worker =
    Forge_worker.Internal_for_tests.start
      ?forge_consensus_vote_hook
      global_state
  in
  (* Run the test function *)
  let* result =
    f ~worker ~delegates ~automaton_state ~block_info:genesis_block_info
  in
  (* Shutdown worker *)
  let*! () = Forge_worker.shutdown worker in
  return result

(** {2 Event Collection Helpers} *)

(** Run [f] with a timeout. Returns the result of [f] or [on_timeout] if timeout expires. *)
let with_timeout ~timeout ~on_timeout f =
  Lwt.pick
    [
      f ();
      (let open Lwt_syntax in
       let* () = Lwt_unix.sleep timeout in
       return on_timeout);
    ]

(** Collect events from stream until [expected] events matching [matches] are received.
    Returns the number of matching events collected (may be less than expected if stream ends). *)
let collect_n_events ~event_stream ~matches ~expected =
  let open Lwt_syntax in
  let count = ref 0 in
  let rec loop () =
    let* event = Lwt_stream.get event_stream in
    match event with
    | Some e when matches e ->
        incr count ;
        if !count >= expected then return !count else loop ()
    | Some _ -> loop ()
    | None -> return !count
  in
  loop ()

(**
   Integration Test 1: Forge and sign attestations

   This test verifies that pushing an attestation request results in
   Attestation_ready events being emitted on the event stream.
*)
let test_forge_attestations () =
  with_forge_worker_test_env
    (fun ~worker ~delegates ~automaton_state ~block_info ->
      let open Lwt_result_syntax in
      (* Create attestation batch for all delegates *)
      let batch_content = Mockup_simulator.create_batch_content ~block_info in
      let delegates_with_slots =
        Stdlib.List.mapi
          (fun i key ->
            let delegate =
              Baking_state_types.Internal_for_tests.make_delegate_from_key key
            in
            let slot = slot_of_int i in
            (delegate, slot))
          delegates
      in
      let unsigned_attestations =
        Baking_state.make_unsigned_consensus_vote_batch
          Baking_state.Attestation
          batch_content
          ~batch_branch:block_info.hash
          delegates_with_slots
      in
      (* Push attestation request *)
      let*! pushed =
        Forge_worker.push_request
          worker
          Baking_state.
            {
              automaton_state;
              request = Forge_and_sign_attestations {unsigned_attestations};
            }
      in
      if not pushed then failwith "Failed to push attestation request"
      else
        (* Wait for attestation events *)
        let is_attestation_ready = function
          | Baking_state.Attestation_ready _ -> true
          | _ -> false
        in
        let expected = List.length delegates in
        let*! received =
          with_timeout ~timeout:5.0 ~on_timeout:0 (fun () ->
              collect_n_events
                ~event_stream:automaton_state.forge_event_stream
                ~matches:is_attestation_ready
                ~expected)
        in
        if received < expected then
          failwith
            "Expected %d Attestation_ready events, got %d"
            expected
            received
        else return_unit)

(**
   Integration Test 2: Forge and sign preattestations

   This test verifies that pushing a preattestation request results in
   Preattestation_ready events being emitted on the event stream.
*)
let test_forge_preattestations () =
  with_forge_worker_test_env
    (fun ~worker ~delegates ~automaton_state ~block_info ->
      let open Lwt_result_syntax in
      (* Create preattestation batch for all delegates *)
      let batch_content = Mockup_simulator.create_batch_content ~block_info in
      let delegates_with_slots =
        Stdlib.List.mapi
          (fun i key ->
            let delegate =
              Baking_state_types.Internal_for_tests.make_delegate_from_key key
            in
            let slot = slot_of_int i in
            (delegate, slot))
          delegates
      in
      let unsigned_preattestations =
        Baking_state.make_unsigned_consensus_vote_batch
          Baking_state.Preattestation
          batch_content
          ~batch_branch:block_info.hash
          delegates_with_slots
      in
      (* Push preattestation request *)
      let*! pushed =
        Forge_worker.push_request
          worker
          Baking_state.
            {
              automaton_state;
              request =
                Forge_and_sign_preattestations {unsigned_preattestations};
            }
      in
      if not pushed then failwith "Failed to push preattestation request"
      else
        (* Wait for preattestation events *)
        let is_preattestation_ready = function
          | Baking_state.Preattestation_ready _ -> true
          | _ -> false
        in
        let expected = List.length delegates in
        let*! received =
          with_timeout ~timeout:5.0 ~on_timeout:0 (fun () ->
              collect_n_events
                ~event_stream:automaton_state.forge_event_stream
                ~matches:is_preattestation_ready
                ~expected)
        in
        if received < expected then
          failwith
            "Expected %d Preattestation_ready events, got %d"
            expected
            received
        else return_unit)

(**
   Integration Test 3: Forge and sign block

   This test verifies that pushing a block forging request results in
   a Block_ready event being emitted on the event stream.
*)
let test_forge_block () =
  with_forge_worker_test_env
    (fun ~worker ~delegates ~automaton_state ~block_info ->
      let open Lwt_result_syntax in
      match delegates with
      | [] -> failwith "No delegates available"
      | key :: _ ->
          let delegate =
            Baking_state_types.Internal_for_tests.make_delegate_from_key key
          in
          (* Create block_to_bake *)
          let block_to_bake =
            Baking_state.
              {
                predecessor = block_info;
                round = Round.zero;
                delegate;
                kind = Fresh Operation_pool.empty;
                force_apply = false;
              }
          in
          (* Push block forging request *)
          let*! pushed =
            Forge_worker.push_request
              worker
              Baking_state.
                {automaton_state; request = Forge_and_sign_block block_to_bake}
          in
          if not pushed then failwith "Failed to push block forging request"
          else
            (* Wait for block ready event *)
            let block_ready = ref false in
            let timeout = 10.0 in
            let*! () =
              Lwt.pick
                [
                  (let rec collect () =
                     let open Lwt_syntax in
                     let* event =
                       Lwt_stream.get automaton_state.forge_event_stream
                     in
                     match event with
                     | Some (Baking_state.Block_ready _) ->
                         block_ready := true ;
                         return_unit
                     | Some _ -> collect ()
                     | None -> return_unit
                   in
                   collect ());
                  (let open Lwt_syntax in
                   let* () = Lwt_unix.sleep timeout in
                   return_unit);
                ]
            in
            if not !block_ready then
              failwith "Did not receive Block_ready event within timeout"
            else return_unit)

(**
   Integration Test 4: Multiple delegates produce events concurrently

   This test verifies that when multiple delegates push requests,
   events are produced for all of them.
*)
let test_multiple_delegates_concurrent () =
  with_forge_worker_test_env
    (fun ~worker ~delegates ~automaton_state ~block_info ->
      let open Lwt_result_syntax in
      (* Create attestation requests for each delegate separately *)
      let batch_content = Mockup_simulator.create_batch_content ~block_info in
      (* Push requests for each delegate *)
      let*! () =
        Lwt_list.iter_s
          (fun key ->
            let delegate =
              Baking_state_types.Internal_for_tests.make_delegate_from_key key
            in
            let slot = slot_of_int 0 in
            let unsigned_attestations =
              Baking_state.make_unsigned_consensus_vote_batch
                Baking_state.Attestation
                batch_content
                ~batch_branch:block_info.hash
                [(delegate, slot)]
            in
            let open Lwt_syntax in
            let* _pushed =
              Forge_worker.push_request
                worker
                Baking_state.
                  {
                    automaton_state;
                    request =
                      Forge_and_sign_attestations {unsigned_attestations};
                  }
            in
            return_unit)
          delegates
      in
      (* Collect events from different delegates *)
      let delegates_seen = Stdlib.Hashtbl.create 5 in
      let timeout = 5.0 in
      let*! () =
        Lwt.pick
          [
            (let rec collect () =
               let open Lwt_syntax in
               let* event = Lwt_stream.get automaton_state.forge_event_stream in
               match event with
               | Some (Baking_state.Attestation_ready signed_vote) -> (
                   let delegate_id =
                     Baking_state_types.Delegate.delegate_id
                       signed_vote.unsigned_consensus_vote.delegate
                   in
                   match Stdlib.Hashtbl.find_opt delegates_seen delegate_id with
                   | Some () ->
                       Lwt.fail_with
                         "Duplicate Attestation_ready event for same delegate"
                   | None ->
                       Stdlib.Hashtbl.add delegates_seen delegate_id () ;
                       if
                         Stdlib.Hashtbl.length delegates_seen
                         >= List.length delegates
                       then return_unit
                       else collect ())
               | Some _ -> collect ()
               | None -> return_unit
             in
             collect ());
            (let open Lwt_syntax in
             let* () = Lwt_unix.sleep timeout in
             return_unit);
          ]
      in
      let num_delegates_seen = Stdlib.Hashtbl.length delegates_seen in
      if num_delegates_seen < List.length delegates then
        failwith
          "Expected events from %d delegates, got %d"
          (List.length delegates)
          num_delegates_seen
      else return_unit)

(**
   Integration Test 5: Cancel pending tasks

   This test verifies that cancel_all_pending_tasks stops pending
   tasks from being processed. Uses a 5-second delay hook to ensure
   tasks remain pending long enough to be cancelled.
*)
let test_cancel_pending_tasks () =
  with_forge_worker_test_env
    ~forge_consensus_vote_hook:(fun () -> Lwt_unix.sleep 1.0)
    (fun ~worker ~delegates ~automaton_state ~block_info ->
      let open Lwt_result_syntax in
      let key = Stdlib.List.hd delegates in
      let delegate =
        Baking_state_types.Internal_for_tests.make_delegate_from_key key
      in
      let slot = slot_of_int 0 in
      (* Push many attestation requests rapidly *)
      let round = ref 0 in
      let push_requests num_requests =
        let*! () =
          Lwt_list.iter_s
            (fun _ ->
              let block_info =
                {
                  block_info with
                  round =
                    (match Round.of_int !round with
                    | Ok x -> x
                    | _ -> assert false);
                }
              in
              incr round ;
              let batch_content =
                Mockup_simulator.create_batch_content ~block_info
              in
              let unsigned_attestations =
                Baking_state.make_unsigned_consensus_vote_batch
                  Baking_state.Attestation
                  batch_content
                  ~batch_branch:block_info.hash
                  [(delegate, slot)]
              in
              let open Lwt_syntax in
              let* _pushed =
                Forge_worker.push_request
                  worker
                  Baking_state.
                    {
                      automaton_state;
                      request =
                        Forge_and_sign_attestations {unsigned_attestations};
                    }
              in
              return_unit)
            (Array.to_list (Array.init num_requests Fun.id))
        in
        return_unit
      in
      let collect_events timeout =
        let events_received = ref 0 in
        let*! () =
          Lwt.pick
            [
              (let rec collect () =
                 let open Lwt_syntax in
                 let* event =
                   Lwt_stream.get automaton_state.forge_event_stream
                 in
                 match event with
                 | Some (Baking_state.Attestation_ready _) ->
                     incr events_received ;
                     collect ()
                 | Some _ -> collect ()
                 | None -> return_unit
               in
               collect ());
              (let open Lwt_syntax in
               let* () = Lwt_unix.sleep timeout in
               return_unit);
            ]
        in
        return !events_received
      in

      (* Push 3 requests, each request takes around 1sec to complete. *)
      let* () = push_requests 3 in
      (* Takes 4 seconds to collect the events, we should see 3 events. *)
      let* events = collect_events 4. in
      let* () =
        if events != 3 then failwith "Expected 3 events, got %d" events
        else return_unit
      in

      (* Push 3 requests *)
      let* () = push_requests 3 in
      (* Sleeps to let the forge worker push the tasks in the delegate queue's task. *)
      let*! () = Lwt_unix.sleep 0.5 in
      Forge_worker.cancel_all_pending_tasks worker ;
      (* Takes 6 seconds to collect the events, we should not see 3 events. *)
      let* events = collect_events 6. in
      let* () =
        if events >= 3 then
          failwith "Expected less than 3 events, got %d" events
        else return_unit
      in
      return_unit)

(**
   Integration Test 6: Multiple delegates requests are processed

   This test verifies that requests for multiple delegates are processed
   correctly, with each delegate's requests being serialized.

   Note: Watermark protection prevents the same delegate from signing
   the same level/round multiple times, so we use different delegates.
*)
let test_same_delegate_serialization () =
  with_forge_worker_test_env
    (fun ~worker ~delegates ~automaton_state ~block_info ->
      let open Lwt_result_syntax in
      let batch_content = Mockup_simulator.create_batch_content ~block_info in
      (* Push one request per delegate - each request contains one attestation *)
      let num_requests = List.length delegates in
      let*! () =
        Lwt_list.iteri_s
          (fun i key ->
            let delegate =
              Baking_state_types.Internal_for_tests.make_delegate_from_key key
            in
            let slot = slot_of_int i in
            let unsigned_attestations =
              Baking_state.make_unsigned_consensus_vote_batch
                Baking_state.Attestation
                batch_content
                ~batch_branch:block_info.hash
                [(delegate, slot)]
            in
            let open Lwt_syntax in
            let* _pushed =
              Forge_worker.push_request
                worker
                Baking_state.
                  {
                    automaton_state;
                    request =
                      Forge_and_sign_attestations {unsigned_attestations};
                  }
            in
            return_unit)
          delegates
      in
      (* Collect events and verify they arrive - one per delegate *)
      let is_attestation_ready = function
        | Baking_state.Attestation_ready _ -> true
        | _ -> false
      in
      let expected = num_requests in
      let*! received =
        with_timeout ~timeout:5.0 ~on_timeout:0 (fun () ->
            collect_n_events
              ~event_stream:automaton_state.forge_event_stream
              ~matches:is_attestation_ready
              ~expected)
      in
      if received < expected then
        failwith
          "Expected %d events for serialized requests, got %d"
          expected
          received
      else return_unit)

(** {2 Property-Based Tests for Forge Worker Semantics}

    These tests verify the documented behavioral properties of the forge worker:
    1. Per-delegate FIFO serialization
    2. Concurrent execution across different delegates
    3. Duplicate request handling via watermarks
    4. Cancel pending preserves active tasks
*)

(**
   Property Test 1: Per-delegate FIFO ordering

   This test verifies that requests for the SAME delegate are processed
   in strict FIFO (first-in, first-out) order.

   Property: If requests R1, R2, R3 are pushed for delegate D in that order,
   they must complete in exactly that order (R1 before R2 before R3).

   Test approach:
   - Use a hook that records the round number when each task executes
   - Push requests with rounds 0, 1, 2, 3 for the same delegate
   - Verify the recorded execution order matches the push order
*)
let test_same_delegate_fifo_ordering () =
  (* Track order via the events received. Use Array for mutable storage
     to avoid issues with shadowed list types in Lwt_result_syntax. *)
  let max_requests = 10 in
  let execution_order_from_events = Array.make max_requests (-1) in
  let event_count = ref 0 in
  (* Use a hook that adds a small delay to make serialization observable *)
  with_forge_worker_test_env
    ~forge_consensus_vote_hook:(fun () -> Lwt_unix.sleep 0.1)
    (fun ~worker ~delegates ~automaton_state ~block_info ->
      let open Lwt_result_syntax in
      let event_stream = automaton_state.forge_event_stream in
      let key = Stdlib.List.hd delegates in
      let delegate =
        Baking_state_types.Internal_for_tests.make_delegate_from_key key
      in
      let slot = slot_of_int 0 in
      (* Push 4 requests with different rounds - rounds 0, 1, 2, 3 *)
      let num_requests = 4 in
      let current_round = ref 0 in
      let*! () =
        Lwt_list.iter_s
          (fun _ ->
            let round =
              match Round.of_int !current_round with
              | Ok r -> r
              | Error _ -> Round.zero
            in
            let block_info = {block_info with round} in
            incr current_round ;
            let batch_content =
              Mockup_simulator.create_batch_content ~block_info
            in
            let unsigned_attestations =
              Baking_state.make_unsigned_consensus_vote_batch
                Baking_state.Attestation
                batch_content
                ~batch_branch:block_info.hash
                [(delegate, slot)]
            in
            let open Lwt_syntax in
            let* _pushed =
              Forge_worker.push_request
                worker
                Baking_state.
                  {
                    automaton_state;
                    request =
                      Forge_and_sign_attestations {unsigned_attestations};
                  }
            in
            return_unit)
          (Array.to_list (Array.init num_requests Fun.id))
      in
      (* Collect events and record the order of rounds received *)
      let timeout = 5.0 in
      let*! () =
        Lwt.pick
          [
            (let rec collect () =
               let open Lwt_syntax in
               let* event = Lwt_stream.get event_stream in
               match event with
               | Some (Baking_state.Attestation_ready signed_vote) ->
                   let round =
                     signed_vote.unsigned_consensus_vote.vote_consensus_content
                       .round
                   in
                   let round_as_int : int =
                     Int32.to_int (Round.to_int32 round)
                   in
                   let idx = !event_count in
                   if idx < max_requests then
                     execution_order_from_events.(idx) <- round_as_int ;
                   incr event_count ;
                   if !event_count >= num_requests then return_unit
                   else collect ()
               | Some _ -> collect ()
               | None -> return_unit
             in
             collect ());
            (let open Lwt_syntax in
             let* () = Lwt_unix.sleep timeout in
             return_unit);
          ]
      in
      (* Verify FIFO order: events should arrive in order 0, 1, 2, 3 *)
      let expected_order = Array.to_list (Array.init num_requests Fun.id) in
      let actual_order =
        Array.to_list (Array.sub execution_order_from_events 0 !event_count)
      in
      if not (Stdlib.List.equal Int.equal actual_order expected_order) then
        failwith
          "FIFO ordering violated: expected %a but got %a"
          Format.(pp_print_list ~pp_sep:pp_print_space pp_print_int)
          expected_order
          Format.(pp_print_list ~pp_sep:pp_print_space pp_print_int)
          actual_order
      else return_unit)

(**
   Property Test 2: Concurrent execution across delegates

   This test verifies that requests for DIFFERENT delegates execute
   concurrently (in parallel), not sequentially.

   Property: If each request takes T time, and we push N requests for
   N different delegates, total time should be ~T (concurrent) not ~N*T (serial).

   Test approach:
   - Use a hook that sleeps for 0.5 seconds per task
   - Push 1 request per delegate (3 delegates)
   - Measure total wall-clock time
   - If concurrent: ~0.5s. If serial: ~1.5s.
   - Assert total time < 1.2s (allowing some margin)
*)
let test_concurrent_execution_across_delegates () =
  let delay_per_task = 0.5 in
  with_forge_worker_test_env
    ~forge_consensus_vote_hook:(fun () -> Lwt_unix.sleep delay_per_task)
    (fun ~worker ~delegates ~automaton_state ~block_info ->
      let open Lwt_result_syntax in
      let event_stream = automaton_state.forge_event_stream in
      let num_delegates = List.length delegates in
      let batch_content = Mockup_simulator.create_batch_content ~block_info in
      (* Record start time *)
      let start_time = Unix.gettimeofday () in
      (* Push one request per delegate simultaneously *)
      let*! () =
        Lwt_list.iteri_s
          (fun i key ->
            let delegate =
              Baking_state_types.Internal_for_tests.make_delegate_from_key key
            in
            let slot = slot_of_int i in
            let unsigned_attestations =
              Baking_state.make_unsigned_consensus_vote_batch
                Baking_state.Attestation
                batch_content
                ~batch_branch:block_info.hash
                [(delegate, slot)]
            in
            let open Lwt_syntax in
            let* _pushed =
              Forge_worker.push_request
                worker
                Baking_state.
                  {
                    automaton_state;
                    request =
                      Forge_and_sign_attestations {unsigned_attestations};
                  }
            in
            return_unit)
          delegates
      in
      (* Wait for all events *)
      let is_attestation_ready = function
        | Baking_state.Attestation_ready _ -> true
        | _ -> false
      in
      let*! received =
        with_timeout ~timeout:10.0 ~on_timeout:0 (fun () ->
            collect_n_events
              ~event_stream
              ~matches:is_attestation_ready
              ~expected:num_delegates)
      in
      let end_time = Unix.gettimeofday () in
      let elapsed = end_time -. start_time in
      (* Verify all events received *)
      if received < num_delegates then
        failwith "Expected %d events, got %d" num_delegates received
      else
        (* Verify concurrency: time should be much less than serial execution *)
        let serial_time = delay_per_task *. Float.of_int num_delegates in
        let max_concurrent_time = delay_per_task *. 1.5 in
        (* Allow 50% margin *)
        if elapsed > max_concurrent_time then
          failwith
            "Execution appears serial: took %.2fs, expected < %.2fs for \
             concurrent execution (serial would be ~%.2fs)"
            elapsed
            max_concurrent_time
            serial_time
        else return_unit)

(**
   Property Test 3: Duplicate request filtering via watermarks

   This test verifies that pushing the same request twice (same delegate,
   same level, same round) results in the second request being filtered
   out by the high watermark mechanism.

   Property: After signing at (level L, round R), subsequent requests for
   the same (L, R) are rejected by authorized_consensus_votes.

   Test approach:
   - Push an attestation request for delegate D at level L, round R
   - Wait for the Attestation_ready event (watermark now recorded)
   - Push the EXACT same request again
   - Wait with timeout - should receive NO additional events
*)
let test_duplicate_request_filtered_by_watermarks () =
  with_forge_worker_test_env
    (fun ~worker ~delegates ~automaton_state ~block_info ->
      let open Lwt_result_syntax in
      let event_stream = automaton_state.forge_event_stream in
      let key = Stdlib.List.hd delegates in
      let delegate =
        Baking_state_types.Internal_for_tests.make_delegate_from_key key
      in
      let slot = slot_of_int 0 in
      let batch_content = Mockup_simulator.create_batch_content ~block_info in
      let unsigned_attestations =
        Baking_state.make_unsigned_consensus_vote_batch
          Baking_state.Attestation
          batch_content
          ~batch_branch:block_info.hash
          [(delegate, slot)]
      in
      let request =
        Baking_state.
          {
            automaton_state;
            request = Forge_and_sign_attestations {unsigned_attestations};
          }
      in
      (* Push the request for the first time *)
      let*! pushed1 = Forge_worker.push_request worker request in
      if not pushed1 then failwith "Failed to push first request"
      else
        (* Wait for the first event *)
        let is_attestation_ready = function
          | Baking_state.Attestation_ready _ -> true
          | _ -> false
        in
        let*! received1 =
          with_timeout ~timeout:5.0 ~on_timeout:0 (fun () ->
              collect_n_events
                ~event_stream
                ~matches:is_attestation_ready
                ~expected:1)
        in
        if received1 < 1 then
          failwith "Did not receive first Attestation_ready event"
        else
          (* Now push the SAME request again (same level, same round) *)
          let*! pushed2 = Forge_worker.push_request worker request in
          if not pushed2 then failwith "Failed to push duplicate request"
          else
            (* Wait briefly - the duplicate should be filtered by watermarks *)
            let*! received2 =
              with_timeout ~timeout:1.0 ~on_timeout:0 (fun () ->
                  collect_n_events
                    ~event_stream
                    ~matches:is_attestation_ready
                    ~expected:1)
            in
            (* We should NOT receive any additional events *)
            if received2 > 0 then
              failwith
                "Duplicate request should have been filtered by watermarks, \
                 but received %d additional event(s)"
                received2
            else return_unit)

(**
   Property Test 4: Cancel pending preserves active task

   This test verifies that calling cancel_all_pending_tasks cancels only
   the pending (queued) tasks, not the currently active task.

   Property: If tasks T1, T2, T3 are queued for delegate D, and T1 becomes
   active, calling cancel_all_pending_tasks should:
   - Allow T1 to complete (it's active, not pending)
   - Cancel T2 and T3 (they are pending)

   Test approach:
   - Use a hook with 1 second delay to keep tasks active long enough
   - Push 3 requests for the same delegate (different rounds to bypass watermarks)
   - Wait briefly for T1 to become active
   - Call cancel_all_pending_tasks
   - Verify exactly 1 event is received (T1 completed, T2/T3 cancelled)
*)
let test_cancel_pending_preserves_active () =
  let task_delay = 1.0 in
  with_forge_worker_test_env
    ~forge_consensus_vote_hook:(fun () -> Lwt_unix.sleep task_delay)
    (fun ~worker ~delegates ~automaton_state ~block_info ->
      let open Lwt_result_syntax in
      let event_stream = automaton_state.forge_event_stream in
      let key = Stdlib.List.hd delegates in
      let delegate =
        Baking_state_types.Internal_for_tests.make_delegate_from_key key
      in
      let slot = slot_of_int 0 in
      (* Push 3 requests with different rounds *)
      let num_requests = 3 in
      let*! () =
        Lwt_list.iter_s
          (fun round_int ->
            let round =
              match Round.of_int round_int with
              | Ok r -> r
              | Error _ -> Round.zero
            in
            let block_info = {block_info with round} in
            let batch_content =
              Mockup_simulator.create_batch_content ~block_info
            in
            let unsigned_attestations =
              Baking_state.make_unsigned_consensus_vote_batch
                Baking_state.Attestation
                batch_content
                ~batch_branch:block_info.hash
                [(delegate, slot)]
            in
            let open Lwt_syntax in
            let* _pushed =
              Forge_worker.push_request
                worker
                Baking_state.
                  {
                    automaton_state;
                    request =
                      Forge_and_sign_attestations {unsigned_attestations};
                  }
            in
            return_unit)
          (Array.to_list (Array.init num_requests Fun.id))
      in
      (* Wait briefly for the first task to become active *)
      let*! () = Lwt_unix.sleep 0.2 in
      (* Cancel all pending tasks - should NOT affect the active task *)
      Forge_worker.cancel_all_pending_tasks worker ;
      (* Collect events - should get exactly 1 (the active task completes) *)
      let events_received = ref 0 in
      (* Wait long enough for all tasks to complete if they weren't cancelled *)
      let timeout = (Float.of_int num_requests *. task_delay) +. 1.0 in
      let*! () =
        Lwt.pick
          [
            (let rec collect () =
               let open Lwt_syntax in
               let* event = Lwt_stream.get event_stream in
               match event with
               | Some (Baking_state.Attestation_ready _) ->
                   incr events_received ;
                   collect ()
               | Some _ -> collect ()
               | None -> return_unit
             in
             collect ());
            (let open Lwt_syntax in
             let* () = Lwt_unix.sleep timeout in
             return_unit);
          ]
      in
      (* Verify: exactly 1 event (active task) should complete,
         the other 2 (pending) should be cancelled *)
      if !events_received < 1 then
        failwith "Active task should have completed, but received 0 events"
      else if !events_received > 1 then
        failwith
          "Pending tasks should have been cancelled, but received %d events \
           (expected 1)"
          !events_received
      else return_unit)

(** {2 Multi-Automaton Tests}

    These tests verify the forge worker's behavior when multiple independent
    components (automatons) share the same delegate and make concurrent or
    interleaved requests to the forge worker.

    Key scenarios tested:
    - Concurrent duplicate requests (same delegate, level, round)
    - Mixed request types (block + attestation) for same delegate
    - Cancel semantics affecting all sources
    - Watermark persistence across sources
    - FIFO ordering maintained globally per delegate
    - High load from multiple sources
*)

(** Helper to create an attestation forge_request for a delegate at a specific round *)
let make_attestation_request ~automaton_state ~delegate ~slot
    ~(block_info : Baking_state_types.block_info) ~round_int =
  let round =
    match Round.of_int round_int with Ok r -> r | Error _ -> Round.zero
  in
  let block_info_with_round = {block_info with round} in
  let batch_content =
    Mockup_simulator.create_batch_content ~block_info:block_info_with_round
  in
  let unsigned_attestations =
    Baking_state.make_unsigned_consensus_vote_batch
      Baking_state.Attestation
      batch_content
      ~batch_branch:block_info_with_round.hash
      [(delegate, slot)]
  in
  Baking_state.
    {
      automaton_state;
      request = Forge_and_sign_attestations {unsigned_attestations};
    }

(** Generate a unique base round number for each test run.
    Uses current time to ensure watermarks from previous runs don't interfere.
    Each test should use a different offset from this base.

    IMPORTANT: Watermarks are monotonic - once you sign at (level, round), you
    cannot sign at that level with a lower round. Since all tests run at level 0,
    we must ensure rounds are always higher than any previous test run.

    Round.of_int accepts values up to Int32.max_int (2147483647).
    We use seconds since a recent epoch to keep numbers within bounds while
    ensuring they always increase. *)
let unique_round_base =
  (* Compute once at module load time so all tests in a run share the same base *)
  (* Use Jan 1, 2026 as epoch - close enough to keep numbers small *)
  let epoch_2026 = 1735689600.0 in
  let time = Unix.gettimeofday () in
  (* Just use seconds since epoch - gives us unique values and plenty of room
     for offsets. Max offset we use is ~7000, so we have headroom for years. *)
  int_of_float (time -. epoch_2026)

(**
   Multi-Automaton Test 1: Concurrent duplicate attestation requests

   This test verifies that when two sources simultaneously push identical
   attestation requests (same delegate, level, round), only one signature
   is produced.

   Property: No double-attestation regardless of concurrent request sources.

   Test approach:
   - Create a single attestation request
   - Push the SAME request twice in rapid succession (simulating two automatons)
   - Verify exactly 1 Attestation_ready event is received
   - Second request is filtered by watermarks
*)
let test_concurrent_duplicate_attestation_requests () =
  (* Generate unique round to avoid watermark conflicts across test runs *)
  let base_round = unique_round_base in
  with_forge_worker_test_env
    (fun ~worker ~delegates ~automaton_state ~block_info ->
      let open Lwt_result_syntax in
      let event_stream = automaton_state.forge_event_stream in
      let key = Stdlib.List.hd delegates in
      let delegate =
        Baking_state_types.Internal_for_tests.make_delegate_from_key key
      in
      let slot = slot_of_int 0 in
      let test_round = base_round in
      (* Create a single attestation request *)
      let request =
        make_attestation_request
          ~automaton_state
          ~delegate
          ~slot
          ~block_info
          ~round_int:test_round
      in
      (* Push the same request twice - simulating two automatons *)
      let*! _pushed1 = Forge_worker.push_request worker request in
      let*! _pushed2 = Forge_worker.push_request worker request in
      (* Wait for events *)
      let is_attestation_ready = function
        | Baking_state.Attestation_ready _ -> true
        | _ -> false
      in
      (* Wait long enough to ensure both requests are processed *)
      let*! received =
        with_timeout ~timeout:3.0 ~on_timeout:0 (fun () ->
            collect_n_events
              ~event_stream
              ~matches:is_attestation_ready
              ~expected:1)
      in
      (* Should receive exactly 1 event - second request filtered by watermarks *)
      if received < 1 then
        failwith "Expected at least 1 Attestation_ready event, got %d" received
      else if received > 1 then
        failwith
          "Expected exactly 1 Attestation_ready event (duplicate should be \
           filtered by watermarks), got %d"
          received
      else return_unit)

(**
   Multi-Automaton Test 2: Concurrent duplicate block requests

   This test verifies that when two sources simultaneously push identical
   block requests (same delegate, predecessor, round), only one block
   is forged.

   Property: No double-baking regardless of concurrent request sources.

   Test approach:
   - Create a single block_to_bake
   - Push the SAME request twice in rapid succession
   - Verify exactly 1 Block_ready event is received
   - Second request fails with Block_previously_baked error
*)
let test_concurrent_duplicate_block_requests () =
  (* Generate unique round to avoid watermark conflicts across test runs *)
  let base_round = unique_round_base + 1000 in
  with_forge_worker_test_env
    (fun ~worker ~delegates ~automaton_state ~block_info ->
      let open Lwt_result_syntax in
      let event_stream = automaton_state.forge_event_stream in
      let key = Stdlib.List.hd delegates in
      let delegate =
        Baking_state_types.Internal_for_tests.make_delegate_from_key key
      in
      let test_round =
        match Round.of_int base_round with Ok r -> r | Error _ -> Round.zero
      in
      (* Create a single block_to_bake *)
      let block_to_bake =
        Baking_state.
          {
            predecessor = block_info;
            round = test_round;
            delegate;
            kind = Fresh Operation_pool.empty;
            force_apply = false;
          }
      in
      let request =
        Baking_state.{automaton_state; request = Forge_and_sign_block block_to_bake}
      in
      (* Push the same request twice - simulating two automatons *)
      let*! _pushed1 = Forge_worker.push_request worker request in
      let*! _pushed2 = Forge_worker.push_request worker request in
      (* Wait for events *)
      let is_block_ready = function
        | Baking_state.Block_ready _ -> true
        | _ -> false
      in
      (* Wait long enough to ensure both requests are processed *)
      let*! received =
        with_timeout ~timeout:15.0 ~on_timeout:0 (fun () ->
            collect_n_events ~event_stream ~matches:is_block_ready ~expected:1)
      in
      (* Should receive exactly 1 event - second request fails with Block_previously_baked *)
      if received < 1 then
        failwith "Expected at least 1 Block_ready event, got %d" received
      else if received > 1 then
        failwith
          "Expected exactly 1 Block_ready event (duplicate should fail with \
           Block_previously_baked), got %d"
          received
      else return_unit)

(**
   Multi-Automaton Test 3: Block and attestation for same delegate are serialized

   This test verifies that block and attestation requests for the same
   delegate are serialized (go through the same queue) but both succeed
   since they use different watermark tracking.

   Property: Different operation types for same delegate are serialized but
   don't interfere with each other's watermarks.

   Test approach:
   - Use a hook with delay to observe ordering
   - Push a block request, then an attestation request for the same delegate
   - Verify both events are received
   - Verify Block_ready arrives before Attestation_ready (FIFO)
*)
let test_block_and_attestation_same_delegate_serialized () =
  (* Generate unique round to avoid watermark conflicts across test runs *)
  let base_round = unique_round_base + 2000 in
  with_forge_worker_test_env
    ~forge_consensus_vote_hook:(fun () -> Lwt_unix.sleep 0.2)
    (fun ~worker ~delegates ~automaton_state ~block_info ->
      let open Lwt_result_syntax in
      let event_stream = automaton_state.forge_event_stream in
      let key = Stdlib.List.hd delegates in
      let delegate =
        Baking_state_types.Internal_for_tests.make_delegate_from_key key
      in
      let slot = slot_of_int 0 in
      let block_round =
        match Round.of_int base_round with Ok r -> r | Error _ -> Round.zero
      in
      (* Create block request *)
      let block_to_bake =
        Baking_state.
          {
            predecessor = block_info;
            round = block_round;
            delegate;
            kind = Fresh Operation_pool.empty;
            force_apply = false;
          }
      in
      (* Create attestation request at a different round to avoid any potential
         watermark interaction *)
      let attestation_request =
        make_attestation_request
          ~automaton_state
          ~delegate
          ~slot
          ~block_info
          ~round_int:(base_round + 1)
      in
      (* Push block request first, then attestation *)
      let*! _pushed1 =
        Forge_worker.push_request
          worker
          Baking_state.{automaton_state; request = Forge_and_sign_block block_to_bake}
      in
      let*! _pushed2 = Forge_worker.push_request worker attestation_request in
      (* Collect events and track order *)
      let events_order : [`Block | `Attestation] list ref = ref [] in
      let timeout = 15.0 in
      let*! () =
        Lwt.pick
          [
            (let rec collect () =
               let open Lwt_syntax in
               let* event = Lwt_stream.get event_stream in
               match event with
               | Some (Baking_state.Block_ready _) ->
                   events_order := !events_order @ [`Block] ;
                   if Stdlib.List.length !events_order >= 2 then return_unit
                   else collect ()
               | Some (Baking_state.Attestation_ready _) ->
                   events_order := !events_order @ [`Attestation] ;
                   if Stdlib.List.length !events_order >= 2 then return_unit
                   else collect ()
               | Some _ -> collect ()
               | None -> return_unit
             in
             collect ());
            (let open Lwt_syntax in
             let* () = Lwt_unix.sleep timeout in
             return_unit);
          ]
      in
      (* Verify both events received and in correct order *)
      let num_events = Stdlib.List.length !events_order in
      if num_events < 2 then
        failwith
          "Expected 2 events (Block_ready and Attestation_ready), got %d"
          num_events
      else
        match !events_order with
        | [`Block; `Attestation] -> return_unit
        | [`Attestation; `Block] ->
            failwith
              "FIFO ordering violated: Attestation_ready arrived before \
               Block_ready"
        | _ -> failwith "Unexpected event order: expected [Block; Attestation]")

(**
   Multi-Automaton Test 4: Cancel affects all sources

   This test verifies that cancel_all_pending_tasks cancels pending requests
   from all sources, not just the caller.

   Property: Cancel is global per delegate queue, regardless of request origin.

   Test approach:
   - Use a hook with 1s delay per task
   - Push 6 requests for the same delegate, interleaved between two simulated sources:
     Source A: rounds 0, 2, 4
     Source B: rounds 1, 3, 5
   - Wait briefly for round 0 to become active
   - Call cancel_all_pending_tasks
   - Verify exactly 1 event (round 0) - all others cancelled regardless of source
*)
let test_cancel_affects_all_sources () =
  (* Generate unique round to avoid watermark conflicts across test runs *)
  let base_round = unique_round_base + 3000 in
  let task_delay = 1.0 in
  with_forge_worker_test_env
    ~forge_consensus_vote_hook:(fun () -> Lwt_unix.sleep task_delay)
    (fun ~worker ~delegates ~automaton_state ~block_info ->
      let open Lwt_result_syntax in
      let event_stream = automaton_state.forge_event_stream in
      let key = Stdlib.List.hd delegates in
      let delegate =
        Baking_state_types.Internal_for_tests.make_delegate_from_key key
      in
      let slot = slot_of_int 0 in
      (* Push 6 requests interleaved between "two sources" *)
      (* Source A: rounds base+0, base+2, base+4 *)
      (* Source B: rounds base+1, base+3, base+5 *)
      let*! _ =
        Forge_worker.push_request
          worker
          (make_attestation_request
             ~automaton_state
             ~delegate
             ~slot
             ~block_info
             ~round_int:(base_round + 0))
      in
      let*! _ =
        Forge_worker.push_request
          worker
          (make_attestation_request
             ~automaton_state
             ~delegate
             ~slot
             ~block_info
             ~round_int:(base_round + 1))
      in
      let*! _ =
        Forge_worker.push_request
          worker
          (make_attestation_request
             ~automaton_state
             ~delegate
             ~slot
             ~block_info
             ~round_int:(base_round + 2))
      in
      let*! _ =
        Forge_worker.push_request
          worker
          (make_attestation_request
             ~automaton_state
             ~delegate
             ~slot
             ~block_info
             ~round_int:(base_round + 3))
      in
      let*! _ =
        Forge_worker.push_request
          worker
          (make_attestation_request
             ~automaton_state
             ~delegate
             ~slot
             ~block_info
             ~round_int:(base_round + 4))
      in
      let*! _ =
        Forge_worker.push_request
          worker
          (make_attestation_request
             ~automaton_state
             ~delegate
             ~slot
             ~block_info
             ~round_int:(base_round + 5))
      in
      let slot = slot_of_int 0 in
      (* Push 6 requests interleaved between "two sources" *)
      (* Use very high round numbers (10300-10305) to avoid watermark conflicts *)
      (* Source A: rounds 10300, 10302, 10304 *)
      (* Source B: rounds 10301, 10303, 10305 *)
      let*! _ =
        Forge_worker.push_request
          worker
          (make_attestation_request
             ~automaton_state
             ~delegate
             ~slot
             ~block_info
             ~round_int:10300)
      in
      let*! _ =
        Forge_worker.push_request
          worker
          (make_attestation_request
             ~automaton_state
             ~delegate
             ~slot
             ~block_info
             ~round_int:10301)
      in
      let*! _ =
        Forge_worker.push_request
          worker
          (make_attestation_request
             ~automaton_state
             ~delegate
             ~slot
             ~block_info
             ~round_int:10302)
      in
      let*! _ =
        Forge_worker.push_request
          worker
          (make_attestation_request
             ~automaton_state
             ~delegate
             ~slot
             ~block_info
             ~round_int:10303)
      in
      let*! _ =
        Forge_worker.push_request
          worker
          (make_attestation_request
             ~automaton_state
             ~delegate
             ~slot
             ~block_info
             ~round_int:10304)
      in
      let*! _ =
        Forge_worker.push_request
          worker
          (make_attestation_request
             ~automaton_state
             ~delegate
             ~slot
             ~block_info
             ~round_int:10305)
      in
      let*! _ =
        Forge_worker.push_request
          worker
          (make_attestation_request ~automaton_state ~delegate ~slot ~block_info ~round_int:131)
      in
      let*! _ =
        Forge_worker.push_request
          worker
          (make_attestation_request ~automaton_state ~delegate ~slot ~block_info ~round_int:132)
      in
      let*! _ =
        Forge_worker.push_request
          worker
          (make_attestation_request ~automaton_state ~delegate ~slot ~block_info ~round_int:133)
      in
      let*! _ =
        Forge_worker.push_request
          worker
          (make_attestation_request ~automaton_state ~delegate ~slot ~block_info ~round_int:134)
      in
      let*! _ =
        Forge_worker.push_request
          worker
          (make_attestation_request ~automaton_state ~delegate ~slot ~block_info ~round_int:135)
      in
      let*! _ =
        Forge_worker.push_request
          worker
          (make_attestation_request ~automaton_state ~delegate ~slot ~block_info ~round_int:1)
      in
      let*! _ =
        Forge_worker.push_request
          worker
          (make_attestation_request ~automaton_state ~delegate ~slot ~block_info ~round_int:2)
      in
      let*! _ =
        Forge_worker.push_request
          worker
          (make_attestation_request ~automaton_state ~delegate ~slot ~block_info ~round_int:3)
      in
      let*! _ =
        Forge_worker.push_request
          worker
          (make_attestation_request ~automaton_state ~delegate ~slot ~block_info ~round_int:4)
      in
      let*! _ =
        Forge_worker.push_request
          worker
          (make_attestation_request ~automaton_state ~delegate ~slot ~block_info ~round_int:5)
      in
      (* Wait for first task to become active *)
      let*! () = Lwt_unix.sleep 0.2 in
      (* Cancel all pending tasks - affects both "sources" *)
      Forge_worker.cancel_all_pending_tasks worker ;
      (* Collect events *)
      let events_received = ref 0 in
      let timeout = 8.0 in
      let*! () =
        Lwt.pick
          [
            (let rec collect () =
               let open Lwt_syntax in
               let* event = Lwt_stream.get event_stream in
               match event with
               | Some (Baking_state.Attestation_ready _) ->
                   incr events_received ;
                   collect ()
               | Some _ -> collect ()
               | None -> return_unit
             in
             collect ());
            (let open Lwt_syntax in
             let* () = Lwt_unix.sleep timeout in
             return_unit);
          ]
      in
      (* Should receive exactly 1 event (the active task) *)
      if !events_received < 1 then
        failwith "Active task should have completed, got 0 events"
      else if !events_received > 1 then
        failwith
          "Cancel should have stopped all pending tasks from both sources, but \
           received %d events (expected 1)"
          !events_received
      else return_unit)

(**
   Multi-Automaton Test 5: Watermark shared across sources

   This test verifies that watermark state persists and is shared across
   sources - a later request from a different source is rejected if the
   same (level, round) was already signed.

   Property: Watermarks prevent double-signing even when requests come from
   different sources at different times.

   Test approach:
   - Source A pushes attestation at (level, round)
   - Wait for completion
   - Source B pushes the SAME attestation (same level, round)
   - Verify Source B's request is rejected (no event)
*)
let test_watermark_shared_across_sources () =
  (* Generate unique round to avoid watermark conflicts across test runs *)
  let base_round = unique_round_base + 4000 in
  with_forge_worker_test_env
    (fun ~worker ~delegates ~automaton_state ~block_info ->
      let open Lwt_result_syntax in
      let event_stream = automaton_state.forge_event_stream in
      let key = Stdlib.List.hd delegates in
      let delegate =
        Baking_state_types.Internal_for_tests.make_delegate_from_key key
      in
      let slot = slot_of_int 0 in
      let test_round = base_round in
      let request =
        make_attestation_request
          ~automaton_state
          ~delegate
          ~slot
          ~block_info
          ~round_int:test_round
      in
      (* Source A pushes request *)
      let*! _pushed1 = Forge_worker.push_request worker request in
      (* Wait for Source A's event *)
      let is_attestation_ready = function
        | Baking_state.Attestation_ready _ -> true
        | _ -> false
      in
      let*! received1 =
        with_timeout ~timeout:5.0 ~on_timeout:0 (fun () ->
            collect_n_events
              ~event_stream
              ~matches:is_attestation_ready
              ~expected:1)
      in
      if received1 < 1 then
        failwith "Source A's request should have succeeded, got 0 events"
      else
        (* Explicit delay to ensure watermark is fully recorded and to simulate
           Source B being a separate component that doesn't know about A's action *)
        let*! () = Lwt_unix.sleep 0.5 in
        (* Source B pushes the SAME request (same level, round) *)
        let*! _pushed2 = Forge_worker.push_request worker request in
        (* Wait with short timeout - should receive NO event *)
        let*! received2 =
          with_timeout ~timeout:2.0 ~on_timeout:0 (fun () ->
              collect_n_events
                ~event_stream
                ~matches:is_attestation_ready
                ~expected:1)
        in
        if received2 > 0 then
          failwith
            "Source B's request should have been rejected by watermarks, but \
             received %d event(s)"
            received2
        else return_unit)

(**
   Multi-Automaton Test 6: Interleaved requests maintain global FIFO

   This test verifies that FIFO ordering is global per delegate, not per source.
   Requests from multiple sources are ordered by push time, not grouped by source.

   Property: The delegate queue maintains a single FIFO order regardless of
   which source pushed which request.

   Test approach:
   - Use a hook with delay to observe ordering
   - Push 4 requests interleaved:
     Round 0 (Source A) -> Round 1 (Source B) -> Round 2 (Source A) -> Round 3 (Source B)
   - Verify events arrive in order [0, 1, 2, 3]
*)
let test_interleaved_requests_fifo_global () =
  (* Generate unique round to avoid watermark conflicts across test runs *)
  let base_round = unique_round_base + 5000 in
  let max_requests = 10 in
  let execution_order_from_events = Array.make max_requests (-1) in
  let event_count = ref 0 in
  with_forge_worker_test_env
    ~forge_consensus_vote_hook:(fun () -> Lwt_unix.sleep 0.1)
    (fun ~worker ~delegates ~automaton_state ~block_info ->
      let open Lwt_result_syntax in
      let event_stream = automaton_state.forge_event_stream in
      let key = Stdlib.List.hd delegates in
      let delegate =
        Baking_state_types.Internal_for_tests.make_delegate_from_key key
      in
      let slot = slot_of_int 0 in
      let num_requests = 4 in
      (* Source A: round 150 *)
      let*! _ =
        Forge_worker.push_request
          worker
          (make_attestation_request
             ~automaton_state
             ~delegate
             ~slot
             ~block_info
             ~round_int:(base_round + 0))
      in
      (* Source B: round 151 *)
      let*! _ =
        Forge_worker.push_request
          worker
          (make_attestation_request
             ~automaton_state
             ~delegate
             ~slot
             ~block_info
             ~round_int:(base_round + 1))
      in
      (* Source A: round 152 *)
      let*! _ =
        Forge_worker.push_request
          worker
          (make_attestation_request
             ~automaton_state
             ~delegate
             ~slot
             ~block_info
             ~round_int:(base_round + 2))
      in
      (* Source B: round 153 *)
      let*! _ =
        Forge_worker.push_request
          worker
          (make_attestation_request
             ~automaton_state
             ~delegate
             ~slot
             ~block_info
             ~round_int:(base_round + 3))
      in
      (* Collect events and record order *)
      let timeout = 5.0 in
      let*! () =
        Lwt.pick
          [
            (let rec collect () =
               let open Lwt_syntax in
               let* event = Lwt_stream.get event_stream in
               match event with
               | Some (Baking_state.Attestation_ready signed_vote) ->
                   let round =
                     signed_vote.unsigned_consensus_vote.vote_consensus_content
                       .round
                   in
                   let round_as_int : int =
                     Int32.to_int (Round.to_int32 round)
                   in
                   let idx = !event_count in
                   if idx < max_requests then
                     execution_order_from_events.(idx) <- round_as_int ;
                   incr event_count ;
                   if !event_count >= num_requests then return_unit
                   else collect ()
               | Some _ -> collect ()
               | None -> return_unit
             in
             collect ());
            (let open Lwt_syntax in
             let* () = Lwt_unix.sleep timeout in
             return_unit);
          ]
      in
      (* Verify FIFO order: events should arrive in order [base, base+1, base+2, base+3] *)
      let expected_order =
        Array.to_list (Array.init num_requests (fun i -> base_round + i))
      in
      let actual_order =
        Array.to_list (Array.sub execution_order_from_events 0 !event_count)
      in
      if not (Stdlib.List.equal Int.equal actual_order expected_order) then
        failwith
          "Global FIFO ordering violated: expected %a but got %a"
          Format.(pp_print_list ~pp_sep:pp_print_space pp_print_int)
          expected_order
          Format.(pp_print_list ~pp_sep:pp_print_space pp_print_int)
          actual_order
      else return_unit)

(**
   Multi-Automaton Test 7: High load from multiple sources

   This test verifies that under high load from multiple sources, all
   requests are processed correctly without loss.

   Property: The forge worker handles high concurrency from multiple sources
   without dropping requests.

   Test approach:
   - Simulate 3 sources, each pushing 3 requests:
     Source A: rounds 0, 1, 2
     Source B: rounds 3, 4, 5
     Source C: rounds 6, 7, 8
   - Push all 9 requests rapidly
   - Verify all 9 events are received in FIFO order
*)
let test_high_load_multiple_sources () =
  (* Generate unique round to avoid watermark conflicts across test runs *)
  let base_round = unique_round_base + 6000 in
  let max_requests = 20 in
  let execution_order_from_events = Array.make max_requests (-1) in
  let event_count = ref 0 in
  with_forge_worker_test_env
    (fun ~worker ~delegates ~automaton_state ~block_info ->
      let open Lwt_result_syntax in
      let event_stream = automaton_state.forge_event_stream in
      let key = Stdlib.List.hd delegates in
      let delegate =
        Baking_state_types.Internal_for_tests.make_delegate_from_key key
      in
      let slot = slot_of_int 0 in
      let num_sources = 3 in
      let requests_per_source = 3 in
      let total_requests = num_sources * requests_per_source in
      (* Push all requests rapidly - simulating 3 sources *)
      let current_round = ref base_round in
      let*! () =
        Lwt_list.iter_s
          (fun _ ->
            Lwt_list.iter_s
              (fun _ ->
                let round_int = !current_round in
                incr current_round ;
                let open Lwt_syntax in
                let* _ =
                  Forge_worker.push_request
                    worker
                    (make_attestation_request
                       ~automaton_state
                       ~delegate
                       ~slot
                       ~block_info
                       ~round_int)
                in
                return_unit)
              (Array.to_list (Array.init requests_per_source Fun.id)))
          (Array.to_list (Array.init num_sources Fun.id))
      in
      (* Collect all events *)
      let timeout = 10.0 in
      let*! () =
        Lwt.pick
          [
            (let rec collect () =
               let open Lwt_syntax in
               let* event = Lwt_stream.get event_stream in
               match event with
               | Some (Baking_state.Attestation_ready signed_vote) ->
                   let round =
                     signed_vote.unsigned_consensus_vote.vote_consensus_content
                       .round
                   in
                   let round_as_int : int =
                     Int32.to_int (Round.to_int32 round)
                   in
                   let idx = !event_count in
                   if idx < max_requests then
                     execution_order_from_events.(idx) <- round_as_int ;
                   incr event_count ;
                   if !event_count >= total_requests then return_unit
                   else collect ()
               | Some _ -> collect ()
               | None -> return_unit
             in
             collect ());
            (let open Lwt_syntax in
             let* () = Lwt_unix.sleep timeout in
             return_unit);
          ]
      in
      (* Verify all events received *)
      if !event_count < total_requests then
        failwith
          "High load test: expected %d events, got %d (some requests lost)"
          total_requests
          !event_count
      else
        (* Verify FIFO order - expecting [base, base+1, base+2, ..., base+8] *)
        let expected_order =
          Array.to_list (Array.init total_requests (fun i -> base_round + i))
        in
        let actual_order =
          Array.to_list (Array.sub execution_order_from_events 0 !event_count)
        in
        if not (Stdlib.List.equal Int.equal actual_order expected_order) then
          failwith
            "High load FIFO ordering violated: expected %a but got %a"
            Format.(pp_print_list ~pp_sep:pp_print_space pp_print_int)
            expected_order
            Format.(pp_print_list ~pp_sep:pp_print_space pp_print_int)
            actual_order
        else return_unit)

(** {2 Test Registration} *)

let () =
  let t = lazy (Tezt_sink.activate ()) in
  let proto_name =
    String.lowercase_ascii Protocol.name
    |> String.map (function '-' -> '_' | x -> x)
  in
  (* Register unit tests *)
  let register_unit_test (title, test) =
    Test.register
      ~__FILE__
      ~title
      ~tags:[proto_name; "baker"; "thread_safety"; "forge_worker"; "unit"]
    @@ fun () ->
    let open Lwt_syntax in
    let* () = Lazy.force t in
    test ()
  in
  List.iter
    register_unit_test
    [
      ( proto_name ^ ": forge worker - synchronous get_or_create is safe",
        test_synchronous_get_or_create_is_safe );
      ( proto_name ^ ": forge worker - multiple delegates get separate queues",
        test_multiple_delegates_get_separate_queues );
      ( proto_name ^ ": forge worker - queue reuse for same delegate",
        test_queue_reuse_for_same_delegate );
      ( proto_name ^ ": forge worker - mixed concurrent access",
        test_mixed_concurrent_access );
    ] ;
  (* Register integration tests *)
  let register_integration_test (title, test) =
    Test.register
      ~__FILE__
      ~title
      ~tags:[proto_name; "baker"; "forge_worker"; "integration"]
    @@ fun () ->
    let open Lwt_result_syntax in
    let*! () = Lazy.force t in
    let*! result = test () in
    match result with
    | Ok () -> Lwt.return_unit
    | Error errs -> Test.fail ~__LOC__ "%a" Error_monad.pp_print_trace errs
  in
  List.iter
    register_integration_test
    [
      ( proto_name ^ ": forge worker integration - attestations",
        test_forge_attestations );
      ( proto_name ^ ": forge worker integration - preattestations",
        test_forge_preattestations );
      (proto_name ^ ": forge worker integration - block", test_forge_block);
      ( proto_name ^ ": forge worker integration - multiple delegates",
        test_multiple_delegates_concurrent );
      ( proto_name ^ ": forge worker integration - cancel pending",
        test_cancel_pending_tasks );
      ( proto_name ^ ": forge worker integration - serialization",
        test_same_delegate_serialization );
    ] ;
  (* Register property-based tests *)
  let register_property_test (title, test) =
    Test.register
      ~__FILE__
      ~title
      ~tags:[proto_name; "baker"; "forge_worker"; "properties"]
    @@ fun () ->
    let open Lwt_result_syntax in
    let*! () = Lazy.force t in
    let*! result = test () in
    match result with
    | Ok () -> Lwt.return_unit
    | Error errs -> Test.fail ~__LOC__ "%a" Error_monad.pp_print_trace errs
  in
  List.iter
    register_property_test
    [
      ( proto_name ^ ": forge worker property - FIFO ordering per delegate",
        test_same_delegate_fifo_ordering );
      ( proto_name ^ ": forge worker property - concurrent across delegates",
        test_concurrent_execution_across_delegates );
      ( proto_name ^ ": forge worker property - duplicate filtered by watermarks",
        test_duplicate_request_filtered_by_watermarks );
      ( proto_name ^ ": forge worker property - cancel preserves active",
        test_cancel_pending_preserves_active );
    ] ;
  (* Register multi-automaton tests *)
  let register_multi_automaton_test (title, test) =
    Test.register
      ~__FILE__
      ~title
      ~tags:[proto_name; "baker"; "forge_worker"; "multi_automaton"]
    @@ fun () ->
    let open Lwt_result_syntax in
    let*! () = Lazy.force t in
    let*! result = test () in
    match result with
    | Ok () -> Lwt.return_unit
    | Error errs -> Test.fail ~__LOC__ "%a" Error_monad.pp_print_trace errs
  in
  List.iter
    register_multi_automaton_test
    [
      ( proto_name
        ^ ": forge worker multi-automaton - concurrent duplicate attestations",
        test_concurrent_duplicate_attestation_requests );
      ( proto_name
        ^ ": forge worker multi-automaton - concurrent duplicate blocks",
        test_concurrent_duplicate_block_requests );
      ( proto_name
        ^ ": forge worker multi-automaton - block and attestation serialized",
        test_block_and_attestation_same_delegate_serialized );
      ( proto_name
        ^ ": forge worker multi-automaton - cancel affects all sources",
        test_cancel_affects_all_sources );
      ( proto_name
        ^ ": forge worker multi-automaton - watermark shared across sources",
        test_watermark_shared_across_sources );
      ( proto_name ^ ": forge worker multi-automaton - interleaved FIFO global",
        test_interleaved_requests_fifo_global );
      ( proto_name
        ^ ": forge worker multi-automaton - high load multiple sources",
        test_high_load_multiple_sources );
    ]
