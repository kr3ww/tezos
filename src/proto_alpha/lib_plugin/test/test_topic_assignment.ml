(*****************************************************************************)
(*                                                                           *)
(* SPDX-License-Identifier: MIT                                              *)
(* SPDX-FileCopyrightText: 2026 Nomadic Labs <contact@nomadic-labs.com>      *)
(*                                                                           *)
(*****************************************************************************)

(** Testing
    -------
    Component:    Protocol.Dal_committee_repr (ZODA committee assignment, step 9)
    Invocation:   dune exec src/proto_alpha/lib_plugin/test/main.exe \
                  -- --file test_topic_assignment.ml
    Subject:      Unit tests the pure [Dal_committee_repr.assign_topics] core: exact
                  [ceil] size, the small-baker floor, independence from other
                  delegates (cross-cycle stability), monotone nesting (minimal
                  churn when the size ticks), determinism, and coverage ~ k.
*)

let register_test =
  Helpers.register_test
    ~__FILE__
    ~file_title:"topic_assignment"
    ~file_tags:["dal"; "topic_assignment"]

(* Reference [ceil (k * sw * number_of_topics / total)], capped at [number_of_topics], [0] for
   null stake — recomputed independently of the implementation. *)
let expected_count ~number_of_topics ~k ~total sw =
  if Compare.Int64.(total <= 0L) || Compare.Int64.(sw <= 0L) then 0
  else
    let num =
      Z.(mul (mul (of_int k) (of_int64 sw)) (of_int number_of_topics))
    in
    min number_of_topics (Z.to_int (Z.cdiv num (Z.of_int64 total)))

let fresh_pkh () =
  let pkh, _, _ = Signature.generate_key () in
  pkh

(* A random list of [n] delegates with positive stake weights, and their total. *)
let gen_delegates n =
  let open QCheck2.Gen in
  let+ stakes = list_repeat n (int_range 1 1_000_000) in
  let delegates = List.map (fun sw -> (fresh_pkh (), Int64.of_int sw)) stakes in
  let total =
    List.fold_left (fun acc (_, sw) -> Int64.add acc sw) 0L delegates
  in
  (delegates, total)

let well_formed ~number_of_topics topics =
  (* sorted, distinct, in range *)
  let sorted = Stdlib.List.sort_uniq Compare.Int.compare topics in
  List.equal Compare.Int.equal topics sorted
  && List.for_all (fun j -> Compare.Int.(j >= 0 && j < number_of_topics)) topics

(* Exact size + small-baker floor + well-formedness, over random committees. *)
let () =
  register_test
    ~title:"size, floor and well-formedness"
    ~additional_tags:["size"; "floor"]
  @@ fun () ->
  let number_of_topics = 64 and k = 4 in
  List.iter
    (fun (delegates, total) ->
      let assignment =
        Dal_committee_repr.assign_topics
          ~number_of_topics
          ~k
          ~total_stake_weight:total
          delegates
      in
      Stdlib.List.iter2
        (fun (_, sw) (_, topics) ->
          let expected = expected_count ~number_of_topics ~k ~total sw in
          Check.((List.length topics = expected) int)
            ~error_msg:"size: got %L topics, expected %R" ;
          (* floor: positive stake always yields at least one topic *)
          if Compare.Int64.(sw > 0L) then
            Check.((List.length topics >= 1) int)
              ~error_msg:"floor: positive stake got %L topics (< %R)" ;
          if not (well_formed ~number_of_topics topics) then
            Test.fail "topics not sorted/distinct/in-range")
        delegates
        assignment)
    (QCheck2.Gen.generate
       ~rand:(Random.State.make [|0x9a|])
       ~n:50
       (gen_delegates 30)) ;
  Lwt.return_unit

(* A delegate's set depends only on (pkh, stake, total) — not on the other
   delegates. Running the assignment on the singleton [(pkh, sw)] with the same
   total reproduces the delegate's set from the full committee. This is the
   cross-cycle stability property: another delegate's stake change (which leaves
   this delegate's stake and the total's effect on its size unchanged) never
   alters its set. *)
let () =
  register_test
    ~title:"independence from other delegates"
    ~additional_tags:["stability"]
  @@ fun () ->
  let number_of_topics = 64 and k = 4 in
  List.iter
    (fun (delegates, total) ->
      let full =
        Dal_committee_repr.assign_topics
          ~number_of_topics
          ~k
          ~total_stake_weight:total
          delegates
      in
      List.iter
        (fun (pkh, sw) ->
          let solo =
            Dal_committee_repr.assign_topics
              ~number_of_topics
              ~k
              ~total_stake_weight:total
              [(pkh, sw)]
          in
          let solo_topics = match solo with [(_, t)] -> t | _ -> [] in
          let full_topics =
            List.find_map
              (fun (p, t) ->
                if Signature.Public_key_hash.equal p pkh then Some t else None)
              full
            |> Option.value ~default:[]
          in
          Check.((solo_topics = full_topics) (list int))
            ~error_msg:"stability: solo set %L differs from committee set %R")
        delegates)
    (QCheck2.Gen.generate
       ~rand:(Random.State.make [|0x5e|])
       ~n:30
       (gen_delegates 20)) ;
  Lwt.return_unit

(* Growing a delegate's size by one adds exactly one index and keeps the rest
   (monotone nesting) — so a per-cycle size tick churns a single topic. *)
let () =
  register_test
    ~title:"monotone nesting on size tick"
    ~additional_tags:["stability"; "nesting"]
  @@ fun () ->
  let number_of_topics = 16 and k = 1 in
  let pkh = fresh_pkh () in
  let topics_for sw =
    match
      Dal_committee_repr.assign_topics
        ~number_of_topics
        ~k
        ~total_stake_weight:(Int64.of_int number_of_topics)
        [(pkh, Int64.of_int sw)]
    with
    | [(_, t)] -> t
    | _ -> []
  in
  (* total = number_of_topics, k = 1 ⇒ count = ceil (sw * 16 / 16) = sw *)
  for count = 1 to number_of_topics - 1 do
    let smaller = topics_for count and larger = topics_for (count + 1) in
    Check.((List.length smaller = count) int)
      ~error_msg:"nesting precondition: count %L <> %R" ;
    Check.((List.length larger = count + 1) int)
      ~error_msg:"nesting precondition: count+1 %L <> %R" ;
    let module S = Set.Make (Int) in
    let s = S.of_list smaller and l = S.of_list larger in
    if not (S.subset s l) then
      Test.fail
        "nesting: set of size %d is not a subset of size %d"
        count
        (count + 1) ;
    Check.((S.cardinal (S.diff l s) = 1) int)
      ~error_msg:"nesting: size tick changed %L indices, expected %R"
  done ;
  Lwt.return_unit

(* Same inputs produce the same output. *)
let () =
  register_test ~title:"determinism" ~additional_tags:["determinism"]
  @@ fun () ->
  let number_of_topics = 64 and k = 4 in
  List.iter
    (fun (delegates, total) ->
      let run () =
        Dal_committee_repr.assign_topics
          ~number_of_topics
          ~k
          ~total_stake_weight:total
          delegates
        |> List.map snd
      in
      Check.((run () = run ()) (list (list int)))
        ~error_msg:"determinism: %L <> %R")
    (QCheck2.Gen.generate
       ~rand:(Random.State.make [|0xc0|])
       ~n:20
       (gen_delegates 25)) ;
  Lwt.return_unit

(* Per-index mean coverage = (Σ counts) / number_of_topics. Since Σ stake_fraction = 1
   and each count is a ceiling, [k <= mean < k + v/number_of_topics]: coverage is always
   at least [k] (good for soundness) and is inflated above it only by the
   per-delegate ceiling — by at most one unit per delegate, spread over the
   topics. In the [v << number_of_topics] regime that inflation vanishes and mean ~ k. *)
let mean_coverage ~number_of_topics ~k delegates =
  let total =
    List.fold_left (fun acc (_, sw) -> Int64.add acc sw) 0L delegates
  in
  let assignment =
    Dal_committee_repr.assign_topics
      ~number_of_topics
      ~k
      ~total_stake_weight:total
      delegates
  in
  let sum =
    List.fold_left
      (fun acc (_, topics) -> acc + List.length topics)
      0
      assignment
  in
  float_of_int sum /. float_of_int number_of_topics

let () =
  register_test ~title:"coverage bounds and ~k" ~additional_tags:["coverage"]
  @@ fun () ->
  let k = 4 in
  (* Many small delegates: mean in [k, k + v/number_of_topics). *)
  let number_of_topics = 64 and v = 200 in
  let mean =
    mean_coverage
      ~number_of_topics
      ~k
      (Stdlib.List.init v (fun _ -> (fresh_pkh (), 1L)))
  in
  let upper =
    float_of_int k +. (float_of_int v /. float_of_int number_of_topics)
  in
  if mean < float_of_int k || mean >= upper then
    Test.fail "coverage mean %f outside [%d, %f)" mean k upper ;
  (* v << number_of_topics: ceiling inflation vanishes, mean ~ k. *)
  let number_of_topics = 1024 and v = 16 in
  let mean =
    mean_coverage
      ~number_of_topics
      ~k
      (Stdlib.List.init v (fun _ -> (fresh_pkh (), 1L)))
  in
  if Float.abs (mean -. float_of_int k) > 0.5 then
    Test.fail "coverage mean %f far from k = %d in the v << m regime" mean k ;
  Lwt.return_unit

(* Literal [topics_count] expectations, computed by hand and independent of the
   implementation's (and [expected_count]'s) shared [Z.cdiv] formula — so a
   mis-transcription of the size formula in BOTH places (which the property tests
   above would not catch, since their oracle duplicates the formula) cannot hide
   here. *)
let () =
  register_test
    ~title:"topics_count: hand-computed literal values"
    ~additional_tags:["size"; "literal"]
  @@ fun () ->
  let check ~number_of_topics ~k ~total sw ~expected =
    Check.(
      (Dal_committee_repr.topics_count
         ~number_of_topics
         ~k
         ~total_stake_weight:(Int64.of_int total)
         (Int64.of_int sw)
      = expected)
        int)
      ~error_msg:"topics_count: got %L, expected %R"
  in
  (* ceil (4 * 10 * 64 / 100) = ceil 25.6 = 26 *)
  check ~number_of_topics:64 ~k:4 ~total:100 10 ~expected:26 ;
  (* ceil (4 * 50 * 64 / 100) = 128, capped at number_of_topics = 64 *)
  check ~number_of_topics:64 ~k:4 ~total:100 50 ~expected:64 ;
  (* floor: ceil (4 * 1 * 64 / 1_000_000) = ceil 0.000256 = 1 *)
  check ~number_of_topics:64 ~k:4 ~total:1_000_000 1 ~expected:1 ;
  (* exact, no rounding: ceil (1 * 50 * 10 / 100) = 5 *)
  check ~number_of_topics:10 ~k:1 ~total:100 50 ~expected:5 ;
  (* ceiling kicks in: ceil (1 * 51 * 10 / 100) = ceil 5.1 = 6 *)
  check ~number_of_topics:10 ~k:1 ~total:100 51 ~expected:6 ;
  (* null stake => 0 (no floor) *)
  check ~number_of_topics:64 ~k:4 ~total:100 0 ~expected:0 ;
  (* zero total => 0 (guard) *)
  check ~number_of_topics:64 ~k:4 ~total:0 10 ~expected:0 ;
  Lwt.return_unit

(* Planted fault ("test the tests"): confirm the "size, floor" assertions above
   actually have teeth, by checking that two deliberately-wrong cost formulas
   produce DIFFERENT sizes than the real [topics_count] — so an implementation
   regressed to either mutant WOULD make that test go red. We assert the mutants
   differ on chosen probe inputs, rather than mutating the implementation in
   place. *)
let () =
  register_test
    ~title:"planted fault: size/floor assertions have teeth"
    ~additional_tags:["planted_fault"; "size"; "floor"]
  @@ fun () ->
  let number_of_topics = 64 and k = 4 in
  let real ~total sw =
    Dal_committee_repr.topics_count
      ~number_of_topics
      ~k
      ~total_stake_weight:(Int64.of_int total)
      (Int64.of_int sw)
  in
  (* Mutant (a): drop the [k] factor — ceil (sw * N / total). *)
  let mutant_drop_k ~total sw =
    if Compare.Int.(total <= 0) || Compare.Int.(sw <= 0) then 0
    else
      let num = Z.(mul (of_int sw) (of_int number_of_topics)) in
      min number_of_topics (Z.to_int (Z.cdiv num (Z.of_int total)))
  in
  (* Mutant (b): floor instead of ceil — kills the small-baker floor. *)
  let mutant_floor ~total sw =
    if Compare.Int.(total <= 0) || Compare.Int.(sw <= 0) then 0
    else
      let num =
        Z.(mul (mul (of_int k) (of_int sw)) (of_int number_of_topics))
      in
      min number_of_topics (Z.to_int (Z.div num (Z.of_int total)))
  in
  (* (a) On a mid-stake delegate, dropping [k] shrinks the size (real 26 vs 7),
     so the "size" assertion would catch the mutant. *)
  if Compare.Int.(real ~total:100 10 = mutant_drop_k ~total:100 10) then
    Test.fail
      "planted fault (drop k): mutant size indistinguishable from real (the \
       size assertion would not catch it)" ;
  Check.((real ~total:100 10 = 26) int) ~error_msg:"drop-k probe: real %L <> %R" ;
  Check.((mutant_drop_k ~total:100 10 = 7) int)
    ~error_msg:"drop-k probe: mutant %L <> %R" ;
  (* (b) On a tiny baker, the floor gives 1 but the floor-mutant drops to 0 —
     i.e. the "floor: ... >= 1" assertion would go red under this mutant. *)
  Check.((real ~total:1_000_000 1 = 1) int)
    ~error_msg:"floor probe: real %L <> %R" ;
  Check.((mutant_floor ~total:1_000_000 1 = 0) int)
    ~error_msg:
      "floor probe: floor-mutant should drop the small baker to %R, got %L" ;
  Lwt.return_unit

(* ----- Step 9-b: the per-slot topic permutation pi = H(commitment) ----- *)

let perm_number_of_topics = 64

let commitment_size =
  Stdlib.Bytes.length
    (Data_encoding.Binary.to_bytes_exn
       Alpha_context.Dal.Slot.Commitment.encoding
       Alpha_context.Dal.Slot.Commitment.zero)

(* A distinct dummy commitment per [seed] (raw bytes of the right size; no valid
   pre-image needed — pi only hashes the bytes). *)
let mint_commitment seed =
  Data_encoding.Binary.of_bytes_exn
    Alpha_context.Dal.Slot.Commitment.encoding
    (Stdlib.Bytes.make commitment_size (Char.chr (seed land 0xff)))

(* A dummy commitment with independently-chosen [row]/[col] root bytes. The
   commitment encoding is [row_root (32B) ‖ col_root (32B)] (see
   {!Dal.Slot.Commitment.encoding}), so the first half is the row-root and the
   second the col-root. Lets a test vary one root while holding the other fixed. *)
let mint_commitment_rc ~row ~col =
  let half = commitment_size / 2 in
  let b = Stdlib.Bytes.make commitment_size '\000' in
  Stdlib.Bytes.fill b 0 half (Char.chr (row land 0xff)) ;
  Stdlib.Bytes.fill b half (commitment_size - half) (Char.chr (col land 0xff)) ;
  Data_encoding.Binary.of_bytes_exn Alpha_context.Dal.Slot.Commitment.encoding b

let perm_image commitment =
  let perm =
    Dal_committee_repr.topic_permutation
      commitment
      ~number_of_topics:perm_number_of_topics
  in
  Stdlib.List.init perm_number_of_topics perm

(* pi is a bijection of [0, number_of_topics): its image is exactly that set. *)
let () =
  register_test
    ~title:"topic_permutation is a bijection"
    ~additional_tags:["topic"; "permutation"]
  @@ fun () ->
  let image = perm_image (mint_commitment 1) in
  let sorted = Stdlib.List.sort Compare.Int.compare image in
  Check.(
    (sorted = Stdlib.List.init perm_number_of_topics (fun i -> i)) (list int))
    ~error_msg:"image is not a permutation of [0, number_of_topics): %L vs %R" ;
  Lwt.return_unit

(* Same commitment ⇒ same permutation. *)
let () =
  register_test
    ~title:"topic_permutation is deterministic"
    ~additional_tags:["topic"; "permutation"; "determinism"]
  @@ fun () ->
  let c = mint_commitment 7 in
  Check.((perm_image c = perm_image c) (list int))
    ~error_msg:"non-deterministic permutation: %L vs %R" ;
  Lwt.return_unit

(* Different commitments ⇒ different permutation (the per-publication
   unpredictability: each slot redraws which physical line each topic carries). *)
let () =
  register_test
    ~title:"topic_permutation differs per commitment"
    ~additional_tags:["topic"; "permutation"; "unpredictability"]
  @@ fun () ->
  if
    Stdlib.List.equal
      Int.equal
      (perm_image (mint_commitment 1))
      (perm_image (mint_commitment 2))
  then Test.fail "two distinct commitments produced the same permutation" ;
  Lwt.return_unit

(* pi is seeded by the *whole* commitment, both roots (design.md §4:
   pi = H(commitment)) — not by the row-root alone. Regression test: two
   commitments sharing a row_root but differing in col_root must still draw
   different permutations. (This fails against a row_root-only seeding, which
   would ignore col_root.) *)
let () =
  register_test
    ~title:"topic_permutation depends on both roots"
    ~additional_tags:["topic"; "permutation"; "unpredictability"]
  @@ fun () ->
  (* Same row_root, different col_root: col_root must matter. *)
  if
    Stdlib.List.equal
      Int.equal
      (perm_image (mint_commitment_rc ~row:0xaa ~col:0x01))
      (perm_image (mint_commitment_rc ~row:0xaa ~col:0x02))
  then
    Test.fail
      "commitments sharing row_root but differing in col_root produced the \
       same permutation (col_root ignored)" ;
  (* Same col_root, different row_root: row_root must matter too. *)
  if
    Stdlib.List.equal
      Int.equal
      (perm_image (mint_commitment_rc ~row:0x01 ~col:0xbb))
      (perm_image (mint_commitment_rc ~row:0x02 ~col:0xbb))
  then
    Test.fail "commitments differing in row_root produced the same permutation" ;
  Lwt.return_unit
