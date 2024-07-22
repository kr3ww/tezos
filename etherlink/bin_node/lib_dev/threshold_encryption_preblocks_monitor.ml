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
      | Error _e -> (go [@tailcall]) ~first_attempt:false ()
    in
    (go [@tailcall]) ~first_attempt ()

  let connect ~endpoint () =
    let open Lwt_syntax in
    let* close, dsn_node_stream =
      connect_to_stream ~first_attempt:true ~endpoint ()
    in
    let preblocks_stream, push_preblock = Lwt_stream.create () in
    return ({close; dsn_node_stream; endpoint; push_preblock}, preblocks_stream)

  let retry_connection t () =
    let open Lwt_syntax in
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
          let* () = retry_connection t () in
          (go [@tailcall]) ()
      | Some preblock ->
          (* Check whether the preblock has been applied on top of the
             EVM state. This is needed because of reproposals
             that can happen when a preblock is late. *)
          let* head_info = Evm_context.head_info () in
          if preblock.current_blueprint_number < head_info.next_blueprint_number
          then
            let* () =
              Threshold_encryption_preblocks_monitor_events
              .received_preblock_at_old_level
                preblock.current_blueprint_number
                head_info.next_blueprint_number
            in
            go ()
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
      let* () = Threshold_encryption_preblocks_monitor_events.shutdown () in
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
      return @@ t.push_preblock None
    in
    return (preblocks_stream, shutdown)
end

let rec wait_until_proposal_submitted () =
  let open Lwt_result_syntax in
  let*! proposal_submission_outcome =
    Threshold_encryption_proposals_handler.submit_next_proposal @@ Misc.now ()
  in
  (* If no proposal was submitted then either the tx pool was locked,
     not enough time passed before the last proposal and the candidate proposal
     was empty, the proposal handler is locked, or the proposal submission failed
     either because of a timeout or because the DSN node is down. *)
  match proposal_submission_outcome with
  | Ok (Threshold_encryption_types.Tx_pool_is_locked | Proposal_is_early) ->
      (* The sequencer is not waiting to receive a preblock,
         but the request to send a proposal failed. It will wait a short
         period of time before retrying. *)
      let*! () = Lwt_unix.sleep 0.5 in
      wait_until_proposal_submitted ()
  | Ok Proposal_submitted ->
      (* The preblocks monitor is waiting to deliver a preblock
         received from the dsn node. In this case, there is no need
         to submit a new proposal. *)
      return_unit
  | Error
      [Threshold_encryption_proposals_handler.Dsn_node_timeout (duration, _)] ->
      (* Notify no_preblock. If the preblock arrives late, it will be kept in
         the preblocks_stream and will be fetched immediately the next time
         the EVM node will request a preblock after a proposal is submitted to
         the dsn node. That proposal might lead to another preblock with the
         same blueprint number to be streamed by the dsn node, but this will
         be discarded by the Connection module middleware. *)
      let*! () =
        Threshold_encryption_preblocks_monitor_events
        .timeout_while_waiting_for_preblock
          duration
      in
      let*! () =
        Threshold_encryption_preblocks_monitor_events.no_preblock_notification
          ()
      in
      wait_until_proposal_submitted ()
  | Error e when List.mem ~equal:( = ) Rollup_services.Lost_connection e ->
      (* DSN node failure *)
      let*! () =
        Threshold_encryption_preblocks_monitor_events.connection_lost ()
      in
      let*! () =
        Threshold_encryption_preblocks_monitor_events.no_preblock_notification
          ()
      in
      let*! () = Lwt_unix.sleep 0.5 in
      wait_until_proposal_submitted ()
  | Error _ ->
      (* Failure to retrieve the EVM context *)
      let*! () = Lwt_unix.sleep 0.5 in
      wait_until_proposal_submitted ()

type event =
  | Received_preblock of Threshold_encryption_types.preblock
  | Timeout of (float * Uri.t)

let next_preblock preblocks_stream =
  let open Lwt_syntax in
  let* preblock = Lwt_stream.next preblocks_stream in
  Lwt.return @@ Received_preblock preblock

let loop_on_preblocks_stream ~timeout ~sidecar_endpoint preblocks_stream
    time_between_blocks =
  let open Lwt_result_syntax in
  let[@tailrec] rec go () =
    let timeout_event () =
      let*! () = Lwt_unix.sleep timeout in
      Lwt.return @@ Timeout (timeout, sidecar_endpoint)
    in
    let*! next_event =
      Lwt.pick [next_preblock preblocks_stream; timeout_event ()]
    in
    match next_event with
    | Received_preblock preblock ->
        let*! () =
          Threshold_encryption_preblocks_monitor_events.received_preblock
            Threshold_encryption_types.(preblock.current_blueprint_number)
        in
        let* () =
          match time_between_blocks with
          | Evm_node_config.Configuration.Nothing ->
              (* [time_between_blocks = Nothing] is set for tests only.
                 Some tests trigger invalid blueprints on purpose so we
                 ignore errors during block production here. *)
              let*! _res =
                Threshold_encryption_block_producer.produce_block preblock
              in
              Threshold_encryption_proposals_handler.unlock_next_proposal ()
          | Time_between_blocks _ ->
              let* _n_tx =
                Threshold_encryption_block_producer.produce_block preblock
              in
              let* () =
                Threshold_encryption_proposals_handler.unlock_next_proposal ()
              in
              wait_until_proposal_submitted ()
        in
        (go [@tailcall]) ()
    | Timeout _ ->
        let* () =
          Threshold_encryption_proposals_handler.unlock_next_proposal ()
        in
        let* () = wait_until_proposal_submitted () in
        (go [@tailcall]) ()
  in
  (go [@tailcall]) ()

type t = {
  timeout : float;
  time_between_blocks : Configuration.time_between_blocks;
  sidecar_endpoint : Uri.t;
  preblocks_stream : Threshold_encryption_types.proposal Lwt_stream.t;
  shutdown_sidecar_connection : unit -> unit Lwt.t;
}

let init ~timeout ~sidecar_endpoint ~time_between_blocks =
  let open Lwt_result_syntax in
  let*! () = Threshold_encryption_preblocks_monitor_events.started () in
  let*! preblocks_stream, shutdown_sidecar_connection =
    Connection.start ~endpoint:sidecar_endpoint ()
  in
  return
    {
      timeout;
      time_between_blocks;
      sidecar_endpoint;
      preblocks_stream;
      shutdown_sidecar_connection;
    }

let start {timeout; time_between_blocks; sidecar_endpoint; preblocks_stream; _}
    =
  let open Lwt_result_syntax in
  (* When [time_between_blocks <> Nothing], we must make sure that we
     send a first proposal to the dsn node, otherwise the latter will not
     produce a preblock and the preblocks monitor will hang waiting for it. *)
  let* () =
    match time_between_blocks with
    | Configuration.Nothing -> return_unit
    | Time_between_blocks _ -> wait_until_proposal_submitted ()
  in
  loop_on_preblocks_stream
    ~timeout
    ~sidecar_endpoint
    preblocks_stream
    time_between_blocks

let shutdown t = t.shutdown_sidecar_connection ()
