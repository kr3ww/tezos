(*****************************************************************************)
(*                                                                           *)
(* SPDX-License-Identifier: MIT                                              *)
(* Copyright (c) 2024 TriliTech <contact@trili.tech>                         *)
(*                                                                           *)
(*****************************************************************************)

type event =
  | Proposal_request
  | Received_preblock of Threshold_encryption_types.preblock

type state = {
  (* TODO: Should the last_proposal_timestamp be stored to disk? *)
  (* TODO: What's the right initial value for this? Should it be an option? *)
  mutable last_proposal_timestamp : Time.Protocol.t;
  time_between_blocks : Evm_node_config.Configuration.time_between_blocks;
  mutable next_preblock_p : event Lwt.t;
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
  (match state.time_between_blocks with
  | Nothing -> ()
  | Time_between_blocks _ -> submit_proposal_request ()) ;
  let rec go state =
    let next_proposal_request_p = next_proposal_request () in
    let*! next_event =
      Lwt.choose [state.next_preblock_p; next_proposal_request_p]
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
          | Threshold_encryption_types.Tx_pool_is_locked | Proposal_is_early ->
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
  in
  go @@ state

let start ~sidecar_endpoint ~time_between_blocks =
  let open Lwt_result_syntax in
  Lwt.async @@ fun () ->
  Misc.unwrap_error_monad @@ fun () ->
  let* preblocks_stream =
    Threshold_encryption_services.monitor_preblocks ~sidecar_endpoint ()
  in
  let state =
    {
      time_between_blocks;
      last_proposal_timestamp = Misc.now ();
      next_preblock_p = next_preblock preblocks_stream;
    }
  in
  loop_on_preblocks_stream preblocks_stream state
