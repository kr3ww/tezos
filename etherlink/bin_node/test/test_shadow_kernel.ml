(*****************************************************************************)
(*                                                                           *)
(* SPDX-License-Identifier: MIT                                              *)
(* SPDX-FileCopyrightText: 2026 Nomadic Labs <contact@nomadic-labs.com>      *)
(*                                                                           *)
(*****************************************************************************)

(** Testing
    -------
    Component:    Bin_evm_node
    Invocation:   dune exec etherlink/bin_node/test/test_shadow_kernel.exe
    Subject:      Check the CSV report of [Shadow_kernel].
*)

open Evm_node_lib_dev

let test_csv_escaping () =
  let row =
    {
      Block_diff.level = Z.of_int 7;
      transaction = None;
      kind = Candidate_failure;
      reference = "";
      candidate = "a \"quoted\", multi-line\nerror";
    }
  in
  Check.(
    (Shadow_kernel.csv_line row
   = "7,,,candidate_failure,,\"a \"\"quoted\"\", multi-line\nerror\"")
      string
      ~__LOC__
      ~error_msg:"Expected the line %R, got %L")

let tests = [("Report", [("fields are escaped", `Quick, test_csv_escaping)])]

let () = Alcotest.run ~__FILE__ "Shadow kernel" tests

let () = Test.run ()
