(*****************************************************************************)
(*                                                                           *)
(* SPDX-License-Identifier: MIT                                              *)
(* SPDX-FileCopyrightText: 2026 Nomadic Labs <contact@nomadic-labs.com>      *)
(*                                                                           *)
(*****************************************************************************)

(** Testing
    -------
    Component:    Etherlink kernel / Amsterdam feature flag
    Requirement:  make -f etherlink.mk build
                  make octez-evm-node
    Invocation:   dune exec etherlink/tezt/tests/main.exe -- \
                    --file amsterdam.ml
    Subject:      The Amsterdam feature flag is only written to the durable
                  storage when the setup explicitly asks for it.
*)

let path = "/base/feature_flags/enable_amsterdam"

let check_flag ~expected sandbox =
  let* rpc_result = Rpc.state_value sandbox path in
  match (rpc_result, expected) with
  | Ok (Some _), true | Ok None, false -> unit
  | Ok (Some _), false ->
      Test.fail "Amsterdam feature flag is set but should be absent"
  | Ok None, true -> Test.fail "Amsterdam feature flag was not set"
  | Error err, _ ->
      Test.fail "Could not read Amsterdam feature flag: %s" err.message

let test_flag_absent_without_request () =
  Test_helpers.register_sandbox
    ~__FILE__
    ~kernel:Latest
    ~title:"Amsterdam feature flag is not written by the default setup"
    ~tags:["feature_flag"; "amsterdam"]
  @@ check_flag ~expected:false

let test_flag_set_on_request () =
  Test_helpers.register_sandbox
    ~__FILE__
    ~kernel:Latest
    ~title:"Set Amsterdam feature flag"
    ~tags:["feature_flag"; "amsterdam"]
    ~enable_amsterdam:true
  @@ check_flag ~expected:true

let () =
  test_flag_absent_without_request () ;
  test_flag_set_on_request ()
