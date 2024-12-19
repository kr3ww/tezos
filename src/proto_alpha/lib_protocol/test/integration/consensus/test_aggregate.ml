(*****************************************************************************)
(*                                                                           *)
(* SPDX-License-Identifier: MIT                                              *)
(* Copyright (c) 2025 Nomadic Labs. <contact@nomadic-labs.com>               *)
(*                                                                           *)
(*****************************************************************************)

(** Testing
    -------
    Component:  Protocol (aggregate)
    Invocation: dune exec src/proto_alpha/lib_protocol/test/integration/consensus/main.exe \
                  -- --file test_aggregate.ml
*)

open Protocol

(* Init genesis with 5 accounts including at least 2 BLS *)
let init_genesis_with_some_bls_accounts ?policy ?dal_enable
    ?aggregate_attestation () =
  let open Lwt_result_syntax in
  let*? random_accounts = Account.generate_accounts 3 in
  let*? bls_accounts =
    List.init ~when_negative_length:[] 2 (fun _ ->
        Account.new_account ~algo:Signature.Bls ())
  in
  let bootstrap_accounts =
    Account.make_bootstrap_accounts (random_accounts @ bls_accounts)
  in
  let* genesis =
    Block.genesis
      ?dal_enable
      ?aggregate_attestation
      ~consensus_threshold_size:0
      bootstrap_accounts
  in
  let* b = Block.bake ?policy genesis in
  return (genesis, b)

let aggregate_in_mempool_error = function
  | Validate_errors.Consensus.Aggregate_in_mempool -> true
  | _ -> false

let aggregate_disabled_error = function
  | Validate_errors.Consensus.Aggregate_disabled -> true
  | _ -> false

let aggregate_unimplemented_error = function
  | Validate_errors.Consensus.Aggregate_not_implemented -> true
  | _ -> false

let test_aggregate_feature_flag_enabled () =
  let open Lwt_result_syntax in
  let* _genesis, attested_block =
    init_genesis_with_some_bls_accounts ~aggregate_attestation:true ()
  in
  Consensus_helpers.test_consensus_operation_all_modes_different_outcomes
    ~loc:__LOC__
    ~attested_block
    ~mempool_error:aggregate_in_mempool_error
    Aggregate

let test_aggregate_feature_flag_disabled () =
  let open Lwt_result_syntax in
  let* _genesis, attested_block =
    init_genesis_with_some_bls_accounts ~aggregate_attestation:false ()
  in
  Consensus_helpers.test_consensus_operation_all_modes_different_outcomes
    ~loc:__LOC__
    ~attested_block
    ~application_error:aggregate_disabled_error
    ~construction_error:aggregate_disabled_error
    ~mempool_error:aggregate_in_mempool_error
    Aggregate

let test_aggregate_attestation_with_a_single_bls_attestation () =
  let open Lwt_result_syntax in
  let* _genesis, block =
    init_genesis_with_some_bls_accounts ~aggregate_attestation:true ()
  in
  let* attesters = Context.get_attesters (B block) in
  let delegate, slot =
    (* Find an attester with a BLS consensus key. *)
    WithExceptions.Option.get
      ~loc:__LOC__
      (List.find_map
         (fun (attester : RPC.Validators.t) ->
           match (attester.consensus_key, attester.slots) with
           | Bls _, slot :: _ -> Some (attester.delegate, slot)
           | _ -> None)
         attesters)
  in
  let* attestation = Op.raw_attestation ~delegate ~slot block in
  let operation =
    WithExceptions.Option.get ~loc:__LOC__ (Op.aggregate [attestation])
  in
  let* _, (_, receipt) = Block.bake_with_metadata ~operation block in
  if
    List.exists
      Apply_results.(
        function
        | Operation_metadata
            {contents = Single_result (Attestations_aggregate_result _)} ->
            true
        | _ -> false)
      receipt
  then return_unit
  else Test.fail "No aggregate result found"

let test_aggregate_attestation_with_multiple_bls_attestations () =
  let open Lwt_result_syntax in
  let* _genesis, block =
    init_genesis_with_some_bls_accounts ~aggregate_attestation:true ()
  in
  let* attesters = Context.get_attesters (B block) in
  let* attestations =
    (* Find an attester with a BLS consensus key. *)
    List.filter_map_es
      (fun (attester : RPC.Validators.t) ->
        match (attester.consensus_key, attester.slots) with
        | Bls _, slot :: _ ->
            let* attestation =
              Op.raw_attestation ~delegate:attester.delegate ~slot block
            in
            return_some attestation
        | _ -> return_none)
      attesters
  in
  let operation =
    WithExceptions.Option.get ~loc:__LOC__ (Op.aggregate attestations)
  in
  let* _, (_, receipt) = Block.bake_with_metadata ~operation block in
  if
    List.exists
      Apply_results.(
        function
        | Operation_metadata
            {contents = Single_result (Attestations_aggregate_result _)} ->
            true
        | _ -> false)
      receipt
  then return_unit
  else Test.fail "No Attestations_aggregate_result found"

let tests =
  [
    Tztest.tztest
      "test_aggregate_feature_flag_enabled"
      `Quick
      test_aggregate_feature_flag_enabled;
    Tztest.tztest
      "test_aggregate_feature_flag_disabled"
      `Quick
      test_aggregate_feature_flag_disabled;
    Tztest.tztest
      "test_aggregate_attestation_with_a_single_bls_attestation"
      `Quick
      test_aggregate_attestation_with_a_single_bls_attestation;
    Tztest.tztest
      "test_aggregate_attestation_with_multiple_bls_attestations"
      `Quick
      test_aggregate_attestation_with_multiple_bls_attestations;
  ]

let () =
  Alcotest_lwt.run ~__FILE__ Protocol.name [("aggregate", tests)]
  |> Lwt_main.run
