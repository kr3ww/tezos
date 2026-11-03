(*****************************************************************************)
(*                                                                           *)
(* SPDX-License-Identifier: MIT                                              *)
(* SPDX-FileCopyrightText: 2026 Functori <contact@functori.com>              *)
(*                                                                           *)
(*****************************************************************************)

type kind = Mutable | Immutable | Prove | Verify

let all_kinds = [Mutable; Immutable; Prove; Verify]

let kind_label = function
  | Mutable -> "mutable"
  | Immutable -> "immutable"
  | Prove -> "prove"
  | Verify -> "verify"

let kind_index = function
  | Mutable -> 0
  | Immutable -> 1
  | Prove -> 2
  | Verify -> 3

let live = Array.init (List.length all_kinds) (fun _ -> Atomic.make 0)

let track_live kind handle =
  let counter = live.(kind_index kind) in
  Atomic.incr counter ;
  Gc.finalise_last (fun () -> Atomic.decr counter) handle ;
  handle

let live_count kind = Atomic.get live.(kind_index kind)
