(*****************************************************************************)
(*                                                                           *)
(* SPDX-License-Identifier: MIT                                              *)
(* Copyright (c) 2025 Nomadic Labs <contact@nomadic-labs.com>               *)
(*                                                                           *)
(*****************************************************************************)

(** Formal-model conformance test.

    Checks sign-agreement between proto_alpha's [Incremental.validate_operation]
    and the Rocq-extracted model's [Validation_model.validate_op] on
    generator-produced candidates.

    Sign-agreement: both accept, or both reject.

    Testing
    -------
    Component:  Protocol (formal validation)
    Invocation: dune exec src/proto_alpha/lib_protocol/test/integration/validate/main.exe \
                  -- --file test_formal_conformance.ml
    Subject:    Conformance between proto_alpha validate and extracted formal model.
*)

open Protocol
open Alpha_context
open Generator_descriptors
open Valid_operations_generators

let register_test =
  Tezt_helpers.register_test_es
    ~__FILE__
    ~file_tags:["validation"; "formal"; "conformance"]

(* =========================================================================
   Address encoding
   ========================================================================= *)

(** Encode a [public_key_hash] as a [Validation_model.address] (i.e.
    [int list]) via its b58check string bytes.  Injective because b58check
    is injective. *)
let pkh_to_addr (pkh : Signature.Public_key_hash.t) :
    Validation_model.address =
  let s = Signature.Public_key_hash.to_b58check pkh in
  List.of_seq (Seq.map Char.code (String.to_seq s))

(* =========================================================================
   Operation translation
   ========================================================================= *)

(** Translate a [packed_operation] to a [Validation_model.operation].

    - Manager op or batch → [Op_manager (addr, first_ctr, Σfees, Σgas)].
      Batches (reveal + main) are folded into one model op: the 1M slot is
      consumed by the source, fees and gas are summed, first counter is used.
    - [(Pre)Attestation] → [Op_consensus (slot, lvl, rnd)].
    - All other ops (activate, double-evidence, drain, …) →
      [Op_anonymous hash] using the operation hash bytes as a unique key.

    Returns [None] if [Round.to_int] fails (should never happen for
    well-formed consensus ops). *)
let translate_op (op : packed_operation) : Validation_model.operation option =
  let (Operation_data {contents; _}) = op.protocol_data in
  let ops_list = Operation.to_list (Contents_list contents) in
  let manager_fields =
    List.filter_map
      (function
        | Contents (Manager_operation {source; fee; counter; gas_limit; _}) ->
            Some (source, fee, counter, gas_limit)
        | _ -> None)
      ops_list
  in
  match manager_fields with
  | (source, _, first_ctr, _) :: _ ->
      let total_fee =
        List.fold_left
          (fun acc (_, fee, _, _) -> Int64.add acc (Tez.to_mutez fee))
          0L
          manager_fields
      in
      let total_gas =
        List.fold_left
          (fun acc (_, _, _, gas) ->
            Z.add acc (Gas.Arith.integral_to_z gas))
          Z.zero
          manager_fields
      in
      let addr = pkh_to_addr source in
      let ctr = Manager_counter.Internal_for_tests.to_int first_ctr in
      Some
        (Validation_model.Op_manager
           (addr, ctr, Int64.to_int total_fee, Z.to_int total_gas))
  | [] -> (
      match ops_list with
      | [Contents (Attestation {consensus_content; _})]
      | [Contents (Preattestation consensus_content)] ->
          let slot = Slot.to_int consensus_content.slot in
          let lvl =
            Int32.to_int (Raw_level.to_int32 consensus_content.level)
          in
          (match Round.to_int consensus_content.round with
          | Ok rnd ->
              Some (Validation_model.Op_consensus (slot, lvl, rnd))
          | Error _ -> None)
      | _ ->
          let hash = Operation.hash_packed op in
          let bytes = Operation_hash.to_bytes hash in
          let hash_ints =
            List.of_seq (Seq.map Char.code (Bytes.to_seq bytes))
          in
          Some (Validation_model.Op_anonymous hash_ints))

(* =========================================================================
   Per-candidate sign-agreement helper
   ========================================================================= *)

(** [check_agree_valid block block_gas op] asserts that proto_alpha and the
    formal model both accept [op].

    For manager ops the model context is built from the on-chain balance and
    counter of the source.  For other op kinds a default context is used
    (no solvability check needed). *)
let check_agree_valid block block_gas (op : packed_operation) =
  let open Lwt_result_syntax in
  let* inc = Incremental.begin_construction block in
  let* _ = Incremental.validate_operation inc op in
  (match translate_op op with
  | None ->
      (* Round.to_int failed — skip, proto_alpha accepted it. *)
      return_unit
  | Some model_op -> (
      let* ctx =
        match model_op with
        | Validation_model.Op_manager (addr, _, _, _) -> (
            let (Operation_data {contents; _}) = op.protocol_data in
            match Operation.to_list (Contents_list contents) with
            | Contents (Manager_operation {source; _}) :: _ ->
                let contract = Contract.Implicit source in
                let* bal =
                  Context.Contract.balance (B block) contract
                in
                let* ctr =
                  Context.Contract.counter (B block) contract
                in
                let bal_i = Int64.to_int (Tez.to_mutez bal) in
                let next_ctr = Manager_counter.Internal_for_tests.to_int ctr + 1 in
                return
                  Validation_model.
                    {
                      balance =
                        (fun a -> if a = addr then bal_i else 0);
                      counter =
                        (fun a -> if a = addr then next_ctr else 1);
                      block_gas_remaining = block_gas;
                    }
            | _ -> assert false)
        | _ ->
            return
              Validation_model.
                {
                  balance = (fun _ -> 0);
                  counter = (fun _ -> 1);
                  block_gas_remaining = block_gas;
                }
      in
      match
        Validation_model.validate_op
          ctx
          Validation_model.empty_conflict_state
          model_op
      with
      | None ->
          Test.fail
            "Model rejected a candidate that proto_alpha accepted (%s)"
            (match model_op with
            | Validation_model.Op_manager (addr, ctr, fee, gas) ->
                Format.asprintf
                  "Op_manager addr=%s ctr=%d fee=%d gas=%d"
                  (String.concat
                     ","
                     (List.map string_of_int addr))
                  ctr
                  fee
                  gas
            | Validation_model.Op_consensus (slot, lvl, rnd) ->
                Format.asprintf
                  "Op_consensus slot=%d lvl=%d rnd=%d"
                  slot
                  lvl
                  rnd
            | Validation_model.Op_anonymous _ -> "Op_anonymous"
            | _ -> "Op_other")
      | Some _ -> return_unit))

(* =========================================================================
   Tests
   ========================================================================= *)

(** [block_gas_of block] queries the hard gas limit per block from
    proto_alpha's constants for [block]. *)
let block_gas_of block =
  let open Lwt_result_syntax in
  let* {Constants.parametric = csts; _} =
    Context.get_constants (B block)
  in
  return (Z.to_int (Gas.Arith.integral_to_z csts.hard_gas_limit_per_block))

(** Test: sign-agreement for all manager operation sub-kinds.

    [covalid [KManager]] bakes a 1-cycle context with 5 bootstrap accounts,
    funds and reveals fresh sources in the prelude, then generates one
    candidate batch (reveal + main op) per source.  Every one of the 23
    [manager_operation_kind] values may appear uniformly at random for the
    main op — repeated CI runs cover the full set. *)
let test_manager_agree () =
  let open Lwt_result_syntax in
  let nb_bootstrap = 7 in
  let* state, candidates =
    covalid [KManager] ~nb_bootstrap ~max_batch_size:1
  in
  let block = state.block in
  let* block_gas = block_gas_of block in
  List.iter_es (check_agree_valid block block_gas) candidates

(** Test: sign-agreement for attestation operations.

    [covalid [KAttestation]] bakes one cycle to obtain a block that can
    be attested, then generates one attestation per bootstrap attester.
    The model maps these to [Op_consensus (slot, lvl, rnd)] and accepts
    them unconditionally (no solvability constraint).

    Note: preattestations ([KPreattestation]) are intentionally excluded
    here because they are only valid in round > 0 blocks; a fresh
    [Incremental.begin_construction] creates a round-0 block so
    proto_alpha would reject them.  The formal model does not capture
    the block-round constraint, so sign-agreement holds only for
    attestations. *)
let test_consensus_agree () =
  let open Lwt_result_syntax in
  let nb_bootstrap = 7 in
  let* state, candidates =
    covalid [KAttestation] ~nb_bootstrap ~max_batch_size:1
  in
  let block = state.block in
  let* block_gas = block_gas_of block in
  List.iter_es (check_agree_valid block block_gas) candidates

(** Test: sign-agreement for anonymous and evidence operations.

    [covalid [KActivate; KDbl_consensus; KDbl_baking; KDrain]] bakes the
    required cycles for each kind and generates the available candidates.
    Each is mapped to [Op_anonymous hash]; since every hash is unique the
    model accepts all of them, in agreement with proto_alpha. *)
let test_anonymous_agree () =
  let open Lwt_result_syntax in
  let nb_bootstrap = 7 in
  let* state, candidates =
    covalid
      [KActivate; KDbl_consensus; KDbl_baking; KDrain]
      ~nb_bootstrap
      ~max_batch_size:1
  in
  let block = state.block in
  let* block_gas = block_gas_of block in
  List.iter_es (check_agree_valid block block_gas) candidates

(** Test: 1M restriction detected by both proto_alpha and formal model.

    Takes the first manager candidate from [covalid [KManager]], validates
    it once (both accept), then validates the same op a second time in the
    same incremental state.  Proto_alpha rejects the duplicate via its
    per-source conflict state; the model rejects it because
    [manager_seen src = true] after recording the first [Op_manager]. *)
let test_1m_detection () =
  let open Lwt_result_syntax in
  let* state, candidates =
    covalid [KManager] ~nb_bootstrap:7 ~max_batch_size:1
  in
  match candidates with
  | [] -> Test.fail "No manager candidates generated"
  | op :: _ ->
      let block = state.block in
      let* block_gas = block_gas_of block in
      let (Operation_data {contents; _}) = op.protocol_data in
      let* ctx =
        match Operation.to_list (Contents_list contents) with
        | Contents (Manager_operation {source; _}) :: _ ->
            let contract = Contract.Implicit source in
            let addr = pkh_to_addr source in
            let* bal = Context.Contract.balance (B block) contract in
            let* ctr = Context.Contract.counter (B block) contract in
            let bal_i = Int64.to_int (Tez.to_mutez bal) in
            let next_ctr = Manager_counter.Internal_for_tests.to_int ctr + 1 in
            return
              Validation_model.
                {
                  balance = (fun a -> if a = addr then bal_i else 0);
                  counter = (fun a -> if a = addr then next_ctr else 1);
                  block_gas_remaining = block_gas;
                }
        | _ -> Test.fail "First candidate is not a manager op"
      in
      (* Proto-alpha: first copy succeeds. *)
      let* inc = Incremental.begin_construction block in
      let* inc = Incremental.validate_operation inc op in
      (* Proto-alpha: second copy rejected (1M). *)
      let* _ =
        Incremental.validate_operation
          inc
          op
          ~expect_failure:(fun _ -> return_unit)
      in
      (* Model: translate, validate first copy. *)
      (match translate_op op with
      | None -> Test.fail "Could not translate manager candidate"
      | Some model_op -> (
          match
            Validation_model.validate_op
              ctx
              Validation_model.empty_conflict_state
              model_op
          with
          | None -> Test.fail "Model: rejected first manager op"
          | Some cs -> (
              (* Model: second copy rejected via manager_seen. *)
              match Validation_model.validate_op ctx cs model_op with
              | Some _ ->
                  Test.fail "Model: should reject 1M duplicate manager op"
              | None -> return_unit)))

(* =========================================================================
   Registration
   ========================================================================= *)

let () =
  register_test
    ~title:"formal conformance: all manager op kinds agree"
    ~slow:true
    test_manager_agree ;
  register_test
    ~title:"formal conformance: consensus ops agree"
    ~slow:true
    test_consensus_agree ;
  register_test
    ~title:"formal conformance: anonymous/evidence ops agree"
    ~slow:true
    test_anonymous_agree ;
  register_test
    ~title:"formal conformance: 1M restriction detected"
    ~slow:true
    test_1m_detection
