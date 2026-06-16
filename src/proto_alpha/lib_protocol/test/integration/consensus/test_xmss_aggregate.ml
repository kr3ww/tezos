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
let init_genesis_with_xmss_consensus_keys ?policy ?issuance_weights ?dal_enable
    ?(n = 5) () =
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
  let* genesis =
    Block.genesis
      ~consensus_threshold_size:0
      ?issuance_weights
      ?dal_enable
      bootstrap_accounts
  in
  let* b = Block.bake ?policy genesis in
  return (genesis, b)

(* Initialises a genesis with a mix of XMSS and non-XMSS (ed25519) consensus
   keys: the first [n_xmss] bootstrap delegates get XMSS consensus keys, the
   remaining [n_other] keep their ed25519 manager key as consensus key (passing
   fewer consensus keys than accounts leaves the rest without override). Returns
   the genesis, the first baked block, and the list of XMSS consensus key hashes
   so callers can tell XMSS attesters apart from non-XMSS ones. *)
let init_genesis_with_xmss_and_other_consensus_keys ?policy ?(n_xmss = 3)
    ?(n_other = 2) () =
  let open Lwt_result_syntax in
  let*? manager_accounts = Account.generate_accounts (n_xmss + n_other) in
  let*? xmss_accounts =
    List.init ~when_negative_length:[] n_xmss (fun _ ->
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
  let xmss_pkhs =
    List.map
      (fun (a : Account.t) -> Signature.Public_key.hash a.pk)
      xmss_accounts
  in
  return (genesis, b, xmss_pkhs)

(* Returns the canonical attesting slot of an attester whose consensus key is
   not an XMSS key, given the set of XMSS consensus key hashes returned by
   {!init_genesis_with_xmss_and_other_consensus_keys}. *)
let get_non_xmss_attesting_slot ~attested_block ~xmss_pkhs =
  let open Lwt_result_syntax in
  let* attesters = Context.get_attesters (B attested_block) in
  let attester =
    List.find_opt
      (fun {Context.consensus_key; _} ->
        not
          (List.exists
             (Signature.Public_key_hash.equal consensus_key)
             xmss_pkhs))
      attesters
    |> WithExceptions.Option.get ~loc:__LOC__
  in
  return (Op.attesting_slot_of_attester attester)

(* Symmetric to {!get_non_xmss_attesting_slot}: returns the canonical attesting
   slot of an attester whose consensus key is an XMSS key. *)
let get_xmss_attesting_slot ~attested_block ~xmss_pkhs =
  let open Lwt_result_syntax in
  let* attesters = Context.get_attesters (B attested_block) in
  let attester =
    List.find_opt
      (fun {Context.consensus_key; _} ->
        List.exists (Signature.Public_key_hash.equal consensus_key) xmss_pkhs)
      attesters
    |> WithExceptions.Option.get ~loc:__LOC__
  in
  return (Op.attesting_slot_of_attester attester)

(* Bakes two sibling blocks on top of [b] with two different bakers, so that
   any delegate attesting both forms a punishable double-(pre)attestation. *)
let block_fork b =
  let open Lwt_result_syntax in
  let* baker_1, baker_2 = Context.get_first_different_bakers (B b) in
  let* blk_a = Block.bake ~policy:(By_account baker_1) b in
  let+ blk_b = Block.bake ~policy:(By_account baker_2) b in
  (blk_a, blk_b)

(* Assembles a [Double_consensus_operation_evidence] denouncing [slot] with the
   two conflicting consensus operations [op1] and [op2] (here, XMSS aggregates
   whose committees both include [slot]). The protocol requires the two
   operations to be ordered by hash, hence the swap. The evidence is an
   anonymous operation and needs no signature. *)
let double_consensus_evidence ~branch ~slot op1 op2 =
  let contents =
    if Operation_hash.(Operation.hash op1 < Operation.hash op2) then
      Single (Double_consensus_operation_evidence {slot; op1; op2})
    else
      Single (Double_consensus_operation_evidence {slot; op1 = op2; op2 = op1})
  in
  ({
     shell = {branch};
     protocol_data = Operation_data {contents; signature = None};
   }
    : Operation.packed)

(* Checks that the chain recorded exactly one denunciation, against [delegate]
   and matching the misbehaviour described by [duplicate_op]. *)
let check_denunciations ~loc b delegate duplicate_op =
  let open Lwt_result_syntax in
  let* denunciations = Context.get_denunciations (B b) in
  match denunciations with
  | [(d, item)] ->
      let* () = Assert.equal_pkh ~loc d delegate in
      Slashing_helpers.Misbehaviour_repr.check_from_duplicate_operation
        ~loc
        item.misbehaviour
        duplicate_op
  | _ -> Test.fail ~__LOC__:loc "expected exactly one denunciation"

let check_empty_denunciations b =
  let open Lwt_result_syntax in
  let* denunciations = Context.get_denunciations (B b) in
  match denunciations with
  | [] -> return_unit
  | _ -> Test.fail ~__LOC__ "expected no denunciation"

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

(* Validates and applies an XMSS preattestations aggregate over [committee]
   preattesting [preattested_block]. Like
   {!check_preattestations_aggregate_validation_and_application} for BLS, this
   only tests block (reproposal) mode: the aggregate is included in a round-1
   reproposal baked on [preattested_block_predecessor], since preattestations
   target the block's own locked payload. When [error] is [None] the block is
   expected to be valid, otherwise [error] is expected. *)
let check_xmss_preattestations_aggregate ~loc ~committee ~preattested_block
    ~preattested_block_predecessor ?error () =
  let open Lwt_result_syntax in
  let* operation =
    Op.xmss_preattestations_aggregate ~committee preattested_block
  in
  let*! res =
    Block.bake
      ~policy:(By_round 1)
      ~payload_round:Round.zero
      ~locked_round:Round.zero
      ~operation
      preattested_block_predecessor
  in
  match error with
  | None ->
      let*? (_ : Block.t) = res in
      return_unit
  | Some error -> Assert.proto_error ~loc res error

let find_xmss_attestations_aggregate_result receipt =
  let result_opt =
    List.find_map
      (function
        | Tezos_protocol_alpha__Protocol.Apply_results.Operation_metadata
            {
              contents =
                Single_result (Xmss_attestations_aggregate_result _ as result);
            } ->
            Some result
        | _ -> None)
      receipt
  in
  match result_opt with
  | Some res -> res
  | None -> Test.fail "No XMSS attestations aggregate result found"

let find_xmss_preattestations_aggregate_result receipt =
  let result_opt =
    List.find_map
      (function
        | Tezos_protocol_alpha__Protocol.Apply_results.Operation_metadata
            {
              contents =
                Single_result
                  (Xmss_preattestations_aggregate_result _ as result);
            } ->
            Some result
        | _ -> None)
      receipt
  in
  match result_opt with
  | Some res -> res
  | None -> Test.fail "No XMSS preattestations aggregate result found"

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
  Op.check_validation_and_application_all_modes_different_outcomes
    ~loc:__LOC__
    ~application_error:Error_helpers.xmss_aggregate_verification_failure
    ~construction_error:Error_helpers.xmss_aggregate_verification_failure
    ~mempool_error:Error_helpers.aggregate_in_mempool
    ~predecessor:attested_block
    operation

(* Attaches a signature to an XMSS aggregate. The proof is the aggregate's
   signature, so any [Some _] in the operation's [signature] field must be
   rejected, whatever its bytes. *)
let with_signature (op : _ Operation.t) =
  {
    op with
    protocol_data = {op.protocol_data with signature = Some Signature.zero};
  }

(* An XMSS attestations aggregate that carries a signature is rejected, even
   though its proof is valid. *)
let test_xmss_attestations_aggregate_with_signature () =
  let open Lwt_result_syntax in
  let* _genesis, attested_block = init_genesis_with_xmss_consensus_keys () in
  let* attesters = Context.get_attesters (B attested_block) in
  let committee = List.map Op.attesting_slot_of_attester attesters in
  let* op = Op.raw_xmss_attestations_aggregate ~committee attested_block in
  let operation = Operation.pack (with_signature op) in
  Op.check_validation_and_application_all_modes_different_outcomes
    ~loc:__LOC__
    ~application_error:Error_helpers.xmss_aggregate_with_signature
    ~construction_error:Error_helpers.xmss_aggregate_with_signature
    ~mempool_error:Error_helpers.aggregate_in_mempool
    ~predecessor:attested_block
    operation

(* Same as above for an XMSS preattestations aggregate in a reproposal. *)
let test_xmss_preattestations_aggregate_with_signature () =
  let open Lwt_result_syntax in
  let* _genesis, b1 = init_genesis_with_xmss_consensus_keys () in
  let* b2 = Block.bake b1 in
  let* attesters = Context.get_attesters (B b2) in
  let committee = List.map Op.attesting_slot_of_attester attesters in
  let* op = Op.raw_xmss_preattestations_aggregate ~committee b2 in
  let operation = Operation.pack (with_signature op) in
  let*! res =
    Block.bake
      ~policy:(By_round 1)
      ~payload_round:Round.zero
      ~locked_round:Round.zero
      ~operation
      b1
  in
  Assert.proto_error
    ~loc:__LOC__
    res
    Error_helpers.xmss_aggregate_with_signature

(* A denunciation that embeds an XMSS aggregate carrying a signature is
   rejected: the check also applies to operations inside evidence, so a
   signed copy of an aggregate cannot stand in for the aggregate itself. *)
let test_double_attestation_evidence_xmss_aggregate_with_signature () =
  let open Lwt_result_syntax in
  let* genesis, _b = init_genesis_with_xmss_consensus_keys () in
  let* blk_1, blk_2 = block_fork genesis in
  let* blk_a = Block.bake blk_1 in
  let* blk_b = Block.bake blk_2 in
  let* attester = Context.get_attester (B blk_a) in
  let attesting_slot = Op.attesting_slot_of_attester attester in
  let delegate = attester.Context.delegate in
  let* op1 =
    Op.raw_xmss_attestations_aggregate ~committee:[attesting_slot] blk_a
  in
  let* op2 =
    Op.raw_xmss_attestations_aggregate ~committee:[attesting_slot] blk_b
  in
  let* bakers = Context.get_bakers (B blk_a) in
  let baker = Context.get_first_different_baker delegate bakers in
  let evidence =
    double_consensus_evidence
      ~branch:(Context.branch (B blk_a))
      ~slot:attesting_slot.slot
      (with_signature op1)
      op2
  in
  let*! res = Block.bake ~policy:(By_account baker) ~operation:evidence blk_a in
  Assert.proto_error
    ~loc:__LOC__
    res
    Error_helpers.xmss_aggregate_with_signature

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

(* A delegate whose XMSS consensus key attests two different blocks at the same
   level — each attestation carried by an XMSS attestations aggregate — is
   denounceable. We check that the denunciation built from the two aggregates is
   accepted and that the culprit's frozen deposits are slashed by the expected
   percentage at the end of the cycle. *)
let test_double_attestation_evidence_xmss_aggregate () =
  let open Lwt_result_wrap_syntax in
  (* Disable issuance so that frozen deposits only move because of slashing. *)
  let issuance_weights =
    {
      Default_parameters.constants_test.issuance_weights with
      base_total_issued_per_minute = Tez.zero;
    }
  in
  let* genesis, _b =
    init_genesis_with_xmss_consensus_keys ~issuance_weights ()
  in
  let* blk_1, blk_2 = block_fork genesis in
  let* blk_a = Block.bake blk_1 in
  let* blk_b = Block.bake blk_2 in
  let* attester = Context.get_attester (B blk_a) in
  let attesting_slot = Op.attesting_slot_of_attester attester in
  let delegate = attester.Context.delegate in
  let slot = attesting_slot.slot in
  (* Same slot attests two conflicting blocks at the same level. *)
  let* op1 =
    Op.raw_xmss_attestations_aggregate ~committee:[attesting_slot] blk_a
  in
  let* op2 =
    Op.raw_xmss_attestations_aggregate ~committee:[attesting_slot] blk_b
  in
  let* bakers = Context.get_bakers (B blk_a) in
  let baker = Context.get_first_different_baker delegate bakers in
  let evidence =
    double_consensus_evidence ~branch:(Context.branch (B blk_a)) ~slot op1 op2
  in
  let* () = check_empty_denunciations blk_a in
  let* frozen_deposits_before =
    Context.Delegate.current_frozen_deposits (B blk_a) delegate
  in
  let* blk_final =
    Block.bake ~policy:(By_account baker) ~operation:evidence blk_a
  in
  let* () = check_denunciations ~loc:__LOC__ blk_final delegate op1 in
  (* Slashing is deferred to the end of the cycle. *)
  let* frozen_deposits_right_after =
    Context.Delegate.current_frozen_deposits (B blk_final) delegate
  in
  let* () =
    Assert.equal_tez
      ~loc:__LOC__
      frozen_deposits_right_after
      frozen_deposits_before
  in
  let* blk_eoc, metadata, _ =
    Block.bake_until_n_cycle_end_with_metadata
      ~policy:(By_account baker)
      2
      blk_final
  in
  let metadata = Option.value_f ~default:(fun () -> assert false) metadata in
  let autostaked = Block.autostaked delegate metadata in
  let* frozen_deposits_after =
    Context.Delegate.current_frozen_deposits (B blk_eoc) delegate
  in
  let frozen_deposits_after =
    Tez_helpers.(frozen_deposits_after -! autostaked)
  in
  let* slashing_pct =
    Slashing_helpers.slashing_percentage
      (Slashing_helpers.Misbehaviour_repr.from_duplicate_operation op1)
      ~block_before_slash:blk_a
      ~all_culprits:[delegate]
  in
  let one_minus_p = Percentage.neg slashing_pct in
  let {Q.num; den} = Percentage.to_q one_minus_p in
  let expected_frozen_deposits_after =
    Tez_helpers.(frozen_deposits_before *! Z.to_int64 num /! Z.to_int64 den)
  in
  Assert.equal_tez
    ~loc:__LOC__
    expected_frozen_deposits_after
    frozen_deposits_after

(* Same as above for preattestations: a delegate preattesting two conflicting
   payloads at the same level and round (each carried by an XMSS
   preattestations aggregate) is denounceable as [Double_preattesting]. *)
let test_double_preattestation_evidence_xmss_aggregate () =
  let open Lwt_result_wrap_syntax in
  let* genesis, _b = init_genesis_with_xmss_consensus_keys () in
  let* blk_1, blk_2 = block_fork genesis in
  let* blk_a = Block.bake blk_1 in
  let* blk_b = Block.bake blk_2 in
  let* attester = Context.get_attester (B blk_a) in
  let attesting_slot = Op.attesting_slot_of_attester attester in
  let delegate = attester.Context.delegate in
  let slot = attesting_slot.slot in
  let* op1 =
    Op.raw_xmss_preattestations_aggregate ~committee:[attesting_slot] blk_a
  in
  let* op2 =
    Op.raw_xmss_preattestations_aggregate ~committee:[attesting_slot] blk_b
  in
  let* bakers = Context.get_bakers (B blk_a) in
  let baker = Context.get_first_different_baker delegate bakers in
  let evidence =
    double_consensus_evidence ~branch:(Context.branch (B blk_a)) ~slot op1 op2
  in
  let* () = check_empty_denunciations blk_a in
  let* blk_final =
    Block.bake ~policy:(By_account baker) ~operation:evidence blk_a
  in
  check_denunciations ~loc:__LOC__ blk_final delegate op1

(* A valid XMSS preattestations aggregate with a single delegate. *)
let test_xmss_preattestations_aggregate_single_delegate () =
  let open Lwt_result_syntax in
  let* _genesis, preattested_block_predecessor =
    init_genesis_with_xmss_consensus_keys ()
  in
  let* preattested_block = Block.bake preattested_block_predecessor in
  let* attester = Context.get_attester (B preattested_block) in
  let committee = [Op.attesting_slot_of_attester attester] in
  check_xmss_preattestations_aggregate
    ~loc:__LOC__
    ~committee
    ~preattested_block
    ~preattested_block_predecessor
    ()

(* A valid XMSS preattestations aggregate gathering all attesters. *)
let test_xmss_preattestations_aggregate_multiple_delegates () =
  let open Lwt_result_syntax in
  let* _genesis, preattested_block_predecessor =
    init_genesis_with_xmss_consensus_keys ()
  in
  let* preattested_block = Block.bake preattested_block_predecessor in
  let* attesters = Context.get_attesters (B preattested_block) in
  let committee = List.map Op.attesting_slot_of_attester attesters in
  check_xmss_preattestations_aggregate
    ~loc:__LOC__
    ~committee
    ~preattested_block
    ~preattested_block_predecessor
    ()

(* Aggregate where a delegate uses a non-canonical slot (a slot it owns, but
   not its first/canonical one). The protocol's slot map only contains
   canonical slots, so such a slot is rejected with
   [Wrong_slot_used_for_consensus_operation] before the proof is even checked.
   Tested both alone and alongside a valid (canonical) slot. *)
let test_xmss_non_canonical_slot () =
  let open Lwt_result_syntax in
  let* _genesis, attested_block_predecessor =
    init_genesis_with_xmss_consensus_keys ()
  in
  let* attested_block = Block.bake attested_block_predecessor in
  let* attesters = Context.get_attesters (B attested_block) in
  let attester, other_attester =
    match attesters with
    | x1 :: x2 :: _ -> (x1, x2)
    | _ -> Test.fail ~__LOC__ "Expected at least two XMSS attesters"
  in
  let* non_canonical_attesting_slot =
    Op.non_canonical_attesting_slot_of_attester attester
  in
  let other_canonical_slot = Op.attesting_slot_of_attester other_attester in
  let committees_to_test =
    [
      (* Problematic slot alone *)
      [non_canonical_attesting_slot];
      (* Problematic slot alongside a valid one *)
      [non_canonical_attesting_slot; other_canonical_slot];
    ]
  in
  List.iter_es
    (fun committee ->
      let* () =
        check_xmss_preattestations_aggregate
          ~loc:__LOC__
          ~committee
          ~preattested_block:attested_block
          ~preattested_block_predecessor:attested_block_predecessor
          ~error:Error_helpers.wrong_slot_used_for_preattestation
          ()
      in
      check_xmss_attestations_aggregate
        ~loc:__LOC__
        ~committee
        ~attested_block
        ~error:Error_helpers.wrong_slot_used_for_attestation
        ())
    committees_to_test

(* Aggregate where a delegate uses a consensus slot that belongs to a different
   delegate. Here we build a committee entry pairing [attester]'s consensus key
   with [third_attester]'s slot, and the aggregate is signed with [attester]'s
   XMSS key.

   Note the consensus slot is unrelated to the XMSS one-time-signature index
   (the internal counter inside the signature); what matters here is that, at
   validation, the committee's consensus slot selects which public key the proof
   is verified against. The protocol looks up the slot's real owner
   ([third_attester]), reconstructs the signed message for that slot, and checks
   the single proof against [(third_attester's pk, message)]. But the proof was
   produced with [attester]'s key, not [third_attester]'s, so it does not
   certify that [third_attester] signed the message: [Xmss.verify_aggregate]
   returns false and validation fails with
   [Xmss_aggregate_verification_failure]. (BLS reports the analogous mismatch as
   [Invalid_signature].) *)
let test_xmss_not_owned_slot () =
  let open Lwt_result_syntax in
  let* _genesis, attested_block_predecessor =
    init_genesis_with_xmss_consensus_keys ()
  in
  let* attested_block = Block.bake attested_block_predecessor in
  let* attesters = Context.get_attesters (B attested_block) in
  let attester, other_attester, third_attester =
    match attesters with
    | x1 :: x2 :: x3 :: _ -> (x1, x2, x3)
    | _ -> Test.fail ~__LOC__ "Expected at least three XMSS attesters"
  in
  let wrong_attesting_slot =
    {
      Op.consensus_pkh = attester.consensus_key;
      slot = third_attester.attestation_slot;
    }
  in
  let other_canonical_slot = Op.attesting_slot_of_attester other_attester in
  let committees_to_test =
    [
      (* Problematic slot alone *)
      [wrong_attesting_slot];
      (* Problematic slot alongside a valid one *)
      [wrong_attesting_slot; other_canonical_slot];
    ]
  in
  List.iter_es
    (fun committee ->
      let* () =
        check_xmss_preattestations_aggregate
          ~loc:__LOC__
          ~committee
          ~preattested_block:attested_block
          ~preattested_block_predecessor:attested_block_predecessor
          ~error:Error_helpers.xmss_aggregate_verification_failure
          ()
      in
      check_xmss_attestations_aggregate
        ~loc:__LOC__
        ~committee
        ~attested_block
        ~error:Error_helpers.xmss_aggregate_verification_failure
        ())
    committees_to_test

(* Same as {!test_xmss_attestations_aggregate_invalid_proof} but for
   preattestations: an aggregate over the full committee carrying a proof
   computed over a strict subset is rejected. *)
let test_xmss_preattestations_aggregate_invalid_proof () =
  let open Lwt_result_syntax in
  let* _genesis, b1 = init_genesis_with_xmss_consensus_keys () in
  let* b2 = Block.bake b1 in
  let* attesters = Context.get_attesters (B b2) in
  let committee = List.map Op.attesting_slot_of_attester attesters in
  let sub_committee =
    match committee with slot :: _ -> [slot] | [] -> assert false
  in
  let* full = Op.raw_xmss_preattestations_aggregate ~committee b2 in
  let* partial =
    Op.raw_xmss_preattestations_aggregate ~committee:sub_committee b2
  in
  let (Single (Xmss_preattestations_aggregate {consensus_content; committee; _}))
      =
    full.protocol_data.contents
  in
  let (Single (Xmss_preattestations_aggregate {proof = wrong_proof; _})) =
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
              (Xmss_preattestations_aggregate
                 {consensus_content; committee; proof = wrong_proof});
        };
    }
  in
  let operation = Operation.pack tampered in
  let*! res =
    Block.bake
      ~policy:(By_round 1)
      ~payload_round:Round.zero
      ~locked_round:Round.zero
      ~operation
      b1
  in
  Assert.proto_error
    ~loc:__LOC__
    res
    Error_helpers.xmss_aggregate_verification_failure

(* An XMSS attestations aggregate whose committee includes a slot owned by a
   non-XMSS delegate is rejected with [Non_xmss_key_in_aggregate]. We borrow a
   well-formed proof and consensus content from a valid single-XMSS aggregate
   and swap in the non-XMSS slot: validation rejects the committee member as
   non-XMSS before the proof is checked. *)
let test_xmss_attestations_aggregate_non_xmss_delegate () =
  let open Lwt_result_syntax in
  let* _genesis, attested_block, xmss_pkhs =
    init_genesis_with_xmss_and_other_consensus_keys ()
  in
  let* non_xmss_slot = get_non_xmss_attesting_slot ~attested_block ~xmss_pkhs in
  let* xmss_slot = get_xmss_attesting_slot ~attested_block ~xmss_pkhs in
  let* valid =
    Op.raw_xmss_attestations_aggregate ~committee:[xmss_slot] attested_block
  in
  let (Single (Xmss_attestations_aggregate {consensus_content; proof; _})) =
    valid.protocol_data.contents
  in
  let tampered =
    {
      valid with
      protocol_data =
        {
          valid.protocol_data with
          contents =
            Single
              (Xmss_attestations_aggregate
                 {
                   consensus_content;
                   committee = [(non_xmss_slot.slot, None)];
                   proof;
                 });
        };
    }
  in
  let operation = Operation.pack tampered in
  Op.check_validation_and_application_all_modes_different_outcomes
    ~loc:__LOC__
    ~application_error:Error_helpers.non_xmss_key_in_aggregate
    ~construction_error:Error_helpers.non_xmss_key_in_aggregate
    ~mempool_error:Error_helpers.aggregate_in_mempool
    ~predecessor:attested_block
    operation

(* Same as above for preattestations. *)
let test_xmss_preattestations_aggregate_non_xmss_delegate () =
  let open Lwt_result_syntax in
  let* _genesis, b1, xmss_pkhs =
    init_genesis_with_xmss_and_other_consensus_keys ()
  in
  let* b2 = Block.bake b1 in
  let* non_xmss_slot =
    get_non_xmss_attesting_slot ~attested_block:b2 ~xmss_pkhs
  in
  let* xmss_slot = get_xmss_attesting_slot ~attested_block:b2 ~xmss_pkhs in
  let* valid =
    Op.raw_xmss_preattestations_aggregate ~committee:[xmss_slot] b2
  in
  let (Single (Xmss_preattestations_aggregate {consensus_content; proof; _})) =
    valid.protocol_data.contents
  in
  let tampered =
    {
      valid with
      protocol_data =
        {
          valid.protocol_data with
          contents =
            Single
              (Xmss_preattestations_aggregate
                 {consensus_content; committee = [non_xmss_slot.slot]; proof});
        };
    }
  in
  let operation = Operation.pack tampered in
  let*! res =
    Block.bake
      ~policy:(By_round 1)
      ~payload_round:Round.zero
      ~locked_round:Round.zero
      ~operation
      b1
  in
  Assert.proto_error ~loc:__LOC__ res Error_helpers.non_xmss_key_in_aggregate

(* At most one aggregate of each kind is allowed per block: a second
   [Xmss_attestations_aggregate] (resp. preattestations) conflicts with the
   first. *)
let test_xmss_multiple_aggregates_per_block_forbidden () =
  let open Lwt_result_syntax in
  let* _genesis, block = init_genesis_with_xmss_consensus_keys () in
  let* attesters = Context.get_attesters (B block) in
  let slot1, slot2 =
    match List.map Op.attesting_slot_of_attester attesters with
    | s1 :: s2 :: _ -> (s1, s2)
    | _ -> Test.fail ~__LOC__ "Expected at least two XMSS attesters"
  in
  (* Two distinct single-delegate aggregates suffice to trigger the conflict. *)
  let* agg1 = Op.xmss_attestations_aggregate ~committee:[slot1] block in
  let* agg2 = Op.xmss_attestations_aggregate ~committee:[slot2] block in
  let*! res = Block.bake ~operations:[agg1; agg2] block in
  let* () =
    Assert.proto_error
      ~loc:__LOC__
      res
      (Error_helpers.conflicting_consensus_operation
         ~kind:Validate_errors.Consensus.Xmss_attestations_aggregate)
  in
  (* Same for preattestations, on a reproposal. *)
  let* block' = Block.bake block in
  let* attesters = Context.get_attesters (B block') in
  let slot1, slot2 =
    match List.map Op.attesting_slot_of_attester attesters with
    | s1 :: s2 :: _ -> (s1, s2)
    | _ -> Test.fail ~__LOC__ "Expected at least two XMSS attesters"
  in
  let* agg1 = Op.xmss_preattestations_aggregate ~committee:[slot1] block' in
  let* agg2 = Op.xmss_preattestations_aggregate ~committee:[slot2] block' in
  let*! res =
    Block.bake
      ~policy:(By_round 1)
      ~payload_round:Round.zero
      ~locked_round:Round.zero
      ~operations:[agg1; agg2]
      block
  in
  Assert.proto_error
    ~loc:__LOC__
    res
    (Error_helpers.conflicting_consensus_operation
       ~kind:Validate_errors.Consensus.Xmss_preattestations_aggregate)

(* An individual (non-aggregated) XMSS preattestation is valid in the mempool
   but rejected in a block, where eligible operations must be aggregated. *)
let test_xmss_eligible_preattestation_must_be_aggregated () =
  let open Lwt_result_syntax in
  let* _genesis, block = init_genesis_with_xmss_consensus_keys () in
  let* block' = Block.bake block in
  let* attesting_slot = Op.get_attesting_slot ~attested_block:block' in
  let* operation = Op.preattestation ~attesting_slot block' in
  (* Operation is valid in the Mempool *)
  let* inc = Incremental.begin_construction ~mempool_mode:true block in
  let* inc = Incremental.add_operation inc operation in
  let* _ = Incremental.finalize_block inc in
  (* Operation is invalid in a block *)
  let*! res =
    Block.bake
      ~policy:(By_round 1)
      ~payload_round:Round.zero
      ~locked_round:Round.zero
      ~operation
      block
  in
  Assert.proto_error
    ~loc:__LOC__
    res
    (Error_helpers.unaggregated_eligible_attestation
       ~kind:Validate_errors.Consensus.Preattestation)

(* An individual (non-aggregated) XMSS attestation is valid in the mempool but
   rejected in a block. *)
let test_xmss_eligible_attestation_must_be_aggregated () =
  let open Lwt_result_syntax in
  let* _genesis, block = init_genesis_with_xmss_consensus_keys () in
  let* attesting_slot = Op.get_attesting_slot ~attested_block:block in
  let* operation = Op.attestation ~attesting_slot block in
  (* Operation is valid in the Mempool *)
  let* inc = Incremental.begin_construction ~mempool_mode:true block in
  let* inc = Incremental.add_operation inc operation in
  let* _ = Incremental.finalize_block inc in
  (* Operation is invalid in a block *)
  let*! res = Block.bake ~operation block in
  Assert.proto_error
    ~loc:__LOC__
    res
    (Error_helpers.unaggregated_eligible_attestation
       ~kind:Validate_errors.Consensus.Attestation)

(* An aggregate with an empty committee is rejected. We borrow a well-formed
   proof from a valid aggregate and splice in an empty committee: the empty
   committee is detected before the proof is verified. *)
let test_xmss_empty_committee () =
  let open Lwt_result_syntax in
  let* _genesis, block = init_genesis_with_xmss_consensus_keys () in
  (* Attestations aggregate with empty committee *)
  let* attesters = Context.get_attesters (B block) in
  let some_slot =
    match List.map Op.attesting_slot_of_attester attesters with
    | s :: _ -> s
    | [] -> assert false
  in
  let* valid =
    Op.raw_xmss_attestations_aggregate ~committee:[some_slot] block
  in
  let (Single (Xmss_attestations_aggregate {consensus_content; proof; _})) =
    valid.protocol_data.contents
  in
  let tampered =
    {
      valid with
      protocol_data =
        {
          valid.protocol_data with
          contents =
            Single
              (Xmss_attestations_aggregate
                 {consensus_content; committee = []; proof});
        };
    }
  in
  let operation = Operation.pack tampered in
  let*! res = Block.bake ~operation block in
  let* () =
    Assert.proto_error
      ~loc:__LOC__
      res
      Error_helpers.empty_aggregation_committee
  in
  (* Preattestations aggregate with empty committee *)
  let* block2 = Block.bake block in
  let* attesters = Context.get_attesters (B block2) in
  let some_slot =
    match List.map Op.attesting_slot_of_attester attesters with
    | s :: _ -> s
    | [] -> assert false
  in
  let* valid =
    Op.raw_xmss_preattestations_aggregate ~committee:[some_slot] block2
  in
  let (Single (Xmss_preattestations_aggregate {consensus_content; proof; _})) =
    valid.protocol_data.contents
  in
  let tampered =
    {
      valid with
      protocol_data =
        {
          valid.protocol_data with
          contents =
            Single
              (Xmss_preattestations_aggregate
                 {consensus_content; committee = []; proof});
        };
    }
  in
  let operation = Operation.pack tampered in
  let*! res =
    Block.bake
      ~policy:(By_round 1)
      ~payload_round:Round.zero
      ~locked_round:Round.zero
      ~operation
      block
  in
  Assert.proto_error ~loc:__LOC__ res Error_helpers.empty_aggregation_committee

(* The committee reported in the aggregate's metadata matches the operation's
   committee (same members, same order), for both attestations and
   preattestations aggregates included in the same reproposal block. *)
let test_xmss_metadata_committee_is_correctly_ordered () =
  let open Lwt_result_syntax in
  let* _genesis, block = init_genesis_with_xmss_consensus_keys () in
  let* attestations, attestation_committee =
    let* attesters = Context.get_attesters (B block) in
    let committee = List.map Op.attesting_slot_of_attester attesters in
    assert (List.length committee > 2) ;
    let* aggregate = Op.xmss_attestations_aggregate ~committee block in
    return (aggregate, committee)
  in
  let* preattestations, preattestation_committee =
    let* block' = Block.bake block in
    let* attesters = Context.get_attesters (B block') in
    let committee = List.map Op.attesting_slot_of_attester attesters in
    assert (List.length committee > 2) ;
    let* aggregate = Op.xmss_preattestations_aggregate ~committee block' in
    return (aggregate, committee)
  in
  let* _, (_, receipt) =
    Block.bake_with_metadata
      ~policy:(By_round 1)
      ~payload_round:Round.zero
      ~locked_round:Round.zero
      ~operations:[attestations; preattestations]
      block
  in
  let check_committees ~loc committee result_committee =
    let result_committee =
      List.map
        (fun ((key : Consensus_key.t), _) -> key.consensus_pkh)
        result_committee
    in
    Assert.assert_equal_list
      ~loc
      Signature.Public_key_hash.equal
      "committee"
      Signature.Public_key_hash.pp
      committee
      result_committee
  in
  let* () =
    let attestations_aggregate_result =
      find_xmss_attestations_aggregate_result receipt
    in
    match (attestations.protocol_data, attestations_aggregate_result) with
    | ( Operation_data
          {contents = Single (Xmss_attestations_aggregate {committee; _}); _},
        Xmss_attestations_aggregate_result {committee = result_committee; _} )
      ->
        let committee =
          List.map
            (fun (slot, _) ->
              let owner =
                WithExceptions.Option.get ~loc:__LOC__
                @@ List.find_opt
                     (fun attesting_slot ->
                       Slot.equal attesting_slot.Op.slot slot)
                     attestation_committee
              in
              owner.consensus_pkh)
            committee
        in
        check_committees ~loc:__LOC__ committee result_committee
    | _ -> assert false
  in
  let* () =
    let preattestations_aggregate_result =
      find_xmss_preattestations_aggregate_result receipt
    in
    match (preattestations.protocol_data, preattestations_aggregate_result) with
    | ( Operation_data
          {contents = Single (Xmss_preattestations_aggregate {committee; _}); _},
        Xmss_preattestations_aggregate_result {committee = result_committee; _}
      ) ->
        let committee =
          List.map
            (fun slot ->
              let owner =
                WithExceptions.Option.get ~loc:__LOC__
                @@ List.find_opt
                     (fun attesting_slot ->
                       Slot.equal attesting_slot.Op.slot slot)
                     preattestation_committee
              in
              owner.consensus_pkh)
            committee
        in
        check_committees ~loc:__LOC__ committee result_committee
    | _ -> assert false
  in
  return_unit

(* XMSS attestations aggregates may carry DAL content. Unlike BLS — which needs
   a companion key to sign the DAL-dependent part — each XMSS attester signs its
   own dal_content directly, so the content is part of the signed message and
   covered by the aggregate proof, and is validated without any companion key.
   We check that an aggregate carrying various DAL contents is accepted in block
   modes (and, like any aggregate, refused in the mempool). *)
let test_xmss_attestations_aggregate_with_dal () =
  let open Lwt_result_syntax in
  let* _genesis, attested_block =
    init_genesis_with_xmss_consensus_keys ~dal_enable:true ()
  in
  let* attester = Context.get_attester (B attested_block) in
  let attesting_slot = Op.attesting_slot_of_attester attester in
  List.iter_es
    (fun dal_content ->
      let* operation =
        Op.xmss_attestations_aggregate
          ~committee_with_dal:[(attesting_slot, dal_content)]
          attested_block
      in
      Op.check_validation_and_application_all_modes_different_outcomes
        ~loc:__LOC__
        ~mempool_error:Error_helpers.aggregate_in_mempool
        ~predecessor:attested_block
        operation)
    (List.filter Option.is_some Dal_helpers.various_dal_contents)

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
    Tztest.tztest
      "XMSS attestations aggregate with a signature is rejected"
      `Quick
      test_xmss_attestations_aggregate_with_signature;
    Tztest.tztest
      "XMSS preattestations aggregate with a signature is rejected"
      `Quick
      test_xmss_preattestations_aggregate_with_signature;
    Tztest.tztest
      "double attestation evidence with a signed XMSS aggregate is rejected"
      `Quick
      test_double_attestation_evidence_xmss_aggregate_with_signature;
    Tztest.tztest
      "valid XMSS preattestations aggregate (single delegate)"
      `Quick
      test_xmss_preattestations_aggregate_single_delegate;
    Tztest.tztest
      "valid XMSS preattestations aggregate (multiple delegates)"
      `Quick
      test_xmss_preattestations_aggregate_multiple_delegates;
    Tztest.tztest
      "XMSS aggregate with non-canonical slot is rejected"
      `Quick
      test_xmss_non_canonical_slot;
    Tztest.tztest
      "XMSS aggregate with not-owned slot is rejected"
      `Quick
      test_xmss_not_owned_slot;
    Tztest.tztest
      "XMSS preattestations aggregate with mismatched proof is rejected"
      `Quick
      test_xmss_preattestations_aggregate_invalid_proof;
    Tztest.tztest
      "XMSS attestations aggregate with non-XMSS delegate is rejected"
      `Quick
      test_xmss_attestations_aggregate_non_xmss_delegate;
    Tztest.tztest
      "XMSS preattestations aggregate with non-XMSS delegate is rejected"
      `Quick
      test_xmss_preattestations_aggregate_non_xmss_delegate;
    Tztest.tztest
      "multiple XMSS aggregates per block are forbidden"
      `Quick
      test_xmss_multiple_aggregates_per_block_forbidden;
    Tztest.tztest
      "eligible XMSS preattestation must be aggregated"
      `Quick
      test_xmss_eligible_preattestation_must_be_aggregated;
    Tztest.tztest
      "eligible XMSS attestation must be aggregated"
      `Quick
      test_xmss_eligible_attestation_must_be_aggregated;
    Tztest.tztest
      "XMSS aggregate with empty committee is rejected"
      `Quick
      test_xmss_empty_committee;
    Tztest.tztest
      "XMSS aggregate metadata committee is correctly ordered"
      `Quick
      test_xmss_metadata_committee_is_correctly_ordered;
    Tztest.tztest
      "XMSS attestations aggregate with DAL content is accepted"
      `Quick
      test_xmss_attestations_aggregate_with_dal;
    Tztest.tztest
      "double attestation evidence with XMSS aggregates is slashed"
      `Quick
      test_double_attestation_evidence_xmss_aggregate;
    Tztest.tztest
      "double preattestation evidence with XMSS aggregates is denounced"
      `Quick
      test_double_preattestation_evidence_xmss_aggregate;
  ]

let () =
  Alcotest_lwt.run ~__FILE__ Protocol.name [("xmss aggregate", tests)]
  |> Lwt_main.run
