(*****************************************************************************)
(*                                                                           *)
(* SPDX-License-Identifier: MIT                                              *)
(* Copyright (c) 2023 Nomadic Labs <contact@nomadic-labs.com>                *)
(*                                                                           *)
(*****************************************************************************)

let point_of_port port = "127.0.0.1:" ^ Int.to_string port

let make_endpoint port = Endpoint.{host = "127.0.0.1"; scheme = "http"; port}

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
  let iterations = 4 in
  let content_type = "application/octet-stream" (* "application/json" *) in
  let metadata = `Never (* `Always *) in
  let burst_duration = Option.get (Ptime.Span.of_float_s 10.0) in
  let pt_margin_blocks = 10. in
  let rpc_process_port = 8732 in
  let rpc_local_port = 8733 in
  let burst_blocks ~rpc_local ~earliest_block ~oldest_block =
    let endpoint =
      if rpc_local then make_endpoint rpc_local_port
      else make_endpoint rpc_process_port
    in
    let rec loop stop_time level n =
      if Ptime.is_later (Ptime_clock.now ()) ~than:stop_time then return n
      else
        let* rpc_response =
          RPC_core.call_raw
            ~log_request:false
            ~log_response_status:false
            ~log_response_body:false
            ~content_type
            endpoint
            (RPC.get_chain_block ~block:(Int.to_string level) ~metadata ())
        in
        if not (Cohttp.Code.is_success rpc_response.code) then
          Test.fail
            "RPC failed: %s"
            (Cohttp.Code.reason_phrase_of_code rpc_response.code) ;
        let next_level =
          if level <= oldest_block then earliest_block else level - 1
        in
        loop stop_time next_level (n + 1)
    in
    let start_time = Ptime_clock.now () in
    let stop_time = Option.get (Ptime.add_span start_time burst_duration) in
    let* n = loop stop_time earliest_block 0 in
    let duration = Ptime.diff (Ptime_clock.now ()) start_time in
    return (n, duration)
  in
  let rec loop n =
    if n <= 0 then unit
    else (
      Log.info "Iteration %d" n ;
      let rpc_local = n mod 2 = 0 in
      let* oldest_block =
        RPC_core.call
          (make_endpoint rpc_process_port)
          (RPC.get_chain_level_checkpoint ())
      in
      let oldest_block = oldest_block.level in
      let* earliest_block =
        RPC_core.call
          (make_endpoint rpc_process_port)
          (RPC.get_chain_block_helper_current_level ())
      in
      let earliest_block = earliest_block.level in
      Log.debug "First block will be %d" earliest_block ;
      let* local_blocks, local_duration =
        burst_blocks ~rpc_local ~earliest_block ~oldest_block
      in
      Log.info
        "%d blocks has been requested in %a from %s RPC server."
        local_blocks
        Ptime.Span.pp
        local_duration
        (if rpc_local then "local" else "process") ;
      let rpc_local = not rpc_local in
      let* process_blocks, process_duration =
        burst_blocks ~rpc_local ~earliest_block ~oldest_block
      in
      Log.info
        "%d blocks has been requested in %a from %s RPC server."
        process_blocks
        Ptime.Span.pp
        process_duration
        (if rpc_local then "local" else "process") ;
      let local_blocks_with_margin =
        Int.of_float
          (Float.of_int local_blocks *. (1. -. (pt_margin_blocks *. 100.0)))
      in
      if process_blocks < local_blocks_with_margin then
        Test.fail
          "RPC process server has requested less blocks than RPC local server: \
           (process server : %d blocks, local server: %d blocks, margin: %f \
           %%)"
          process_blocks
          local_blocks
          pt_margin_blocks
      else loop (n - 1))
  in
  loop iterations

let register ~executors () = request_blocks_during_fixed_duration ~executors
