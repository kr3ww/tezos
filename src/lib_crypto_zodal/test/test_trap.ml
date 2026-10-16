(*****************************************************************************)
(*                                                                           *)
(* SPDX-License-Identifier: MIT                                              *)
(* SPDX-FileCopyrightText: 2026 Nomadic Labs <contact@nomadic-labs.com>      *)
(*                                                                           *)
(*****************************************************************************)

(* Testing
   -------
   Component:    lib_crypto_zodal (ZODA DAL trap predicate)
   Invocation:   dune exec src/lib_crypto_zodal/test/main.exe -- --file test_trap.ml
   Subject:      Trap.bytes_is_trap / Trap.line_is_trap — the per-line trap
                 predicate a baker uses to abstain (HLP step 11), and whose
                 hashing domain the protocol-side denunciation (step 12) must
                 mirror byte for byte. *)

(* The statistical test checks that the observed fraction of traps among N
   random samples is within ±tolerance of [traps_fraction]. Even with a
   "perfect" predicate the count follows a binomial distribution, so a small
   tolerance is allowed; see the companion comment in
   src/lib_crypto_dal/test/test_trap.ml for the binomial reasoning. *)

let some_pkhs =
  List.map
    Tezos_crypto.Signature.Public_key_hash.of_b58check_exn
    [
      "tz1irJKkXS2DBWkU1NnmFQx1c1L7pbGg4yhk";
      "tz1aRoaRhSpRYvFdyvgWLL6TGyRoGF51wDjM";
      "tz3cqThj23Feu55KDynm7Vg81mCMpWDgzQZq";
      "tz3Zhs2dygr55yHyQyKjntAtY9bgfhLZ4Xj1";
      "tz1N7fL6KvRzD5Umy7yeX5uBa5wFsC5veuN2";
    ]

let bytes_is_trap pkh data ~traps_fraction =
  match Trap.bytes_is_trap pkh data ~traps_fraction with
  | Ok b -> b
  | Error _ -> Alcotest.fail "Trap.bytes_is_trap: unexpected encoding error"

let random_bytes state len =
  Bytes.init len (fun _ -> Char.chr (Random.State.int state 256))

(* Trap fraction much larger than production so a moderate sample size already
   gives a tight statistical check. *)
let traps_fraction = Q.(1 // 10)

let num_samples = 10_000

let test_bytes_is_trap_stats () =
  let state = Random.State.make [|0x5EED|] in
  let samples = Stdlib.List.init num_samples (fun _ -> random_bytes state 64) in
  (* Edge cases: nothing is a trap at fraction 0, everything is at fraction 1. *)
  List.iter
    (fun pkh ->
      List.iter
        (fun data ->
          if bytes_is_trap pkh data ~traps_fraction:Q.zero then
            Alcotest.fail "fraction 0 should yield no traps" ;
          if not (bytes_is_trap pkh data ~traps_fraction:Q.one) then
            Alcotest.fail "fraction 1 should yield only traps")
        samples)
    some_pkhs ;
  (* Real fraction: count per pkh and check the binomial tolerance. *)
  let expected = Q.(traps_fraction * of_int num_samples |> to_int) in
  let tolerance = expected * 15 / 100 in
  List.iter
    (fun pkh ->
      let count =
        List.fold_left
          (fun acc data ->
            if bytes_is_trap pkh data ~traps_fraction then acc + 1 else acc)
          0
          samples
      in
      if abs (count - expected) > tolerance then
        Alcotest.failf
          "trap count %d off expected %d (tolerance %d) for %a"
          count
          expected
          tolerance
          Tezos_crypto.Signature.Public_key_hash.pp
          pkh)
    some_pkhs

(* Golden vector — pins the cross-implementation contract. The protocol-side
   denunciation (step 12) re-implements this predicate over the protocol
   environment; both sides MUST agree on (a) the hash domain
   [Blake2B(pkh . data)] vs [traps_fraction * 2^256], and (b) the line preimage
   layout [row_root . col_root . kind . index . cells]. Asserting the same fixed inputs/outputs here
   and there catches any silent divergence. *)
let golden_pkh =
  Tezos_crypto.Signature.Public_key_hash.of_b58check_exn
    "tz1irJKkXS2DBWkU1NnmFQx1c1L7pbGg4yhk"

let golden_data = Bytes.of_string "ZODA trap golden vector v1"

let cryptobox () =
  let params = Cryptobox.Internal_for_tests.parameters () in
  match Cryptobox.make params with
  | Ok t -> (params, t)
  | Error (`Fail s) -> Alcotest.failf "Cryptobox.make: %s" s

let extract_line encoding ~kind ~index =
  match Cryptobox.extract_line encoding ~kind ~index with
  | Ok line -> line
  | Error (`Index_out_of_range s) -> Alcotest.failf "extract_line: %s" s

let encode t slot =
  match Cryptobox.encode t slot with
  | Ok r -> r
  | Error (`Slot_wrong_size s | `Fail s) ->
      Alcotest.failf "Cryptobox.encode: %s" s

let test_golden_vector () =
  (* (a) Hash domain. For this fixed (pkh, data) the trap threshold sits at
     Blake2B(pkh . data) / 2^256 ≈ 0.958356404: it is a trap iff
     [traps_fraction] is at least 958356404 / 1_000_000_000. The pair below
     brackets that boundary to 1e-9 and so pins the hash. *)
  let is_trap n =
    bytes_is_trap golden_pkh golden_data ~traps_fraction:Q.(n // 1_000_000_000)
  in
  Alcotest.(check bool) "just below boundary" false (is_trap 958356403) ;
  Alcotest.(check bool) "at boundary" true (is_trap 958356404) ;
  (* Coarse, human-readable anchors around the same threshold. *)
  Alcotest.(check bool) "fraction 1/2" false (is_trap 500000000) ;
  Alcotest.(check bool) "fraction 99/100" true (is_trap 990000000) ;
  (* (b) Preimage layout: the 32-byte row and column roots, 1-byte kind (Row=0,
     Col=1), 4-byte little-endian index, then the cells verbatim. Independent of
     the cells' content. *)
  let _params, t = cryptobox () in
  let state = Random.State.make [|0xB0BA|] in
  let encoding, pc, _pv =
    encode t (Cryptobox.Internal_for_tests.generate_slot t ~state)
  in
  let commitment = pc.Cryptobox.commitment in
  let check_layout ~kind ~index ~tag =
    let line = extract_line encoding ~kind ~index in
    let pre = Trap.line_preimage ~commitment line in
    let header = Bytes.sub pre 0 69 in
    let expected = Bytes.create 69 in
    Bytes.blit
      (Cryptobox.Line_root.to_bytes commitment.row_root)
      0
      expected
      0
      32 ;
    Bytes.blit
      (Cryptobox.Line_root.to_bytes commitment.col_root)
      0
      expected
      32
      32 ;
    Bytes.set_uint8 expected 64 tag ;
    Bytes.set_int32_le expected 65 (Int32.of_int index) ;
    Alcotest.(check bool)
      "preimage header = row_root . col_root . kind . index"
      true
      (Bytes.equal header expected) ;
    Alcotest.(check bool)
      "preimage tail = cells"
      true
      (Bytes.equal
         (Bytes.sub pre 69 (Bytes.length pre - 69))
         (Cryptobox.line_cells line))
  in
  check_layout ~kind:Cryptobox.Row ~index:1 ~tag:0 ;
  check_layout ~kind:Cryptobox.Col ~index:3 ~tag:1

(* [line_is_trap] is [bytes_is_trap] over [Trap.line_preimage]; and the preimage
   must bind the line position so that two lines with identical cells but
   different indices are independent trap draws. An all-zero slot is the sharp
   case: every row carries identical (zero) cells, yet the predicate must not
   lock their trap verdicts together. *)
let test_line_trap_preimage () =
  let params, t = cryptobox () in
  let traps_fraction = Q.(1 // 2) in
  let is_trap pkh ~commitment line =
    match Trap.line_is_trap pkh ~commitment line ~traps_fraction with
    | Ok b -> b
    | Error _ -> Alcotest.fail "line_is_trap: unexpected encoding error"
  in
  let pkh = Stdlib.List.hd some_pkhs in
  (* Wiring: line_is_trap = bytes_is_trap over the preimage, both dimensions. *)
  let state = Random.State.make [|0xC0FFEE|] in
  let encoding, pc, _pv =
    encode t (Cryptobox.Internal_for_tests.generate_slot t ~state)
  in
  let commitment = pc.Cryptobox.commitment in
  List.iter
    (fun kind ->
      let line = extract_line encoding ~kind ~index:0 in
      Alcotest.(check bool)
        "line_is_trap = bytes_is_trap (line_preimage)"
        (bytes_is_trap
           pkh
           (Trap.line_preimage ~commitment line)
           ~traps_fraction)
        (is_trap pkh ~commitment line))
    [Cryptobox.Row; Cryptobox.Col] ;
  (* Regression: an all-zero slot makes every row's cells identical, so hashing
     cells alone would force their trap draws to be equal. Binding the position
     must make the preimages — and hence the draws — distinct. *)
  let encoding, pc, _pv = encode t (Bytes.make params.slot_size '\000') in
  let commitment = pc.Cryptobox.commitment in
  let row0 = extract_line encoding ~kind:Cryptobox.Row ~index:0 in
  let row1 = extract_line encoding ~kind:Cryptobox.Row ~index:1 in
  if not (Bytes.equal (Cryptobox.line_cells row0) (Cryptobox.line_cells row1))
  then Alcotest.fail "all-zero rows expected to share cells (test premise)" ;
  if
    Bytes.equal
      (Trap.line_preimage ~commitment row0)
      (Trap.line_preimage ~commitment row1)
  then
    Alcotest.fail
      "trap preimage must differ for distinct indices with identical cells"

(* Regression: the preimage must bind the slot. The same position carries the
   same cells in every slot sharing its padding (here, an all-zero slot and a
   one-byte slot), so without the commitment a delegate drawing a trap on such
   a line would hold it in every slot — a permanent abstention, computable
   before downloading anything. With the commitment bound, the draws for the
   shared lines are independent across the two slots. *)
let test_line_trap_preimage_binds_slot () =
  let params, t = cryptobox () in
  let traps_fraction = Q.(1 // 2) in
  let zero_slot = Bytes.make params.slot_size '\000' in
  let tiny_slot = Bytes.copy zero_slot in
  Bytes.set tiny_slot 0 'a' ;
  let enc_a, pc_a, _ = encode t zero_slot in
  let enc_b, pc_b, _ = encode t tiny_slot in
  let commitment_a = pc_a.Cryptobox.commitment in
  let commitment_b = pc_b.Cryptobox.commitment in
  if Cryptobox.Commitment.equal commitment_a commitment_b then
    Alcotest.fail "distinct slots expected to have distinct commitments" ;
  let shared =
    Stdlib.List.init (Cryptobox.number_of_rows t) Fun.id
    |> List.filter_map (fun index ->
           let a = extract_line enc_a ~kind:Cryptobox.Row ~index in
           let b = extract_line enc_b ~kind:Cryptobox.Row ~index in
           if Bytes.equal (Cryptobox.line_cells a) (Cryptobox.line_cells b) then
             Some (a, b)
           else None)
  in
  if List.is_empty shared then
    Alcotest.fail "the two slots are expected to share rows (test premise)" ;
  let disagreements = ref 0 in
  List.iter
    (fun (a, b) ->
      if
        Bytes.equal
          (Trap.line_preimage ~commitment:commitment_a a)
          (Trap.line_preimage ~commitment:commitment_b b)
      then
        Alcotest.fail
          "trap preimage must differ across slots for identical lines" ;
      List.iter
        (fun pkh ->
          let draw commitment line =
            match Trap.line_is_trap pkh ~commitment line ~traps_fraction with
            | Ok b -> b
            | Error _ -> Alcotest.fail "line_is_trap: unexpected encoding error"
          in
          if draw commitment_a a <> draw commitment_b b then incr disagreements)
        some_pkhs)
    shared ;
  if !disagreements = 0 then
    Alcotest.fail "trap draws on identical lines must vary across slots"

(* Information worth keeping in mind, kept as a guard: ZODA lines are NOT
   pairwise distinct. Low-entropy slots produce many identical lines, because RS
   encoding fixes zero and a non-full slot is mostly zero padding. On the
   m = m' = 64 test geometry we measured: all-zero -> 1 distinct row / 64; a
   one-byte slot ("a") -> 34 / 64; even a generated "random" slot -> 42 / 64
   rows (it does not fill the square). This is exactly why the trap preimage
   binds the line position (see {!test_line_trap_preimage}); hashing cells alone
   would collapse the per-line independence the trap-rate analysis assumes. *)
let test_lines_are_not_distinct () =
  let params, t = cryptobox () in
  let m = Cryptobox.number_of_rows t in
  let m' = Cryptobox.number_of_columns t in
  let distinct_lines encoding kind bound =
    let tbl = Stdlib.Hashtbl.create bound in
    for index = 0 to bound - 1 do
      let line = extract_line encoding ~kind ~index in
      Stdlib.Hashtbl.replace tbl (Cryptobox.line_cells line) ()
    done ;
    Stdlib.Hashtbl.length tbl
  in
  (* All-zero slot: every line collapses to the single all-zero payload. *)
  let encoding, _pc, _pv = encode t (Bytes.make params.slot_size '\000') in
  Alcotest.(check int)
    "all-zero slot: a single distinct row"
    1
    (distinct_lines encoding Cryptobox.Row m) ;
  Alcotest.(check int)
    "all-zero slot: a single distinct column"
    1
    (distinct_lines encoding Cryptobox.Col m') ;
  (* A tiny one-byte slot: padding still forces collisions in both dimensions. *)
  let tiny = Bytes.make params.slot_size '\000' in
  Bytes.set tiny 0 'a' ;
  let encoding, _pc, _pv = encode t tiny in
  if distinct_lines encoding Cryptobox.Row m >= m then
    Alcotest.fail "expected colliding rows on a padded slot" ;
  if distinct_lines encoding Cryptobox.Col m' >= m' then
    Alcotest.fail "expected colliding columns on a padded slot"

let () =
  Alcotest.run
    ~__FILE__
    "ZODA trap"
    [
      ( "predicate",
        [
          Alcotest.test_case
            "bytes_is_trap statistics"
            `Slow
            test_bytes_is_trap_stats;
          Alcotest.test_case "golden vector" `Quick test_golden_vector;
          Alcotest.test_case
            "line trap preimage binds position"
            `Quick
            test_line_trap_preimage;
          Alcotest.test_case
            "line trap preimage binds slot"
            `Quick
            test_line_trap_preimage_binds_slot;
          Alcotest.test_case
            "lines are not pairwise distinct"
            `Quick
            test_lines_are_not_distinct;
        ] );
    ]
