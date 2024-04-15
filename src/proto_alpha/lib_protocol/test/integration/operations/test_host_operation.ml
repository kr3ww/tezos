(*****************************************************************************)
(*                                                                           *)
(* Open Source License                                                       *)
(* Copyright (c) 2024 Marigold <contact@marigold.dev>                        *)
(*                                                                           *)
(* Permission is hereby granted, free of charge, to any person obtaining a   *)
(* copy of this software and associated documentation files (the "Software"),*)
(* to deal in the Software without restriction, including without limitation *)
(* the rights to use, copy, modify, merge, publish, distribute, sublicense,  *)
(* and/or sell copies of the Software, and to permit persons to whom the     *)
(* Software is furnished to do so, subject to the following conditions:      *)
(*                                                                           *)
(* The above copyright notice and this permission notice shall be included   *)
(* in all copies or substantial portions of the Software.                    *)
(*                                                                           *)
(* THE SOFTWARE IS PROVIDED "AS IS", WITHOUT WARRANTY OF ANY KIND, EXPRESS OR*)
(* IMPLIED, INCLUDING BUT NOT LIMITED TO THE WARRANTIES OF MERCHANTABILITY,  *)
(* FITNESS FOR A PARTICULAR PURPOSE AND NONINFRINGEMENT. IN NO EVENT SHALL   *)
(* THE AUTHORS OR COPYRIGHT HOLDERS BE LIABLE FOR ANY CLAIM, DAMAGES OR OTHER*)
(* LIABILITY, WHETHER IN AN ACTION OF CONTRACT, TORT OR OTHERWISE, ARISING   *)
(* FROM, OUT OF OR IN CONNECTION WITH THE SOFTWARE OR THE USE OR OTHER       *)
(* DEALINGS IN THE SOFTWARE.                                                 *)
(*                                                                           *)
(*****************************************************************************)

open Protocol
open Alpha_context

(** Testing
    -------
    Component:    Host operation
    Invocation:   dune exec src/proto_alpha/lib_protocol/test/integration/operations/main.exe \
                   -- --file test_host_operation.ml
    Subject:      Test the host manager operation.
*)
type host = {
  run :
    'kind.
    'kind Kind.manager contents_list -> packed_contents_list tzresult Lwt.t;
}

let with_contents operation (f : host) =
  match operation with
  | {
   protocol_data =
     Operation_data {contents = Single (Manager_operation _) as contents; _};
   _;
  } ->
      f.run contents
  | {
   protocol_data =
     Operation_data {contents = Cons (Manager_operation _, _) as contents; _};
   _;
  } ->
      f.run contents
  | _ -> assert false

let originate_contract ~fee ~b source =
  let open Lwt_result_syntax in
  let local_fact_path = "../michelson/contracts/rec_fact.tz" in
  let root_fact_path =
    "./src/proto_alpha/lib_protocol/test/integration/michelson/contracts/rec_fact.tz"
  in
  let resolved_fact_path =
    if Sys.file_exists local_fact_path then local_fact_path else root_fact_path
  in
  let contract = Contract_helpers.load_script ~storage:"0" resolved_fact_path in
  let* op, c = Op.contract_origination (B b) ~fee ~script:contract source in
  let* b = Block.bake b ~operation:op in
  return (b, c)

let alloc_account ~b ~host =
  let open Lwt_result_syntax in
  let new_account = Account.new_account () in
  let guest = Contract.Implicit new_account.pkh in
  let* b =
    let* op =
      Op.transaction (B b) host guest ~fee:Tez.one (Tez_helpers.of_int 50)
    in
    Block.bake b ~operation:op
  in
  return (b, guest)

let check_storage ~contract ~b ~expected =
  let open Lwt_result_syntax in
  let hash =
    match contract with Contract.Originated hash -> hash | _ -> assert false
  in
  let* b = Context.Contract.storage (B b) hash in
  let prim =
    let open Op.Micheline in
    strip_locations (Int ((), Z.of_int expected))
  in
  Assert.equal_with_encoding ~loc:__LOC__ Script.expr_encoding b prim

let param number =
  let open Op.Micheline in
  Script.lazy_expr @@ strip_locations (Int ((), Z.of_int number))

let test_singlesource_batch_with_host_op () =
  let open Lwt_result_syntax in
  let* b, (host, guest) =
    Context.init2 ~consensus_threshold:0 ~sponsored_operations_enable:true ()
  in
  let fee = Tez_helpers.of_int 10 in
  let* b, contract = originate_contract ~fee ~b host in
  let* op1 =
    Op.transaction (B b) ~parameters:(param 5) ~fee guest contract Tez.zero
  in
  let* batch =
    with_contents
      op1
      {
        run =
          (fun contents ->
            Op.host (B b) host ~guest:(Context.Contract.pkh guest) ~ops:contents);
      }
  in
  let* batch = Op.sponsor (B b) host ~ops:batch in
  let* b = Block.bake ~operation:batch b in
  let* host_balance = Context.Contract.balance (B b) host in
  Log.info "host balance: %a" Tez.pp host_balance ;
  check_storage ~contract ~b ~expected:120

let test_multisource_batch_with_host_op () =
  let open Lwt_result_syntax in
  let* b, (host, guest, guest2) =
    Context.init3 ~consensus_threshold:0 ~sponsored_operations_enable:true ()
  in
  let fee = Tez_helpers.of_int 10 in
  let* b, contract = originate_contract ~fee ~b host in
  let* b, contract2 = originate_contract ~fee ~b host in
  let* op1 =
    Op.transaction (B b) ~parameters:(param 5) ~fee guest contract Tez.zero
  in
  let* op2 =
    Op.transaction (B b) ~parameters:(param 5) ~fee guest2 contract2 Tez.zero
  in
  let* counter = Context.Contract.counter (B b) host in
  let* hosted1 =
    with_contents
      op1
      {
        run =
          (fun contents ->
            Op.host
              (B b)
              ~counter
              host
              ~guest:(Context.Contract.pkh guest)
              ~ops:contents);
      }
  in
  let* hosted2 =
    with_contents
      op2
      {
        run =
          (fun contents2 ->
            let counter = Manager_counter.succ counter in
            Op.host
              (B b)
              ~counter
              host
              ~guest:(Context.Contract.pkh guest2)
              ~ops:contents2);
      }
  in
  let* batch =
    let ops = Operation.to_list hosted1 @ Operation.to_list hosted2 in
    let ops =
      Operation.of_list ops |> WithExceptions.Result.get_ok ~loc:__LOC__
    in
    Op.sponsor (B b) host ~ops
  in
  let* b = Block.bake ~operation:batch b in
  let* host_balance = Context.Contract.balance (B b) host in
  Log.info "host balance: %a" Tez.pp host_balance ;
  let* () = check_storage ~contract ~b ~expected:120 in
  check_storage ~contract:contract2 ~b ~expected:120

let test_multisource_batch_with_host_op_or_sem () =
  let open Lwt_result_syntax in
  let* b, (host, guest, host2) =
    Context.init3 ~consensus_threshold:0 ~sponsored_operations_enable:true ()
  in
  let target = Account.new_account () in
  let fee = Tez.one in
  let* b, contract = originate_contract ~b ~fee host in
  let* op1 =
    Op.transaction (B b) ~fee host (Contract.Implicit target.pkh) Tez.one
  in
  let* b =
    Block.bake
      ~policy:(Block.Excluding [Context.Contract.pkh guest])
      b
      ~operation:op1
  in
  let* counter = Context.Contract.counter (B b) guest in
  let* op1 =
    Op.transaction
      (B b)
      ~counter
      ~parameters:(param 5)
      ~fee
      guest
      contract
      Tez.zero
  in
  let* op2 =
    Op.transaction
      (B b)
      ~counter
      ~parameters:(param 4)
      ~fee
      guest
      contract
      Tez.zero
  in
  let* first =
    let* hosted1 =
      with_contents
        op1
        {
          run =
            (fun contents ->
              Op.host
                (B b)
                host
                ~guest:(Context.Contract.pkh guest)
                ~ops:contents);
        }
    in
    Op.sponsor (B b) host ~ops:hosted1
  in
  let* second =
    let* reveal_op = Op.revelation ~fee:Tez.one (B b) target.pk in
    let* counter = Context.Contract.counter (B b) host2 in
    let* hosted =
      Op.transaction
        ~counter
        (B b)
        host2
        (Contract.Implicit target.pkh)
        ~fee
        Tez.one
    in
    let counter = Manager_counter.succ counter in
    let* hosted2 =
      with_contents
        op2
        {
          run =
            (fun contents2 ->
              Op.host
                ~counter
                (B b)
                host2
                ~guest:(Context.Contract.pkh guest)
                ~ops:contents2);
        }
    in
    let* hosted3 =
      with_contents
        reveal_op
        {
          run =
            (fun reveal ->
              Op.host
                ~counter:(Manager_counter.succ counter)
                (B b)
                host2
                ~guest:target.pkh
                ~ops:reveal);
        }
    in
    let* hosted2 = Op.sponsor (B b) host2 ~ops:hosted2 in
    let* hosted3 = Op.sponsor (B b) host2 ~ops:hosted3 in
    Op.batch_operations
      ~recompute_counters:false
      ~source:host2
      (B b)
      [hosted; hosted2; hosted3]
  in
  let* b =
    Block.bake
      ~policy:(Block.Excluding [Context.Contract.pkh guest])
      ~operations:[first; second]
      b
  in
  let* () = check_storage ~b ~contract ~expected:120 in
  let+ is_revealed =
    Context.Contract.is_manager_key_revealed (B b) (Implicit target.pkh)
  in
  if not is_revealed then Stdlib.failwith "New contract revelation failed."

let test_fail_amount_more_than_zero () =
  let open Lwt_result_syntax in
  let* b, (host, guest) =
    Context.init2 ~consensus_threshold:0 ~sponsored_operations_enable:true ()
  in
  let fee = Tez_helpers.of_int 10 in
  let* b, contract = originate_contract ~fee ~b host in
  let* op1 =
    Op.transaction (B b) ~parameters:(param 5) ~fee guest contract Tez.one
  in
  let* batch =
    with_contents
      op1
      {
        run =
          (fun contents ->
            Op.host (B b) host ~guest:(Context.Contract.pkh guest) ~ops:contents);
      }
  in
  let* batch = Op.sponsor (B b) host ~ops:batch in
  let*! b = Block.bake ~operation:batch b in
  Assert.proto_error ~loc:__LOC__ b (function
      | Validate_errors.Manager.Sponsored_transaction_amount_more_than_zero ->
          true
      | _ -> false)

let test_fail_sponsor_non_hosted () =
  let open Lwt_result_syntax in
  let* b, (host, guest, guest2) =
    Context.init3 ~consensus_threshold:0 ~sponsored_operations_enable:true ()
  in
  let fee = Tez_helpers.of_int 10 in
  let* b, contract = originate_contract ~fee ~b host in
  let* op1 =
    Op.transaction (B b) ~parameters:(param 5) ~fee guest contract Tez.zero
  in
  let* batch =
    with_contents
      op1
      {
        run =
          (fun contents ->
            Op.host (B b) host ~guest:(Context.Contract.pkh guest) ~ops:contents);
      }
  in
  let* batch = Op.sponsor (B b) host ~ops:batch in
  let* op1 =
    Op.transaction (B b) ~parameters:(param 5) ~fee guest2 contract Tez.zero
  in
  let* batch =
    Op.batch_operations
      ~recompute_counters:false
      (B b)
      ~source:host
      [batch; op1]
  in
  let*! b = Block.bake ~operation:batch b in
  Assert.proto_error ~loc:__LOC__ b (function
      | Validate_errors.Manager
        .Sponsored_transaction_attempting_to_sponsor_non_hosted_source pkh
        when Contract.equal guest2 (Contract.Implicit pkh) ->
          true
      | _ -> false)

let test_fail_reveal () =
  let open Lwt_result_syntax in
  let* b, host =
    Context.init1 ~consensus_threshold:0 ~sponsored_operations_enable:true ()
  in
  let fee = Tez_helpers.of_int 10 in
  let new_account = Account.new_account () in
  let guest = Contract.Implicit new_account.pkh in
  let* b =
    let* op =
      Op.transaction (B b) host guest ~fee:Tez.one (Tez_helpers.of_int 50)
    in
    Block.bake b ~operation:op
  in
  let* b, contract = originate_contract ~fee ~b host in
  let* op1 =
    Op.transaction (B b) ~parameters:(param 5) ~fee guest contract Tez.zero
  in
  let* op2 = Op.revelation (B b) ~fee new_account.pk in
  let* batch =
    Op.batch_operations ~recompute_counters:true (B b) ~source:guest [op1; op2]
  in
  let* batch =
    with_contents
      batch
      {
        run =
          (fun contents ->
            Op.host (B b) host ~guest:(Context.Contract.pkh guest) ~ops:contents);
      }
  in
  let* batch = Op.sponsor (B b) host ~ops:batch in
  let*! b = Block.bake ~operation:batch b in
  Assert.proto_error ~loc:__LOC__ b (function
      | Validate_errors.Manager.Sponsored_transaction_incorrect_reveal_position
          pkh
        when Contract.equal guest (Contract.Implicit pkh) ->
          true
      | _ -> false)

let test_host_twice () =
  let open Lwt_result_syntax in
  let* b, host =
    Context.init1 ~consensus_threshold:0 ~sponsored_operations_enable:true ()
  in
  let fee = Tez_helpers.of_int 10 in
  let new_account = Account.new_account () in
  let guest = Contract.Implicit new_account.pkh in
  let* b =
    let* op =
      Op.transaction (B b) host guest ~fee:Tez.one (Tez_helpers.of_int 50)
    in
    Block.bake b ~operation:op
  in
  let* b, contract = originate_contract ~fee ~b host in
  let* counter = Context.Contract.counter (B b) host in
  let* guest_counter = Context.Contract.counter (B b) guest in
  let* first =
    let* op1 =
      Op.transaction (B b) ~parameters:(param 5) ~fee guest contract Tez.zero
    in
    let* op2 = Op.revelation (B b) ~fee new_account.pk in
    let* batch =
      Op.batch_operations
        ~recompute_counters:true
        (B b)
        ~source:guest
        [op2; op1]
    in
    with_contents
      batch
      {
        run =
          (fun contents ->
            Op.host
              ~counter
              (B b)
              host
              ~guest:(Context.Contract.pkh guest)
              ~ops:contents);
      }
  in
  let counter = Manager_counter.succ counter in
  let* second =
    let* op1 =
      Op.transaction
        ~counter:Manager_counter.(succ @@ succ guest_counter)
        (B b)
        ~parameters:(param 5)
        ~fee
        guest
        contract
        Tez.zero
    in
    let* op2 = Op.revelation (B b) ~fee new_account.pk in
    let* batch =
      Op.batch_operations
        ~recompute_counters:true
        (B b)
        ~source:guest
        [op2; op1]
    in
    with_contents
      batch
      {
        run =
          (fun contents ->
            Op.host
              ~counter
              (B b)
              host
              ~guest:(Context.Contract.pkh guest)
              ~ops:contents);
      }
  in
  let* first = Op.sponsor (B b) host ~ops:first in
  let* second = Op.sponsor (B b) host ~ops:second in
  let* batch = Op.batch_operations (B b) ~source:host [first; second] in
  let*! b = Block.bake ~operation:batch b in
  Assert.proto_error ~loc:__LOC__ b (function
      | Validate_errors.Manager.Sponsored_transaction_source_hosted_twice pkh
        when Contract.equal guest (Contract.Implicit pkh) ->
          true
      | _ -> false)

let test_or_semantics_start_batch () =
  let open Lwt_result_syntax in
  let* b, (host, rollback_target) =
    Context.init2 ~consensus_threshold:0 ~sponsored_operations_enable:true ()
  in
  let fee = Tez_helpers.of_int 10 in
  let* b, contract1, contract2, contract3 =
    let* b, contract1 = originate_contract ~fee ~b host in
    let* b, contract2 = originate_contract ~fee ~b host in
    let* b, contract3 = originate_contract ~fee ~b host in
    return (b, contract1, contract2, contract3)
  in
  let* b, guest, guest2 =
    let* b, guest = alloc_account ~b ~host in
    let* b, guest2 = alloc_account ~b ~host in
    return (b, guest, guest2)
  in
  let* to_rollback_manager =
    Op.transaction
      ~force_reveal:true
      (B b)
      ~parameters:(param 4)
      ~fee
      rollback_target
      contract1
      Tez.zero
  in
  let* original_manager =
    Op.transaction
      ~force_reveal:true
      (B b)
      ~parameters:(param 5)
      ~fee
      rollback_target
      contract1
      Tez.zero
  in
  let* host_counter = Context.Contract.counter (B b) host in
  let* first_hosted =
    let* op =
      with_contents
        to_rollback_manager
        {
          run =
            (fun contents ->
              Op.host
                (B b)
                ~counter:host_counter
                host
                ~guest:(Context.Contract.pkh rollback_target)
                ~ops:contents);
        }
    in
    Op.sponsor (B b) host ~ops:op
  in
  let host_counter = Manager_counter.succ host_counter in
  let* second_hosted =
    let* op1 =
      Op.transaction
        (B b)
        ~force_reveal:true
        ~parameters:(param 5)
        ~fee
        guest
        contract2
        Tez.zero
    in
    let* op =
      with_contents
        op1
        {
          run =
            (fun contents ->
              Op.host
                (B b)
                ~counter:host_counter
                host
                ~guest:(Context.Contract.pkh guest)
                ~ops:contents);
        }
    in
    Op.sponsor (B b) host ~ops:op
  in
  let host_counter = Manager_counter.succ host_counter in
  let* third_hosted =
    let* op1 =
      Op.transaction
        (B b)
        ~force_reveal:true
        ~parameters:(param 5)
        ~fee
        guest2
        contract3
        Tez.zero
    in
    let* op =
      with_contents
        op1
        {
          run =
            (fun contents ->
              Op.host
                (B b)
                ~counter:host_counter
                host
                ~guest:(Context.Contract.pkh guest2)
                ~ops:contents);
        }
    in
    Op.sponsor (B b) host ~ops:op
  in
  let* sponsored_batch =
    Op.batch_operations
      (B b)
      ~recompute_counters:false
      ~source:host
      [first_hosted; second_hosted; third_hosted]
  in
  let* b = Block.bake ~operations:[original_manager; sponsored_batch] b in
  let* () = check_storage ~contract:contract1 ~b ~expected:120 in
  let* () = check_storage ~contract:contract2 ~b ~expected:120 in
  check_storage ~contract:contract3 ~b ~expected:120

module Qcheck_tests = struct
  open Lwt_result_syntax

  type scenario = Succeed | Fail of [`Inconsistent_counter | `Contract_error]

  type guest_state = {
    addr : Contract.t;
    operation : b:Block.t -> packed_operation tzresult Lwt.t;
    scenario : scenario;
    target_contract : Contract.t;
    assertion : b:Block.t -> unit tzresult Lwt.t;
  }

  type host = {addr : Contract.t}

  type state = {host : host; guests : guest_state list}

  let scenario_generator size =
    QCheck2.Gen.(
      list_repeat size
      @@ oneofl [Succeed; Fail `Inconsistent_counter; Fail `Contract_error])

  let originate_contract ~b ~state =
    let open Lwt_result_syntax in
    let local_fact_path = "../michelson/contracts/rec_fact.tz" in
    let root_fact_path =
      "./src/proto_alpha/lib_protocol/test/integration/michelson/contracts/rec_fact.tz"
    in
    let resolved_fact_path =
      if Sys.file_exists local_fact_path then local_fact_path
      else root_fact_path
    in
    let contract =
      Contract_helpers.load_script ~storage:"0" resolved_fact_path
    in
    let* op, c =
      Op.contract_origination
        (B b)
        ~fee:Tez.one
        ~script:contract
        state.host.addr
    in
    let* b = Block.bake b ~operation:op in
    return (state, (b, c))

  let alloc_account ~b ~state =
    let open Lwt_result_syntax in
    let new_account = Account.new_account () in
    let guest = Contract.Implicit new_account.pkh in
    let* op =
      Op.transaction
        (B b)
        state.host.addr
        guest
        ~fee:Tez.one
        (Tez_helpers.of_int 20)
    in
    return (state, (op, guest))

  let setup ~fee ~b ~state commands =
    let process_scenarion ~b ~state scenario =
      let* state, (b, contract) = originate_contract ~b ~state in
      let* state, (op2, guest) = alloc_account ~b ~state in
      let* state =
        match scenario with
        | Succeed ->
            let guest_operation ~b =
              let* counter = Context.Contract.counter (B b) guest in
              Op.transaction
                (B b)
                ~counter
                ~force_reveal:true
                ~parameters:(param 5)
                ~fee
                guest
                contract
                Tez.zero
            in
            let guest_state =
              {
                addr = guest;
                operation = guest_operation;
                target_contract = contract;
                scenario;
                assertion = (fun ~b -> check_storage ~contract ~b ~expected:120);
              }
            in
            return {state with guests = state.guests @ [guest_state]}
        | Fail `Inconsistent_counter ->
            let guest_operation ~b =
              let* counter = Context.Contract.counter (B b) guest in
              Op.transaction
                (B b)
                ~counter
                ~force_reveal:true
                ~parameters:(param 1)
                ~fee
                guest
                contract
                Tez.zero
            in
            let guest_state =
              {
                addr = guest;
                operation = guest_operation;
                target_contract = contract;
                scenario;
                assertion = (fun ~b -> check_storage ~contract ~b ~expected:120);
              }
            in
            return {state with guests = state.guests @ [guest_state]}
        | Fail `Contract_error ->
            let param s =
              let open Op.Micheline in
              Script.lazy_expr @@ strip_locations (String ((), s))
            in
            let guest_operation ~b =
              Op.transaction
                (B b)
                ~force_reveal:true
                ~parameters:(param "fail")
                ~fee
                guest
                contract
                Tez.zero
            in
            let guest_state =
              {
                addr = guest;
                operation = guest_operation;
                target_contract = contract;
                scenario;
                assertion = (fun ~b -> check_storage ~contract ~b ~expected:0);
              }
            in
            return {state with guests = state.guests @ [guest_state]}
      in
      return (b, state, [op2])
    in
    let* b, state, to_bake =
      List.fold_left_es
        (fun (b, state, to_bake) scenario ->
          let* b, state, new_ops = process_scenarion ~b ~state scenario in
          return (b, state, to_bake @ new_ops))
        (b, state, [])
        commands
    in
    let* operation =
      Op.batch_operations
        ~recompute_counters:true
        ~source:state.host.addr
        (B b)
        to_bake
    in
    let* b = Block.bake ~operation b in
    return (b, state)

  (** Qcheck tests for OR-semantics.
      Test generates 35 operations with different hosted operations based on [scenario] type described below
      [Succeed] => sponsored contract call should succeed and change the state of target contract
      [Fail `Inconsistent_counter] => sponsored contract call fails because of counter inconsistency,
        all hosted operations for this guest are rolled back
      [Fail `Contract_error] => sponsored contract call fails trying to call a contract with invalid payload,
        all hosted operations for this guest are rolled back.
      each operations has 10 hosted operations inside based on the ADT described above.
        *)
  let test _size =
    Tztest.tztest_qcheck2
      ~name:"Or-semantics"
      ~print:
        QCheck2.Print.(
          list (function
              | Succeed -> "Succeed"
              | Fail `Inconsistent_counter -> "Fail counter"
              | Fail `Contract_error -> "Fail contract error"))
      ~count:35
      (scenario_generator 10)
      (fun scenarios ->
        let* b, host =
          Context.init1
            ~consensus_threshold:0
            ~hard_gas_limit_per_block:
              Gas.Arith.(integral_of_int_exn @@ (1_733_333 * 2))
            ~sponsored_operations_enable:true
            ()
        in
        Log.info "Host: %a\n%!" Contract.pp host ;
        let state = {host = {addr = host}; guests = []} in
        let* b, state = setup ~fee:Tez.one ~b ~state scenarios in
        let* host_counter = Context.Contract.counter (B b) host in
        let host_counter = ref host_counter in
        let* sponsored, standalone =
          let process_guest ~b ~counter guest_state =
            match guest_state.scenario with
            | Succeed ->
                let* op =
                  let* op = guest_state.operation ~b in
                  let* op =
                    with_contents
                      op
                      {
                        run =
                          (fun contents ->
                            Op.host
                              (B b)
                              ~counter
                              host
                              ~guest:(Context.Contract.pkh guest_state.addr)
                              ~ops:contents);
                      }
                  in
                  Op.sponsor (B b) host ~ops:op
                in
                return ([op], [])
            | Fail `Contract_error ->
                let* op =
                  let* op = guest_state.operation ~b in
                  let* op =
                    with_contents
                      op
                      {
                        run =
                          (fun contents ->
                            Op.host
                              (B b)
                              ~counter
                              host
                              ~guest:(Context.Contract.pkh guest_state.addr)
                              ~ops:contents);
                      }
                  in
                  Op.sponsor (B b) host ~ops:op
                in
                return ([op], [])
            | Fail `Inconsistent_counter ->
                let* guest_op =
                  Op.transaction
                    (B b)
                    ~force_reveal:true
                    ~parameters:(param 5)
                    ~fee:Tez.one
                    guest_state.addr
                    guest_state.target_contract
                    Tez.zero
                in
                let* op =
                  let* op = guest_state.operation ~b in
                  let* op =
                    with_contents
                      op
                      {
                        run =
                          (fun contents ->
                            Op.host
                              (B b)
                              ~counter
                              host
                              ~guest:(Context.Contract.pkh guest_state.addr)
                              ~ops:contents);
                      }
                  in
                  Op.sponsor (B b) host ~ops:op
                in
                return ([op], [guest_op])
          in
          List.fold_left_es
            (fun acc guest_state ->
              match acc with
              | [], rest ->
                  let* sponsored, guest =
                    process_guest ~counter:!host_counter ~b guest_state
                  in
                  return (sponsored, rest @ guest)
              | sponsored, rest ->
                  host_counter := Manager_counter.succ !host_counter ;
                  let* more_sponsored, guest =
                    process_guest ~counter:!host_counter ~b guest_state
                  in
                  return (sponsored @ more_sponsored, guest @ rest))
            ([], [])
            state.guests
        in
        let* sponsored_batch =
          Op.batch_operations
            (B b)
            ~recompute_counters:false
            ~source:host
            sponsored
        in
        let* b = Block.bake b ~operations:(standalone @ [sponsored_batch]) in
        let* () =
          List.iter_es
            (fun guest_state ->
              let* () = guest_state.assertion ~b in
              return_unit)
            state.guests
        in
        return_unit)
end

let test_or_semantics_mid_batch () =
  let open Lwt_result_syntax in
  let* b, (host, rollback_target) =
    Context.init2 ~consensus_threshold:0 ~sponsored_operations_enable:true ()
  in
  let fee = Tez_helpers.of_int 10 in
  let* b, contract1, contract2, contract3 =
    let* b, contract1 = originate_contract ~fee ~b host in
    let* b, contract2 = originate_contract ~fee ~b host in
    let* b, contract3 = originate_contract ~fee ~b host in
    return (b, contract1, contract2, contract3)
  in
  let* b, guest, guest2 =
    let* b, guest = alloc_account ~b ~host in
    let* b, guest2 = alloc_account ~b ~host in
    return (b, guest, guest2)
  in
  let* to_rollback_manager =
    Op.transaction
      ~force_reveal:true
      (B b)
      ~parameters:(param 4)
      ~fee
      rollback_target
      contract1
      Tez.zero
  in
  let* original_manager =
    Op.transaction
      ~force_reveal:true
      (B b)
      ~parameters:(param 5)
      ~fee
      rollback_target
      contract1
      Tez.zero
  in
  let* host_counter = Context.Contract.counter (B b) host in
  let* first_hosted =
    let* op1 =
      Op.transaction
        (B b)
        ~force_reveal:true
        ~parameters:(param 5)
        ~fee
        guest
        contract2
        Tez.zero
    in
    let* op =
      with_contents
        op1
        {
          run =
            (fun contents ->
              Op.host
                (B b)
                ~counter:host_counter
                host
                ~guest:(Context.Contract.pkh guest)
                ~ops:contents);
        }
    in
    Op.sponsor (B b) host ~ops:op
  in
  let host_counter = Manager_counter.succ host_counter in
  let* middle_hosted =
    let* op =
      with_contents
        to_rollback_manager
        {
          run =
            (fun contents ->
              Op.host
                (B b)
                ~counter:host_counter
                host
                ~guest:(Context.Contract.pkh rollback_target)
                ~ops:contents);
        }
    in
    Op.sponsor (B b) host ~ops:op
  in
  let host_counter = Manager_counter.succ host_counter in
  let* last_hosted =
    let* op1 =
      Op.transaction
        (B b)
        ~force_reveal:true
        ~parameters:(param 5)
        ~fee
        guest2
        contract3
        Tez.zero
    in
    let* op =
      with_contents
        op1
        {
          run =
            (fun contents ->
              Op.host
                (B b)
                ~counter:host_counter
                host
                ~guest:(Context.Contract.pkh guest2)
                ~ops:contents);
        }
    in
    Op.sponsor (B b) host ~ops:op
  in
  let* sponsored_batch =
    Op.batch_operations
      (B b)
      ~recompute_counters:false
      ~source:host
      [first_hosted; middle_hosted; last_hosted]
  in
  let* b = Block.bake ~operations:[original_manager; sponsored_batch] b in
  let* () = check_storage ~contract:contract1 ~b ~expected:120 in
  let* () = check_storage ~contract:contract2 ~b ~expected:120 in
  check_storage ~contract:contract3 ~b ~expected:120

let test_or_semantics_end_of_batch () =
  let open Lwt_result_syntax in
  let* b, (host, rollback_target) =
    Context.init2 ~consensus_threshold:0 ~sponsored_operations_enable:true ()
  in
  let fee = Tez_helpers.of_int 10 in
  let* b, contract1, contract2, contract3 =
    let* b, contract1 = originate_contract ~fee ~b host in
    let* b, contract2 = originate_contract ~fee ~b host in
    let* b, contract3 = originate_contract ~fee ~b host in
    return (b, contract1, contract2, contract3)
  in
  let* b, guest, guest2 =
    let* b, guest = alloc_account ~b ~host in
    let* b, guest2 = alloc_account ~b ~host in
    return (b, guest, guest2)
  in
  let* to_rollback_manager =
    Op.transaction
      ~force_reveal:true
      (B b)
      ~parameters:(param 4)
      ~fee
      rollback_target
      contract1
      Tez.zero
  in
  let* original_manager =
    Op.transaction
      ~force_reveal:true
      (B b)
      ~parameters:(param 5)
      ~fee
      rollback_target
      contract1
      Tez.zero
  in
  let* host_counter = Context.Contract.counter (B b) host in
  let* first_hosted =
    let* op1 =
      Op.transaction
        (B b)
        ~force_reveal:true
        ~parameters:(param 5)
        ~fee
        guest
        contract2
        Tez.zero
    in
    let* op =
      with_contents
        op1
        {
          run =
            (fun contents ->
              Op.host
                (B b)
                ~counter:host_counter
                host
                ~guest:(Context.Contract.pkh guest)
                ~ops:contents);
        }
    in
    Op.sponsor (B b) host ~ops:op
  in
  let host_counter = Manager_counter.succ host_counter in
  let* mid_hosted =
    let* op1 =
      Op.transaction
        (B b)
        ~force_reveal:true
        ~parameters:(param 5)
        ~fee
        guest2
        contract3
        Tez.zero
    in
    let* op =
      with_contents
        op1
        {
          run =
            (fun contents ->
              Op.host
                (B b)
                ~counter:host_counter
                host
                ~guest:(Context.Contract.pkh guest2)
                ~ops:contents);
        }
    in
    Op.sponsor (B b) host ~ops:op
  in
  let host_counter = Manager_counter.succ host_counter in
  let* last_hosted =
    let* op =
      with_contents
        to_rollback_manager
        {
          run =
            (fun contents ->
              Op.host
                (B b)
                ~counter:host_counter
                host
                ~guest:(Context.Contract.pkh rollback_target)
                ~ops:contents);
        }
    in
    Op.sponsor (B b) host ~ops:op
  in
  let* sponsored_batch =
    Op.batch_operations
      (B b)
      ~recompute_counters:false
      ~source:host
      [first_hosted; mid_hosted; last_hosted]
  in
  let* b = Block.bake ~operations:[original_manager; sponsored_batch] b in
  let* () = check_storage ~contract:contract1 ~b ~expected:120 in
  let* () = check_storage ~contract:contract2 ~b ~expected:120 in
  check_storage ~contract:contract3 ~b ~expected:120

let tests =
  [
    Tztest.tztest
      "Test single-source batch with Host manager operation succeeds"
      `Quick
      test_singlesource_batch_with_host_op;
    Tztest.tztest
      "Test multi-source batch with Host manager operation succeeds"
      `Quick
      test_multisource_batch_with_host_op;
    Tztest.tztest
      "Test multi-source batch with or semantics with Host manager operation \
       succeeds"
      `Quick
      test_multisource_batch_with_host_op_or_sem;
    Tztest.tztest
      "Test hosted operation fails with amount > zero"
      `Quick
      test_fail_amount_more_than_zero;
    Tztest.tztest
      "Test hosted operation fails when sponsoring non hosted source"
      `Quick
      test_fail_sponsor_non_hosted;
    Tztest.tztest
      "Test hosted operation fails on incorrect reveal"
      `Quick
      test_fail_reveal;
    Tztest.tztest
      "Test hosted operation fails on host twice"
      `Quick
      test_host_twice;
    Tztest.tztest
      "Test OR-semantics start of the batch"
      `Quick
      test_or_semantics_start_batch;
    Tztest.tztest
      "Test OR-semantics middle of the batch"
      `Quick
      test_or_semantics_mid_batch;
    Tztest.tztest
      "Test OR-semantics end of the batch"
      `Quick
      test_or_semantics_end_of_batch;
    Qcheck_tests.test 5;
  ]

let () =
  Alcotest_lwt.run ~__FILE__ Protocol.name [("Host operation", tests)]
  |> Lwt_main.run
