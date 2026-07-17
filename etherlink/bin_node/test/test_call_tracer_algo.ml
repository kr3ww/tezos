(*****************************************************************************)
(*                                                                           *)
(* SPDX-License-Identifier: MIT                                              *)
(* Copyright (c) 2024 Nomadic Labs, <contact@nomadic-labs.com>               *)
(* Copyright (c) 2024 Functori <contact@functori.com>                        *)
(*                                                                           *)
(*****************************************************************************)

(** Testing
    -------
    Component:    bin_node
    Invocation:   dune exec etherlink/bin_node/test/test_call_tracer_algo.exe
    Subject:      Tests for implementation of call tracer algorithm
    *)

open Evm_node_lib_dev.Tracer.CallTracerRead

type call_mock = {value : string; calls : call_mock list}

module Mock = struct
  let get_next storage counter =
    let open Lwt_result_syntax in
    (* we want to start at the end of the list *)
    let index = List.length storage - 1 - counter in
    if index < 0 then return None
    else
      match List.nth_opt storage index with
      | None -> return None
      | Some (value, depth) -> return (Some ({value; calls = []}, depth))

  let end_call {value; _} call_list = {value; calls = call_list}

  let rec pp_call out {value; calls} =
    Format.fprintf
      out
      "%s[%a]"
      value
      (Format.pp_print_list
         ~pp_sep:(fun out () -> Format.fprintf out "; ")
         pp_call)
      calls

  let check result expected msg =
    match result with
    | Error e ->
        Test.fail
          "Failed to rebuild call trace : %a"
          (Format.pp_print_list pp)
          e
    | Ok res ->
        Check.is_true
          (res = expected)
          ~error_msg:
            (Format.asprintf
               "%s (actual = %a , expected = %a)"
               msg
               pp_call
               res
               pp_call
               expected) ;
        Lwt.return_unit

  let check_failed result msg =
    match result with
    | Ok trace ->
        Test.fail
          "%s ; Managed to rebuild %s"
          msg
          (Format.asprintf "%a" pp_call trace)
    | Error _ -> Lwt.return_unit
end

let register_unit_test =
  Protocol.register_test
    ~__FILE__
    ~uses_client:false
    ~uses_node:false
    ~uses_admin_client:false

let test_top_call =
  register_unit_test
    ~title:"CallTracer: Test with only a top call"
    ~tags:["call_tracer"; "debug"; "top_call"]
    (fun _protocol ->
      let storage = [("A", 0)] in
      let* res = build_calltrace Mock.end_call (Mock.get_next storage) in
      Mock.check res {value = "A"; calls = []} "Should have been empty top call")

let test_order =
  register_unit_test
    ~title:"CallTracer: Test order of children"
    ~tags:["call_tracer"; "debug"; "top_call"]
    (fun _protocol ->
      let expected =
        {
          value = "A";
          calls =
            [
              {value = "B"; calls = []};
              {value = "C"; calls = []};
              {value = "D"; calls = []};
            ];
        }
      in
      let storage = [("B", 1); ("C", 1); ("D", 1); ("A", 0)] in
      let* res = build_calltrace Mock.end_call (Mock.get_next storage) in
      Mock.check res expected "Children should be in order")

let test_rake =
  register_unit_test
    ~title:"CallTracer: Test rake"
    ~tags:["call_tracer"; "debug"; "rake"]
    (fun _protocol ->
      let expected =
        {
          value = "A";
          calls =
            [
              {
                value = "B";
                calls =
                  [
                    {
                      value = "C";
                      calls =
                        [{value = "D"; calls = [{value = "E"; calls = []}]}];
                    };
                  ];
              };
            ];
        }
      in
      let storage = [("E", 4); ("D", 3); ("C", 2); ("B", 1); ("A", 0)] in
      let* res = build_calltrace Mock.end_call (Mock.get_next storage) in
      Mock.check res expected "Should have been equal")

let complex_example =
  {
    value = "A";
    calls =
      [
        {
          value = "B";
          calls = [{value = "C1"; calls = []}; {value = "C2"; calls = []}];
        };
        {value = "D"; calls = []};
      ];
  }

let complex_example2 =
  {
    value = "E";
    calls =
      [
        {
          value = "F";
          calls = [{value = "G1"; calls = []}; {value = "G2"; calls = []}];
        };
        {value = "H"; calls = []};
      ];
  }

let test_complex =
  register_unit_test
    ~title:"CallTracer: Test more complex tree"
    ~tags:["call_tracer"; "debug"; "top_call"]
    (fun _protocol ->
      let storage = [("C1", 2); ("C2", 2); ("B", 1); ("D", 1); ("A", 0)] in
      let* res = build_calltrace Mock.end_call (Mock.get_next storage) in
      Mock.check res complex_example "Should have been equal")

let test_fail_too_many_top_call =
  register_unit_test
    ~title:"CallTracer: Test too many top calls"
    ~tags:["call_tracer"; "debug"; "fail"; "top_call"]
    (fun _protocol ->
      let storage = [("A", 0); ("A", 0)] in
      let* res = build_calltrace Mock.end_call (Mock.get_next storage) in
      Mock.check_failed res "Should have failed")

let test_succeed_trace_block =
  register_unit_test
    ~title:"CallTracer: Test trace block"
    ~tags:["call_tracer"; "debug"; "block"; "top_call"]
    (fun _protocol ->
      let trace1 = [("C1", 2); ("C2", 2); ("B", 1); ("D", 1); ("A", 0)] in
      let trace2 = [("G1", 2); ("G2", 2); ("F", 1); ("H", 1); ("E", 0)] in
      let storage = trace1 @ trace2 in
      let* res = build_calltraces Mock.end_call (Mock.get_next storage) in
      match res with
      | Ok [res1; res2] ->
          let* () =
            Mock.check (Ok res1) complex_example "Couldn't rebuild first trace"
          in
          Mock.check (Ok res2) complex_example2 "Couldn't rebuild second trace"
      | _ -> Test.fail "Could not trace block")

let test_fail_wrong_start_depth =
  register_unit_test
    ~title:"CallTracer: Test wrong start depth"
    ~tags:["call_tracer"; "debug"; "fail"; "depth"]
    (fun _protocol ->
      let storage = [("A", 2)] in
      let* res = build_calltrace Mock.end_call (Mock.get_next storage) in
      Mock.check_failed res "Should have failed")

let test_fail_wrong_depth =
  register_unit_test
    ~title:"CallTracer: Test wrong child depth"
    ~tags:["call_tracer"; "debug"; "fail"; "depth"]
    (fun _protocol ->
      let storage = [("B", 2); ("A", 0)] in
      let* res = build_calltrace Mock.end_call (Mock.get_next storage) in
      Mock.check_failed res "Should have failed")

let test_fail_wrong_depth_2 =
  register_unit_test
    ~title:"CallTracer: Test wrong child depth (deeper)"
    ~tags:["call_tracer"; "debug"; "fail"; "depth"]
    (fun _protocol ->
      let storage = [("C1", 2); ("C2", 3); ("B", 1); ("D", 1); ("A", 0)] in
      let* res = build_calltrace Mock.end_call (Mock.get_next storage) in
      Mock.check_failed res "Should have failed")

let to_string call =
  Data_encoding.Json.to_string
  @@ Data_encoding.Json.construct
       Evm_node_lib_dev_encoding.Tracer_types.CallTracer.output_encoding
       call

let make_string n s = String.concat "" (List.repeat n s)

let make_hex n s =
  Evm_node_lib_dev_encoding.Ethereum_types.Hex (make_string n s)

let test_decoding_rlp =
  register_unit_test
    ~title:"CallTracer: Test decoding call"
    ~tags:["call_tracer"; "debug"; "encoding"; "rlp"]
    (fun _protocol ->
      let open Evm_node_lib_dev_encoding.Tracer_types in
      let open Evm_node_lib_dev_encoding.Ethereum_types in
      let bytes =
        Hex.to_bytes
          (`Hex
             "f8d88443414c4c941919191919191919191919191919191919191919d5941919191919191919191919191919191919191919a03dd5030000000000000000000000000000000000000000000000000000000000c988881300000000000088881300000000000083000102c483000102c483000102f861f85ff85d941919191919191919191919191919191919191919f842a01919191919191919191919191919191919191919191919191919191919191919a00d0d0d0d0d0d0d0d0d0d0d0d0d0d0d0d0d0d0d0d0d0d0d0d0d0d0d0d0d0d0d0d83000102820200")
      in
      (*
        Comes from the following rust:

        let logs = Log {
            address: H160::from([25; 20]),
            topics: vec![H256::from([25; 32]), H256::from([13; 32])],
            data: vec![0x00, 0x01, 0x02],
        };
        let call_trace = CallTrace {
            type_: "CALL".into(),
            from: H160::from([25; 20]),
            to: Some(H160::from([25; 20])),
            value: U256::from(251197),
            gas: Some(5000),
            gas_used: 5000,
            input: vec![0x00, 0x01, 0x02],
            output: Some(vec![0x00, 0x01, 0x02]),
            error: Some(vec![0x00, 0x01, 0x02]),
            revert_reason: None,
            logs: Some(vec![logs]),
        };*)
      let logs =
        Some
          [
            CallTracer.
              {
                address = Address (Hex (make_string 20 "19"));
                topics = [make_hex 32 "19"; make_hex 32 "0d"];
                data = Hex "000102";
                position = None;
              };
          ]
      in
      let expected =
        CallTracer.
          {
            calls = [];
            type_ = "CALL";
            from = Address (Hex (make_string 20 "19"));
            to_ = Some (Address (Hex (make_string 20 "19")));
            value = Z.of_int 251197;
            gas = Some (Z.of_int 5000);
            gas_used = Z.of_int 5000;
            input = Hex "000102";
            output = Some (Hex "000102");
            error = Some "\000\001\002";
            revert_reason = None;
            logs;
          }
      in
      let expected_depth = 2 in
      match
        CallTracer.decode_call
          (Option.value bytes ~default:(Bytes.of_string "\x01"))
      with
      | Error e ->
          Test.fail "Failed to rebuild call %a" (Format.pp_print_list pp) e
      | Ok (call, depth) ->
          Check.(
            (depth = expected_depth)
              int
              ~error_msg:"wrong depth, expected %R but got %L") ;
          Check.is_true
            (call = expected)
            ~error_msg:
              (Format.asprintf
                 "error decoding call, expected \n%s \n but got \n%s "
                 (to_string expected)
                 (CallTracer.to_string call)) ;
          Lwt.return_unit)

let _test_decoding_rlp_min =
  register_unit_test
    ~title:"CallTracer: Test decoding call with few values"
    ~tags:["call_tracer"; "debug"; "encoding"; "rlp"]
    (fun _protocol ->
      let open Evm_node_lib_dev_encoding.Tracer_types in
      let open Evm_node_lib_dev_encoding.Ethereum_types in
      let bytes =
        Hex.to_bytes
          (`Hex
             "f8518443414c4c941919191919191919191919191919191919191919c0a03dd5030000000000000000000000000000000000000000000000000000000000c088881300000000000083000102c0c0c0c0820200")
      in
      (*
        Comes from the following rust:

        let call_trace_none = CallTrace {
            type_: "CALL".into(),
            from: H160::from([25; 20]),
            to: None,
            value: U256::from(251197),
            gas: None,
            gas_used: 5000,
            input: vec![0x00, 0x01, 0x02],
            output: None,
            error: None,
            revert_reason: None,
            logs: None,
            depth: 2,
        };
        *)
      let expected =
        CallTracer.
          {
            calls = [];
            type_ = "CALL";
            from = Address (Hex (make_string 20 "19"));
            to_ = Some (Address (Hex (make_string 20 "19")));
            value = Z.of_int 251197;
            gas = Some (Z.of_int 5000);
            gas_used = Z.of_int 5000;
            input = Hex "000102";
            output = Some (Hex "000102");
            error = Some "\000\001\002";
            revert_reason = None;
            logs = None;
          }
      in
      let expected_depth = 2 in
      match
        CallTracer.decode_call
          (Option.value bytes ~default:(Bytes.of_string "\x01"))
      with
      | Error e ->
          Test.fail "Failed to rebuild call %a" (Format.pp_print_list pp) e
      | Ok (call, depth) ->
          Check.(
            (depth = expected_depth)
              int
              ~error_msg:"wrong depth, expected %R but got %L") ;
          Check.is_true
            (call = expected)
            ~error_msg:
              (Format.asprintf
                 "error decoding call, expected \n%s \n but got \n%s "
                 (to_string expected)
                 (CallTracer.to_string call)) ;
          Lwt.return_unit)

let test_decoding_rlp_revert_reason =
  register_unit_test
    ~title:"CallTracer: Test decoding call with a revert reason"
    ~tags:["call_tracer"; "debug"; "encoding"; "rlp"; "revert_reason"]
    (fun _protocol ->
      let open Evm_node_lib_dev_encoding.Tracer_types in
      let open Evm_node_lib_dev_encoding.Ethereum_types in
      let bytes =
        Hex.to_bytes
          (`Hex
             "f901258443414c4c941919191919191919191919191919191919191919d5941919191919191919191919191919191919191919a03dd5030000000000000000000000000000000000000000000000000000000000c988881300000000000088881300000000000083000102f84bb84908c379a0000000000000000000000000000000000000000000000000000000000000002000000000000000000000000000000000000000000000000000000000000000056572726f72c9885265766572746564f861f85ff85d941919191919191919191919191919191919191919f842a01919191919191919191919191919191919191919191919191919191919191919a00d0d0d0d0d0d0d0d0d0d0d0d0d0d0d0d0d0d0d0d0d0d0d0d0d0d0d0d0d0d0d0d83000102820200")
      in
      (*
        Comes from the following rust:

        let logs = Log {
            address: H160::from([25; 20]),
            topics: vec![H256::from([25; 32]), H256::from([13; 32])],
            data: vec![0x00, 0x01, 0x02],
        };
        let call_trace = CallTrace {
            type_: "CALL".into(),
            from: H160::from([25; 20]),
            to: Some(H160::from([25; 20])),
            value: U256::from(251197),
            gas: Some(5000),
            gas_used: 5000,
            input: vec![0x00, 0x01, 0x02],
            output: Some("08c379a0000000000000000000000000000000000000000000000000000000000000002000000000000000000000000000000000000000000000000000000000000000056572726f72"),
            error: Some("Reverted"),
            logs: Some(vec![logs]),
        };*)
      let logs =
        Some
          [
            CallTracer.
              {
                address = Address (Hex (make_string 20 "19"));
                topics = [make_hex 32 "19"; make_hex 32 "0d"];
                data = Hex "000102";
                position = None;
              };
          ]
      in
      let expected =
        CallTracer.
          {
            calls = [];
            type_ = "CALL";
            from = Address (Hex (make_string 20 "19"));
            to_ = Some (Address (Hex (make_string 20 "19")));
            value = Z.of_int 251197;
            gas = Some (Z.of_int 5000);
            gas_used = Z.of_int 5000;
            input = Hex "000102";
            output =
              Some
                (Hex
                   "08c379a0000000000000000000000000000000000000000000000000000000000000002000000000000000000000000000000000000000000000000000000000000000056572726f72");
            error = Some "execution reverted";
            revert_reason = Some "error";
            logs;
          }
      in
      let expected_depth = 2 in
      match
        CallTracer.decode_call
          (Option.value bytes ~default:(Bytes.of_string "\x01"))
      with
      | Error e ->
          Test.fail "Failed to rebuild call %a" (Format.pp_print_list pp) e
      | Ok (call, depth) ->
          Check.(
            (depth = expected_depth)
              int
              ~error_msg:"wrong depth, expected %R but got %L") ;
          Check.is_true
            (call = expected)
            ~error_msg:
              (Format.asprintf
                 "error decoding call, expected \n%s \n but got \n%s "
                 (to_string expected)
                 (CallTracer.to_string call)) ;
          Lwt.return_unit)

let test_decoding_rlp_truncated_revert_reason =
  register_unit_test
    ~title:"CallTracer: Test decoding call with a truncated revert reason"
    ~tags:
      ["call_tracer"; "debug"; "encoding"; "rlp"; "revert_reason"; "truncated"]
    (fun _protocol ->
      let open Evm_node_lib_dev_encoding.Tracer_types in
      let open Evm_node_lib_dev_encoding.Ethereum_types in
      (* This is a call trace where the output starts with the Error(string)
         selector (08c379a0) but the ABI data is truncated: only the offset
         word is present, the size word is missing. This should NOT cause
         a decoding error -- instead the revert_reason should fall back to
         the raw hex representation of the output. *)
      let bytes =
        Hex.to_bytes
          (`Hex
             "f89c8443414c4c941919191919191919191919191919191919191919d5941919191919191919191919191919191919191919a03dd5030000000000000000000000000000000000000000000000000000000000c988881300000000000088881300000000000083000102e5a408c379a00000000000000000000000000000000000000000000000000000000000000020c9885265766572746564c0820200")
      in
      let expected =
        CallTracer.
          {
            calls = [];
            type_ = "CALL";
            from = Address (Hex (make_string 20 "19"));
            to_ = Some (Address (Hex (make_string 20 "19")));
            value = Z.of_int 251197;
            gas = Some (Z.of_int 5000);
            gas_used = Z.of_int 5000;
            input = Hex "000102";
            output =
              Some
                (Hex
                   "08c379a00000000000000000000000000000000000000000000000000000000000000020");
            error = Some "execution reverted";
            revert_reason =
              Some
                "08c379a00000000000000000000000000000000000000000000000000000000000000020";
            logs = None;
          }
      in
      let expected_depth = 2 in
      match
        CallTracer.decode_call
          (Option.value bytes ~default:(Bytes.of_string "\x01"))
      with
      | Error e ->
          Test.fail
            "Failed to rebuild call (truncated revert should not fail) %a"
            (Format.pp_print_list pp)
            e
      | Ok (call, depth) ->
          Check.(
            (depth = expected_depth)
              int
              ~error_msg:"wrong depth, expected %R but got %L") ;
          Check.is_true
            (call = expected)
            ~error_msg:
              (Format.asprintf
                 "error decoding call, expected \n%s \n but got \n%s "
                 (to_string expected)
                 (CallTracer.to_string call)) ;
          Lwt.return_unit)

(* Directly exercises [CallTracer.decode_logs] on both wire shapes:
   - the legacy 3-item list [address; topics; data] -> position = None;
   - the current 4-item list [address; topics; data; position] where position
     is a little-endian u32 -> position = Some.
   This mirrors the Rust encoder (see
   [etherlink/kernel_latest/revm/src/inspectors/call_tracer.rs]).

   PAIRED TEST: the 4-item case below uses the position value 258 (LE bytes
   [0x02; 0x01; 0x00; 0x00]), the SAME value and bytes asserted by the Rust
   encode test [call_trace_log_encodes_position_le] in
   [etherlink/kernel_latest/revm/src/inspectors/call_tracer.rs]. Keeping the
   value in sync means a future divergence in the u32 endianness convention
   (this decoder vs. the Rust encoder) is caught on at least one side. *)
let test_decode_logs_arities =
  register_unit_test
    ~title:"CallTracer: Test decode_logs on 3-item and 4-item logs"
    ~tags:["call_tracer"; "debug"; "encoding"; "rlp"; "position"]
    (fun _protocol ->
      let open Evm_node_lib_dev_encoding.Tracer_types in
      let open Evm_node_lib_dev_encoding.Ethereum_types in
      let module Rlp = Evm_node_lib_dev_encoding.Rlp in
      let address_bytes = Bytes.make 20 '\x19' in
      let topic0 = Bytes.make 32 '\x19' in
      let topic1 = Bytes.make 32 '\x0d' in
      let data = Bytes.of_string "\000\001\002" in
      let topics_item = Rlp.List [Rlp.Value topic0; Rlp.Value topic1] in
      let expected_address = Address (Hex (make_string 20 "19")) in
      let expected_topics = [make_hex 32 "19"; make_hex 32 "0d"] in
      let expected_data = Hex "000102" in
      (* 3-item (legacy) -> position None *)
      let legacy_item =
        Rlp.List [Rlp.Value address_bytes; topics_item; Rlp.Value data]
      in
      let* () =
        match CallTracer.decode_logs legacy_item with
        | Error e ->
            Test.fail
              "Failed to decode 3-item log: %a"
              (Format.pp_print_list pp)
              e
        | Ok log ->
            Check.is_true
              (log
              = CallTracer.
                  {
                    address = expected_address;
                    topics = expected_topics;
                    data = expected_data;
                    position = None;
                  })
              ~error_msg:"3-item log should decode with position = None" ;
            Lwt.return_unit
      in
      (* 4-item -> position (Some 258) ; 258 = 0x00000102 encoded LE as the u32
         bytes [02; 01; 00; 00] (matching the Rust encoder). *)
      let position_le = Bytes.of_string "\002\001\000\000" in
      let new_item =
        Rlp.List
          [
            Rlp.Value address_bytes;
            topics_item;
            Rlp.Value data;
            Rlp.Value position_le;
          ]
      in
      let* () =
        match CallTracer.decode_logs new_item with
        | Error e ->
            Test.fail
              "Failed to decode 4-item log: %a"
              (Format.pp_print_list pp)
              e
        | Ok log ->
            Check.is_true
              (log
              = CallTracer.
                  {
                    address = expected_address;
                    topics = expected_topics;
                    data = expected_data;
                    position = Some (Qty (Z.of_int 258));
                  })
              ~error_msg:"4-item log should decode with position = Some 0x102" ;
            Lwt.return_unit
      in
      (* Negative: a 2-item list is not a valid log encoding. *)
      let bad_item = Rlp.List [Rlp.Value address_bytes; topics_item] in
      match CallTracer.decode_logs bad_item with
      | Ok _ -> Test.fail "2-item list should not decode as a log"
      | Error _ -> Lwt.return_unit)

let protocols = Protocol.all

let () =
  test_top_call protocols ;
  test_order protocols ;
  test_rake protocols ;
  test_complex protocols ;
  test_fail_too_many_top_call protocols ;
  test_succeed_trace_block protocols ;
  test_fail_wrong_start_depth protocols ;
  test_fail_wrong_depth protocols ;
  test_fail_wrong_depth_2 protocols ;
  test_decoding_rlp protocols ;
  test_decoding_rlp_revert_reason protocols ;
  test_decoding_rlp_truncated_revert_reason protocols ;
  test_decode_logs_arities protocols ;
  ()

let () = Test.run ()
