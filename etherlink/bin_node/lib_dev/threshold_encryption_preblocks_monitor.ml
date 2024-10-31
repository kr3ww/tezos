(*****************************************************************************)
(*                                                                           *)
(* SPDX-License-Identifier: MIT                                              *)
(* Copyright (c) 2024 TriliTech <contact@trili.tech>                         *)
(*                                                                           *)
(*****************************************************************************)

let rec wait_until_proposal_submitted () =
  let open Lwt_result_syntax in
  let now = Sys.time () in
  let* proposal_submission_outcome =
    Threshold_encryption_proposals_handler.submit_next_proposal @@ Misc.now ()
  in
  (* If no proposal was submitted then either the tx pool was locked,
     not enough time passed before the last proposal and the candidate proposal
     was empty, or the proposal handler is locked. *)
  match proposal_submission_outcome with
  | Threshold_encryption_types.Tx_pool_is_locked  ->
      (* The sequencer is not waiting to receive a preblock,
         but the request to send a proposal failed. It will wait a short
         period of time before retrying. *)
      let*! () = Lwt_io.printf "Tx_pool_is_locked\n@." in
      let*! () = Lwt_unix.sleep 0.5 in
      wait_until_proposal_submitted ()
  | Threshold_encryption_types.Proposal_is_early ->
      (* The sequencer is not waiting to receive a preblock,
         but the request to send a proposal failed. It will wait a short
         period of time before retrying. *)
      let*! () = Lwt_io.printf "Proposal_is_early\n@." in
      let*! () = Lwt_unix.sleep 0.5 in
      wait_until_proposal_submitted ()
  | Proposal_submitted ->
      (* The preblocks monitor is waiting to deliver a preblock
         received from the dsn node. In this case, there is no need
         to submit a new proposal. *)
      let*! () = Lwt_io.printf "Submitted %f\n@." (Sys.time () -. now) in
      return_unit

let loop_on_preblocks_stream preblocks_stream time_between_blocks =
  let open Lwt_result_syntax in
  let time = ref 0. in
  let[@tailrec] rec go () =
    (*let*! () = Lwt_io.printf "waiting for preblock" in*)
    let*! () =
      Lwt_io.printf
        "%f secs elapsed since unlock_next_proposal before stream.next\n"
        (Unix.gettimeofday () -. !time)
    in
    let now = Unix.gettimeofday () in
    let*! (preblock : Threshold_encryption_types.proposal) =
      Lwt_stream.next preblocks_stream
    in
    let*! () =
      Lwt_io.printf "%f secs preblock.next\n" (Unix.gettimeofday () -. now)
    in
    let*! () =
      Lwt_io.printf
        "%f secs elapsed since unlock_next_proposal after stream.next\n"
        (Unix.gettimeofday () -. !time)
    in
    (*let*! () =
        Lwt_io.printf
          "got preblock with %d txs\n"
          (List.length preblock.transactions)
      in
      let*! () =
        Tezos_base.TzPervasives.List.iter_s
          (fun tx ->
            Lwt_io.printf
              "Got tx %s \n@."
              (Hex.show @@ Hex.of_string
              @@ Threshold_encryption_types.Transaction.to_string tx))
          preblock.transactions
      in
      let*! () = Lwt_io.printf "\n" in*)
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
          let*! () =
            Lwt_io.printf "%f secs TBB\n" (Unix.gettimeofday () -. !time)
          in
          time := Unix.gettimeofday () ;
          let*! () =
            Lwt_io.printf
              "produced block with %d proposal = %s\n@."
              _n_tx
              (Format.asprintf
                 "%a"
                 Data_encoding.Json.pp
                 (Data_encoding.Json.construct
                    Threshold_encryption_types.preblock_encoding
                    preblock))
          in

          let* () =
            Threshold_encryption_proposals_handler.unlock_next_proposal ()
          in

          let now = Unix.gettimeofday () in

          let* () = wait_until_proposal_submitted () in
          let*! () =
            Lwt_io.printf
              "%f secs Wait until proposal submitted\n"
              (Unix.gettimeofday () -. now)
          in
          return_unit
    in
    (go [@tailcall]) ()
  in
  go ()

let start ~sidecar_endpoint ~time_between_blocks =
  let open Lwt_result_syntax in
  let*! () = Threshold_encryption_preblocks_monitor_events.started () in
  let* preblocks_stream =
    Threshold_encryption_services.monitor_preblocks ~sidecar_endpoint ()
  in
  (* When [time_between_blocks <> Nothing], we must make sure that we
     send a first proposal to the dsn node, otherwise the latter will not
     produce a preblock and the preblocks monitor will hang waiting for it. *)
  let* () =
    match time_between_blocks with
    | Configuration.Nothing -> return_unit
    | Time_between_blocks _ -> wait_until_proposal_submitted ()
  in
  loop_on_preblocks_stream preblocks_stream time_between_blocks
