(*****************************************************************************)
(*                                                                           *)
(* SPDX-License-Identifier: MIT                                              *)
(* SPDX-FileCopyrightText: 2026 Nomadic Labs <contact@nomadic-labs.com>      *)
(*                                                                           *)
(*****************************************************************************)

(** Tezos - XMSS cryptography *)

include S.SIGNATURE with type watermark := bytes

(** {1 XMSS Aggregate Signature Scheme} *)

module Aggregated_proof : sig
  type t

  val to_bytes : t -> bytes

  val of_bytes_opt : bytes -> t option

  val encoding : t Data_encoding.t

  include Compare.S with type t := t

  val pp : Format.formatter -> t -> unit
end

val verify_aggregate :
  ?watermark:bytes -> (Public_key.t * bytes) list -> Aggregated_proof.t -> bool
