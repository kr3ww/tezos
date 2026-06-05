(*****************************************************************************)
(*                                                                           *)
(* SPDX-License-Identifier: MIT                                              *)
(* SPDX-FileCopyrightText: 2026 Nomadic Labs <contact@nomadic-labs.com>      *)
(*                                                                           *)
(*****************************************************************************)

(** Per-protocol in-memory mempool monitor.

    A real node serves [GET /chains/<chain>/mempool/monitor_operations] from
    its prevalidator.  This binary has no prevalidator, but it does receive the
    raw operations over the P2P network.  {!Make} builds, for one protocol, a
    view that decodes those raw operations into the protocol's typed operation
    and streams them on the very service value the archiver subscribes to — so
    the path, query and encoding match a real node by construction.

    The reception time the archiver records is its own clock at the moment it
    reads each item from the stream (it does not trust any node-supplied
    timestamp), so our only obligation is to push each operation onto the
    stream as soon as its bytes arrive on the wire.  Nothing is fabricated. *)

module type PROTO = sig
  val protocol_hash : Protocol_hash.t

  module Block_services : Tezos_shell_services.Block_services.S
end

type instance = {
  protocol_hash : Protocol_hash.t;
  add_raw : Operation.t -> unit;
  flush : unit -> unit;
  register : unit Tezos_rpc.Directory.t -> unit Tezos_rpc.Directory.t;
}

(* Bound on the in-memory operation view.  New arrivals are always streamed to
   connected clients; this only caps the snapshot handed to a freshly-connected
   client and the memory retained between heads. *)
let max_view = 4096

module Make (P : PROTO) : sig
  val instance : instance
end = struct
  module BS = P.Block_services

  type op = (Operation_hash.t * BS.Next_proto.operation) * error trace option

  (* Broadcast of newly-received operations to every monitor subscriber. *)
  let input : op Lwt_watcher.input = Lwt_watcher.create_input ()

  (* Broadcast on every new head: ends all open [monitor_operations] streams,
     mirroring a real node flushing its mempool on a head change.  The archiver
     relies on this — it accumulates a stream until it ends, then dumps the
     level's operations and re-subscribes for the next head. *)
  let flush_cond : unit Lwt_condition.t = Lwt_condition.create ()

  (* Bounded FIFO of recently-seen operations used to seed a new subscriber's
     stream with the current set (mirrors a real node's first chunk).  Oldest
     entries are evicted past [max_view]. *)
  let view : op Queue.t = Queue.create ()

  let seen : unit Operation_hash.Table.t = Operation_hash.Table.create max_view

  (* On a new head, discard the current view (operations are relative to the
     previous head) and end open streams. *)
  let flush () =
    Queue.clear view ;
    Operation_hash.Table.reset seen ;
    Lwt_condition.broadcast flush_cond ()

  let record (o : op) =
    let (hash, _), _ = o in
    if not (Operation_hash.Table.mem seen hash) then (
      Operation_hash.Table.add seen hash () ;
      Queue.add o view ;
      (if Queue.length view > max_view then
         match Queue.take_opt view with
         | Some ((h, _), _) -> Operation_hash.Table.remove seen h
         | None -> ()) ;
      Lwt_watcher.notify input o)

  let add_raw (raw : Operation.t) =
    match
      Data_encoding.Binary.of_bytes_opt
        BS.Next_proto.operation_data_encoding
        raw.Operation.proto
    with
    | None ->
        (* Not decodable with this protocol (e.g. an operation for a different
           protocol during a migration window): ignore. *)
        ()
    | Some protocol_data ->
        let op = {BS.Next_proto.shell = raw.Operation.shell; protocol_data} in
        record ((Operation.hash raw, op), None)

  let monitor_path =
    Tezos_shell_services.Block_services.mempool_path
      Tezos_shell_services.Chain_services.path

  (* We do not classify operations (no validation here), so the query's
     classification filters (validated / branch_delayed / …) and the
     [validation_passes] / [sources] filters are not applied: every received
     operation is streamed once, with no error.  The archiver filters the
     stream itself (it keeps only consensus operations), so this is a faithful
     superset for its purposes. *)
  let register dir =
    Tezos_rpc.Directory.gen_register
      dir
      (BS.S.Mempool.monitor_operations monitor_path)
      (fun ((), _chain) params () ->
        let stream, stopper = Lwt_watcher.create_stream input in
        (* First chunk: the current view, oldest first (like a real node). *)
        let snapshot =
          ref (Some (List.rev (Queue.fold (fun acc o -> o :: acc) [] view)))
        in
        let next () =
          let open Lwt_syntax in
          match !snapshot with
          | Some l ->
              snapshot := None ;
              Lwt.return_some (params#version, l)
          | None -> (
              (* End the stream on a head change ([flush_cond]); otherwise yield
                 the next operation as it arrives. *)
              let* o =
                Lwt.pick
                  [
                    Lwt_stream.get stream;
                    (let* () = Lwt_condition.wait flush_cond in
                     Lwt.return_none);
                  ]
              in
              match o with
              | Some op -> Lwt.return_some (params#version, [op])
              | None -> Lwt.return_none)
        in
        let shutdown () = Lwt_watcher.shutdown stopper in
        Tezos_rpc.Answer.return_stream {next; shutdown})

  let instance = {protocol_hash = P.protocol_hash; add_raw; flush; register}
end
