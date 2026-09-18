(*****************************************************************************)
(*                                                                           *)
(* SPDX-License-Identifier: MIT                                              *)
(* SPDX-FileCopyrightText: 2026 Nomadic Labs <contact@nomadic-labs.com>      *)
(*                                                                           *)
(*****************************************************************************)

(** OCaml API over the leanVM bindings.

    A panic inside leanVM never escapes: a function returning a [result]
    reports it as [Error "leanVM panicked: .."], an [_opt] function as
    [None], a [_b] function as [false], and a function with no failure
    case raises [Failure]. *)

(** {1 XMSS Signature Scheme} *)

(** Type of an XMSS secret key. *)
type secret_key

(** The size, in bytes, of a serialised {!secret_key}: the 32-byte seed
    followed by [slot_start] and [slot_end] as little-endian 32-bit
    integers. The Merkle tree is not part of this representation; it is
    rebuilt by {!secret_key_from_bytes}, which reruns key generation on the
    seed and slot range. *)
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

(** [secret_key_to_expanded_bytes sk] serialises the whole reconstructed key,
    Merkle tree included, rather than the compact form.

    This exists so a caller can cache the reconstruction. Rebuilding the tree
    costs time proportional to the slot range (about 9 s over a million slots),
    while this blob grows as its square root (about 32 KiB there) and loads back
    in well under a millisecond.

    It is not a transport format: it is tied to the library's layout, so a
    reader must verify it with {!secret_key_to_public_key} and fall back to
    rebuilding from the compact form if it does not match. It carries the seed,
    so it is secret key material exactly as {!secret_key_to_bytes} is. *)
val secret_key_to_expanded_bytes : secret_key -> bytes

(** [secret_key_of_expanded_bytes ~compact ~expanded] loads a key from its
    expanded form. [compact] is authoritative: the seed and slot range come from
    it, so [expanded] only ever supplies the tree.

    @return an error if [expanded] does not parse or covers a different slot
    range than [compact]. A blob belonging to another key of the same range is
    NOT caught here; check {!secret_key_to_public_key} against the expected
    public key. *)
val secret_key_of_expanded_bytes :
  compact:bytes -> expanded:bytes -> (secret_key, string) result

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

(** [secret_key_to_public_key sk] reads the public key off the top of the key's
    Merkle tree rather than recomputing it, which is what makes verifying a
    cached expanded key cheap. *)
val secret_key_to_public_key : secret_key -> public_key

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

(** The size, in bytes, of the [message] argument to {!sign}, {!verify} and
    {!aggregate}. The bytes are signed as they are. *)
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
    "Invalid slot_start: .. must be non-negative" or "Invalid slot_end: ..
    must be non-negative" if [slot_start] or [slot_end] is negative, or "Key
    generation failed: .." on other bad inputs. *)
val generate_key_pair :
  seed:bytes ->
  slot_start:int32 ->
  slot_end:int32 ->
  (secret_key * public_key, string) result

(** [sign_opt ~slot secret_key message] signs [message] with [secret_key]
    using the one-time key at slot [slot].

    @return [None] if the [message] is not [message_size] long, [slot] is
    outside the secret key's range, or signing fails. *)
val sign_opt : slot:int32 -> secret_key -> bytes -> signature option

(** [sign ~slot secret_key message] signs [message] with [secret_key] using
    the one-time key at slot [slot].

    @return an error string "Invalid message size: expected .., got ..",
    "Invalid slot: .. must be non-negative" or "Signing failed: .." on bad
    inputs. *)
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

(** Type of an aggregated XMSS proof: a recursive zkVM proof attesting that
    each of the [(public_key, message)] claims it carries produced a valid
    XMSS signature. The proof carries its own claims, read back with
    {!claims}. Each signer's slot is bound inside its individual signature
    and is no part of the claim, so signers in one aggregate may be at
    different slots and may sign different messages. *)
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

(** Compile the aggregation guest and warm the prover. Safe to call multiple
    times: only the first call in a process does the work. Must be called
    once before {!aggregate}.

    This also stops the Rust allocator (jemalloc) from returning freed pages
    to the OS, for the rest of the process, so each proof reuses the previous
    one's memory: the process keeps its proving peak, several GiB, resident.
    The system allocator used by OCaml and C code is unaffected. Only one
    {!aggregate} runs at a time per process; concurrent callers wait. *)
val setup_prover : unit -> unit

(** Compile the aggregation guest. Safe to call multiple times: only the
    first call in a process does the work. Must be called once before
    {!verify_aggregate}, unless {!setup_prover} has already been called. *)
val setup_verifier : unit -> unit

(** [aggregate_opt ~children ~raw ~log_inv_rate] folds previously-aggregated
    proofs ([children]) and fresh single XMSS signatures ([raw]) into one
    aggregated proof. Each [raw] entry is [(public_key, message, signature)];
    a child proof carries the claims it covers, so nothing else has to be
    supplied for it. Signers in one aggregate may be at different slots and
    may sign different messages. [log_inv_rate] selects the WHIR rate
    (smaller = larger proof, faster proving).

    Every [raw] signature should already verify. An invalid one makes
    aggregation fail, but only once proving reaches it, so callers should
    check signatures first.

    @return [None] if any [message] is not [message_size] long,
    [log_inv_rate] is negative, or aggregation fails. *)
val aggregate_opt :
  children:aggregated_proof list ->
  raw:(public_key * bytes * signature) list ->
  log_inv_rate:int ->
  aggregated_proof option

(** [aggregate ~children ~raw ~log_inv_rate] is {!aggregate_opt} with the
    failure reported.

    @return an error string "Invalid message size: expected .., got ..",
    "Invalid log_inv_rate: .. must be non-negative", or "Aggregation failed:
    .." on bad inputs. *)
val aggregate :
  children:aggregated_proof list ->
  raw:(public_key * bytes * signature) list ->
  log_inv_rate:int ->
  (aggregated_proof, string) result

(** [claims aggregated_proof] is the [(public_key, message)] claims the proof
    asserts, in its own canonical order: strictly sorted and deduplicated on
    the whole pair. A verifier checks both that these are the claims it
    expected and that the proof verifies with {!verify_aggregate}. Reading the
    claims is cheap and does not need the proof to verify first, so checking
    them first avoids verifying a proof over the wrong claims. *)
val claims : aggregated_proof -> (public_key * bytes) list

(** [verify_aggregate_b aggregated_proof] checks that the proof attests every
    claim it carries. The claims themselves are read with {!claims}, and the
    per-signer slots are bound inside the proof.

    @return [false] if the verification fails for any reason. *)
val verify_aggregate_b : aggregated_proof -> bool

(** [verify_aggregate aggregated_proof] checks that the proof attests every
    claim it carries.

    @return an error string "Aggregated verification failed: .." if the proof
    does not verify. *)
val verify_aggregate : aggregated_proof -> (unit, string) result
