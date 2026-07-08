(*****************************************************************************)
(*                                                                           *)
(* SPDX-License-Identifier: MIT                                              *)
(* SPDX-FileCopyrightText: 2026 Nomadic Labs <contact@nomadic-labs.com>      *)
(*                                                                           *)
(*****************************************************************************)

(* Testing
   -------
   Component:    lib_crypto_zodal (ZODA DAL cryptobox)
   Invocation:   dune exec src/lib_crypto_zodal/test/main.exe
   Subject:      unit + property-based tests for the cryptobox, and
                 parse-boundary fuzzing of the OCaml <-> Rust (starkdal) FFI
                 (verifiers must reject untrusted/malformed bytes, never raise). *)

module Q = QCheck2
module Gen = QCheck2.Gen

let params = Cryptobox.Internal_for_tests.parameters ()

let t =
  match Cryptobox.make params with Ok t -> t | Error (`Fail _) -> assert false

let slot_size = params.slot_size

let check b msg = if not b then Alcotest.failf "%s" msg

let encode_ok slot =
  match Cryptobox.encode t slot with Ok r -> r | Error _ -> assert false

(* re-serialisation equality, since the wire types are abstract *)
let roundtrips enc v =
  let b = Data_encoding.Binary.to_bytes_exn enc v in
  let v' = Data_encoding.Binary.of_bytes_exn enc b in
  Bytes.equal b (Data_encoding.Binary.to_bytes_exn enc v')

let random_slot ?(seed = 1) () =
  let state = Random.State.make [|seed|] in
  Cryptobox.Internal_for_tests.generate_slot t ~state

(* Build/inspect abstract wire values through their JSON form (bytes <-> hex
   strings), to forge adversarial variants of honest values. *)
let json_parts enc v =
  match Data_encoding.Json.construct enc v with
  | `O fields ->
      List.map
        (function
          | name, `String hex -> (name, hex) | _ -> Alcotest.fail "json_parts")
        fields
  | _ -> Alcotest.fail "json_parts"

let json_make enc fields =
  Data_encoding.Json.destruct
    enc
    (`O (List.map (fun (name, hex) -> (name, `String hex)) fields))

let flip_first_hex_char s =
  let c = if s.[0] = '0' then "1" else "0" in
  c ^ String.sub s 1 (String.length s - 1)

(* ── unit tests ───────────────────────────────────────────────────────────*)

let test_pack_unpack () =
  List.iter
    (fun slot ->
      match Cryptobox.matrix_from_slot t slot with
      | Error _ -> Alcotest.fail "matrix_from_slot"
      | Ok m ->
          check
            (Bytes.equal (Cryptobox.slot_from_matrix t m) slot)
            "not invertible")
    [
      Bytes.make slot_size '\000';
      Bytes.make slot_size '\255';
      random_slot ();
      (let b = Bytes.make slot_size '\000' in
       Bytes.set b 0 'Z' ;
       Bytes.set b (slot_size - 1) 'Q' ;
       b);
    ]

let test_encode_verify_line () =
  let enc, pc, _pv = encode_ok (random_slot ()) in
  let verify kind index =
    match Cryptobox.extract_line enc ~kind ~index with
    | Ok line ->
        check
          (Cryptobox.verify_line t pc.Cryptobox.commitment line)
          "line should verify"
    | Error _ -> Alcotest.fail "extract_line"
  in
  verify Cryptobox.Row 0 ;
  verify Cryptobox.Row (Cryptobox.number_of_rows t - 1) ;
  verify Cryptobox.Col 1 ;
  verify Cryptobox.Col (Cryptobox.number_of_columns t - 1)

let test_open_verify_page () =
  let slot = random_slot () in
  let enc, pc, _ = encode_ok slot in
  let page_size = params.page_size in
  (* Pages [0] and [5] both fall within [slot_size] (page p covers
     [slot.[p*page_size .. +page_size)]), so we can tie the opened raw page to
     the original slot bytes — the byte↔cell mapping must be transparent. *)
  List.iter
    (fun page_index ->
      match Cryptobox.open_page enc ~page_index with
      | Error _ -> Alcotest.fail "open_page"
      | Ok (page, proof) ->
          check
            (Bytes.length page = page_size)
            "opened page must be page_size raw bytes" ;
          check
            (Bytes.equal
               page
               (Bytes.sub slot (page_index * page_size) page_size))
            "opened page must equal the matching raw slot slice" ;
          check
            (Cryptobox.verify_page
               t
               pc.Cryptobox.commitment
               ~page_index
               page
               proof
            = Ok ())
            "page should verify" ;
          let bad = Bytes.copy page in
          Bytes.set
            bad
            0
            (Char.chr ((Char.code (Bytes.get bad 0) + 1) land 0xff)) ;
          check
            (Cryptobox.verify_page
               t
               pc.Cryptobox.commitment
               ~page_index
               bad
               proof
            <> Ok ())
            "tampered page must be rejected" ;
          check
            (Cryptobox.verify_page
               t
               pc.Cryptobox.commitment
               ~page_index:(page_index + 1)
               page
               proof
            <> Ok ())
            "page at wrong index must be rejected")
    [0; 5]

let test_proof_digest () =
  let _enc, pc, pv = encode_ok (random_slot ()) in
  check
    (Cryptobox.check_proof_digest pc.Cryptobox.proof_digest pv)
    "digest matches" ;
  let _, other_pc, _ = encode_ok (random_slot ~seed:2 ()) in
  check
    (not (Cryptobox.check_proof_digest other_pc.Cryptobox.proof_digest pv))
    "digest of different vectors must not match"

let test_reconstruct () =
  let slot = random_slot () in
  let enc, _, _ = encode_ok slot in
  let data_lines =
    Stdlib.List.init (Cryptobox.data_rows t) (fun i ->
        match Cryptobox.extract_line enc ~kind:Cryptobox.Row ~index:i with
        | Ok l -> l
        | Error _ -> Alcotest.fail "extract")
  in
  match Cryptobox.reconstruct_from_lines t data_lines with
  | Ok s -> check (Bytes.equal s slot) "reconstruct round-trip"
  | Error _ -> Alcotest.fail "reconstruct"

let test_reconstruct_cols () =
  (* the column-dimension mirror of {!test_reconstruct}: rebuild from the n'
     systematic columns alone *)
  let slot = random_slot () in
  let enc, _, _ = encode_ok slot in
  let data_cols =
    Stdlib.List.init (Cryptobox.data_columns t) (fun j ->
        match Cryptobox.extract_line enc ~kind:Cryptobox.Col ~index:j with
        | Ok l -> l
        | Error _ -> Alcotest.fail "extract")
  in
  match Cryptobox.reconstruct_from_lines t data_cols with
  | Ok s -> check (Bytes.equal s slot) "reconstruct round-trip from columns"
  | Error _ -> Alcotest.fail "reconstruct from columns"

let test_encodings_roundtrip () =
  let enc, pc, pv = encode_ok (random_slot ()) in
  check (roundtrips Cryptobox.publication_commitment_encoding pc) "pc encoding" ;
  check
    (roundtrips Cryptobox.proof_vectors_encoding pv)
    "proof_vectors encoding" ;
  (match Cryptobox.extract_line enc ~kind:Cryptobox.Row ~index:0 with
  | Ok line -> check (roundtrips Cryptobox.line_encoding line) "line encoding"
  | Error _ -> Alcotest.fail "extract_line") ;
  match Cryptobox.open_page enc ~page_index:0 with
  | Ok (_page, proof) ->
      check
        (roundtrips Cryptobox.page_proof_encoding proof)
        "page_proof encoding"
  | Error _ -> Alcotest.fail "open_page"

let test_make_validity () =
  check (Result.is_ok (Cryptobox.make params)) "valid params accepted" ;
  let bad r =
    check (Result.is_error (Cryptobox.make r)) "bad params rejected"
  in
  bad {params with redundancy_factor = 1} ;
  (* the zoda backend encodes at rate 1/2 only; other factors would make the
     OCaml geometry (m = r·n) disagree with the actual encoding (m = 2n) *)
  bad {params with redundancy_factor = 3} ;
  bad {params with redundancy_factor = 4} ;
  bad {params with slot_size = 0} ;
  bad {params with page_size = 0} ;
  (* page_size must satisfy page_size*8 = cells_per_page*30 (raw page ↔ cells):
     16 → cells_per_page=8, 8*30=240≠128; 128 → cells_per_page=64, 64*30≠1024 *)
  bad {params with page_size = 16} ;
  bad {params with page_size = 128}

let test_erasure_from_parity () =
  (* reconstruct from the n parity rows only (no systematic data rows) *)
  let slot = random_slot () in
  let enc, _, _ = encode_ok slot in
  let n = Cryptobox.data_rows t and m = Cryptobox.number_of_rows t in
  let lines =
    Stdlib.List.init n (fun k ->
        match
          Cryptobox.extract_line enc ~kind:Cryptobox.Row ~index:(m - n + k)
        with
        | Ok l -> l
        | Error _ -> Alcotest.fail "extract")
  in
  match Cryptobox.reconstruct_from_lines t lines with
  | Ok s -> check (Bytes.equal s slot) "erasure reconstruct from parity rows"
  | Error _ -> Alcotest.fail "reconstruct"

let test_erasure_from_parity_cols () =
  (* reconstruct from the n' parity columns only (no systematic data columns) *)
  let slot = random_slot () in
  let enc, _, _ = encode_ok slot in
  let n_prime = Cryptobox.data_columns t
  and m_prime = Cryptobox.number_of_columns t in
  let lines =
    Stdlib.List.init n_prime (fun k ->
        match
          Cryptobox.extract_line
            enc
            ~kind:Cryptobox.Col
            ~index:(m_prime - n_prime + k)
        with
        | Ok l -> l
        | Error _ -> Alcotest.fail "extract")
  in
  match Cryptobox.reconstruct_from_lines t lines with
  | Ok s -> check (Bytes.equal s slot) "erasure reconstruct from parity columns"
  | Error _ -> Alcotest.fail "reconstruct"

let test_soundness_tamper_line () =
  let enc, pc, _ = encode_ok (random_slot ()) in
  match Cryptobox.extract_line enc ~kind:Cryptobox.Row ~index:0 with
  | Error _ -> Alcotest.fail "extract"
  | Ok line ->
      let cells, path = Cryptobox.Internal_for_tests.line_parts line in
      check
        (Cryptobox.verify_line t pc.Cryptobox.commitment line)
        "honest line verifies" ;
      let bad = Bytes.copy cells in
      Bytes.set bad 0 (Char.chr ((Char.code (Bytes.get bad 0) + 1) land 0xff)) ;
      let tampered =
        Cryptobox.Internal_for_tests.make_line
          Cryptobox.Row
          ~index:0
          ~cells:bad
          ~path
      in
      check
        (not (Cryptobox.verify_line t pc.Cryptobox.commitment tampered))
        "tampered line must be rejected"

(* A line presented under a different index than the one it was opened at must
   be rejected — including indices out of range that alias the honest one
   modulo the Merkle tree size (index + m, index + 2m, ...). *)
let test_line_index_binding () =
  let enc, pc, _ = encode_ok (random_slot ()) in
  let exercise kind bound =
    match Cryptobox.extract_line enc ~kind ~index:0 with
    | Error _ -> Alcotest.fail "extract_line"
    | Ok line ->
        let cells, path = Cryptobox.Internal_for_tests.line_parts line in
        let at index =
          Cryptobox.verify_line
            t
            pc.Cryptobox.commitment
            (Cryptobox.Internal_for_tests.make_line kind ~index ~cells ~path)
        in
        check (at 0) "honest index verifies" ;
        check (not (at 1)) "wrong in-range index rejected" ;
        check (not (at bound)) "alias index (+m) must be rejected" ;
        check (not (at (2 * bound))) "alias index (+2m) must be rejected" ;
        check (not (at (-1))) "negative index must be rejected"
  in
  exercise Cryptobox.Row (Cryptobox.number_of_rows t) ;
  exercise Cryptobox.Col (Cryptobox.number_of_columns t)

(* A line from slot A must not verify under slot B's publication commitment. *)
let test_line_wrong_commitment () =
  let enc_a, pc_a, _ = encode_ok (random_slot ~seed:1 ()) in
  let _enc_b, pc_b, _ = encode_ok (random_slot ~seed:2 ()) in
  List.iter
    (fun kind ->
      match Cryptobox.extract_line enc_a ~kind ~index:0 with
      | Error _ -> Alcotest.fail "extract_line"
      | Ok line ->
          check
            (Cryptobox.verify_line t pc_a.Cryptobox.commitment line)
            "verifies under own pc" ;
          check
            (not (Cryptobox.verify_line t pc_b.Cryptobox.commitment line))
            "must not verify under another slot's pc")
    [Cryptobox.Row; Cryptobox.Col]

(* Tampering with the Merkle path (flip, truncate, extend) must be rejected. *)
let test_soundness_tamper_path () =
  let enc, pc, _ = encode_ok (random_slot ()) in
  List.iter
    (fun kind ->
      match Cryptobox.extract_line enc ~kind ~index:2 with
      | Error _ -> Alcotest.fail "extract_line"
      | Ok line ->
          let cells, path = Cryptobox.Internal_for_tests.line_parts line in
          let rejects ~msg path =
            check
              (not
                 (Cryptobox.verify_line
                    t
                    pc.Cryptobox.commitment
                    (Cryptobox.Internal_for_tests.make_line
                       kind
                       ~index:2
                       ~cells
                       ~path)))
              msg
          in
          let flipped = Bytes.copy path in
          Bytes.set
            flipped
            0
            (Char.chr ((Char.code (Bytes.get flipped 0) + 1) land 0xff)) ;
          rejects ~msg:"flipped path byte rejected" flipped ;
          rejects
            ~msg:"truncated path rejected"
            (Bytes.sub path 0 (Bytes.length path - 32)) ;
          rejects
            ~msg:"extended path rejected"
            (Bytes.cat path (Bytes.make 32 '\000')))
    [Cryptobox.Row; Cryptobox.Col]

(* Duplicate row indices must not count towards the n needed lines. *)
let test_reconstruct_requires_distinct_rows () =
  let enc, _, _ = encode_ok (random_slot ()) in
  let n = Cryptobox.data_rows t in
  let line i =
    match Cryptobox.extract_line enc ~kind:Cryptobox.Row ~index:i with
    | Ok l -> l
    | Error _ -> Alcotest.fail "extract_line"
  in
  let lines = line 0 :: Stdlib.List.init (n - 1) line in
  match Cryptobox.reconstruct_from_lines t lines with
  | Error (`Not_enough_lines _) -> ()
  | Ok _ -> Alcotest.fail "duplicates must not count as distinct rows"
  | Error _ -> Alcotest.fail "expected Not_enough_lines"

(* Duplicate column indices must not count towards the n' needed columns. *)
let test_reconstruct_requires_distinct_cols () =
  let enc, _, _ = encode_ok (random_slot ()) in
  let n_prime = Cryptobox.data_columns t in
  let line j =
    match Cryptobox.extract_line enc ~kind:Cryptobox.Col ~index:j with
    | Ok l -> l
    | Error _ -> Alcotest.fail "extract_line"
  in
  let lines = line 0 :: Stdlib.List.init (n_prime - 1) line in
  match Cryptobox.reconstruct_from_lines t lines with
  | Error (`Not_enough_lines _) -> ()
  | Ok _ -> Alcotest.fail "duplicates must not count as distinct columns"
  | Error _ -> Alcotest.fail "expected Not_enough_lines"

(* Neither dimension reaches its threshold, so reconstruction must fail: n-1
   valid rows (below n), plus two columns (below n') and two rows relabelled to
   a negative / out-of-range index (dropped entirely). *)
let test_reconstruct_ignores_unusable_lines () =
  let enc, _, _ = encode_ok (random_slot ()) in
  let n = Cryptobox.data_rows t in
  let line kind i =
    match Cryptobox.extract_line enc ~kind ~index:i with
    | Ok l -> l
    | Error _ -> Alcotest.fail "extract_line"
  in
  let relabel index l =
    let cells, path = Cryptobox.Internal_for_tests.line_parts l in
    Cryptobox.Internal_for_tests.make_line Cryptobox.Row ~index ~cells ~path
  in
  let rows = Stdlib.List.init (n - 1) (line Cryptobox.Row) in
  let unusable =
    [
      line Cryptobox.Col 0;
      line Cryptobox.Col 1;
      relabel (-1) (line Cryptobox.Row (n - 1));
      relabel (Cryptobox.number_of_rows t) (line Cryptobox.Row (n - 1));
    ]
  in
  match Cryptobox.reconstruct_from_lines t (rows @ unusable) with
  | Error (`Not_enough_lines _) -> ()
  | _ -> Alcotest.fail "unusable lines must not count towards reconstruction"

(* Wrong-length lines must never cause a silently corrupted reconstruction —
   in particular two wrong lengths that compensate each other (so the
   concatenated buffer still has the expected total size). *)
let test_reconstruct_no_silent_corruption () =
  let slot = random_slot () in
  let enc, _, _ = encode_ok slot in
  let n = Cryptobox.data_rows t in
  let line i =
    match Cryptobox.extract_line enc ~kind:Cryptobox.Row ~index:i with
    | Ok l -> l
    | Error _ -> Alcotest.fail "extract_line"
  in
  let resize delta l =
    let cells, path = Cryptobox.Internal_for_tests.line_parts l in
    let cells =
      if delta < 0 then Bytes.sub cells 0 (Bytes.length cells + delta)
      else Bytes.cat cells (Bytes.make delta '\000')
    in
    Cryptobox.Internal_for_tests.make_line
      (Cryptobox.line_kind l)
      ~index:(Cryptobox.line_index l)
      ~cells
      ~path
  in
  let lines =
    Stdlib.List.init n (fun i ->
        if i = 0 then resize (-4) (line 0)
        else if i = 1 then resize 4 (line 1)
        else line i)
  in
  match Cryptobox.reconstruct_from_lines t lines with
  | Ok s ->
      check
        (Bytes.equal s slot)
        "reconstruct must not silently return corrupted data"
  | Error _ -> ()

(* Page proofs: tampering with either Merkle path must be rejected; a page
   must not verify under another slot's commitment; out-of-range indices and
   wrong page lengths must yield their dedicated errors. *)
let test_page_proof_soundness () =
  let enc, pc, _ = encode_ok (random_slot ~seed:1 ()) in
  let _, pc_other, _ = encode_ok (random_slot ~seed:2 ()) in
  match Cryptobox.open_page enc ~page_index:3 with
  | Error _ -> Alcotest.fail "open_page"
  | Ok (page, proof) ->
      let commitment = pc.Cryptobox.commitment in
      check
        (Cryptobox.verify_page t commitment ~page_index:3 page proof = Ok ())
        "honest page verifies" ;
      check
        (Cryptobox.verify_page
           t
           pc_other.Cryptobox.commitment
           ~page_index:3
           page
           proof
        <> Ok ())
        "page must not verify under another slot's commitment" ;
      let parts = json_parts Cryptobox.page_proof_encoding proof in
      let tamper field =
        let forged =
          json_make
            Cryptobox.page_proof_encoding
            (List.map
               (fun (name, hex) ->
                 (name, if name = field then flip_first_hex_char hex else hex))
               parts)
        in
        check
          (Cryptobox.verify_page t commitment ~page_index:3 page forged <> Ok ())
          (field ^ " tamper rejected")
      in
      tamper "in_row_path" ;
      tamper "row_path" ;
      (* a path whose length is not a multiple of 32 does not even parse on
         the Rust side; the FFI error must surface as a rejection, not an Ok *)
      let unparseable =
        json_make
          Cryptobox.page_proof_encoding
          (List.map
             (fun (name, hex) ->
               (name, if name = "in_row_path" then hex ^ "00" else hex))
             parts)
      in
      check
        (Cryptobox.verify_page t commitment ~page_index:3 page unparseable
        <> Ok ())
        "unparseable path rejected" ;
      let pages = Cryptobox.pages_per_slot t in
      check
        (Cryptobox.verify_page t commitment ~page_index:pages page proof
        = Error `Page_index_out_of_range)
        "page_index = pages_per_slot out of range" ;
      check
        (Cryptobox.verify_page t commitment ~page_index:(-1) page proof
        = Error `Page_index_out_of_range)
        "negative page_index out of range" ;
      check
        (Cryptobox.verify_page
           t
           commitment
           ~page_index:3
           (Bytes.sub page 0 (Bytes.length page - 1))
           proof
        = Error `Page_length_mismatch)
        "short page yields Page_length_mismatch"

let test_encode_wrong_size () =
  match Cryptobox.encode t (Bytes.make (slot_size - 1) 'a') with
  | Error (`Slot_wrong_size _) -> ()
  | _ -> Alcotest.fail "expected Slot_wrong_size"

let test_verify_publication_commitment () =
  let _, pc, _ = encode_ok (random_slot ()) in
  check
    (Cryptobox.verify_publication_commitment t pc)
    "honest publication commitment is structurally valid"

(* The proof digest must bind the (u, u') *pair*, not just the concatenation
   u ‖ u': moving a byte across the u/u' boundary must change the digest
   (otherwise the encoder can equivocate different (u, u') splits to different
   attesters against the same on-chain digest — the .mli's stated purpose). *)
let test_proof_digest_binds_split () =
  let _, pc, pv = encode_ok (random_slot ()) in
  let parts = json_parts Cryptobox.proof_vectors_encoding pv in
  let u = Stdlib.List.assoc "u" parts
  and u' = Stdlib.List.assoc "u_prime" parts in
  let lu = String.length u in
  let spliced =
    json_make
      Cryptobox.proof_vectors_encoding
      [
        ("u", String.sub u 0 (lu - 2)); ("u_prime", String.sub u (lu - 2) 2 ^ u');
      ]
  in
  check
    (Cryptobox.check_proof_digest pc.Cryptobox.proof_digest pv)
    "honest digest matches" ;
  check
    (not (Cryptobox.check_proof_digest pc.Cryptobox.proof_digest spliced))
    "digest must bind the (u, u') split"

(* The digest must depend on every part: a flip in u or in u' changes it. *)
let test_proof_digest_sensitivity () =
  let _, pc, pv = encode_ok (random_slot ()) in
  let parts = json_parts Cryptobox.proof_vectors_encoding pv in
  let u = Stdlib.List.assoc "u" parts
  and u' = Stdlib.List.assoc "u_prime" parts in
  let mk u u' =
    json_make Cryptobox.proof_vectors_encoding [("u", u); ("u_prime", u')]
  in
  check
    (not
       (Cryptobox.check_proof_digest
          pc.Cryptobox.proof_digest
          (mk (flip_first_hex_char u) u')))
    "flip in u changes digest" ;
  check
    (not
       (Cryptobox.check_proof_digest
          pc.Cryptobox.proof_digest
          (mk u (flip_first_hex_char u'))))
    "flip in u' changes digest"

(* ── parse-boundary fuzzing (malformed FFI input) ─────────────────────────*)

let no_raise name f =
  try ignore (f ())
  with exn -> Alcotest.failf "%s raised %s" name (Printexc.to_string exn)

let test_malformed_verify_line () =
  let _enc, pc, _ = encode_ok (random_slot ()) in
  let garbage =
    [
      Bytes.empty;
      Bytes.make 1 'x';
      Bytes.make 4 'x';
      Bytes.make 33 'x';
      Bytes.make 4096 'x';
    ]
  in
  List.iter
    (fun kind ->
      List.iter
        (fun cells ->
          List.iter
            (fun path ->
              List.iter
                (fun index ->
                  let line =
                    Cryptobox.Internal_for_tests.make_line
                      kind
                      ~index
                      ~cells
                      ~path
                  in
                  no_raise "verify_line" (fun () ->
                      check
                        (not
                           (Cryptobox.verify_line
                              t
                              pc.Cryptobox.commitment
                              line))
                        "malformed line must not verify"))
                [0; 1; 1_000_000])
            [Bytes.empty; Bytes.make 32 'p'; Bytes.make 100 'p'])
        garbage)
    [Cryptobox.Row; Cryptobox.Col]

let test_malformed_verify_page () =
  let _, pc, _ = encode_ok (random_slot ()) in
  let state = Random.State.make [|7|] in
  let proof = Cryptobox.Internal_for_tests.dummy_page_proof ~state () in
  List.iter
    (fun page ->
      List.iter
        (fun page_index ->
          no_raise "verify_page" (fun () ->
              check
                (Cryptobox.verify_page
                   t
                   pc.Cryptobox.commitment
                   ~page_index
                   page
                   proof
                <> Ok ())
                "malformed page must not verify"))
        [-1; 0; 5; 1_000_000])
    [Bytes.empty; Bytes.make 7 'x'; Bytes.make 4096 'x']

let test_matrix_wrong_size () =
  let wrong = Bytes.make (slot_size + 1) 'x' in
  match Cryptobox.matrix_from_slot t wrong with
  | Error (`Slot_wrong_size _) -> ()
  | _ -> Alcotest.fail "expected Slot_wrong_size"

(* ── property-based tests ─────────────────────────────────────────────────*)

let gen_slot = Gen.(map Bytes.of_string (string_size (pure slot_size)))

let gen_kind = Gen.oneofl [Cryptobox.Row; Cryptobox.Col]

let gen_bytes = Gen.(map Bytes.of_string (string_size (int_range 0 200)))

let pbt =
  [
    Q.Test.make ~name:"packing is invertible" ~count:200 gen_slot (fun slot ->
        match Cryptobox.matrix_from_slot t slot with
        | Ok m -> Bytes.equal (Cryptobox.slot_from_matrix t m) slot
        | Error _ -> false);
    Q.Test.make
      ~name:"encode then all lines verify"
      ~count:20
      gen_slot
      (fun slot ->
        let enc, pc, _ = encode_ok slot in
        let all kind n =
          Stdlib.List.init n (fun i ->
              match Cryptobox.extract_line enc ~kind ~index:i with
              | Ok l -> Cryptobox.verify_line t pc.Cryptobox.commitment l
              | Error _ -> false)
          |> List.for_all Fun.id
        in
        all Cryptobox.Row (Cryptobox.number_of_rows t)
        && all Cryptobox.Col (Cryptobox.number_of_columns t));
    Q.Test.make ~name:"encode is deterministic" ~count:20 gen_slot (fun slot ->
        let _, pc1, _ = encode_ok slot in
        let _, pc2, _ = encode_ok slot in
        Cryptobox.Commitment.equal
          pc1.Cryptobox.commitment
          pc2.Cryptobox.commitment
        && Cryptobox.Proof_digest.equal
             pc1.Cryptobox.proof_digest
             pc2.Cryptobox.proof_digest);
    Q.Test.make
      ~name:"erasure decode from a random n-subset of rows"
      ~count:20
      Gen.(pair gen_slot (int_range 0 1_000_000))
      (fun (slot, seed) ->
        let enc, _, _ = encode_ok slot in
        let n = Cryptobox.data_rows t and m = Cryptobox.number_of_rows t in
        let st = Random.State.make [|seed|] in
        let seen = Array.make m false in
        let idxs = ref [] in
        while List.length !idxs < n do
          let r = Random.State.int st m in
          if not seen.(r) then (
            seen.(r) <- true ;
            idxs := r :: !idxs)
        done ;
        let lines =
          List.map
            (fun r ->
              match Cryptobox.extract_line enc ~kind:Cryptobox.Row ~index:r with
              | Ok l -> l
              | Error _ -> assert false)
            !idxs
        in
        match Cryptobox.reconstruct_from_lines t lines with
        | Ok s -> Bytes.equal s slot
        | Error _ -> false);
    Q.Test.make ~name:"encode then reconstruct" ~count:20 gen_slot (fun slot ->
        let enc, _, _ = encode_ok slot in
        let lines =
          Stdlib.List.init (Cryptobox.data_rows t) (fun i ->
              match Cryptobox.extract_line enc ~kind:Cryptobox.Row ~index:i with
              | Ok l -> l
              | Error _ -> assert false)
        in
        match Cryptobox.reconstruct_from_lines t lines with
        | Ok s -> Bytes.equal s slot
        | Error _ -> false);
    Q.Test.make
      ~name:"line encoding round-trips on arbitrary parts"
      ~count:300
      Gen.(triple gen_kind small_nat (pair gen_bytes gen_bytes))
      (fun (kind, index, (cells, path)) ->
        let line =
          Cryptobox.Internal_for_tests.make_line kind ~index ~cells ~path
        in
        roundtrips Cryptobox.line_encoding line);
    Q.Test.make
      ~name:"verify_line never raises on arbitrary bytes"
      ~count:500
      Gen.(triple gen_kind small_nat (pair gen_bytes gen_bytes))
      (fun (kind, index, (cells, path)) ->
        let _, pc, _ = encode_ok (random_slot ()) in
        let line =
          Cryptobox.Internal_for_tests.make_line kind ~index ~cells ~path
        in
        match Cryptobox.verify_line t pc.Cryptobox.commitment line with
        | _ -> true);
    Q.Test.make
      ~name:"make derives consistent geometry for valid page/slot sizes"
      ~count:100
      (* page_size must satisfy page_size*8 = cells_per_page*30 (make's alignment
         check); {15,30,60,120} = cells_per_page {4,8,16,32}, all ≤ n' for n≥32 *)
      Gen.(pair (oneofl [15; 30; 60; 120]) (int_range 1 50_000))
      (fun (page_size, slot_size) ->
        let is_pow2 x = x > 0 && x land (x - 1) = 0 in
        match Cryptobox.make {redundancy_factor = 2; page_size; slot_size} with
        | Error _ -> false
        | Ok t -> (
            let n = Cryptobox.data_rows t in
            let n' = Cryptobox.data_columns t in
            n = n' && is_pow2 n && n >= 32
            && Cryptobox.number_of_rows t = 2 * n
            && Cryptobox.number_of_columns t = 2 * n'
            (* the data square holds the whole slot (30 bits per cell) *)
            && n * n' * 30 >= slot_size * 8
            (* pages tile the data square: blocks_per_row pages per data row *)
            && Cryptobox.pages_per_slot t mod n = 0
            && Cryptobox.pages_per_slot t >= n
            && Cryptobox.pages_per_slot t <= n * n'
            (* packing round-trips at this geometry *)
            &&
            let slot =
              Bytes.init slot_size (fun i ->
                  Char.chr (((i * 7) + 13) land 0xff))
            in
            match Cryptobox.matrix_from_slot t slot with
            | Ok m -> Bytes.equal (Cryptobox.slot_from_matrix t m) slot
            | Error _ -> false));
    Q.Test.make
      ~name:"every page opens and verifies; out-of-range indices rejected"
      ~count:3
      gen_slot
      (fun slot ->
        let enc, pc, _ = encode_ok slot in
        let commitment = pc.Cryptobox.commitment in
        let pages = Cryptobox.pages_per_slot t in
        Stdlib.List.init pages (fun i ->
            match Cryptobox.open_page enc ~page_index:i with
            | Ok (page, proof) ->
                Cryptobox.verify_page t commitment ~page_index:i page proof
                = Ok ()
            | Error _ -> false)
        |> List.for_all Fun.id
        && Cryptobox.open_page enc ~page_index:pages
           = Error `Page_index_out_of_range
        && Cryptobox.open_page enc ~page_index:(-1)
           = Error `Page_index_out_of_range);
    Q.Test.make
      ~name:"distinct slots yield distinct commitments"
      ~count:10
      Gen.(pair gen_slot gen_slot)
      (fun (s1, s2) ->
        Bytes.equal s1 s2
        ||
        let _, pc1, _ = encode_ok s1 and _, pc2, _ = encode_ok s2 in
        (not
           (Cryptobox.Commitment.equal
              pc1.Cryptobox.commitment
              pc2.Cryptobox.commitment))
        && (not
              (Cryptobox.Line_root.equal
                 pc1.Cryptobox.commitment.Cryptobox.col_root
                 pc2.Cryptobox.commitment.Cryptobox.col_root))
        && not
             (Cryptobox.Proof_digest.equal
                pc1.Cryptobox.proof_digest
                pc2.Cryptobox.proof_digest));
  ]

(* ── runner ───────────────────────────────────────────────────────────────*)

let hex b =
  String.concat
    ""
    (Stdlib.List.init (Bytes.length b) (fun i ->
         Printf.sprintf "%02x" (Char.code (Bytes.get b i))))

(* Known-answer / regression vectors: encoding the fixed slot [byte i = i mod
   256] at {!Internal_for_tests.parameters} must yield exactly these commitments.
   A change here flags any (intended or accidental) change to packing, the
   cyclic encode, the Merkle layout, or the BLAKE3 hashing — i.e. a wire/format
   break. Regenerate deliberately if the format is meant to change. *)
let golden_row_root =
  (* regenerated 2026-06-16: the row tree's inner leaves are now pages
     (cells_per_page cells) rather than single cells, so row_root changed.
     col_root (flat column tree) is unaffected; proof_digest changes too,
     because the proof vectors are Fiat-Shamir-seeded from both roots. *)
  "caa3f9d0f451371c1df9ac96905007d90234c56225a448179fe8ff0c4a8cbce2"

let golden_col_root =
  "fb169efbf1471eeb73c500f3f8d298dc2dadeb46589fae4efa5d7a059e5b2d4e"

let golden_proof_digest =
  (* regenerated 2026-06-16: page-level row tree changed row_root, which feeds
     the Fiat-Shamir seed for the proof vectors (u, u'), so H(len ‖ u ‖ …) moved.
     The length-prefixed format (2026-06-12) is otherwise unchanged. *)
  "2151a539ebdda9b4560a1b60f0e04b74deac47bfa1bf93171d372f2b5bc4f9a8"

let test_golden_vectors () =
  let slot = Bytes.init slot_size (fun i -> Char.chr (i mod 256)) in
  let _, pc, _ = encode_ok slot in
  let eq label got want = Alcotest.(check string) label want (hex got) in
  eq
    "row_root"
    (Cryptobox.Line_root.to_bytes pc.Cryptobox.commitment.Cryptobox.row_root)
    golden_row_root ;
  eq
    "col_root"
    (Cryptobox.Line_root.to_bytes pc.Cryptobox.commitment.Cryptobox.col_root)
    golden_col_root ;
  eq
    "proof_digest"
    (Cryptobox.Proof_digest.to_bytes pc.Cryptobox.proof_digest)
    golden_proof_digest

(* ───────────────────────────── Benchmark ─────────────────────────────────
   A dependency-free microbenchmark of the cryptobox primitives — the
   library-local sibling of [tezt/tests/dal.ml]'s [dal_crypto_benchmark] (the
   KZG one). It lives beside the unit tests because it needs nothing beyond the
   cryptobox itself: no node, no client, no SRS, no profiler. It times the 2-D
   tensor path: the prover [encode] (RS-encode both dimensions, build the two
   Merkle trees and the proof vectors), line extraction, the two per-line
   verifier checks ([verify_line] Merkle membership + [verify_line_proximity]
   encoding test), slot reconstruction from one dimension, and the rollup page
   open/verify.

   Unlike the rest of the file (which runs at the tiny {!Internal_for_tests}
   geometry), the benchmark defaults to the mainnet-scale square (n = 512);
   override with the [ZODAL_BENCH_{SLOT_SIZE,PAGE_SIZE,REDUNDANCY}] environment
   variables. Timings go to [Log.report]. It is registered under a [ci_disabled]
   tag so the standard test run skips it; run it on demand with e.g.

     dune exec src/lib_crypto_zodal/test/main.exe -- benchmark
     ZODAL_BENCH_SLOT_SIZE=1024 ZODAL_BENCH_PAGE_SIZE=15 \
       dune exec src/lib_crypto_zodal/test/main.exe -- benchmark *)

let bench_int_env name default =
  match Sys.getenv_opt name with Some s -> int_of_string s | None -> default

let test_benchmark () =
  let slot_size = bench_int_env "ZODAL_BENCH_SLOT_SIZE" 380_832 in
  let page_size = bench_int_env "ZODAL_BENCH_PAGE_SIZE" 3967 in
  let redundancy_factor = bench_int_env "ZODAL_BENCH_REDUNDANCY" 2 in
  let t =
    match Cryptobox.make {redundancy_factor; page_size; slot_size} with
    | Ok t -> t
    | Error (`Fail msg) -> Alcotest.failf "make: %s" msg
  in
  let n = Cryptobox.data_rows t in
  let m = Cryptobox.number_of_rows t in
  let m' = Cryptobox.number_of_columns t in
  Log.report
    "ZODA benchmark: slot_size=%d page_size=%d r=%d  ->  n=%d m=%d m'=%d \
     pages/slot=%d"
    slot_size
    page_size
    redundancy_factor
    n
    m
    m'
    (Cryptobox.pages_per_slot t) ;
  (* time [f ()], log [label] with the elapsed CPU time, return the result *)
  let timed label f =
    let t0 = Sys.time () in
    let r = f () in
    Log.report "  %-32s %9.3f ms" label ((Sys.time () -. t0) *. 1000.) ;
    r
  in
  let ok = function
    | Ok v -> v
    | Error (`Fail s) -> Alcotest.failf "Fail: %s" s
    | Error (`Slot_wrong_size s) -> Alcotest.failf "Slot_wrong_size: %s" s
    | Error (`Index_out_of_range s) -> Alcotest.failf "Index_out_of_range: %s" s
    | Error (`Not_enough_lines s) -> Alcotest.failf "Not_enough_lines: %s" s
    | Error `Page_index_out_of_range -> Alcotest.fail "Page_index_out_of_range"
  in
  let state = Random.State.make [|0x5eed|] in
  let slot =
    timed "slot generation" (fun () ->
        Cryptobox.Internal_for_tests.generate_slot t ~state)
  in
  let matrix =
    ok (timed "matrix_from_slot" (fun () -> Cryptobox.matrix_from_slot t slot))
  in
  let _slot =
    timed "slot_from_matrix" (fun () -> Cryptobox.slot_from_matrix t matrix)
  in
  let enc, pc, pv =
    ok (timed "encode (prover)" (fun () -> Cryptobox.encode t slot))
  in
  let _digest =
    timed "proof_digest_of_vectors" (fun () ->
        Cryptobox.proof_digest_of_vectors pv)
  in
  let extract_all kind count label =
    timed (sf "extract %d %s lines" count label) (fun () ->
        Stdlib.List.init count (fun index ->
            ok (Cryptobox.extract_line enc ~kind ~index)))
  in
  let rows = extract_all Cryptobox.Row m "row" in
  let cols = extract_all Cryptobox.Col m' "col" in
  check
    (timed "verify_publication_commitment" (fun () ->
         Cryptobox.verify_publication_commitment t pc))
    "publication commitment must verify" ;
  check
    (timed "verify_proof_vectors" (fun () ->
         Cryptobox.verify_proof_vectors t pc pv))
    "proof vectors must verify" ;
  let verify_merkle label lines =
    timed
      (sf "verify %d %s (Merkle)" (List.length lines) label)
      (fun () ->
        List.iter
          (fun line ->
            check
              (Cryptobox.verify_line t pc.Cryptobox.commitment line)
              "verify_line")
          lines)
  in
  verify_merkle "rows" rows ;
  verify_merkle "cols" cols ;
  let verify_proximity label lines =
    timed
      (sf "verify %d %s (proximity)" (List.length lines) label)
      (fun () ->
        List.iter
          (fun line ->
            check
              (Cryptobox.verify_line_proximity t pc pv line)
              "verify_line_proximity")
          lines)
  in
  verify_proximity "rows" rows ;
  verify_proximity "cols" cols ;
  let n_rows = Stdlib.List.filteri (fun i _ -> i < n) rows in
  let reconstructed =
    ok
      (timed (sf "reconstruct from %d rows" n) (fun () ->
           Cryptobox.reconstruct_from_lines t n_rows))
  in
  check (Bytes.equal reconstructed slot) "reconstruction must match original" ;
  let page, page_proof =
    ok (timed "open_page" (fun () -> Cryptobox.open_page enc ~page_index:0))
  in
  check
    (timed "verify_page" (fun () ->
         Cryptobox.verify_page
           t
           pc.Cryptobox.commitment
           ~page_index:0
           page
           page_proof)
    = Ok ())
    "page must verify"

let () =
  Alcotest.run
    ~__FILE__
    "ZODA cryptobox"
    [
      ( "unit",
        [
          Alcotest.test_case "pack/unpack inverse" `Quick test_pack_unpack;
          Alcotest.test_case
            "encode -> verify_line"
            `Quick
            test_encode_verify_line;
          Alcotest.test_case
            "open_page -> verify_page"
            `Quick
            test_open_verify_page;
          Alcotest.test_case "proof_digest pair" `Quick test_proof_digest;
          Alcotest.test_case "encode -> reconstruct" `Quick test_reconstruct;
          Alcotest.test_case
            "encode -> reconstruct from columns"
            `Quick
            test_reconstruct_cols;
          Alcotest.test_case
            "erasure decode from parity rows"
            `Quick
            test_erasure_from_parity;
          Alcotest.test_case
            "erasure decode from parity columns"
            `Quick
            test_erasure_from_parity_cols;
          Alcotest.test_case
            "tampered line rejected"
            `Quick
            test_soundness_tamper_line;
          Alcotest.test_case
            "line index binding (incl. aliases)"
            `Quick
            test_line_index_binding;
          Alcotest.test_case
            "line under wrong commitment rejected"
            `Quick
            test_line_wrong_commitment;
          Alcotest.test_case
            "tampered line path rejected"
            `Quick
            test_soundness_tamper_path;
          Alcotest.test_case
            "proof digest binds the (u,u') split"
            `Quick
            test_proof_digest_binds_split;
          Alcotest.test_case
            "proof digest sensitivity"
            `Quick
            test_proof_digest_sensitivity;
          Alcotest.test_case
            "reconstruct needs distinct rows"
            `Quick
            test_reconstruct_requires_distinct_rows;
          Alcotest.test_case
            "reconstruct needs distinct columns"
            `Quick
            test_reconstruct_requires_distinct_cols;
          Alcotest.test_case
            "reconstruct ignores unusable lines"
            `Quick
            test_reconstruct_ignores_unusable_lines;
          Alcotest.test_case
            "reconstruct never silently corrupts"
            `Quick
            test_reconstruct_no_silent_corruption;
          Alcotest.test_case
            "page proof soundness"
            `Quick
            test_page_proof_soundness;
          Alcotest.test_case
            "encode wrong slot size"
            `Quick
            test_encode_wrong_size;
          Alcotest.test_case
            "verify_publication_commitment"
            `Quick
            test_verify_publication_commitment;
          Alcotest.test_case
            "wire encodings round-trip"
            `Quick
            test_encodings_roundtrip;
          Alcotest.test_case "make validity" `Quick test_make_validity;
          Alcotest.test_case "golden vectors" `Quick test_golden_vectors;
        ] );
      ( "malformed (fuzz)",
        [
          Alcotest.test_case
            "verify_line on garbage"
            `Quick
            test_malformed_verify_line;
          Alcotest.test_case
            "verify_page on garbage"
            `Quick
            test_malformed_verify_page;
          Alcotest.test_case
            "matrix_from_slot wrong size"
            `Quick
            test_matrix_wrong_size;
        ] );
      ("pbt", Tezos_test_helpers.Qcheck2_helpers.qcheck_wrap pbt);
    ]

(* Registered separately so the [ci_disabled] tag keeps the benchmark out of the
   standard [runtest] run (which selects [/ci_disabled]); see {!test_benchmark}. *)
let () =
  Alcotest.run
    ~__FILE__
    ~tags:["ci_disabled"]
    "ZODA cryptobox"
    [("benchmark", [Alcotest.test_case "primitives" `Slow test_benchmark])]
