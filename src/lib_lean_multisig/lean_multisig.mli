(*****************************************************************************)
(*                                                                           *)
(* SPDX-License-Identifier: MIT                                              *)
(* Copyright (c) 2026 Nomadic Labs <contact@nomadic-labs.com>                *)
(*                                                                           *)
(*****************************************************************************)

(** {1 XMSS Signature Scheme} *)

(** Type of an XMSS secret key. *)
type secret_key

(** The size, in bytes, of a serialised {!secret_key}: the 20-byte seed
    followed by [slot_start] and [slot_end] as little-endian 32-bit
    integers. The Merkle tree is not part of this representation; it is
    rebuilt by {!secret_key_from_bytes} via {!generate_key_pair}. *)
val secret_key_size : int

(** [secret_key_to_bytes secret_key] serialises the secret key into its
    canonical {!secret_key_size}-byte representation. *)
val secret_key_to_bytes : secret_key -> bytes

(** [secret_key_from_bytes_opt bytes] attempts to deserialize [bytes]
    into a secret key by rerunning the key-generation routine on the
    embedded seed and slot range.

    @return [None] if [bytes] is not {!secret_key_size} long or if the
    embedded slot range is invalid. Reconstruction work scales with the
    slot range. *)
val secret_key_from_bytes_opt : bytes -> secret_key option

(** [secret_key_from_bytes bytes] attempts to deserialize [bytes] into
    a secret key by rerunning the key-generation routine on the
    embedded seed and slot range. Reconstruction work scales with the
    slot range.

    @return an error string on a wrong-length input or on a failed
    reconstruction (e.g. [slot_start > slot_end]). *)
val secret_key_from_bytes : bytes -> (secret_key, string) result

(** Type of an XMSS public key. *)
type public_key

(** The size, in bytes, of a serialised {!public_key}. *)
val public_key_size : int

(** [public_key_to_bytes public_key] serialises the public key into bytes
    representation. *)
val public_key_to_bytes : public_key -> bytes

(** [public_key_from_bytes_opt bytes] attempts to deserialize [bytes] into a
    public key.

    @return [None] if the [bytes] is not [public_key_size] long. *)
val public_key_from_bytes_opt : bytes -> public_key option

(** [public_key_from_bytes bytes] attempts to deserialize [bytes] into a
    public key.

    @return an error string "Invalid public key size: expected .., got .."
    if the [bytes] is not [public_key_size] long. *)
val public_key_from_bytes : bytes -> (public_key, string) result

(** Type of an XMSS signature. *)
type signature

(** The size, in bytes, of a serialised {!signature}. *)
val signature_size : int

(** [signature_to_bytes signature] serialises the signature into bytes
    representation. *)
val signature_to_bytes : signature -> bytes

(** [signature_from_bytes_opt bytes] attempts to deserialize [bytes] into a
    signature.

    @return [None] if the [bytes] is not [signature_size] long. *)
val signature_from_bytes_opt : bytes -> signature option

(** [signature_from_bytes bytes] attempts to deserialize [bytes] into a
    signature.

    @return an error string "Invalid signature size: expected .., got .."
    if the [bytes] is not [signature_size] long. *)
val signature_from_bytes : bytes -> (signature, string) result

(** The size, in bytes, of the [seed] argument to {!generate_key_pair}. *)
val seed_size : int

(** The size, in bytes, of the [message] argument to {!sign} and {!verify}.
    The 32 bytes are interpreted as a single little-endian 256-bit integer
    and decomposed into 9 KoalaBear field elements (base-{i P}
    decomposition). *)
val message_size : int

(** [generate_key_pair_opt ~seed ~slot_start ~slot_end] generates a new XMSS
    key pair valid for the slot range \[[slot_start], [slot_end]\]
    (inclusive) from the given [seed].

    @return [None] if the [seed] is not [seed_size] long, if [slot_start]
    or [slot_end] is negative, or if [slot_start > slot_end]. *)
val generate_key_pair_opt :
  seed:bytes ->
  slot_start:int32 ->
  slot_end:int32 ->
  (secret_key * public_key) option

(** [generate_key_pair ~seed ~slot_start ~slot_end] generates a new XMSS
    key pair valid for the slot range \[[slot_start], [slot_end]\]
    (inclusive) from the given [seed].

    @return an error string "Invalid seed size: expected .., got ..",
    "Invalid slot range: .. must be non-negative" if [slot_start] or
    [slot_end] is negative, or "Key generation failed: .." on other bad
    inputs. *)
val generate_key_pair :
  seed:bytes ->
  slot_start:int32 ->
  slot_end:int32 ->
  (secret_key * public_key, string) result

(** [sign_opt ~slot secret_key message] signs [message] with [secret_key]
    using the WOTS chain at index [slot]. Internal randomness is sampled
    from the OS RNG.

    @return [None] if the [message] is not [message_size] long, [slot] is
    outside the secret key's range, or signing fails. *)
val sign_opt : slot:int32 -> secret_key -> bytes -> signature option

(** [sign ~slot secret_key message] signs [message] with [secret_key] using
    the WOTS chain at index [slot]. Internal randomness is sampled from the
    OS RNG.

    @return an error string "Invalid message size: expected .., got .." or
    "Signing failed: .." on bad inputs. *)
val sign : slot:int32 -> secret_key -> bytes -> (signature, string) result

(** [verify_b ~slot public_key message signature] checks if [signature] is
    a valid signature of [message] under [public_key] at [slot].

    @return [false] if the verification fails for any reason (including
    bad inputs). *)
val verify_b : slot:int32 -> public_key -> bytes -> signature -> bool

(** [verify ~slot public_key message signature] checks if [signature] is a
    valid signature of [message] under [public_key] at [slot].

    @return an error string "Invalid message size: expected .., got .."
    on bad inputs or "Verification failed: .." if the signature does not
    verify. *)
val verify :
  slot:int32 -> public_key -> bytes -> signature -> (unit, string) result
