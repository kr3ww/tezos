(*****************************************************************************)
(*                                                                           *)
(* SPDX-License-Identifier: MIT                                              *)
(* SPDX-FileCopyrightText: 2026 Nomadic Labs <contact@nomadic-labs.com>      *)
(*                                                                           *)
(*****************************************************************************)

(** Bounded LRU of consensus operations, used to serve good-citizen replies
    to [Get_operations]. *)

type t

val create : capacity:int -> t

val add : t -> Operation.t -> unit

val find : t -> Operation_hash.t -> Operation.t option

val size : t -> int
