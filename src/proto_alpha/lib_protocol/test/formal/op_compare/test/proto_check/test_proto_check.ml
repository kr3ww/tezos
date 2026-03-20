(*****************************************************************************)
(*                                                                           *)
(* SPDX-License-Identifier: MIT                                              *)
(* SPDX-FileCopyrightText: 2025 Trili Tech <contact@trili.tech>              *)
(*                                                                           *)
(*****************************************************************************)

(** Proto conformance PBT: model-checks [Operation_repr.compare_operation_weight]
    (the real proto_alpha implementation) against [Op_compare.compare_weight]
    (the extracted Rocq model).

    For every randomly generated pair of [operation_weight] values the sign of
    [compare_operation_weight w1 w2] must equal the sign of
    [Op_compare.compare_weight (to_model w1) (to_model w2)].

    [Op_compare_shim.to_model] handles the type conversion between
    [Operation_repr.operation_weight] and [Op_compare.operation_weight].

    Complex protocol types (PKHs, block hashes, VDF solutions) are built from
    small fixed arrays derived at module initialisation; this is sufficient to
    exercise all ordering paths without needing a full generator for protocol
    types. *)

open Protocol
open Alpha_context

(* =========================================================================
   Fixed values for complex protocol types
   ========================================================================= *)

(** Four distinct Ed25519 accounts, created once.  Default algo is Ed25519. *)
let accounts = Array.init 4 (fun _ -> Account.new_account ())

let pkhs : Signature.Public_key_hash.t array =
  Array.map (fun a -> a.Account.pkh) accounts

let ed_pkhs : Ed25519.Public_key_hash.t array =
  Array.map
    (fun a ->
      match a.Account.pkh with
      | Signature.Ed25519 h -> h
      | _ -> assert false)
    accounts

(** Four distinct block hashes. *)
let block_hashes : Block_hash.t array =
  Array.init 4 (fun i ->
      Block_hash.hash_bytes [Bytes.make 1 (Char.chr (i + 1))])

(** Three VDF solutions — the minimal non-zero byte trick from
    operation_generator.ml. *)
let vdf_solutions : Seed_repr.vdf_solution array =
  Array.init 3 (fun i ->
      let open Environment.Vdf in
      let b = Bytes.create form_size_bytes in
      Bytes.set_int8 b 0 (i + 1) ;
      let result = Option.get (result_of_bytes_opt b) in
      let proof = Option.get (proof_of_bytes_opt b) in
      (result, proof))

(* =========================================================================
   Generators
   ========================================================================= *)

let pick arr =
  QCheck.Gen.map (fun i -> arr.(i mod Array.length arr)) QCheck.Gen.(int_range 0 3)

let gen_int32 = QCheck.Gen.(map Int32.of_int (int_range 0 100))

let gen_round_infos =
  QCheck.Gen.(
    let* level = gen_int32 in
    let* round = int_range 0 10 in
    return Operation_repr.{level; round})

let gen_proto_weight : Operation_repr.operation_weight QCheck.Gen.t =
  let open QCheck.Gen in
  let open Operation_repr in
  oneof
    [ (* Consensus *)
      (let* r = gen_round_infos in
       let* slot = int_range 0 200 in
       return (W (Consensus, Weight_preattestation {round = r; slot})))
    ; (let* r = gen_round_infos in
       let* slot = int_range 0 200 in
       let* dal_weight = int_range 0 16 in
       return (W (Consensus, Weight_attestation {round_infos = r; slot; dal_weight})))
    ; (let* r = gen_round_infos in
       let* committee = list_size (int_range 0 5) (int_range 0 200) in
       return (W (Consensus, Weight_attestations_aggregate {round = r; committee})))
      (* Voting *)
    ; (let* period = gen_int32 in
       let* pkh = pick pkhs in
       return (W (Voting, Weight_proposals (period, pkh))))
    ; (let* period = gen_int32 in
       let* pkh = pick pkhs in
       return (W (Voting, Weight_ballot (period, pkh))))
      (* Anonymous *)
    ; (let* level = gen_int32 in
       let* round = int_range 0 10 in
       return (W (Anonymous, Weight_double_consensus_operation {level; round})))
    ; (let* r = gen_round_infos in
       let* bh_hash = pick block_hashes in
       return (W (Anonymous, Weight_double_baking {round = r; bh_hash})))
    ; (let* level = gen_int32 in
       let* weight = int_range 0 16 in
       return (W (Anonymous, Weight_dal_entrapment_evidence {level; weight})))
    ; (let* sol = pick vdf_solutions in
       return (W (Anonymous, Weight_vdf_revelation sol)))
    ; (let* level = gen_int32 in
       return (W (Anonymous, Weight_seed_nonce_revelation level)))
    ; (let* pkh = pick ed_pkhs in
       return (W (Anonymous, Weight_activate_account pkh)))
    ; (let* pkh = pick pkhs in
       return (W (Anonymous, Weight_drain_delegate pkh)))
      (* Manager *)
    ; (let* fee = int_range 1 1000 in
       let* gas = int_range 1 1000 in
       let* pkh = pick pkhs in
       return (W (Manager, Weight_manager (Q.make (Z.of_int fee) (Z.of_int gas), pkh))))
      (* Noop *)
    ; return (W (Noop, Weight_noop))
    ]

(* =========================================================================
   Property
   ========================================================================= *)

let sign x = if x > 0 then 1 else if x < 0 then -1 else 0

let prop_proto_check =
  QCheck.Test.make
    ~name:"proto_check_compare_weight"
    ~count:500
    (QCheck.make (QCheck.Gen.pair gen_proto_weight gen_proto_weight))
    (fun (w1, w2) ->
      let proto = Operation_repr.compare_operation_weight w1 w2 in
      let model = Op_compare_shim.model_compare w1 w2 in
      sign proto = sign model)

(* =========================================================================
   Entry point
   ========================================================================= *)

let () = QCheck_runner.run_tests_main [prop_proto_check]
