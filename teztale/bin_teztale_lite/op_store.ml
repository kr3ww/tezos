(*****************************************************************************)
(*                                                                           *)
(* SPDX-License-Identifier: MIT                                              *)
(* SPDX-FileCopyrightText: 2026 Nomadic Labs <contact@nomadic-labs.com>      *)
(*                                                                           *)
(*****************************************************************************)

(** Bounded LRU of consensus operations, used to serve good-citizen replies
    to [Get_operations].  Eviction is by least-recently-used. *)

module Cache =
  Aches.Vache.Map (Aches.Vache.LRU_Precise) (Aches.Vache.Strong)
    (Operation_hash)

type t = Operation.t Cache.t

let create ~capacity = Cache.create capacity

let add t op = Cache.replace t (Operation.hash op) op

let find t hash = Cache.find_opt t hash

let size t = Cache.length t
