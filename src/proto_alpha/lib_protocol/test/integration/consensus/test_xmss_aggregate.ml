(*****************************************************************************)
(*                                                                           *)
(* SPDX-License-Identifier: MIT                                              *)
(* SPDX-FileCopyrightText: 2026 Nomadic Labs <contact@nomadic-labs.com>      *)
(*                                                                           *)
(*****************************************************************************)

(** Testing
    -------
    Component:  Protocol (XMSS aggregate)
    Invocation: dune exec src/proto_alpha/lib_protocol/test/integration/consensus/main.exe \
                  -- --file test_xmss_aggregate.ml
    Subject:    Validation and application of XMSS (multi-message)
                attestation aggregates.
*)

open Protocol
open Alpha_context

(* Initialises a genesis where all bootstrap delegates use XMSS (tz6)
   consensus keys. Since XMSS keys cannot be manager keys, the delegates keep
   regular (ed25519) manager keys and are given XMSS consensus keys at genesis
   via [bootstrap_consensus_keys]. [consensus_threshold_size:0] lets us bake a
   block containing just our aggregate without requiring a full quorum of
   attestations (which the test baker does not aggregate for XMSS). *)
let init_genesis_with_xmss_consensus_keys ?policy ?(n = 5) () =
  let open Lwt_result_syntax in
  let*? manager_accounts = Account.generate_accounts n in
  let*? xmss_accounts =
    List.init ~when_negative_length:[] n (fun _ ->
        Account.new_account ~algo:Signature.Xmss ())
  in
  let bootstrap_consensus_keys =
    List.map (fun (a : Account.t) -> Some a.pk) xmss_accounts
  in
  let bootstrap_accounts =
    Account.make_bootstrap_accounts ~bootstrap_consensus_keys manager_accounts
  in
  let* genesis = Block.genesis ~consensus_threshold_size:0 bootstrap_accounts in
  let* b = Block.bake ?policy genesis in
  return (genesis, b)

(* Validates and applies an XMSS attestations aggregate over [committee]
   attesting [attested_block], in all modes. In mempool mode the operation is
   expected to be refused with {!Error_helpers.aggregate_in_mempool}. *)
let check_xmss_attestations_aggregate ~loc ~committee ~attested_block ?error ()
    =
  let open Lwt_result_syntax in
  let* operation = Op.xmss_attestations_aggregate ~committee attested_block in
  Op.check_validation_and_application_all_modes_different_outcomes
    ~loc
    ?application_error:error
    ?construction_error:error
    ~mempool_error:Error_helpers.aggregate_in_mempool
    ~predecessor:attested_block
    operation

(* A valid aggregate gathering all (XMSS) attesters of the block. *)
let test_xmss_attestations_aggregate_basic () =
  let open Lwt_result_syntax in
  let* _genesis, attested_block = init_genesis_with_xmss_consensus_keys () in
  let* attesters = Context.get_attesters (B attested_block) in
  let committee = List.map Op.attesting_slot_of_attester attesters in
  check_xmss_attestations_aggregate ~loc:__LOC__ ~committee ~attested_block ()

(* A valid aggregate with a single XMSS delegate. *)
let test_xmss_attestations_aggregate_single_delegate () =
  let open Lwt_result_syntax in
  let* _genesis, attested_block = init_genesis_with_xmss_consensus_keys () in
  let* attester = Context.get_attester (B attested_block) in
  let committee = [Op.attesting_slot_of_attester attester] in
  check_xmss_attestations_aggregate ~loc:__LOC__ ~committee ~attested_block ()

(* An aggregate whose proof does not match the committee must be rejected.
   We build an aggregate over the full committee but submit it with a proof
   computed over a strict subset, so verification fails. *)
let test_xmss_attestations_aggregate_invalid_proof () =
  let open Lwt_result_syntax in
  let* _genesis, attested_block = init_genesis_with_xmss_consensus_keys () in
  let* attesters = Context.get_attesters (B attested_block) in
  let committee = List.map Op.attesting_slot_of_attester attesters in
  (* Proof computed over only the first attester. *)
  let sub_committee =
    match committee with slot :: _ -> [slot] | [] -> assert false
  in
  let* full = Op.raw_xmss_attestations_aggregate ~committee attested_block in
  let* partial =
    Op.raw_xmss_attestations_aggregate ~committee:sub_committee attested_block
  in
  (* Splice the partial proof into the full-committee operation. *)
  let (Single (Xmss_attestations_aggregate {consensus_content; committee; _})) =
    full.protocol_data.contents
  in
  let (Single (Xmss_attestations_aggregate {proof = wrong_proof; _})) =
    partial.protocol_data.contents
  in
  let tampered =
    {
      full with
      protocol_data =
        {
          full.protocol_data with
          contents =
            Single
              (Xmss_attestations_aggregate
                 {consensus_content; committee; proof = wrong_proof});
        };
    }
  in
  let operation = Operation.pack tampered in
  let error = function
    | Validate_errors.Consensus.Xmss_aggregate_verification_failure -> true
    | _ -> false
  in
  Op.check_validation_and_application_all_modes_different_outcomes
    ~loc:__LOC__
    ~application_error:error
    ~construction_error:error
    ~mempool_error:Error_helpers.aggregate_in_mempool
    ~predecessor:attested_block
    operation

(* A valid XMSS preattestations aggregate, included in a reproposal block.
   Preattestations attest the block's own (locked) payload, so the aggregate
   preattesting [b2] is included in a round-1 reproposal baked on [b1]. *)
let test_xmss_preattestations_aggregate_basic () =
  let open Lwt_result_syntax in
  let* _genesis, b1 = init_genesis_with_xmss_consensus_keys () in
  let* b2 = Block.bake b1 in
  let* attesters = Context.get_attesters (B b2) in
  let committee = List.map Op.attesting_slot_of_attester attesters in
  let* operation = Op.xmss_preattestations_aggregate ~committee b2 in
  let*! res =
    Block.bake_with_metadata
      ~policy:(By_round 1)
      ~payload_round:Round.zero
      ~locked_round:Round.zero
      ~operation
      b1
  in
  let*? (_ : Block.block_with_metadata) = res in
  return_unit

let tests =
  [
    Tztest.tztest
      "valid XMSS attestations aggregate"
      `Quick
      test_xmss_attestations_aggregate_basic;
    Tztest.tztest
      "valid XMSS preattestations aggregate"
      `Quick
      test_xmss_preattestations_aggregate_basic;
    Tztest.tztest
      "valid XMSS attestations aggregate (single delegate)"
      `Quick
      test_xmss_attestations_aggregate_single_delegate;
    Tztest.tztest
      "XMSS attestations aggregate with mismatched proof is rejected"
      `Quick
      test_xmss_attestations_aggregate_invalid_proof;
  ]

let () =
  Alcotest_lwt.run ~__FILE__ Protocol.name [("xmss aggregate", tests)]
  |> Lwt_main.run
