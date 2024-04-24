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

(** Testing
    -------
    Component:    Host operation
    Invocation:   dune exec src/proto_alpha/lib_protocol/test/integration/operations/main.exe \
                   -- --file test_host_operation.ml
    Subject:      Test the host manager operation.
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

let validate_single_operation c op =
  let open Lwt_result_syntax in
  let* inc =
    match c with
    | Context.B b -> Incremental.begin_construction b
    | I i -> return i
  in
  Incremental.validate_operation inc op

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

(** Creates a standalone [Host] operation (with no guest operations):
    {
    Hosted by [host]
    }
*)
let host_with_no_guest_operations ?counter ?fee ?gas_limit ?storage_limit ctxt
    ~(host : Contract.t) ~(guest : Contract.t) =
  let open Lwt_result_syntax in
  let* host_account = Context.Contract.manager ctxt host in
  let* guest_account = Context.Contract.manager ctxt guest in
  (* The validate couldn't recreate a value corresponding to the
     signature, so we don't even try to correctly sign a faulty
     operation: we use Signature.zero *)
  let* unsigned_host =
    Op.manager_operation
      ~force_reveal:false
      ?counter
      ?fee
      ?gas_limit
      ?storage_limit
      ~source:host
      ctxt
      (Host {guest = guest_account.pkh; guest_signature = Signature.zero})
  in
  return @@ Op.sign host_account.sk (Context.branch ctxt) unsigned_host

(** Injects empty batch :
    {
    Hosted by [host]
    }

    Expects: [Validate_errors.Manager.Sponsored_transaction_feature_disabled].
    Note: this test would NOT be valid if the feature flag is enabled.
 *)
let test_disable_feature_flag_simple () =
  let open Lwt_result_syntax in
  let* b, (host, guest) =
    Context.init2 ~consensus_threshold:0 ~sponsored_operations_enable:false ()
  in
  let* op = host_with_no_guest_operations (B b) ~host ~guest in
  let*! b = Block.bake ~operation:op b in
  Assert.proto_error ~loc:__LOC__ b (function
      | Validate_errors.Manager.Sponsored_transaction_feature_disabled -> true
      | _ -> false)

(** Injects one [batch] :
    {
    Hosted by [host]
      {
        [guest] calls [Op.dummy_script]
      }
    }

    Expects: [Validate_errors.Manager.Sponsored_transaction_feature_disabled].
    Note: this test would be valid if the feature flag is enabled.
 *)
let test_disable_feature_flag () =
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
      | Validate_errors.Manager.Sponsored_transaction_feature_disabled -> true
      | _ -> false)

(** Validation KO: Source consistency *)

(** Guest = Sponsor

    Test that a sponsor cannot be a guest.

    Expects: [TBD].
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
  let*! r = Block.bake ~operation:batch b in
  Assert.proto_error ~loc:__LOC__ r (function
      | Sponsored_guest_is_sponsor pkh ->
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
      | Sponsored_transaction_source_hosted_twice pkh
        when Signature.Public_key_hash.(pkh = guest_pkh) ->
          true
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
  let*! r = validate_single_operation (B b) operation in
  let* () =
    Assert.proto_error ~loc:__LOC__ r (function
        | Inconsistent_sources -> true
        | _ -> false)
  in
  (* Now the other way around.. *)
  let* operation =
    Op.batch_operations
      ~recompute_counters:true
      ~source:host2
      (B b)
      [batch1; batch2]
  in
  let*! r = validate_single_operation (B b) operation in
  Assert.proto_error ~loc:__LOC__ r (function
      | Inconsistent_sources -> true
      | _ -> false)

(** Guest operation before host operation

    Tests that a guest operation cannot occur before a host operation.

    Expects: [TBD].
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
  (* Guest signature *)
  let* operation =
    Op.batch_operations
      ~recompute_counters:true
      ~source:guest
      (B b)
      [op1; batch]
  in
  let*! r = validate_single_operation (B b) operation in
  let* () =
    Assert.proto_error ~loc:__LOC__ r (function
        | Inconsistent_sources (* ? *) -> true
        | _ -> false)
  in
  (* Host signature *)
  let* operation =
    Op.batch_operations ~recompute_counters:true ~source:host (B b) [op1; batch]
  in
  let*! r = validate_single_operation (B b) operation in
  Assert.proto_error ~loc:__LOC__ r (function
      | Inconsistent_sources (* ? *) -> true
      | _ -> false)

(** Unexpected guest in hosted guest batch

    Tests that an unexpected guest is not allowed.

    Expects: [Sponsored_transaction_attempting_to_sponsor_non_hosted_source].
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
  let*! r = validate_single_operation (B b) batch in
  let unexpected_guest_pkh = Account.pkh_of_contract_exn unexpected_guest in
  let* () =
    Assert.proto_error ~loc:__LOC__ r (function
        | Sponsored_transaction_attempting_to_sponsor_non_hosted_source pkh
          when Signature.Public_key_hash.(pkh = unexpected_guest_pkh) ->
            true
        | _ -> false)
  in
  return_unit

(** No sponsor operation in a guest subbatch

    Tests when a sponsor operation is the first or last operation in a guest subbatch.

    Expects: [TBD].
    Note: the test will fail with the new semantics.
*)
let test_no_sponsor_operation_in_guest_subbatch () =
  let open Lwt_result_syntax in
  let* b, (host, guest) = context_init_2 () in
  let* b, fact = originate_contract ~b host in
  let* op_host = Op.transaction (B b) host fact Tez.zero in
  let* op_guest = Op.transaction (B b) guest fact Tez.zero in
  let* batch = Op.host (B b) ~host ~guest ~ops:[op_host; op_guest] in
  (* We should recompute the counters as well.. *)
  (*   let* batch = *)
  (*     Op.batch_operations (B b) ~recompute_counters:true ~source:host [batch] *)
  (*   in *)
  let*! r = validate_single_operation (B b) batch in
  let host_pkh = Account.pkh_of_contract_exn host in
  let* () =
    Assert.proto_error ~loc:__LOC__ r (function
        | Sponsored_transaction_attempting_to_sponsor_non_hosted_source pkh ->
            Signature.Public_key_hash.(pkh = host_pkh)
        | _ -> false)
  in
  let* batch = Op.host (B b) ~host ~guest ~ops:[op_guest; op_host] in
  let* batch =
    Op.batch_operations (B b) ~recompute_counters:true ~source:host [batch]
  in
  let*! r = validate_single_operation (B b) batch in
  Assert.proto_error ~loc:__LOC__ r (function
      | Sponsored_transaction_attempting_to_sponsor_non_hosted_source pkh ->
          Signature.Public_key_hash.(pkh = host_pkh)
      | _ -> false)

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
  let*! r = validate_single_operation (B b) batch in
  let* () =
    Assert.proto_error ~loc:__LOC__ r (function
        | Validate_errors.Manager.Inconsistent_counters -> true
        | _ -> false)
  in
  return_unit

(** Wrong counter in a sponsor's operation within a hosted batch

    Tests that a sponsor's operation within a hosted content with a
    bad counter fails.

    Expects: [Inconsistent_counters].
 *)
let test_wrong_sponsor_counter_after_host_operation () =
  let open Lwt_result_syntax in
  let* b, (host, guest) = context_init_2 () in
  let* b, fact = originate_contract ~b host in
  let* host_counter = Context.Contract.counter (B b) host in
  let* op =
    Op.transaction
      (B b)
      host
      ~counter:Manager_counter.(succ (succ host_counter))
      fact
      Tez.zero
      ~fee:Tez_helpers.one_mutez
  in
  let* op2 =
    Op.transaction (B b) guest fact Tez.zero ~fee:Tez_helpers.one_mutez
  in
  let* batch = Op.host (B b) ~host ~guest ~ops:[op; op2] in
  let*! r = validate_single_operation (B b) batch in
  let* () =
    Assert.proto_error ~loc:__LOC__ r (function
        (* | Validate_errors.Manager.Inconsistent_counters -> true *)
        (* TODO: this is normal with simplified semantics *)
        | Sponsored_transaction_attempting_to_sponsor_non_hosted_source pkh ->
            Signature.Public_key_hash.(pkh = Account.pkh_of_contract_exn host)
        | _ -> false)
  in
  return_unit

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
  let*! r = validate_single_operation (B b) batched_op in
  let* () =
    Assert.proto_error ~loc:__LOC__ r (function
        (* TODO: specific error for guest counters, and/or add source
           to Inconsistent_counters? *)
        | Inconsistent_counters -> true
        | _ -> false)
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
  let* guest_account = Account.(find (pkh_of_contract_exn unrevealed_guest)) in
  (* Case 1: guest reveal is the second guest' operation of the first batch *)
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
  let*! r = validate_single_operation (B b) batch in
  let* () =
    Assert.proto_error ~loc:__LOC__ r (function
        | Validate_errors.Manager
          .Sponsored_transaction_incorrect_reveal_position pkh
          when Signature.Public_key_hash.(guest_account.pkh = pkh) ->
            true
        | _ -> false)
  in
  (* Case 2: internal sponsor operation in guest batch before
     reveal *)
  let* op_sponsor =
    Op.transaction (B b) host fact Tez.zero ~fee:Tez_helpers.one_mutez
  in
  let* batch =
    Op.host (B b) ~host ~guest:unrevealed_guest ~ops:[op_sponsor; guest_batch]
  in
  let* batch =
    Op.batch_operations (B b) ~recompute_counters:true ~source:host [batch]
  in
  let*! r = validate_single_operation (B b) batch in
  let* () =
    Assert.proto_error ~loc:__LOC__ r (function
        (* | Validate_errors.Manager *)
        (*   .Sponsored_transaction_incorrect_reveal_position pkh *)
        (*   when Signature.Public_key_hash.(guest_account.pkh = pkh) -> *)
        (*     true *)
        (* TODO: this is normal with simplified semantics *)
        | Sponsored_transaction_attempting_to_sponsor_non_hosted_source pkh ->
            Signature.Public_key_hash.(pkh = Account.pkh_of_contract_exn host)
        | _ -> false)
  in
  (* Case 3: internal sponsor operation guest batch between tx &
     reveal *)
  let* guest_batch =
    Op.batch_operations ~source:unrevealed_guest (B b) [op; op_sponsor; reveal]
  in
  let* batch = Op.host (B b) ~host ~guest:unrevealed_guest ~ops:[guest_batch] in
  let* batch =
    Op.batch_operations (B b) ~recompute_counters:true ~source:host [batch]
  in
  let*! r = validate_single_operation (B b) batch in
  let* () =
    Assert.proto_error ~loc:__LOC__ r (function
        (* | Validate_errors.Manager *)
        (*   .Sponsored_transaction_incorrect_reveal_position pkh *)
        (*   when Signature.Public_key_hash.(guest_account.pkh = pkh) -> *)
        (*     true *)
        (* TODO: this is normal with simplified semantics *)
        | Sponsored_transaction_attempting_to_sponsor_non_hosted_source pkh ->
            Signature.Public_key_hash.(pkh = Account.pkh_of_contract_exn host)
        | _ -> false)
  in
  (* Case 4: guest revelation is in a second host batch *)
  let* originated_guest_batch =
    Op.transaction
      (B b)
      originated_guest
      fact
      Tez.zero
      ~fee:Tez_helpers.one_mutez
  in
  let* host1_batch =
    Op.host (B b) ~host ~guest:originated_guest ~ops:[originated_guest_batch]
  in
  let* unrevealed_guest_batch =
    Op.batch_operations
      ~recompute_counters:true
      ~source:unrevealed_guest
      (B b)
      [op; reveal]
  in
  let* host2_batch =
    Op.host (B b) ~host ~guest:unrevealed_guest ~ops:[unrevealed_guest_batch]
  in
  let* batch =
    Op.batch_operations
      ~recompute_counters:true
      ~source:host
      (B b)
      [host1_batch; host2_batch]
  in
  let*! r = validate_single_operation (B b) batch in
  let* () =
    Assert.proto_error ~loc:__LOC__ r (function
        | Validate_errors.Manager
          .Sponsored_transaction_incorrect_reveal_position pkh
          when Signature.Public_key_hash.(guest_account.pkh = pkh) ->
            true
        | _ -> false)
  in
  return_unit

(** Empty guest batch *)

(** Standalone host operation with no operations from
    either a guest or a sponsor.

    Expects: [Sponsored_transaction_hosted_zero_operations].
*)
let test_host_with_no_guest_or_sponsor_operations () =
  let open Lwt_result_syntax in
  let* b, (host, guest) = context_init_2 () in
  let* op = host_with_no_guest_operations (B b) ~host ~guest in
  let*! r = validate_single_operation (B b) op in
  Assert.proto_error ~loc:__LOC__ r (function
      | Sponsored_transaction_hosted_zero_operations -> true
      | _ -> false)

let pp_manager_kind fmt (type kind) (op : kind manager_operation) =
  match op with
  | Reveal _ -> Format.fprintf fmt "reveal"
  | Transaction {amount; _} ->
      Format.fprintf fmt "transaction{amount=%a}" Tez.pp amount
  | Host {guest; _} ->
      Format.fprintf fmt "host{guest=%a}" Signature.Public_key_hash.pp guest
  | _ -> Format.fprintf fmt "other"

let pp_manager_content fmt (Manager_operation {source; counter; operation; _}) =
  Format.fprintf
    fmt
    "source=%a; counter=%a; kind=%a@."
    Signature.Public_key_hash.pp
    source
    Manager_counter.pp
    counter
    pp_manager_kind
    operation

let rec log_contents : type kind. kind contents_list -> unit = function
  | Single (Manager_operation _ as op) -> Log.report "%a" pp_manager_content op
  | Cons ((Manager_operation _ as op), tail) ->
      Log.report "%a" pp_manager_content op ;
      log_contents tail
  | Single _ -> Log.report "not a manager operation"

let log_batch batch =
  let (Operation_data protocol_data) = batch.protocol_data in
  log_contents protocol_data.contents

(** Host operation with no operations from a guest
    but with operations from a sponsor.

    Expects: [TBD].
*)
let test_host_with_no_guest_operations_simple_batch () =
  let open Lwt_result_syntax in
  let* b, (host, guest) = context_init_2 () in
  let* b, fact = originate_contract ~b host in
  let* op1 =
    Op.transaction (B b) host fact Tez.zero ~fee:Tez_helpers.one_mutez
  in
  let* batch = Op.host (B b) ~host ~guest ~ops:[op1] in
  let* batch =
    Op.batch_operations ~recompute_counters:true ~source:host (B b) [batch]
  in
  log_batch batch ;
  let*! r = validate_single_operation (B b) batch in
  Assert.proto_error ~loc:__LOC__ r (function
      (* TODO: this is normal with simplified semantics *)
      | Sponsored_transaction_attempting_to_sponsor_non_hosted_source pkh ->
          Signature.Public_key_hash.(pkh = Account.pkh_of_contract_exn host)
      | _ -> false)

(** Host operation with no operations from a guest
    but with operations from a sponsor within a complex batch.

    Expects: [TBD].
*)
let test_host_with_no_guest_operations_complex_batch () =
  let open Lwt_result_syntax in
  let* b, (host, guest1, guest2) = context_init_3 () in
  let* b, fact = originate_contract ~b host in
  let* op1 =
    Op.transaction (B b) host fact Tez.zero ~fee:Tez_helpers.one_mutez
  in
  let* batch1 = Op.host (B b) ~host ~guest:guest1 ~ops:[op1] in
  let* op2 =
    Op.transaction (B b) guest2 fact Tez.zero ~fee:Tez_helpers.one_mutez
  in
  let* batch2 = Op.host (B b) ~host ~guest:guest2 ~ops:[op2] in
  let* batch =
    Op.batch_operations
      ~recompute_counters:true
      ~source:host
      (B b)
      [batch1; batch2]
  in
  let*! r = validate_single_operation (B b) batch in
  let* () =
    Assert.proto_error ~loc:__LOC__ r (function
        (* TODO: this is normal with simplified semantics *)
        | Sponsored_transaction_attempting_to_sponsor_non_hosted_source pkh ->
            Signature.Public_key_hash.(pkh = Account.pkh_of_contract_exn host)
        | _ -> false)
  in
  (* The other way around *)
  let* batch =
    Op.batch_operations
      ~recompute_counters:true
      ~source:host
      (B b)
      [batch2; batch1]
  in
  let*! r = validate_single_operation (B b) batch in
  Assert.proto_error ~loc:__LOC__ r (function
      (* TODO: this is normal with simplified semantics *)
      | Sponsored_transaction_attempting_to_sponsor_non_hosted_source pkh ->
          Signature.Public_key_hash.(pkh = Account.pkh_of_contract_exn host)
      | _ -> false)

(** Standalone host operation with no operations from
    either a guest or a sponsor within a complex batch.

    Expects: [Sponsored_invalid_guest_signature], [TBD].
*)
let test_host_with_no_guest_or_sponsor_operations_complex_batch () =
  let open Lwt_result_syntax in
  let* b, (host, guest1, guest2, guest3) = context_init_4 () in
  let* b, fact = originate_contract ~b host in
  let* op_host = host_with_no_guest_operations (B b) ~host ~guest:guest1 in
  let* op2 =
    Op.transaction (B b) guest2 fact Tez.zero ~fee:Tez_helpers.one_mutez
  in
  let* batch2 = Op.host (B b) ~host ~guest:guest2 ~ops:[op2] in
  let* op3 =
    Op.transaction (B b) guest3 fact Tez.zero ~fee:Tez_helpers.one_cent
  in
  let* batch3 = Op.host (B b) ~host ~guest:guest3 ~ops:[op3] in
  (* The standalone host operation comes first *)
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
        | Sponsored_transaction_hosted_zero_operations -> true
        | _ -> false)
  in
  (* The standalone host operation comes second *)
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
        | Sponsored_transaction_hosted_zero_operations -> true
        | _ -> false)
  in
  (* The standalone host operation comes last *)
  let* batch =
    Op.batch_operations
      ~recompute_counters:true
      ~source:host
      (B b)
      [batch2; batch3; op_host]
  in
  let*! r3 = validate_single_operation (B b) batch in
  Assert.proto_error ~loc:__LOC__ r3 (function
      | Sponsored_transaction_hosted_zero_operations -> true
      | _ -> false)

(* Forbidden guest operations *)
(* Transaction with amount > 0tz *)
let test_non_zero_guest_transaction () =
  let open Lwt_result_syntax in
  let* b, (host, guest) = context_init_2 () in
  let* b, fact = originate_contract ~b host in
  let* op1 = Op.transaction (B b) guest fact Tez_helpers.one_cent in
  let* batch = Op.host (B b) ~host ~guest ~ops:[op1] in
  let*! r = validate_single_operation (B b) batch in
  Assert.proto_error ~loc:__LOC__ r (function
      | Validate_errors.Manager.Sponsored_transaction_amount_more_than_zero ->
          true
      | _ -> false)

(** Not enough gas for sponsored operations *)

(** Not enough gas for a guest signature check of the guest subbatch

    Expects: [Insufficient_gas_for_manager] *)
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

    Expects: [Insufficient_gas_for_manager] *)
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

(** Not enough gas for a sponsor operation in a guest subbatch

    Expects: [Insufficient_gas_for_manager] *)
let test_not_enough_gas_for_sponsor_operation_in_batch () =
  let open Lwt_result_syntax in
  let* b, (host, guest) = context_init_2 () in
  let* b, fact = originate_contract ~b host in
  let* op1 = Op.transaction (B b) guest fact Tez.zero in
  let* op2 = Op.transaction ~gas_limit:Op.Zero (B b) host fact Tez.zero in
  let* batch = Op.host (B b) ~host ~guest ~ops:[op1; op2] in
  let* batch =
    Op.batch_operations ~recompute_counters:true (B b) ~source:host [batch]
  in
  let*! r = validate_single_operation (B b) batch in
  Assert.proto_error ~loc:__LOC__ r (function
      (* | Insufficient_gas_for_manager -> true *)
      (* TODO: this is normal with simplified semantics *)
      | Sponsored_transaction_attempting_to_sponsor_non_hosted_source pkh ->
          Signature.Public_key_hash.(pkh = Account.pkh_of_contract_exn host)
      | _ -> false)

(** Invalid signature *)

(** Invalid sponsor’s signature

    Expects: [Operation.Invalid_signature] *)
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

    Expects: [Sponsored_invalid_guest_signature] *)
let test_invalid_guest_signature () =
  let open Lwt_result_syntax in
  let* b, (host, guest) = context_init_2 () in
  let* b, fact = originate_contract ~b host in
  let* op1 = Op.transaction (B b) guest fact Tez.zero in
  let* guest_account = Context.Contract.manager (B b) guest in
  let* host_account = Context.Contract.manager (B b) host in
  let f guest_signature =
    let* unsigned_host =
      Op.manager_operation
        ~source:host
        (B b)
        (Host {guest = guest_account.pkh; guest_signature})
    in
    let {protocol_data = Operation_data {contents; _}; _} = op1 in
    let*? contents =
      let host = Operation.to_list unsigned_host in
      let contents = Operation.to_list (Contents_list contents) in
      Environment.wrap_tzresult @@ Operation.of_list (host @ contents)
    in
    let op = Op.sign host_account.sk (Context.branch (B b)) contents in

    let*! r = validate_single_operation (B b) op in
    Assert.proto_error ~loc:__LOC__ r (function
        | Sponsored_invalid_guest_signature -> true
        | _ -> false)
  in
  let* () = f Signature.zero in
  f @@ Signature.sign guest_account.sk (Bytes.unsafe_of_string "123")

(** Invalid guest signature

    Tests when a guest signs only a prefix of the guest batch.

    Expects: [Sponsored_invalid_guest_signature] *)
let test_invalid_guest_signature_with_last_sponsor_op () =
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
      host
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
      (* | Sponsored_invalid_guest_signature -> true *)
      (* TODO: this is normal with simplified semantics *)
      | Sponsored_transaction_attempting_to_sponsor_non_hosted_source pkh ->
          Signature.Public_key_hash.(pkh = Account.pkh_of_contract_exn host)
      | _ -> false)

(** Guest contract does not exist (at the beginning of the block)

    Tests when a first guest operation is a Reveal or a Transaction.

    Expects: [Contract_storage.Empty_implicit_contract] *)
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
        | Contract_storage.Empty_implicit_contract _ -> true
        | _ -> false)
  in
  let* op1 = Op.transaction (B b) guest fact Tez.zero in
  let* batch = Op.host (B b) ~host ~guest ~ops:[op1] in
  let*! r = validate_single_operation (B b) batch in
  Assert.proto_error ~loc:__LOC__ r (function
      | Contract_storage.Empty_implicit_contract _ -> true
      | _ -> false)

(* Unrevealed existing guest does the transaction *)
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

(* Try to inject guest batch directly with its signature (without sponsoring it)  *)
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
  let*! _r = validate_single_operation (B b) op1_with_guest_signature in
  (* Assert.proto_error ~loc:__LOC__ r (function *)
  (*     | Operation.Invalid_signature -> true *)
  (*     | _ -> false) *)
  (* TODO: implement new watermark *)
  return_unit

(* The sponsor cannot pay fees for the sponsored operation *)
(* his balance is too low for his own operations *)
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

(* his balance is too low for guest operations *)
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

(* Validation with other operations by the sponsor in the block (should fail because of 1M) *)
(* sponsored operation by the sponsor A and standalone operation by the same sponsor A
   and vice versa (the second operation should fail) with correct counters *)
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
  let*! b = validate_operations (B b) [host_op; op2; batch] in
  let host_pkh = Account.pkh_of_contract_exn host in
  Assert.proto_error ~loc:__LOC__ b (function
      | Manager_restriction {source; _}
        when Signature.Public_key_hash.(source = host_pkh) ->
          true
      | _ -> false)

let test_few_operations_from_sponsor_diff_order () =
  let open Lwt_result_syntax in
  let* b, (host, guest, another_contract) = context_init_3 () in
  let* b, fact = originate_contract ~b host in
  let* host_op = Op.transaction (B b) host fact Tez.zero in
  let* op1 = Op.transaction (B b) guest fact Tez.zero in
  let* batch = Op.host (B b) ~host ~guest ~ops:[op1] in
  let* op2 =
    Op.transaction (B b) another_contract host (Tez_helpers.of_int 100)
  in
  let*! b = validate_operations (B b) [batch; op2; host_op] in
  let host_pkh = Account.pkh_of_contract_exn host in
  Assert.proto_error ~loc:__LOC__ b (function
      | Manager_restriction {source; _}
        when Signature.Public_key_hash.(source = host_pkh) ->
          true
      | _ -> false)

(* two sponsored operations by the same sponsor *)
let test_few_host_operations_from_sponsor () =
  let open Lwt_result_syntax in
  let* b, (host, guest, another_contract) = context_init_3 () in
  let* b, fact = originate_contract ~b host in
  let* op1 = Op.transaction (B b) guest fact Tez.zero in
  let* batch = Op.host (B b) ~host ~guest ~ops:[op1] in
  let* op2 =
    Op.transaction (B b) another_contract host (Tez_helpers.of_int 100)
  in
  let*! b = validate_operations (B b) [batch; op2; batch] in
  let host_pkh = Account.pkh_of_contract_exn host in
  Assert.proto_error ~loc:__LOC__ b (function
      | Manager_restriction {source; _}
        when Signature.Public_key_hash.(source = host_pkh) ->
          true
      | _ -> false)

let tests =
  let open Tztest in
  List.map
    (fun (s, f) -> tztest s `Quick f)
    [
      ( "Check feature flag is disabled (empty batch)",
        test_disable_feature_flag_simple );
      ("Check feature flag is disabled (Op.host)", test_disable_feature_flag);
      ("Validation KO: guest equal sponsor", test_guest_equal_sponsor);
      ("Validation KO: same guest twice", test_same_guest_twice);
      ("Validation KO: wrong source for host", test_wrong_source_for_host);
      ( "Validation KO: guest operation before host",
        test_guest_operation_before_host );
      ( "Validation KO: unexpected guest in batch",
        test_unexpected_guest_in_batch );
      ( "Validation KO: no sponsor operation in guest subbatch",
        test_no_sponsor_operation_in_guest_subbatch );
      ("Validation KO: wrong counter in hosts", test_wrong_counter_in_hosts);
      ( "Validation KO: wrong counter after host operation",
        test_wrong_sponsor_counter_after_host_operation );
      ( "Validation KO: bad host counter after sponsor tx",
        test_bad_host_counter_after_sponsor_tx );
      ( "Validation KO: incorrect guest revelation",
        test_incorrect_guest_revelation );
      ( "Validation KO: no operation with source=guest after Host{guest} (Host \
         operation alone)",
        test_host_with_no_guest_or_sponsor_operations );
      ( "Validation KO: no operation with source=guest after Host{guest} \
         (simple batch)",
        test_host_with_no_guest_operations_simple_batch );
      ( "Validation KO: no operation with source=guest after Host{guest} \
         (complex batch)",
        test_host_with_no_guest_operations_complex_batch );
      ( "Validation KO: no operation with source=guest after Host{guest} \
         (complex batch with standalone Host operation)",
        test_host_with_no_guest_or_sponsor_operations_complex_batch );
      ( "Validation KO: with non-zero guest transaction",
        test_non_zero_guest_transaction );
      ( "Validation KO: not enough gas for guest signature check",
        test_not_enough_gas_for_guest_signature_check );
      ( "Validation KO: not enough gas for guest operation",
        test_not_enough_gas_for_guest_operation );
      ( "Validation KO: not enough gas for sponsor operation in batch",
        test_not_enough_gas_for_sponsor_operation_in_batch );
      ( "Validation KO: invalid sponsor signature",
        test_invalid_sponsor_signature );
      ("Validation KO: invalid guest signature", test_invalid_guest_signature);
      ( "Validation KO: invalid guest signature with last sponsor operation",
        test_invalid_guest_signature_with_last_sponsor_op );
      ("Validation KO: guest doesn't exist", test_guest_not_exist);
      ( "Validation KO: unrevealed existing guest transaction",
        test_unrevealed_existing_guest );
      ("Validation KO: guest batch direct injection", test_guest_batch_injection);
      ( "Validation KO: sponsor cannot pay fees for its own operation",
        test_sponsor_cannot_pay_fees_for_own_op );
      ( "Validation KO: sponsor cannot pay fees for its guest operation",
        test_sponsor_cannot_pay_fees_for_guest_op );
      ( "Validation KO: few operations from the sponsor (1M)",
        test_few_operations_from_sponsor );
      ( "Validation KO: few operations from the sponsor (1M), another order",
        test_few_operations_from_sponsor_diff_order );
      ( "Validation KO: few host operations from the sponsor (1M)",
        test_few_host_operations_from_sponsor );
    ]

let () =
  Alcotest_lwt.run ~__FILE__ Protocol.name [("Host operation", tests)]
  |> Lwt_main.run
