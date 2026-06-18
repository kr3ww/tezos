(*****************************************************************************)
(*                                                                           *)
(* SPDX-License-Identifier: MIT                                              *)
(* SPDX-FileCopyrightText: 2026 Nomadic Labs <contact@nomadic-labs.com>      *)
(*                                                                           *)
(*****************************************************************************)

type parameters = {redundancy_factor : int; page_size : int; slot_size : int}

let parameters_encoding =
  let open Data_encoding in
  conv
    (fun {redundancy_factor; page_size; slot_size} ->
      (redundancy_factor, page_size, slot_size))
    (fun (redundancy_factor, page_size, slot_size) ->
      {redundancy_factor; page_size; slot_size})
    (obj3
       (req "redundancy_factor" int31)
       (req "page_size" int31)
       (req "slot_size" int31))

type t = {activated : bool; bootstrap_peers : string list}

let encoding =
  let open Data_encoding in
  conv
    (fun {activated; bootstrap_peers} -> (activated, bootstrap_peers))
    (fun (activated, bootstrap_peers) -> {activated; bootstrap_peers})
    (obj2 (dft "activated" bool true) (dft "bootstrap_peers" (list string) []))

let default = {activated = true; bootstrap_peers = []}
