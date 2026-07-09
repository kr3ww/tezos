(*****************************************************************************)
(*                                                                           *)
(* SPDX-License-Identifier: MIT                                              *)
(* SPDX-FileCopyrightText: 2026 Nomadic Labs <contact@nomadic-labs.com>      *)
(*                                                                           *)
(*****************************************************************************)

(** Testing
    -------
    Component:    Protocol (Dal_committee, step 9-a, Option B: consensus-state
                  degradation contract)
    Invocation:   dune exec src/proto_alpha/lib_protocol/test/unit/main.exe \
                  -- --file test_dal_committee_rebalance_consensus.ml
    Subject:      The cycle-boundary degradation contract of the stateful
                  committee assignment. When [rebalance_topics] is infeasible the
                  boundary logic stores [] rather than aborting the block; and
                  whether the stored assignment is [] (infeasible fallback) or
                  absent (the migration in-flight window, before the next
                  cycle-end seeds it), every consumer
                  ([Dal_committee_storage.topic_assignment] and
                  [Dal_committee_storage.delegate_to_line_count]) returns an
                  empty result — no crash, delegates simply get no topics.
*)

open Protocol

let register_test =
  Tezt_helpers.register_test_es
    ~__FILE__
    ~file_tags:["dal"; "topic_rebalance"; "consensus"]

(* A fresh delegate identity (mirrors test_dal_committee_rebalance.ml). *)
let fresh_delegate () =
  let pkh, _, _ = Signature.generate_key () in
  match
    Implicit_account_repr.of_b58check
      (Signature.Public_key_hash.to_b58check pkh)
  with
  | Ok d -> d
  | Error _ -> assert false

(* A raw context a couple of blocks in. *)
let raw_context () =
  let open Lwt_result_syntax in
  let* b, _contracts = Context.init1 () in
  let* inc = Incremental.begin_construction b in
  let ctxt = Incremental.alpha_ctxt inc in
  return (Alpha_context.Internal_for_tests.to_raw ctxt)

(* Query the consumers of the stored per-cycle assignment at [level] and assert
   each degrades to "no topics for anyone", without raising. (Step-10 per-dimension
   accounting no longer consumes the topic sets — it is a stake-weighted sum since
   "DAL slot availability as a stake-weighted sum" — so only the two
   {!Dal_committee_storage} consumers remain.) The consumers run in the protocol
   environment monad, wrapped to the shell [tzresult] with [let*@]. *)
let check_consumers_empty ctxt ~level =
  let open Lwt_result_wrap_syntax in
  let*@ ctxt, topics = Dal_committee_storage.topic_assignment ctxt ~level in
  if not (List.is_empty topics) then
    Test.fail
      "topic_assignment: expected [], got %d entries"
      (List.length topics) ;
  let*@ _ctxt, line_count =
    Dal_committee_storage.delegate_to_line_count ctxt ~level
  in
  if not (Implicit_account_repr.Map.is_empty line_count) then
    Test.fail "delegate_to_line_count: expected an empty map" ;
  return_unit

(* Task 6 — migration tolerate-empty window: with *no* assignment stored for the
   cycle (as right after a protocol migration, before the next cycle-end seeds
   it), every consumer returns empty, no exception. *)
let () =
  register_test
    ~title:"topic_rebalance_consensus: absent assignment -> empty consumers"
    ~additional_tags:["migration"]
  @@ fun () ->
  let open Lwt_result_wrap_syntax in
  let* ctxt = raw_context () in
  let level = Raw_context.current_level ctxt in
  (* Make the cycle's assignment absent (idempotent [remove], safe if unset). *)
  let*! ctxt =
    Storage.Dal_committee_assignment.remove ctxt level.Level_repr.cycle
  in
  check_consumers_empty ctxt ~level

(* Task 5 — []-on-infeasible degradation: an infeasible rebalance yields the
   dedicated error (which the cycle boundary maps to a stored []), and that stored
   [] degrades every consumer to "no topics" — the observable outcome being that a
   delegate assigned zero topics simply does not attest. *)
let () =
  register_test
    ~title:"topic_rebalance_consensus: infeasible stores [] -> empty consumers"
    ~additional_tags:["infeasible"]
  @@ fun () ->
  let open Lwt_result_wrap_syntax in
  (* The infeasible case the boundary guards against: more positive-stake
     delegates than [k * number_of_topics] owner-slots. [rebalance_topics] returns
     an error rather than a wrong assignment; the sampler maps it to a stored []. *)
  let too_many = Stdlib.List.init 5 (fun _ -> (fresh_delegate (), 1L)) in
  (match
     Dal_committee_repr.rebalance_topics
       ~number_of_topics:2
       ~k:1
       ~prev:[]
       too_many
   with
  | Error _ -> ()
  | Ok _ -> Test.fail "expected v > k * number_of_topics to be infeasible") ;
  (* The []-fallback: store [] explicitly (what the sampler stores on that error)
     and check every consumer degrades to "no topics". *)
  let* ctxt = raw_context () in
  let level = Raw_context.current_level ctxt in
  let*! ctxt =
    Storage.Dal_committee_assignment.add ctxt level.Level_repr.cycle []
  in
  check_consumers_empty ctxt ~level

(* Task 9 (wiring, commit 63941c7a08): [select_distribution_for_cycle] actually
   applies the [k' = min (k, v)] clamp — not just the pure core. With fewer
   bootstrap delegates ([v = 5]) than the coverage ([k = 8], set explicitly below
   so the test does not depend on the default [dal_topic_coverage]) and DAL
   enabled, the cycle boundary must store a *full-coverage* assignment (every
   delegate owns every topic, coverage [v]); without the clamp, [k > v] is
   infeasible and it would store [] (the fallback tested above). Reading the
   stored assignment after genesis (which runs the same clamp path via
   [init_first_cycles]) therefore distinguishes clamp-applied from not. *)
let () =
  register_test
    ~title:"topic_rebalance_consensus: cycle boundary applies k'=min(k,v) clamp"
    ~additional_tags:["clamp"; "migration"]
  @@ fun () ->
  let open Lwt_result_wrap_syntax in
  (* [k = 8 > v = 5] regardless of the default, so the clamp is exercised. *)
  let dal =
    {
      Tezos_protocol_alpha_parameters.Default_parameters.constants_test.dal with
      dal_topic_coverage = 8;
    }
  in
  let* b, _contracts = Context.init_n 5 ~dal_enable:true ~dal () in
  let* inc = Incremental.begin_construction b in
  let ctxt = Incremental.alpha_ctxt inc in
  let ctxt = Alpha_context.Internal_for_tests.to_raw ctxt in
  let level = Raw_context.current_level ctxt in
  let*?@ ctxt, number_of_topics = Dal_committee_storage.number_of_topics ctxt in
  let*@ stored =
    Storage.Dal_committee_assignment.find ctxt level.Level_repr.cycle
  in
  let assignment =
    match stored with
    | Some a -> a
    | None -> Test.fail "no committee assignment stored for the current cycle"
  in
  (* Clamp applied ⟺ the assignment is non-empty (k>v would otherwise be
     infeasible and stored as []). *)
  if List.is_empty assignment then
    Test.fail
      "cycle boundary stored [] — the k'=min(k,v) clamp was not applied (k=8 > \
       v=5 is infeasible without it)" ;
  (* Coverage [v]: every delegate owns every one of the [number_of_topics]
     indices. *)
  let full = Stdlib.List.init number_of_topics Fun.id in
  List.iter
    (fun (_delegate, topics) ->
      if not (List.equal Compare.Int.equal topics full) then
        Test.fail
          "clamp wiring: a delegate does not own all %d topics"
          number_of_topics)
    assignment ;
  Log.info
    "cycle-boundary clamp: %d delegate(s) each own all %d topic(s)"
    (List.length assignment)
    number_of_topics ;
  return_unit
