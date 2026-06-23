(*****************************************************************************)
(*                                                                           *)
(* Open Source License                                                       *)
(* Copyright (c) 2021 Marigold <contact@marigold.dev>                        *)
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
    Component:    Operation_repr
    Invocation:   dune exec src/proto_alpha/lib_protocol/test/unit/main.exe \
                  -- --file test_operation_repr.ml
    Dependencies: --
    Subject:      To test the modules (including the top-level)
                  in operation_repr.ml as individual units, particularly
                  failure cases. Superficial goal: increase coverage percentage.
*)
open Protocol

open Tztest

module Test_operation_repr = struct
  open Operation_repr

  let test_of_list_single_case () =
    let open Lwt_result_wrap_syntax in
    let op =
      Manager_operation
        {
          fee = Obj.magic 0;
          operation = Obj.magic 0;
          gas_limit = Obj.magic 0;
          storage_limit = Obj.magic 0;
          counter = Obj.magic 0;
          source = Obj.magic 0;
        }
    in
    let*?@ contents_list = of_list [Contents op] in
    match contents_list with
    | Contents_list (Single op') when Obj.repr op == Obj.repr op' -> return_unit
    | _ -> failwith "Unexpected value"

  let test_of_list_multiple_case () =
    let open Lwt_result_wrap_syntax in
    let op1 =
      Manager_operation
        {
          fee = Obj.magic 0;
          operation = Obj.magic 0;
          gas_limit = Obj.magic 0;
          storage_limit = Obj.magic 0;
          counter = Obj.magic 0;
          source = Obj.magic 0;
        }
    in
    let op2 =
      Manager_operation
        {
          fee = Obj.magic 1;
          operation = Obj.magic 0;
          gas_limit = Obj.magic 0;
          storage_limit = Obj.magic 0;
          counter = Obj.magic 0;
          source = Obj.magic 0;
        }
    in
    let*?@ contents_list = of_list [Contents op1; Contents op2] in
    match contents_list with
    | Contents_list (Cons (op1', Single op2'))
      when Obj.repr op1 == Obj.repr op1' && Obj.repr op2 == Obj.repr op2' ->
        return_unit
    | _ -> failwith "Unexpected value"

  let test_of_list_empty_case () =
    let open Lwt_result_syntax in
    match of_list [] with
    | Ok _ -> failwith "of_list of an empty list was expected to fail"
    | Error _ -> return_unit

  let zero_bls =
    match Signature.(split_signature (Bls Signature.Bls.zero)) with
    | {prefix = None; _} -> assert false
    | {prefix = Some prefix; suffix} ->
        let prefix =
          Data_encoding.Binary.to_bytes_exn Signature.prefix_encoding prefix
        in
        (Bytes.cat (Bytes.of_string "\255") prefix, suffix)

  let test_split_signatures error assemble =
    let open Lwt_result_syntax in
    let op_bytes =
      Data_encoding.Binary.to_bytes_exn
        Operation_repr.contents_encoding
        (Contents (Failing_noop ""))
    in
    let prefix, suffix = zero_bls in
    let protocol_data_bytes =
      Bytes.(concat empty) (assemble op_bytes prefix suffix)
    in
    match
      Data_encoding.Binary.of_bytes
        Operation_repr.protocol_data_encoding
        protocol_data_bytes
    with
    | Ok _ -> failwith "Should have failed with %s" error
    | Error (User_invariant_guard e) when e = error -> return_unit
    | Error e ->
        failwith
          "Unexpected error: %a instead of %s"
          Data_encoding.Binary.pp_read_error
          e
          error

  let test_only_signature_prefix () =
    test_split_signatures "Operation lists should not be empty."
    @@ fun _op_bytes prefix suffix -> [prefix; suffix]

  let test_decoding_empty_list () =
    test_split_signatures "Operation lists should not be empty."
    @@ fun _op_bytes _prefix suffix -> [suffix]

  let test_multiple_signature_prefix () =
    test_split_signatures "Signature prefix must appear last"
    @@ fun op_bytes prefix suffix -> [op_bytes; prefix; prefix; suffix]

  let test_signature_prefix_not_final () =
    test_split_signatures "Signature prefix must appear last"
    @@ fun op_bytes prefix suffix -> [prefix; op_bytes; suffix]

  let test_multiple_non_manager () =
    test_split_signatures
      "Operation list of length > 1 should only contain manager operations."
    @@ fun op_bytes prefix suffix -> [op_bytes; op_bytes; prefix; suffix]

  (* Tags 33 and 34 are the [Xmss_attestations_aggregate] and
     [Xmss_preattestations_aggregate] operation kinds (see their encoding
     [Case]s); [is_xmss_aggregate_tag] holds for these two alone. The set of
     kinds granted the larger [max_xmss_aggregate_operation_data_length] cap is
     tested separately in [test_max_operation_data_length_of_bytes]. *)
  let test_is_xmss_aggregate_tag () =
    let open Lwt_result_syntax in
    List.iter_es
      (fun (tag, expected) ->
        if Bool.equal (is_xmss_aggregate_tag tag) expected then return_unit
        else
          failwith
            "is_xmss_aggregate_tag %d returned %b, expected %b"
            tag
            (not expected)
            expected)
      [
        (33, true);
        (34, true);
        (0, false);
        (32, false);
        (35, false);
        (0x6c, false);
      ]

  (* The shell selects an operation's size cap from the leading kind tag of its
     serialised protocol data. XMSS (pre)attestation aggregates (tags 33 and 34)
     and double-consensus evidence (tag 2, which may embed such aggregates) get
     the larger cap; everything else, and empty input, gets the default. *)
  let test_max_operation_data_length_of_bytes () =
    let open Lwt_result_syntax in
    let xmss =
      Alpha_context.Constants.max_xmss_aggregate_operation_data_length
    in
    let dflt = Alpha_context.Constants.max_operation_data_length in
    let byte n = Bytes.make 1 (Char.chr n) in
    let check proto expected =
      let got = Main.max_operation_data_length_of_bytes proto in
      if Int.equal got expected then return_unit
      else
        failwith
          "max_operation_data_length_of_bytes returned %d, expected %d"
          got
          expected
    in
    let* () = check Bytes.empty dflt in
    let* () = check (byte 33) xmss in
    let* () = check (byte 34) xmss in
    let* () = check (byte 2 (* double_consensus_operation_evidence *)) xmss in
    let* () = check (byte 0x6c (* transaction *)) dflt in
    let* () = check (byte 32) dflt in
    (* Only the leading tag matters; trailing bytes are not inspected. *)
    check (Bytes.cat (byte 33) (Bytes.make 100 '\000')) xmss
end

let tests =
  [
    tztest
      "of_list: single element input list"
      `Quick
      Test_operation_repr.test_of_list_single_case;
    tztest
      "of_list: multiple element input list"
      `Quick
      Test_operation_repr.test_of_list_multiple_case;
    tztest
      "of_list: empty input list"
      `Quick
      Test_operation_repr.test_of_list_empty_case;
    tztest
      "protocol_data_encoding: only signature prefix"
      `Quick
      Test_operation_repr.test_only_signature_prefix;
    tztest
      "protocol_data_encoding: empty list"
      `Quick
      Test_operation_repr.test_decoding_empty_list;
    tztest
      "protocol_data_encoding: multiple signature prefix"
      `Quick
      Test_operation_repr.test_multiple_signature_prefix;
    tztest
      "protocol_data_encoding: signature prefix not final"
      `Quick
      Test_operation_repr.test_signature_prefix_not_final;
    tztest
      "protocol_data_encoding: multiple non manager"
      `Quick
      Test_operation_repr.test_multiple_non_manager;
    tztest
      "is_xmss_aggregate_tag"
      `Quick
      Test_operation_repr.test_is_xmss_aggregate_tag;
    tztest
      "max_operation_data_length_of_bytes"
      `Quick
      Test_operation_repr.test_max_operation_data_length_of_bytes;
  ]

let () =
  Alcotest_lwt.run ~__FILE__ Protocol.name [("Operation_repr.ml", tests)]
  |> Lwt_main.run
