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

(** The durable commitment: the row-root of [Z]. This is the only part of a
    published commitment that durable (post-attestation) code retains. *)
type commitment

module Commitment : sig
  (** An encoding for a commitment. *)
  val encoding : commitment Data_encoding.t

  val to_bytes : commitment -> bytes

  val of_bytes_opt : bytes -> commitment option

  val zero : commitment

  val equal : commitment -> commitment -> bool

  val compare : commitment -> commitment -> int

  val pp : Format.formatter -> commitment -> unit
end

(** The column-root of [Z]. Retained on-chain in the durable slot header (with
    the row-root) so column-line trap denunciations can verify a column against
    it during the denunciation window. *)
type col_root

module Col_root : sig
  (** An encoding for a column-root. *)
  val encoding : col_root Data_encoding.t

  val to_bytes : col_root -> bytes

  val of_bytes_opt : bytes -> col_root option

  val zero : col_root

  val equal : col_root -> col_root -> bool

  val compare : col_root -> col_root -> int

  val pp : Format.formatter -> col_root -> unit
end

(** [proof_digest = H(u ‖ u')], pinning the off-chain proof vectors on-chain so
    the encoder cannot equivocate (transient; attestation window only). *)
type proof_digest

(** The on-chain bundle carried by the publish operation during the attestation
    window. Durable code never holds the bundle itself; only its [commitment]
    (row-root) and [col_root] fields survive, copied into the slot header. *)
type publication_commitment = {
  commitment : commitment;  (** the durable row-root *)
  col_root : col_root;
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

(** A rollup page: a contiguous chunk of [X̃] cells from one data row of [Z]. *)
type page = bytes

(** A page proof: the in-row Merkle path to the row's inner cell-tree root, plus
    the row-to-[Z] path to the durable [commitment] (row-root). *)
type page_proof

(** An encoding for a {!type-page_proof}. *)
val page_proof_encoding : page_proof Data_encoding.t

(** [pages_per_slot t] returns the number of pages per slot. *)
val pages_per_slot : t -> int

(** [verify_page t commitment ~page_index page page_proof] is [Ok ()] iff [page]
    is the [page_index]-th page of the slot committed by [commitment] (a Merkle
    inclusion of [X̃] cells against the row-root; design §2).

    Fails if the page index is out of range or the page is not of the expected
    length. *)
val verify_page :
  t ->
  commitment ->
  page_index:int ->
  page ->
  page_proof ->
  ( unit,
    [> `Invalid_page | `Page_index_out_of_range | `Page_length_mismatch] )
  result
