(*****************************************************************************)
(*                                                                           *)
(* SPDX-License-Identifier: MIT                                              *)
(* Copyright (c) 2025 Nomadic Labs         *)
(*                                                                           *)
(*****************************************************************************)

(* Testing
   -------
   Component:    Tezos node hard-shutdown resiliency
   Invocation:   dune exec tezt/manual_tests/main.exe -- --file fault_resiliency_test.ml
   Subject:      Validate that the node recovers after a sudden storage failure
*)

let bake_n ?(message = "") client n =
  let rec loop remaining =
    if remaining = 0 then unit
    else
      let* () = Client.bake_for_and_wait ~force:true client in
      loop (pred remaining)
  in
  if message <> "" then Log.info "%s" message ;
  loop n

let register () =
  Test.register
    ~__FILE__
    ~title:"Manual: node recovers after dmsetup power cut"
    ~tags:["manual"; "fault_resiliency"; "dmsetup"]
  @@ fun () ->
  let* () = Fault_resiliency.check_prerequisites () in
  let* helper = Fault_resiliency.setup ~size_mb:4096 () in
  Lwt.finalize
    (fun () ->
      let mount_dir = Fault_resiliency.mount_dir helper in
      let data_dir = Filename.concat mount_dir "node-data" in
      let* () = Process.run "mkdir" ["-p"; data_dir] in
      let* node =
        Node.init
          ~name:"fault-resilient-node"
          ~data_dir
          Node.[Connections 0; Synchronisation_threshold 0]
      in
      let* client = Client.init ~endpoint:(Node node) () in
      let* () = Client.activate_protocol_and_wait ~protocol:Protocol.Alpha client in
      let* () = bake_n ~message:"Priming the context" client 5 in
      let* level_before = Node.wait_for_level node 6 in
      Log.info "Chain level before fault injection: %d" level_before ;
      Log.info "Injecting disk fault (drop writes)" ;
      let* () = Fault_resiliency.drop_writes helper in
      let* () = Lwt_unix.sleep 0.5 in
      Log.info "Simulating power cut with SIGKILL" ;
      let* () = Node.kill node in
      Log.info "Restoring disk writes" ;
      let* () = Fault_resiliency.pass_writes helper in
      Log.info "Restarting node" ;
      let* () = Node.run node [] in
      let* () = Node.wait_for_ready node in
      let* _ = Node.wait_for_level node level_before in
      Log.info "Baking one more block after restart" ;
      let* () = Client.bake_for_and_wait ~force:true client in
      let* level_after = Node.wait_for_level node (level_before + 1) in
      Log.info "Chain level after restart: %d" level_after ;
      let* () = Node.terminate node in
      unit)
    (fun () -> Fault_resiliency.teardown helper)
