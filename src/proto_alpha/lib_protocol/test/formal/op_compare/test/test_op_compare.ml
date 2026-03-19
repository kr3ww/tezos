(*****************************************************************************)
(*                                                                           *)
(* SPDX-License-Identifier: MIT                                              *)
(* SPDX-FileCopyrightText: 2025 Nomadic Labs, <contact@nomadic-labs.com>     *)
(*                                                                           *)
(*****************************************************************************)

(** test_op_compare — QCheck property-based tests for the extracted model.

    Tests [Op_compare.compare_weight] for total-order properties:
      1. Reflexivity   — [compare_weight w w = Eq]
      2. Antisymmetry  — [sign (cmp w1 w2) = -sign (cmp w2 w1)]
      3. Transitivity  — [w1 < w2 ∧ w2 < w3 → w1 < w3]
      4. Totality      — [cmp w1 w2 ≤ 0 ∨ cmp w2 w1 ≤ 0]

    Semantic tests:
      5. Cross-pass    — consensus always beats non-consensus
      6. Manager ratio — higher fee/gas ratio wins

    These tests complement the Rocq proofs in [OpCmpTotalOrder.v]: the proofs
    hold for all [Z] inputs; these tests catch extraction bugs, integration
    regressions, and off-by-one errors in the OCaml shim or dune wiring.

    For cross-protocol agreement testing (model vs [Operation_repr.compare_operation_weight]),
    a separate test executable linked with [tezos-protocol-alpha.protocol] is
    planned.  See [FILES.md] for the roadmap. *)

open Op_compare

(* ------------------------------------------------------------------ *)
(* Generators                                                           *)
(* ------------------------------------------------------------------ *)

let gen_bytes =
  QCheck.Gen.(list_size (int_range 0 8) (int_range 0 255))

let gen_nat = QCheck.Gen.int_range 0 200

let gen_z = QCheck.Gen.int_range (-200) 200

let gen_z_pos = QCheck.Gen.int_range 1 1000

let gen_weight : operation_weight QCheck.Gen.t =
  let open QCheck.Gen in
  oneof
    [ map3 (fun l r s -> OW_preattestation (l, r, s)) gen_nat gen_nat gen_nat
    ; map
        (fun (l, r, s, d) -> OW_attestation (l, r, s, d))
        (tup4 gen_nat gen_nat gen_nat gen_nat)
    ; map3
        (fun l r c -> OW_aggregate (l, r, c))
        gen_nat
        gen_nat
        (list_size (int_range 0 5) gen_nat)
    ; map2 (fun p s -> OW_proposals (p, s)) gen_z gen_bytes
    ; map2 (fun p s -> OW_ballot (p, s)) gen_z gen_bytes
    ; map2 (fun l r -> OW_double_consensus (l, r)) gen_nat gen_nat
    ; map3
        (fun l r h -> OW_double_baking (l, r, h))
        gen_nat gen_nat gen_bytes
    ; map2 (fun l d -> OW_dal_entrapment (l, d)) gen_nat gen_nat
    ; map (fun r -> OW_vdf_revelation r) gen_bytes
    ; map (fun l -> OW_seed_nonce l) gen_z
    ; map (fun p -> OW_activate_account p) gen_bytes
    ; map (fun p -> OW_drain_delegate p) gen_bytes
    ; map3
        (fun fee gas src -> OW_manager (fee, gas, src))
        gen_z_pos gen_z_pos gen_bytes
    ; return OW_noop
    ]

let arb_weight = QCheck.make gen_weight

let arb_pair = QCheck.make (QCheck.Gen.pair gen_weight gen_weight)

let arb_triple = QCheck.make (QCheck.Gen.triple gen_weight gen_weight gen_weight)

(* ------------------------------------------------------------------ *)
(* Helpers                                                              *)
(* ------------------------------------------------------------------ *)

let cmp_to_int = function Lt -> -1 | Eq -> 0 | Gt -> 1

let sign x = if x < 0 then -1 else if x > 0 then 1 else 0

let cmp w1 w2 = cmp_to_int (compare_weight w1 w2)

(* ------------------------------------------------------------------ *)
(* § 1–4  Total-order properties                                        *)
(* ------------------------------------------------------------------ *)

let test_reflexivity =
  QCheck.Test.make
    ~name:"reflexivity: compare_weight w w = Eq"
    ~count:5000
    arb_weight
    (fun w -> compare_weight w w = Eq)

let test_antisymmetry =
  QCheck.Test.make
    ~name:"antisymmetry: sign(cmp w1 w2) = -sign(cmp w2 w1)"
    ~count:5000
    arb_pair
    (fun (w1, w2) -> sign (cmp w1 w2) = -(sign (cmp w2 w1)))

let test_transitivity_lt =
  QCheck.Test.make
    ~name:"transitivity: w1 < w2 ∧ w2 < w3 → w1 < w3"
    ~count:5000
    arb_triple
    (fun (w1, w2, w3) ->
      not (cmp w1 w2 < 0 && cmp w2 w3 < 0) || cmp w1 w3 < 0)

let test_transitivity_gt =
  QCheck.Test.make
    ~name:"transitivity: w1 > w2 ∧ w2 > w3 → w1 > w3"
    ~count:5000
    arb_triple
    (fun (w1, w2, w3) ->
      not (cmp w1 w2 > 0 && cmp w2 w3 > 0) || cmp w1 w3 > 0)

let test_totality =
  QCheck.Test.make
    ~name:"totality: cmp w1 w2 ≤ 0 ∨ cmp w2 w1 ≤ 0"
    ~count:5000
    arb_pair
    (fun (w1, w2) -> cmp w1 w2 <= 0 || cmp w2 w1 <= 0)

(* ------------------------------------------------------------------ *)
(* § 5–6  Semantic properties                                           *)
(* ------------------------------------------------------------------ *)

let test_cross_pass_consensus =
  QCheck.Test.make
    ~name:"cross-pass: consensus (pass 0) beats all other passes"
    ~count:5000
    arb_pair
    (fun (w1, w2) ->
      let p1 = pass_of w1 in
      let p2 = pass_of w2 in
      if p1 = pass_consensus && p2 <> pass_consensus
      then compare_weight w1 w2 = Gt
      else true)

let test_cross_pass_noop =
  QCheck.Test.make
    ~name:"cross-pass: noop (pass 4) loses to all non-noop"
    ~count:5000
    arb_pair
    (fun (w1, w2) ->
      let p1 = pass_of w1 in
      let p2 = pass_of w2 in
      if p1 = pass_noop && p2 <> pass_noop
      then compare_weight w1 w2 = Lt
      else true)

let test_manager_ratio =
  QCheck.Test.make
    ~name:"manager: higher fee/gas ratio wins (same source)"
    ~count:5000
    (QCheck.make
       QCheck.Gen.(
         let* fee1 = int_range 1 500 in
         let* gas1 = int_range 1 500 in
         let* fee2 = int_range 1 500 in
         let* gas2 = int_range 1 500 in
         return (fee1, gas1, fee2, gas2)))
    (fun (fee1, gas1, fee2, gas2) ->
      let w1 = OW_manager (fee1, gas1, []) in
      let w2 = OW_manager (fee2, gas2, []) in
      let r1 = fee1 * gas2 in
      let r2 = fee2 * gas1 in
      let expected_cmp =
        if r1 > r2 then Gt else if r1 < r2 then Lt else Eq
      in
      compare_weight w1 w2 = expected_cmp)

let test_manager_gas_zero =
  QCheck.Test.make
    ~name:"manager: gas = 0 treated as gas = 1"
    ~count:1000
    (QCheck.make QCheck.Gen.(int_range 1 1000))
    (fun fee ->
      compare_weight (OW_manager (fee, 0, [])) (OW_manager (fee, 1, [])) = Eq)

(* ------------------------------------------------------------------ *)
(* Main                                                                 *)
(* ------------------------------------------------------------------ *)

let () =
  let suite =
    [ test_reflexivity
    ; test_antisymmetry
    ; test_transitivity_lt
    ; test_transitivity_gt
    ; test_totality
    ; test_cross_pass_consensus
    ; test_cross_pass_noop
    ; test_manager_ratio
    ; test_manager_gas_zero
    ]
  in
  let errcode = QCheck_runner.run_tests ~verbose:true suite in
  exit errcode
