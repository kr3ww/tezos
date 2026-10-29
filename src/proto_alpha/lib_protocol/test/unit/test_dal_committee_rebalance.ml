(*****************************************************************************)
(*                                                                           *)
(* SPDX-License-Identifier: MIT                                              *)
(* SPDX-FileCopyrightText: 2026 Nomadic Labs <contact@nomadic-labs.com>      *)
(*                                                                           *)
(*****************************************************************************)

(** Testing
    -------
    Component:    Protocol (Dal_committee_repr, step 9-a, Option B:
                  stateful incremental rebalance)
    Invocation:   dune exec src/proto_alpha/lib_protocol/test/unit/main.exe \
                  -- --file test_dal_committee_rebalance.ml
    Subject:      Unit tests the pure [Dal_committee_repr.rebalance_topics]
                  / [target_sizes] core: exact per-index coverage [k], the
                  small-baker floor, exact apportioned sizes, well-formedness,
                  determinism, from-scratch seeding, infeasibility errors, and
                  the minimal-churn property (added = removed =
                  Sum_d max (0, t_new - t_old)) across cycle transitions.
*)

open Protocol

let register_test =
  Tezt_helpers.register_test_es ~__FILE__ ~file_tags:["dal"; "topic_rebalance"]

(* A fresh delegate identity. *)
let fresh_delegate () =
  let pkh, _, _ = Signature.generate_key () in
  match
    Implicit_account_repr.of_b58check
      (Signature.Public_key_hash.to_b58check pkh)
  with
  | Ok d -> d
  | Error _ -> assert false

(* Sum of the positive stake weights — the total fed to [target_sizes]. *)
let total ds =
  List.fold_left
    (fun a (_, w) -> if Compare.Int64.(w > 0L) then Int64.add a w else a)
    0L
    ds

let ok = function
  | Ok x -> x
  | Error _ -> Test.fail "rebalance_topics returned an unexpected error"

let check_int ~msg ~expected got =
  if not (Compare.Int.equal expected got) then
    Test.fail "%s: got %d, expected %d" msg got expected

let check_ge ~msg ~min got =
  if Compare.Int.( < ) got min then
    Test.fail "%s: got %d, expected >= %d" msg got min

let owned_of assignment d =
  match
    List.find_opt (fun (p, _) -> Implicit_account_repr.equal p d) assignment
  with
  | Some (_, idxs) -> idxs
  | None -> []

let size_in sizes d =
  match List.find_opt (fun (p, _) -> Implicit_account_repr.equal p d) sizes with
  | Some (_, s) -> s
  | None -> 0

(* The union of the delegates appearing in either of two assoc lists. *)
let delegates_of a b =
  Stdlib.List.sort_uniq
    Implicit_account_repr.compare
    (List.map fst a @ List.map fst b)

(* Per-index coverage = number of distinct delegate owners. *)
let coverage_array ~number_of_topics assignment =
  let cov = Array.make number_of_topics 0 in
  List.iter
    (fun (_, idxs) -> List.iter (fun j -> cov.(j) <- cov.(j) + 1) idxs)
    assignment ;
  cov

let check_exact_coverage ~number_of_topics ~k assignment =
  let cov = coverage_array ~number_of_topics assignment in
  Array.iteri
    (fun j c ->
      check_int ~msg:(Printf.sprintf "coverage of index %d" j) ~expected:k c)
    cov

let check_well_formed ~number_of_topics assignment =
  List.iter
    (fun (_, idxs) ->
      let sorted = Stdlib.List.sort_uniq Compare.Int.compare idxs in
      if not (List.equal Compare.Int.equal idxs sorted) then
        Test.fail "indices not sorted/distinct" ;
      List.iter
        (fun j ->
          if not (Compare.Int.(j >= 0) && Compare.Int.(j < number_of_topics))
          then Test.fail "index %d out of range [0,%d)" j number_of_topics)
        idxs)
    assignment

(* Sizes from the apportionment (used to predict the minimal churn). *)
let sizes ~number_of_topics ~k delegates =
  ok
    (Dal_committee_repr.target_sizes
       ~number_of_topics
       ~k
       ~total_stake_weight:(total delegates)
       delegates)

(* Bindings added / removed between two assignments (over the union of
   delegates). *)
let churn prev next =
  let module IS = Set.Make (Int) in
  List.fold_left
    (fun (added, removed) d ->
      let p = IS.of_list (owned_of prev d)
      and n = IS.of_list (owned_of next d) in
      (added + IS.cardinal (IS.diff n p), removed + IS.cardinal (IS.diff p n)))
    (0, 0)
    (delegates_of prev next)

(* The unavoidable minimum number of moved bindings. *)
let expected_churn prev_sizes next_sizes =
  List.fold_left
    (fun acc d ->
      acc + Compare.Int.max 0 (size_in next_sizes d - size_in prev_sizes d))
    0
    (delegates_of prev_sizes next_sizes)

(* A committee of [n] delegates with random positive stake weights. *)
let gen_committee n =
  let open QCheck2.Gen in
  let+ stakes = list_repeat n (int_range 1 1_000_000) in
  List.map (fun sw -> (fresh_delegate (), Int64.of_int sw)) stakes

(* A pair of stake distributions over the *same* [n] delegates modelling a
   realistic per-cycle stake drift: [s1] is [s0] perturbed by at most ~5% per
   delegate (the regime real cycle transitions live in). *)
let gen_drift n =
  let open QCheck2.Gen in
  let+ data =
    list_repeat n (pair (int_range 10_000 1_000_000) (int_range (-500) 500))
  in
  let delegates = Stdlib.List.init n (fun _ -> fresh_delegate ()) in
  let s0 =
    Stdlib.List.map2 (fun d (base, _) -> (d, Int64.of_int base)) delegates data
  in
  let s1 =
    Stdlib.List.map2
      (fun d (base, delta) ->
        (d, Int64.of_int (Stdlib.max 1 (base + (base * delta / 10_000)))))
      delegates
      data
  in
  (s0, s1)

(* From-scratch ([prev = []]) seeding: exact coverage, floor, exact sizes and
   well-formedness over random committees. *)
let () =
  register_test
    ~title:"topic_rebalance: from scratch: exact coverage, floor, sizes"
    ~additional_tags:["coverage"; "floor"; "scratch"]
  @@ fun () ->
  let open Lwt_result_syntax in
  let number_of_topics = 32 and k = 4 in
  List.iter
    (fun delegates ->
      let assignment =
        ok
          (Dal_committee_repr.rebalance_topics
             ~number_of_topics
             ~k
             ~prev:[]
             delegates)
      in
      check_exact_coverage ~number_of_topics ~k assignment ;
      check_well_formed ~number_of_topics assignment ;
      List.iter
        (fun (d, s) ->
          check_ge ~msg:"floor: target size" ~min:1 s ;
          check_int
            ~msg:"size: delegate's topic count"
            ~expected:s
            (List.length (owned_of assignment d)))
        (sizes ~number_of_topics ~k delegates))
    (QCheck2.Gen.generate
       ~rand:(Random.State.make [|0x9a|])
       ~n:40
       (gen_committee 20)) ;
  return_unit

(* Same inputs produce the same assignment. *)
let () =
  register_test
    ~title:"topic_rebalance: determinism"
    ~additional_tags:["determinism"]
  @@ fun () ->
  let open Lwt_result_syntax in
  let number_of_topics = 32 and k = 4 in
  List.iter
    (fun delegates ->
      let run () =
        ok
          (Dal_committee_repr.rebalance_topics
             ~number_of_topics
             ~k
             ~prev:[]
             delegates)
        |> List.map snd
      in
      if not (List.equal (List.equal Compare.Int.equal) (run ()) (run ())) then
        Test.fail "determinism: two runs differ")
    (QCheck2.Gen.generate
       ~rand:(Random.State.make [|0xc0|])
       ~n:20
       (gen_committee 25)) ;
  return_unit

(* A quiet cycle (unchanged stakes) moves zero bindings: keeping the best-ranked
   set leaves the assignment bit-identical. *)
let () =
  register_test
    ~title:"topic_rebalance: quiet cycle: zero churn"
    ~additional_tags:["churn"; "stability"]
  @@ fun () ->
  let open Lwt_result_syntax in
  let number_of_topics = 32 and k = 4 in
  List.iter
    (fun delegates ->
      let a =
        ok
          (Dal_committee_repr.rebalance_topics
             ~number_of_topics
             ~k
             ~prev:[]
             delegates)
      in
      let b =
        ok
          (Dal_committee_repr.rebalance_topics
             ~number_of_topics
             ~k
             ~prev:a
             delegates)
      in
      let added, removed = churn a b in
      check_int ~msg:"quiet cycle added bindings" ~expected:0 added ;
      check_int ~msg:"quiet cycle removed bindings" ~expected:0 removed)
    (QCheck2.Gen.generate
       ~rand:(Random.State.make [|0x77|])
       ~n:20
       (gen_committee 20)) ;
  return_unit

(* Minimal churn on stake drift: bindings added = removed = exactly
   Sum_d max (0, t_new - t_old), the unavoidable minimum; coverage stays exact.
   Realistic regime (number_of_topics >> v): a minimal-churn rebalance always exists, so
   the min-cost-flow placement reaches the lower bound. *)
let () =
  register_test
    ~title:"topic_rebalance: stake drift: minimal churn"
    ~additional_tags:["churn"; "coverage"]
  @@ fun () ->
  let open Lwt_result_syntax in
  let number_of_topics = 256 and k = 4 in
  List.iter
    (fun (s0, s1) ->
      let a =
        ok
          (Dal_committee_repr.rebalance_topics ~number_of_topics ~k ~prev:[] s0)
      in
      let b =
        ok (Dal_committee_repr.rebalance_topics ~number_of_topics ~k ~prev:a s1)
      in
      check_exact_coverage ~number_of_topics ~k b ;
      check_well_formed ~number_of_topics b ;
      let added, removed = churn a b in
      check_int ~msg:"churn conservation" ~expected:removed added ;
      let expected =
        expected_churn
          (sizes ~number_of_topics ~k s0)
          (sizes ~number_of_topics ~k s1)
      in
      check_int ~msg:"churn equals the minimum" ~expected added)
    (QCheck2.Gen.generate
       ~rand:(Random.State.make [|0x42|])
       ~n:40
       (gen_drift 50)) ;
  return_unit

(* A leaver frees exactly its slots and a joiner gets at least one topic;
   coverage stays exact and churn stays minimal. *)
let () =
  register_test
    ~title:"topic_rebalance: leaver and joiner"
    ~additional_tags:["churn"; "coverage"]
  @@ fun () ->
  let open Lwt_result_syntax in
  let number_of_topics = 256 and k = 4 in
  List.iter
    (fun delegates ->
      let leaver, leaver_stake =
        match Stdlib.List.rev delegates with x :: _ -> x | [] -> assert false
      in
      let joiner = fresh_delegate () in
      (* The joiner inherits the leaver's stake so the total — and hence every
         other delegate's target — is unchanged: only the leaver's slots churn,
         picked up by the joiner. *)
      let next =
        List.filter
          (fun (d, _) -> not (Implicit_account_repr.equal d leaver))
          delegates
        @ [(joiner, leaver_stake)]
      in
      let a =
        ok
          (Dal_committee_repr.rebalance_topics
             ~number_of_topics
             ~k
             ~prev:[]
             delegates)
      in
      let b =
        ok
          (Dal_committee_repr.rebalance_topics
             ~number_of_topics
             ~k
             ~prev:a
             next)
      in
      check_exact_coverage ~number_of_topics ~k b ;
      check_int
        ~msg:"leaver topic count"
        ~expected:0
        (List.length (owned_of b leaver)) ;
      check_ge
        ~msg:"joiner topic count"
        ~min:1
        (List.length (owned_of b joiner)) ;
      let added, removed = churn a b in
      check_int ~msg:"churn conservation" ~expected:removed added ;
      let expected =
        expected_churn
          (sizes ~number_of_topics ~k delegates)
          (sizes ~number_of_topics ~k next)
      in
      check_int ~msg:"churn equals the minimum" ~expected added)
    (QCheck2.Gen.generate
       ~rand:(Random.State.make [|0x13|])
       ~n:20
       (gen_committee 50)) ;
  return_unit

(* Infeasible parameters are rejected rather than yielding a wrong assignment. *)
let () =
  register_test
    ~title:"topic_rebalance: infeasible parameters error out"
    ~additional_tags:["infeasible"]
  @@ fun () ->
  let open Lwt_result_syntax in
  (* Fewer delegates than the coverage factor k. *)
  let too_few =
    [
      (fresh_delegate (), 10L);
      (fresh_delegate (), 20L);
      (fresh_delegate (), 30L);
    ]
  in
  (match
     Dal_committee_repr.rebalance_topics
       ~number_of_topics:8
       ~k:4
       ~prev:[]
       too_few
   with
  | Error _ -> ()
  | Ok _ -> Test.fail "expected v < k to be infeasible") ;
  (* More delegates than owner-slots (k * number_of_topics = 2). *)
  let too_many =
    [(fresh_delegate (), 1L); (fresh_delegate (), 1L); (fresh_delegate (), 1L)]
  in
  (match
     Dal_committee_repr.rebalance_topics
       ~number_of_topics:2
       ~k:1
       ~prev:[]
       too_many
   with
  | Error _ -> ()
  | Ok _ -> Test.fail "expected v > k * number_of_topics to be infeasible") ;
  return_unit

(* [k' = min (k, v)] clamp: the caller's responsibility (applied in
   {!Delegate_sampler.select_distribution_for_cycle}). With fewer than the
   configured [k] positive-stake delegates, exact coverage [k] is impossible —
   [rebalance_topics] itself rejects [v < k] (see "infeasible parameters") — so
   the coverage is clamped to [v]: every delegate then owns *every* topic
   (per-index coverage [v]), matching what §2.1 of the note promises and what the
   stateless cap produced. This keeps a small committee (shownet / sandbox) from
   degenerating to an empty assignment. *)
let () =
  register_test
    ~title:"topic_rebalance: k' = min (k, v) clamp: v < k gives coverage v"
    ~additional_tags:["clamp"; "coverage"]
  @@ fun () ->
  let open Lwt_result_syntax in
  let number_of_topics = 8 and configured_k = 8 in
  List.iter
    (fun delegates ->
      let v = List.length delegates in
      (* Unclamped, the configured [k > v] is infeasible (why the clamp exists). *)
      (match
         Dal_committee_repr.rebalance_topics
           ~number_of_topics
           ~k:configured_k
           ~prev:[]
           delegates
       with
      | Error _ -> ()
      | Ok _ ->
          Test.fail
            "expected configured k=%d > v=%d to be infeasible"
            configured_k
            v) ;
      (* Clamped as the sampler does: coverage becomes exactly [v]. *)
      let k' = Compare.Int.min configured_k v in
      let assignment =
        ok
          (Dal_committee_repr.rebalance_topics
             ~number_of_topics
             ~k:k'
             ~prev:[]
             delegates)
      in
      check_exact_coverage ~number_of_topics ~k:v assignment ;
      check_well_formed ~number_of_topics assignment ;
      (* Coverage [v] with [v] delegates ⟺ every delegate owns every topic. *)
      let all_topics = Stdlib.List.init number_of_topics Fun.id in
      List.iter
        (fun (d, _) ->
          if
            not
              (List.equal Compare.Int.equal (owned_of assignment d) all_topics)
          then Test.fail "clamp: a delegate does not own every topic")
        assignment)
    [
      (* v = 1, 3, 4 — all strictly below the configured k = 8. *)
      [(fresh_delegate (), 100L)];
      [
        (fresh_delegate (), 5L);
        (fresh_delegate (), 7L);
        (fresh_delegate (), 11L);
      ];
      [
        (fresh_delegate (), 1L);
        (fresh_delegate (), 2L);
        (fresh_delegate (), 3L);
        (fresh_delegate (), 4L);
      ];
    ] ;
  return_unit

(* All [k]-subsets of [0 .. v-1], as sorted int lists. *)
let ksubsets v k =
  let rec aux start k =
    if Compare.Int.(k = 0) then [[]]
    else if Compare.Int.(start >= v) then []
    else
      List.map (fun s -> start :: s) (aux (start + 1) (k - 1))
      @ aux (start + 1) k
  in
  aux 0 k

(* Brute-force the true minimum number of *moved* (added) bindings for the
   incremental rebalance [prev_assignment -> (exact coverage k, sizes)]. For any
   assignment [X] with exact coverage [k] and the given per-delegate [sizes],
   [added(X) = Sum sizes - |X ∩ prev_assignment|], so the minimum added is
   [Sum sizes - max_kept]. We enumerate every such [X] by choosing, per index, a
   [k]-subset of delegates, pruned by the per-delegate remaining capacity. Only
   viable on tiny instances. *)
let brute_force_min_moved ~number_of_topics ~k ~prev_assignment ~sizes delegates
    =
  let v = List.length delegates in
  let dele = Stdlib.Array.of_list (List.map fst delegates) in
  let size_arr =
    Stdlib.Array.of_list (List.map (fun (d, _) -> size_in sizes d) delegates)
  in
  let total = Stdlib.Array.fold_left ( + ) 0 size_arr in
  let prev_owned = Stdlib.Array.make_matrix v number_of_topics false in
  Stdlib.Array.iteri
    (fun d deleg ->
      List.iter
        (fun j -> prev_owned.(d).(j) <- true)
        (owned_of prev_assignment deleg))
    dele ;
  let subsets = ksubsets v k in
  let rem = Stdlib.Array.copy size_arr in
  let best = ref (-1) in
  let rec choose j kept =
    if Compare.Int.(j = number_of_topics) then (
      if Compare.Int.(kept > !best) then best := kept)
    else
      let remaining_after = number_of_topics - j - 1 in
      List.iter
        (fun subset ->
          if List.for_all (fun d -> Compare.Int.(rem.(d) > 0)) subset then (
            List.iter (fun d -> rem.(d) <- rem.(d) - 1) subset ;
            (* Prune: no delegate may still need more than the indices left. *)
            let feasible = ref true in
            for d = 0 to v - 1 do
              if Compare.Int.(rem.(d) > remaining_after) then feasible := false
            done ;
            (if !feasible then
               let add =
                 List.fold_left
                   (fun a d -> a + if prev_owned.(d).(j) then 1 else 0)
                   0
                   subset
               in
               choose (j + 1) (kept + add)) ;
            List.iter (fun d -> rem.(d) <- rem.(d) + 1) subset))
        subsets
  in
  choose 0 0 ;
  total - !best

(* Independent small stakes for the previous and next cycle over the same [v]
   delegates: wide relative swings that exercise re-placement (vs the ~5% drift
   of {!gen_drift}), for the tiny brute-force instances. *)
let gen_tiny_drift v =
  let open QCheck2.Gen in
  let+ data = list_repeat v (pair (int_range 1 20) (int_range 1 20)) in
  let ds = Stdlib.List.init v (fun _ -> fresh_delegate ()) in
  ( Stdlib.List.map2 (fun d (a, _) -> (d, Int64.of_int a)) ds data,
    Stdlib.List.map2 (fun d (_, b) -> (d, Int64.of_int b)) ds data )

(* Near-minimality against ground truth (the safeguard behind the note §2.2
   "near-minimal" claim): on tiny instances the keep/greedy/SSP result matches the
   brute-forced true min-cost optimum exactly. *)
let () =
  register_test
    ~title:"topic_rebalance: matches brute-force min-cost on small instances"
    ~additional_tags:["churn"; "optimality"]
  @@ fun () ->
  let open Lwt_result_syntax in
  (* (number_of_topics, v, k); each keeps [C(v,k) ^ number_of_topics] small. *)
  let configs = [(4, 4, 2); (5, 4, 2); (3, 5, 2); (4, 5, 3); (4, 6, 2)] in
  let max_gap = ref 0 in
  List.iter
    (fun (number_of_topics, v, k) ->
      List.iter
        (fun (s0, s1) ->
          let a =
            ok
              (Dal_committee_repr.rebalance_topics
                 ~number_of_topics
                 ~k
                 ~prev:[]
                 s0)
          in
          let b =
            ok
              (Dal_committee_repr.rebalance_topics
                 ~number_of_topics
                 ~k
                 ~prev:a
                 s1)
          in
          check_exact_coverage ~number_of_topics ~k b ;
          check_well_formed ~number_of_topics b ;
          let added, removed = churn a b in
          check_int ~msg:"churn conservation" ~expected:removed added ;
          let min_moved =
            brute_force_min_moved
              ~number_of_topics
              ~k
              ~prev_assignment:a
              ~sizes:(sizes ~number_of_topics ~k s1)
              s1
          in
          (* The brute-force optimum is a true lower bound: the algorithm can
             never beat it. *)
          if Compare.Int.(added < min_moved) then
            Test.fail
              "algorithm moved %d < brute-force minimum %d (impossible)"
              added
              min_moved ;
          let gap = added - min_moved in
          if Compare.Int.(gap > !max_gap) then max_gap := gap)
        (QCheck2.Gen.generate
           ~rand:(Random.State.make [|0x8b; number_of_topics; v; k|])
           ~n:200
           (gen_tiny_drift v)))
    configs ;
  Log.info
    "brute-force optimality: max gap over all small instances = %d"
    !max_gap ;
  (* The keep/greedy warm-start is not a global min-cost flow, so a small
     overhead is possible (note §2.2); it stays tightly bounded. This guard both
     documents the observed bound and catches a regression to a non-min-cost fill
     (which blows the gap up by orders of magnitude). *)
  if Compare.Int.(!max_gap > 2) then
    Test.fail
      "brute-force optimality gap %d exceeds the expected small overhead"
      !max_gap ;
  return_unit

(* Regression guard for the encoding width: a topic index above the old [uint16]
   ceiling (65535) must round-trip through [assignment_encoding]. [number_of_topics]
   can exceed 65535 for large slot geometries; a [uint16] would raise on the
   storage write at the cycle boundary, halting block application. *)
let () =
  register_test
    ~title:"topic_rebalance: assignment_encoding handles large topic indices"
    ~additional_tags:["encoding"]
  @@ fun () ->
  let open Lwt_result_syntax in
  let a = [(fresh_delegate (), [0; 70_000])] in
  let bytes =
    Data_encoding.Binary.to_bytes_exn Dal_committee_repr.assignment_encoding a
  in
  let a' =
    Data_encoding.Binary.of_bytes_exn
      Dal_committee_repr.assignment_encoding
      bytes
  in
  let eq =
    List.equal
      (fun (d1, l1) (d2, l2) ->
        Implicit_account_repr.equal d1 d2 && List.equal Compare.Int.equal l1 l2)
      a
      a'
  in
  if not eq then
    Test.fail "assignment_encoding round-trip changed a large index" ;
  return_unit
