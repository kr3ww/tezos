(*****************************************************************************)
(*                                                                           *)
(* SPDX-License-Identifier: MIT                                              *)
(* Copyright (c) 2024 Nomadic Labs <contact@nomadic-labs.com>                *)
(*                                                                           *)
(*****************************************************************************)

open Ethereum_types

type handler =
  quantity ->
  Blueprint_types.with_events ->
  [`Check_for_reorg of quantity | `Continue] tzresult Lwt.t

type parameters = {
  on_new_blueprint : handler;
  time_between_blocks : Configuration.time_between_blocks;
  evm_node_endpoint : Uri.t;
  ping_tx_pool : bool;
}

type syncing_info = {mutable status : Subscription.sync_status}

type error += Timeout

let timeout_from_tbb = function
  | Configuration.Nothing ->
      let p, _ = Lwt.task () in
      p
  | Time_between_blocks tbb ->
      let open Lwt_result_syntax in
      let*! _ = Lwt_unix.sleep (tbb +. 1.) in
      tzfail Timeout

(* Initial syncing information, used for eth_subscribe("syncing"). *)
let syncing_info =
  let zero = Qty Z.zero in
  {
    status =
      Subscription.
        {
          startingBlock = zero;
          currentBlock = zero;
          highestBlock = zero;
          pulledStates = zero;
          knownStates = zero;
        };
  }

let sync_watcher = Lwt_watcher.create_input ()

let quantity_equal (Qty x) (Qty y) = Z.equal x y

let quantity_sub_n (Qty x) (Qty y) = Qty Z.(sub x y |> max zero)

let quantity_succ (Qty x) = Qty Z.(succ x)

let quantity_pred_n (Qty x) = Qty Z.(pred x |> max zero)

let equal_status (x : Subscription.sync_status) (y : Subscription.sync_status) =
  let ( = ) = quantity_equal in
  x.highestBlock = y.highestBlock
  && x.currentBlock = y.currentBlock
  && x.startingBlock = y.startingBlock
  && x.pulledStates = y.pulledStates
  && x.knownStates = y.knownStates

let sync_output_of_status (status : Subscription.sync_status) =
  Subscription.Syncing
    (if
       quantity_equal
         syncing_info.status.currentBlock
         syncing_info.status.highestBlock
     then Subscription.Synced
     else Subscription.Syncing status)

let get_sync () = sync_output_of_status syncing_info.status

let update_sync ?currentBlock ?highestBlock ?pulledStates () =
  let status = syncing_info.status in
  let was_synced = quantity_equal status.currentBlock status.highestBlock in
  let currentBlock = Option.value currentBlock ~default:status.currentBlock in
  let highestBlock = Option.value highestBlock ~default:status.highestBlock in
  let knownStates = quantity_sub_n highestBlock currentBlock in
  let is_synced = quantity_equal currentBlock highestBlock in
  let startingBlock =
    if is_synced || was_synced then currentBlock else status.startingBlock
  in
  let pulledStates =
    if is_synced then Qty Z.zero
    else Option.value pulledStates ~default:status.pulledStates
  in
  let new_status =
    Subscription.
      {startingBlock; currentBlock; highestBlock; pulledStates; knownStates}
  in
  syncing_info.status <- new_status ;
  if not (equal_status new_status status) then
    Lwt_watcher.notify sync_watcher (sync_output_of_status new_status)

let update_sync_new_blueprint highestBlock =
  let status = syncing_info.status in
  let pulledStates = quantity_succ status.pulledStates in
  update_sync ~highestBlock ~pulledStates ()

let update_sync_handled_blueprint currentBlock = update_sync ~currentBlock ()

let update_sync_get_blueprint () =
  let status = syncing_info.status in
  let pulledStates = quantity_succ status.pulledStates in
  update_sync ~pulledStates ()

let update_sync_catchup ~continue ~next_blueprint_number ~remote_head =
  let status = syncing_info.status in
  let currentBlock = quantity_pred_n next_blueprint_number in
  let pulledStates = if continue then status.pulledStates else Qty Z.zero in
  update_sync ~currentBlock ~highestBlock:remote_head ~pulledStates ()

let notify_new_blueprints
    (blueprints_stream : Blueprint_types.with_events Lwt_stream.t) =
  let heads_stream = Lwt_stream.clone blueprints_stream in
  let heads = Lwt_stream.get_available heads_stream in
  let first = List.hd heads in
  let last = List.last_opt heads in
  (match (first, last) with
  | None, _ | _, None -> ()
  | Some first, Some last ->
      let startingBlock = quantity_pred_n first.blueprint.number in
      let pulledStates = quantity_sub_n last.blueprint.number startingBlock in
      update_sync ~highestBlock:last.blueprint.number ~pulledStates ()) ;
  Lwt_stream.iter
    (fun (blueprint : Blueprint_types.with_events) ->
      update_sync_new_blueprint blueprint.blueprint.number)
    heads_stream

let time_since_less t now max = Ptime.Span.compare (Ptime.diff now t) max < 0

let remote_check_period = Ptime.Span.of_int_s 10

let local_head_too_old ?remote_head ~evm_node_endpoint
    (Qty next_blueprint_number) =
  let open Lwt_result_syntax in
  let open Rpc_encodings in
  let is_too_old ~remote ~next = Z.Compare.(next <= remote) in
  let now = Time.System.now () in
  let* remote_head, last_remote_check =
    match remote_head with
    | Some (Qty remote_head, last_remote_check)
    (* If we are still behind the remote head, no need to fetch it again, we
       already know we have some work to do. On the other hand, if it appears
       that we have finally caught-up, we ctually don’t know how much time it
       took us. Worst-case scenario, the remote EVM node can now dozens of
       thousands of blocks or more. It is safer to call `eth_blockNumber` one
       last time in that case. *)
      when is_too_old ~remote:remote_head ~next:next_blueprint_number
           && time_since_less last_remote_check now remote_check_period ->
        return (remote_head, last_remote_check)
    | None | Some _ ->
        (* See {Note keep_alive} *)
        let* (Qty remote_head) =
          Batch.call
            (module Block_number)
            ~keep_alive:true
            ~evm_node_endpoint
            ()
        in
        return (remote_head, now)
  in
  return
    ( is_too_old ~remote:remote_head ~next:next_blueprint_number,
      Qty remote_head,
      last_remote_check )

let[@tailrec] rec catchup ?remote_head ~next_blueprint_number ~first_connection
    ?(continue = false) params =
  let open Lwt_result_syntax in
  Metrics.start_bootstrapping () ;
  let* local_head_too_old, remote_head, last_remote_check =
    local_head_too_old
      ?remote_head
      ~evm_node_endpoint:params.evm_node_endpoint
      next_blueprint_number
  in
  update_sync_catchup ~continue ~next_blueprint_number ~remote_head ;
  if local_head_too_old then (
    let* blueprint =
      (* See {Note keep_alive} *)
      Evm_services.get_blueprint
        ~keep_alive:true
        ~evm_node_endpoint:params.evm_node_endpoint
        next_blueprint_number
    in
    update_sync_get_blueprint () ;
    let* r = params.on_new_blueprint next_blueprint_number blueprint in
    match r with
    | `Continue ->
        (catchup [@tailcall])
          ~next_blueprint_number:(quantity_succ next_blueprint_number)
          ~remote_head:(remote_head, last_remote_check)
          ~first_connection
          ~continue:true
          params
    | `Check_for_reorg level ->
        (catchup [@tailcall])
          ~next_blueprint_number:level
          ~first_connection
          ~continue:true
          params)
  else
    let* () =
      when_ (not first_connection) @@ fun () ->
      let delay = Random.float 2. in
      let*! () =
        Events.retrying_connect ~endpoint:params.evm_node_endpoint ~delay
      in
      let*! () = Lwt_unix.sleep delay in
      return_unit
    in
    let*! call_result =
      Evm_services.monitor_blueprints
        ~evm_node_endpoint:params.evm_node_endpoint
        next_blueprint_number
    in

    match call_result with
    | Ok blueprints_stream ->
        let notifier_thread = notify_new_blueprints blueprints_stream in
        (stream_loop [@tailcall])
          next_blueprint_number
          params
          blueprints_stream
          notifier_thread
    | Error _ ->
        (catchup [@tailcall])
          ~next_blueprint_number
          ~first_connection:false
          params

and[@tailrec] stream_loop (Qty next_blueprint_number) params stream
    notifier_thread =
  let open Lwt_result_syntax in
  Metrics.stop_bootstrapping () ;
  let*! candidate =
    Lwt.pick
      [
        (let*! res = Lwt_stream.get stream in
         return res);
        timeout_from_tbb params.time_between_blocks;
      ]
  in
  match candidate with
  | Ok (Some blueprint) -> (
      let* r = params.on_new_blueprint (Qty next_blueprint_number) blueprint in
      let* () =
        when_ params.ping_tx_pool @@ fun () ->
        Tx_pool.pop_and_inject_transactions ()
      in
      match r with
      | `Continue ->
          (stream_loop [@tailcall])
            (Qty (Z.succ next_blueprint_number))
            params
            stream
            notifier_thread
      | `Check_for_reorg level ->
          Lwt.cancel notifier_thread ;
          (catchup [@tailcall])
            ~next_blueprint_number:level
            ~first_connection:false
            params)
  | Ok None | Error [Timeout] ->
      Lwt.cancel notifier_thread ;
      (catchup [@tailcall])
        ~next_blueprint_number:(Qty next_blueprint_number)
        ~first_connection:false
        params
  | Error err -> fail err

let start ?(ping_tx_pool = true) ~time_between_blocks ~evm_node_endpoint
    ~next_blueprint_number on_new_blueprint =
  let on_new_blueprint number blueprint =
    let open Lwt_syntax in
    let+ res = on_new_blueprint number blueprint in
    Result.iter (fun _ -> update_sync_handled_blueprint number) res ;
    res
  in
  catchup
    ~next_blueprint_number
    ~first_connection:true
    {time_between_blocks; evm_node_endpoint; on_new_blueprint; ping_tx_pool}

(* {Note keep_alive}

   The observer is designed to be resilent to downtime from its EVM node
   endpoint. It would not make sense to break this logic here, so we force
   [keep_alive] to true. *)
