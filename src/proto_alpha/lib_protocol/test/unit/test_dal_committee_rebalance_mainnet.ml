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
                  -- --file test_dal_committee_rebalance_mainnet.ml
    Subject:      Drives [Dal_committee_repr.rebalance_topics] across five
                  consecutive real Mainnet stake distributions (cycles 1269-1273,
                  fixture topic_assignment_mainnet_data.ml): seeds cycle 1269
                  from scratch then rebalances 1270..1273 in sequence. Asserts
                  exact coverage [k], the small-baker floor, exact apportioned
                  sizes and near-minimal churn on every transition, and logs the
                  bindings moved per transition (the headline Option-B metric).
*)

open Protocol

(* Mainnet-scale ZODA parameters: 8 distinct owners per line-topic over 8192
   virtual topics. v ~219 bakers <= k * number_of_topics = 65536, so the floor holds. *)
let number_of_topics = 8192

let k = 8

let register_test =
  Tezt_helpers.register_test_es
    ~__FILE__
    ~file_tags:["dal"; "topic_rebalance"; "mainnet"]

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

let check_le ~msg ~max got =
  if Compare.Int.( > ) got max then
    Test.fail "%s: got %d, expected <= %d" msg got max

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

let delegates_of a b =
  Stdlib.List.sort_uniq
    Implicit_account_repr.compare
    (List.map fst a @ List.map fst b)

let churn prev next =
  let module IS = Set.Make (Int) in
  List.fold_left
    (fun (added, removed) d ->
      let p = IS.of_list (owned_of prev d)
      and n = IS.of_list (owned_of next d) in
      (added + IS.cardinal (IS.diff n p), removed + IS.cardinal (IS.diff p n)))
    (0, 0)
    (delegates_of prev next)

let expected_churn prev_sizes next_sizes =
  List.fold_left
    (fun acc d ->
      acc + Compare.Int.max 0 (size_in next_sizes d - size_in prev_sizes d))
    0
    (delegates_of prev_sizes next_sizes)

let sizes delegates =
  ok
    (Dal_committee_repr.target_sizes
       ~number_of_topics
       ~k
       ~total_stake_weight:(total delegates)
       delegates)

(* Parse the b58 fixture into protocol delegate identities, keeping the cycle
   order. *)
let cycles =
  List.map
    (fun (c, entries) ->
      ( c,
        List.map
          (fun (pkh_s, w) ->
            match Implicit_account_repr.of_b58check pkh_s with
            | Ok d -> (d, w)
            | Error _ -> assert false)
          entries ))
    Topic_assignment_mainnet_data.cycles

let check_cycle ~cycle delegates assignment =
  (* Exact coverage k. *)
  let cov = Array.make number_of_topics 0 in
  List.iter
    (fun (_, idxs) -> List.iter (fun j -> cov.(j) <- cov.(j) + 1) idxs)
    assignment ;
  let cov_min = Array.fold_left min max_int cov in
  let cov_max = Array.fold_left max 0 cov in
  check_int
    ~msg:(Printf.sprintf "cycle %d: min coverage" cycle)
    ~expected:k
    cov_min ;
  check_int
    ~msg:(Printf.sprintf "cycle %d: max coverage" cycle)
    ~expected:k
    cov_max ;
  (* Floor + exact size for every positive-stake baker. *)
  List.iter
    (fun (d, s) ->
      check_ge ~msg:(Printf.sprintf "cycle %d: target size" cycle) ~min:1 s ;
      check_int
        ~msg:(Printf.sprintf "cycle %d: delegate's topic count" cycle)
        ~expected:s
        (List.length (owned_of assignment d)))
    (sizes delegates)

(* Seed cycle 1269 from scratch, then rebalance 1270..1273 in sequence. On each
   transition: check the invariants and that the moved bindings are conserved,
   at least the lower bound, and within a tiny overhead of it. *)
let () =
  register_test
    ~title:
      "topic_rebalance_mainnet: cycle sequence: exact coverage, floor, minimal \
       churn"
    ~additional_tags:["coverage"; "floor"; "churn"]
  @@ fun () ->
  let open Lwt_result_syntax in
  Log.info
    "ZODA Option-B rebalance: number_of_topics=%d k=%d"
    number_of_topics
    k ;
  let _ =
    List.fold_left
      (fun prev (cycle, delegates) ->
        let prev_assignment =
          match prev with Some (_, a, _) -> a | None -> []
        in
        let assignment =
          ok
            (Dal_committee_repr.rebalance_topics
               ~number_of_topics
               ~k
               ~prev:prev_assignment
               delegates)
        in
        check_cycle ~cycle delegates assignment ;
        (match prev with
        | None ->
            let bindings =
              List.fold_left
                (fun acc (_, idxs) -> acc + List.length idxs)
                0
                assignment
            in
            Log.info
              "  cycle %d: seeded from scratch, %d delegate(s), %d binding(s)"
              cycle
              (List.length delegates)
              bindings
        | Some (prev_cycle, prev_assignment, prev_delegates) ->
            let added, removed = churn prev_assignment assignment in
            let expected =
              expected_churn (sizes prev_delegates) (sizes delegates)
            in
            Log.info
              "  cycle %d->%d: moved %d binding(s) (added %d, removed %d; \
               lower bound %d, overhead %d)"
              prev_cycle
              cycle
              added
              added
              removed
              expected
              (added - expected) ;
            check_int
              ~msg:
                (Printf.sprintf
                   "cycle %d->%d: churn conservation"
                   prev_cycle
                   cycle)
              ~expected:removed
              added ;
            check_ge
              ~msg:
                (Printf.sprintf
                   "cycle %d->%d: churn vs lower bound"
                   prev_cycle
                   cycle)
              ~min:expected
              added ;
            (* Near-minimality regression guard, tightened to the empirically
               observed overhead (0, 4, 0, 0 across the four transitions — max 4)
               plus a small headroom. The keep/greedy warm-start is not a global
               min-cost flow (see the brute-force ground-truth test in
               test_dal_committee_rebalance.ml and note §2.2), so a tiny overhead
               is expected; a regression to a non-min-cost fill blows it up by
               orders of magnitude (7663 vs 33), which this bound still catches. *)
            check_le
              ~msg:
                (Printf.sprintf "cycle %d->%d: churn overhead" prev_cycle cycle)
              ~max:(expected + 8)
              added) ;
        Some (cycle, assignment, delegates))
      None
      cycles
  in
  return_unit

let assignment_equal a b =
  List.equal
    (fun (d1, l1) (d2, l2) ->
      Implicit_account_repr.equal d1 d2 && List.equal Compare.Int.equal l1 l2)
    a
    b

let cycle_delegates n =
  match List.find_opt (fun (c, _) -> Compare.Int.(c = n)) cycles with
  | Some (_, d) -> d
  | None -> Test.fail "cycle %d not in the fixture" n

(* Round-trip determinism — the real consensus hazard. The per-cycle assignment is
   stored (encoded), read back (decoded) next cycle, and fed to [rebalance_topics]
   as [~prev]. This asserts, at Mainnet scale, that (i) [assignment_encoding]
   encode -> decode is the identity, and (ii) re-seeding from the decoded
   assignment with unchanged stake moves zero bindings (so a decode drift or a
   non-idempotent quiet-cycle rebalance — either of which would fork consensus —
   is caught). *)
let () =
  register_test
    ~title:"topic_rebalance_mainnet: encoding round-trip + zero-churn re-seed"
    ~additional_tags:["determinism"; "encoding"]
  @@ fun () ->
  let open Lwt_result_syntax in
  let delegates = cycle_delegates 1269 in
  let a =
    ok
      (Dal_committee_repr.rebalance_topics
         ~number_of_topics
         ~k
         ~prev:[]
         delegates)
  in
  (* encode -> decode is the identity (exactly what the per-cycle storage does). *)
  let bytes =
    Data_encoding.Binary.to_bytes_exn Dal_committee_repr.assignment_encoding a
  in
  let a' =
    Data_encoding.Binary.of_bytes_exn
      Dal_committee_repr.assignment_encoding
      bytes
  in
  if not (assignment_equal a a') then
    Test.fail "assignment_encoding round-trip changed the assignment" ;
  (* Feeding the decoded assignment back as [prev] with unchanged stake yields the
     identical assignment and zero churn. *)
  let b =
    ok
      (Dal_committee_repr.rebalance_topics
         ~number_of_topics
         ~k
         ~prev:a'
         delegates)
  in
  let added, removed = churn a b in
  check_int ~msg:"round-trip re-seed added" ~expected:0 added ;
  check_int ~msg:"round-trip re-seed removed" ~expected:0 removed ;
  if not (assignment_equal a b) then
    Test.fail "re-seeding from the stored assignment changed it" ;
  return_unit

(* Microbenchmark of [rebalance_topics] at Mainnet parameters
   (number_of_topics = 8192, k = 8, ~219 bakers), on the three cases the note
   §2.2/§2.3 flags: the from-scratch seed (the per-cycle budget worst case), a
   quiet cycle (unchanged stake), and the fixture's highest-drift transition
   (1272->1273, 725 bindings moved). [ci_disabled] so the standard runtest skips
   it (the dir's [runtest] selects [/ci_disabled]); run it on demand with

     dune exec src/proto_alpha/lib_protocol/test/unit/main.exe -- \
       --file test_dal_committee_rebalance_mainnet.ml ci_disabled

   Timings (CPU time) go to [Log.report]. *)
let () =
  register_test
    ~title:"topic_rebalance_mainnet: benchmark"
    ~additional_tags:["ci_disabled"; "benchmark"]
  @@ fun () ->
  let open Lwt_result_syntax in
  let reps = 5 in
  let timed label f =
    let r = f () in
    (* warmed by the line above *)
    let t0 = Sys.time () in
    for _ = 1 to reps do
      ignore (f ())
    done ;
    let ms = (Sys.time () -. t0) *. 1000. /. float_of_int reps in
    Log.report "  %-24s %9.3f ms/rebalance" label ms ;
    r
  in
  let d1269 = cycle_delegates 1269 in
  Log.report
    "ZODA Option-B rebalance benchmark: number_of_topics=%d k=%d v=%d"
    number_of_topics
    k
    (List.length d1269) ;
  (* (i) from scratch (prev = []). *)
  let a1269 =
    timed "from-scratch seed" (fun () ->
        ok
          (Dal_committee_repr.rebalance_topics
             ~number_of_topics
             ~k
             ~prev:[]
             d1269))
  in
  (* (ii) quiet cycle: unchanged stake, prev = its own assignment (zero churn). *)
  let _ =
    timed "quiet cycle" (fun () ->
        ok
          (Dal_committee_repr.rebalance_topics
             ~number_of_topics
             ~k
             ~prev:a1269
             d1269))
  in
  (* (iii) highest-drift transition 1272 -> 1273. Build the real prev by running
     the actual sequence 1269 -> 1270 -> 1271 -> 1272. *)
  let step prev n =
    ok
      (Dal_committee_repr.rebalance_topics
         ~number_of_topics
         ~k
         ~prev
         (cycle_delegates n))
  in
  let a1272 = step (step (step a1269 1270) 1271) 1272 in
  let _ =
    timed "high-drift 1272->1273" (fun () ->
        ok
          (Dal_committee_repr.rebalance_topics
             ~number_of_topics
             ~k
             ~prev:a1272
             (cycle_delegates 1273)))
  in
  return_unit
