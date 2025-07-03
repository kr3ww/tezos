(*****************************************************************************)
(*                                                                           *)
(* SPDX-License-Identifier: MIT                                              *)
(* Copyright (c) 2025 Nomadic Labs, <contact@nomadic-labs.com>               *)
(*                                                                           *)
(*****************************************************************************)

(** Test the Double_consensus_operation_evidence operation.

    Invocation:

    dune exec src/proto_alpha/lib_protocol/test/integration/consensus/main.exe \
      -- --file test_double_consensus_operation.ml

    Some attestation-specific or preattestation-specific tests can be
    found in test_double_(pre)attestation.ml

    Slashing tests can be found in
    lib_protocol/test/integration/test_scenario_slashing
*)

open Protocol
open Alpha_context
open Lwt_result_syntax

let register_test ~title =
  Tezt_helpers.register_test_es
    ~__FILE__
    ~file_tags:["denunciation"; "double_consensus_operation"]
    ~title:("double_consensus_operation_evidence: " ^ title)

let block_fork ?excluding b =
  let open Lwt_result_syntax in
  let* baker_1, baker_2 = Context.get_first_different_bakers ?excluding (B b) in
  let* blk_a = Block.bake ~policy:(By_account baker_1) b in
  let+ blk_b = Block.bake ~policy:(By_account baker_2) b in
  (blk_a, blk_b)

let double_consensus_operation (type a) ctxt (op1 : a Kind.consensus operation)
    op2 =
  let slot =
    match op1.protocol_data.contents with
    | Single
        (Preattestation consensus_content | Attestation {consensus_content; _})
      ->
        consensus_content.slot
    | Single (Preattestations_aggregate {committee; _}) ->
        WithExceptions.Option.get ~loc:__LOC__ (List.hd committee)
    | Single (Attestations_aggregate {committee; _}) ->
        fst (WithExceptions.Option.get ~loc:__LOC__ (List.hd committee))
    (* TODO *)
  in
  let contents =
    Single (Double_consensus_operation_evidence {slot; op1; op2})
  in
  let branch = Context.branch ctxt in
  {
    shell = {branch};
    protocol_data = Operation_data {contents; signature = None};
  }

let invalid_denunciation kind = function
  | Validate_errors.Anonymous.Invalid_denunciation kind' ->
      Misbehaviour.equal_kind kind kind'
  | _ -> false

let misbehaviour_kind (type a) (op : a Kind.consensus operation) =
  match op.protocol_data.contents with
  | Single (Preattestation _ | Preattestations_aggregate _) ->
      Misbehaviour.Double_preattesting
  | Single (Attestation _ | Attestations_aggregate _) ->
      Misbehaviour.Double_attesting

let check_invalid_denunciation predecessor op1 op2 =
  let open Lwt_result_syntax in
  let* () =
    Op.check_validation_and_application_all_modes
      ~loc:__LOC__
      ~error:(invalid_denunciation (misbehaviour_kind op1))
      ~predecessor
      (double_consensus_operation (B predecessor) op1 op2)
  in
  Op.check_validation_and_application_all_modes
    ~loc:__LOC__
    ~error:(invalid_denunciation (misbehaviour_kind op2))
    ~predecessor
    (double_consensus_operation (B predecessor) op2 op1)

let raw_aggregate attestations =
  let aggregate_content =
    List.fold_left
      (fun acc ({shell; protocol_data = {contents; signature}} : _ Operation.t) ->
        match (contents, signature) with
        | ( Single (Attestation {consensus_content; dal_content}),
            Some (Bls bls_sig) ) -> (
            let {slot; _} = consensus_content in
            match acc with
            | Some (shell, proposal, slots, signatures) ->
                Some
                  ( shell,
                    proposal,
                    (slot, dal_content) :: slots,
                    bls_sig :: signatures )
            | None ->
                let {level; round; block_payload_hash; _} = consensus_content in
                let proposal = {level; round; block_payload_hash} in
                Some (shell, proposal, [(slot, dal_content)], [bls_sig]))
        | _, _ -> acc)
      None
      attestations
  in
  let open Option_syntax in
  let* shell, consensus_content, committee, signatures = aggregate_content in
  let+ signature =
    Bls12_381_signature.MinPk.aggregate_signature_opt signatures
  in
  let contents =
    Single
      (Attestations_aggregate
         (* Reverse committee to preserve [attestations] order *)
         {consensus_content; committee = List.rev committee})
  in
  let protocol_data = {contents; signature = Some (Bls signature)} in
  ({shell; protocol_data} : _ operation)

let () =
  register_test ~title:"ko same operation" @@ fun () ->
  let open Lwt_result_syntax in
  let* _genesis, block =
    Test_aggregate.init_genesis_with_some_bls_accounts
      ~aggregate_attestation:true
      ()
  in
  let* attesters = Context.get_attesters (B block) in
  let attester, slot =
    WithExceptions.Option.get
      ~loc:__LOC__
      (Test_aggregate.find_attester_with_bls_key attesters)
  in
  let* op1 =
    Op.raw_attestation ~delegate:attester.RPC.Validators.delegate ~slot block
  in
  let op1_agg = WithExceptions.Option.get ~loc:__LOC__ (raw_aggregate [op1]) in
  let b = block in
  let* () = check_invalid_denunciation b op1 op1 in
  let* () = check_invalid_denunciation b op1 op1_agg in
  check_invalid_denunciation b op1_agg op1_agg

let () =
  register_test ~title:"ko inconsistent kinds" @@ fun () ->
  let open Lwt_result_syntax in
  let* genesis, _contracts = Context.init2 ~consensus_threshold_size:0 () in
  let* blk_1, blk_2 = block_fork genesis in
  let* blk_a = Block.bake blk_1 in
  let* blk_b = Block.bake blk_2 in
  let* delegate, _ = Context.get_attester (B blk_a) in
  let* op1 = Op.raw_attestation ~delegate blk_a in
  let* op2 = Op.raw_preattestation ~delegate blk_b in
  check_invalid_denunciation blk_a op1 op2

let double_consensus_operation (type a) ctxt ?slot
    (op1 : a Kind.consensus operation) op2 =
  let slot =
    match slot with
    | Some x -> x
    | None -> (
        match op1.protocol_data.contents with
        | Single
            ( Preattestation consensus_content
            | Attestation {consensus_content; _} ) ->
            consensus_content.slot
        | Single (Preattestations_aggregate {committee; _}) ->
            WithExceptions.Option.get ~loc:__LOC__ (List.hd committee)
        | Single (Attestations_aggregate {committee; _}) ->
            fst (WithExceptions.Option.get ~loc:__LOC__ (List.hd committee))
            (* TODO *))
  in
  let contents =
    Single (Double_consensus_operation_evidence {slot; op1; op2})
  in
  let branch = Context.branch ctxt in
  {
    shell = {branch};
    protocol_data = Operation_data {contents; signature = None};
  }

let check_invalid_denunciation predecessor ?slot op1 op2 =
  let open Lwt_result_syntax in
  let* () =
    Op.check_validation_and_application_all_modes
      ~loc:__LOC__
      ~error:(invalid_denunciation (misbehaviour_kind op1))
      ~predecessor
      (double_consensus_operation (B predecessor) ?slot op1 op2)
  in
  Op.check_validation_and_application_all_modes
    ~loc:__LOC__
    ~error:(invalid_denunciation (misbehaviour_kind op2))
    ~predecessor
    (double_consensus_operation (B predecessor) ?slot op2 op1)

let () =
  register_test ~title:"ko inconsistent slot" @@ fun () ->
  let open Lwt_result_syntax in
  let* genesis, _contracts = Context.init2 ~consensus_threshold_size:0 () in
  let* blk_1, blk_2 = block_fork genesis in
  let* blk_a = Block.bake blk_1 in
  let* blk_b = Block.bake blk_2 in
  let* attester, other_attester =
    Context.get_first_different_attesters (B blk_a)
  in
  let delegate = attester.consensus_key in
  let wrong_slot =
    WithExceptions.Option.get ~loc:__LOC__ (List.hd other_attester.slots)
  in
  let* op1 = Op.raw_attestation ~delegate blk_a in
  let* op2 = Op.raw_attestation ~delegate blk_b in
  check_invalid_denunciation blk_a ~slot:wrong_slot op1 op2

let double_consensus_operation (type a) ctxt ?(force_correct_order = true) ?slot
    (op1 : a Kind.consensus operation) op2 =
  let slot =
    match slot with
    | Some x -> x
    | None -> (
        match op1.protocol_data.contents with
        | Single
            ( Preattestation consensus_content
            | Attestation {consensus_content; _} ) ->
            consensus_content.slot
        | Single (Preattestations_aggregate {committee; _}) ->
            WithExceptions.Option.get ~loc:__LOC__ (List.hd committee)
        | Single (Attestations_aggregate {committee; _}) ->
            fst (WithExceptions.Option.get ~loc:__LOC__ (List.hd committee))
            (* TODO *))
  in
  let contents =
    if
      (not force_correct_order)
      || Operation_hash.(Operation.hash op1 < Operation.hash op2)
    then Single (Double_consensus_operation_evidence {slot; op1; op2})
    else
      Single (Double_consensus_operation_evidence {slot; op1 = op2; op2 = op1})
  in
  let branch = Context.branch ctxt in
  {
    shell = {branch};
    protocol_data = Operation_data {contents; signature = None};
  }

let check_ok ~loc predecessor delegate op1 op2 =
  Op.check_validation_and_application_all_modes
    ~loc:__LOC__
    ~check_after:(fun b ->
      Test_double_attestation.check_denunciations ~loc b delegate op1)
    ~predecessor
    (double_consensus_operation (B predecessor) op1 op2)

(* ----------- *)

let dal_content_variations =
  let number_of_slots = Default_parameters.constants_test.dal.number_of_slots in
  let of_attested_slots_int_list attested_slots =
    let dal_attestation =
      List.fold_left
        (fun dal_attestation slot ->
          match Dal.Slot_index.of_int_opt ~number_of_slots slot with
          | None -> dal_attestation
          | Some slot_index -> Dal.Attestation.commit dal_attestation slot_index)
        Dal.Attestation.empty
        attested_slots
    in
    Some {attestation = dal_attestation}
  in
  None
  :: List.map
       of_attested_slots_int_list
       [[]; [0]; [1]; Misc.(0 --> (number_of_slots - 1))]

type attester = {pkh : public_key_hash; slot : Slot.t}

type consensus_op_kind_arg =
  | Standalone_preattestation of attester
  | Standalone_attestation of attester * dal_content option
  | Aggregagated_preattestations of attester list
  | Aggregagated_attestations of (attester * dal_content option) list

let consensus_op ~attested_block ~branch = function
  | Standalone_preattestation attester ->
      Op.preattestation
        ~delegate:attester.pkh
        ~slot:attester.slot
        ~branch
        attested_block
  | Standalone_attestation (attester, dal_content) ->
      Op.attestation
        ~delegate:attester.pkh
        ~slot:attester.slot
        ?dal_content
        ~branch
        attested_block
  | Aggregagated_preattestations committee ->
      let committee = List.map (fun attester -> attester.pkh) committee in
      Op.preattestations_aggregate ~committee ~branch attested_block
  | _ -> todo

type preattestation_or_attestation = Preattestation | Attestation

let consensus_operation_variations ~all_bls_attesters ~attester ~kind
    ~attested_block ~branch =
  let open Lwt_result_syntax in
  let* standalone_variations =
    match kind with
    | Preattestation ->
        let* op =
          consensus_op
            ~attested_block
            ~branch
            (Standalone_preattestation attester)
        in
        return [op]
    | Attestation ->
        List.map_es
          (fun dal_content ->
            consensus_op
              ~attested_block
              ~branch
              (Standalone_attestation (attester, dal_content)))
          dal_content_variations
  in
  let committees =
    if is_bls attester.pkh then [[attester]; [all_bls_attesters]] else []
  in

  if is_bls attester.pkh then
    let* agg_just_delegate = todo in
    let* agg_all = todo in
    todo
  else return [standalone]

(* ?delegate:public_key_hash -> *)
(* ?slot:Slot.t -> *)
(* ?level:Raw_level.t -> *)
(* ?round:Round.t -> *)
(* ?block_payload_hash:Block_payload_hash.t -> *)
(* ?dal_content:dal_content -> *)
(* ?branch:Block_hash.t -> *)
(* Block.t -> Kind.attestation Alpha_context.operation tzresult Lwt.t *)

let double_consensus_evidence_variations ?(force_correct_order = true)
    (block : Block.t) =
  let* b1, b2 = actual_block_fork block in
  let* op1_variations = consensus_operation_variations x in
  let* op2_variations = consensus_operation_variations x in
  let slot = todo in
  List.product op1_variations op2_variations
  |> List.map (fun (op1, op2) ->
         let contents =
           if
             (not force_correct_order)
             || Operation_hash.(Operation.hash op1 < Operation.hash op2)
           then Double_consensus_operation_evidence {slot; op1; op2}
           else Double_consensus_operation_evidence {slot; op1 = op2; op2 = op1}
         in
         {
           shell = {branch = block.hash};
           protocol_data =
             Operation_data {contents = Single contents; signature = None};
         })
  |> return

let () =
  register_test ~title:"ok" @@ fun () ->
  let open Lwt_result_syntax in
  let* _genesis, block =
    Test_aggregate.init_genesis_with_some_bls_accounts
      ~aggregate_attestation:true
      ()
  in
  let* blk_1, blk_2 = block_fork block in
  let* blk_a = Block.bake blk_1 in
  let* blk_b = Block.bake blk_2 in
  let* delegate, _ = Context.get_attester (B blk_a) in
  let* op1 = Op.raw_attestation ~delegate blk_a in
  let* op2 = Op.raw_attestation ~delegate blk_b in
  let predecessor = blk_a in
  let* () = check_ok ~loc:__LOC__ predecessor delegate op1 op2 in
  let* attesters = Context.get_attesters (B block) in
  let {RPC.Validators.delegate; _}, _slot =
    WithExceptions.Option.get
      ~loc:__LOC__
      (Test_aggregate.find_attester_with_bls_key attesters)
  in
  let* op1 = Op.raw_attestation ~delegate blk_a in
  let* op2 = Op.raw_attestation ~delegate blk_b in
  let op1_agg = WithExceptions.Option.get ~loc:__LOC__ (raw_aggregate [op1]) in
  let op2_agg = WithExceptions.Option.get ~loc:__LOC__ (raw_aggregate [op2]) in
  let* () = check_ok ~loc:__LOC__ predecessor delegate op1 op2 in
  let* () = check_ok ~loc:__LOC__ predecessor delegate op1_agg op2 in
  let* () = check_ok ~loc:__LOC__ predecessor delegate op1 op2_agg in
  let* () = check_ok ~loc:__LOC__ predecessor delegate op1_agg op2_agg in
  return_unit

let various_attestations attested_block =
  let* bls_attesters = Context.get_attesters_with_bls_key (B attested_block) in
  let bls_attester, other_bls_attester =
    match bls_attesters with x1 :: x2 :: _ -> (x1, x2) | _ -> assert false
  in
  return
    [
      standalone_non_bls;
      standalone_bls;
      aggregation_alone;
      aggregation_first;
      aggregation_last;
    ]

let x blk1 blk2 ~other_attesters =
  let* attester = Context.get_attester (B blk1) in
  x

let () =
  register_test ~title:"ko inconsistent kinds" @@ fun () ->
  let open Lwt_result_syntax in
  let* genesis, _contracts = Context.init2 ~consensus_threshold_size:0 () in
  let* blk_1, blk_2 = block_fork genesis in
  let* blk_a = Block.bake blk_1 in
  let* blk_b = Block.bake blk_2 in
  let* delegate, _ = Context.get_attester (B blk_a) in
  let* op1 = Op.raw_attestation ~delegate blk_a in
  let* op2 = Op.raw_preattestation ~delegate blk_b in
  check_invalid_denunciation blk_a op1 op2

(*
Observables
denounced slot is punished, other slots are not punished (whether or not they are present in one or both evidence operations)
Cases
validity
KO preattestations (aggregated or not) + attestation (aggregated or not)
KO inconsistent slot, different levels, different rounds
KO invalid signature of aggregate
KO same branch & payload hash (2 standalone ops / 2 aggregates / one of each)
denounced operation is invalid but correctly signed
OK slot is not minimal
KO denounced operation contains duplicate slot
conflicts
in same block
in different blocks
denounce in same cycle then again next cycle
multiple misbehaviours from the same level at same level and round (e.g. one pair of ops with different branches and one pair with different payload hashes)
non-conflicts
multiple delegates double attest the same level and round → each of them can be successfully denounced, even if they are part of the committee in multiple denunciations (but they are the denounced slot field in only one denunciation)
with aggregate_attestation disabled
*)
