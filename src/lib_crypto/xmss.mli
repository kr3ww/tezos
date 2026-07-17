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

(** {1 XMSS Aggregate Signature Scheme} *)

(** A recursive zkVM proof attesting that every signer in an aggregate produced
    a valid XMSS signature on its own message at its own slot. Variable
    length, hence no fixed-size base58 representation — only a data-encoding. *)
module Aggregated_proof : sig
  type t

  val to_bytes : t -> bytes

  val of_bytes_opt : bytes -> t option

  val encoding : t Data_encoding.t

  include Compare.S with type t := t

  val pp : Format.formatter -> t -> unit
end

(** [aggregate ?watermark ?children pk_sig_msg_list] folds the per-signer XMSS
    signatures in [pk_sig_msg_list] into a single aggregated proof. Each entry is
    a triple [(public_key, signature, message)]: [signature] must be
    [public_key]'s XMSS signature of [message]. Signers may sign distinct
    messages at distinct slots — each signer's slot is read from its own
    signature. The [watermark] (if any) must match the one used at signing and is
    applied to every message. The prover is set up on first use and the WHIR rate
    is fixed internally.

    [children] holds previously-aggregated proofs to fold into the result via
    recursive aggregation, each given as [(pubkeys_msgs, proof)] where
    [pubkeys_msgs] are the [(public_key, message)] pairs [proof] attests — the
    same shape {!verify_aggregate} takes. As there, the pairs may be given in
    any order: messages are hashed and the canonical, deduplicated ordering the
    child proof commits to is recovered internally with the same [watermark].
    This lets a caller extend an existing aggregate with fresh signatures
    without holding the original individual signatures (which a finished [proof]
    no longer carries). Children and fresh signers may overlap; the proof
    commits to the deduplicated union.

    @return the aggregated proof, or [None] if both [pk_sig_msg_list] and
    [children] are empty, if any signature is malformed, or if aggregation
    fails. The matching [(public_key, message)] pairs are not returned:
    {!verify_aggregate} re-derives the order it needs from the pairs the caller
    already holds. *)
val aggregate :
  ?watermark:watermark ->
  ?children:((Public_key.t * bytes) list * Aggregated_proof.t) list ->
  (Public_key.t * t * bytes) list ->
  Aggregated_proof.t option

(** [verify_aggregate ?watermark pubkeys_msgs proof] checks that [proof] attests
    every [(public_key, message)] pair in [pubkeys_msgs] signed [message].
    [pubkeys_msgs] may be given in any order — it must hold exactly the signers
    that were aggregated, and [watermark] must match the one passed to
    {!aggregate}; the canonical ordering and deduplication the proof commits to
    are reconstructed internally. The verifier is set up on first use.

    [pubkeys_msgs] must be exactly the distinct, valid signer set: an empty
    list, a list containing duplicate [(public_key, message)] pairs, or a
    malformed message is rejected, so callers cannot be misled into counting
    phantom signers.

    @return [false] if verification fails for any reason. *)
val verify_aggregate :
  ?watermark:watermark ->
  (Public_key.t * bytes) list ->
  Aggregated_proof.t ->
  bool
