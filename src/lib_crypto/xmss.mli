(*****************************************************************************)
(*                                                                           *)
(* SPDX-License-Identifier: MIT                                              *)
(* SPDX-FileCopyrightText: 2026 Nomadic Labs <contact@nomadic-labs.com>      *)
(*                                                                           *)
(*****************************************************************************)

(** Tezos - XMSS cryptography (via leanMultisig) *)

module Public_key_hash : sig
  include S.HASH

  module Logging : sig
    val tag : t Tag.def
  end
end

module Public_key : sig
  type t

  val size : t -> int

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

  (** First usable signing slot, as stored in the key material. *)
  val slot_start : t -> int32

  (** Last usable signing slot (inclusive), as stored in the key material. *)
  val slot_end : t -> int32

  include S.B58_DATA with type t := t

  include S.ENCODER with type t := t

  include Compare.S with type t := t

  val pp : Format.formatter -> t -> unit
end

(** XMSS signature: a serialised lean_multisig signature. The signing slot
    is embedded in the signature by the library. *)
type t = Bytes.t

type watermark = Bytes.t

val name : string

val size : int

val zero : t

val to_bytes : t -> bytes

val of_bytes_opt : bytes -> t option

val of_bytes_exn : bytes -> t

include S.B58_DATA with type t := t

include S.ENCODER with type t := t

include Compare.S with type t := t

val pp : Format.formatter -> t -> unit

(** [sign ~slot ?watermark sk msg] signs [msg] using WOTS chain [slot].
    The message is Blake2B-hashed (with optional watermark prefix) before
    signing, as XMSS requires a fixed 32-byte input. The returned bytes are
    the serialised lean_multisig signature, with the slot embedded by the
    library.

    {b Warning}: each [slot] value is a one-time signing key. Signing twice
    with the same slot permanently compromises the security of the key pair.
    The caller is responsible for advancing the slot counter and never
    reusing a slot. *)
val sign : slot:int32 -> ?watermark:watermark -> Secret_key.t -> bytes -> t

(** [check ?watermark pk sig msg] verifies [sig] against [pk] and [msg].
    The slot used by the signer is read from [sig] by the library. *)
val check : ?watermark:watermark -> Public_key.t -> t -> bytes -> bool

(** [generate_key ?seed ~slot_start ~slot_end ()] generates a fresh XMSS key
    pair valid for slots [slot_start..slot_end]. *)
val generate_key :
  ?seed:bytes ->
  slot_start:int32 ->
  slot_end:int32 ->
  unit ->
  Public_key_hash.t * Public_key.t * Secret_key.t

val deterministic_nonce : Secret_key.t -> bytes -> bytes

val deterministic_nonce_hash : Secret_key.t -> bytes -> bytes
