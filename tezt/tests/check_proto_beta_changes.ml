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
  let dir = Tezt.Temp.dir "tezos_proto_snapshot" in
  let archiving_status =
    Unix.system @@ "git archive HEAD src/proto_beta | tar -x -C" ^ dir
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
    Unix.open_process @@ "find " ^ dir
    ^ " -type f -exec md5sum {} \\; | sort -k 2  | cut -f1 -d' ' | md5sum "
  in
  let output = input_line ic in
  Regression.capture output ;
  return ()
