(*****************************************************************************)
(*                                                                           *)
(* SPDX-License-Identifier: MIT                                              *)
(* SPDX-FileCopyrightText: 2025 Nomadic Labs <contact@nomadic-labs.com>      *)
(*                                                                           *)
(*****************************************************************************)

(** Testing
    -------
    Component:    Protocol Library
    Invocation:   dune exec src/proto_alpha/lib_protocol/test/pbt/main.exe \
                  -- --file test_dal_shard_assignment.ml
    Subject:      Operations in Dal_shard_assignment_repr
*)

open Qcheck2_helpers
open Protocol
module M = Dal_shard_assignment_repr

let pkhs =
  List.map
    Signature.Public_key_hash.of_b58check_exn
    [
      "tz1irJKkXS2DBWkU1NnmFQx1c1L7pbGg4yhk";
      "tz1aRoaRhSpRYvFdyvgWLL6TGyRoGF51wDjM";
      "tz3cqThj23Feu55KDynm7Vg81mCMpWDgzQZq";
      "tz3Zhs2dygr55yHyQyKjntAtY9bgfhLZ4Xj1";
      "tz1N7fL6KvRzD5Umy7yeX5uBa5wFsC5veuN2";
      "tz3iY4BXVpKC6JQ3KB7pwHKa1SVpitcfM4p2";
      "tz3XPXVG3rmMp7xioPNdj7DyUsFsTFwaG3Ws";
      "tz3h7UCrLoFih8nrStVy8GcChtZiVuu1mDYD";
      "tz3ipHZQpBBFuxv7eKoFgGnTaU3RBhnS93yY";
      "tz3UC5hM9uCUiqmAw1pHdxjAdGueQMd8u3wf";
      "tz3UQN6nBQHofmgQ3pZannhiYE2CT7TEZFim";
      "tz1Sy81vSrRCLJrpnsyfVnn5BH6hhiK9vaBK";
    ]

let num_pkhs = List.length pkhs

let gen_weight = QCheck2.Gen.int_range 1 100

let rec take n = function
  | [] -> []
  | _ when n <= 0 -> []
  | x :: xs -> x :: take (n - 1) xs

let gen_weights =
  let open QCheck2.Gen in
  let* num_attesters = int_range 1 (List.length pkhs) in
  let* pkhs = shuffle_l pkhs in
  let selected_pkhs = take num_attesters pkhs in
  let* weights = list_size (return num_attesters) gen_weight in
  let weights = List.map Int64.of_int weights in
  return (Stdlib.List.combine selected_pkhs weights)

let sum weights = List.fold_left (fun acc (_, w) -> Int64.add acc w) 0L weights

module IntSet = Set.Make (Compare.Int)

let check_assignment ~number_of_shards ~total_weight weights assignment =
  (* Invariant 1: Each shard index is assigned to at least one attester *)
  let pkh_map = M.as_pkh_map assignment in
  let all_shards =
    List.flatten
      (List.map
         snd
         (Environment.Signature.Public_key_hash.Map.bindings pkh_map))
  in
  let all_shards_set = IntSet.of_list all_shards in
  let invariant1 = IntSet.cardinal all_shards_set = number_of_shards in

  (* Invariant 2: Each attester is assigned the correct number of shards *)
  let pkh_map = M.Internal_for_tests.get_assigned_indexes_map assignment in
  let invariant2 =
    Environment.Signature.Public_key_hash.Map.for_all
      (fun pkh assigned_shards ->
        let weight =
          match
            List.assoc ~equal:Signature.Public_key_hash.equal pkh weights
          with
          | None -> Stdlib.failwith "pkh not found"
          | Some w -> w
        in
        let expected =
          M.number_of_assigned_shards ~number_of_shards ~total_weight ~weight
        in
        let num_assigned_shards = List.length assigned_shards in
        let wrong =
          num_assigned_shards <> expected
          && (num_assigned_shards = 0 || num_assigned_shards + 1 <> expected)
        in
        not wrong)
      pkh_map
  in

  invariant1 && invariant2

let test_invariants ~number_of_shards ~num_iterations =
  QCheck2.Test.make
    ~name:"Shard assignment respects invariants"
    ~count:1000
    QCheck2.Gen.(
      pair
        gen_weights
        (pair (int_range 1 num_iterations) (int_range 1 number_of_shards)))
    (fun (weights, (num_updates, number_of_shards)) ->
      let total_weight = sum weights in
      let initial_assignment =
        M.init ~number_of_shards ~total_weight ~weights
      in
      let rec apply_updates assignment n =
        if n > num_updates then true
        else
          let weights = QCheck2.Gen.generate1 gen_weights in
          let total_weight = sum weights in
          let updated_assignment = M.update assignment ~total_weight ~weights in
          if
            check_assignment
              ~number_of_shards
              ~total_weight
              weights
              updated_assignment
          then apply_updates updated_assignment (n + 1)
          else false
      in
      apply_updates initial_assignment 1)

let () =
  Alcotest.run
    ~__FILE__
    Protocol.name
    [
      ( "dal_shard_assignment",
        qcheck_wrap [test_invariants ~number_of_shards:10 ~num_iterations:10] );
    ]
