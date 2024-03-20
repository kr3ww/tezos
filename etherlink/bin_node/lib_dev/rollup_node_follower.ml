(*****************************************************************************)
(*                                                                           *)
(* SPDX-License-Identifier: MIT                                              *)
(* Copyright (c) 2024 Nomadic Labs <contact@nomadic-labs.com>                *)
(*                                                                           *)
(*****************************************************************************)

let read_from_rollup_node path level rollup_node_endpoint =
  let open Rollup_services in
  call_service
    ~base:rollup_node_endpoint
    durable_state_value
    ((), Block_id.Level level)
    {key = path}
    ()

let advertize_blueprints_publisher rollup_node_endpoint finalized_level =
  let open Lwt_result_syntax in
  let* finalized_current_number =
    read_from_rollup_node
      Durable_storage_path.Block.current_number
      finalized_level
      rollup_node_endpoint
  in
  match finalized_current_number with
  | Some bytes ->
      let (Qty evm_block_number) = Ethereum_types.decode_number bytes in
      let* () = Blueprints_publisher.new_l2_head evm_block_number in
      return_unit
  | None -> return_unit

let process_new_block ~rollup_node_endpoint block =
  let open Lwt_result_syntax in
  let finalized_level = Sc_rollup_block.(Int32.(sub block.header.level 2l)) in
  let* () = Delayed_inbox.new_rollup_block finalized_level in
  let* () = Evm_events_follower.new_rollup_block finalized_level in
  let* () =
    advertize_blueprints_publisher rollup_node_endpoint finalized_level
  in
  let* () = Tx_pool.pop_and_inject_transactions_lazy () in
  return_unit

type error += Connection_lost | Connection_timeout

let reconnection_delay = 5.0

let rec connect_to_stream ?(count = 0) ~rollup_node_endpoint () =
  let open Lwt_result_syntax in
  let* () =
    if count = 0 then return_unit
    else
      (* randomized the sleep time to not DoS the rollup node if
         multiple evm node are connected to the same rollup node *)
      let fcount = float_of_int (count - 1) in
      (* Randomized exponential backoff capped to 1.5h: 1.5^count * delay ± 50% *)
      let delay = reconnection_delay *. (1.5 ** fcount) in
      let delay = min delay 3600. in
      let randomization_factor = 0.5 (* 50% *) in
      let delay =
        delay
        +. Random.float (delay *. 2. *. randomization_factor)
        -. (delay *. randomization_factor)
      in
      let*! () = Rollup_node_follower_events.trying_reconnection delay in
      let*! () = Lwt_unix.sleep delay in
      return_unit
  in
  let*! res = Rollup_services.make_streamed_call ~rollup_node_endpoint in
  match res with
  | Ok (stream, close) ->
      let*! () = Rollup_node_follower_events.connection_acquired () in
      return (stream, close)
  | Error _e -> connect_to_stream ~count:(count + 1) ~rollup_node_endpoint ()

let wait_first_valid_level_then_process ~first_rollup_node_known_l1_level
    ~rollup_node_endpoint block =
  let finalized_level = Sc_rollup_block.(Int32.(sub block.header.level 2l)) in
  if first_rollup_node_known_l1_level <= finalized_level then
    process_new_block ~rollup_node_endpoint block
  else Lwt_result_syntax.return_unit

let timeout_factor = 10.

let process_rollup_node_stream ~rollup_node_endpoint ~min_timeout ~init_timeout
    =
  let open Lwt_result_syntax in
  let get_block_or_fail_promise stream timeout =
    let get_promise () =
      let*! res = Lwt_stream.get stream in
      match res with
      | None -> tzfail Connection_lost
      | Some block -> return block
    in
    let timeout_promise timeout =
      let*! () = Lwt_unix.sleep timeout in
      tzfail Connection_timeout
    in
    Lwt.pick [get_promise (); timeout_promise timeout]
  in
  let* first_rollup_node_known_l1_level =
    Rollup_services.latest_known_l1_level rollup_node_endpoint
  in
  let process_new_block block =
    wait_first_valid_level_then_process
      ~first_rollup_node_known_l1_level
      ~rollup_node_endpoint
      block
  in
  let rec loop stream close timeout =
    let start_time = Unix.gettimeofday () in
    let*! res = get_block_or_fail_promise stream timeout in
    match res with
    | Error [Connection_lost] | Error [Connection_timeout] ->
        close () ;
        let* stream, close =
          connect_to_stream ~count:1 ~rollup_node_endpoint ()
        in
        loop stream close timeout
    | Error trace -> fail trace
    | Ok block -> (
        let elapsed = Unix.gettimeofday () -. start_time in
        let new_timeout = elapsed *. timeout_factor in
        let timeout =
          if new_timeout < min_timeout then timeout else new_timeout
        in
        let*! res = protect @@ fun () -> process_new_block block in
        match res with
        | Ok () -> (loop [@ocaml.tailcall]) stream close timeout
        | Error trace -> fail trace)
  in
  let* stream, close = connect_to_stream ~count:1 ~rollup_node_endpoint () in
  loop stream close init_timeout

let start ~rollup_node_endpoint =
  Lwt.async @@ fun () ->
  let open Lwt_syntax in
  let* () = Rollup_node_follower_events.started () in
  let* res =
    process_rollup_node_stream
      ~rollup_node_endpoint
      ~min_timeout:10.
      ~init_timeout:300.
  in
  match res with
  | Ok () -> return_unit
  | Error errs ->
      Lwt.fail_with (Format.asprintf "%a" Error_monad.pp_print_trace errs)
