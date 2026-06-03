(*****************************************************************************)
(*                                                                           *)
(* SPDX-License-Identifier: MIT                                              *)
(* SPDX-FileCopyrightText: 2026 Nomadic Labs <contact@nomadic-labs.com>      *)
(*                                                                           *)
(*****************************************************************************)

(** Bounded in-memory ring of recent block headers.

    Eviction is FIFO by insertion order — on a healthy chain that matches
    eviction by level too.  The store tracks the current head as the
    highest-level header it has seen, regardless of insertion order. *)

type t = {
  capacity : int;
  by_hash : Block_header.t Block_hash.Table.t;
  fifo : Block_hash.t Queue.t;
  mutable head : Block_hash.t option;
  mutable head_level : Int32.t;
}

let create ~capacity =
  {
    capacity;
    by_hash = Block_hash.Table.create capacity;
    fifo = Queue.create ();
    head = None;
    head_level = -1l;
  }

let add t hash hdr =
  if Block_hash.Table.mem t.by_hash hash then ()
  else (
    Block_hash.Table.add t.by_hash hash hdr ;
    Queue.push hash t.fifo ;
    (if Queue.length t.fifo > t.capacity then
       let evicted = Queue.pop t.fifo in
       Block_hash.Table.remove t.by_hash evicted) ;
    let level = hdr.Block_header.shell.level in
    if Int32.compare level t.head_level > 0 then (
      t.head <- Some hash ;
      t.head_level <- level))

let find t hash = Block_hash.Table.find t.by_hash hash

let current t =
  match t.head with
  | None -> None
  | Some h -> (
      match Block_hash.Table.find t.by_hash h with
      | None -> None
      | Some hdr -> Some (h, hdr))

let predecessor t hash offset =
  let rec walk h n =
    if n <= 0 then Block_hash.Table.find t.by_hash h
    else
      match Block_hash.Table.find t.by_hash h with
      | None -> None
      | Some hdr -> walk hdr.Block_header.shell.predecessor (n - 1)
  in
  walk hash offset

let size t = Block_hash.Table.length t.by_hash

let caboose t =
  Block_hash.Table.fold
    (fun h hdr acc ->
      match acc with
      | None -> Some (h, hdr)
      | Some (_, cur)
        when Int32.compare
               hdr.Block_header.shell.level
               cur.Block_header.shell.level
             < 0 ->
          Some (h, hdr)
      | _ -> acc)
    t.by_hash
    None
