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
open Test_host_operation

(** Testing
    -------
    Component:    Host operation
    Invocation:   dune exec src/proto_alpha/lib_protocol/test/integration/operations/main.exe \
                   -- --file test_host_operation.ml
    Subject:      Test the host manager operation.
*)

let originate_contract ~b source =
  let open Lwt_result_syntax in
  let local_fact_path = "../michelson/contracts/cps_fact.tz" in
  let root_fact_path =
    "./src/proto_alpha/lib_protocol/test/integration/michelson/contracts/cps_fact.tz"
  in
  let resolved_fact_path =
    if Sys.file_exists local_fact_path then local_fact_path else root_fact_path
  in
  let contract = Contract_helpers.load_script ~storage:"0" resolved_fact_path in
  let* op, c = Op.contract_origination (B b) ~script:contract source in
  let* b = Block.bake b ~operation:op in
  return (b, c)

let originate_faucet ~b ~credit source =
  let open Lwt_result_syntax in
  let local_fact_path = "../michelson/contracts/faucet.tz" in
  let root_fact_path =
    "./src/proto_alpha/lib_protocol/test/integration/michelson/contracts/faucet.tz"
  in
  let resolved_fact_path =
    if Sys.file_exists local_fact_path then local_fact_path else root_fact_path
  in
  let contract =
    Contract_helpers.load_script ~storage:"Unit" resolved_fact_path
  in
  let* op, c = Op.contract_origination (B b) ~credit ~script:contract source in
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

let check_storage ~contract ~i ~expected =
  let open Lwt_result_syntax in
  let hash =
    match contract with Contract.Originated hash -> hash | _ -> assert false
  in
  let* storage = Context.Contract.storage (I i) hash in
  let prim =
    let open Op.Micheline in
    strip_locations (Int ((), Z.of_int expected))
  in
  Assert.equal_with_encoding ~loc:__LOC__ Script.expr_encoding storage prim

let ( ++ ) a b = Tez_helpers.( +! ) b a

let ( -- ) a b = Tez_helpers.( -! ) b a

let check_balance_delta ~loc ~before ~after account (delta : Tez.t -> Tez.t) =
  let open Lwt_result_syntax in
  let* before = Context.Contract.full_balance (I before) account in
  let* after = Context.Contract.full_balance (I after) account in
  let expected = delta before in
  Assert.equal_tez ~loc expected after

let check_counter_increase ~loc ~before ~after account (delta : int) =
  let open Lwt_result_syntax in
  let* before = Context.Contract.counter (I before) account in
  let* after = Context.Contract.counter (I after) account in
  let rec get_expected counter rem =
    if Compare.Int.(rem = 0) then counter
    else get_expected (Manager_counter.succ counter) (rem - 1)
  in
  let expected = get_expected before delta in
  Assert.equal
    ~loc
    Manager_counter.equal
    "Manager counters are not equal"
    Manager_counter.pp
    expected
    after

let check_operation_results ~loc metadata expected =
  let open Incremental in
  let meta_op_res = get_application_result_from_receipt metadata in
  let equal = List.equal equal_expected_operation_result in
  Assert.equal
    ~loc
    equal
    "Operation results are not as expected"
    Format.(pp_print_list pp_expected_operation_result)
    expected
    meta_op_res

let param number =
  let open Op.Micheline in
  Script.lazy_expr @@ strip_locations (Int ((), Z.of_int number))

let key_hash pkh =
  let open Op.Micheline in
  Script.lazy_expr
  @@ strip_locations (Bytes ((), Signature.Public_key_hash.to_bytes pkh))

(** Injects one [batch] :
    {
    Hosted by [host]
      {
        [guest] calls [fact(5)]
      }
    }

    Expects: all operations succeed.
*)
let test_singlesource_batch_with_host_op () =
  let open Lwt_result_syntax in
  let* b, (host, guest, baker) = context_init_3 () in
  let baker_pkh = Context.Contract.pkh baker in
  let policy = Block.By_account baker_pkh in
  let fee = Tez_helpers.of_int 10 in
  let* b, contract = originate_contract ~b host in
  let* op1 =
    Op.transaction (B b) ~parameters:(param 5) ~fee guest contract Tez.zero
  in
  let* hosted = Op.host (B b) ~host ~guest ~ops:[op1] in
  let* batch =
    Op.batch_operations ~recompute_counters:true ~source:host (B b) [hosted]
  in
  let* i = Incremental.begin_construction ~policy b in
  let i_before = i in
  let* i, op_metadata = Incremental.add_operation_with_metadata i batch in
  let i_after = i in
  (* Format.printf
     "%a@.%a@."
     Data_encoding.Json.pp
     Data_encoding.(Json.construct operation_receipt_encoding op_metadata)
     Format.(pp_print_list pp_pp)
     (get_application_result_from_receipt op_metadata) ; *)
  let check_balance = check_balance_delta ~before:i_before ~after:i_after in
  let* () = check_balance ~loc:__LOC__ host (( -- ) fee) in
  let* () = check_balance ~loc:__LOC__ guest (( -- ) Tez.zero) in
  let check_counter = check_counter_increase ~before:i_before ~after:i_after in
  let* () = check_counter ~loc:__LOC__ host 1 in
  let* () = check_counter ~loc:__LOC__ guest 1 in
  let* () =
    check_operation_results
      ~loc:__LOC__
      op_metadata
      [(`Applied, []); (`Applied, [`Applied; `Applied; `Applied; `Applied])]
  in
  check_storage ~contract ~i:i_after ~expected:120

(** Injects one [batch] :
    {
    Hosted by [host]
      {
        [guest1] calls [contract1] with [param = 5]
      };
    Hosted by [host]
      {
        [guest2] calls [contract2] with [param = 4]
      };
    }

    Expects: all operations succeed.
*)
let test_multisource_batch_with_host_op () =
  let open Lwt_result_syntax in
  let* b, (host, guest1, guest2, baker) = context_init_4 () in
  let baker_pkh = Context.Contract.pkh baker in
  let policy = Block.By_account baker_pkh in
  let fee = Tez_helpers.of_int 10 in
  let* b, contract1 = originate_contract ~b host in
  let* b, contract2 = originate_contract ~b host in
  let* op1 =
    Op.transaction (B b) ~parameters:(param 5) ~fee guest1 contract1 Tez.zero
  in
  let* op2 =
    Op.transaction (B b) ~parameters:(param 4) ~fee guest2 contract2 Tez.zero
  in
  let* hosted1 = Op.host (B b) ~host ~guest:guest1 ~ops:[op1] in
  let* hosted2 = Op.host (B b) ~host ~guest:guest2 ~ops:[op2] in
  let* batch =
    Op.batch_operations
      ~recompute_counters:true
      ~source:host
      (B b)
      [hosted1; hosted2]
  in
  let* i = Incremental.begin_construction ~policy b in
  let i_before = i in
  let* i, op_metadata = Incremental.add_operation_with_metadata i batch in
  let i_after = i in
  let check_balance = check_balance_delta ~before:i_before ~after:i_after in
  let* () = check_balance ~loc:__LOC__ host (( -- ) Tez_helpers.(fee +! fee)) in
  let* () = check_balance ~loc:__LOC__ guest1 (( -- ) Tez.zero) in
  let* () = check_balance ~loc:__LOC__ guest2 (( -- ) Tez.zero) in
  let check_counter = check_counter_increase ~before:i_before ~after:i_after in
  let* () = check_counter ~loc:__LOC__ host 2 in
  let* () = check_counter ~loc:__LOC__ guest1 1 in
  let* () = check_counter ~loc:__LOC__ guest2 1 in
  let* () =
    check_operation_results
      ~loc:__LOC__
      op_metadata
      [
        (`Applied, []);
        (`Applied, [`Applied; `Applied; `Applied; `Applied]);
        (`Applied, []);
        (`Applied, [`Applied; `Applied; `Applied]);
      ]
  in
  let* () = check_storage ~contract:contract1 ~i ~expected:120 in
  check_storage ~contract:contract2 ~i ~expected:24

(** Injects one [batch] :
    {
    Hosted by [host]
      {
        [guest1] calls [contract1] with [param = 5]
        [guest1] calls [contract2] with [param = 4]
      };
    }

    Expects: all operations succeed.
*)
let test_monosource_multiple_ops () =
  let open Lwt_result_syntax in
  let* b, (host, guest, baker) = context_init_3 () in
  let baker_pkh = Context.Contract.pkh baker in
  let policy = Block.By_account baker_pkh in
  let fee = Tez_helpers.of_int 10 in
  let* b, contract1 = originate_contract ~b host in
  let* b, contract2 = originate_contract ~b host in
  let* op1 =
    Op.transaction (B b) ~parameters:(param 5) ~fee guest contract1 Tez.zero
  in
  let* op2 =
    Op.transaction (B b) ~parameters:(param 4) ~fee guest contract2 Tez.zero
  in
  let* hosted = Op.host (B b) ~host ~guest ~ops:[op1; op2] in
  let* batch =
    Op.batch_operations ~recompute_counters:true ~source:host (B b) [hosted]
  in
  let* i = Incremental.begin_construction ~policy b in
  let i_before = i in
  let* i, op_metadata = Incremental.add_operation_with_metadata i batch in
  let i_after = i in
  let check_balance = check_balance_delta ~before:i_before ~after:i_after in
  let* () = check_balance ~loc:__LOC__ host (( -- ) Tez_helpers.(fee +! fee)) in
  let* () = check_balance ~loc:__LOC__ guest (( -- ) Tez.zero) in
  let check_counter = check_counter_increase ~before:i_before ~after:i_after in
  let* () = check_counter ~loc:__LOC__ host 1 in
  let* () = check_counter ~loc:__LOC__ guest 2 in
  let* () =
    check_operation_results
      ~loc:__LOC__
      op_metadata
      [
        (`Applied, []);
        (`Applied, [`Applied; `Applied; `Applied; `Applied]);
        (`Applied, [`Applied; `Applied; `Applied]);
      ]
  in
  let* () = check_storage ~contract:contract1 ~i ~expected:120 in
  check_storage ~contract:contract2 ~i ~expected:24

(** Injects one batch :
    {
    [host] transfers [1 tez] to [target];
    Hosted by [host]
      {
        [guest] calls [fact(5)]
      };
    }

    Expects: all operations succeed.
*)
let test_manager_op_before_host_batch () =
  let open Lwt_result_syntax in
  let* b, (host, guest, baker) = context_init_3 () in
  let baker_pkh = Context.Contract.pkh baker in
  let policy = Block.By_account baker_pkh in
  let target_acc = Account.new_account () in
  let target = Contract.Implicit target_acc.pkh in
  let fee = Tez.one in
  let* b, contract = originate_contract ~b host in
  let* op1 = Op.transaction (B b) ~fee host target Tez.one in
  let* b = Block.bake ~policy b ~operation:op1 in
  let* reveal_op = Op.revelation ~fee:Tez.one_mutez (B b) target_acc.pk in
  let* b = Block.bake ~policy b ~operation:reveal_op in
  let* op1 = Op.transaction (B b) host target ~fee Tez.one in
  let* op2 =
    Op.transaction (B b) ~parameters:(param 5) ~fee guest contract Tez.zero
  in
  let* hosted = Op.host (B b) ~host ~guest ~ops:[op2] in
  let* batch =
    Op.batch_operations
      ~recompute_counters:true
      ~source:host
      (B b)
      [op1; hosted]
  in
  let* i = Incremental.begin_construction ~policy b in
  let i_before = i in
  let* i, op_metadata = Incremental.add_operation_with_metadata i batch in
  let i_after = i in
  let check_balance = check_balance_delta ~before:i_before ~after:i_after in
  let* () =
    check_balance ~loc:__LOC__ host (( -- ) Tez_helpers.(fee +! fee +! one))
  in
  let* () = check_balance ~loc:__LOC__ guest (( -- ) Tez.zero) in
  let* () = check_balance ~loc:__LOC__ target (( ++ ) Tez.one) in
  let check_counter = check_counter_increase ~before:i_before ~after:i_after in
  let* () = check_counter ~loc:__LOC__ host 2 in
  let* () = check_counter ~loc:__LOC__ guest 1 in
  let* () = check_counter ~loc:__LOC__ target 0 in
  (* Format.printf
     "%a@.%a@."
     Data_encoding.Json.pp
     Data_encoding.(Json.construct (list operation_receipt_encoding) op_metadata)
     Format.(pp_print_list (pp_print_list pp_pp))
     (List.map get_application_result_from_receipt op_metadata) ; *)
  let* () =
    check_operation_results
      ~loc:__LOC__
      op_metadata
      [
        (`Applied, []);
        (`Applied, []);
        (`Applied, [`Applied; `Applied; `Applied; `Applied]);
      ]
  in
  let* () = check_storage ~i ~contract ~expected:120 in
  let* is_revealed = Context.Contract.is_manager_key_revealed (I i) target in
  if not is_revealed then Stdlib.failwith "New contract revelation failed."
  else return_unit

(** Injects one batch :
    {
    [host] revealed;
    Hosted by [host]
      {
        [guest] calls [fact(5)]
      };
    }

    Expects: all operations succeed.
*)
let test_reveal_host_before_host () =
  let open Lwt_result_syntax in
  let* b, (funder, guest, baker) = context_init_3 () in
  let baker_pkh = Context.Contract.pkh baker in
  let policy = Block.By_account baker_pkh in
  let host_acc = Account.new_account () in
  let host = Contract.Implicit host_acc.pkh in
  let fee = Tez.one in
  let* b, contract = originate_contract ~b funder in
  let* op1 =
    Op.transaction (B b) funder host (Tez_helpers.of_mutez 1_000_000_000L)
  in
  let* b = Block.bake ~policy b ~operation:op1 in
  let* reveal_op = Op.revelation ~fee:Tez.one_mutez (B b) host_acc.pk in
  let* op_hosted =
    Op.transaction (B b) ~parameters:(param 5) ~fee guest contract Tez.zero
  in
  let* hosted = Op.host (B b) ~host ~guest ~ops:[op_hosted] in
  let* batch =
    Op.batch_operations
      ~recompute_counters:true
      ~source:host
      (B b)
      [reveal_op; hosted]
  in
  let* i = Incremental.begin_construction ~policy b in
  let i_before = i in
  let* i, op_metadata = Incremental.add_operation_with_metadata i batch in
  let i_after = i in
  let check_balance = check_balance_delta ~before:i_before ~after:i_after in
  let* () =
    check_balance ~loc:__LOC__ host (( -- ) Tez_helpers.(fee +! one_mutez))
  in
  let* () = check_balance ~loc:__LOC__ guest (( -- ) Tez.zero) in
  let check_counter = check_counter_increase ~before:i_before ~after:i_after in
  let* () = check_counter ~loc:__LOC__ host 2 in
  let* () = check_counter ~loc:__LOC__ guest 1 in
  let* () =
    check_operation_results
      ~loc:__LOC__
      op_metadata
      [
        (`Applied, []);
        (`Applied, []);
        (`Applied, [`Applied; `Applied; `Applied; `Applied]);
      ]
  in
  let* () = check_storage ~i ~contract ~expected:120 in
  let* is_revealed = Context.Contract.is_manager_key_revealed (I i) host in
  if not is_revealed then Stdlib.failwith "Host revelation failed."
  else return_unit

(** Injects one batch :
    {
    Hosted by [host]
      {
        [guest] revealed;
        [guest] calls [fact(5)]
      };
    }

    Expects: all operations succeed.
*)
let test_reveal_guest_start_batch () =
  let open Lwt_result_syntax in
  let* b, (host, baker) = context_init_2 () in
  let baker_pkh = Context.Contract.pkh baker in
  let policy = Block.By_account baker_pkh in
  let guest_acc = Account.new_account () in
  let guest = Contract.Implicit guest_acc.pkh in
  let fee = Tez.one in
  let* b, contract = originate_contract ~b host in
  let* op1 =
    Op.transaction (B b) host guest (Tez_helpers.of_mutez 1_000_000_000L)
  in
  let* b = Block.bake ~policy b ~operation:op1 in
  let* reveal_op = Op.revelation ~fee:Tez.one_mutez (B b) guest_acc.pk in
  let* op_hosted =
    Op.transaction (B b) ~parameters:(param 5) ~fee guest contract Tez.zero
  in
  let* hosted = Op.host (B b) ~host ~guest ~ops:[reveal_op; op_hosted] in
  let* batch =
    Op.batch_operations ~recompute_counters:true ~source:host (B b) [hosted]
  in
  let* i = Incremental.begin_construction ~policy b in
  let i_before = i in
  let* i, op_metadata = Incremental.add_operation_with_metadata i batch in
  let i_after = i in
  let check_balance = check_balance_delta ~before:i_before ~after:i_after in
  let* () =
    check_balance ~loc:__LOC__ host (( -- ) Tez_helpers.(fee +! one_mutez))
  in
  let* () = check_balance ~loc:__LOC__ guest (( -- ) Tez.zero) in
  let check_counter = check_counter_increase ~before:i_before ~after:i_after in
  let* () = check_counter ~loc:__LOC__ host 1 in
  let* () = check_counter ~loc:__LOC__ guest 2 in
  let* () =
    check_operation_results
      ~loc:__LOC__
      op_metadata
      [
        (`Applied, []);
        (`Applied, []);
        (`Applied, [`Applied; `Applied; `Applied; `Applied]);
      ]
  in
  let* () = check_storage ~i ~contract ~expected:120 in
  let* is_revealed = Context.Contract.is_manager_key_revealed (I i) guest in
  if not is_revealed then Stdlib.failwith "Guest revelation failed."
  else return_unit

(** Injects one batch :
    {
    Hosted by [host]
      {
        [guest] calls [fact(5)] on [contract1]
        [guest] revealed;
        [guest] calls [fact(4)] on [contract2]
      };
    }

    Expects: Bad reveal position (validation).
*)
let test_reveal_guest_middle_batch () =
  let open Lwt_result_syntax in
  let* b, (host, baker) = context_init_2 () in
  let baker_pkh = Context.Contract.pkh baker in
  let policy = Block.By_account baker_pkh in
  let guest_acc = Account.new_account () in
  let guest = Contract.Implicit guest_acc.pkh in
  let fee = Tez.one in
  let* b, contract1 = originate_contract ~b host in
  let* b, contract2 = originate_contract ~b host in
  let* op1 =
    Op.transaction (B b) host guest (Tez_helpers.of_mutez 1_000_000_000L)
  in
  let* b = Block.bake ~policy b ~operation:op1 in
  let* reveal_op = Op.revelation ~fee:Tez.one_mutez (B b) guest_acc.pk in
  let* op1_hosted =
    Op.transaction (B b) ~parameters:(param 5) ~fee guest contract1 Tez.zero
  in
  let* op2_hosted =
    Op.transaction (B b) ~parameters:(param 4) ~fee guest contract2 Tez.zero
  in
  let* hosted =
    Op.host (B b) ~host ~guest ~ops:[op1_hosted; reveal_op; op2_hosted]
  in
  let* batch =
    Op.batch_operations ~recompute_counters:true ~source:host (B b) [hosted]
  in
  let* i = Incremental.begin_construction ~policy b in
  let i_before = i in
  let* i, op_metadata = Incremental.add_operation_with_metadata i batch in
  let i_after = i in
  let check_balance = check_balance_delta ~before:i_before ~after:i_after in
  let* () =
    check_balance
      ~loc:__LOC__
      host
      (( -- ) Tez_helpers.(fee +! fee +! one_mutez))
  in
  let* () = check_balance ~loc:__LOC__ guest (( -- ) Tez.zero) in
  let check_counter = check_counter_increase ~before:i_before ~after:i_after in
  let* () = check_counter ~loc:__LOC__ host 1 in
  let* () = check_counter ~loc:__LOC__ guest 3 in
  let* () =
    check_operation_results
      ~loc:__LOC__
      op_metadata
      [
        (`Applied, []);
        (`Applied, [`Applied; `Applied; `Applied; `Applied]);
        (`Applied, []);
        (`Applied, [`Applied; `Applied; `Applied]);
      ]
  in
  let* () = check_storage ~i ~contract:contract1 ~expected:120 in
  let* () = check_storage ~i ~contract:contract2 ~expected:24 in
  let* is_revealed = Context.Contract.is_manager_key_revealed (I i) guest in
  if not is_revealed then Stdlib.failwith "Guest revelation failed."
  else return_unit

(** NOTE: [guest] is NOT revealed

    Injects one batch :
    {
    Hosted by [host]
      {
        [guest] calls [fact(5)]
      };
    }

    Expects: doesn't pass validate.
*)
let test_unrevealed_guest_in_batch () =
  let open Lwt_result_syntax in
  let* b, (host, baker) = context_init_2 () in
  let baker_pkh = Context.Contract.pkh baker in
  let policy = Block.By_account baker_pkh in
  let guest_acc = Account.new_account () in
  let guest = Contract.Implicit guest_acc.pkh in
  let fee = Tez.one in
  let* b, contract = originate_contract ~b host in
  let* op1 =
    Op.transaction (B b) host guest (Tez_helpers.of_mutez 1_000_000_000L)
  in
  let* b = Block.bake ~policy b ~operation:op1 in
  let* op_hosted =
    Op.transaction (B b) ~parameters:(param 5) ~fee guest contract Tez.zero
  in
  let* hosted = Op.host (B b) ~host ~guest ~ops:[op_hosted] in
  let* batch =
    Op.batch_operations ~recompute_counters:true ~source:host (B b) [hosted]
  in
  let* i = Incremental.begin_construction ~policy b in
  let i_before = i in
  let* i, op_metadata = Incremental.add_operation_with_metadata i batch in
  let i_after = i in
  let check_balance = check_balance_delta ~before:i_before ~after:i_after in
  let* () = check_balance ~loc:__LOC__ host (( -- ) fee) in
  let* () = check_balance ~loc:__LOC__ guest (( -- ) Tez.zero) in
  let check_counter = check_counter_increase ~before:i_before ~after:i_after in
  let* () = check_counter ~loc:__LOC__ host 1 in
  let* () = check_counter ~loc:__LOC__ guest 1 in
  let* () =
    check_operation_results
      ~loc:__LOC__
      op_metadata
      [(`Applied, []); (`Applied, [`Applied; `Applied; `Applied; `Applied])]
  in
  let* () = check_storage ~i ~contract ~expected:120 in
  let* is_revealed = Context.Contract.is_manager_key_revealed (I i) guest in
  if is_revealed then Stdlib.failwith "Unexpected guest revelation."
  else return_unit

(** Injects one batch :
    {
    Hosted by [host]
      {
        [guest] calls [fact(5)] on [contract1]
        [host] calls [fact(4)] on [contract2]
        [guest] calls [fact(3)] on [contract3]
      };
    }

    Expects: all operations succeed.
    (OLD SEMANTICS ONLY)
*)
let test_host_op_in_host_batch () =
  let open Lwt_result_syntax in
  let* b, (host, guest, baker) = context_init_3 () in
  let baker_pkh = Context.Contract.pkh baker in
  let policy = Block.By_account baker_pkh in
  let fee = Tez.one in
  let* b, contract1 = originate_contract ~b host in
  let* b, contract2 = originate_contract ~b host in
  let* b, contract3 = originate_contract ~b host in
  let* op1_hosted =
    Op.transaction (B b) ~parameters:(param 5) ~fee guest contract1 Tez.zero
  in
  let* op2_hosted =
    Op.transaction (B b) ~parameters:(param 4) ~fee host contract2 Tez.zero
  in
  let* op3_hosted =
    Op.transaction (B b) ~parameters:(param 3) ~fee guest contract3 Tez.zero
  in
  let* hosted =
    Op.host (B b) ~host ~guest ~ops:[op1_hosted; op2_hosted; op3_hosted]
  in
  let* batch =
    Op.batch_operations ~recompute_counters:true ~source:host (B b) [hosted]
  in
  let* i = Incremental.begin_construction ~policy b in
  let i_before = i in
  let* i, op_metadata = Incremental.add_operation_with_metadata i batch in
  let i_after = i in
  let check_balance = check_balance_delta ~before:i_before ~after:i_after in
  let* () =
    check_balance ~loc:__LOC__ host (( -- ) Tez_helpers.(fee +! fee +! fee))
  in
  let* () = check_balance ~loc:__LOC__ guest (( -- ) Tez.zero) in
  let check_counter = check_counter_increase ~before:i_before ~after:i_after in
  let* () = check_counter ~loc:__LOC__ host 2 in
  let* () = check_counter ~loc:__LOC__ guest 2 in
  let* () =
    check_operation_results
      ~loc:__LOC__
      op_metadata
      [
        (`Applied, []);
        (`Applied, [`Applied; `Applied; `Applied; `Applied]);
        (`Applied, [`Applied; `Applied; `Applied]);
        (`Applied, [`Applied; `Applied]);
      ]
  in
  let* () = check_storage ~i ~contract:contract1 ~expected:120 in
  let* () = check_storage ~i ~contract:contract2 ~expected:24 in
  check_storage ~i ~contract:contract3 ~expected:6

(** Injects one batch :
    {
    [host] transfers [1 tez] to [guest];
    Hosted by [host]
      {
        [guest] calls [fact(5)]
      };
    }

    Expects: all operations succeed.
*)
let test_transfer_to_guest_before_hosting_guest () =
  let open Lwt_result_syntax in
  let* b, (host, guest, baker) = context_init_3 () in
  let baker_pkh = Context.Contract.pkh baker in
  let policy = Block.By_account baker_pkh in
  let fee = Tez.one in
  let* b, contract = originate_contract ~b host in
  let* op1 = Op.transaction (B b) host guest ~fee Tez.one in
  let* op2_hosted =
    Op.transaction (B b) ~parameters:(param 5) ~fee guest contract Tez.zero
  in
  let* hosted = Op.host (B b) ~host ~guest ~ops:[op2_hosted] in
  let* batch =
    Op.batch_operations
      ~recompute_counters:true
      ~source:host
      (B b)
      [op1; hosted]
  in
  let* i = Incremental.begin_construction ~policy b in
  let i_before = i in
  let* i, op_metadata = Incremental.add_operation_with_metadata i batch in
  let i_after = i in
  let check_balance = check_balance_delta ~before:i_before ~after:i_after in
  let* () =
    check_balance ~loc:__LOC__ host (( -- ) Tez_helpers.(fee +! fee +! one))
  in
  let* () = check_balance ~loc:__LOC__ guest (( ++ ) Tez.one) in
  let check_counter = check_counter_increase ~before:i_before ~after:i_after in
  let* () = check_counter ~loc:__LOC__ host 2 in
  let* () = check_counter ~loc:__LOC__ guest 1 in
  let* () =
    check_operation_results
      ~loc:__LOC__
      op_metadata
      [
        (`Applied, []);
        (`Applied, []);
        (`Applied, [`Applied; `Applied; `Applied; `Applied]);
      ]
  in
  check_storage ~i ~contract ~expected:120

(** Injects one batch :
    {
    Hosted by [host]
      {
        [host] transfers [1 tez] to [guest];
        [guest] calls [fact(5)]
      };
    }

    Expects: all operations succeed.
    (OLD SEMANTICS ONLY)
*)
let test_transfer_to_guest_while_hosting_guest () =
  let open Lwt_result_syntax in
  let* b, (host, guest, baker) = context_init_3 () in
  let baker_pkh = Context.Contract.pkh baker in
  let policy = Block.By_account baker_pkh in
  let fee = Tez.one in
  let* b, contract = originate_contract ~b host in
  let* op1_hosted = Op.transaction (B b) host guest ~fee Tez.one in
  let* op2_hosted =
    Op.transaction (B b) ~parameters:(param 5) ~fee guest contract Tez.zero
  in
  let* hosted = Op.host (B b) ~host ~guest ~ops:[op1_hosted; op2_hosted] in
  let* batch =
    Op.batch_operations ~recompute_counters:true ~source:host (B b) [hosted]
  in
  let* i = Incremental.begin_construction ~policy b in
  let i_before = i in
  let* i, op_metadata = Incremental.add_operation_with_metadata i batch in
  let i_after = i in
  let check_balance = check_balance_delta ~before:i_before ~after:i_after in
  let* () =
    check_balance ~loc:__LOC__ host (( -- ) Tez_helpers.(fee +! fee +! one))
  in
  let* () = check_balance ~loc:__LOC__ guest (( ++ ) Tez.one) in
  let check_counter = check_counter_increase ~before:i_before ~after:i_after in
  let* () = check_counter ~loc:__LOC__ host 2 in
  let* () = check_counter ~loc:__LOC__ guest 1 in
  let* () =
    check_operation_results
      ~loc:__LOC__
      op_metadata
      [
        (`Applied, []);
        (`Applied, []);
        (`Applied, [`Applied; `Applied; `Applied; `Applied]);
      ]
  in
  check_storage ~i ~contract ~expected:120

(** Note: [guest] is not revealed and has no funds before the injection of the operation.

    Injects one batch :
    {
    [host] transfers [1 tez] to [guest];
    Hosted by [host]
      {
        [guest] calls [fact(5)]
      };
    }

    Expects: Fails on validate (empty account).
*)
let test_create_guest_before_hosting_guest () =
  let open Lwt_result_syntax in
  let* b, (host, baker) = context_init_2 () in
  let baker_pkh = Context.Contract.pkh baker in
  let policy = Block.By_account baker_pkh in
  let guest_acc = Account.new_account () in
  let guest = Contract.Implicit guest_acc.pkh in
  let fee = Tez.one in
  let* b, contract = originate_contract ~b host in
  let* op1 = Op.transaction (B b) host guest ~fee Tez.one in
  let* op2_hosted =
    Op.transaction (B b) ~parameters:(param 5) ~fee guest contract Tez.zero
  in
  let* hosted = Op.host (B b) ~host ~guest ~ops:[op2_hosted] in
  let* batch =
    Op.batch_operations
      ~recompute_counters:true
      ~source:host
      (B b)
      [op1; hosted]
  in
  let* i = Incremental.begin_construction ~policy b in
  let i_before = i in
  let* i, op_metadata = Incremental.add_operation_with_metadata i batch in
  let i_after = i in
  let check_balance = check_balance_delta ~before:i_before ~after:i_after in
  let* () =
    check_balance ~loc:__LOC__ host (( -- ) Tez_helpers.(fee +! fee +! one))
  in
  let* () = check_balance ~loc:__LOC__ guest (( ++ ) Tez.one) in
  let check_counter = check_counter_increase ~before:i_before ~after:i_after in
  let* () = check_counter ~loc:__LOC__ host 2 in
  let* () = check_counter ~loc:__LOC__ guest 1 in
  let* () =
    check_operation_results
      ~loc:__LOC__
      op_metadata
      [
        (`Applied, []);
        (`Applied, []);
        (`Applied, [`Applied; `Applied; `Applied; `Applied]);
      ]
  in
  check_storage ~i ~contract ~expected:120

(** Note: [guest] is not revealed and has no funds before the injection of the operation.

    Injects one batch :
    {
    Hosted by [host]
      {
        [host] transfers [1 tez] to [guest];
        [guest] calls [fact(5)]
      };
    }

    Expects: Fails on validate (empty account).
    (OLD SEMANTICS ONLY)
*)
let test_host_create_guest () =
  let open Lwt_result_syntax in
  let* b, (host, baker) = context_init_2 () in
  let baker_pkh = Context.Contract.pkh baker in
  let policy = Block.By_account baker_pkh in
  let guest_acc = Account.new_account () in
  let guest = Contract.Implicit guest_acc.pkh in
  let fee = Tez.one in
  let* b, contract = originate_contract ~b host in
  let* op1_hosted = Op.transaction (B b) host guest ~fee Tez.one in
  let* op2_hosted =
    Op.transaction (B b) ~parameters:(param 5) ~fee guest contract Tez.zero
  in
  let* hosted = Op.host (B b) ~host ~guest ~ops:[op1_hosted; op2_hosted] in
  let* batch =
    Op.batch_operations ~recompute_counters:true ~source:host (B b) [hosted]
  in
  let* i = Incremental.begin_construction ~policy b in
  let i_before = i in
  let* i, op_metadata = Incremental.add_operation_with_metadata i batch in
  let i_after = i in
  let check_balance = check_balance_delta ~before:i_before ~after:i_after in
  let* () =
    check_balance ~loc:__LOC__ host (( -- ) Tez_helpers.(fee +! fee +! one))
  in
  let* () = check_balance ~loc:__LOC__ guest (( ++ ) Tez.one) in
  let check_counter = check_counter_increase ~before:i_before ~after:i_after in
  let* () = check_counter ~loc:__LOC__ host 2 in
  let* () = check_counter ~loc:__LOC__ guest 1 in
  let* () =
    check_operation_results
      ~loc:__LOC__
      op_metadata
      [
        (`Applied, []);
        (`Applied, []);
        (`Applied, [`Applied; `Applied; `Applied; `Applied]);
      ]
  in
  check_storage ~i ~contract ~expected:120

(** Injects one [batch] :
    {
    Hosted by [host]
      {
        [guest] calls [faucet(guest)]
      }
    }

    Expects: all operations succeed.
*)
let test_credit_guest_with_contract_call_in_hosted_batch () =
  let open Lwt_result_syntax in
  let* b, (host, guest, baker) = context_init_3 () in
  let baker_pkh = Context.Contract.pkh baker in
  let policy = Block.By_account baker_pkh in
  let fee = Tez_helpers.of_int 10 in
  let* b, faucet_contract =
    originate_faucet ~b ~credit:(Tez_helpers.of_mutez 1_000_000_000L) host
  in
  let* op1 = Op.transaction (B b) ~fee guest faucet_contract Tez.zero in
  let* hosted = Op.host (B b) ~host ~guest ~ops:[op1] in
  let* batch =
    Op.batch_operations ~recompute_counters:true ~source:host (B b) [hosted]
  in
  let* i = Incremental.begin_construction ~policy b in
  let i_before = i in
  let* i, op_metadata = Incremental.add_operation_with_metadata i batch in
  let i_after = i in
  (* Format.printf
     "%a@.%a@."
     Data_encoding.Json.pp
     Data_encoding.(Json.construct operation_receipt_encoding op_metadata)
     Format.(pp_print_list Incremental.pp_expected_operation_result)
      (Incremental.get_application_result_from_receipt op_metadata) ; *)
  let check_balance = check_balance_delta ~before:i_before ~after:i_after in
  let* () = check_balance ~loc:__LOC__ host (( -- ) fee) in
  let* () = check_balance ~loc:__LOC__ guest (( ++ ) Tez.one) in
  let check_counter = check_counter_increase ~before:i_before ~after:i_after in
  let* () = check_counter ~loc:__LOC__ host 1 in
  let* () = check_counter ~loc:__LOC__ guest 1 in
  check_operation_results
    ~loc:__LOC__
    op_metadata
    [(`Applied, []); (`Applied, [`Applied])]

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
      "Test single-source batch with multiple operations OK"
      `Quick
      test_monosource_multiple_ops;
    Tztest.tztest
      "Test multi-source batch with or semantics with Host manager operation \
       succeeds"
      `Quick
      test_manager_op_before_host_batch;
    Tztest.tztest
      "Test reveal of host before hosting operations"
      `Quick
      test_reveal_host_before_host;
    Tztest.tztest
      "Test reveal guest at start of batch"
      `Quick
      test_reveal_guest_start_batch;
    Tztest.tztest
      "Test reveal guest in middle of batch"
      `Quick
      test_reveal_guest_middle_batch;
    Tztest.tztest
      "Test unrevealed guest in hosted batch"
      `Quick
      test_unrevealed_guest_in_batch;
    Tztest.tztest
      "Test host hosts its own operation in a hosted batch for a guest"
      `Quick
      test_host_op_in_host_batch;
    Tztest.tztest
      "Test transfer to guest before hosting guest"
      `Quick
      test_transfer_to_guest_before_hosting_guest;
    Tztest.tztest
      "Test transfer to guest while hosting guest"
      `Quick
      test_transfer_to_guest_while_hosting_guest;
    Tztest.tztest
      "Test create guest then host guest (in same batch)"
      `Quick
      test_create_guest_before_hosting_guest;
    Tztest.tztest
      "Test host guest that has yet to be created, credit it and host a call \
       both in hosted batch"
      `Quick
      test_host_create_guest;
    Tztest.tztest
      "Test credit guest with contract call in hosted batch"
      `Quick
      test_credit_guest_with_contract_call_in_hosted_batch;
  ]

let () =
  Alcotest_lwt.run ~__FILE__ Protocol.name [("Host operation", tests)]
  |> Lwt_main.run
