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

let originate_contract ~fee ~b source =
  let open Lwt_result_syntax in
  let contract =
    Contract_helpers.load_script
      ~storage:"0"
      "./src/proto_alpha/lib_protocol/test/integration/michelson/contracts/rec_fact.tz"
  in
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

let ( ++ ) a b = Tez_helpers.( +! ) b a

let ( -- ) a b = Tez_helpers.( -! ) b a

let check_balance_delta ~loc ~before ~after account (delta : Tez.t -> Tez.t) =
  let open Lwt_result_syntax in
  let* before = Context.Contract.full_balance (B before) account in
  let* after = Context.Contract.full_balance (B after) account in
  let expected = delta before in
  Assert.equal_tez ~loc expected after

let check_counter_increase ~loc ~before ~after account (delta : int) =
  let open Lwt_result_syntax in
  let* before = Context.Contract.counter (B before) account in
  let* after = Context.Contract.counter (B after) account in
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

let param number =
  let open Op.Micheline in
  Script.lazy_expr @@ strip_locations (Int ((), Z.of_int number))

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
  let fee = Tez_helpers.of_int 10 in
  let* b, contract = originate_contract ~fee ~b host in
  let* op1 =
    Op.transaction (B b) ~parameters:(param 5) ~fee guest contract Tez.zero
  in
  let* batch = Op.host (B b) ~host ~guest ~ops:[op1] in
  let b_before = b in
  let* b = Block.bake ~operation:batch ~policy:(By_account baker_pkh) b in
  let b_after = b in
  let check_balance = check_balance_delta ~before:b_before ~after:b_after in
  let* () = check_balance ~loc:__LOC__ host (( -- ) fee) in
  let* () = check_balance ~loc:__LOC__ guest (( -- ) Tez.zero) in
  let check_counter = check_counter_increase ~before:b_before ~after:b_after in
  let* () = check_counter ~loc:__LOC__ host 1 in
  let* () = check_counter ~loc:__LOC__ guest 1 in
  check_storage ~contract ~b:b_after ~expected:120

(** Injects one [batch] :
    {
    Hosted by [host]
      {
        [guest1] calls [contract1] with [param = 5]
      };
    Hosted by [host]
      {
        [guest2] calls [contract2] with [param = 5]
      };
    }

    Expects: all operations succeed.
*)
let test_multisource_batch_with_host_op () =
  let open Lwt_result_syntax in
  let* b, (host, guest1, guest2, baker) = context_init_4 () in
  let baker_pkh = Context.Contract.pkh baker in
  let fee = Tez_helpers.of_int 10 in
  let* b, contract1 = originate_contract ~fee ~b host in
  let* b, contract2 = originate_contract ~fee ~b host in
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
  let b_before = b in
  let* b = Block.bake ~operation:batch ~policy:(By_account baker_pkh) b in
  let b_after = b in
  let check_balance = check_balance_delta ~before:b_before ~after:b_after in
  let* () = check_balance ~loc:__LOC__ host (( -- ) Tez_helpers.(fee +! fee)) in
  let* () = check_balance ~loc:__LOC__ guest1 (( -- ) Tez.zero) in
  let* () = check_balance ~loc:__LOC__ guest2 (( -- ) Tez.zero) in
  let check_counter = check_counter_increase ~before:b_before ~after:b_after in
  let* () = check_counter ~loc:__LOC__ host 2 in
  let* () = check_counter ~loc:__LOC__ guest1 1 in
  let* () = check_counter ~loc:__LOC__ guest2 1 in
  let* () = check_storage ~contract:contract1 ~b ~expected:120 in
  check_storage ~contract:contract2 ~b ~expected:24

(** Injects two batches :

    [first]:
    {
    Hosted by [host1]
      {
        [guest] calls [fact(5)]
      }
    }

    [second]:
    {
    [host2] transfers [1 tez] to [target];
    Hosted by [host2]
      {
        [guest] calls [fact(4)]
      };
    Hosted by [host2]
      {
        Reveal [target]
      };
    }

    Expects: call fact(4) fails, all other operations succeed. (???)
*)
let test_multisource_batch_with_host_op_or_sem () =
  let open Lwt_result_syntax in
  let* b, (host1, guest, host2, baker) = context_init_4 () in
  let baker_pkh = Context.Contract.pkh baker in
  let target_acc = Account.new_account () in
  let target = Contract.Implicit target_acc.pkh in
  let fee = Tez.one in
  let* b, contract1 = originate_contract ~fee ~b host1 in
  let* b, contract2 = originate_contract ~fee ~b host1 in
  let* op1 = Op.transaction (B b) ~fee host1 target Tez.one in
  let* b =
    Block.bake
      ~policy:(Block.Excluding [Context.Contract.pkh guest])
      b
      ~operation:op1
  in

  let* op1 =
    Op.transaction (B b) ~parameters:(param 5) ~fee guest contract1 Tez.zero
  in
  let* op2 =
    Op.transaction (B b) ~parameters:(param 4) ~fee guest contract2 Tez.zero
  in
  let* first =
    Op.host (B b) ~recompute_counters:true ~host:host1 ~guest ~ops:[op1]
  in
  let* second =
    let* reveal_op = Op.revelation ~fee:Tez.one (B b) target_acc.pk in
    let* hosted = Op.transaction (B b) host2 target ~fee Tez.one in
    let* hosted2 = Op.host (B b) ~host:host2 ~guest ~ops:[op2] in
    let* hosted3 = Op.host (B b) ~host:host2 ~guest:target ~ops:[reveal_op] in
    Op.batch_operations
      ~recompute_counters:true
      ~source:host2
      (B b)
      [hosted; hosted2; hosted3]
  in
  let b_before = b in
  let* b =
    Block.bake ~policy:(By_account baker_pkh) ~operations:[first; second] b
  in
  let b_after = b in
  let check_balance = check_balance_delta ~before:b_before ~after:b_after in
  let* () = check_balance ~loc:__LOC__ host1 (( -- ) fee) in
  let* () =
    check_balance
      ~loc:__LOC__
      host2
      (( -- ) Tez_helpers.(fee +! fee +! fee +! one))
  in
  let* () = check_balance ~loc:__LOC__ guest (( -- ) Tez.zero) in
  let* () = check_balance ~loc:__LOC__ target (( ++ ) Tez.one) in
  let check_counter = check_counter_increase ~before:b_before ~after:b_after in
  let* () = check_counter ~loc:__LOC__ host1 1 in
  let* () = check_counter ~loc:__LOC__ host2 3 in
  let* () = check_counter ~loc:__LOC__ guest 2 in
  let* () = check_counter ~loc:__LOC__ target 1 in
  let* () = check_storage ~b ~contract:contract1 ~expected:120 in
  let* () = check_storage ~b ~contract:contract2 ~expected:0 in
  let* is_revealed = Context.Contract.is_manager_key_revealed (B b) target in
  if not is_revealed then Stdlib.failwith "New contract revelation failed."
  else return_unit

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
  ]

let () =
  Alcotest_lwt.run ~__FILE__ Protocol.name [("Host operation", tests)]
  |> Lwt_main.run
