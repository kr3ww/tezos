(*****************************************************************************)
(*                                                                           *)
(* SPDX-License-Identifier: MIT                                              *)
(* Copyright (c) 2024 Nomadic Labs <contact@nomadic-labs.com>                *)
(*                                                                           *)
(*****************************************************************************)

(* Testing
   -------
   Component:    Protocol
   Invocation:   dune exec tezt/tests/main.exe -- --file check_proto_beta_changes.ml
   Subject:      Ensure protocol_beta has not changed
*)

let register () =
  Regression.register
    ~__FILE__
    ~title:"Check that the beta protocol has not changed"
    ~tags:[Tag.layer1; "protocol"; "beta"]
    ~uses_node:false
    ~uses_client:false
    ~uses_admin_client:false
  @@ fun _protocol ->
  (* Check that md5sum of all files in src/proto_beta is consistent *)
  let archiving_status =
    Unix.system
      "mkdir /tmp/tezos_proto_snapshot && git archive HEAD src/proto_beta | \
       tar -x -C /tmp/tezos_proto_snapshot"
  in
  (match archiving_status with
  | Unix.WEXITED i ->
      if i > 0 then
        Tezt_core__Test.fail
          "Building archive from protocol failed with status %i@."
          i
  | Unix.WSIGNALED i ->
      Tezt_core__Test.fail
        "Building archive from protocol interrupted with signal %i@."
        i
  | Unix.WSTOPPED i ->
      Tezt_core__Test.fail
        "Building archive from protocol stopped with signal %i@."
        i) ;
  let ic, _ =
    Unix.open_process
      "find /tmp/tezos_proto_snapshot -type f -exec md5sum {} \\; | sort -k 2 \
       | md5sum "
  in

  let output = input_line ic in
  let _ = Unix.system "rm -rf /tmp/tezos_proto_snapshot" in
  (match archiving_status with
  | Unix.WEXITED i ->
      if i > 0 then
        Tezt_core__Test.fail
          "Removing /tmp/tezos_proto_snapshot failed with status %i. You might \
           want to do some manual cleanup@."
          i
  | Unix.WSIGNALED i ->
      Tezt_core__Test.fail
        "Removing /tmp/tezos_proto_snapshot interrupted with signal %i. You \
         might want to do some manual cleanup@."
        i
  | Unix.WSTOPPED i ->
      Tezt_core__Test.fail
        "Removing /tmp/tezos_proto_snapshot interrupted with signal %i. You \
         might want to do some manual cleanup@."
        i) ;
  Regression.capture output ;
  return ()
