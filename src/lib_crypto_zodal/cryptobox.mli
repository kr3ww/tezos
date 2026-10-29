(*****************************************************************************)
(*                                                                           *)
(* SPDX-License-Identifier: MIT                                              *)
(* SPDX-FileCopyrightText: 2026 Nomadic Labs <contact@nomadic-labs.com>      *)
(*                                                                           *)
(*****************************************************************************)

(** {1 Cryptography for the post-quantum Data Availability Layer (ZODA)}

    This is the ZODA sibling of {!Tezos_crypto_dal.Cryptobox} (the KZG DAL). It
    keeps the same module name and rough shape so consumers port with minimal
    churn, but swaps the 1-D/KZG vocabulary for the 2-D/tensor one:

    - a slot becomes an [n × n'] data square [X̃] of base-field cells, RS-encoded
      in {e both} dimensions into the extended square [Z] (rate [1/redundancy_factor]
      per dimension);
    - the commitment is two Merkle roots ([row_root], [col_root]) plus two
      extension-field {!type:proof_vectors} [(u, u')] — hash-based, {b no trusted
      setup and no pairings} (so there is no SRS anywhere in this library);
    - the wire/verification unit is a whole {!type:line} (a row or column of [Z]),
      which self-certifies against a root by a Merkle path;
    - a rollup {!type:page} is a contiguous chunk of [X̃] cells, opened as a
      Merkle inclusion against [row_root] (no codeword check, no pairing).

    Design authority: [dal-pq-notes/design.md] §1–§5. The cryptographic backend
    is the vendored [starkdal]/[zoda] crate, reached over FFI
    ([Tezos_starkdal], i.e. [octez-starkdal]).

    {2 The commitment}

    The durable {!type:commitment} bundles both Merkle roots of [Z] (the
    [row_root] and the [col_root]); both are retained on-chain so page proofs
    (against [row_root]) and column-line trap denunciations (against [col_root])
    verify against durable state. Only the {!type:proof_digest} is transient: it
    lives in the on-chain {!type:publication_commitment} for the attestation
    window and is dropped from the durable header afterwards. *)

type parameters = Dal_config.parameters = {
  redundancy_factor : int;
  page_size : int;
  slot_size : int;
}

(** Validated parameters plus the values derived from them (the data and
    codeword side lengths, page geometry). Built by {!val:make}. *)
type t

val parameters_encoding : parameters Data_encoding.t

(** [make parameters] validates [parameters] and derives the square geometry
    ([n], [n'], [m = redundancy_factor·n], [m'], cells-per-page). Fails with
    [`Fail msg] if the parameters are inconsistent: e.g. the page size does not
    yield a power-of-two cell count dividing [n'], or it violates the page-byte
    alignment [page_size*8 = cells_per_page*30] required for a raw page to map
    losslessly to its committed cells (so valid page sizes are {15, 30, 60, …}).
    There is {b no SRS} to load. *)
val make : parameters -> (t, [> `Fail of string]) result

val parameters : t -> parameters

(** {2 Derived geometry} — replaces the KZG [number_of_shards]; nothing here is
    a stored constant, all are functions of {!val:make}'s result. *)

(** [n], the number of data rows. *)
val data_rows : t -> int

(** [n'], the number of data columns. *)
val data_columns : t -> int

(** [m = redundancy_factor · n], the number of rows of [Z] (a first-class,
    independently fetchable line). *)
val number_of_rows : t -> int

(** [m' = redundancy_factor · n'], the number of columns of [Z]. *)
val number_of_columns : t -> int

(** Number of rollup pages per slot. A page is an aligned power-of-two block
    of [X̃] cells (the smallest such block holding [page_size] bytes), so this
    is [n · (n' / cells_per_page)] — the data square tiled by pages — not
    [slot_size / page_size]. *)
val pages_per_slot : t -> int

(** {2 Slots and the data square} *)

(** A slot is a byte sequence of length [parameters.slot_size]. *)
type slot = bytes

(** The [n × n'] data square [X̃] of base-field cells, packed from a slot. Its
    byte layout is owned by {!val:matrix_from_slot} / {!val:slot_from_matrix},
    which are mutually inverse on (padded) slots. *)
type matrix

(** [matrix_from_slot t slot] packs [slot] into the data square (≈30 data bits
    per KoalaBear cell). Fails with [`Slot_wrong_size] if [Bytes.length slot]
    differs from [parameters.slot_size]. *)
val matrix_from_slot :
  t -> slot -> (matrix, [> `Slot_wrong_size of string]) result

(** Inverse of {!val:matrix_from_slot}: [slot_from_matrix t (matrix_from_slot t s) = s]. *)
val slot_from_matrix : t -> matrix -> slot

(** {2 Commitment and the publication bundle (design §1)} *)

(** Hashes (Merkle roots, the proof digest) — 32-byte BLAKE3 digests. *)
module type DIGEST = sig
  type t

  val encoding : t Data_encoding.t

  val to_bytes : t -> bytes

  val of_bytes_opt : bytes -> t option

  val pp : Format.formatter -> t -> unit

  val equal : t -> t -> bool

  val compare : t -> t -> int
end

(** A Merkle root of the extended square [Z] — the row-root or the column-root.
    Both are 32-byte BLAKE3 digests. *)
type line_root

module Line_root : sig
  include DIGEST with type t = line_root

  val zero : line_root
end

(** The slot commitment: both Merkle roots of [Z], the [row_root] and the
    [col_root]. Both are durable — retained on-chain past the structural publish
    check — so page proofs (against [row_root]) and column-line trap
    denunciations (against [col_root]) verify against trusted state during the
    attestation and denunciation windows. This is what the block header and the
    skip-list cells carry; the rollup {!type:page_proof} opens against
    [row_root]. *)
type commitment = {row_root : line_root; col_root : line_root}

module Commitment : sig
  type t = commitment

  val encoding : t Data_encoding.t

  (** A dummy value (both roots zero); it does not correspond to any valid
      pre-image. *)
  val zero : t

  val equal : t -> t -> bool

  val compare : t -> t -> int

  val pp : Format.formatter -> t -> unit
end

(** [proof_digest = H(len(u) ‖ u ‖ len(u') ‖ u')], pinning the off-chain proof
    vectors on-chain so the encoder cannot equivocate different [(u, u')] to
    different attesters (transient; attestation window only). Length-prefixed,
    so the digest binds the pair, not just the concatenation. *)
type proof_digest

module Proof_digest : DIGEST with type t = proof_digest

(** The on-chain bundle carried by the [Publish_commitment] operation during the
    attestation window: the durable {!type:commitment} (both roots) plus the
    transient [proof_digest]. Durable code keeps only the {!type:commitment}. *)
type publication_commitment = {
  commitment : commitment;
  proof_digest : proof_digest;
}

val publication_commitment_encoding : publication_commitment Data_encoding.t

(** [verify_publication_commitment t pc] is the {b structural} validity check
    (design §1 "no on-chain validity check at publish"): it confirms the bundle
    parses as two Merkle roots + a digest of the right sizes. It does {b not}
    check encoding correctness — that (the proximity test) is established at
    attestation, not here. *)
val verify_publication_commitment : t -> publication_commitment -> bool

(** {2 Proof vectors (off-chain)} *)

(** The two extension-field proof vectors [(u, u')] (the Ligero folds certifying
    [Z] is a genuine tensor codeword). Line-sized, disseminated off-chain on the
    DAL layer — never on-chain. *)
type proof_vectors

val proof_vectors_encoding : proof_vectors Data_encoding.t

(** [proof_digest_of_vectors pv] computes [H(len(u) ‖ u ‖ len(u') ‖ u')]
    (BLAKE3). *)
val proof_digest_of_vectors : proof_vectors -> proof_digest

(** [check_proof_digest digest pv] is [proof_digest_of_vectors pv = digest] —
    the DAL-node message-validation check for a [Proof_vecs] message (design §4). *)
val check_proof_digest : proof_digest -> proof_vectors -> bool

(** {2 Lines (rows/columns of [Z])} — the wire and verification unit (design §4) *)

type line_kind = Row | Col

(** A whole row or column of [Z]: its [kind], [index], the [cells], and the
    Merkle [path] to the corresponding root in the {!type:publication_commitment}. *)
type line

val line_encoding : line Data_encoding.t

val line_kind : line -> line_kind

val line_index : line -> int

(** [line_cells line] is [line]'s data payload — the base-field cells of the
    row/column, {b without} the Merkle [path]. The trap predicate hashes these
    cells {e together with} the slot commitment and the line position; see
    {!Trap.line_preimage}. *)
val line_cells : line -> bytes

(** [verify_line t commitment line] checks [line]'s cells against [row_root]
    (a [Row]) or [col_root] (a [Col]) of [commitment] via its Merkle path. This
    is the per-line gossip-validation check (design §4): it confirms the line is
    the {e committed} one — it is {b not} the proximity test (which folds whole
    lines against [(u, u')] at attestation).

    Takes the durable {!type:commitment} (both roots), not the transient
    {!type:publication_commitment}: the proof digest is irrelevant to a Merkle
    inclusion, and the on-chain state a trap denunciation checks against is the
    commitment alone (design §3). Mirrors the KZG [verify_shard], which likewise
    takes the durable commitment. *)
val verify_line : t -> commitment -> line -> bool

(** {2 Proximity test (attestation; design §3)} — the encoding-correctness check
    a delegate runs over the lines it holds before vouching for a dimension. It
    folds whole lines against the proof vectors [(u, u')], distinct from the
    Merkle-only {!verify_line}: a line can be the committed one yet [Z] still not
    be a genuine tensor codeword. The Fiat–Shamir random vectors are re-derived
    from the two roots in [pc] (not trusted from the prover). *)

(** [verify_line_proximity t pc pv line] folds [line]'s cells against the proof
    vector — [u] for a [Row] (matched against the row-RS-extension at
    [line_index]), [u'] for a [Col] — and is [true] iff they agree. This is the
    per-line slice of the proximity test (design §3); it must be combined with
    {!verify_proof_vectors}, which binds [u] and [u'] together. Returns [false]
    on an out-of-range index. *)
val verify_line_proximity :
  t -> publication_commitment -> proof_vectors -> line -> bool

(** [verify_proof_vectors t pc pv] is the slot-global proof-vector cross-check
    (design §3): it binds [u] and [u'] to each other and to the roots-derived
    randomness, catching an encoder that ships mutually-inconsistent proof
    vectors. Run once per slot; a delegate vouches for a dimension only if this
    holds {e and} every line it is accountable for passes
    {!verify_line_proximity}. *)
val verify_proof_vectors : t -> publication_commitment -> proof_vectors -> bool

(** {2 Pages (rollup refutation) — design §2} *)

(** A page: [page_size] contiguous raw slot bytes — the [page_index]-th
    [page_size]-byte chunk of the slot, exactly the form a rollup consumes and
    reveals. Internally these bytes correspond to an aligned block of
    [cells_per_page] [X̃] cells of one data row of [Z]; the byte↔cell packing is
    hidden behind {!val:open_page}/{!val:verify_page} and made lossless by the
    [make] alignment constraint (design §2 "page bytes <-> slot bytes"). *)
type page = bytes

(** A page proof: the in-row Merkle path (block node → the row's inner cell-tree
    root) plus the row-to-[Z] path (→ [row_root]). *)
type page_proof

val page_proof_encoding : page_proof Data_encoding.t

(** {2 Encoding (prover side)} *)

(** An opaque handle to a freshly encoded square [Z] (the extended matrix, its
    Merkle trees, and the proof vectors). Held by the producer; never crosses the
    wire. Only its derived commitments/lines/pages are disseminated. *)
type encoding

(** [encode t slot] RS-encodes [slot] into [Z] and returns the prover handle
    together with the on-chain {!type:publication_commitment} and the off-chain
    {!type:proof_vectors}. There is no on-chain validity proof (design §1). *)
val encode :
  t ->
  slot ->
  ( encoding * publication_commitment * proof_vectors,
    [> `Slot_wrong_size of string | `Fail of string] )
  result

(** [extract_line encoding ~kind ~index] reads a row/column of [Z] with its
    Merkle path, ready to gossip. *)
val extract_line :
  encoding ->
  kind:line_kind ->
  index:int ->
  (line, [> `Index_out_of_range of string]) result

(** [reconstruct_from_lines t lines] rebuilds the slot from enough lines of
    {e either} dimension: any [n] distinct rows {b or} any [n'] distinct columns
    of [Z] (≈ half a dimension at rate ½). Rows are tried first; column-only
    input decodes through the column-dimension path. Wrong-length, out-of-range
    or duplicate lines are ignored. *)
val reconstruct_from_lines :
  t ->
  line list ->
  (slot, [> `Not_enough_lines of string | `Fail of string]) result

(** [open_page encoding ~page_index] opens the [page_index]-th rollup page — the
    [page_size] raw slot bytes [slot.[page_index*page_size .. +page_size)] — with
    its proof against [row_root]. *)
val open_page :
  encoding ->
  page_index:int ->
  (page * page_proof, [> `Page_index_out_of_range]) result

(** {2 Verifier} — the subset the economic protocol needs (no [Z], no proof
    vectors): page-proof verification against the durable {!type:commitment}.
    Mirrors the KZG [Verifier], backing the protocol-environment [Dal.verify_page]
    (the [starkdal] FFI is the only implementation — no re-implemented Merkle
    walk, no new hash primitive in the environment; design §2/§5). *)
module type VERIFIER = sig
  type t

  type commitment

  type page = bytes

  type page_proof

  (** [verify_page t commitment ~page_index page page_proof] is [Ok ()] iff
      [page] (the [page_size] raw slot bytes) is the [page_index]-th page of the
      slot committed by [commitment]: the raw bytes are packed into their
      [cells_per_page] cells and Merkle-included against [row_root] (design §2).
      [`Page_length_mismatch] if [page] is not [page_size] bytes long. *)
  val verify_page :
    t ->
    commitment ->
    page_index:int ->
    page ->
    page_proof ->
    ( unit,
      [> `Invalid_page | `Page_index_out_of_range | `Page_length_mismatch] )
    result
end

module Verifier :
  VERIFIER
    with type t = t
     and type commitment = commitment
     and type page = page
     and type page_proof = page_proof

include
  VERIFIER
    with type t := t
     and type commitment := commitment
     and type page := page
     and type page_proof := page_proof

(** {2 Test fixtures} *)

module Internal_for_tests : sig
  (** A randomized valid slot of size [parameters.slot_size] (chars ['a'..'z']). *)
  val generate_slot : t -> state:Random.State.t -> slot

  val dummy_commitment : state:Random.State.t -> unit -> commitment

  val dummy_page_proof : state:Random.State.t -> unit -> page_proof

  (** Build a {!type:line} from raw parts — for tests that feed
      arbitrary/malformed bytes through {!val:verify_line}. *)
  val make_line : line_kind -> index:int -> cells:bytes -> path:bytes -> line

  (** The [(cells, path)] of a line — to tamper with them and check rejection. *)
  val line_parts : line -> bytes * bytes

  (** Minimal parameters that exercise the cryptobox in tests. *)
  val parameters : unit -> parameters

  val ensure_validity : parameters -> bool
end
