(*****************************************************************************)
(*                                                                           *)
(* SPDX-License-Identifier: MIT                                              *)
(* Copyright (c) 2026 Nomadic Labs <contact@nomadic-labs.com>                *)
(*                                                                           *)
(*****************************************************************************)

(** Testing
    -------
    Component:    Lean_multisig
    Invocation:   dune exec src/lib_lean_multisig/test/main.exe
    Subject:      Smoke test for the OCaml wrapper: a single XMSS round
                  trip through {!Lean_multisig.generate_key_pair},
                  {!Lean_multisig.sign}, and {!Lean_multisig.verify_b}. *)

let test_xmss_round_trip () =
  let seed = Bytes.make Lean_multisig.seed_size 'a' in
  let sk, pk =
    match
      Lean_multisig.generate_key_pair_opt ~seed ~slot_start:0l ~slot_end:31l
    with
    | Some pair -> pair
    | None -> Alcotest.failf "generate_key_pair_opt failed"
  in
  let message = Bytes.make Lean_multisig.message_size 'm' in
  let slot = 7l in
  let signature =
    match Lean_multisig.sign_opt ~slot sk message with
    | Some s -> s
    | None -> Alcotest.failf "sign_opt failed"
  in
  Alcotest.(check bool)
    "valid signature verifies"
    true
    (Lean_multisig.verify_b ~slot pk message signature)

let tests = [("xmss_round_trip", `Quick, test_xmss_round_trip)]

let () = Alcotest.run ~__FILE__ "lean_multisig" [("wrapper", tests)]
