(*****************************************************************************)
(*                                                                           *)
(* SPDX-License-Identifier: MIT                                              *)
(* SPDX-FileCopyrightText: 2026 Nomadic Labs <contact@nomadic-labs.com>      *)
(*                                                                           *)
(*****************************************************************************)

(** Testing
    -------
    Component:    Protocol.Dal_committee (ZODA committee assignment, step 9)
    Invocation:   dune exec src/proto_alpha/lib_plugin/test/main.exe \
                  -- --file test_topic_assignment_mainnet.ml
    Subject:      On real Mainnet stake distributions (cycles 1269-1273, fixture
                  topic_assignment_mainnet_data.ml): (1) an informative sweep over
                  (number_of_topics, k) of the stateless
                  [Dal_committee_repr.assign_topics], which shows uncovered topics
                  appearing at small k (per-index coverage ~Poisson(k)) — the
                  motivation for the stateful scheme; and (2) a regression guard
                  that the *shipped* committee (Option B,
                  [Dal_committee_repr.rebalance_topics] — the scheme the cycle
                  boundary actually stores) gives *exact* coverage at the committed
                  Mainnet parameters: every topic owned by exactly k delegates, no
                  holes, for any k (so it does not depend on k >~ ln number_of_topics).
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

let compute ~number_of_topics ~k delegates =
  let assignment =
    Dal_committee_repr.assign_topics
      ~number_of_topics
      ~k
      ~total_stake_weight:(total delegates)
      delegates
  in
  let counts =
    List.map (fun (_, t) -> List.length t) assignment |> Array.of_list
  in
  Array.sort compare counts ;
  let coverage = Array.make number_of_topics 0 in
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
    cov_mean = float_of_int sum /. float_of_int number_of_topics;
    cov_min = Array.fold_left min max_int coverage;
    cov_max = Array.fold_left max 0 coverage;
    cov_zero =
      Array.to_list coverage |> List.filter (fun c -> c = 0) |> List.length;
  }

let log_stats ~number_of_topics ~k ~cycle s =
  Log.info
    "  number_of_topics=%d k=%d cycle %d: v=%d | count[min %d med %d max %d] | \
     floor(=1) %d (%.0f%%) | coverage[mean %.2f min %d max %d #zero %d]"
    number_of_topics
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

(* Informative sweep over (number_of_topics, k) — logged, not asserted. Shows the
   regime transition from floor-dominated (small number_of_topics) to proportional, and
   how uncovered topics (#zero) shrink as k grows. Run on a single recent cycle
   (they barely differ) to keep it cheap. *)
let () =
  register_test ~title:"mainnet sweep (informative)" ~additional_tags:["sweep"]
  @@ fun () ->
  let cycle, delegates =
    match List.rev cycles with last :: _ -> last | [] -> assert false
  in
  List.iter
    (fun (number_of_topics, k) ->
      log_stats
        ~number_of_topics
        ~k
        ~cycle
        (compute ~number_of_topics ~k delegates))
    [(32, 4); (1024, 4); (8192, 4); (8192, 8); (32768, 8)] ;
  Lwt.return_unit

(* The shipped committee: Option B ([rebalance_topics]), seeded from scratch with
   the [k' = min (k, v)] clamp the cycle boundary applies for small committees.
   Returns the effective coverage [k'] and the assignment. *)
let committee_assignment ~number_of_topics ~k delegates =
  let idelegates =
    List.map
      (fun (pkh, w) ->
        match
          Implicit_account_repr.of_b58check
            (Signature.Public_key_hash.to_b58check pkh)
        with
        | Ok d -> (d, w)
        | Error _ -> Test.fail "cannot convert pkh to an implicit account")
      delegates
  in
  let v =
    List.length (List.filter (fun (_, w) -> Compare.Int64.(w > 0L)) idelegates)
  in
  let k' = Compare.Int.min k v in
  match
    Dal_committee_repr.rebalance_topics
      ~number_of_topics
      ~k:k'
      ~prev:[]
      idelegates
  with
  | Ok assignment -> (k', assignment)
  | Error _ ->
      Test.fail "rebalance_topics: infeasible at the committed Mainnet params"

(* Regression guard: the committed Mainnet parameters must give a sound, well
   behaved committee on real Mainnet stake. *)
let () =
  register_test
    ~title:"mainnet parameters: committee gives exact coverage"
    ~additional_tags:["coverage"; "soundness"]
  @@ fun () ->
  let dal = Default_parameters.constants_mainnet.dal in
  (* number_of_topics = number_of_rows / lines_per_topic, derived from the
     committed cryptobox geometry exactly as the protocol does. *)
  let p = dal.cryptobox_parameters in
  let cryptobox =
    match
      Tezos_crypto_zodal.Cryptobox.make
        {
          redundancy_factor = p.redundancy_factor;
          page_size = p.page_size;
          slot_size = p.slot_size;
        }
    with
    | Ok t -> t
    | Error (`Fail msg) -> Test.fail "cannot build cryptobox: %s" msg
  in
  let number_of_topics =
    Tezos_crypto_zodal.Cryptobox.number_of_rows cryptobox / dal.lines_per_topic
  in
  let k = dal.dal_topic_coverage in
  Log.info
    "constants_mainnet: number_of_topics=%d (= number_of_rows %d / \
     lines_per_topic %d) k=%d"
    number_of_topics
    (Tezos_crypto_zodal.Cryptobox.number_of_rows cryptobox)
    dal.lines_per_topic
    k ;
  List.iter
    (fun (cycle, delegates) ->
      let k', assignment =
        committee_assignment ~number_of_topics ~k delegates
      in
      let coverage = Array.make number_of_topics 0 in
      List.iter
        (fun (_, topics) ->
          List.iter (fun j -> coverage.(j) <- coverage.(j) + 1) topics)
        assignment ;
      let cov_min = Array.fold_left min max_int coverage in
      let cov_max = Array.fold_left max 0 coverage in
      let cov_zero =
        Array.to_list coverage |> List.filter (fun c -> c = 0) |> List.length
      in
      let count_min =
        List.fold_left
          (fun m (_, topics) -> min m (List.length topics))
          max_int
          assignment
      in
      Log.info
        "cycle %d: coverage[min %d max %d #zero %d] count_min %d (k'=%d)"
        cycle
        cov_min
        cov_max
        cov_zero
        count_min
        k' ;
      (* Option B gives *exactly* k' owners per topic (k' = k at Mainnet scale,
         where v >> k): no uncovered topic — no ZODA line checked by nobody — and
         no over-coverage. *)
      Check.((cov_zero = 0) int)
        ~error_msg:
          (Printf.sprintf "cycle %d: %%L topics uncovered (want %%R)" cycle) ;
      Check.((cov_min = k') int)
        ~error_msg:
          (Printf.sprintf "cycle %d: min coverage %%L (want exactly %%R)" cycle) ;
      Check.((cov_max = k') int)
        ~error_msg:
          (Printf.sprintf "cycle %d: max coverage %%L (want exactly %%R)" cycle) ;
      (* Small-baker floor: every positive-stake baker holds at least one topic. *)
      Check.((count_min >= 1) int)
        ~error_msg:
          (Printf.sprintf "cycle %d: a baker holds %%L topics (< %%R)" cycle))
    cycles ;
  Lwt.return_unit
