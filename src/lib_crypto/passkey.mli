(*****************************************************************************)
(*                                                                           *)
(* SPDX-License-Identifier: MIT                                              *)
(* SPDX-FileCopyrightText: 2025 Nomadic Labs <contact@nomadic-labs.com>      *)
(*                                                                           *)
(*****************************************************************************)

type t

val to_bytes : t -> bytes

val to_b58check : t -> string

val to_short_b58check : t -> string

val check : ?watermark:bytes -> P256.Public_key.t -> t -> bytes -> bool
