(*****************************************************************************)
(*                                                                           *)
(* SPDX-License-Identifier: MIT                                              *)
(* Copyright (c) 2024 Nomadic Labs <contact@nomadic-labs.com>                *)
(*                                                                           *)
(*****************************************************************************)

type error +=
  | Incompatible_number_of_chains of {loc : string; n1 : int; n2 : int}

type t

val encoding : t Data_encoding.t

val pp : Format.formatter -> t -> unit

val equal : t -> t -> bool

val compare : t -> t -> int

val hash : t -> int

val from_int : int -> t

val to_string : t -> string

val to_z : t -> Z.t

val from_z : Z.t -> t

val encode_u256_le : t -> bytes

val decode_number_le : bytes -> t
