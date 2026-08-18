(*****************************************************************************)
(*                                                                           *)
(* SPDX-License-Identifier: MIT                                              *)
(* Copyright (c) 2026 Nomadic Labs <contact@nomadic-labs.com>                *)
(*                                                                           *)
(*****************************************************************************)

(* Instrumentation for battle-testing the xtzkt indexer
   (https://github.com/baking-bad/xtzkt).

   When the environment variable [XTZKT_DIR] is set to a `dotnet publish`
   output directory of Xtzkt.Indexers.TezosX, every sequencer or sandbox
   evm-node started by a test also gets a dedicated xtzkt indexer process
   (with its own postgres database) pointed at its RPC endpoint. At the end
   of the test, a conformance checker compares the indexed data with the
   evm-node's view of the chain and appends a verdict to [XTZKT_REPORT]
   (default: ./xtzkt-report.jsonl).

   Without [XTZKT_DIR], everything here is a no-op. *)

let enabled_dir () = Sys.getenv_opt "XTZKT_DIR"

let env_default var default = Option.value (Sys.getenv_opt var) ~default

let pg_host () = env_default "XTZKT_PG_HOST" "127.0.0.1"

let pg_port () = env_default "XTZKT_PG_PORT" "5432"

let pg_user () = env_default "XTZKT_PG_USER" "xtzkt"

let pg_pass () = env_default "XTZKT_PG_PASS" "123"

let report_file () = env_default "XTZKT_REPORT" "xtzkt-report.jsonl"

let log_dir () = env_default "XTZKT_LOG_DIR" "/tmp/xtzkt-logs"

let checker = "etherlink/tezt/lib/xtzkt_check.py"

let runner_script = "etherlink/tezt/lib/xtzkt_run.sh"

type instance = {
  node_name : string;
  db : string;
  rpc_endpoint : string;
  private_endpoint : string;  (* "none" when the node has no private RPC *)
  log_file : string;
}

(* Indexers spawned for the currently running test, keyed by evm-node name. *)
let instances : (string, instance) Hashtbl.t = Hashtbl.create 7

let counter = ref 0

let spawn_indexer xdir inst =
  let env =
    String_map.of_seq
      (List.to_seq
         [
           ("XTZKT_DIR", xdir);
           ("XTZKT_DB", inst.db);
           ("XTZKT_EVM_ENDPOINT", inst.rpc_endpoint);
           ("XTZKT_PG_HOST", pg_host ());
           ("XTZKT_PG_PORT", pg_port ());
           ("XTZKT_PG_USER", pg_user ());
           ("XTZKT_PG_PASS", pg_pass ());
           ("XTZKT_HTTP_PORT", string_of_int (Port.fresh ()));
           ("XTZKT_LOG_FILE", inst.log_file);
         ])
  in
  let (_ : Process.t) =
    Process.spawn ~name:(inst.node_name ^ "-xtzkt") ~env "bash" [runner_script]
  in
  ()

(* Called from [Evm_node.run]. Spawns an indexer for local block-producing
   nodes (sequencer / sandbox); no-op for observers, rpc nodes, remote
   runners, and node restarts. *)
let on_evm_node_run ~name ~is_producer ~local ~rpc_host ~rpc_port
    ~private_rpc_port =
  match enabled_dir () with
  | None -> ()
  | Some xdir ->
      if is_producer && local && not (Hashtbl.mem instances name) then (
        incr counter ;
        let host = if rpc_host = "0.0.0.0" then "127.0.0.1" else rpc_host in
        let rpc_endpoint = sf "http://%s:%d" host rpc_port in
        let private_endpoint =
          match private_rpc_port with
          | Some port -> sf "http://%s:%d/private" host port
          | None -> "none"
        in
        let db = sf "xtzkt_%d_%d_%d" (Unix.getpid ()) !counter rpc_port in
        (try Unix.mkdir (log_dir ()) 0o755
         with Unix.Unix_error (Unix.EEXIST, _, _) -> ()) ;
        let log_file = Filename.concat (log_dir ()) (db ^ ".log") in
        let inst = {node_name = name; db; rpc_endpoint; private_endpoint; log_file} in
        Hashtbl.replace instances name inst ;
        spawn_indexer xdir inst)

(* End-of-test conformance check. Runs the (synchronous, non-Lwt) checker
   for each indexer spawned during the test. Registered as a tezt clean-up
   function: it runs before tezt kills the remaining processes, so both the
   evm-node and the indexer are still alive at that point. *)
let run_checks (result : Log.test_result) =
  if Hashtbl.length instances > 0 then (
    (match result with
    | Log.Aborted -> ()
    | Log.Successful | Log.Failed _ ->
        let title = try Test.current_test_title () with _ -> "<unknown>" in
        let test_result =
          match result with
          | Log.Successful -> "success"
          | Log.Failed _ -> "failed"
          | Log.Aborted -> "aborted"
        in
        Hashtbl.iter
          (fun _ inst ->
            let argv =
              [|
                "python3";
                checker;
                "--evm-endpoint";
                inst.rpc_endpoint;
                "--db";
                inst.db;
                "--pg-host";
                pg_host ();
                "--pg-port";
                pg_port ();
                "--pg-user";
                pg_user ();
                "--pg-pass";
                pg_pass ();
                "--report";
                report_file ();
                "--test";
                title;
                "--node";
                inst.node_name;
                "--log-file";
                inst.log_file;
                "--test-result";
                test_result;
                "--private-endpoint";
                inst.private_endpoint;
              |]
            in
            try
              let pid =
                Unix.create_process
                  "python3"
                  argv
                  Unix.stdin
                  Unix.stdout
                  Unix.stderr
              in
              ignore (Unix.waitpid [] pid)
            with exn ->
              Printf.eprintf
                "xtzkt: failed to run checker for %s: %s\n%!"
                inst.node_name
                (Printexc.to_string exn))
          instances) ;
    Hashtbl.reset instances)

let () =
  match enabled_dir () with
  | None -> ()
  | Some _ -> Test.declare_clean_up_function run_checks
