(*****************************************************************************)
(*                                                                           *)
(* SPDX-License-Identifier: MIT                                              *)
(* SPDX-FileCopyrightText: 2025 Nomadic Labs <contact@nomadic-labs.com       *)
(*                                                                           *)
(*****************************************************************************)

type 'a t = {mutable content : 'a; mutex : Eio.Mutex.t}

let create content = {content; mutex = Eio.Mutex.create ()}

let get_and_apply t fn = Eio.Mutex.use_ro t.mutex (fun () -> fn t.content)

let unsafe_get t = t.content

let apply_and_set t fn =
  Eio.Mutex.use_rw ~protect:false t.mutex (fun () -> t.content <- fn t.content)

let set t content = apply_and_set t (fun _ -> content)

let apply_with_setter t fn =
  let set content = t.content <- content in
  Eio.Mutex.use_rw ~protect:false t.mutex (fun () -> fn t.content set)
