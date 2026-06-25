(*****************************************************************************)
(*                                                                           *)
(* SPDX-License-Identifier: MIT                                              *)
(* SPDX-FileCopyrightText: 2026 Nomadic Labs <contact@nomadic-labs.com>      *)
(*                                                                           *)
(*****************************************************************************)

(* Testing
   -------
   Component:    lib_zodal_node — topic permutation π
   Invocation:   dune exec src/lib_zodal_node/test/main.exe
   Subject:      The node's replica of the per-slot permutation π
                 ([Topic_permutation.permutation]) has the step-9-b properties
                 (dal-pq-notes/step-9b-line-assignment.md §4): it is a bijection
                 of the topic-index space, deterministic, and differs per
                 commitment. (Byte-equality with the protocol's π is checked at
                 the tezt level via the [line_assignment] RPC cross-check.) *)

module Cryptobox = Tezos_crypto_zodal.Cryptobox

let t =
  match Cryptobox.make (Cryptobox.Internal_for_tests.parameters ()) with
  | Ok t -> t
  | Error (`Fail _) -> assert false

(* [lines_per_topic = 1], so the number of topics is the number of rows. *)
let number_of_topics = Cryptobox.number_of_rows t

let commitment seed =
  Cryptobox.Internal_for_tests.dummy_commitment
    ~state:(Random.State.make [|seed|])
    ()

let c1 = commitment 1

let c2 = commitment 2

(* The full image [pi(0); pi(1); ...; pi(number_of_topics - 1)]. *)
let image commitment =
  let pi = Topic_permutation.permutation commitment ~number_of_topics in
  Stdlib.List.init number_of_topics pi

(* π is a bijection of [0, number_of_topics): its image is exactly that set. *)
let test_bijection () =
  Alcotest.(check (list int))
    "the image of pi is a permutation of [0, number_of_topics)"
    (Stdlib.List.init number_of_topics Fun.id)
    (Stdlib.List.sort Stdlib.compare (image c1))

(* Same commitment ⇒ same permutation. *)
let test_deterministic () =
  Alcotest.(check (list int))
    "the same commitment yields the same permutation"
    (image c1)
    (image c1)

(* Distinct commitments ⇒ distinct permutations (the per-publication
   unpredictability the soundness bound relies on). *)
let test_differs_per_commitment () =
  Alcotest.(check bool)
    "the two test commitments differ"
    true
    (not (Cryptobox.Commitment.equal c1 c2)) ;
  Alcotest.(check bool)
    "distinct commitments yield distinct permutations"
    true
    (image c1 <> image c2)

let () =
  Alcotest.run
    ~__FILE__
    "ZODA DAL node topic permutation"
    [
      ( "topic_permutation",
        [
          Alcotest.test_case "bijection" `Quick test_bijection;
          Alcotest.test_case "deterministic" `Quick test_deterministic;
          Alcotest.test_case
            "differs per commitment"
            `Quick
            test_differs_per_commitment;
        ] );
    ]
