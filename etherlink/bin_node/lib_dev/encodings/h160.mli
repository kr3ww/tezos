(*****************************************************************************)
(*                                                                           *)
(* SPDX-License-Identifier: MIT                                              *)
(* Copyright (c) 2024 Nomadic Labs <contact@nomadic-labs.com>                *)
(*                                                                           *)
(*****************************************************************************)

(** Binary representation of an H160. *)
type t

(** Size of a H160 is 20 bytes. *)
val size : int

(** Transforms a binary string to {!t} if its size is {!size}. *)
val of_binary_string : string -> t option

(** Returns the inner binary string. *)
val to_binary_string : t -> string

(** Encoding meant for RPC. Expects valid H160 hexadecimal string to decode
    and encode to hexadeciaml string. *)
val rpc_encoding : t Data_encoding.t
