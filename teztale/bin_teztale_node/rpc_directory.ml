(*****************************************************************************)
(*                                                                           *)
(* SPDX-License-Identifier: MIT                                              *)
(* SPDX-FileCopyrightText: 2026 Nomadic Labs <contact@nomadic-labs.com>      *)
(*                                                                           *)
(*****************************************************************************)

(** The locally-served slice of the node RPC directory: the monitor streams
    the teztale archiver subscribes to, answered from the in-memory P2P view
    with local reception timing.  Registered against the real
    {!Monitor_services.S} service values, so encodings match a real node by
    construction.  Everything not registered here falls through to the
    upstream proxy. *)

(* A head is considered "recent enough" to declare the node bootstrapped when
   its timestamp is within this many seconds of now.  Generous so it triggers
   quickly on any network once we are following the live head. *)
let bootstrapped_threshold_s = 600L

let is_recent header =
  let ts = Time.Protocol.to_seconds header.Block_header.shell.timestamp in
  let now = Int64.of_float (Unix.time ()) in
  Int64.sub now ts < bootstrapped_threshold_s

let build (state : State.t) : unit Tezos_rpc.Directory.t =
  let dir = ref Tezos_rpc.Directory.empty in
  let gen_register0 s f =
    dir := Tezos_rpc.Directory.gen_register !dir s (fun () p q -> f p q)
  in
  let gen_register1 s f =
    dir := Tezos_rpc.Directory.gen_register !dir s (fun ((), a) p q -> f a p q)
  in
  (* GET /monitor/{validated,applied}_blocks.

     This node observes blocks on the P2P network; it does NOT validate or
     apply them.  The archiver stamps the instant it receives an item from
     these streams into teztale's [validation_timestamp] / [application_
     timestamp] columns — so emitting here would record a validation/
     application time for work this node never performed, i.e. false data.

     We therefore register both streams but never emit on them, truthfully
     reporting "no blocks were validated/applied here".  (Leaving them
     unregistered is not an option: they would fall through to the upstream
     proxy, which is just as false — upstream's events stamped with our local
     reception time and attributed to this source.)

     Consequence: the archiver records no block-reception rows from this
     node.  Block existence / baker / round remain available to any consumer
     via the proxied by-hash/-level block RPCs. *)
  let never_emitting () =
    let never, _ = Lwt.wait () in
    let next () = never in
    let shutdown () = () in
    Tezos_rpc.Answer.return_stream {next; shutdown}
  in
  gen_register0 Monitor_services.S.validated_blocks (fun _q () ->
      never_emitting ()) ;
  gen_register0 Monitor_services.S.applied_blocks (fun _q () ->
      never_emitting ()) ;
  (* GET /monitor/received_blocks/<chain> : stream the hash of every block we
     observe on the network.  This is an honest "seen on the network" signal —
     no validation or application is implied — and the archiver records the
     corresponding blocks with no validation/application timestamp. *)
  gen_register1 Monitor_services.S.received_blocks (fun _chain () () ->
      let stream, stopper = State.new_received_block_watcher state in
      let next () = Lwt_stream.get stream in
      let shutdown () = Lwt_watcher.shutdown stopper in
      Tezos_rpc.Answer.return_stream {next; shutdown}) ;
  (* GET /chains/<chain>/blocks/<hash>/header/shell : serve the shell header of
     a block we have received over P2P, from our in-memory cache.  This is what
     the archiver fetches for each block announced on [received_blocks]; serving
     it locally avoids a race where an upstream node has not yet received the
     freshly-announced block (it would answer "Did not find service").  For any
     block we do not have cached we raise [Not_found], which the callback then
     forwards to the upstream proxy. *)
  let block_dir =
    let d =
      Tezos_rpc.Directory.register
        Tezos_rpc.Directory.empty
        Block_services.Empty.S.Header.shell_header
        (fun (((), _chain), block) () () ->
          match block with
          | `Hash (hash, 0) -> (
              match State.find_header state hash with
              | Some header ->
                  Lwt_result_syntax.return header.Block_header.shell
              | None -> Lwt.fail Not_found)
          | _ -> Lwt.fail Not_found)
    in
    (* GET /chains/<chain>/blocks/<hash>/protocols : the archiver fetches this
       for each new head to pick the attestation recorder.  The head is fresh,
       so an upstream node may not have it yet (it would answer "Did not find
       service").  We answer for blocks we have observed using the protocol
       detected from the upstream at startup — the same one the mempool decoder
       uses — reporting it as both current and next protocol.  (This is wrong
       only across a protocol migration, the case the startup detection already
       does not handle; restart re-detects.)  Uncached blocks fall through to
       the proxy. *)
    Tezos_rpc.Directory.register
      d
      Block_services.Empty.S.protocols
      (fun (((), _chain), block) () () ->
        match (block, State.protocol state) with
        | `Hash (hash, 0), Some protocol
          when State.find_header state hash <> None ->
            Lwt_result_syntax.return
              {
                Block_services.current_protocol = protocol;
                next_protocol = protocol;
              }
        | _ -> Lwt.fail Not_found)
  in
  (* Mount [block_dir] under /chains/<chain>/blocks/<block>. *)
  dir :=
    Tezos_rpc.Directory.merge
      !dir
      (Tezos_rpc.Directory.prefix
         Block_services.chain_path
         (Tezos_rpc.Directory.prefix Block_services.path block_dir)) ;
  (* GET /monitor/heads/<chain> : stream every new head we observe, starting
     with the current one.  Query filters (protocols/next_protocols) are
     ignored — the archiver passes none. *)
  gen_register1 Monitor_services.S.heads (fun _chain _q () ->
      let stream, stopper = State.new_head_watcher state in
      let first = ref (State.current_head state) in
      let next () =
        match !first with
        | Some _ as hd ->
            first := None ;
            Lwt.return hd
        | None -> Lwt_stream.get stream
      in
      let shutdown () = Lwt_watcher.shutdown stopper in
      Tezos_rpc.Answer.return_stream {next; shutdown}) ;
  (* GET /monitor/bootstrapped : emit (hash, timestamp) for heads and end the
     stream once we have seen a recent head — at which point the client
     ([Client_confirmations.wait_for_bootstrapped]) considers us bootstrapped. *)
  gen_register0 Monitor_services.S.bootstrapped (fun () () ->
      let stream, stopper = State.new_head_watcher state in
      let started = ref false in
      let finished = ref false in
      let to_event (hash, header) =
        (hash, header.Block_header.shell.Block_header.timestamp)
      in
      let next () =
        let open Lwt_syntax in
        if !finished then Lwt.return_none
        else
          let* head =
            if !started then Lwt_stream.get stream
            else (
              started := true ;
              match State.current_head state with
              | Some _ as hd -> Lwt.return hd
              | None -> Lwt_stream.get stream)
          in
          match head with
          | None -> Lwt.return_none
          | Some ((_, header) as hd) ->
              if is_recent header then finished := true ;
              Lwt.return_some (to_event hd)
      in
      let shutdown () = Lwt_watcher.shutdown stopper in
      Tezos_rpc.Answer.return_stream {next; shutdown}) ;
  !dir
