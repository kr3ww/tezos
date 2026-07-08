(*****************************************************************************)
(*                                                                           *)
(* SPDX-License-Identifier: MIT                                              *)
(* SPDX-FileCopyrightText: 2026 Nomadic Labs <contact@nomadic-labs.com>      *)
(*                                                                           *)
(*****************************************************************************)

(* Thin OCaml shim over the vendored [starkdal]/[zoda] ZODA crypto, reached
   through the FFI binding [Octez_starkdal.Starkdal_gen]. Field data crosses the
   FFI as raw little-endian bytes (4 bytes per base-field cell, 32 bytes per
   Merkle root / digest); this module owns the byte<->field packing and the
   data-encoding of the wire types. There is no SRS. *)

module S = Octez_starkdal.Starkdal_gen

type parameters = Dal_config.parameters = {
  redundancy_factor : int;
  page_size : int;
  slot_size : int;
}

let parameters_encoding = Dal_config.parameters_encoding

(* ── byte <-> field-cell packing ──────────────────────────────────────────
   A KoalaBear cell holds < 31 bits (2^30 < p < 2^31), so we pack 30 data bits
   per cell, LSB-first, and serialise each cell as a 4-byte little-endian u32
   (< 2^30, hence a valid field element; the FFI treats the bytes opaquely, so
   the pair is mutually inverse regardless of the field's internal form). *)

let bits_per_cell = 30

let cell_mask = (1 lsl bits_per_cell) - 1

let cell_bytes = 4

let root_bytes = 32

let cells_of_slot ~n_cells (slot : bytes) : int array =
  let cells = Array.make n_cells 0 in
  let acc = ref 0 and nbits = ref 0 and ci = ref 0 in
  for i = 0 to Bytes.length slot - 1 do
    acc := !acc lor (Char.code (Bytes.get slot i) lsl !nbits) ;
    nbits := !nbits + 8 ;
    while !nbits >= bits_per_cell && !ci < n_cells do
      cells.(!ci) <- !acc land cell_mask ;
      acc := !acc lsr bits_per_cell ;
      nbits := !nbits - bits_per_cell ;
      incr ci
    done
  done ;
  if !nbits > 0 && !ci < n_cells then cells.(!ci) <- !acc land cell_mask ;
  cells

let slot_of_cells ~slot_size (cells : int array) : bytes =
  let slot = Bytes.make slot_size '\000' in
  let acc = ref 0 and nbits = ref 0 and bi = ref 0 in
  Array.iter
    (fun c ->
      (* stop accumulating once the slot is full: [nbits] would otherwise grow
         past [Sys.int_size], where [lsl] is unspecified *)
      if !bi < slot_size then (
        acc := !acc lor ((c land cell_mask) lsl !nbits) ;
        nbits := !nbits + bits_per_cell ;
        while !nbits >= 8 && !bi < slot_size do
          Bytes.set slot !bi (Char.chr (!acc land 0xff)) ;
          acc := !acc lsr 8 ;
          nbits := !nbits - 8 ;
          incr bi
        done))
    cells ;
  slot

(* cell values <-> the FFI's little-endian 4-byte representation *)
let cells_to_field_bytes (cells : int array) : bytes =
  let b = Bytes.create (Array.length cells * cell_bytes) in
  Array.iteri
    (fun i c -> Bytes.set_int32_le b (i * cell_bytes) (Int32.of_int c))
    cells ;
  b

let field_cell_at (field_bytes : bytes) (i : int) : int =
  Int32.to_int (Bytes.get_int32_le field_bytes (i * cell_bytes)) land cell_mask

(* ── geometry ─────────────────────────────────────────────────────────────*)

type t = {
  parameters : parameters;
  n : int; (* data rows *)
  n_prime : int; (* data columns *)
  m : int; (* rows of Z = redundancy_factor * n *)
  m_prime : int; (* columns of Z *)
  cells_per_page : int;
  blocks_per_row : int; (* n_prime / cells_per_page *)
}

let is_pow2 x = x > 0 && x land (x - 1) = 0

let rec next_pow2 x = if x <= 1 then 1 else 2 * next_pow2 ((x + 1) / 2)

let make (parameters : parameters) : (t, [> `Fail of string]) result =
  let {redundancy_factor; page_size; slot_size} = parameters in
  let fail fmt = Format.kasprintf (fun s -> Error (`Fail s)) fmt in
  if redundancy_factor < 2 then fail "redundancy_factor must be >= 2"
  else if redundancy_factor <> 2 then
    (* The zoda backend encodes at rate 1/2 only (m = 2n is hard-coded in
       [starkdal_encode]); accepting another factor here would make the derived
       geometry (m = r·n) disagree with the actual encoding — [extract_line]
       would accept indices the FFI rejects and [reconstruct_from_lines] would
       pass wrong evaluation-domain sizes to the decoder. *)
    fail "redundancy_factor: only 2 is supported by the zoda backend"
  else if slot_size <= 0 || page_size <= 0 then
    fail "slot/page size must be > 0"
  else
    (* square data; n a power of two >= 32 holding ceil(slot bits / 30) cells *)
    let needed_cells = ((slot_size * 8) + bits_per_cell - 1) / bits_per_cell in
    let side =
      next_pow2 (int_of_float (ceil (sqrt (float_of_int needed_cells))))
    in
    let n = max 32 side in
    let n_prime = n in
    let m = redundancy_factor * n in
    let m_prime = redundancy_factor * n_prime in
    (* a page is an aligned power-of-two block of cells dividing a data row *)
    let want = max 1 (((page_size * 8) + bits_per_cell - 1) / bits_per_cell) in
    let cells_per_page =
      let p = next_pow2 want in
      if p > n_prime then n_prime else p
    in
    if not (is_pow2 cells_per_page && n_prime mod cells_per_page = 0) then
      fail "page size does not yield a power-of-two cell count dividing n'"
    else if page_size * 8 <> cells_per_page * bits_per_cell then
      (* A rollup consumes a page as [page_size] contiguous raw slot bytes, but a
         page Merkle-commits to [cells_per_page] field cells of [bits_per_cell]
         bits each. The two views coincide byte-for-byte — so a raw page can be
         mapped losslessly to/from the committed cells (design §2 "page bytes
         <-> slot bytes") — iff a page's cells hold exactly [page_size] bytes,
         i.e. [page_size*8 = cells_per_page*bits_per_cell]. Reject a misconfigured
         [page_size] at init rather than serve pages a rollup cannot verify.
         Valid page sizes are thus {15, 30, 60, 120, ...}. *)
      fail
        "invalid page_size %d: a ZODA page commits to %d field cells of %d \
         bits, so page_size*8 must equal %d (= cells_per_page*bits_per_cell)"
        page_size
        cells_per_page
        bits_per_cell
        (cells_per_page * bits_per_cell)
    else
      Ok
        {
          parameters;
          n;
          n_prime;
          m;
          m_prime;
          cells_per_page;
          blocks_per_row = n_prime / cells_per_page;
        }

let parameters t = t.parameters

let data_rows t = t.n

let data_columns t = t.n_prime

let number_of_rows t = t.m

let number_of_columns t = t.m_prime

let pages_per_slot t = t.n * t.blocks_per_row

(* ── slots and the data square ────────────────────────────────────────────*)

type slot = bytes

type matrix = bytes (* n * n' cells, the FFI-ready field bytes *)

let matrix_from_slot t (slot : slot) :
    (matrix, [> `Slot_wrong_size of string]) result =
  if Bytes.length slot <> t.parameters.slot_size then
    Error
      (`Slot_wrong_size
         (Format.sprintf
            "expected %d bytes, got %d"
            t.parameters.slot_size
            (Bytes.length slot)))
  else
    let cells = cells_of_slot ~n_cells:(t.n * t.n_prime) slot in
    Ok (cells_to_field_bytes cells)

let slot_from_matrix t (matrix : matrix) : slot =
  let n_cells = t.n * t.n_prime in
  let cells = Array.init n_cells (fun i -> field_cell_at matrix i) in
  slot_of_cells ~slot_size:t.parameters.slot_size cells

(* ── digests (Merkle roots, proof digest) ─────────────────────────────────*)

module type DIGEST = sig
  type t

  val encoding : t Data_encoding.t

  val to_bytes : t -> bytes

  val of_bytes_opt : bytes -> t option

  val pp : Format.formatter -> t -> unit

  val equal : t -> t -> bool

  val compare : t -> t -> int
end

(* All three digest types are 32-byte BLAKE3 outputs; one functor body. *)
module Digest () : sig
  include DIGEST with type t = bytes

  val zero : t
end = struct
  type t = bytes

  let encoding = Data_encoding.Fixed.bytes root_bytes

  let to_bytes t = t

  let of_bytes_opt b = if Bytes.length b = root_bytes then Some b else None

  let pp fmt b = Bytes.iter (fun c -> Format.fprintf fmt "%02x" (Char.code c)) b

  let equal = Bytes.equal

  let compare = Bytes.compare

  let zero = Bytes.make root_bytes '\000'
end

type line_root = bytes

module Line_root = struct
  include Digest ()
end

type commitment = {row_root : line_root; col_root : line_root}

module Commitment = struct
  type t = commitment

  let encoding =
    let open Data_encoding in
    conv
      (fun {row_root; col_root} -> (row_root, col_root))
      (fun (row_root, col_root) -> {row_root; col_root})
      (obj2
         (req "row_root" Line_root.encoding)
         (req "col_root" Line_root.encoding))

  let equal c1 c2 =
    Line_root.equal c1.row_root c2.row_root
    && Line_root.equal c1.col_root c2.col_root

  let compare c1 c2 =
    match Line_root.compare c1.row_root c2.row_root with
    | 0 -> Line_root.compare c1.col_root c2.col_root
    | c -> c

  let zero = {row_root = Line_root.zero; col_root = Line_root.zero}

  let pp fmt {row_root; col_root} =
    Format.fprintf
      fmt
      "row_root: %a, col_root: %a"
      Line_root.pp
      row_root
      Line_root.pp
      col_root
end

type proof_digest = bytes

module Proof_digest : DIGEST with type t = proof_digest = Digest ()

type publication_commitment = {
  commitment : commitment;
  proof_digest : proof_digest;
}

let publication_commitment_encoding =
  let open Data_encoding in
  conv
    (fun {commitment; proof_digest} -> (commitment, proof_digest))
    (fun (commitment, proof_digest) -> {commitment; proof_digest})
    (obj2
       (req "commitment" Commitment.encoding)
       (req "proof_digest" Proof_digest.encoding))

let verify_publication_commitment _t (pc : publication_commitment) =
  (* structural only (design §1): three well-sized digests. *)
  Bytes.length pc.commitment.row_root = root_bytes
  && Bytes.length pc.commitment.col_root = root_bytes
  && Bytes.length pc.proof_digest = root_bytes

(* ── proof vectors ────────────────────────────────────────────────────────*)

type proof_vectors = {u : bytes; u' : bytes}

let proof_vectors_encoding =
  let open Data_encoding in
  conv
    (fun {u; u'} -> (u, u'))
    (fun (u, u') -> {u; u'})
    (obj2 (req "u" bytes) (req "u_prime" bytes))

let proof_digest_of_vectors {u; u'} : proof_digest =
  S.starkdal_proof_digest ~u ~u_prime:u'

let check_proof_digest digest pv =
  Bytes.equal digest (proof_digest_of_vectors pv)

(* ── lines ────────────────────────────────────────────────────────────────*)

type line_kind = Row | Col

type line = {kind : line_kind; index : int; cells : bytes; path : bytes}

let line_kind_encoding = Data_encoding.string_enum [("row", Row); ("col", Col)]

let line_encoding =
  let open Data_encoding in
  conv
    (fun {kind; index; cells; path} -> (kind, index, cells, path))
    (fun (kind, index, cells, path) -> {kind; index; cells; path})
    (obj4
       (req "kind" line_kind_encoding)
       (req "index" int31)
       (req "cells" bytes)
       (req "path" bytes))

let line_kind {kind; _} = kind

let line_index {index; _} = index

let line_cells {cells; _} = cells

(* ── pages ────────────────────────────────────────────────────────────────*)

type page = bytes

type page_proof = {in_row_path : bytes; row_path : bytes}

let page_proof_encoding =
  let open Data_encoding in
  conv
    (fun {in_row_path; row_path} -> (in_row_path, row_path))
    (fun (in_row_path, row_path) -> {in_row_path; row_path})
    (obj2 (req "in_row_path" bytes) (req "row_path" bytes))

(* A page crosses the public API as [page_size] contiguous raw slot bytes — the
   form a rollup consumes and reveals — but it Merkle-commits to [cells_per_page]
   field cells (each carrying [bits_per_cell] data bits). The [make] alignment
   check ([page_size*8 = cells_per_page*bits_per_cell]) makes these two views
   mutually inverse, so we pack/unpack here and keep the field-cell form internal
   to the FFI boundary (design §2 "page bytes <-> slot bytes"). *)
let raw_page_of_field_bytes (geom : t) (field_bytes : bytes) : page =
  let cells =
    Array.init geom.cells_per_page (fun i -> field_cell_at field_bytes i)
  in
  slot_of_cells ~slot_size:geom.parameters.page_size cells

let field_bytes_of_raw_page (geom : t) (page : page) : bytes =
  cells_to_field_bytes (cells_of_slot ~n_cells:geom.cells_per_page page)

(* ── encoding (prover side) ───────────────────────────────────────────────*)

type encoding = {handle : S.encoding; geom : t}

let encode t (slot : slot) :
    ( encoding * publication_commitment * proof_vectors,
      [> `Slot_wrong_size of string | `Fail of string] )
    result =
  match matrix_from_slot t slot with
  | Error e ->
      (Error e :> (_, [> `Slot_wrong_size of string | `Fail of string]) result)
  | Ok matrix -> (
      match S.starkdal_encode matrix t.n t.n_prime t.cells_per_page with
      | Error e -> Error (`Fail e)
      | Ok handle ->
          let row_root = S.starkdal_row_root handle in
          let col_root = S.starkdal_col_root handle in
          let commitment = {row_root; col_root} in
          let u = S.starkdal_proof_u handle in
          let u' = S.starkdal_proof_u_prime handle in
          let proof_vectors = {u; u'} in
          let proof_digest = proof_digest_of_vectors proof_vectors in
          let pc = {commitment; proof_digest} in
          Ok ({handle; geom = t}, pc, proof_vectors))

let extract_line {handle; geom} ~kind ~index :
    (line, [> `Index_out_of_range of string]) result =
  let bound = match kind with Row -> geom.m | Col -> geom.m_prime in
  if index < 0 || index >= bound then
    Error
      (`Index_out_of_range
         (Format.sprintf "line index %d out of range [0,%d)" index bound))
  else
    let opened =
      match kind with
      | Row -> S.starkdal_open_row handle index
      | Col -> S.starkdal_open_col handle index
    in
    match opened with
    | Error e -> Error (`Index_out_of_range e)
    | Ok (cells, path) -> Ok {kind; index; cells; path}

let verify_line t (commitment : commitment) (line : line) : bool =
  (* Reject out-of-range indices here: the Merkle fold alone does not bind the
     index beyond the tree depth (a line valid at [i] would also fold to the
     root at [i + m], [i + 2m], ...). *)
  let bound = match line.kind with Row -> t.m | Col -> t.m_prime in
  if line.index < 0 || line.index >= bound then false
  else
    let r =
      match line.kind with
      | Row ->
          S.starkdal_verify_row_line
            ~row_root:commitment.row_root
            ~index:line.index
            ~cells:line.cells
            ~path:line.path
            ~cells_per_page:t.cells_per_page
      | Col ->
          S.starkdal_verify_col_line
            ~col_root:commitment.col_root
            ~index:line.index
            ~cells:line.cells
            ~path:line.path
    in
    match r with Ok b -> b | Error _ -> false

let verify_line_proximity t (pc : publication_commitment) (pv : proof_vectors)
    (line : line) : bool =
  let bound = match line.kind with Row -> t.m | Col -> t.m_prime in
  if line.index < 0 || line.index >= bound then false
  else
    let r =
      match line.kind with
      | Row ->
          S.starkdal_verify_row_proximity
            ~root_rows:pc.commitment.row_root
            ~root_cols:pc.commitment.col_root
            ~u:pv.u
            ~index:line.index
            ~cells:line.cells
      | Col ->
          S.starkdal_verify_col_proximity
            ~root_rows:pc.commitment.row_root
            ~root_cols:pc.commitment.col_root
            ~u_prime:pv.u'
            ~index:line.index
            ~cells:line.cells
    in
    match r with Ok b -> b | Error _ -> false

let verify_proof_vectors _t (pc : publication_commitment) (pv : proof_vectors) :
    bool =
  match
    S.starkdal_verify_proof_cross_check
      ~root_rows:pc.commitment.row_root
      ~root_cols:pc.commitment.col_root
      ~u:pv.u
      ~u_prime:pv.u'
  with
  | Ok b -> b
  | Error _ -> false

let reconstruct_from_lines t (lines : line list) :
    (slot, [> `Not_enough_lines of string | `Fail of string]) result =
  (* Erasure-decode the slot from any [n] distinct rows OR any [n'] distinct
     columns of [Z] (systematic or parity), via the FFI — whichever dimension
     first reaches its threshold (rows preferred on a tie). Wrong-length lines
     are dropped: the FFI parses the concatenated lines as fixed-size chunks, so
     a wrong-length line would misalign every line after it and silently corrupt
     the decode. *)
  let row_bytes = t.m_prime * cell_bytes in
  let col_bytes = t.m * cell_bytes in
  (* Distinct, in-range, correctly-sized lines of one [kind]. *)
  let collect kind ~len ~bound =
    let seen = Hashtbl.create t.n in
    List.iter
      (fun (line : line) ->
        if
          line.kind = kind
          && (not (Hashtbl.mem seen line.index))
          && line.index >= 0 && line.index < bound
          && Bytes.length line.cells = len
        then Hashtbl.add seen line.index line.cells)
      lines ;
    Hashtbl.fold (fun i cells acc -> (i, cells) :: acc) seen []
  in
  let rows = collect Row ~len:row_bytes ~bound:t.m in
  let cols = collect Col ~len:col_bytes ~bound:t.m_prime in
  (* Pack the first [count] chosen lines into (indices, concatenated cells). *)
  let pack chosen count =
    let chosen = List.filteri (fun i _ -> i < count) chosen in
    let indices = Bytes.create (count * 4) in
    let buf =
      Buffer.create
        (count * match chosen with (_, c) :: _ -> Bytes.length c | [] -> 0)
    in
    List.iteri
      (fun i (idx, cells) ->
        Bytes.set_int32_le indices (i * 4) (Int32.of_int idx) ;
        Buffer.add_bytes buf cells)
      chosen ;
    (indices, Buffer.to_bytes buf)
  in
  let finish = function
    | Error e -> Error (`Fail e)
    | Ok data -> Ok (slot_from_matrix t data)
  in
  if List.compare_length_with rows t.n >= 0 then
    let indices, rows = pack rows t.n in
    finish
      (S.starkdal_decode_rows
         ~indices
         ~rows
         ~n:t.n
         ~n_prime:t.n_prime
         ~m:t.m
         ~m_prime:t.m_prime)
  else if List.compare_length_with cols t.n_prime >= 0 then
    let indices, cols = pack cols t.n_prime in
    finish
      (S.starkdal_decode_cols
         ~indices
         ~cols
         ~n:t.n
         ~n_prime:t.n_prime
         ~m:t.m
         ~m_prime:t.m_prime)
  else
    Error
      (`Not_enough_lines
         (Format.sprintf
            "need %d distinct rows or %d distinct columns, got %d rows and %d \
             columns"
            t.n
            t.n_prime
            (List.length rows)
            (List.length cols)))

let open_page {handle; geom} ~page_index :
    (page * page_proof, [> `Page_index_out_of_range]) result =
  let pages = geom.n * geom.blocks_per_row in
  if page_index < 0 || page_index >= pages then Error `Page_index_out_of_range
  else
    let row = page_index / geom.blocks_per_row in
    let block = page_index mod geom.blocks_per_row in
    match
      S.starkdal_open_page
        handle
        ~row
        ~page_index:block
        ~cells_per_page:geom.cells_per_page
    with
    | Error _ -> Error `Page_index_out_of_range
    | Ok (cells, in_row_path, row_path) ->
        (* [cells] are the page's field cells; expose them as the [page_size] raw
           slot bytes a rollup consumes (== [slot.[page_index*page_size ..]]). *)
        Ok (raw_page_of_field_bytes geom cells, {in_row_path; row_path})

(* ── verifier ─────────────────────────────────────────────────────────────*)

module type VERIFIER = sig
  type t

  type commitment

  type page = bytes

  type page_proof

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

let verify_page t commitment ~page_index (page : page) (proof : page_proof) :
    ( unit,
      [> `Invalid_page | `Page_index_out_of_range | `Page_length_mismatch] )
    result =
  let pages = t.n * t.blocks_per_row in
  if page_index < 0 || page_index >= pages then Error `Page_index_out_of_range
  else if Bytes.length page <> t.parameters.page_size then
    Error `Page_length_mismatch
  else
    let row = page_index / t.blocks_per_row in
    let block = page_index mod t.blocks_per_row in
    match
      S.starkdal_verify_page
        ~row_root:commitment.row_root
        ~row
        ~page_index:block
        ~cells_per_page:t.cells_per_page
        ~cells:(field_bytes_of_raw_page t page)
        ~in_row_path:proof.in_row_path
        ~row_path:proof.row_path
    with
    | Ok true -> Ok ()
    | Ok false -> Error `Invalid_page
    | Error _ -> Error `Invalid_page

module Verifier = struct
  type nonrec t = t

  type nonrec commitment = commitment

  type page = bytes

  type nonrec page_proof = page_proof

  let verify_page = verify_page
end

(* ── test fixtures ────────────────────────────────────────────────────────*)

module Internal_for_tests = struct
  let parameters () =
    (* n = n' = 32 (the minimum), so data capacity = 32*32*30/8 = 3840 B;
       cells_per_page = 4 (a power of two dividing 32). *)
    {redundancy_factor = 2; page_size = 15; slot_size = 1024}

  let ensure_validity p = match make p with Ok _ -> true | Error _ -> false

  let generate_slot t ~state =
    Bytes.init t.parameters.slot_size (fun _ ->
        Char.chr (Char.code 'a' + Random.State.int state 26))

  let dummy_root ~state =
    Bytes.init root_bytes (fun _ -> Char.chr (Random.State.int state 256))

  let dummy_commitment ~state () =
    {row_root = dummy_root ~state; col_root = dummy_root ~state}

  let dummy_page_proof ~state () =
    {
      in_row_path =
        Bytes.init root_bytes (fun _ -> Char.chr (Random.State.int state 256));
      row_path =
        Bytes.init root_bytes (fun _ -> Char.chr (Random.State.int state 256));
    }

  let make_line kind ~index ~cells ~path = {kind; index; cells; path}

  let line_parts {cells; path; _} = (cells, path)
end
