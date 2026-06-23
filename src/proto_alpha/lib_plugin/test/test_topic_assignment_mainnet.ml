(*****************************************************************************)
(*                                                                           *)
(* SPDX-License-Identifier: MIT                                              *)
(* SPDX-FileCopyrightText: 2026 Nomadic Labs <contact@nomadic-labs.com>      *)
(*                                                                           *)
(*****************************************************************************)

(** Testing
    -------
    Component:    Plugin.Dal_services (per-cycle line-topic assignment, step 9-a)
    Invocation:   dune exec src/proto_alpha/lib_plugin/test/main.exe \
                  -- --file test_topic_assignment_mainnet.ml
    Subject:      Simulate [Dal_services.assign_topics] on real Mainnet stake
                  distributions (cycles 1269-1273, fixture
                  topic_assignment_mainnet_data.ml). Logs a sweep over
                  (nb_topics, k), and asserts that the *current Mainnet
                  parameters* (constants_mainnet) yield good properties — in
                  particular every topic is covered (#zero = 0). This ties the
                  committed nb_topics/dal_topic_coverage to a soundness check:
                  lowering k or raising nb_topics past ~ln(nb_topics) would
                  reintroduce uncovered topics and fail this test.
*)

let register_test =
  Helpers.register_test
    ~__FILE__
    ~file_title:"topic_assignment_mainnet"
    ~file_tags:["dal"; "topic_assignment"; "mainnet"]

let total ds = List.fold_left (fun a (_, w) -> Int64.add a w) 0L ds

(* Parse the b58 fixture into protocol pkhs. *)
let cycles =
  List.map
    (fun (c, entries) ->
      let delegates =
        List.map
          (fun (pkh_s, w) ->
            (Signature.Public_key_hash.of_b58check_exn pkh_s, w))
          entries
      in
      (c, delegates))
    Topic_assignment_mainnet_data.cycles

type stats = {
  v : int;
  floored : int;
  count_min : int;
  count_median : int;
  count_max : int;
  cov_mean : float;
  cov_min : int;
  cov_max : int;
  cov_zero : int;
}

let compute ~nb_topics ~k delegates =
  let assignment =
    Dal_services.assign_topics
      ~nb_topics
      ~k
      ~total_stake_weight:(total delegates)
      delegates
  in
  let counts =
    List.map (fun (_, t) -> List.length t) assignment |> Array.of_list
  in
  Array.sort compare counts ;
  let coverage = Array.make nb_topics 0 in
  List.iter
    (fun (_, t) -> List.iter (fun j -> coverage.(j) <- coverage.(j) + 1) t)
    assignment ;
  let sum = Array.fold_left ( + ) 0 coverage in
  let v = Array.length counts in
  {
    v;
    floored =
      Array.to_list counts |> List.filter (fun c -> c = 1) |> List.length;
    count_min = counts.(0);
    count_median = counts.(v / 2);
    count_max = counts.(v - 1);
    cov_mean = float_of_int sum /. float_of_int nb_topics;
    cov_min = Array.fold_left min max_int coverage;
    cov_max = Array.fold_left max 0 coverage;
    cov_zero =
      Array.to_list coverage |> List.filter (fun c -> c = 0) |> List.length;
  }

let log_stats ~nb_topics ~k ~cycle s =
  Log.info
    "  nb_topics=%d k=%d cycle %d: v=%d | count[min %d med %d max %d] | \
     floor(=1) %d (%.0f%%) | coverage[mean %.2f min %d max %d #zero %d]"
    nb_topics
    k
    cycle
    s.v
    s.count_min
    s.count_median
    s.count_max
    s.floored
    (100. *. float_of_int s.floored /. float_of_int s.v)
    s.cov_mean
    s.cov_min
    s.cov_max
    s.cov_zero

(* Informative sweep over (nb_topics, k) — logged, not asserted. Shows the
   regime transition from floor-dominated (small nb_topics) to proportional, and
   how uncovered topics (#zero) shrink as k grows. Run on a single recent cycle
   (they barely differ) to keep it cheap. *)
let () =
  register_test ~title:"mainnet sweep (informative)" ~additional_tags:["sweep"]
  @@ fun () ->
  let cycle, delegates =
    match List.rev cycles with last :: _ -> last | [] -> assert false
  in
  List.iter
    (fun (nb_topics, k) ->
      log_stats ~nb_topics ~k ~cycle (compute ~nb_topics ~k delegates))
    [(32, 4); (1024, 4); (8192, 4); (8192, 8); (32768, 8)] ;
  Lwt.return_unit

(* Regression guard: the committed Mainnet parameters must give a sound, well
   behaved assignment on real Mainnet stake. *)
let () =
  register_test
    ~title:"mainnet parameters: every topic covered"
    ~additional_tags:["coverage"; "soundness"]
  @@ fun () ->
  let dal = Default_parameters.constants_mainnet.dal in
  let nb_topics = dal.nb_topics and k = dal.dal_topic_coverage in
  Log.info "constants_mainnet: nb_topics=%d dal_topic_coverage=%d" nb_topics k ;
  List.iter
    (fun (cycle, delegates) ->
      let s = compute ~nb_topics ~k delegates in
      log_stats ~nb_topics ~k ~cycle s ;
      (* No uncovered topic: a line on an uncovered topic would be checked by
         nobody. *)
      Check.((s.cov_zero = 0) int)
        ~error_msg:
          (Printf.sprintf "cycle %d: %%L topics uncovered (want %%R)" cycle) ;
      Check.((s.cov_min >= 1) int)
        ~error_msg:(Printf.sprintf "cycle %d: min coverage %%L < %%R" cycle) ;
      (* Small-baker floor: every (positive-stake) baker holds at least one
         topic. *)
      Check.((s.count_min >= 1) int)
        ~error_msg:
          (Printf.sprintf "cycle %d: a baker holds %%L topics (< %%R)" cycle) ;
      (* Mean coverage is at least k (the ceiling only ever over-covers). *)
      if s.cov_mean < float_of_int k then
        Test.fail "cycle %d: mean coverage %f < k = %d" cycle s.cov_mean k)
    cycles ;
  Lwt.return_unit
