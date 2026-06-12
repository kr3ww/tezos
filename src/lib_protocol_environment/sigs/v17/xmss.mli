(*****************************************************************************)
(*                                                                           *)
(* SPDX-License-Identifier: MIT                                              *)
(* SPDX-FileCopyrightText: 2026 Nomadic Labs <contact@nomadic-labs.com>      *)
(*                                                                           *)
(*****************************************************************************)

(** Tezos - XMSS cryptography *)

module Public_key_hash : sig
  include S.HASH
end

module Public_key : sig
  type t

  val size : int

  val of_bytes_without_validation : bytes -> t option

  include S.B58_DATA with type t := t

  include S.ENCODER with type t := t

  include Compare.S with type t := t

  val hash : t -> Public_key_hash.t

  val pp : Format.formatter -> t -> unit
end

module Secret_key : sig
  type t

  val size : int

  val to_public_key : t -> Public_key.t

  include S.B58_DATA with type t := t

  include S.ENCODER with type t := t

  include Compare.S with type t := t

  val pp : Format.formatter -> t -> unit
end

type t = bytes

type watermark = bytes

val name : string

val size : int

val zero : t

val to_bytes : t -> bytes

val of_bytes_opt : bytes -> t option

include S.B58_DATA with type t := t

include S.ENCODER with type t := t

include Compare.S with type t := t

val pp : Format.formatter -> t -> unit

val sign : slot:int32 -> ?watermark:watermark -> Secret_key.t -> bytes -> t

val check : ?watermark:watermark -> Public_key.t -> t -> bytes -> bool

val generate_key :
  ?seed:bytes ->
  slot_start:int32 ->
  slot_end:int32 ->
  unit ->
  Public_key_hash.t * Public_key.t * Secret_key.t

val deterministic_nonce : Secret_key.t -> bytes -> bytes

val deterministic_nonce_hash : Secret_key.t -> bytes -> bytes

(** {1 XMSS Aggregate Signature Scheme} *)

module Aggregated_proof : sig
  type t

  val to_bytes : t -> bytes

  val of_bytes_opt : bytes -> t option

  val encoding : t Data_encoding.t

  include Compare.S with type t := t

  val pp : Format.formatter -> t -> unit
end

val aggregate :
  ?watermark:watermark ->
  (Public_key.t * t * bytes) list ->
  Aggregated_proof.t option

val verify_aggregate :
  ?watermark:watermark ->
  (Public_key.t * bytes) list ->
  Aggregated_proof.t ->
  bool
