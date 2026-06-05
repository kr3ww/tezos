(*****************************************************************************)
(*                                                                           *)
(* SPDX-License-Identifier: MIT                                              *)
(* SPDX-FileCopyrightText: 2026 Nomadic Labs <contact@nomadic-labs.com>      *)
(*                                                                           *)
(*****************************************************************************)

(** In-memory view of the chain, fed from the P2P layer and read by the RPC
    monitor-stream handlers.  Holds only the current head (and broadcasts new
    heads to subscribers) — no history, no context, nothing on disk. *)

(* Bound on the cache of recently-received block headers.  A header only needs
   to survive from the moment we announce its block on [received_blocks] until
   the archiver fetches it (seconds), so a small window is ample; the cache also
   serves as the "already announced" set, deduplicating P2P re-advertisements. *)
let max_cached_headers = 512

type t = {
  mutable head : (Block_hash.t * Block_header.t) option;
  mutable protocol : Protocol_hash.t option;
  head_input : (Block_hash.t * Block_header.t) Lwt_watcher.input;
  received_block_input : Block_hash.t Lwt_watcher.input;
  headers : Block_header.t Block_hash.Table.t;
  headers_queue : Block_hash.t Queue.t;
}

let create () =
  {
    head = None;
    protocol = None;
    head_input = Lwt_watcher.create_input ();
    received_block_input = Lwt_watcher.create_input ();
    headers = Block_hash.Table.create max_cached_headers;
    headers_queue = Queue.create ();
  }

(** The chain protocol detected from the upstream at startup (used both to pick
    the mempool decoder and to answer the [protocols] RPC for observed blocks).
    Like the mempool instance, it is resolved once; restart after a protocol
    migration. *)
let set_protocol t protocol = t.protocol <- Some protocol

let protocol t = t.protocol

let current_head t = t.head

(** Subscribe to the stream of new heads.  Each subscriber gets its own
    stream; remember to [Lwt_watcher.shutdown] the returned stopper. *)
let new_head_watcher t = Lwt_watcher.create_stream t.head_input

(** Subscribe to the stream of received block hashes (every distinct block we
    see on the network, not only chain tips). *)
let new_received_block_watcher t =
  Lwt_watcher.create_stream t.received_block_input

(** The cached header of a recently-received block, if still retained.  Lets the
    node answer header RPCs for blocks it has just announced, instead of relying
    on an upstream node that may not have received the block yet. *)
let find_header t hash = Block_hash.Table.find_opt t.headers hash

(** Record a block observed on the network: cache its header (for local header
    serving) and announce it on the received-blocks stream.  Both happen at most
    once per block hash; re-advertisements are ignored. *)
let observe_block t hash header =
  if not (Block_hash.Table.mem t.headers hash) then (
    Block_hash.Table.add t.headers hash header ;
    Queue.add hash t.headers_queue ;
    (if Queue.length t.headers_queue > max_cached_headers then
       match Queue.take_opt t.headers_queue with
       | Some h -> Block_hash.Table.remove t.headers h
       | None -> ()) ;
    Lwt_watcher.notify t.received_block_input hash)

let level_of header = header.Block_header.shell.Block_header.level

(** Record a head observed on P2P.  Updates the tip to the highest level
    seen and notifies subscribers of every distinct head hash (so the
    [/monitor/heads] stream emits each new block, like a real node). *)
let set_head t hash header =
  let is_new_hash =
    match t.head with
    | Some (h, _) -> not (Block_hash.equal h hash)
    | None -> true
  in
  if is_new_hash then (
    (match t.head with
    | Some (_, cur) when level_of cur > level_of header ->
        (* A lower-level head (reorg/late block): broadcast it but keep the
           higher tip as [head]. *)
        ()
    | _ -> t.head <- Some (hash, header)) ;
    Lwt_watcher.notify t.head_input (hash, header))
