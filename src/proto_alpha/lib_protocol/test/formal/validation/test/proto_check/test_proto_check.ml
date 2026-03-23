(** Proto-alpha conformance test.

    For each behavioral property proved in the formal Rocq model, constructs
    an equivalent scenario in proto_alpha and checks sign-agreement: both
    proto_alpha's [validate_operation] and the extracted formal model's
    [validate_all] agree on whether validation succeeds or fails.

    Manager operation kinds covered: transaction, delegation, origination.
    Non-manager kinds covered: consensus (attestation conflict).
    Voting and anonymous operations require multi-cycle setup and are not
    included here.

    Run with:
      dune exec \
        src/proto_alpha/lib_protocol/test/formal/validation/test/proto_check/test_proto_check.exe
*)

open Tezos_base.TzPervasives
open Tezos_protocol_alpha
open Protocol
open Alpha_context
open Tezos_alpha_test_helpers
open Validation_model

(* =========================================================================
   Abstract model helpers
   ========================================================================= *)

(** Abstract model address: bootstrap account [i] maps to [[i]]. *)
let maddr i = [i]

(** Initial abstract model context mirroring proto_alpha genesis state.

    Bootstrap accounts each hold 4,000,000 tez = 4_000_000_000_000 mutez.
    In proto_alpha the stored counter for a fresh account is 0; the first
    operation must carry counter 1 (= stored + 1).  The abstract model
    represents the *expected* counter directly, so [counter = 1] here. *)
let initial_model_ctx =
  { balance = (fun _ -> 4_000_000_000_000)
  ; counter = (fun _ -> 1)
  ; block_gas_remaining = 10_000_000 }

let model_cs = empty_conflict_state

(** A small fee for proto_alpha operations: 100 mutez. *)
let small_fee = Tez.of_mutez_exn 100L

(** An excessively large fee — greater than the 4M-tez bootstrap balance. *)
let excessive_fee = Tez.of_mutez_exn 5_000_000_000_000L

(** Shorthand: a valid single-source model manager op. *)
let model_manager_op ?(addr = 0) ?(ctr = 1) ?(fee = 100) ?(gas = 1000) () =
  Op_manager (maddr addr, ctr, fee, gas)

(* =========================================================================
   Manager operation tests
   ========================================================================= *)

(** Test 1 — valid transaction validates in both. *)
let test_agree_valid_transaction () =
  let open Lwt_result_syntax in
  let* blk, (src, dst) = Context.init2 () in
  let* op =
    Op.transaction ~force_reveal:true ~fee:small_fee (B blk) src dst Tez.zero
  in
  let* inc = Incremental.begin_construction blk in
  let* _ = Incremental.validate_operation inc op in
  (match validate_all initial_model_ctx model_cs [model_manager_op ()] with
  | None -> Alcotest.failf "Model: rejected a valid transaction"
  | Some _ -> ()) ;
  return_unit

(** Test 2 — valid delegation validates in both. *)
let test_agree_valid_delegation () =
  let open Lwt_result_syntax in
  let* blk, (src, dst) = Context.init2 () in
  let delegate_pkh = Context.Contract.pkh dst in
  let* op =
    Op.delegation ~force_reveal:true ~fee:small_fee (B blk) src (Some delegate_pkh)
  in
  let* inc = Incremental.begin_construction blk in
  let* _ = Incremental.validate_operation inc op in
  (match validate_all initial_model_ctx model_cs [model_manager_op ()] with
  | None -> Alcotest.failf "Model: rejected a valid delegation"
  | Some _ -> ()) ;
  return_unit

(** Test 3 — valid origination validates in both. *)
let test_agree_valid_origination () =
  let open Lwt_result_syntax in
  let* blk, (src, _) = Context.init2 () in
  let* (op, _) =
    Op.contract_origination
      ~force_reveal:true
      ~fee:small_fee
      ~script:Op.dummy_script
      (B blk)
      src
  in
  let* inc = Incremental.begin_construction blk in
  let* _ = Incremental.validate_operation inc op in
  (match validate_all initial_model_ctx model_cs [model_manager_op ()] with
  | None -> Alcotest.failf "Model: rejected a valid origination"
  | Some _ -> ()) ;
  return_unit

(** Test 4 — 1M restriction: same source twice (transaction + transaction). *)
let test_agree_1m_same_kind () =
  let open Lwt_result_syntax in
  let* blk, (src, dst) = Context.init2 () in
  let* op1 =
    Op.transaction ~force_reveal:true ~fee:small_fee (B blk) src dst Tez.zero
  in
  let* op2 =
    Op.transaction ~force_reveal:false ~fee:small_fee (B blk) src dst Tez.zero
  in
  let* inc = Incremental.begin_construction blk in
  let* inc = Incremental.validate_operation inc op1 in
  let* _ =
    Incremental.validate_operation inc op2
      ~expect_failure:(fun _ -> return_unit)
  in
  let op_m1 = model_manager_op () in
  let op_m2 = model_manager_op ~ctr:2 () in
  (match validate_all initial_model_ctx model_cs [op_m1; op_m2] with
  | Some _ -> Alcotest.failf "Model: should reject 1M (transaction + transaction)"
  | None -> ()) ;
  return_unit

(** Test 5 — 1M cross-kind: transaction then delegation from same source. *)
let test_agree_1m_cross_kind () =
  let open Lwt_result_syntax in
  let* blk, (src, dst) = Context.init2 () in
  let delegate_pkh = Context.Contract.pkh dst in
  let* op1 =
    Op.transaction ~force_reveal:true ~fee:small_fee (B blk) src dst Tez.zero
  in
  let* op2 =
    Op.delegation ~force_reveal:false ~fee:small_fee (B blk) src (Some delegate_pkh)
  in
  let* inc = Incremental.begin_construction blk in
  let* inc = Incremental.validate_operation inc op1 in
  let* _ =
    Incremental.validate_operation inc op2
      ~expect_failure:(fun _ -> return_unit)
  in
  (* Model: same source regardless of manager operation kind *)
  let op_m1 = model_manager_op () in
  let op_m2 = model_manager_op ~ctr:2 () in
  (match validate_all initial_model_ctx model_cs [op_m1; op_m2] with
  | Some _ -> Alcotest.failf "Model: should reject 1M (transaction + delegation)"
  | None -> ()) ;
  return_unit

(** Test 6 — insufficient balance: fee > balance, both reject. *)
let test_agree_insufficient_balance () =
  let open Lwt_result_syntax in
  let* blk, (src, dst) = Context.init2 () in
  let* op =
    Op.transaction
      ~force_reveal:true
      ~fee:excessive_fee
      (B blk)
      src
      dst
      Tez.zero
  in
  let* inc = Incremental.begin_construction blk in
  let* _ =
    Incremental.validate_operation inc op
      ~expect_failure:(fun _ -> return_unit)
  in
  (match
     validate_all
       initial_model_ctx
       model_cs
       [model_manager_op ~fee:5_000_000_000_000 ()]
   with
  | Some _ -> Alcotest.failf "Model: should reject insufficient balance"
  | None -> ()) ;
  return_unit

(** Test 7 — distinct sources both validate (transaction pair). *)
let test_agree_distinct_sources () =
  let open Lwt_result_syntax in
  let* blk, (src1, src2) = Context.init2 () in
  let* op1 =
    Op.transaction ~force_reveal:true ~fee:small_fee (B blk) src1 src2 Tez.zero
  in
  let* op2 =
    Op.transaction ~force_reveal:true ~fee:small_fee (B blk) src2 src1 Tez.zero
  in
  let* inc = Incremental.begin_construction blk in
  let* inc = Incremental.validate_operation inc op1 in
  let* _ = Incremental.validate_operation inc op2 in
  (match
     validate_all
       initial_model_ctx
       model_cs
       [model_manager_op ~addr:0 (); model_manager_op ~addr:1 ()]
   with
  | None -> Alcotest.failf "Model: should validate a distinct-source pair"
  | Some _ -> ()) ;
  return_unit

(** Test 8 — validate_all implies apply_all. *)
let test_agree_validate_implies_apply () =
  let open Lwt_result_syntax in
  let* blk, (src, dst) = Context.init2 () in
  let* op =
    Op.transaction ~force_reveal:true ~fee:small_fee (B blk) src dst Tez.zero
  in
  let* inc = Incremental.begin_construction blk in
  let* inc = Incremental.validate_operation inc op in
  let* _ = Incremental.finalize_block inc in
  let model_op = model_manager_op () in
  (match validate_all initial_model_ctx model_cs [model_op] with
  | None -> Alcotest.failf "Model: rejected a valid op (validate step)"
  | Some _ ->
      (match apply_all [model_op] initial_model_ctx with
      | None ->
          Alcotest.failf "Model: validate_all succeeded but apply_all failed"
      | Some _ -> ())) ;
  return_unit

(* =========================================================================
   Consensus operation tests
   ========================================================================= *)

(** Test 9 — consensus conflict: two attestations of the same block are
    rejected by both.

    Both attestations carry the same (slot, level, round) triple.
    Proto_alpha rejects the second via its consensus conflict state;
    the abstract model rejects the pair via [no_conflict]. *)
let test_agree_consensus_conflict () =
  let open Lwt_result_syntax in
  let* blk, _ = Context.init2 () in
  let* att1 = Op.attestation (B blk) in
  let* att2 = Op.attestation (B blk) in
  let* inc = Incremental.begin_construction blk in
  let* inc = Incremental.validate_operation inc att1 in
  let* _ =
    Incremental.validate_operation inc att2
      ~expect_failure:(fun _ -> return_unit)
  in
  (* Abstract model: same (slot, level, round) twice → None *)
  let op_c = Op_consensus (0, 1, 0) in
  (match validate_all initial_model_ctx model_cs [op_c; op_c] with
  | Some _ -> Alcotest.failf "Model: should reject consensus conflict"
  | None -> ()) ;
  return_unit

(* =========================================================================
   Runner
   ========================================================================= *)

(** Convert a [unit tzresult Lwt.t] test body to a Tezt-compatible
    [unit Lwt.t] body, failing the test on any tzresult error. *)
let wrap name f =
  Alcotest_lwt.test_case name `Quick (fun _switch () ->
      Lwt.bind (f ()) (function
        | Ok () -> Lwt.return_unit
        | Error errors ->
            Alcotest.failf
              "tzresult failure: %a"
              Error_monad.pp_print_trace
              errors))

let tests =
  [ wrap "agree: valid transaction validates" test_agree_valid_transaction
  ; wrap "agree: valid delegation validates" test_agree_valid_delegation
  ; wrap "agree: valid origination validates" test_agree_valid_origination
  ; wrap "agree: 1M same kind (tx + tx)" test_agree_1m_same_kind
  ; wrap "agree: 1M cross kind (tx + delegation)" test_agree_1m_cross_kind
  ; wrap "agree: insufficient balance rejected" test_agree_insufficient_balance
  ; wrap "agree: distinct sources both validate" test_agree_distinct_sources
  ; wrap "agree: validate_all implies apply_all" test_agree_validate_implies_apply
  ; wrap "agree: consensus conflict rejected" test_agree_consensus_conflict
  ]

let () =
  Lwt_main.run
    (Alcotest_lwt.run ~__FILE__ "proto_check" [("conformance", tests)]) ;
  Tezt_core.Test.run ()
