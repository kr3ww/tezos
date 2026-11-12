(*****************************************************************************)
(*                                                                           *)
(* SPDX-License-Identifier: MIT                                              *)
(* SPDX-FileCopyrightText: 2026 Functori <contact@functori.com>              *)
(*                                                                           *)
(*****************************************************************************)

(** Testing
    -------
    Component:    Smart rollup node
    Invocation:   dune exec src/lib_smart_rollup_node/test/main.exe \
                  -- -f src/lib_smart_rollup_node/test/test_etherlink_kernel_upgrade.ml
    Subject:      Test the decoding of the kernel upgrade an Etherlink kernel
                  plans
*)

let root_hash = "00" ^ String.make 64 'a'

let activation_timestamp = 1_700_000_000L

let timestamp_le =
  Hex.show
    (Hex.of_string
       (let b = Bytes.create 8 in
        Bytes.set_int64_le b 0 activation_timestamp ;
        Bytes.to_string b))

let decode hex =
  Etherlink_specific.decode_kernel_upgrade
    (Bytes.of_string
       (Option.value_f
          ~default:(fun () -> assert false)
          (Hex.to_string (`Hex hex))))

(* RLP list of 43 bytes: a 33-byte string and an 8-byte string. *)
let valid = "eb" ^ "a1" ^ root_hash ^ "88" ^ timestamp_le

let test_valid () =
  match decode valid with
  | Ok {root_hash = `Hex hash; activation_timestamp = ts} ->
      Check.((hash = root_hash) string)
        ~error_msg:"expected root hash %R, got %L" ;
      Check.((Time.Protocol.to_seconds ts = activation_timestamp) int64)
        ~error_msg:"expected timestamp %R, got %L"
  | Error reason -> Test.fail "valid upgrade rejected: %s" reason

let expect_error ~what hex =
  match decode hex with Ok _ -> Test.fail "%s accepted" what | Error _ -> ()

let test_wrong_hash_length () =
  expect_error
    ~what:"32-byte root hash"
    ("ea" ^ "a0" ^ String.make 64 'a' ^ "88" ^ timestamp_le)

let test_wrong_hash_scheme () =
  expect_error
    ~what:"root hash of another scheme"
    ("eb" ^ "a1" ^ "01" ^ String.make 64 'a' ^ "88" ^ timestamp_le)

let test_wrong_timestamp_length () =
  expect_error
    ~what:"4-byte timestamp"
    ("e7" ^ "a1" ^ root_hash ^ "84" ^ "00000000")

let test_not_a_list () = expect_error ~what:"string" ("a1" ^ root_hash)

let test_empty () =
  expect_error ~what:"empty value" "" ;
  expect_error ~what:"empty list" "c0"

let test_truncated () =
  expect_error
    ~what:"truncated list"
    (String.sub valid 0 (String.length valid - 2))

let test_extra_field () =
  expect_error
    ~what:"three-field list"
    ("ec" ^ "a1" ^ root_hash ^ "88" ^ timestamp_le ^ "00")

let tests =
  [
    Alcotest.test_case "valid upgrade" `Quick test_valid;
    Alcotest.test_case "wrong root hash length" `Quick test_wrong_hash_length;
    Alcotest.test_case "wrong root hash scheme" `Quick test_wrong_hash_scheme;
    Alcotest.test_case
      "wrong timestamp length"
      `Quick
      test_wrong_timestamp_length;
    Alcotest.test_case "not a list" `Quick test_not_a_list;
    Alcotest.test_case "empty" `Quick test_empty;
    Alcotest.test_case "truncated" `Quick test_truncated;
    Alcotest.test_case "extra field" `Quick test_extra_field;
  ]

let () =
  Alcotest.run
    ~__FILE__
    "lib_smart_rollup_node"
    [("Etherlink kernel upgrade", tests)]
