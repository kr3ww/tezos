(*****************************************************************************)
(*                                                                           *)
(* SPDX-License-Identifier: MIT                                              *)
(* Copyright (c) 2024 Marigold <contact@marigold.dev>                        *)
(* Copyright (c) 2024 Nomadic Labs, <contact@nomadic-labs.com>               *)
(*                                                                           *)
(*****************************************************************************)

open Protocol
open Alpha_context
open Validate_errors.Manager
open Error_helpers

(** Testing
    -------
    Component:    Host operation
    Invocation:   dune exec src/proto_alpha/lib_protocol/test/integration/operations/main.exe \
                   -- --file test_host_operation.ml

    Subject:      Test the host manager operation, which allows a manager
                  operation batch to contain multiple sources.
*)

(** Helpers *)

let default_constants =
  let open Constants_helpers.Set in
  Context.default_test_constants
  |> sponsored_operations_enable true
  |> consensus_threshold 0 |> origination_size 0
  |> Issuance_weights.base_total_issued_per_minute Tez.zero
  |> liquidity_baking_subsidy Tez.zero

let context_init ?(constants = default_constants) n =
  Context.init_with_constants_n constants n

let context_init_1 ?constants () =
  let open Lwt_result_syntax in
  let* r = context_init ?constants 1 in
  match r with b, [c1] -> return (b, c1) | _ -> assert false

let context_init_2 ?constants () =
  let open Lwt_result_syntax in
  let* r = context_init ?constants 2 in
  match r with b, [c1; c2] -> return (b, (c1, c2)) | _ -> assert false

let context_init_3 ?constants () =
  let open Lwt_result_syntax in
  let* r = context_init ?constants 3 in
  match r with b, [c1; c2; c3] -> return (b, (c1, c2, c3)) | _ -> assert false

let context_init_4 ?constants () =
  let open Lwt_result_syntax in
  let* r = context_init ?constants 4 in
  match r with
  | b, [c1; c2; c3; c4] -> return (b, (c1, c2, c3, c4))
  | _ -> assert false

let originate_contract ~b source =
  let open Lwt_result_syntax in
  let local_fact_path = "../michelson/contracts/rec_fact.tz" in
  let root_fact_path =
    "./src/proto_alpha/lib_protocol/test/integration/michelson/contracts/rec_fact.tz"
  in
  let resolved_fact_path =
    if Sys.file_exists local_fact_path then local_fact_path else root_fact_path
  in
  let contract = Contract_helpers.load_script ~storage:"0" resolved_fact_path in
  let* op, c = Op.contract_origination (B b) ~script:contract source in
  let* b = Block.bake b ~operation:op in
  return (b, c)

let originate_implicit_unrevealed_account b ?(amount = Tez_helpers.of_int 10)
    source =
  let open Lwt_result_syntax in
  let a = Account.new_account () in
  let c = Contract.Implicit a.pkh in
  let* operation = Op.transaction (B b) ~fee:Tez.zero source c amount in
  let* b = Block.bake b ~operation in
  return (b, c)

let validate_single_operation ?expect_failure c op =
  let open Lwt_result_syntax in
  let* inc =
    match c with
    | Context.B b -> Incremental.begin_construction b
    | I i -> return i
  in
  Incremental.validate_operation ?expect_failure inc op

let validate_operations c ops =
  let open Lwt_result_syntax in
  let* inc =
    match c with
    | Context.B b -> Incremental.begin_construction b
    | I i -> return i
  in
  List.fold_left_es Incremental.validate_operation inc ops

let pp_operation fmt (op : packed_operation) =
  Format.fprintf
    fmt
    "%a@."
    Data_encoding.Json.pp
    (Data_encoding.Json.construct Operation.encoding op)

(** Injects a standalone [Host] operation (with no guest operations):
    {
    Hosted by [host]
    }

    Expects: [Sponsored_transaction_feature_disabled].
    Note: this batch would NOT be valid even if the feature flag were enabled
    (but the validation error would be different).
 *)
let test_disable_feature_flag () =
  let open Lwt_result_syntax in
  let* b, (host, guest) =
    Context.init2 ~consensus_threshold:0 ~sponsored_operations_enable:false ()
  in
  let* op = Op.host_op_alone (B b) ~host ~guest in
  let*! b = Block.bake ~operation:op b in
  Assert.proto_error ~loc:__LOC__ b (function
      | Sponsored_transaction_feature_disabled -> true
      | _ -> false)

(** Injects one [batch] :
    {
    Hosted by [host]
      {
        [guest] calls [Op.dummy_script]
      }
    }

    Expects: [Sponsored_transaction_feature_disabled].
    Note: this operation would be valid if the feature flag were enabled.
 *)
let test_disable_feature_flag_simple_batch () =
  let open Lwt_result_syntax in
  let* b, (host, guest) =
    Context.init2 ~consensus_threshold:0 ~sponsored_operations_enable:false ()
  in
  let fee = Tez_helpers.of_int 10 in
  let* op, contract =
    Op.contract_origination (B b) host ~fee ~script:Op.dummy_script
  in
  let* b = Block.bake b ~operation:op in
  let* op1 = Op.transaction (B b) ~fee guest contract Tez.zero in
  let* batch = Op.host (B b) ~host ~guest ~ops:[op1] in
  let*! b = Block.bake ~operation:batch b in
  Assert.proto_error ~loc:__LOC__ b (function
      | Sponsored_transaction_feature_disabled -> true
      | _ -> false)

(** Host operation is not the first operation of a batch
    { // the following operations are baked in one block
    [other_contract] calls [Op.dummy_script];
    { // the batch for [host] starts here
    [host] transfers 50 tez to [other_contract];
    Hosted by [host]
     {
        [guest] calls [Op.dummy_script]
     }
    }
    }

    Expects: [Sponsored_transaction_feature_disabled].
    Note: the sponsored batch would be valid if the feature flag were enabled.
 *)
let test_disable_feature_flag_complex_batch () =
  let open Lwt_result_syntax in
  let* b, (host, guest, other_contract) =
    Context.init3 ~consensus_threshold:0 ~sponsored_operations_enable:false ()
  in
  let fee = Tez_helpers.of_int 10 in
  let* op, contract =
    Op.contract_origination (B b) host ~fee ~script:Op.dummy_script
  in
  let* b = Block.bake b ~operation:op in
  let* op1 =
    Op.transaction (B b) ~fee host other_contract (Tez_helpers.of_int 50)
  in
  let* op2 = Op.transaction (B b) ~fee other_contract contract Tez.zero in
  let* op3 = Op.transaction (B b) ~fee guest contract Tez.zero in
  let* op4 = Op.host (B b) ~host ~guest ~ops:[op3] in
  let* batch = Op.batch_operations ~source:host (B b) [op1; op4] in
  let*! b = Block.bake ~operations:[op2; batch] b in
  Assert.proto_error ~loc:__LOC__ b (function
      | Sponsored_transaction_feature_disabled -> true
      | _ -> false)

(** Validation KO: Source consistency *)

(** Guest = Sponsor

    Test that a sponsor cannot be a guest.

    Expects: [Guest_is_sponsor].
 *)
let test_guest_equal_sponsor () =
  let open Lwt_result_syntax in
  let* b, host = context_init_1 () in
  let* b, fact = originate_contract ~b host in
  let* host_counter = Context.Contract.counter (B b) host in
  let* op1 =
    Op.transaction
      (B b)
      ~counter:Manager_counter.(succ host_counter)
      host
      fact
      Tez.zero
  in
  let* batch = Op.host (B b) ~host ~guest:host ~ops:[op1] in
  let*! r = validate_single_operation (B b) batch in
  Assert.proto_error ~loc:__LOC__ r (function
      | Guest_is_sponsor pkh ->
          Signature.Public_key_hash.(pkh = Account.pkh_of_contract_exn host)
      | _ -> false)

(** Same guest twice

    Test that a sponsor cannot include two batches from a same guest.

    Expects: [Sponsored_transaction_source_hosted_twice].
 *)
let test_same_guest_twice () =
  let open Lwt_result_syntax in
  let* b, (host, guest) = context_init_2 () in
  let* b, fact = originate_contract ~b host in
  let* op1 =
    Op.transaction (B b) guest fact Tez.zero ~fee:Tez_helpers.one_mutez
  in
  let* batch1 = Op.host (B b) ~host ~guest ~ops:[op1] in
  let* op2 =
    Op.transaction (B b) guest fact Tez.zero ~fee:Tez_helpers.one_cent
  in
  let* batch2 = Op.host (B b) ~host ~guest ~ops:[op2] in
  let* operation =
    Op.batch_operations
      ~recompute_counters:true
      ~source:host
      (B b)
      [batch1; batch2]
  in
  let guest_pkh = Account.pkh_of_contract_exn guest in
  let*! r = validate_single_operation (B b) operation in
  Assert.proto_error ~loc:__LOC__ r (function
      | Guest_hosted_twice {guest} ->
          Signature.Public_key_hash.(guest = guest_pkh)
      | _ -> false)

(** Wrong source for the host

    Tests that an operation cannot have two different sponsors.

    Expects: [Inconsistent_sources].
 *)
let test_wrong_source_for_host () =
  let open Lwt_result_syntax in
  let* b, (host1, host2, guest1, guest2) = context_init_4 () in
  let* b, fact = originate_contract ~b host1 in
  let* op1 =
    Op.transaction (B b) guest1 fact Tez.zero ~fee:Tez_helpers.one_mutez
  in
  let* batch1 = Op.host (B b) ~host:host1 ~guest:guest1 ~ops:[op1] in
  let* op2 =
    Op.transaction (B b) guest2 fact Tez.zero ~fee:Tez_helpers.one_cent
  in
  let* batch2 = Op.host (B b) ~host:host2 ~guest:guest2 ~ops:[op2] in
  let* operation =
    Op.batch_operations
      ~recompute_counters:true
      ~source:host1
      (B b)
      [batch1; batch2]
  in
  let* (_ : Incremental.t) =
    let expect_failure =
      Error_helpers.expect_inconsistent_sources
        ~loc:__LOC__
        ~first_source:host1
        ~source:host2
    in
    validate_single_operation ~expect_failure (B b) operation
  in
  (* Now signed by host2. *)
  let* operation =
    Op.batch_operations
      ~recompute_counters:true
      ~source:host2
      (B b)
      [batch1; batch2]
  in
  let* (_ : Incremental.t) =
    let expect_failure =
      Error_helpers.expect_inconsistent_sources
        ~loc:__LOC__
        ~first_source:host1
        ~source:host2
    in
    validate_single_operation ~expect_failure (B b) operation
  in
  return_unit

(** Guest operation before host operation

    Tests that a guest operation cannot occur before a host operation.

    Expects: [Inconsistent_sources].
 *)
let test_guest_operation_before_host () =
  let open Lwt_result_syntax in
  let* b, (host, guest) = context_init_2 () in
  let* b, fact = originate_contract ~b host in
  let* op1 =
    Op.transaction (B b) guest fact Tez.zero ~fee:Tez_helpers.one_mutez
  in
  let* op2 =
    Op.transaction (B b) guest fact Tez.zero ~fee:Tez_helpers.one_cent
  in
  let* batch = Op.host (B b) ~host ~guest ~ops:[op2] in
  (* Whole batch is signed by the host *)
  let* operation =
    Op.batch_operations ~recompute_counters:true ~source:host (B b) [op1; batch]
  in
  let* (_ : Incremental.t) =
    let expect_failure =
      Error_helpers.expect_inconsistent_sources
        ~loc:__LOC__
        ~first_source:guest
        ~source:host
    in
    validate_single_operation ~expect_failure (B b) operation
  in
  (* Whole batch is signed by the guest *)
  let* operation =
    Op.batch_operations
      ~recompute_counters:true
      ~source:guest
      (B b)
      [op1; batch]
  in
  let* (_ : Incremental.t) =
    let expect_failure =
      Error_helpers.expect_inconsistent_sources
        ~loc:__LOC__
        ~first_source:guest
        ~source:host
    in
    validate_single_operation ~expect_failure (B b) operation
  in
  return_unit

(** Unexpected guest in hosted guest batch

    Tests that an unexpected guest is not allowed.

    Expects: [Guest_operation_wrong_source].
 *)
let test_unexpected_guest_in_batch () =
  let open Lwt_result_syntax in
  let* b, (host, unexpected_guest, expected_guest) = context_init_3 () in
  let* b, fact = originate_contract ~b host in
  let* op =
    Op.transaction
      (B b)
      unexpected_guest
      fact
      Tez.zero
      ~fee:Tez_helpers.one_mutez
  in
  let* batch = Op.host (B b) ~host ~guest:expected_guest ~ops:[op] in
  let* (_ : Incremental.t) =
    let expect_failure =
      Error_helpers.expect_guest_operation_wrong_source
        ~loc:__LOC__
        ~guest:expected_guest
        ~unexpected_source:unexpected_guest
    in
    validate_single_operation ~expect_failure (B b) batch
  in
  return_unit

(** No sponsor operation in a guest subbatch

    Tests when a sponsor operation is the first or last operation in a guest subbatch.

    Expects: [Guest_operation_wrong_source].
*)
let test_no_sponsor_operation_in_guest_subbatch () =
  let open Lwt_result_syntax in
  let* b, (host, guest) = context_init_2 () in
  let* b, fact = originate_contract ~b host in
  let* op_host = Op.transaction (B b) host fact Tez.zero in
  let* op_guest = Op.transaction (B b) guest fact Tez.zero in
  let* batch = Op.host (B b) ~host ~guest ~ops:[op_host; op_guest] in
  let* batch =
    Op.batch_operations (B b) ~recompute_counters:true ~source:host [batch]
  in
  let* (_ : Incremental.t) =
    let expect_failure =
      Error_helpers.expect_guest_operation_wrong_source
        ~loc:__LOC__
        ~guest
        ~unexpected_source:host
    in
    validate_single_operation ~expect_failure (B b) batch
  in
  let* batch = Op.host (B b) ~host ~guest ~ops:[op_guest; op_host] in
  let* batch =
    Op.batch_operations (B b) ~recompute_counters:true ~source:host [batch]
  in
  let* (_ : Incremental.t) =
    let expect_failure =
      Error_helpers.expect_guest_operation_wrong_source
        ~loc:__LOC__
        ~guest
        ~unexpected_source:host
    in
    validate_single_operation ~expect_failure (B b) batch
  in
  return_unit

(** Counter consistency for sponsor counters *)

(** Wrong counter in hosts operations

    Tests that unexpected host counters make the operation invalid.

    Expects: [Counter_in_the_future, Counter_in_the_past, Inconsistent_counters].
 *)
let test_wrong_counter_in_hosts () =
  let open Lwt_result_syntax in
  let* b, (host, guest, guest') = context_init_3 () in
  let* b, fact = originate_contract ~b host in
  let* host_counter = Context.Contract.counter (B b) host in
  let* guest'_counter = Context.Contract.counter (B b) guest' in
  let* op =
    Op.transaction (B b) guest fact Tez.zero ~fee:Tez_helpers.one_mutez
  in
  let mk_host ~guest ~op counter =
    Op.host (B b) ~counter ~host ~guest ~ops:[op]
  in
  let* single_host_batch_counter_ahead =
    mk_host ~guest ~op (Manager_counter.succ host_counter)
  in
  let*! r = validate_single_operation (B b) single_host_batch_counter_ahead in
  let* () =
    Assert.proto_error ~loc:__LOC__ r (function
        | Contract_storage.Counter_in_the_future _ -> true
        | _ -> false)
  in
  let* single_host_batch_counter_in_the_past =
    mk_host ~guest ~op (Manager_counter.Internal_for_tests.of_int 0)
  in
  let*! r =
    validate_single_operation (B b) single_host_batch_counter_in_the_past
  in
  let* () =
    Assert.proto_error ~loc:__LOC__ r (function
        | Contract_storage.Counter_in_the_past _ -> true
        | _ -> false)
  in
  (* Test an invalid counter on the second host operation *)
  let* op2 =
    Op.transaction
      (B b)
      guest'
      ~counter:(Manager_counter.succ guest'_counter)
      fact
      Tez.zero
      ~fee:Tez_helpers.one_mutez
  in
  let* host1 = mk_host ~guest ~op host_counter in
  let* host2 =
    mk_host ~guest:guest' ~op:op2 Manager_counter.(succ (succ host_counter))
  in
  let* batch = Op.batch_operations (B b) ~source:host [host1; host2] in
  let* (_ : Incremental.t) =
    let expect_failure =
      Error_helpers.expect_inconsistent_counters
        ~loc:__LOC__
        ~source:host
        ~previous_counter:(Manager_counter.succ host_counter)
        ~counter:Manager_counter.(succ (succ (succ host_counter)))
    in
    validate_single_operation ~expect_failure (B b) batch
  in
  return_unit

(** Wrong counter in host operations after sponsor tx

    Expects: [Inconsistent_counters].
 *)
let test_bad_host_counter_after_sponsor_tx () =
  let open Lwt_result_syntax in
  let* b, (host, guest, guest') = context_init_3 () in
  let* b, fact = originate_contract ~b host in
  let* op_host =
    Op.transaction (B b) host fact Tez.zero ~fee:Tez_helpers.one_mutez
  in
  let* op_guest =
    Op.transaction (B b) guest fact Tez.zero ~fee:Tez_helpers.one_mutez
  in
  let bad_counter = Manager_counter.Internal_for_tests.(of_int 1000) in
  let* host1 =
    Op.host (B b) ~counter:bad_counter ~host ~guest ~ops:[op_guest]
  in
  let* op_guest' =
    Op.transaction (B b) guest' fact Tez.zero ~fee:Tez_helpers.one_mutez
  in
  let* host2 =
    Op.host
      (B b)
      ~counter:Manager_counter.(succ bad_counter)
      ~host
      ~guest:guest'
      ~ops:[op_guest']
  in
  let* batched_op =
    Op.batch_operations (B b) ~source:host [op_host; host1; host2]
  in
  let* (_ : Incremental.t) =
    let* host_counter = Context.Contract.counter (B b) host in
    let expect_failure =
      Error_helpers.expect_inconsistent_counters
        ~loc:__LOC__
        ~source:host
        ~previous_counter:(Manager_counter.succ host_counter)
        ~counter:(Manager_counter.succ bad_counter)
    in
    validate_single_operation ~expect_failure (B b) batched_op
  in
  return_unit

(** Counter consistency for guest counters *)

(** Test guest counters for consistency

    Expects: [Inconsistent_counters].
 *)
let test_wrong_counter_in_guest_operations () =
  let open Lwt_result_syntax in
  let* b, (host, guest) = context_init_2 () in
  let* b, fact = originate_contract ~b host in
  let* guest_counter = Context.Contract.counter (B b) guest in
  let* op1 = Op.transaction (B b) guest fact Tez.zero ~fee:Tez.one_cent in
  let* op2 =
    Op.transaction
      ~counter:Manager_counter.(succ (succ guest_counter))
      (B b)
      guest
      fact
      Tez.zero
      ~fee:Tez.one_mutez
  in
  let* batch = Op.host (B b) ~host ~guest ~ops:[op1; op2] in
  let* (_ : Incremental.t) =
    let expect_failure =
      Error_helpers.expect_inconsistent_counters
        ~loc:__LOC__
        ~source:guest
        ~previous_counter:(Manager_counter.succ guest_counter)
        ~counter:Manager_counter.(succ (succ (succ guest_counter)))
    in
    validate_single_operation ~expect_failure (B b) batch
  in
  return_unit

(** Guest revelation *)

(** Incorrect guest reveal in a sponsor

    Tests that a guest reveal in an invalid position fails.

    Expects: [Sponsored_transaction_incorrect_reveal_position].
 *)
let test_incorrect_guest_revelation () =
  let open Lwt_result_syntax in
  let* b, (host, originated_guest) = context_init_2 () in
  let* b, fact = originate_contract ~b host in
  let* b, unrevealed_guest = originate_implicit_unrevealed_account b host in
  let check_incorrect_reveal_position ~loc batch =
    let* (_ : Incremental.t) =
      validate_single_operation
        ~expect_failure:
          (expect_guest_incorrect_reveal_position ~loc ~guest:unrevealed_guest)
        (B b)
        batch
    in
    return_unit
  in
  (* Case 1: Guest reveal is the second guest operation of the first
     and only guest subbatch. *)
  let* guest_account = Account.(find (pkh_of_contract_exn unrevealed_guest)) in
  let* reveal = Op.revelation (B b) guest_account.pk in
  let* op =
    Op.transaction
      (B b)
      unrevealed_guest
      fact
      Tez.zero
      ~fee:Tez_helpers.one_mutez
  in
  let* guest_batch =
    Op.batch_operations
      ~recompute_counters:true
      ~source:unrevealed_guest
      (B b)
      [op; reveal]
  in
  let* batch = Op.host (B b) ~host ~guest:unrevealed_guest ~ops:[guest_batch] in
  let* () = check_incorrect_reveal_position ~loc:__LOC__ batch in
  (* Case 2: Guest reveal is the second guest operation of the second
     guest subbatch. *)
  let* other_guest_op =
    Op.transaction
      (B b)
      originated_guest
      fact
      Tez.zero
      ~fee:Tez_helpers.one_mutez
  in
  let* other_guest_batch =
    Op.host (B b) ~host ~guest:originated_guest ~ops:[other_guest_op]
  in
  let* batch =
    Op.batch_operations
      ~recompute_counters:true
      ~source:host
      (B b)
      [other_guest_batch; batch]
  in
  check_incorrect_reveal_position ~loc:__LOC__ batch

(** Guest contract does not exist (at the beginning of the block)

    Tests when a first guest operation is a Reveal or a Transaction.

    Expects: [Contract_storage.Empty_implicit_contract] if the batch
    reveals the pk,
    [Contract_manager_storage.Missing_manager_contract] otherwise.  *)
let test_guest_not_exist () =
  let open Lwt_result_syntax in
  let* b, host = context_init_1 () in
  let* b, fact = originate_contract ~b host in
  let guest_account = Account.new_account () in
  let guest = Contract.Implicit guest_account.pkh in
  let* op1 = Op.revelation (B b) guest_account.pk in
  let* batch = Op.host (B b) ~host ~guest ~ops:[op1] in
  let*! r = validate_single_operation (B b) batch in
  let* () =
    Assert.proto_error ~loc:__LOC__ r (function
        | Contract_storage.Empty_implicit_contract pkh
          when Signature.Public_key_hash.(guest_account.pkh = pkh) ->
            true
        | _ -> false)
  in
  let* op1 = Op.transaction (B b) guest fact Tez.zero in
  let* batch = Op.host (B b) ~host ~guest ~ops:[op1] in
  let*! r = validate_single_operation (B b) batch in
  Assert.proto_error ~loc:__LOC__ r (function
      | Contract_manager_storage.Missing_manager_contract contract
        when Contract_repr.(contract = Implicit guest_account.pkh) ->
          true
      | _ -> false)

(** Unrevealed existing guest does a sponsored transaction

    Expects: [Contract_manager_storage.Unrevealed_manager_key].
 *)
let test_unrevealed_existing_guest () =
  let open Lwt_result_syntax in
  let* b, host = context_init_1 () in
  let* b, fact = originate_contract ~b host in
  let* b, guest = originate_implicit_unrevealed_account b host in
  let* op1 = Op.transaction (B b) guest fact Tez.zero in
  let* batch = Op.host (B b) ~host ~guest ~ops:[op1] in
  let*! r = validate_single_operation (B b) batch in
  Assert.proto_error ~loc:__LOC__ r (function
      | Contract_manager_storage.Unrevealed_manager_key _ -> true
      | _ -> false)

(** Empty guest batch *)

(** Standalone host operation with no operations from
    either a guest or a sponsor.

    Expects: [Guest_has_no_operations].
*)
let test_empty_guest_batch () =
  let open Lwt_result_syntax in
  let* b, (host, guest) = context_init_2 () in
  let* op = Op.host_op_alone (B b) ~host ~guest in
  let*! r = validate_single_operation (B b) op in
  Assert.proto_error ~loc:__LOC__ r (function
      | Guest_has_no_operations {guest = pkh} ->
          Signature.Public_key_hash.(pkh = Account.pkh_of_contract_exn guest)
      | _ -> false)

(** Standalone host operation with no operations from
    either a guest or a sponsor within a complex batch.

    Expects: [Guest_has_no_operations].
*)
let test_empty_guest_batch_complex_batch () =
  let open Lwt_result_syntax in
  let* b, (host, guest1, guest2, guest3) = context_init_4 () in
  let* b, fact = originate_contract ~b host in
  let* op_host = Op.host_op_alone (B b) ~host ~guest:guest1 in
  let* op2 =
    Op.transaction (B b) guest2 fact Tez.zero ~fee:Tez_helpers.one_mutez
  in
  let* batch2 = Op.host (B b) ~host ~guest:guest2 ~ops:[op2] in
  let* op3 =
    Op.transaction (B b) guest3 fact Tez.zero ~fee:Tez_helpers.one_cent
  in
  let* batch3 = Op.host (B b) ~host ~guest:guest3 ~ops:[op3] in
  (* Case 1: The standalone host operation comes first *)
  let* batch =
    Op.batch_operations
      ~recompute_counters:true
      ~source:host
      (B b)
      [op_host; batch2; batch3]
  in
  let*! r1 = validate_single_operation (B b) batch in
  let* () =
    Assert.proto_error ~loc:__LOC__ r1 (function
        | Guest_has_no_operations {guest = pkh} ->
            Signature.Public_key_hash.(pkh = Account.pkh_of_contract_exn guest1)
        | _ -> false)
  in
  (* Case 2: The standalone host operation comes second *)
  let* batch =
    Op.batch_operations
      ~recompute_counters:true
      ~source:host
      (B b)
      [batch2; op_host; batch3]
  in
  let*! r2 = validate_single_operation (B b) batch in
  let* () =
    Assert.proto_error ~loc:__LOC__ r2 (function
        | Guest_has_no_operations {guest = pkh} ->
            Signature.Public_key_hash.(pkh = Account.pkh_of_contract_exn guest1)
        | _ -> false)
  in
  (* Case 3: The standalone host operation comes last *)
  let* batch =
    Op.batch_operations
      ~recompute_counters:true
      ~source:host
      (B b)
      [batch2; batch3; op_host]
  in
  let*! r3 = validate_single_operation (B b) batch in
  Assert.proto_error ~loc:__LOC__ r3 (function
      | Guest_has_no_operations {guest = pkh} ->
          Signature.Public_key_hash.(pkh = Account.pkh_of_contract_exn guest1)
      | _ -> false)

(** Forbidden guest operations *)

(** Transaction with amount > 0tz

    Expects: [Guest_transaction_non_zero_amount].
 *)
let test_non_zero_guest_transaction () =
  let open Lwt_result_syntax in
  let* b, (host, guest) = context_init_2 () in
  let* b, fact = originate_contract ~b host in
  let* op1 = Op.transaction (B b) guest fact Tez_helpers.one_cent in
  let* batch = Op.host (B b) ~host ~guest ~ops:[op1] in
  let*! r = validate_single_operation (B b) batch in
  Assert.proto_error ~loc:__LOC__ r (function
      | Guest_transaction_non_zero_amount {guest = pkh} ->
          Signature.Public_key_hash.(pkh = Account.pkh_of_contract_exn guest)
      | _ -> false)

(** Contract origination with credit > 0tz

    Expects: [Guest_operation_not_supported].
 *)
let test_origination_with_non_zero_credit () =
  let open Lwt_result_syntax in
  let* b, (host, guest) = context_init_2 () in
  let* op, _contract =
    Op.contract_origination
      (B b)
      guest
      ~script:Op.dummy_script
      ~credit:(Tez_helpers.of_int 15000)
  in
  let* batch = Op.host (B b) ~host ~guest ~ops:[op] in
  let*! r = validate_single_operation (B b) batch in
  Assert.proto_error ~loc:__LOC__ r (function
      | Guest_operation_not_supported {guest = pkh} ->
          Signature.Public_key_hash.(pkh = Account.pkh_of_contract_exn guest)
      | _ -> false)

(** Forbid delegation in a guest subbatch

    Expects: [Guest_operation_not_supported].
 *)
let test_delegation_as_guest_operation () =
  let open Lwt_result_syntax in
  let* b, host = context_init_1 () in
  let* b, guest =
    originate_implicit_unrevealed_account
      ~amount:(Tez_helpers.of_int 1000000)
      b
      host
  in
  let* host_account = Context.Contract.manager (B b) host in
  let* op =
    Op.delegation ~force_reveal:true (B b) guest (Some host_account.pkh)
  in
  let* batch = Op.host (B b) ~host ~guest ~ops:[op] in
  let*! r = validate_single_operation (B b) batch in
  Assert.proto_error ~loc:__LOC__ r (function
      | Guest_operation_not_supported {guest = pkh} ->
          Signature.Public_key_hash.(pkh = Account.pkh_of_contract_exn guest)
      | _ -> false)

(** Forbid staking in a guest subbatch

    Expects: [Guest_transaction_non_zero_amount].
 *)
let test_staking_as_guest_operation () =
  let open Lwt_result_syntax in
  let constants =
    default_constants
    |> Constants_helpers.Set.Adaptive_issuance.force_activation true
  in
  let* b, (host, guest) = context_init_2 ~constants () in
  let* op =
    Adaptive_issuance_helpers.stake (B b) guest (Tez_helpers.of_int 1000000)
  in
  let* batch = Op.host (B b) ~host ~guest ~ops:[op] in
  let*! r = validate_single_operation (B b) batch in
  Assert.proto_error ~loc:__LOC__ r (function
      | Guest_transaction_non_zero_amount {guest = pkh} ->
          Signature.Public_key_hash.(pkh = Account.pkh_of_contract_exn guest)
      | _ -> false)

(** Forbid SC rollup origination in a guest subbatch

    Expects: [Guest_operation_not_supported].
 *)
let test_sc_rollup_origination_as_guest_operation () =
  let open Lwt_result_syntax in
  let constants =
    default_constants
    |> Constants_helpers.Set.sc_rollup
         {default_constants.sc_rollup with arith_pvm_enable = true}
  in
  let* b, (host, guest) = context_init_2 ~constants () in
  let kind = Sc_rollup.Kind.Example_arith in
  let* op, _ = Sc_rollup_helpers.origination_op (B b) guest kind in
  let* batch = Op.host (B b) ~host ~guest ~ops:[op] in
  let*! r = validate_single_operation (B b) batch in
  Assert.proto_error ~loc:__LOC__ r (function
      | Guest_operation_not_supported {guest = pkh} ->
          Signature.Public_key_hash.(pkh = Account.pkh_of_contract_exn guest)
      | _ -> false)

(** Not enough gas for sponsored operations *)

(** Not enough gas for a guest signature check of the guest subbatch

    Expects: [Insufficient_gas_for_manager].
 *)
let test_not_enough_gas_for_guest_signature_check () =
  let open Lwt_result_syntax in
  let* b, (host, guest) = context_init_2 () in
  let* b, fact = originate_contract ~b host in
  let* op1 = Op.transaction (B b) guest fact Tez.zero in
  let* batch = Op.host ~gas_limit:Op.Zero (B b) ~host ~guest ~ops:[op1] in
  let*! r = validate_single_operation (B b) batch in
  Assert.proto_error ~loc:__LOC__ r (function
      | Insufficient_gas_for_manager -> true
      | _ -> false)

(** Not enough gas for a sponsored guest operation

    Expects: [Insufficient_gas_for_manager].
 *)
let test_not_enough_gas_for_guest_operation () =
  let open Lwt_result_syntax in
  let* b, (host, guest) = context_init_2 () in
  let* b, fact = originate_contract ~b host in
  let* op1 = Op.transaction ~gas_limit:Op.Zero (B b) guest fact Tez.zero in
  let* batch = Op.host (B b) ~host ~guest ~ops:[op1] in
  let*! r = validate_single_operation (B b) batch in
  Assert.proto_error ~loc:__LOC__ r (function
      | Insufficient_gas_for_manager -> true
      | _ -> false)

(** Invalid signature *)

(** Invalid sponsor’s signature

    Expects: [Operation.Invalid_signature].
 *)
let test_invalid_sponsor_signature () =
  let open Lwt_result_syntax in
  let* b, (host, guest) = context_init_2 () in
  let* b, fact = originate_contract ~b host in
  let* op1 = Op.transaction (B b) guest fact Tez.zero in
  let* batch = Op.host (B b) ~host ~guest ~ops:[op1] in
  let batch =
    {
      batch with
      protocol_data =
        (let (Operation_data data) = batch.protocol_data in
         Operation_data {data with signature = Some Signature.zero});
    }
  in
  let*! r = validate_single_operation (B b) batch in
  Assert.proto_error ~loc:__LOC__ r (function
      | Operation.Invalid_signature -> true
      | _ -> false)

(** Invalid guest signature

    Tests when a signature is zero and any bad signature.

    Expects: [Guest_invalid_signature].
 *)
let test_invalid_guest_signature () =
  let open Lwt_result_syntax in
  let* b, (host, guest) = context_init_2 () in
  let* b, fact = originate_contract ~b host in
  let* op1 = Op.transaction (B b) guest fact Tez.zero in
  let test ~guest_signature =
    let* batch = Op.host (B b) ~host ~guest ~guest_signature ~ops:[op1] in
    let*! r = validate_single_operation (B b) batch in
    Assert.proto_error ~loc:__LOC__ r (function
        | Guest_invalid_signature {guest = pkh} ->
            Signature.Public_key_hash.(pkh = Account.pkh_of_contract_exn guest)
        | _ -> false)
  in
  let* () = test ~guest_signature:Signature.zero in
  let* guest_account = Context.Contract.manager (B b) guest in
  test
    ~guest_signature:
      (Signature.sign guest_account.sk (Bytes.unsafe_of_string "123"))

(** Invalid guest signature

    Tests when a guest signs only a prefix of the guest batch.

    Expects: [Guest_invalid_signature].
 *)
let test_invalid_guest_signature_prefix () =
  let open Lwt_result_syntax in
  let* b, (host, guest) = context_init_2 () in
  let* b, fact = originate_contract ~b host in
  let* guest_counter = Context.Contract.counter (B b) guest in
  let* host_counter = Context.Contract.counter (B b) guest in
  let* op1 =
    Op.transaction (B b) guest fact Tez.zero ~fee:Tez_helpers.one_mutez
  in
  let* op2 =
    Op.transaction
      ~counter:Manager_counter.(succ guest_counter)
      (B b)
      guest
      fact
      Tez.zero
      ~fee:Tez_helpers.one_cent
  in
  let* batch = Op.host (B b) ~host ~guest ~ops:[op1; op2] in
  let* op3 =
    Op.transaction
      ~counter:Manager_counter.(succ (succ host_counter))
      (B b)
      guest
      fact
      Tez.zero
      ~fee:Tez_helpers.one_mutez
  in
  let* operation =
    Op.batch_operations
      ~recompute_counters:false
      ~source:host
      (B b)
      [batch; op3]
  in
  let*! r = validate_single_operation (B b) operation in
  Assert.proto_error ~loc:__LOC__ r (function
      | Guest_invalid_signature {guest = pkh} ->
          Signature.Public_key_hash.(pkh = Account.pkh_of_contract_exn guest)
      | _ -> false)

(** Inject a guest batch without sponsoring it

    Expects: [Operation.Invalid_signature] or [TBD].
    Note: with the new semantics, the test will fail with
    the wrong watermark error.
 *)
let test_guest_batch_injection () =
  let open Lwt_result_syntax in
  let* b, (host, guest) = context_init_2 () in
  let* b, fact = originate_contract ~b host in
  let* op1 = Op.transaction (B b) guest fact Tez.zero in
  let* batch = Op.host (B b) ~host ~guest ~ops:[op1] in
  let guest_signature =
    match batch.protocol_data with
    | Operation_data
        {
          contents =
            Cons
              (Manager_operation {operation = Host {guest_signature; _}; _}, _);
          _;
        } ->
        guest_signature
    | _ -> assert false
  in
  let (Contents_list op1_contents) =
    match op1.protocol_data with
    | Operation_data {contents; _} -> Contents_list contents
  in
  let op1_with_guest_signature =
    {
      shell = op1.shell;
      protocol_data =
        Operation_data
          {contents = op1_contents; signature = Some guest_signature};
    }
  in
  let*! r = validate_single_operation (B b) op1_with_guest_signature in
  Assert.proto_error ~loc:__LOC__ r (function
      | Operation.Invalid_signature -> true
      | _ -> false)

(** Sponsor balance is too low *)

(** Sponsor cannot pay fees for its own operation

    Expects: [Contract_storage.Balance_too_low].
 *)
let test_sponsor_cannot_pay_fees_for_own_op () =
  let open Lwt_result_syntax in
  let* b, (host, guest) = context_init_2 () in
  let* b, fact = originate_contract ~b host in
  let* host_balance = Context.Contract.balance (B b) host in
  let* host_op =
    Op.transaction
      ~fee:Tez_helpers.(host_balance +! one)
      (B b)
      host
      fact
      Tez.one
  in
  let* op1 =
    Op.transaction ~fee:(Tez_helpers.of_int 10) (B b) guest fact Tez.zero
  in
  let* batch = Op.host (B b) ~host ~guest ~ops:[op1] in
  let* operation =
    Op.batch_operations
      ~recompute_counters:true
      ~source:host
      (B b)
      [host_op; batch]
  in
  let*! r = validate_single_operation (B b) operation in
  Assert.proto_error ~loc:__LOC__ r (function
      | Contract_storage.Balance_too_low _ -> true
      | _ -> false)

(** Sponsor cannot pay fees for its guest operation

    Expects: [Contract_storage.Balance_too_low].
 *)
let test_sponsor_cannot_pay_fees_for_guest_op () =
  let open Lwt_result_syntax in
  let* b, (host, guest) = context_init_2 () in
  let* b, fact = originate_contract ~b host in
  let* host_balance = Context.Contract.balance (B b) host in
  let* host_op =
    Op.transaction ~fee:(Tez_helpers.of_int 10) (B b) host fact Tez.one
  in
  let* op1 =
    Op.transaction
      ~fee:Tez_helpers.(host_balance +! one)
      (B b)
      guest
      fact
      Tez.zero
  in
  let* batch = Op.host (B b) ~host ~guest ~ops:[op1] in
  let* operation =
    Op.batch_operations
      ~recompute_counters:true
      ~source:host
      (B b)
      [host_op; batch]
  in
  let*! r = validate_single_operation (B b) operation in
  Assert.proto_error ~loc:__LOC__ r (function
      | Contract_storage.Balance_too_low _ -> true
      | _ -> false)

(** 1M restriction *)

type batch_elt = Elt : 'kind Kind.manager contents -> batch_elt

let to_contents_list ops =
  let rec to_contents_list :
      type kind.
      batch_elt list -> kind Kind.manager contents_list -> batch_elt list =
   fun acc -> function
    | Single contents -> List.rev (Elt contents :: acc)
    | Cons (contents, tail) -> to_contents_list (Elt contents :: acc) tail
  in
  to_contents_list [] ops

let pp_kind : type kind. Format.formatter -> kind manager_operation -> unit =
 fun fmt -> function
  | Reveal _ -> Format.fprintf fmt "transaction"
  | Transaction _ -> Format.fprintf fmt "transaction"
  | Host {guest; _} ->
      Format.fprintf fmt "host{guest=%a}" Signature.Public_key_hash.pp guest
  | _ -> Format.fprintf fmt "<other>"

let pp_elt fmt (Elt (Manager_operation {source; counter; operation; _})) =
  Format.fprintf
    fmt
    "source=%a; counter=%a; kind=%a"
    Signature.Public_key_hash.pp
    source
    Manager_counter.pp
    counter
    pp_kind
    operation

let pp_contents_list fmt contents_list =
  Format.pp_print_list
    ~pp_sep:(fun fmt () -> Format.fprintf fmt "@,")
    pp_elt
    fmt
    (to_contents_list contents_list)

let _pp_operation fmt (op : _ operation) =
  Format.pp_print_list
    ~pp_sep:(fun fmt () -> Format.fprintf fmt "@,")
    pp_elt
    fmt
    (to_contents_list op.protocol_data.contents)

let pp_any_contents_list :
    type kind. Format.formatter -> kind contents_list -> unit =
 fun fmt contents_list ->
  match contents_list with
  | Single (Manager_operation _) -> pp_contents_list fmt contents_list
  | Cons (_, _) -> pp_contents_list fmt contents_list
  | _ -> Format.pp_print_string fmt "<non-manager op>"

let pp_packed_operation fmt op =
  let (Operation_data protocol_data) = op.protocol_data in
  pp_any_contents_list fmt protocol_data.contents

let _ = pp_packed_operation

(** Sponsored and standalone operations from the same sponsor in a block

    Expects: [Manager_restriction].
 *)
let test_few_operations_from_sponsor () =
  let open Lwt_result_syntax in
  let* b, (host, guest, another_contract) = context_init_3 () in
  let* b, fact = originate_contract ~b host in
  let* host_op = Op.transaction (B b) host fact Tez.zero in
  let* op1 = Op.transaction (B b) guest fact Tez.zero in
  let* batch = Op.host (B b) ~host ~guest ~ops:[op1] in
  let* op2 =
    Op.transaction (B b) another_contract host (Tez_helpers.of_int 100)
  in
  Log.report "%a" pp_operation batch ;
  Log.report "%a" pp_packed_operation batch ;
  let*! r = validate_operations (B b) [host_op; op2; batch] in
  let host_pkh = Account.pkh_of_contract_exn host in
  let* () =
    Assert.proto_error ~loc:__LOC__ r (function
        | Manager_restriction {source; _}
          when Signature.Public_key_hash.(source = host_pkh) ->
            true
        | _ -> false)
  in
  let*! r = validate_operations (B b) [batch; op2; host_op] in
  Assert.proto_error ~loc:__LOC__ r (function
      | Manager_restriction {source; _}
        when Signature.Public_key_hash.(source = host_pkh) ->
          true
      | _ -> false)

(** Two sponsored operations from the same sponsor in a block

    Expects: [Manager_restriction].
 *)
let test_few_host_operations_from_sponsor () =
  let open Lwt_result_syntax in
  let* b, (host, guest1, guest2) = context_init_3 () in
  let* b, fact = originate_contract ~b host in
  let* op1 = Op.transaction (B b) guest1 fact Tez.zero in
  let* batch1 = Op.host (B b) ~host ~guest:guest1 ~ops:[op1] in
  let* op2 = Op.transaction (B b) guest2 fact Tez.zero in
  let* batch2 = Op.host (B b) ~host ~guest:guest2 ~ops:[op2] in
  let*! r = validate_operations (B b) [batch1; batch2] in
  let host_pkh = Account.pkh_of_contract_exn host in
  Log.report "%a" pp_operation batch1 ;
  Log.report "%a" pp_packed_operation batch1 ;
  Assert.proto_error ~loc:__LOC__ r (function
      | Manager_restriction {source; _}
        when Signature.Public_key_hash.(source = host_pkh) ->
          true
      | _ -> false)

let tests =
  let open Tztest in
  List.map
    (fun (s, f) -> tztest s `Quick f)
    [
      ( "Check feature flag is disabled (Host operation alone)",
        test_disable_feature_flag );
      ( "Check feature flag is disabled (simple valid batch)",
        test_disable_feature_flag_simple_batch );
      ( "Check feature flag is disabled (complex valid batch)",
        test_disable_feature_flag_complex_batch );
      ("Validation KO: guest equal sponsor", test_guest_equal_sponsor);
      ("Validation KO: same guest twice", test_same_guest_twice);
      ("Validation KO: test wrong source for host", test_wrong_source_for_host);
      ( "Validation KO: test guest operation before host",
        test_guest_operation_before_host );
      ( "Validation KO: test unexpected guest in batch",
        test_unexpected_guest_in_batch );
      ( "Validation KO: no sponsor operation in guest subbatch",
        test_no_sponsor_operation_in_guest_subbatch );
      ("Validation KO: wrong counter in hosts", test_wrong_counter_in_hosts);
      ( "Validation KO: bad host counter after sponsor tx",
        test_bad_host_counter_after_sponsor_tx );
      ( "Validation KO: wrong counter in guest operations",
        test_wrong_counter_in_guest_operations );
      ( "Validation KO: incorrect guest revelation",
        test_incorrect_guest_revelation );
      ("Validation KO: guest does not exist", test_guest_not_exist);
      ( "Validation KO: unrevealed existing guest transaction",
        test_unrevealed_existing_guest );
      ( "Validation KO: empty guest batch (Host operation alone)",
        test_empty_guest_batch );
      ( "Validation KO: empty guest batch (Host operation alone) within a \
         complex batch",
        test_empty_guest_batch_complex_batch );
      ( "Validation KO: with non-zero guest transaction",
        test_non_zero_guest_transaction );
      ( "Validation KO: origination with non-zero credit",
        test_origination_with_non_zero_credit );
      ( "Validation KO: delegation as a guest operation",
        test_delegation_as_guest_operation );
      ( "Validation KO: staking as a guest operation",
        test_staking_as_guest_operation );
      ( "Validation KO: sc rollup origination as a guest operation",
        test_sc_rollup_origination_as_guest_operation );
      ( "Validation KO: not enough gas for guest signature check",
        test_not_enough_gas_for_guest_signature_check );
      ( "Validation KO: not enough gas for guest operation",
        test_not_enough_gas_for_guest_operation );
      ( "Validation KO: invalid sponsor signature",
        test_invalid_sponsor_signature );
      ("Validation KO: invalid guest signature", test_invalid_guest_signature);
      ( "Validation KO: invalid guest signature (prefix)",
        test_invalid_guest_signature_prefix );
      ("Validation KO: guest batch direct injection", test_guest_batch_injection);
      ( "Validation KO: sponsor cannot pay fees for its own operation",
        test_sponsor_cannot_pay_fees_for_own_op );
      ( "Validation KO: sponsor cannot pay fees for its guest operation",
        test_sponsor_cannot_pay_fees_for_guest_op );
      ( "Validation KO: few operations from the sponsor (1M)",
        test_few_operations_from_sponsor );
      ( "Validation KO: few host operations from the sponsor (1M)",
        test_few_host_operations_from_sponsor );
    ]

let () =
  Alcotest_lwt.run ~__FILE__ Protocol.name [("Host operation", tests)]
  |> Lwt_main.run
