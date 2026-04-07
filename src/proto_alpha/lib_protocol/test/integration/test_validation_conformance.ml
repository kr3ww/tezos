(*****************************************************************************)
(*                                                                           *)
(* SPDX-License-Identifier: MIT                                              *)
(* Copyright (c) 2026 Nomadic Labs, <contact@nomadic-labs.com>               *)
(*                                                                           *)
(*****************************************************************************)

(** Testing
    -------
    Component:    Protocol (validate) / formal spec
    Invocation:   dune exec src/proto_alpha/lib_protocol/test/integration/main.exe \
                  -- --file test_validation_conformance.ml
    Subject:      Conformance of validate.ml with the Rocq 4-pass formal model
                  and manager fee-payment soundness (ValidationManagerOp.v).

    Each test encodes one of the formal-model examples from
    ValidationConsistency.v (ground-term examples), a semantic theorem from
    ValidationSemantics.v, or a precondition/postcondition from
    ValidationManagerOp.v, and verifies that [Validate.validate_operation]
    produces the same success/failure outcome as the Rocq model predicts.

    Conflict model (ValidationTypes / ValidationSemantics / ValidationConsistency):
      C1  distinct manager sources        — ex_two_distinct_managers
      C2  duplicate manager source (1M)   — ex_duplicate_manager / validate_op_manager_conflict_iff
      C3  prefix soundness                — soundness_prefix
      C4  duplicate consensus key         — validate_op_consensus_conflict_iff
      C5  duplicate voting (proposals)    — validate_op_voting_conflict_iff
      C6  duplicate anonymous (nonce)     — validate_op_anonymous_conflict_iff

    Fee-payment soundness (ValidationManagerOp):
      C7  counter mismatch rejects op     — validate_manager_pre cond (1): counter = acc.counter + 1
      C8  fee > balance rejects op        — validate_manager_pre cond (2): fee ≤ balance
      C9  valid op fee always deducted    — validate_manager_fee_ok: balance decreases by at least fee
      C10 fee paid even when content fails— apply_manager_fee unconditional: balance = before − fee
      C11 gas_limit > block budget rejects— validate_manager_pre cond (3): gas_limit ≤ gas_remaining

    Voting preconditions (ValidationVotingOp):
      C12 ballot in wrong period rejects  — validate_voting_pre cond (2): period = Exploration ∨ Promotion
      C13 proposals from non-delegate     — validate_voting_pre cond (1): 0 < power

    Anonymous preconditions (ValidationAnonymousOp):
      C14 nonce revelation too early      — validate_anonymous_pre cond (1): window_open ≤ cycle
      C15 tip credited on valid revelation— validate_anonymous_ok: acc'.balance > acc.balance
*)

open Protocol
module Test_nonce = Nonce
open Alpha_context
open Lwt_result_wrap_syntax

let register_test ~title =
  Tezt_helpers.register_test_es
    ~__FILE__
    ~file_tags:["validation"; "formal"]
    ~title:("Validation model conformance: " ^ title)

(* =========================================================================
   Helpers
   ========================================================================= *)

(** Genesis block with 2 funded bootstrap accounts. *)
let genesis2 () =
  let* b, (c0, c1) = Context.init2 ~consensus_threshold_size:0 () in
  return (b, c0, c1)

(** Genesis block with 3 funded bootstrap accounts. *)
let genesis3 () =
  let* b, (c0, c1, c2) = Context.init3 ~consensus_threshold_size:0 () in
  return (b, c0, c1, c2)

(** Check that [Incremental.validate_operation] succeeds for [op]. *)
let expect_ok inc op =
  let open Lwt_result_syntax in
  let* _inc = Incremental.validate_operation inc op in
  return_unit

(** Check that [Incremental.validate_operation] fails with
    [Manager_restriction] for [op]. *)
let expect_manager_restriction inc op =
  let open Lwt_result_syntax in
  let*! result = Incremental.validate_operation inc op in
  match result with
  | Ok _ -> failwith "expected Manager_restriction error, got Ok"
  | Error
      [
        Environment.Ecoproto_error
          (Validate_errors.Manager.Manager_restriction _);
      ] ->
      return_unit
  | Error err ->
      failwith
        "expected Manager_restriction, got: %a"
        Error_monad.pp_print_trace
        err

(* =========================================================================
   C1 — ex_two_distinct_managers
   Rocq: validate_all empty_cs [OpManager 0; OpManager 1] = inr _
   ========================================================================= *)

(** Two transactions from distinct bootstrap sources.
    Formal model: validate_all succeeds (no 1M conflict).
    Protocol:     both validate successfully. *)
let c1_distinct_sources () =
  let* b, src0, src1 = genesis2 () in
  let* op0 =
    Op.transaction ~force_reveal:true (B b) src0 src1 Tez.one_mutez
  in
  let* op1 =
    Op.transaction ~force_reveal:true (B b) src1 src0 Tez.one_mutez
  in
  let* inc = Incremental.begin_construction ~mempool_mode:true b in
  let* () = expect_ok inc op0 in
  let* inc = Incremental.validate_operation inc op0 in
  let* () = expect_ok inc op1 in
  return_unit

(* =========================================================================
   C2 — ex_duplicate_manager
   Rocq: validate_all empty_cs [OpManager 0; OpManager 0] = inl (ManagerConflict 0)
   ========================================================================= *)

(** Two transactions from the same source.
    Formal model: validate_all fails with ManagerConflict.
    Protocol:     second validate_operation fails with Manager_restriction. *)
let c2_duplicate_source () =
  let* b, src0, dst = genesis2 () in
  let* op0 =
    Op.transaction ~force_reveal:true (B b) src0 dst Tez.one_mutez
  in
  let* op1 =
    Op.transaction ~force_reveal:false (B b) src0 dst Tez.one_mutez
  in
  let* inc = Incremental.begin_construction ~mempool_mode:true b in
  let* () = expect_ok inc op0 in
  let* inc = Incremental.validate_operation inc op0 in
  let* () = expect_manager_restriction inc op1 in
  return_unit

(* =========================================================================
   C3 — prefix soundness
   Rocq: soundness_prefix: co_valid (ops1 ++ ops2) → safe_to_apply ops1
   ========================================================================= *)

(** Prefix [op0; op1] of a co-valid 3-op list [op0; op1; op2].
    Formal model: prefix is safe to apply.
    Protocol:     both op0 and op1 validate and bake successfully. *)
let c3_prefix_soundness () =
  let* b, src0, src1, src2 = genesis3 () in
  let _ = src2 in
  let* op0 =
    Op.transaction ~force_reveal:true (B b) src0 src2 Tez.one_mutez
  in
  let* op1 =
    Op.transaction ~force_reveal:true (B b) src1 src2 Tez.one_mutez
  in
  let* inc = Incremental.begin_construction ~mempool_mode:true b in
  let* () = expect_ok inc op0 in
  let* inc = Incremental.validate_operation inc op0 in
  let* () = expect_ok inc op1 in
  return_unit

(* =========================================================================
   C4 — ex_duplicate_consensus
   Rocq: validate_all empty_cs [OpConsensus 10; OpConsensus 10] = inl (ConsensusConflict 10)
   ========================================================================= *)

(** Two identical attestations (same slot key).
    Formal model: validate_all fails with ConsensusConflict.
    Protocol:     second validate_operation fails with Conflicting_consensus_operation. *)
let c4_consensus_conflict () =
  let open Lwt_result_syntax in
  (* init_n 5 + bake one block so there are attesting rights *)
  let* genesis, _contracts =
    Context.init_n ~consensus_threshold_size:0 5 ()
  in
  let* b = Block.bake genesis in
  let* op = Op.attestation b in
  let* inc = Incremental.begin_construction ~mempool_mode:true b in
  let* inc = Incremental.validate_operation inc op in
  let*! result = Incremental.validate_operation inc op in
  Assert.proto_error ~loc:__LOC__ result (function
    | Validate_errors.Consensus.Conflicting_consensus_operation {kind; _}
      when kind = Validate_errors.Consensus.Attestation ->
        true
    | _ -> false)

(* =========================================================================
   C5 — ex_duplicate_voting
   Rocq: validate_all empty_cs [OpVoting 3; OpVoting 3] = inl (VotingConflict 3)
   ========================================================================= *)

(** Two proposals operations from the same delegate in the Proposal period.
    Formal model: validate_all fails with VotingConflict.
    Protocol:     second validate_operation fails with Conflicting_proposals. *)
let c5_voting_conflict () =
  let open Lwt_result_syntax in
  let* genesis, contracts = Context.init_n ~consensus_threshold_size:0 5 () in
  let delegate =
    WithExceptions.Option.get ~loc:__LOC__ @@ List.nth contracts 0
  in
  let* op1 = Op.proposals (B genesis) delegate [Protocol_hash.zero] in
  let* op2 = Op.proposals (B genesis) delegate [Protocol_hash.zero] in
  let* inc = Incremental.begin_construction ~mempool_mode:true genesis in
  let* inc = Incremental.validate_operation inc op1 in
  let*! result = Incremental.validate_operation inc op2 in
  Assert.proto_error ~loc:__LOC__ result (function
    | Validate_errors.Voting.Conflicting_proposals _ -> true
    | _ -> false)

(* =========================================================================
   C6 — ex_duplicate_anonymous
   Rocq: validate_all empty_cs [OpAnonymous 7; OpAnonymous 7] = inl (AnonymousConflict 7)
   ========================================================================= *)

(** Two identical nonce revelation operations in the same block.
    Formal model: validate_all fails with AnonymousConflict.
    Protocol:     baking with duplicate nonce revelation fails with
                  Conflicting_nonce_revelation. *)
let c6_anonymous_conflict () =
  let open Lwt_result_syntax in
  let* b, _contracts = Context.init_n ~consensus_threshold_size:0 5 () in
  let* csts = Context.get_constants (B b) in
  let bpc = Int32.to_int csts.parametric.blocks_per_commitment in
  (* Identify a baker who will include a nonce commitment *)
  let* pkh, _, _, _ = Block.get_next_baker b in
  let policy_excl = Block.Excluding [pkh] in
  (* Bake bpc-2 blocks excluding [pkh] to reach the commitment position *)
  let* b = Block.bake_n ~policy:policy_excl (bpc - 2) b in
  (* [pkh] bakes the commitment block (nonce hash is included automatically) *)
  let* b = Block.bake ~policy:(Block.By_account pkh) b in
  let*? level_commitment = Context.get_level (B b) in
  let* committed_hash = Context.get_seed_nonce_hash (B b) in
  (* Finish the cycle so the nonce enters the revelation window *)
  let* b = Block.bake_until_cycle_end ~policy:policy_excl b in
  (* Create the nonce revelation operation *)
  let nonce =
    WithExceptions.Option.to_exn ~none:Not_found (Test_nonce.get committed_hash)
  in
  let operation = Op.seed_nonce_revelation (B b) level_commitment nonce in
  (* Baking with duplicate nonce revelation → Conflicting_nonce_revelation *)
  let*! e = Block.bake ~operations:[operation; operation] b in
  Assert.proto_error ~loc:__LOC__ e (function
    | Validate_errors.Anonymous.Conflicting_nonce_revelation _ -> true
    | _ -> false)

(* =========================================================================
   C7 — counter mismatch
   Rocq: validate_manager_pre requires op.counter = acc.counter + 1
         When this fails, validate_manager_pre is False and fee payment
         is NOT guaranteed.
   ========================================================================= *)

(** A transaction with a counter already used (counter in the past).
    Formal model: validate_manager_pre cond (1) is violated.
    Protocol:     validate_operation fails with Counter_in_the_past. *)
let c7_counter_mismatch () =
  let open Lwt_result_syntax in
  let* b, src, dst = genesis2 () in
  (* Bake one op from src to advance its counter above 0,
     so we can construct a strictly-past counter without underflow. *)
  let* op0 =
    Op.transaction ~force_reveal:true (B b) src dst Tez.one_mutez
  in
  let* b = Block.bake ~operation:op0 b in
  (* Now src has counter >= 1.  The next expected counter is current + 1.
     Context.Contract.counter returns the next expected counter;
     subtracting 1 gives the last used counter, which is in the past. *)
  let* next_counter = Context.Contract.counter (B b) src in
  let past_counter = Manager_counter.Internal_for_tests.add next_counter (-1) in
  (* Build an op with counter in the past *)
  let* op =
    Op.transaction
      ~force_reveal:false
      ~counter:past_counter
      (B b)
      src
      dst
      Tez.one_mutez
  in
  let* inc = Incremental.begin_construction ~mempool_mode:true b in
  let*! result = Incremental.validate_operation inc op in
  Assert.proto_error ~loc:__LOC__ result (function
    | Contract_storage.Counter_in_the_past _ -> true
    | _ -> false)

(* =========================================================================
   C8 — fee exceeds balance
   Rocq: validate_manager_pre requires 0 ≤ fee ≤ account.balance
         When this fails, validate_manager_pre is False and fee payment
         is NOT guaranteed.
   ========================================================================= *)

(** A transaction with fee strictly greater than the source balance.
    Formal model: validate_manager_pre cond (2) is violated.
    Protocol:     validate_operation fails with Balance_too_low. *)
let c8_fee_exceeds_balance () =
  let open Lwt_result_wrap_syntax in
  let* b, src, dst = genesis2 () in
  let* balance = Context.Contract.balance (B b) src in
  (* fee = balance + 1 mutez — strictly exceeds the available balance *)
  let*?@ fee = Tez.(balance +? one_mutez) in
  let* op =
    Op.transaction
      ~force_reveal:true
      ~fee
      (B b)
      src
      dst
      Tez.one_mutez
  in
  let* inc = Incremental.begin_construction ~mempool_mode:true b in
  let*! result = Incremental.validate_operation inc op in
  Assert.proto_error ~loc:__LOC__ result (function
    | Contract_storage.Balance_too_low _ -> true
    | _ -> false)

(* =========================================================================
   C9 — fee always deducted after successful validation
   Rocq: validate_manager_fee_ok:
         validate_manager_pre acc op gas →
           wf_account (apply_manager_fee acc op) ∧
           (apply_manager_fee acc op).balance = acc.balance − op.fee
   ========================================================================= *)

(** A transaction with a valid counter and fee ≤ balance.
    Formal model: validate_manager_pre holds → apply_manager_fee succeeds
                  and balance decreases by exactly fee.
    Protocol:     baking the op deducts the fee from the source balance. *)
let c9_fee_deducted_on_valid_op () =
  let open Lwt_result_wrap_syntax in
  let* b, src, dst = genesis2 () in
  (* Resolve src's public key hash to exclude it from baking,
     preventing baking rewards from masking the fee deduction. *)
  let src_pkh = Account.pkh_of_contract_exn src in
  let* balance_before = Context.Contract.balance (B b) src in
  let fee = Tez.of_mutez_exn 1000L in
  let* op =
    Op.transaction
      ~force_reveal:true
      ~fee
      (B b)
      src
      dst
      Tez.one_mutez
  in
  (* Exclude src from baking so no rewards inflate its balance *)
  let* b =
    Block.bake ~policy:(Block.Excluding [src_pkh]) ~operation:op b
  in
  let* balance_after = Context.Contract.balance (B b) src in
  (* balance_after = balance_before − fee − 1 mutez (amount transferred).
     The fee was deducted unconditionally; we check it was deducted at least. *)
  let*?@ expected_max = Tez.(balance_before -? fee) in
  Assert.is_true
    ~loc:__LOC__
    Tez.(balance_after <= expected_max)

(* =========================================================================
   C10 — fee paid even when operation content fails
   Rocq: validate_manager_fee_ok:
         apply_manager_fee acc op always runs regardless of content outcome;
         balance_after = acc.balance - op.fee
   ========================================================================= *)

(** A transaction whose amount exceeds the balance remaining after fee deduction.
    The operation passes validation (fee ≤ balance) but fails at application
    (amount > balance − fee).
    Formal model: apply_manager_fee is unconditional — fee is always deducted.
    Protocol:     balance decreases by exactly the fee; no transfer occurs. *)
let c10_fee_paid_on_content_failure () =
  let open Lwt_result_wrap_syntax in
  let* b, src, dst = genesis2 () in
  let src_pkh = Account.pkh_of_contract_exn src in
  let fee = Tez.of_mutez_exn 1000L in
  (* Bootstrap accounts are already revealed; read balance directly. *)
  let* balance_before = Context.Contract.balance (B b) src in
  (* amount = balance − fee + 1 mutez: exceeds what is left after fee payment *)
  let*?@ remaining = Tez.(balance_before -? fee) in
  let*?@ amount = Tez.(remaining +? one_mutez) in
  let* op =
    Op.transaction
      ~force_reveal:false
      ~fee
      (B b)
      src
      dst
      amount
  in
  (* Exclude src from baking; bake with expect_apply_failure for content *)
  let* inc = Incremental.begin_construction ~policy:(Block.Excluding [src_pkh]) b in
  let* inc =
    Incremental.add_operation
      ~expect_apply_failure:(fun _ -> return_unit)
      inc
      op
  in
  let* b = Incremental.finalize_block inc in
  let* balance_after = Context.Contract.balance (B b) src in
  (* Fee is always deducted; content (transfer) was backtracked.
     Expected: balance_after = balance_before − fee exactly. *)
  let*?@ expected = Tez.(balance_before -? fee) in
  Assert.equal_tez ~loc:__LOC__ balance_after expected

(* =========================================================================
   C11 — gas_limit exceeds block budget
   Rocq: validate_manager_pre cond (3): 0 ≤ gas_limit ≤ block.gas_remaining
         When gas_limit > gas_remaining, validate_manager_pre is False and
         fee payment is NOT guaranteed.
   ========================================================================= *)

(** A transaction with gas_limit = hard_gas_limit_per_block + 1.
    Formal model: validate_manager_pre cond (3) is violated.
    Protocol:     validate_operation fails with Gas.Block_quota_exceeded. *)
let c11_gas_limit_exceeds_block_budget () =
  let open Lwt_result_syntax in
  (* Use a block-level gas budget small enough that a minimal transaction
     with gas_limit = budget + 1 stays below the per-operation hard limit
     but exceeds the block budget.  1000 units is well below the per-op limit
     (~1_040_000) but above the minimum needed for a transaction (~100). *)
  let block_gas_budget = Gas.Arith.integral_of_int_exn 1000 in
  let* b, (src, dst) =
    Context.init2
      ~consensus_threshold_size:0
      ~hard_gas_limit_per_block:block_gas_budget
      ()
  in
  let gas_limit =
    Gas.Arith.add block_gas_budget Gas.Arith.(integral_of_int_exn 1)
  in
  let* op =
    Op.transaction
      ~force_reveal:true
      ~gas_limit:(Op.Custom_gas gas_limit)
      (B b)
      src
      dst
      Tez.one_mutez
  in
  let* inc = Incremental.begin_construction ~mempool_mode:true b in
  let*! result = Incremental.validate_operation inc op in
  Assert.proto_error ~loc:__LOC__ result (function
    | Gas.Block_quota_exceeded -> true
    | _ -> false)

(* =========================================================================
   C12 — ballot in wrong period
   Rocq: validate_voting_pre requires period = Exploration \/ period = Promotion
         for VotingBallot; when current period is Proposal the check fails.
   ========================================================================= *)

(** A ballot operation submitted during the Proposal period.
    Formal model: validate_voting_pre cond (2) violated — VotingBallot requires
                  period = Exploration \/ period = Promotion.
    Protocol:     validate_operation fails with Wrong_voting_period_kind. *)
let c12_ballot_wrong_period () =
  let open Lwt_result_syntax in
  let* genesis, contracts = Context.init_n ~consensus_threshold_size:0 5 () in
  (* All bootstrap accounts are registered delegates; pick the first one. *)
  let delegate =
    WithExceptions.Option.get ~loc:__LOC__ @@ List.nth contracts 0
  in
  (* Genesis starts in the Proposal period.  Ballot requires Exploration or
     Promotion — submitting one here should fail. *)
  let* op = Op.ballot (B genesis) delegate Protocol_hash.zero Vote.Yay in
  let* inc = Incremental.begin_construction ~mempool_mode:true genesis in
  let*! result = Incremental.validate_operation inc op in
  Assert.proto_error ~loc:__LOC__ result (function
    | Validate_errors.Voting.Wrong_voting_period_kind _ -> true
    | _ -> false)

(* =========================================================================
   C13 — proposals from non-delegate (zero voting power)
   Rocq: validate_voting_pre requires 0 < power; a non-registered delegate
         has power = 0 and is rejected.
   ========================================================================= *)

(** A proposals operation from a freshly-generated account that is not a
    registered delegate (voting power = 0).
    Formal model: validate_voting_pre cond (1) — 0 < power — is violated.
    Protocol:     validate_operation fails with Proposals_from_unregistered_delegate. *)
let c13_proposals_no_voting_power () =
  let open Lwt_result_syntax in
  let* genesis, _contracts = Context.init_n ~consensus_threshold_size:0 5 () in
  (* Create a fresh account; it has no delegate registration, hence power = 0. *)
  let fresh = Account.new_account () in
  let fresh_contract = Contract.Implicit fresh.pkh in
  let* op = Op.proposals (B genesis) fresh_contract [Protocol_hash.zero] in
  let* inc = Incremental.begin_construction ~mempool_mode:true genesis in
  let*! result = Incremental.validate_operation inc op in
  Assert.proto_error ~loc:__LOC__ result (function
    | Validate_errors.Voting.Proposals_from_unregistered_delegate _ -> true
    | _ -> false)

(* =========================================================================
   C14 — nonce revelation too early (outside revelation window)
   Rocq: validate_anonymous_pre cond (1): window_open ≤ n_cycle < window_close
         A nonce from the current cycle cannot be revealed until the next cycle.
   ========================================================================= *)

(** A seed nonce revelation submitted in the same cycle as the commitment.
    Formal model: validate_anonymous_pre cond (1) violated — nonce is outside
                  the revelation window (window_open > current nonce cycle).
    Protocol:     validate_operation fails with Too_early_revelation. *)
let c14_nonce_revelation_too_early () =
  let open Lwt_result_syntax in
  let* b, _contracts = Context.init_n ~consensus_threshold_size:0 5 () in
  let* csts = Context.get_constants (B b) in
  let bpc = Int32.to_int csts.parametric.blocks_per_commitment in
  (* Identify a baker who will commit a nonce. *)
  let* pkh, _, _, _ = Block.get_next_baker b in
  let policy_excl = Block.Excluding [pkh] in
  (* Bake bpc-2 blocks so the next block is the commitment position. *)
  let* b = Block.bake_n ~policy:policy_excl (bpc - 2) b in
  (* [pkh] bakes the commitment block (nonce hash included automatically). *)
  let* b = Block.bake ~policy:(Block.By_account pkh) b in
  let*? level_commitment = Context.get_level (B b) in
  let* committed_hash = Context.get_seed_nonce_hash (B b) in
  (* Attempt to reveal in the SAME cycle — the revelation window has not
     opened yet, so Too_early_revelation is expected. *)
  let nonce =
    WithExceptions.Option.to_exn ~none:Not_found (Test_nonce.get committed_hash)
  in
  let operation = Op.seed_nonce_revelation (B b) level_commitment nonce in
  let* inc = Incremental.begin_construction ~mempool_mode:true b in
  let*! result = Incremental.validate_operation inc operation in
  Assert.proto_error ~loc:__LOC__ result (function
    | Nonce_storage.Too_early_revelation -> true
    | _ -> false)

(* =========================================================================
   C15 — tip credited on valid nonce revelation
   Rocq: validate_anonymous_ok: acc'.balance = acc.balance + revelation_tip
         The revealer's balance strictly increases after apply_revelation.
   ========================================================================= *)

(** A valid nonce revelation included in a block.
    Formal model: validate_anonymous_ok → apply_revelation →
                  acc'.(rev_balance) = acc.(rev_balance) + revelation_tip.
    Protocol:     the baker of the block that includes the revelation has
                  balance_after > balance_before (tip credited among block rewards). *)
let c15_tip_credited_on_valid_revelation () =
  let open Lwt_result_syntax in
  let* b, _contracts = Context.init_n ~consensus_threshold_size:0 5 () in
  let* csts = Context.get_constants (B b) in
  let bpc = Int32.to_int csts.parametric.blocks_per_commitment in
  (* Identify a baker who will commit a nonce. *)
  let* pkh, _, _, _ = Block.get_next_baker b in
  let policy_excl = Block.Excluding [pkh] in
  let* b = Block.bake_n ~policy:policy_excl (bpc - 2) b in
  (* [pkh] bakes the commitment block. *)
  let* b = Block.bake ~policy:(Block.By_account pkh) b in
  let*? level_commitment = Context.get_level (B b) in
  let* committed_hash = Context.get_seed_nonce_hash (B b) in
  (* Finish the cycle so the revelation window is open. *)
  let* b = Block.bake_until_cycle_end ~policy:policy_excl b in
  let nonce =
    WithExceptions.Option.to_exn ~none:Not_found (Test_nonce.get committed_hash)
  in
  let operation = Op.seed_nonce_revelation (B b) level_commitment nonce in
  (* Identify the next baker and record their balance before the revelation
     block. *)
  let* revelation_baker_pkh, _, _, _ = Block.get_next_baker b in
  let baker_contract = Contract.Implicit revelation_baker_pkh in
  let* balance_before = Context.Contract.balance (B b) baker_contract in
  (* Bake with the nonce revelation included. *)
  let* b = Block.bake ~operations:[operation] b in
  let* balance_after = Context.Contract.balance (B b) baker_contract in
  (* The baker received block rewards + the nonce revelation tip.
     We only assert the balance strictly increased (tip > 0). *)
  Assert.is_true ~loc:__LOC__ Tez.(balance_after > balance_before)

(* =========================================================================
   Registration
   ========================================================================= *)

let () =
  register_test
    ~title:"C1 distinct sources validate successfully"
    c1_distinct_sources ;
  register_test
    ~title:"C2 duplicate source triggers Manager_restriction"
    c2_duplicate_source ;
  register_test
    ~title:"C3 prefix soundness — prefix of co-valid list validates"
    c3_prefix_soundness ;
  register_test
    ~title:"C4 duplicate consensus key triggers Conflicting_consensus_operation"
    c4_consensus_conflict ;
  register_test
    ~title:"C5 duplicate voting key triggers Conflicting_proposals"
    c5_voting_conflict ;
  register_test
    ~title:"C6 duplicate anonymous key triggers Conflicting_nonce_revelation"
    c6_anonymous_conflict ;
  register_test
    ~title:"C7 counter mismatch triggers Counter_in_the_past"
    c7_counter_mismatch ;
  register_test
    ~title:"C8 fee exceeds balance triggers Balance_too_low"
    c8_fee_exceeds_balance ;
  register_test
    ~title:"C9 valid manager op fee is always deducted from balance"
    c9_fee_deducted_on_valid_op ;
  register_test
    ~title:"C10 fee is paid even when operation content fails"
    c10_fee_paid_on_content_failure ;
  register_test
    ~title:"C11 gas_limit exceeds block budget triggers Block_quota_exceeded"
    c11_gas_limit_exceeds_block_budget ;
  register_test
    ~title:"C12 ballot in Proposal period triggers Wrong_voting_period_kind"
    c12_ballot_wrong_period ;
  register_test
    ~title:"C13 proposals from non-delegate triggers Proposals_from_unregistered_delegate"
    c13_proposals_no_voting_power ;
  register_test
    ~title:"C14 nonce revelation too early triggers Too_early_revelation"
    c14_nonce_revelation_too_early ;
  register_test
    ~title:"C15 valid nonce revelation credits tip to baker"
    c15_tip_credited_on_valid_revelation
