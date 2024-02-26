(*****************************************************************************)
(*                                                                           *)
(* Open Source License                                                       *)
(* Copyright (c) 2023 Nomadic Labs <contact@nomadic-labs.com>                *)
(* Copyright (c) 2024 Functori, <contact@functori.com>                       *)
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

(** Testing
    -------
    Component:    Bin_evm_node
    Invocation:   dune exec etherlink/bin_evm_node/test/main.exe -- --file test_rlp.ml
    Subject:      Tests for the RLP encoder/decoder
*)

open Evm_node_lib_dev_encoding
open Rlp
open Ethereum_types

let decode_value s =
  match String.remove_prefix ~prefix:"#" s with
  | Some bigint -> Value (Z.of_string bigint |> encode_z)
  | None -> Value (Bytes.of_string s)

let rec decode_rlp_in_vector = function
  | `A l ->
      let items = List.map decode_rlp_in_vector l in
      List items
  | `String s -> decode_value s
  | `Float f -> Value (encode_int (Int.of_float f))
  | _ -> Test.fail "Illformed JSON test vector"

let decode_maybe_invalid_rlp = function
  | `String "INVALID" -> None
  | json -> Some (decode_rlp_in_vector json)

let decode_out_in_vector out =
  let (Hex stripped) = Ethereum_types.hex_of_string out in
  match Hex.to_bytes (`Hex stripped) with
  | Some b -> b
  | None -> Test.fail "Illformed JSON test vector"

let read_test_vector filename =
  let file = read_file Filename.(concat (dirname __FILE__) filename) in
  let json = Data_encoding.Json.from_string file in
  let read_test = function
    | testname, `O [("in", rlp); ("out", `String bytes)] ->
        (testname, decode_maybe_invalid_rlp rlp, decode_out_in_vector bytes)
    | _ -> Test.fail "Illformed JSON test vector"
  in
  match json with
  | Ok (`O fields) -> List.map read_test fields
  | _ -> Test.fail "Illformed JSON test vector"

let examples_from_specification =
  let bs = Bytes.of_string in
  let value s = Value (bs s) in
  [
    (value "dog", bs "\x83dog");
    (List [value "cat"; value "dog"], bs "\xc8\x83cat\x83dog");
    (value "", bs "\x80");
    (* Check that 0 is encoded as the empty bytes. *)
    (Value (encode_int 0), bs "\x80");
    (List [], bs "\xc0");
    (value "\x00", bs "\x00");
    (value "\x0f", bs "\x0f");
    (value "\x04\x00", bs "\x82\x04\x00");
    ( List [List []; List [List []]; List [List []; List [List []]]],
      bs "\xc7\xc0\xc1\xc0\xc3\xc0\xc1\xc0" );
    ( value "Lorem ipsum dolor sit amet, consectetur adipisicing elit",
      bs "\xb8\x38Lorem ipsum dolor sit amet, consectetur adipisicing elit" );
  ]

let rlp_typ = Check.equalable pp ( = )

let bytes_typ = Check.(convert Hex.of_bytes (equalable Hex.pp Stdlib.( = )))

let check testname rlp bytes =
  let error_msg = Format.sprintf "Test `%s`: expected %%R, got %%L." testname in
  let check_encode rlp expected =
    match rlp with
    | Some rlp ->
        let encoded = encode rlp in
        Check.((encoded = expected) bytes_typ ~error_msg)
    | None -> ()
  in
  let check_decode bytes expected =
    let decoded =
      try decode bytes |> Option.of_result
      with e ->
        let bt = Printexc.get_backtrace () in
        Format.printf "Test: %s, Backtrace:\n%s\n%!" testname bt ;
        raise e
    in
    match expected with
    | Some expected ->
        Check.((decoded = Some expected) (option rlp_typ) ~error_msg)
    | None ->
        if decoded <> None then
          Test.fail
            "Test '%s': decoding is expected to fail, but got %a"
            testname
            (Format.pp_print_option
               ~none:(fun ppf () -> Format.fprintf ppf "None")
               pp)
            decoded
  in
  check_encode rlp bytes ;
  check_decode bytes rlp

let test_examples () =
  List.iter
    (fun (rlp, bytes) -> check "specification" (Some rlp) bytes)
    examples_from_specification

let test_canonical_valid_vectors () =
  let valid_tests = read_test_vector "rlptest.json" in
  List.iter (fun (testname, rlp, bytes) -> check testname rlp bytes) valid_tests

let test_canonical_invalid_vectors () =
  let valid_tests = read_test_vector "invalidRLPTest.json" in
  List.iter (fun (testname, rlp, bytes) -> check testname rlp bytes) valid_tests

let expect_block =
  (* { "number": "0x0",
       "hash":
         "0x4c90e8045e1390cc3c4cf5787185989d40e070c04558e3f914b4989f620c1919",
       "parentHash":
         "0xffffffffffffffffffffffffffffffffffffffffffffffffffffffffffffffff",
       "nonce": "0x0000000000000000",
       "sha3Uncles":
         "0x1dcc4de8dec75d7aab85b567b6ccd41ad312451b948a7413f0a142fd40d49347",
       "logsBloom":
         "0x000000000000000000000000000000000000000000000000000000000000000000
         000000000000000000000000000000000000000000000000000000000000000000000
         000000000000000000000000000000000000000000000000000000000000000000000
         000000000000000000000000000000000000000000000000000000000000000000000
         000000000000000000000000000000000000000000000000000000000000000000000
         000000000000000000000000000000000000000000000000000000000000000000000
         000000000000000000000000000000000000000000000000000000000000000000000
         00000000000000000000000000000000",
       "transactionsRoot":
         "0x3030303030303030303030303030303030303030303030303030303030303030",
       "stateRoot":
         "0x3030303030303030303030303030303030303030303030303030303030303030",
       "receiptsRoot":
         "0x3030303030303030303030303030303030303030303030303030303030303030",
       "miner": "0x0000000000000000000000000000000000000000", "difficulty": "0x0",
       "totalDifficulty": "0x0", "extraData": "0x", "size": "0x1fa",
       "gasLimit": "0x0", "gasUsed": "0x0", "timestamp": "0x0",
       "transactions": [], "uncles": [] } *)
  let hash =
    Block_hash
      (Hex "4c90e8045e1390cc3c4cf5787185989d40e070c04558e3f914b4989f620c1919")
  in
  let sha3Uncles =
    Hash
      (Hex "1dcc4de8dec75d7aab85b567b6ccd41ad312451b948a7413f0a142fd40d49347")
  in
  let transactionRoot =
    Hash
      (Hex "3030303030303030303030303030303030303030303030303030303030303030")
  in
  {
    hash;
    sha3Uncles;
    transactionRoot;
    number = Block_height Z.zero;
    parent = Block_hash (Hex (String.make 64 'f'));
    nonce = Hex (String.make 16 '0');
    logsBloom = Hex (String.make 512 '0');
    stateRoot = transactionRoot;
    receiptRoot = transactionRoot;
    miner = Hex (String.make 40 '0');
    difficulty = Qty Z.zero;
    totalDifficulty = Qty Z.zero;
    extraData = Hex "";
    size = Qty (Z.of_int 506);
    gasLimit = Qty Z.zero;
    gasUsed = Qty Z.zero;
    timestamp = Qty Z.zero;
    transactions = TxHash [];
    uncles = [];
  }

let expect_transaction_receipt =
  (* TransactionReceipt {
         hash: 0x0000000000000000000000000000000000000000000000000000000000000000,
         ],
         index: 15,
         block_number: 42,
         from: 0x3535353535353535353535353535353535353535,
         to: None,
         cumulative_gas_used: 1252345235,
         effective_gas_price: 47457345,
         gas_used: 474573452,
         contract_address: Some(
             0x4335353535353535353535353535353535353543,
         ),
         logs: [],
         logs_bloom: 0x00000000000000000000000000000000000000000000000000000000000
         0000000000000000000000000000000000000000000000000000000000000000000000000
         0000000000000000000000000000000000000000000000000000000000000000000000000
         0000000000000000000000000000000000000000000000000000000000000000000000000
         0000000000000000000000000000000000000000000000000000000000000000000000000
         0000000000000000000000000000000000000000000000000000000000000000000000000
         0000000000000000000000000000000000000000000000000000000000000000000000000
         000000000000000,
         type_: Legacy,
         status: Success,
     } *)
  let from = Address (Hex "3535353535353535353535353535353535353535") in
  let blockHash =
    Block_hash
      (Hex "4c90e8045e1390cc3c4cf5787185989d40e070c04558e3f914b4989f620c1919")
  in
  let contractAddress =
    Some (Address (Hex "4335353535353535353535353535353535353543"))
  in

  {
    blockHash;
    from;
    contractAddress;
    transactionHash = Hash (Hex (String.make 64 '0'));
    transactionIndex = Qty (Z.of_int 15);
    blockNumber = Qty (Z.of_int 42);
    to_ = None;
    cumulativeGasUsed = Qty (Z.of_int 1252345235);
    effectiveGasPrice = Qty (Z.of_int 47457345);
    gasUsed = Qty (Z.of_int 474573452);
    logs = [];
    logsBloom = Hex (String.make 512 '0');
    type_ = Qty Z.zero;
    status = Qty Z.one;
  }

let expect_transaction_object =
  (* block_number: 532532,
        from: 0x3535353535353535353535353535353535353535,
        gas_used: 32523,
        gas_price: 100432432,
        hash: [5,5,5,5,5,5,5,5,5,5,5,5,5,5,5,5,5,5,5,5,5,5,5,5,5,5,5,5,5,5,5,5,],
        input: [],
        nonce: 8888,
        to: Some(
            0x3635353535353535353535353535353535353536,
        ),
        index: 15,
        value: 0,
        signature: Some(
            TxSignature {
                v: 37,
                r: 0x0000000000000000000000000000000000000000000000000000000000000001,
                s: 0x0000000000000000000000000000000000000000000000000000000000000002,
            },
        ),
     } *)
  let blockHash =
    Block_hash
      (Hex "4c90e8045e1390cc3c4cf5787185989d40e070c04558e3f914b4989f620c1919")
  in
  let from = Address (Hex "3535353535353535353535353535353535353535") in
  let hash =
    Hash
      (Hex "0505050505050505050505050505050505050505050505050505050505050505")
  in
  let to_ = Some (Address (Hex "3635353535353535353535353535353535353536")) in
  let r =
    Hash
      (Hex "0000000000000000000000000000000000000000000000000000000000000001")
  in
  let s =
    Hash
      (Hex "0000000000000000000000000000000000000000000000000000000000000002")
  in

  {
    blockHash;
    from;
    hash;
    to_;
    blockNumber = Qty (Z.of_int 532532);
    gas = Qty (Z.of_int 32523);
    gasPrice = Qty (Z.of_int 100432432);
    input = Hash (Hex "");
    nonce = Qty (Z.of_int 8888);
    transactionIndex = Qty (Z.of_int 15);
    value = Qty Z.zero;
    v = Qty (Z.of_int 37);
    r;
    s;
  }

module TestV0 = struct
  let block () =
    let hex_string =
      "f901f7a00000000000000000000000000000000000000000000000000000000000000000a04c90e8045e1390cc3c4cf5787185989d40e070c04558e3f914b4989f620c1919a0ffffffffffffffffffffffffffffffffffffffffffffffffffffffffffffffffb9010000000000000000000000000000000000000000000000000000000000000000000000000000000000000000000000000000000000000000000000000000000000000000000000000000000000000000000000000000000000000000000000000000000000000000000000000000000000000000000000000000000000000000000000000000000000000000000000000000000000000000000000000000000000000000000000000000000000000000000000000000000000000000000000000000000000000000000000000000000000000000000000000000000000000000000000000000000000000000000000000000000000000000000000000000000000a03030303030303030303030303030303030303030303030303030303030303030a03030303030303030303030303030303030303030303030303030303030303030a03030303030303030303030303030303030303030303030303030303030303030808080c0a00000000000000000000000000000000000000000000000000000000000000000880000000000000000"
    in

    match Hex.to_bytes (`Hex hex_string) with
    | Some bytes ->
        let block = Ethereum_types.block_from_rlp bytes in
        if block = expect_block then ()
        else Test.fail "Block's RLP decoding doesn't match the expected one"
    | None -> Test.fail "Failed to decode hex in %s" __FUNCTION__

  let transaction_receipt () =
    let hex_string =
      "F901D7A000000000000000000000000000000000000000000000000000000000000000000FA02A0000000000000000000000000000000000000000000000000000000000000094353535353535353535353535353535353535353580A09345A54A00000000000000000000000000000000000000000000000000000000A04124D40200000000000000000000000000000000000000000000000000000000A08C6A491C00000000000000000000000000000000000000000000000000000000944335353535353535353535353535353535353543C0B90100000000000000000000000000000000000000000000000000000000000000000000000000000000000000000000000000000000000000000000000000000000000000000000000000000000000000000000000000000000000000000000000000000000000000000000000000000000000000000000000000000000000000000000000000000000000000000000000000000000000000000000000000000000000000000000000000000000000000000000000000000000000000000000000000000000000000000000000000000000000000000000000000000000000000000000000000000000000000000000000000000000000000000000000000000000008001"
    in

    match Hex.to_bytes (`Hex hex_string) with
    | Some bytes ->
        let blockHash =
          Block_hash
            (Hex
               "4c90e8045e1390cc3c4cf5787185989d40e070c04558e3f914b4989f620c1919")
        in
        let transaction_receipt =
          Ethereum_types.transaction_receipt_from_rlp blockHash bytes
        in
        if transaction_receipt = expect_transaction_receipt then ()
        else
          Test.fail
            "Transaction receipt's RLP decoding doesn't match the expected one"
    | None -> Test.fail "Failed to decode hex in %s" __FUNCTION__

  let transaction_object () =
    let hex_string =
      "F9011FA03420080000000000000000000000000000000000000000000000000000000000943535353535353535353535353535353535353535A00B7F000000000000000000000000000000000000000000000000000000000000A0307AFC0500000000000000000000000000000000000000000000000000000000A005050505050505050505050505050505050505050505050505050505050505058088B8220000000000009436353535353535353535353535353535353535360FA00000000000000000000000000000000000000000000000000000000000000000822500A00000000000000000000000000000000000000000000000000000000000000001A00000000000000000000000000000000000000000000000000000000000000002"
    in
    match Hex.to_bytes (`Hex hex_string) with
    | Some bytes ->
        let blockHash =
          Block_hash
            (Hex
               "4c90e8045e1390cc3c4cf5787185989d40e070c04558e3f914b4989f620c1919")
        in
        let transaction_object =
          Ethereum_types.transaction_object_from_rlp blockHash bytes
        in

        if transaction_object = expect_transaction_object then ()
        else
          Test.fail
            "Transaction object's RLP decoding doesn't match the expected one"
    | None -> Test.fail "Failed to decode hex in %s" __FUNCTION__
end

module TestV1 = struct
  let block () =
    let hex_string =
      "01f901f7a00000000000000000000000000000000000000000000000000000000000000000a04c90e8045e1390cc3c4cf5787185989d40e070c04558e3f914b4989f620c1919a0ffffffffffffffffffffffffffffffffffffffffffffffffffffffffffffffffb9010000000000000000000000000000000000000000000000000000000000000000000000000000000000000000000000000000000000000000000000000000000000000000000000000000000000000000000000000000000000000000000000000000000000000000000000000000000000000000000000000000000000000000000000000000000000000000000000000000000000000000000000000000000000000000000000000000000000000000000000000000000000000000000000000000000000000000000000000000000000000000000000000000000000000000000000000000000000000000000000000000000000000000000000000000000000a03030303030303030303030303030303030303030303030303030303030303030a03030303030303030303030303030303030303030303030303030303030303030a03030303030303030303030303030303030303030303030303030303030303030808080c0a00000000000000000000000000000000000000000000000000000000000000000880000000000000000"
    in

    match Hex.to_bytes (`Hex hex_string) with
    | Some bytes ->
        let block = Ethereum_types.block_from_rlp bytes in
        if block = expect_block then ()
        else Test.fail "Block's RLP decoding doesn't match the expected one"
    | None -> Test.fail "Failed to decode hex in %s" __FUNCTION__

  let transaction_receipt () =
    let hex_string =
      "01F901D7A000000000000000000000000000000000000000000000000000000000000000000FA02A0000000000000000000000000000000000000000000000000000000000000094353535353535353535353535353535353535353580A09345A54A00000000000000000000000000000000000000000000000000000000A04124D40200000000000000000000000000000000000000000000000000000000A08C6A491C00000000000000000000000000000000000000000000000000000000944335353535353535353535353535353535353543C0B90100000000000000000000000000000000000000000000000000000000000000000000000000000000000000000000000000000000000000000000000000000000000000000000000000000000000000000000000000000000000000000000000000000000000000000000000000000000000000000000000000000000000000000000000000000000000000000000000000000000000000000000000000000000000000000000000000000000000000000000000000000000000000000000000000000000000000000000000000000000000000000000000000000000000000000000000000000000000000000000000000000000000000000000000000000000008001"
    in
    match Hex.to_bytes (`Hex hex_string) with
    | Some bytes ->
        let blockHash =
          Block_hash
            (Hex
               "4c90e8045e1390cc3c4cf5787185989d40e070c04558e3f914b4989f620c1919")
        in
        let transaction_receipt =
          Ethereum_types.transaction_receipt_from_rlp blockHash bytes
        in
        if transaction_receipt = expect_transaction_receipt then ()
        else
          Test.fail
            "Transaction receipt's RLP decoding doesn't match the expected one"
    | None -> Test.fail "Failed to decode hex in %s" __FUNCTION__

  let transaction_object () =
    let hex_string =
      "01F9011FA03420080000000000000000000000000000000000000000000000000000000000943535353535353535353535353535353535353535A00B7F000000000000000000000000000000000000000000000000000000000000A0307AFC0500000000000000000000000000000000000000000000000000000000A005050505050505050505050505050505050505050505050505050505050505058088B8220000000000009436353535353535353535353535353535353535360FA00000000000000000000000000000000000000000000000000000000000000000822500A00000000000000000000000000000000000000000000000000000000000000001A00000000000000000000000000000000000000000000000000000000000000002"
    in
    match Hex.to_bytes (`Hex hex_string) with
    | Some bytes ->
        let blockHash =
          Block_hash
            (Hex
               "4c90e8045e1390cc3c4cf5787185989d40e070c04558e3f914b4989f620c1919")
        in
        let transaction_object =
          Ethereum_types.transaction_object_from_rlp blockHash bytes
        in
        if transaction_object = expect_transaction_object then ()
        else
          Test.fail
            "Transaction object's RLP decoding doesn't match the expected one"
    | None -> Test.fail "Failed to decode hex in %s" __FUNCTION__
end

let tests =
  [
    ( "RLP",
      [
        ("test RLP block V0", `Quick, TestV0.block);
        ("test RLP transaction receipt V0", `Quick, TestV0.transaction_receipt);
        ("test RLP transaction object V0", `Quick, TestV0.transaction_object);
        ("test RLP block V1", `Quick, TestV1.block);
        ("test RLP transaction receipt V1", `Quick, TestV1.transaction_receipt);
        ("test RLP transaction object V1", `Quick, TestV1.transaction_object);
        ("test specification", `Quick, test_examples);
        ("test canonical valid vectors", `Quick, test_canonical_valid_vectors);
        ( "test canonical invalid vectors",
          `Quick,
          test_canonical_invalid_vectors );
      ] );
  ]

let () = Alcotest.run ~__FILE__ "Test RLP encoding" tests
