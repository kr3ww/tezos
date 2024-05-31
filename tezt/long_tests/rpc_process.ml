(*****************************************************************************)
(*                                                                           *)
(* SPDX-License-Identifier: MIT                                              *)
(* Copyright (c) 2023 Nomadic Labs <contact@nomadic-labs.com>                *)
(*                                                                           *)
(*****************************************************************************)

let point_of_port port = "127.0.0.1:" ^ Int.to_string port

let make_endpoint port = Endpoint.{host = "127.0.0.1"; scheme = "http"; port}

let debug_message = Format.printf "[GABRIEL] %s @."

(* Testing
   -------
   Component: RPC
   Invocation: dune exec tezt/long_tests/main.exe -- --file rpc_process.ml
   Subject: Benchmarking RPC local server and process server and evaluate the
   difference of performances.
*)
let request_blocks_during_fixed_duration ~executors =
  Long_test.register
    ~__FILE__
    ~title:"Request blocks during fixed duration"
    ~tags:["rpc"; "process"; "local_server"]
    ~executors
    ~timeout:(Hours 2)
  @@ fun () ->
  let snapshot_uri = "/Users/gabrielmoise/SNAPSHOTS/mainnet_rolling" in
  (* Preliminary values *)
  let iterations = 4 in
  let concurrency = 16 in
  let content_type = "application/octet-stream" (* "application/json" *) in
  let metadata = `Never (* `Always *) in
  let burst_duration = Option.get (Ptime.Span.of_float_s 10.0) in
  let pt_margin_blocks = 10. in
  let rpc_process_port = Port.fresh () in
  let rpc_local_port = Port.fresh () in
  let metadata_str = function `Never -> "never" | `Always -> "always" in
  Log.info
    "iterations: %d, concurency: %d, content_type: %s, metadata: %s, burst \
     duration: %a"
    iterations
    concurrency
    content_type
    (metadata_str metadata)
    Ptime.Span.pp
    burst_duration ;

  (* [burst_blocks ]*)
  let burst_blocks ~rpc_local ~earliest_block ~oldest_block =
    let level = ref earliest_block in
    let next_level () =
      level := if !level <= oldest_block then earliest_block else !level - 1 ;
      !level
    in
    let endpoint =
      if rpc_local then make_endpoint rpc_local_port
      else make_endpoint rpc_process_port
    in
    let rpc_call level =
      RPC_core.call_raw
        ~log_request:false
        ~log_response_status:false
        ~log_response_body:false
        ~content_type
        endpoint
        (RPC.get_chain_block ~block:(Int.to_string level) ~metadata ())
    in
    let rec rpc_ncall next n promises =
      if n <= 0 then promises
      else rpc_ncall next (n - 1) (rpc_call (next ()) :: promises)
    in
    let rec loop stop_time next n call_promises =
      if Ptime.is_later (Ptime_clock.now ()) ~than:stop_time then return n
      else
        let* () = Lwt.pause () in
        let rpc_responses, remaining_promises =
          List.partition_map
            (fun promise ->
              match Lwt.state promise with
              | Sleep -> Either.Right promise
              | Return rpc_response -> Either.Left rpc_response
              | Fail exn -> raise exn)
            call_promises
        in
        List.iter
          (fun (rpc_response : string RPC_core.response) ->
            if not (Cohttp.Code.is_success rpc_response.code) then
              Test.fail
                "RPC failed: %s"
                (Cohttp.Code.reason_phrase_of_code rpc_response.code))
          rpc_responses ;
        let nrpc_resolved = List.length rpc_responses in
        loop
          stop_time
          next
          (n + nrpc_resolved)
          (rpc_ncall next nrpc_resolved remaining_promises)
    in
    let start_time = Ptime_clock.now () in
    let stop_time = Option.get (Ptime.add_span start_time burst_duration) in
    let* n =
      loop stop_time next_level 0 (rpc_ncall next_level concurrency [])
    in
    let duration = Ptime.diff (Ptime_clock.now ()) start_time in
    return (n, duration)
  in

  (* [get_results] *)
  let rec get_results n local_results process_results =
    if n <= 0 then Lwt.return (local_results, process_results)
    else (
      Log.info "Iteration %d" n ;
      let* oldest_block =
        RPC_core.call
          (make_endpoint rpc_process_port)
          (RPC.get_chain_level_checkpoint ())
      in
      let oldest_block = oldest_block.level - 100 in
      debug_message @@ "Oldest block level " ^ string_of_int oldest_block ;
      let* earliest_block =
        RPC_core.call
          (make_endpoint rpc_process_port)
          (RPC.get_chain_block_helper_current_level ())
      in
      let earliest_block = earliest_block.level in
      debug_message @@ "Earliest block level " ^ string_of_int earliest_block ;
      Log.debug "First block will be %d" earliest_block ;
      let burst rpc_local =
        let* nblocks, duration =
          burst_blocks ~rpc_local ~earliest_block ~oldest_block
        in
        Log.info
          "%d blocks has been requested in %a from %s RPC server."
          nblocks
          Ptime.Span.pp
          duration
          (if rpc_local then "local" else "process") ;
        Lwt.return (nblocks, duration)
      in
      let rpc_local = n mod 2 = 0 in
      let* result1 = burst rpc_local in
      let rpc_local = not rpc_local in
      let* result2 = burst rpc_local in
      let (local_nblocks, local_duration), (process_nblocks, process_duration) =
        if rpc_local then (result2, result1) else (result1, result2)
      in
      let local_results = (local_nblocks, local_duration) :: local_results in
      let process_results =
        (process_nblocks, process_duration) :: process_results
      in
      let local_blocks_with_margin =
        Int.of_float
          (Float.of_int local_nblocks *. (1. -. (pt_margin_blocks *. 100.0)))
      in
      if process_nblocks < local_blocks_with_margin then
        Test.fail
          "RPC process server has requested less blocks than RPC local server: \
           (process server : %d blocks, local server: %d blocks, margin: %f \
           %%)"
          process_nblocks
          local_nblocks
          pt_margin_blocks
      else get_results (n - 1) local_results process_results)
  in

  (* Node configuration *)
  let node = Node.create ~rpc_port:rpc_process_port [] in
  let* () = Node.snapshot_import ~no_check:true node snapshot_uri in
  let* () = Node.identity_generate node in
  let* () = Node.config_init node [] in
  let* () =
    Node.run
      node
      [RPC_additional_addr_external (sf "localhost:%d" rpc_local_port)]
  in
  let* () = Node.wait_for_ready node in

  (* Scenario call *)
  let* local_results, process_results = get_results iterations [] [] in

  (* Statistics gathering and manipulation *)
  let diffs =
    List.map2
      (fun (local_nblocks, _) (process_nblocks, _) ->
        local_nblocks - process_nblocks)
      local_results
      process_results
  in
  let sum_diff = List.fold_left Int.add 0 diffs in
  let nb_blocku_ref =
    List.fold_left (fun a (x, _) -> Int.add a x) 0 local_results
  in
  Log.info
    "local RPC server requested %d more blocks than process RPC server in \
     average (%d %%)"
    (sum_diff / iterations)
    (Int.of_float (Float.of_int sum_diff /. Float.of_int nb_blocku_ref *. 100.)) ;
  unit

let get_progress_after_bootstrapping ~executors =
  Long_test.register
    ~__FILE__
    ~title:"Check progress made by node during bootstrapping"
    ~tags:["get"; "node"; "progress"]
    ~executors
    ~timeout:(Hours 2)
  @@ fun () ->
  (* Snapshot where the node can start its bootstrap process from *)
  let snapshot_uri = "/Users/gabrielmoise/SNAPSHOTS/mainnet_rolling" in

  (* Create RPC port *)
  (* let rpc_port = Port.fresh () in
     Log.info "RPC_port: %d" rpc_port ;

     let rpc_argument : Node.argument =
       RPC_additional_addr (point_of_port rpc_port)
     in *)

  (* let rpc_argument : Node.argument =
       RPC_additional_addr_external (sf "localhost:%d" rpc_port)
     in *)

  (* Create the node *)
  let node = Node.create [Network "mainnet"] in
  Log.info "Node created" ;

  (* Configure node *)
  let* () = Node.config_init node [] in
  Log.info "Node configured" ;

  (* Generate identity *)
  let* () = Node.identity_generate node in
  Log.info "Generated identity" ;

  (* Do the snapshot import *)
  let* () = Node.snapshot_import ~no_check:true node snapshot_uri in
  Log.info "Snapshot imported" ;

  (* Start the bootstrapping process *)
  Log.info "Start bootstrapping..." ;
  let timeout = 180. in
  let* () =
    Lwt.catch
      (fun () ->
        Lwt.pick
          [
            (Log.info "Start node..." ;
             let* () =
               Node.run ~event_level:`Debug ~event_sections_levels:[] node []
             in
             () ;
             Lwt_unix.timeout timeout);
          ])
      (function
        | Lwt_unix.Timeout ->
            Log.info "Stopped after %f seconds" timeout ;
            Log.info "Terminate node" ;
            let* () = Node.terminate node in
            return ()
        | e -> raise e)
  in

  let timeout = 30. in
  (* Getting progress made *)
  Log.info "Obtaining progress..." ;
  Lwt.catch
    (fun () ->
      Lwt.pick
        [
          (Log.info "Start node again with no connections..." ;
           let* () =
             Node.run
               ~event_level:`Debug
               node
               [Connections 0; Synchronisation_threshold 0]
           in
           Log.info "Waiting for the node to get ready" ;
           let* () = Node.wait_for_ready node in
           Log.info "Getting head..." ;
           let* (level : RPC.level) =
             Log.info "Node port: %d" (Node.rpc_port node) ;
             RPC_core.call
               (make_endpoint @@ Node.rpc_port node)
               (RPC.get_chain_block_helper_current_level ())
           in
           Log.info "Current level : %d" level.level ;
           Lwt_unix.timeout timeout);
        ])
    (function
      | Lwt_unix.Timeout ->
          Log.info "Stopped again after %f seconds" timeout ;
          return ()
      | e -> raise e)

let register ~executors () = get_progress_after_bootstrapping ~executors
