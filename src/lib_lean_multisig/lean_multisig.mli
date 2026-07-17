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

(** The size, in bytes, of the [message] argument to {!sign}, {!verify},
    {!aggregate}, and {!verify_aggregate}. The 32 bytes are interpreted as
    a single little-endian 256-bit integer and decomposed into 9 KoalaBear
    field elements (base-{i P} decomposition). *)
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

(** [verify_b public_key message signature] checks if [signature] is a
    valid signature of [message] under [public_key]. The slot the signer
    used is read from the signature itself.

    @return [false] if the verification fails for any reason (including
    bad inputs). *)
val verify_b : public_key -> bytes -> signature -> bool

(** [verify public_key message signature] checks if [signature] is a valid
    signature of [message] under [public_key]. The slot the signer used
    is read from the signature itself.

    @return an error string "Invalid message size: expected .., got .."
    on bad inputs or "Verification failed: .." if the signature does not
    verify. *)
val verify : public_key -> bytes -> signature -> (unit, string) result

(** {1 XMSS Aggregate Signature Scheme} *)

(** Type of an aggregated XMSS proof: a recursive zkVM proof attesting
    that each [(public_key, message)] pair in the aggregate's associated
    list produced a valid XMSS signature. Each signer's slot is bound
    inside its individual signature, so signers in the same aggregate
    may be at different slots; each signer may also sign a distinct
    message. *)
type aggregated_proof

(** [aggregated_proof_to_bytes aggregated_proof] serialises the aggregated
    proof into bytes representation. *)
val aggregated_proof_to_bytes : aggregated_proof -> bytes

(** [aggregated_proof_from_bytes_opt bytes] attempts to deserialize
    [bytes] into an aggregated proof.

    @return [None] if the [bytes] is not a valid encoded aggregated
    proof. *)
val aggregated_proof_from_bytes_opt : bytes -> aggregated_proof option

(** [aggregated_proof_from_bytes bytes] attempts to deserialize [bytes]
    into an aggregated proof.

    @return an error string "Invalid aggregated proof bytes" if the
    [bytes] is not a valid encoded aggregated proof. *)
val aggregated_proof_from_bytes : bytes -> (aggregated_proof, string) result

(** Compile the recursive-aggregation bytecode and precompute the prover's
    DFT twiddle factors. Safe to call multiple times — only the first call
    in a process does the work. Must be called once before {!aggregate}. *)
val setup_prover : unit -> unit

(** Compile the recursive-aggregation bytecode. Safe to call multiple times
    — only the first call in a process does the work. Must be called once
    before {!verify_aggregate}, unless {!setup_prover} has already been
    called. *)
val setup_verifier : unit -> unit

(** [aggregate_opt ~children ~raw ~log_inv_rate] folds previously-
    aggregated proofs ([children]) and fresh single XMSS signatures
    ([raw]) into one aggregated proof. Each [raw] entry is
    [(public_key, message, signature)]; each [children] entry supplies
    the [(public_key, message)] pairs the child proof commits to.
    Signers in the same aggregate may be at different slots and may
    sign different messages. [log_inv_rate] selects the WHIR rate
    (smaller = larger proof, faster verification).

    @return [None] if any [message] is not [message_size] long,
    [log_inv_rate] is negative, or aggregation fails. *)
val aggregate_opt :
  children:((public_key * bytes) list * aggregated_proof) list ->
  raw:(public_key * bytes * signature) list ->
  log_inv_rate:int ->
  ((public_key * bytes) array * aggregated_proof) option

(** [aggregate ~children ~raw ~log_inv_rate] folds previously-aggregated
    proofs ([children]) and fresh single XMSS signatures ([raw]) into
    one aggregated proof. Each [raw] entry is
    [(public_key, message, signature)]; each [children] entry supplies
    the [(public_key, message)] pairs the child proof commits to.
    Signers in the same aggregate may be at different slots and may
    sign different messages. [log_inv_rate] selects the WHIR rate
    (smaller = larger proof, faster verification).

    @return an error string "Invalid message size: expected .., got .."
    or "Invalid log_inv_rate: .. must be non-negative" on bad inputs. *)
val aggregate :
  children:((public_key * bytes) list * aggregated_proof) list ->
  raw:(public_key * bytes * signature) list ->
  log_inv_rate:int ->
  ((public_key * bytes) array * aggregated_proof, string) result

(** [verify_aggregate_b pairs aggregated_proof] checks that
    [aggregated_proof] proves each [(public_key, message)] pair in
    [pairs] produced a valid XMSS signature. The per-signer slots are
    bound inside the proof and need not be supplied by the verifier.

    @return [false] if the verification fails for any reason. *)
val verify_aggregate_b : (public_key * bytes) list -> aggregated_proof -> bool

(** [verify_aggregate pairs aggregated_proof] checks that
    [aggregated_proof] proves each [(public_key, message)] pair in
    [pairs] produced a valid XMSS signature. The per-signer slots are
    bound inside the proof and need not be supplied by the verifier.

    @return an error string "Invalid message size: expected .., got .."
    on bad inputs or "Aggregated verification failed: .." if the proof
    does not verify. *)
val verify_aggregate :
  (public_key * bytes) list -> aggregated_proof -> (unit, string) result

(** [sort_pairs pairs] returns [pairs] sorted and deduplicated into the
    canonical order the aggregator commits to and that {!verify_aggregate}
    and {!verify_aggregate_b} require: lexicographic over the KoalaBear
    field-element representation of each [(public_key, message)] pair, with
    exact duplicates collapsed. The byte encodings do not preserve
    field-element order, so this ordering cannot be reproduced from the
    bytes alone.

    A pair whose [message] is not a valid [message_size]-byte encoding is
    dropped, so the resulting set no longer matches the proof and
    verification rejects it. *)
val sort_pairs : (public_key * bytes) list -> (public_key * bytes) list
