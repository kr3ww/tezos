(*****************************************************************************)
(*                                                                           *)
(* SPDX-License-Identifier: MIT                                              *)
(* SPDX-FileCopyrightText: 2026 Nomadic Labs <contact@nomadic-labs.com>      *)
(*                                                                           *)
(*****************************************************************************)

(** Tezos - XMSS cryptography (via leanVM) *)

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

  (** {2 Caching the reconstruction}

      Reading a Base58 secret key reruns key generation, rebuilding the whole
      Merkle tree at a cost proportional to the slot range: seconds over a
      million slots, and paid again on every process start. These let a caller
      cache the result. *)

  (** [parts_of_bytes_opt b] splits the serialised form into its compact key
      material (seed and slot range) and its public key, WITHOUT rebuilding the
      tree. The public key is what a cached expansion is checked against before
      anything is signed with it.

      @return [None] if [b] is not a well-formed serialised XMSS secret key. *)
  val parts_of_bytes_opt : bytes -> (bytes * Public_key.t) option

  (** [parts_of_b58check_opt b58] is {!parts_of_bytes_opt} on the payload behind
      the Base58 prefix. *)
  val parts_of_b58check_opt : string -> (bytes * Public_key.t) option

  (** [to_expanded_bytes sk] serialises the reconstructed key, Merkle tree
      included, behind a digest of it and of the compact key. It is not a
      transport format: it is tied to the library's layout, and it carries the
      seed, so it is secret key material. *)
  val to_expanded_bytes : t -> bytes

  (** [of_expanded_bytes ~compact ~expected_public_key expanded] loads a key
      from a cached expansion. [compact] supplies the seed and slot range, and
      the result is returned only if [expanded]'s digest matches its content
      and [compact], and its public key is [expected_public_key], so a stale,
      corrupted or foreign blob is rejected rather than signed with.

      @return [None] if [expanded] fails its digest, does not parse, covers
      another slot range, or belongs to another key; the caller then rebuilds
      from [compact]. *)
  val of_expanded_bytes :
    compact:bytes -> expected_public_key:Public_key.t -> bytes -> t option
end

(** XMSS signature: a serialised leanvm signature. The signing slot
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

(** [sign ~slot ?watermark sk msg] signs [msg] with the one-time key at
    slot [slot].
    The message is Blake2B-hashed (with optional watermark prefix) before
    signing, as XMSS requires a fixed 32-byte input. The returned bytes are
    the serialised leanvm signature, with the slot embedded by the
    library.

    {b Warning}: each [slot] value is a one-time signing key. Signing twice
    with the same slot permanently compromises the security of the key pair.
    The caller is responsible for advancing the slot counter and never
    reusing a slot.

    @raise Failure if signing fails (e.g. [slot] is outside the key's range);
    prefer {!sign_result} wherever an error can be reported. *)
val sign : slot:int32 -> ?watermark:watermark -> Secret_key.t -> bytes -> t

(** [sign_result] is {!sign} reporting a signing failure as an [Error]
    instead of raising. XMSS is the only algorithm whose signing can fail, so
    callers sitting behind the uniform {!Signature_v4.sign} interface should
    use this to keep the failure inside their error monad. *)
val sign_result :
  slot:int32 ->
  ?watermark:watermark ->
  Secret_key.t ->
  bytes ->
  (t, string) result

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
