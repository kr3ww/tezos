(*****************************************************************************)
(*                                                                           *)
(* SPDX-License-Identifier: MIT                                              *)
(* Copyright (c) 2026 Nomadic Labs, <contact@nomadic-labs.com>               *)
(*                                                                           *)
(*****************************************************************************)

type t

val encoding : t Data_encoding.t

val hash : t -> Implicit_hash.t

val to_b58check : t -> string

val is_bls : t -> bool

val of_pk : Signature.Public_key.t -> t

(* do not use *)
val get_pk : t -> Signature.Public_key.t
