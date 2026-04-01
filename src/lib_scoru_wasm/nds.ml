(*****************************************************************************)
(*                                                                           *)
(* SPDX-License-Identifier: MIT                                              *)
(* SPDX-FileCopyrightText: 2026 Nomadic Labs <contact@nomadic-labs.com>      *)
(*                                                                           *)
(*****************************************************************************)

type t = T : {impl : (module Nds_sig.S with type t = 'a); value : 'a} -> t

let wrap (type a) (impl : (module Nds_sig.S with type t = a)) (value : a) =
  T {impl; value}

let size (T {impl = (module M); value = backend}) = M.size backend

let resize (T {impl = (module M); value = backend}) n = M.resize backend n

let copy_database (T {impl = (module M); value = backend}) ~src ~dst =
  M.copy_database backend ~src ~dst

let move_database (T {impl = (module M); value = backend}) ~src ~dst =
  M.move_database backend ~src ~dst

let clear_database (T {impl = (module M); value = backend}) db =
  M.clear_database backend db

let registry_hash (T {impl = (module M); value = backend}) =
  M.registry_hash backend

let exists (T {impl = (module M); value = backend}) ~db ~key =
  M.exists backend ~db ~key

let read (T {impl = (module M); value = backend}) ~db ~key ~offset ~len =
  M.read backend ~db ~key ~offset ~len

let write (T {impl = (module M); value = backend}) ~db ~key ~offset ~value =
  M.write backend ~db ~key ~offset ~value

let set (T {impl = (module M); value = backend}) ~db ~key ~value =
  M.set backend ~db ~key ~value

let delete (T {impl = (module M); value = backend}) ~db ~key =
  M.delete backend ~db ~key

let value_length (T {impl = (module M); value = backend}) ~db ~key =
  M.value_length backend ~db ~key

let hash (T {impl = (module M); value = backend}) ~db = M.hash backend ~db
