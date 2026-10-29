(*****************************************************************************)
(*                                                                           *)
(* Open Source License                                                       *)
(* Copyright (c) 2026 Nomadic Labs <contact@nomadic-labs.com>                *)
(*                                                                           *)
(* Permission is hereby granted, free of charge, to any person obtaining a   *)
(* copy of this software and associated documentation files (the "Software"),*)
(* to deal in the Software without restriction, including without limitation *)
(* the rights to use, copy, modify, merge, publish, distribute, sublicense,  *)
(* and/or sell copies of the Software, and to permit persons to whom the     *)
(* Software is furnished to do so, subject to the following conditions:      *)
(*                                                                           *)
(* The above copyright notice and this permission notice shall be included   *)
(* in all copies or substantial portions of the Software.                    *)
(*                                                                           *)
(* THE SOFTWARE IS PROVIDED "AS IS", WITHOUT WARRANTY OF ANY KIND, EXPRESS OR*)
(* IMPLIED, INCLUDING BUT NOT LIMITED TO THE WARRANTIES OF MERCHANTABILITY,  *)
(* FITNESS FOR A PARTICULAR PURPOSE AND NONINFRINGEMENT. IN NO EVENT SHALL   *)
(* THE AUTHORS OR COPYRIGHT HOLDERS BE LIABLE FOR ANY CLAIM, DAMAGES OR OTHER*)
(* LIABILITY, WHETHER IN AN ACTION OF CONTRACT, TORT OR OTHERWISE, ARISING   *)
(* FROM, OUT OF OR IN CONNECTION WITH THE SOFTWARE OR THE USE OR OTHER       *)
(* DEALINGS IN THE SOFTWARE.                                                 *)
(*                                                                           *)
(*****************************************************************************)

(** Post-quantum (ZODA) DAL — the verifier-side type vocabulary exposed to the
    protocol, a sibling of {!Dal} (the KZG verifier).

    This module is purely {b additive}: {!Dal} and every protocol consumer of it
    are unchanged, and the protocol does not yet use this module. It establishes
    the ZODA crypto seam in the environment so the protocol's DAL can be migrated
    onto it in later milestones (publish, attest, refute), after which the legacy
    {!Dal} is removed and this module takes its place.

    Backed by [Tezos_crypto_zodal.Cryptobox] (the [starkdal] FFI is the only
    implementation: no re-implemented Merkle walk, no new hash primitive in the
    environment). There is no trusted setup and no shard/SRS vocabulary; the
    commitment is the row-root of the extended square [Z] (design §1). *)

(** A precomputed set of constants. *)
type t

(** Parameters to build a value of type {!t}. Unlike the KZG {!Dal.parameters}
    there is no [number_of_shards] (ZODA disseminates rows/columns, not shards);
    [redundancy_factor] is the per-dimension inverse rate ([1/ρ]) and the square
    geometry ([n], [m = redundancy_factor·n], …) is derived by {!make}. *)
type parameters = {redundancy_factor : int; page_size : int; slot_size : int}

(** An encoding for values of type {!type-parameters}. *)
val parameters_encoding : parameters Data_encoding.t

(** [make parameters] precomputes the values needed by the cryptographic
    primitives of this module. *)
val make : parameters -> (t, [> `Fail of string]) result

(** [parameters t] returns the parameters [t] was initialised with. *)
val parameters : t -> parameters

(** [number_of_rows t] is the number of rows [m = redundancy_factor·n] of the
    extended square [Z] — the count of row-lines per slot (and, for square data,
    the topic-index space size per dimension before bucketing). *)
val number_of_rows : t -> int

(** [number_of_columns t] is the number of columns [m'] of the extended square
    [Z] — the count of column-lines per slot. *)
val number_of_columns : t -> int

(** A Merkle root of [Z] — the row-root or the column-root. *)
type line_root

module Line_root : sig
  (** An encoding for a line-root. *)
  val encoding : line_root Data_encoding.t

  val to_bytes : line_root -> bytes

  val of_bytes_opt : bytes -> line_root option

  val zero : line_root

  val equal : line_root -> line_root -> bool

  val compare : line_root -> line_root -> int

  val pp : Format.formatter -> line_root -> unit
end

(** The durable commitment: both Merkle roots of [Z], the [row_root] and the
    [col_root]. Both are retained on-chain so page proofs (against [row_root])
    and column-line trap denunciations (against [col_root]) verify against
    durable state during the attestation and denunciation windows. *)
type commitment = {row_root : line_root; col_root : line_root}

module Commitment : sig
  (** An encoding for a commitment. *)
  val encoding : commitment Data_encoding.t

  val zero : commitment

  val equal : commitment -> commitment -> bool

  val pp : Format.formatter -> commitment -> unit
end

(** [proof_digest = H(u ‖ u')], pinning the off-chain proof vectors on-chain so
    the encoder cannot equivocate (transient; attestation window only). *)
type proof_digest

(** The on-chain bundle carried by the publish operation during the attestation
    window. Durable code never holds the bundle itself; only its [commitment]
    (both roots) survives, copied into the slot header. *)
type publication_commitment = {
  commitment : commitment;
  proof_digest : proof_digest;
}

(** An encoding for a {!type-publication_commitment}. *)
val publication_commitment_encoding : publication_commitment Data_encoding.t

(** [verify_publication_commitment t pc] is the {b structural} validity check
    (design §1: no on-chain encoding check at publish) — it confirms the bundle
    parses as two Merkle roots and a digest of the right sizes. It does {b not}
    check encoding correctness (that is the proximity test, established at
    attestation). *)
val verify_publication_commitment : t -> publication_commitment -> bool

(** A rollup page: [page_size] contiguous raw slot bytes (the [page_index]-th
    [page_size]-byte chunk of the slot), exactly as a rollup reveals it. These
    bytes correspond to an aligned block of cells from one data row of [Z]; the
    byte↔cell packing is internal to {!val:verify_page}. *)
type page = bytes

(** A page proof: the in-row Merkle path to the row's inner cell-tree root, plus
    the row-to-[Z] path to the durable [commitment] (row-root). *)
type page_proof

(** An encoding for a {!type-page_proof}. *)
val page_proof_encoding : page_proof Data_encoding.t

(** [pages_per_slot t] returns the number of pages per slot. *)
val pages_per_slot : t -> int

(** [verify_page t commitment ~page_index page page_proof] is [Ok ()] iff [page]
    (the [page_size] raw slot bytes) is the [page_index]-th page of the slot
    committed by [commitment]: the raw bytes are packed into their cells and
    Merkle-included against the row-root (design §2).

    Fails if the page index is out of range or [page] is not [page_size] bytes
    long. *)
val verify_page :
  t ->
  commitment ->
  page_index:int ->
  page ->
  page_proof ->
  ( unit,
    [> `Invalid_page | `Page_index_out_of_range | `Page_length_mismatch] )
  result

(** {2 Lines & trap denunciation (design §3)} — the sibling of the KZG
    [verify_shard] / [share_is_trap] pair, substituting a whole row/column of
    [Z] for a shard. This is the verifier subset the protocol needs to slash a
    baker that attested a slot one of whose assigned lines is a trap for it
    (step 12): given the durable on-chain {!type:commitment}, confirm the
    denounced line is the committed one and that it is a trap for the attester. *)

(** Whether a {!type:line} is a row or a column of [Z]. *)
type line_kind = Row | Col

(** A whole row or column of [Z] with the Merkle path to the corresponding root
    in the {!type:commitment} — the on-the-wire unit (design §4) and the payload
    of a trap denunciation. *)
type line

(** An encoding for a {!type:line} (used by the denunciation operation). *)
val line_encoding : line Data_encoding.t

(** [line_kind line] is whether [line] is a [Row] or a [Col]. *)
val line_kind : line -> line_kind

(** [line_index line] is [line]'s index within its dimension. *)
val line_index : line -> int

(** [verify_line t commitment line] is [true] iff [line]'s cells verify against
    [commitment]'s [row_root] (for a [Row]) or [col_root] (for a [Col]) via its
    Merkle path — the Merkle-inclusion check confirming [line] is the committed
    one. Not the proximity test (which needs the off-chain proof vectors and is
    established at attestation, design §3). Mirrors the KZG [verify_shard]. *)
val verify_line : t -> commitment -> line -> bool

(** [line_is_trap delegate ~commitment line ~traps_fraction] is [true] iff
    [line] of the slot committed by [commitment] is a trap for [delegate], i.e.
    [Blake2B(delegate ‖ line_preimage ~commitment line)] read as a
    big-endian natural is [<= traps_fraction * 2 ^ |hash|]. Byte-for-byte the
    predicate the node uses to abstain (step 11), so the protocol slashes on
    exactly the traps a baker can see. Mirrors the KZG [share_is_trap]. *)
val line_is_trap :
  Signature.Public_key_hash.t ->
  commitment:commitment ->
  line ->
  traps_fraction:Q.t ->
  (bool, [> `Decoding_error]) result
