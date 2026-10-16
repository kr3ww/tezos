(*****************************************************************************)
(*                                                                           *)
(* SPDX-License-Identifier: MIT                                              *)
(* SPDX-FileCopyrightText: 2026 Nomadic Labs, <contact@nomadic-labs.com>     *)
(*                                                                           *)
(*****************************************************************************)

(** Testing
    -------
    Component:    Protocol (DAL entrapment, post-quantum / ZODA)
    Invocation:   dune exec src/proto_alpha/lib_protocol/test/integration/consensus/main.exe \
                  -- --file test_dal_entrapment.ml

    Subject:      A ZODA DAL entrapment denunciation (HLP step 12) may be
                  injected against a baker that attested a slot dimension while
                  holding a trap {e line} (row/column of the extended square)
                  assigned to it. The line-based sibling of the KZG shard-based
                  test: it drives the reshaped [Dal_entrapment_evidence] through
                  [validate.ml]'s [check_dal_entrapment_evidence], checking the
                  valid case and each rejection.
*)

open Protocol
open Alpha_context
module Zodal = Tezos_crypto_zodal.Cryptobox
module PkhMap = Map.Make (Signature.Public_key_hash)

let dimension_of_kind = function
  | Zodal.Row -> Dal.Attestations.Row
  | Zodal.Col -> Dal.Attestations.Col

(* Encode [slot] with the ZODA verifier for the chain's cryptobox parameters (so
   the lines verify against what the protocol re-checks), returning the prover
   handle and the on-chain publication bundle. *)
let encode_zodal (cryptobox_parameters : Dal.Parameters.t) =
  let Dal.Parameters.
        {redundancy_factor; page_size; slot_size; number_of_shards = _} =
    cryptobox_parameters
  in
  let params = Zodal.{redundancy_factor; page_size; slot_size} in
  let t =
    match Zodal.make params with
    | Ok t -> t
    | Error (`Fail s) -> Test.fail ~__LOC__ "ZODA make: %s" s
  in
  let state = Random.State.make [|0x5eed|] in
  let slot = Zodal.Internal_for_tests.generate_slot t ~state in
  match Zodal.encode t slot with
  | Ok (encoding, publication_commitment, _pv) ->
      (encoding, publication_commitment)
  | Error _ -> Test.fail ~__LOC__ "ZODA encode failed"

(* Partition each delegate's committee-assigned lines (both dimensions) into the
   traps and non-traps for that delegate. [line_assignment] is the protocol's
   per-slot physical line assignment; [encoding] the just-encoded slot and
   [commitment] its commitment. *)
let traps_and_non_traps ~traps_fraction ~commitment encoding
    (line_assignment : Plugin.RPC.Dal.S.topic_assignment list) =
  List.fold_left
    (fun map {Plugin.RPC.Dal.S.delegate; topics = indices} ->
      let traps, non_traps =
        List.fold_left
          (fun acc index ->
            List.fold_left
              (fun (traps, non_traps) kind ->
                match Zodal.extract_line encoding ~kind ~index with
                | Error _ -> (traps, non_traps)
                | Ok line -> (
                    match
                      Dal.Trap.line_is_trap
                        delegate
                        ~commitment
                        line
                        ~traps_fraction
                    with
                    | Ok true -> (line :: traps, non_traps)
                    | Ok false -> (traps, line :: non_traps)
                    | Error _ -> (traps, non_traps)))
              acc
              [Zodal.Row; Zodal.Col])
          ([], [])
          indices
      in
      PkhMap.add delegate (traps, non_traps) map)
    PkhMap.empty
    line_assignment

(* Set of a delegate's assigned line indices (both dimensions share it). *)
let assigned_index_set line_assignment delegate =
  List.fold_left
    (fun acc {Plugin.RPC.Dal.S.delegate = d; topics} ->
      if Signature.Public_key_hash.equal d delegate then
        List.fold_left (fun s i -> Stdlib.List.cons i s) acc topics
      else acc)
    []
    line_assignment

let some_index_not_assigned_to line_assignment delegate =
  (* A physical line index assigned to some other delegate but not to
     [delegate] — exists only under non-saturating [dal_topic_coverage]. *)
  let owned = assigned_index_set line_assignment delegate in
  List.find_map
    (fun {Plugin.RPC.Dal.S.delegate = d; topics} ->
      if Signature.Public_key_hash.equal d delegate then None
      else List.find_opt (fun i -> not (Stdlib.List.mem i owned)) topics)
    line_assignment

(** Drive an accusation scenario. With no optional argument this: publishes a
    slot, bakes [attestation_lag - 1] blocks, builds an attestation of the trap
    line's dimension, bakes one block, then injects a valid accusation (and
    checks a re-injection is rejected as a duplicate). The optional arguments
    turn it into each rejection scenario. *)
let test_accusation ?expect_failure ?(publish_slot = true)
    ?(with_dal_content = true) ?(attest_slot = true) ?(inclusion_time = `Now)
    ?(not_trap = false) ?(wrong_owner = false) ?(tamper_line = false)
    ?(traps_fraction = Q.one) () =
  let open Lwt_result_syntax in
  let c = Default_parameters.constants_test in
  let dal =
    {
      c.dal with
      incentives_enable = true;
      traps_fraction;
      (* Non-saturating coverage so a delegate's line assignment is a strict
         subset — needed to exhibit a line it is NOT assigned (wrong owner). *)
      dal_topic_coverage = 1;
    }
  in
  let cryptobox_parameters = dal.cryptobox_parameters in
  let number_of_slots = dal.number_of_slots in
  let lag = dal.attestation_lag in
  let constants = {c with dal; consensus_threshold_size = 0} in
  let dal_slot_index =
    Dal.Slot_index.of_int_opt ~number_of_slots 0 |> Stdlib.Option.get
  in
  let other_slot_index =
    Dal.Slot_index.of_int_opt ~number_of_slots 1 |> Stdlib.Option.get
  in
  let encoding, publication_commitment = encode_zodal cryptobox_parameters in
  let* genesis, (contract, _contract2) =
    Context.init_with_constants2 constants
  in
  let slot_header =
    Dal.Operations.Publish_commitment.
      {slot_index = dal_slot_index; publication_commitment}
  in
  let* op = Op.dal_publish_commitment (B genesis) contract slot_header in
  let* blk =
    if publish_slot then Block.bake genesis ~operation:op
    else Block.bake genesis
  in
  let published_level = blk.header.shell.level in
  let* blk = Block.bake_n (lag - 1) blk in
  let number_of_lags = List.length blk.constants.dal.attestation_lags in
  let lag_index = number_of_lags - 1 in
  (* Line assignment for the published slot (queried at its publication level),
     and the traps within it. *)
  let* line_assignment =
    Context.Dal.line_assignment
      (B blk)
      ~level:(Raw_level.of_int32_exn published_level)
      ~slot_index:(Dal.Slot_index.to_int dal_slot_index)
      ()
  in
  (* The denounced delegate and line. When nothing is published the accusation
     is rejected before any line check, so any committee delegate and any line
     serve; otherwise pick a delegate with a suitable assigned line and shape it
     per the scenario (non-trap / tampered / not-assigned). *)
  let delegate, line =
    if not publish_slot then
      let delegate =
        Implicit_account_repr.Forbidden.to_pkh (Context.Contract.pkh contract)
      in
      let line =
        match Zodal.extract_line encoding ~kind:Zodal.Row ~index:0 with
        | Ok l -> l
        | Error _ -> Test.fail ~__LOC__ "extract_line"
      in
      (delegate, line)
    else
      let delegate_to_lines =
        traps_and_non_traps
          ~traps_fraction:blk.constants.dal.traps_fraction
          ~commitment:publication_commitment.commitment
          encoding
          line_assignment
      in
      let delegate, traps, non_traps =
        let candidates =
          PkhMap.bindings delegate_to_lines
          |> List.filter (fun (_, (traps, non_traps)) ->
                 if not_trap then not (List.is_empty non_traps)
                 else not (List.is_empty traps))
        in
        match candidates with
        | (pkh, (traps, non_traps)) :: _ -> (pkh, traps, non_traps)
        | [] -> Test.fail ~__LOC__ "no delegate with a suitable assigned line"
      in
      let line =
        if tamper_line then (
          let base = Stdlib.List.hd traps in
          let cells, path = Zodal.Internal_for_tests.line_parts base in
          let cells = Bytes.copy cells in
          if Bytes.length cells > 0 then
            Bytes.set cells 0 (Char.chr (Char.code (Bytes.get cells 0) lxor 1)) ;
          Zodal.Internal_for_tests.make_line
            (Zodal.line_kind base)
            ~index:(Zodal.line_index base)
            ~cells
            ~path)
        else if wrong_owner then
          (* A committed trap line the delegate was NOT assigned. *)
          match some_index_not_assigned_to line_assignment delegate with
          | None ->
              Test.fail ~__LOC__ "no unassigned line index (raise coverage?)"
          | Some index -> (
              let kind = Zodal.line_kind (Stdlib.List.hd traps) in
              match Zodal.extract_line encoding ~kind ~index with
              | Ok l -> l
              | Error _ -> Test.fail ~__LOC__ "extract_line (wrong owner)")
        else if not_trap then Stdlib.List.hd non_traps
        else Stdlib.List.hd traps
      in
      (delegate, line)
  in
  let dimension = dimension_of_kind (Zodal.line_kind line) in
  let dal_content =
    if with_dal_content then
      let attested_index =
        if attest_slot then dal_slot_index else other_slot_index
      in
      let attestations =
        Dal.Attestations.(
          commit
            empty
            ~number_of_slots
            ~number_of_lags
            ~lag_index
            ~dimension
            attested_index)
      in
      Some {attestations}
    else None
  in
  let* attester =
    Context.get_attester
      ~manager_pkh:(Implicit_account_repr.Forbidden.of_pkh delegate)
      (B blk)
  in
  let attesting_slot = Op.attesting_slot_of_attester attester in
  let* attestation = Op.raw_attestation blk ~attesting_slot ?dal_content in
  let consensus_slot = attesting_slot.slot in
  let attestation_level = blk.header.shell.level in
  let* blk =
    let position = Block.cycle_position blk |> Int32.to_int in
    let blocks_per_cycle = blk.constants.blocks_per_cycle |> Int32.to_int in
    let blocks_to_bake =
      match inclusion_time with
      | `Now -> 1
      | `First_invalid -> (2 * blocks_per_cycle) - 1 - position
    in
    Block.bake_n blocks_to_bake blk
  in
  let accusation =
    Op.dal_entrapment
      (B blk)
      attestation
      ~consensus_slot
      dal_slot_index
      ~lag_index
      line
  in
  let* blk =
    match expect_failure with
    | None -> Block.bake ~operation:accusation blk
    | Some f ->
        let expect_failure = f attestation_level in
        let* ctxt = Incremental.begin_construction blk in
        let* _ = Incremental.add_operation ctxt accusation ~expect_failure in
        Incremental.finalize_block ctxt
  in
  (* A valid accusation, re-included, is rejected as a duplicate. *)
  match expect_failure with
  | None ->
      let expect_failure = function
        | [
            Environment.Ecoproto_error
              (Validate_errors.Anonymous.Dal_already_denounced {level; _});
          ]
          when Raw_level.to_int32 level = attestation_level ->
            return_unit
        | errs ->
            Test.fail
              ~__LOC__
              "unexpected error trace:@,%a"
              Error_monad.pp_print_trace
              errs
      in
      let* ctxt = Incremental.begin_construction blk in
      let* _ = Incremental.add_operation ctxt accusation ~expect_failure in
      return_unit
  | Some _ -> return_unit

let expect (matches : _ -> bool) attestation_level errs =
  if matches errs then Lwt_result_syntax.return_unit
  else
    Test.fail
      ~__LOC__
      "at level %ld, unexpected error trace:@,%a"
      attestation_level
      Error_monad.pp_print_trace
      errs

let fails_with matches () ~with_dal_content ~attest_slot ~publish_slot ~not_trap
    ~wrong_owner ~tamper_line ~traps_fraction ~inclusion_time =
  test_accusation
    ~with_dal_content
    ~attest_slot
    ~publish_slot
    ~not_trap
    ~wrong_owner
    ~tamper_line
    ~traps_fraction
    ~inclusion_time
    ~expect_failure:(expect matches)
    ()

let is err = function [Environment.Ecoproto_error e] -> err e | _ -> false

let test_valid () = test_accusation ()

let test_no_dal_content () =
  fails_with
    (is (function
      | Validate_errors.Anonymous.Invalid_accusation_no_dal_content _ -> true
      | _ -> false))
    ()
    ~with_dal_content:false
    ~attest_slot:true
    ~publish_slot:true
    ~not_trap:false
    ~wrong_owner:false
    ~tamper_line:false
    ~traps_fraction:Q.one
    ~inclusion_time:`Now

let test_slot_not_attested () =
  fails_with
    (is (function
      | Validate_errors.Anonymous.Invalid_accusation_slot_not_attested _ -> true
      | _ -> false))
    ()
    ~with_dal_content:true
    ~attest_slot:false
    ~publish_slot:true
    ~not_trap:false
    ~wrong_owner:false
    ~tamper_line:false
    ~traps_fraction:Q.one
    ~inclusion_time:`Now

let test_slot_not_published () =
  fails_with
    (is (function
      | Validate_errors.Anonymous.Invalid_accusation_slot_not_published _
      | Validate_errors.Anonymous
        .Accusation_validity_error_cannot_get_slot_headers
          _ ->
          true
      | _ -> false))
    ()
    ~with_dal_content:true
    ~attest_slot:true
    ~publish_slot:false
    ~not_trap:false
    ~wrong_owner:false
    ~tamper_line:false
    ~traps_fraction:Q.one
    ~inclusion_time:`Now

let test_line_is_not_trap () =
  (* [traps_fraction = 0]: no assigned line is a trap. *)
  fails_with
    (is (function
      | Validate_errors.Anonymous.Invalid_accusation_line_is_not_trap _ -> true
      | _ -> false))
    ()
    ~with_dal_content:true
    ~attest_slot:true
    ~publish_slot:true
    ~not_trap:true
    ~wrong_owner:false
    ~tamper_line:false
    ~traps_fraction:Q.zero
    ~inclusion_time:`Now

let test_line_not_committed () =
  fails_with
    (is (function
      | Validate_errors.Anonymous.Invalid_accusation_line_not_committed _ ->
          true
      | _ -> false))
    ()
    ~with_dal_content:true
    ~attest_slot:true
    ~publish_slot:true
    ~not_trap:false
    ~wrong_owner:false
    ~tamper_line:true
    ~traps_fraction:Q.one
    ~inclusion_time:`Now

let test_delegate_not_assigned_line () =
  (* [traps_fraction = 1] so the swapped-in line is still a trap and validation
     reaches the assignment check. *)
  fails_with
    (is (function
      | Validate_errors.Anonymous.Invalid_accusation_delegate_not_assigned_line
          _ ->
          true
      | _ -> false))
    ()
    ~with_dal_content:true
    ~attest_slot:true
    ~publish_slot:true
    ~not_trap:false
    ~wrong_owner:true
    ~tamper_line:false
    ~traps_fraction:Q.one
    ~inclusion_time:`Now

let test_include_late () =
  fails_with
    (is (function
      | Validate_errors.Anonymous.Outdated_dal_denunciation _ -> true
      | _ -> false))
    ()
    ~with_dal_content:true
    ~attest_slot:true
    ~publish_slot:true
    ~not_trap:false
    ~wrong_owner:false
    ~tamper_line:false
    ~traps_fraction:Q.one
    ~inclusion_time:`First_invalid

let tests =
  [
    Tztest.tztest "valid accusation" `Quick test_valid;
    Tztest.tztest "no dal content" `Quick test_no_dal_content;
    Tztest.tztest
      "slot not attested (wrong dimension)"
      `Quick
      test_slot_not_attested;
    Tztest.tztest "slot not published" `Quick test_slot_not_published;
    Tztest.tztest "line is not a trap" `Quick test_line_is_not_trap;
    Tztest.tztest "line not committed" `Quick test_line_not_committed;
    Tztest.tztest
      "delegate not assigned the line"
      `Quick
      test_delegate_not_assigned_line;
    Tztest.tztest "accusation included too late" `Quick test_include_late;
  ]

let () =
  Alcotest_lwt.run ~__FILE__ Protocol.name [("DAL entrapment (ZODA)", tests)]
  |> Lwt_main.run
