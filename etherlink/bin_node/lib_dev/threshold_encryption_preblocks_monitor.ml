(*****************************************************************************)
(*                                                                           *)
(* SPDX-License-Identifier: MIT                                              *)
(* Copyright (c) 2024 TriliTech <contact@trili.tech>                         *)
(*                                                                           *)
(*****************************************************************************)

module Connection = struct
  type error += Connection_timeout

  type t = {
    mutable close : unit -> unit;  (** stream closing function *)
    mutable dsn_node_stream : Threshold_encryption_types.preblock Lwt_stream.t;
        (** current rollup node block stream *)
    endpoint : Uri.t;  (** endpoint used to reconnect to the node *)
    push_preblock : Threshold_encryption_types.preblock option -> unit;
  }

  (* TODO: Find a good value for these constants. *)
  let reconnection_delay = 1.0

  let connection_timeout = 1.0

  let sleep_before_reconnection ~first_attempt () =
    let open Lwt_syntax in
    if first_attempt then return_unit
    else
      let* () =
        Threshold_encryption_preblocks_monitor_events.trying_reconnection
          reconnection_delay
      in
      Lwt_unix.sleep reconnection_delay

  (* Keep retrying at regular intervals until the connection is successful.
     This function is similar to [Rollup_node_follower.connect_stream], although
     there are some differences: first, we do not implement exponential
     backoffs. This is because only one EVM node will connect to the dsn
     node, hence overloading the dsn node with connection requests is not an issue.
     Second, we retry the connection if the EVM node timeouts while
     trying to connect to the dsn sequencer. This is to avoid scenarios where
     the connection is left hanging, e.g. because of a firewall preventing
     connecting to the DSN node. *)
  let[@tailrec] connect_to_stream ~first_attempt ~endpoint () =
    let rec go ~first_attempt () =
      let open Lwt_result_syntax in
      let*! () = sleep_before_reconnection ~first_attempt () in
      let connection_promise =
        Threshold_encryption_services.monitor_preblocks
          ~sidecar_endpoint:endpoint
      in
      let timeout_promise () =
        let*! () = Lwt_unix.sleep connection_timeout in
        tzfail Connection_timeout
      in
      let*! res = Lwt.pick [connection_promise (); timeout_promise ()] in
      match res with
      | Ok (dsn_node_stream, close) ->
          let*! () =
            Threshold_encryption_preblocks_monitor_events.connection_acquired ()
          in
          Lwt.return (close, dsn_node_stream)
      | Error err_trace when List.mem ~equal:( = ) Connection_timeout err_trace
        ->
          let*! () =
            Threshold_encryption_preblocks_monitor_events
            .no_preblock_notification
              ()
          in
          (go [@tailcall]) ~first_attempt:false ()
      | Error _e -> (go [@tailcall]) ~first_attempt:false ()
    in
    go ~first_attempt ()

  let connect ~endpoint () =
    let open Lwt_syntax in
    let* close, dsn_node_stream =
      connect_to_stream ~first_attempt:true ~endpoint ()
    in
    let preblocks_stream, push_preblock = Lwt_stream.create () in
    return ({close; dsn_node_stream; endpoint; push_preblock}, preblocks_stream)

  let close_and_retry_connection t () =
    let open Lwt_syntax in
    t.close () ;
    let* close, dsn_node_stream =
      connect_to_stream ~first_attempt:false ~endpoint:t.endpoint ()
    in
    t.close <- close ;
    t.dsn_node_stream <- dsn_node_stream ;
    return_unit

  (* We do not implement a timeout logic here. Timeouts are handled
     at a higher level by the preblock stream monitor. *)
  let get_next_preblock t =
    let open Lwt_syntax in
    let rec go () =
      let* preblock_opt = Lwt_stream.get t.dsn_node_stream in
      match preblock_opt with
      | None ->
          let* () =
            Threshold_encryption_preblocks_monitor_events.connection_lost ()
          in
          let* () = close_and_retry_connection t () in
          (go [@tailcall]) ()
      | Some preblock ->
          (* Check whether the preblock has been applied on top of the
             EVM state. This is needed because of reproposals
             that can happen when a prelbock is late. *)
          let* head_info = Evm_context.head_info () in
          if preblock.current_blueprint_number < head_info.next_blueprint_number
          then
            let* () =
              Threshold_encryption_preblocks_monitor_events
              .received_preblock_at_old_level
                preblock.current_blueprint_number
                head_info.next_blueprint_number
            in
            (go [@tailcall]) ()
          else return @@ t.push_preblock (Some preblock)
    in
    (go [@tailcall]) ()

  let start ~endpoint () =
    let open Lwt_syntax in
    let* t, preblocks_stream = connect ~endpoint () in
    let rec connection_loop () =
      let* () = get_next_preblock t in
      (connection_loop [@tailcall]) ()
    in
    let loop_promise = connection_loop () in
    let shutdown () =
      (* Stop listening for new preblocks, but keep the connection alive. *)
      Lwt.cancel loop_promise ;
      (* Deliver all the preblocks that have been sent by the dsn node *)
      let undelivered_preblocks = Lwt_stream.get_available t.dsn_node_stream in
      (* Now it is safe to close the connection to the Dsn node. *)
      t.close () ;

      (* Finally we push all the undelivered preblocks downstream and we close the preblocks_stream. *)
      List.iter
        (fun preblock -> t.push_preblock @@ Some preblock)
        undelivered_preblocks ;
      t.push_preblock None
    in
    return (t.endpoint, preblocks_stream, shutdown)
end

type event =
  | Proposal_request
  | Received_preblock of Threshold_encryption_types.preblock
  | Dsn_node_timeout of Threshold_encryption_types.dsn_node_timeout

type state = {
  (* TODO: Should the last_proposal_timestamp be stored to disk? *)
  (* TODO: What's the right initial value for this? Should it be an option? *)
  mutable last_proposal_timestamp : Time.Protocol.t;
  time_between_blocks : Evm_node_config.Configuration.time_between_blocks;
  preblocks_stream : Threshold_encryption_types.proposal Lwt_stream.t;
  mutable next_preblock_p : event Lwt.t;
  shutdown : unit -> unit;
  timeout : float;
  endpoint : Uri.t;
}

let should_submit_proposal state =
  match state.time_between_blocks with
  | Nothing -> true
  | Time_between_blocks time_between_blocks ->
      let now = Misc.now () in
      (* We force if the last produced block is older than [time_between_blocks]. *)
      let diff = Time.Protocol.(diff now state.last_proposal_timestamp) in
      diff >= Int64.of_float time_between_blocks

let next_preblock preblocks_stream =
  let open Lwt_syntax in
  let* preblock = Lwt_stream.next preblocks_stream in
  Lwt.return @@ Received_preblock preblock

(* TODO: It might be worth to refactor this event loop as a worker. *)
let loop_on_preblocks_stream preblocks_stream state : unit tzresult Lwt.t =
  let open Lwt_result_syntax in
  let proposal_requests_stream, submit_proposal_request =
    Lwt_stream.create ()
  in
  let next_proposal_request () =
    let*! () = Lwt_stream.next proposal_requests_stream in
    Lwt.return @@ Proposal_request
  in
  let submit_proposal_request () = submit_proposal_request @@ Some () in
  (* When time_between_blocks <> Nothing We need to have at least one event, otherwise the
     preblock_monitor will hang waiting for a preblock. *)
  let timeout () =
    let*! () = Lwt_unix.sleep state.timeout in
    Lwt.return
    @@ Dsn_node_timeout {timeout = state.timeout; endpoint = state.endpoint}
  in
  (match state.time_between_blocks with
  | Nothing -> ()
  | Time_between_blocks _ -> submit_proposal_request ()) ;
  let rec go state =
    let next_proposal_request_p = next_proposal_request () in
    let next_preblock_or_timeout =
      Lwt.pick [state.next_preblock_p; timeout ()]
    in
    let*! next_event =
      Lwt.choose [next_preblock_or_timeout; next_proposal_request_p]
    in
    match next_event with
    | Received_preblock preblock ->
        let () = Lwt.cancel next_proposal_request_p in
        (* Start waiting for the next preblock already *)
        state.next_preblock_p <- next_preblock preblocks_stream ;
        let* n_tx =
          match state.time_between_blocks with
          | Evm_node_config.Configuration.Nothing ->
              let*! _res =
                Threshold_encryption_block_producer.produce_block preblock
              in
              let* () =
                Threshold_encryption_proposals_handler.unlock_next_proposal ()
              in
              return 0
          | Time_between_blocks _ ->
              let* n_tx =
                Threshold_encryption_block_producer.produce_block preblock
              in
              (* TODO: Can we get rid of the lock on the proposal handler?
                 It seems to be used only to prevent races between the event loop
                 and the produceProposal RPC, which is used only in tests. *)
              let* () =
                Threshold_encryption_proposals_handler.unlock_next_proposal ()
              in
              submit_proposal_request () ;
              return n_tx
        in
        if n_tx <> 0 then state.last_proposal_timestamp <- Misc.now () ;
        go state
    | Proposal_request ->
        (* We receive `Proposal_request` events only when
           `state.time_between_blocks <> Nothing`. *)
        let* proposal_submission_outcome =
          let force = should_submit_proposal state in
          (* TODO: Should we add the proposal request only if the queue is empty? *)
          Threshold_encryption_proposals_handler.submit_next_proposal ~force
          @@ Misc.now ()
        in
        (* If no proposal was submitted then either the tx pool was empty, locked,
           or not enough time passed before the last proposal. *)
        let*! () =
          match proposal_submission_outcome with
          | Threshold_encryption_types.(
              ( Tx_pool_is_locked | Proposal_is_early
              | Proposal_submission_failure _ )) ->
              (* The sequencer is not waiting to receive a preblock,
                 but the request to send a proposal failed. It will wait a short
                 period of time before retrying. *)
              (* TODO: Make this value configurable. *)
              let*! () = Lwt_unix.sleep 0.5 in
              Lwt.return @@ submit_proposal_request ()
          | Proposal_handler_is_locked | Proposal_submitted ->
              (* The preblocks monitor is waiting to deliver a preblock
                 received from the dsn node. In this case, there is no need
                 to submit a new proposal. *)
              Lwt.return_unit
        in
        go state
    | Dsn_node_timeout _ ->
        (* Notify no_preblock. If the preblock arrives late, it will be kept in
           the preblocks_stream and will be fetched immediately the next time
           the EVM node will request a preblock after a proposal is submitted to the dns node.
           That proposal might lead to another preblock with the same blueprint
           number to be streamed by the dsn node, but this will be discarded by
           the Connection module middleware.
        *)
        let* () = Tx_pool.clear_popped_transactions () in
        Lwt_result.return @@ submit_proposal_request ()
  in
  go @@ state

let init ~timeout ~sidecar_endpoint ~time_between_blocks =
  let open Lwt_result_syntax in
  let*! endpoint, preblocks_from_sidecar_stream, shutdown_sidecar_connection =
    Connection.start ~endpoint:sidecar_endpoint ()
  in
  let shutdown () =
    (* shut down the connection to the sidecar. *)
    shutdown_sidecar_connection ()
  in
  return
    {
      time_between_blocks;
      last_proposal_timestamp = Misc.now ();
      next_preblock_p = next_preblock preblocks_from_sidecar_stream;
      preblocks_stream = preblocks_from_sidecar_stream;
      shutdown;
      timeout;
      endpoint;
    }

let start state = loop_on_preblocks_stream state.preblocks_stream state

let shutdown state = state.shutdown ()
