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
    Invocation:   dune exec etherlink/bin_node/test/main.exe -- --file test_call_tracer_algo.ml
    Subject:      Tests for implementation of call tracer algorithm
    *)

let register_unit_test =
  Protocol.register_test
    ~__FILE__
    ~uses_client:false
    ~uses_node:false
    ~uses_admin_client:false

let to_string call =
  Data_encoding.Json.to_string
  @@ Data_encoding.Json.construct
       Evm_node_lib_dev_encoding.Tracer_types.CallTracer.output_encoding
       call

let make_string n s = String.concat "" (List.repeat n s)

let make_hex n s =
  Evm_node_lib_dev_encoding.Ethereum_types.Hex (make_string n s)

let test_decoding_address =
  register_unit_test
    ~title:"Test decoding address"
    ~tags:["encoding"; "address"]
    (fun _protocol ->
      let open Evm_node_lib_dev_encoding in
      let (Address (Hex address)) =
        Data_encoding.Json.destruct
          Ethereum_types.address_encoding
          (`String
            "0x000000000000000000000000000000000000000000000000000000000000000000")
      in
      Check.((address = "0x0000") string)
        ~error_msg:"Should have decoded 0 address" ;
      Lwt.return_unit)

let test_decoding_rlp =
  register_unit_test
    ~title:": Test decoding call"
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

let protocols = Protocol.all

let () =
  test_decoding_address protocols ;
  test_decoding_rlp protocols ;
  ()
