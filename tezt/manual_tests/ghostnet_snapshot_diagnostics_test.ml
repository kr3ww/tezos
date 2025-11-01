(*****************************************************************************)
(*                                                                           *)
(* SPDX-License-Identifier: MIT                                              *)
(*                                                                           *)
(*****************************************************************************)

(* Testing
   -------
   Component:    Storage / Bootstrap diagnostics
   Invocation:   sudo dune exec tezt/manual_tests/main.exe --
                 --file ghostnet_snapshot_diagnostics_test.ml
                 --data-dir-legacy /path/to/ghostnet/data_legacy
                 --data-dir-snapshot-legacy /path/to/ghostnet/data_snapshot_legacy
                 --data-dir-snapshot-head /path/to/ghostnet/data_snapshot_head
   Subject:      Run three ghostnet nodes (existing legacy data-dir, legacy data-dir
                 promoting a snapshot, and head data-dir promoting a snapshot)
                 in isolation to observe and diagnose
                 context errors such as the "unknown inode key" failure that
                 historically appeared after ~30 minutes of bootstrap.

   Description:  The test starts
                 - one node on v23.2 using an existing ghostnet data directory,
                 - one node on v23.2 using a data directory populated from a snapshot,
                 - one node on the current branch using a data directory populated
                   from the same snapshot.

                 All nodes run in private mode (no bootstrap peers) and only
                 connect to each other.  A monitoring loop keeps polling their
                 heads and RPC responsiveness, recording any errors reported by
                 the structured logs (paying special attention to "unknown
                 inode key").  Pressing Ctrl+C stops the loop and prints a
                 detailed report summarising the progress and error counts of
                 each node so the operator can quickly determine whether the
                 snapshot bootstrap succeeded without context corruption. *)

open Tezt_tezos

let ( let* ) = Lwt.bind

let legacy_version = "23.2"

let legacy_cache_key = "octez-v23.2-linux-x86_64"

let legacy_url =
  "https://gitlab.com/tezos/tezos/-/package_files/226917854/download"

let has_substring ~sub s =
  let len_s = String.length s in
  let len_sub = String.length sub in
  let rec loop idx =
    if idx + len_sub > len_s then false
    else if String.sub s idx len_sub = sub then true
    else loop (idx + 1)
  in
  loop 0

type monitored = {
  label : string;
  node : Node.t;
  client : Client.t;
  mutable last_level : int option;
  mutable last_hash : string option;
  mutable error_count : int;
  mutable inode_error_count : int;
  mutable last_error : string option;
  mutable last_error_timestamp : float option;
}

let create_monitored ~label ~node ~client =
  let status =
    {
      label;
      node;
      client;
      last_level = None;
      last_hash = None;
      error_count = 0;
      inode_error_count = 0;
      last_error = None;
      last_error_timestamp = None;
    }
  in
  Node.on_event node (fun event ->
      let level_opt =
        try Some JSON.(event.value |-> "level" |> as_string)
        with _ -> None
      in
      match level_opt with
      | Some level when level = "error" || level = "fatal" ->
          let message =
            try JSON.(event.value |-> "message" |> as_string)
            with _ -> JSON.encode event.value
          in
          status.error_count <- status.error_count + 1 ;
          status.last_error <- Some message ;
          status.last_error_timestamp <- Some event.timestamp ;
          let lowered = String.lowercase_ascii message in
          if has_substring ~sub:"unknown inode key" lowered then
            status.inode_error_count <- status.inode_error_count + 1
      | _ -> ()) ;
  status

let short_hash hash =
  let len = min 8 (String.length hash) in
  String.sub hash 0 len

let status_to_string monitored =
  let level =
    Option.map string_of_int monitored.last_level |> Option.value ~default:"n/a"
  in
  let hash =
    monitored.last_hash |> Option.map short_hash |> Option.value ~default:"n/a"
  in
  Format.sprintf "%s: level=%s hash=%s errors=%d (inode=%d)"
    monitored.label
    level
    hash
    monitored.error_count
    monitored.inode_error_count

let poll_monitored monitored =
  Lwt.catch
    (fun () ->
      let* level = Client.level monitored.client in
      let* hash =
        Client.RPC.call monitored.client @@ RPC.get_chain_block_hash ()
      in
      monitored.last_level <- Some level ;
      monitored.last_hash <- Some hash ;
      Lwt.return_unit)
    (fun exn ->
      monitored.error_count <- monitored.error_count + 1 ;
      monitored.last_error <- Some (Printexc.to_string exn) ;
      monitored.last_error_timestamp <- Some (Unix.gettimeofday ()) ;
      Lwt.return_unit)

let rec monitor_loop ~interval statuses =
  let* () = Lwt_list.iter_p poll_monitored statuses in
  let summary =
    String.concat " | " (List.map status_to_string statuses)
  in
  Log.info "[monitor] %s" summary ;
  let* () = Lwt_unix.sleep interval in
  monitor_loop ~interval statuses

let final_report statuses =
  Log.info "===== Snapshot bootstrap diagnostics report =====" ;
  List.iter
    (fun monitored ->
      let level =
        Option.map string_of_int monitored.last_level
        |> Option.value ~default:"n/a"
      in
      let hash =
        Option.map (fun h -> h) monitored.last_hash |> Option.value ~default:"n/a"
      in
      let time_str =
        match monitored.last_error_timestamp with
        | None -> "n/a"
        | Some ts ->
            let tm = Unix.localtime ts in
            Printf.sprintf "%02d:%02d:%02d"
              tm.tm_hour
              tm.tm_min
              tm.tm_sec
      in
      Log.info
        "- %s\n    level=%s\n    hash=%s\n    total errors=%d (unknown inode=%d)\n\
         \    last error time=%s\n    last error message=%s"
        monitored.label
        level
        hash
        monitored.error_count
        monitored.inode_error_count
        time_str
        (Option.value ~default:"<none>" monitored.last_error))
    statuses

let register () =
  Test.register
    ~__FILE__
    ~title:"Manual: Ghostnet snapshot bootstrap diagnostics"
    ~tags:["manual"; "ghostnet"; "snapshot"; "diagnostics"]
  @@ fun () ->
  let data_dir = Cli.get_string "data-dir-legacy" in
  let snapshot_data_legacy =
    Cli.get_string "data-dir-snapshot-legacy"
  in
  let snapshot_data_head =
    Cli.get_string "data-dir-snapshot-head"
  in
  let status_interval =
    float_of_int (Cli.get_int ~default:30 "status-interval")
  in
  if not (Sys.file_exists data_dir) then
    Test.fail "Provided data-dir path does not exist: %s" data_dir ;
  if not (Sys.file_exists snapshot_data_legacy) then
    Test.fail
      "Provided legacy snapshot data-dir path does not exist: %s"
      snapshot_data_legacy ;
  if not (Sys.file_exists snapshot_data_head) then
    Test.fail
      "Provided head snapshot data-dir path does not exist: %s"
      snapshot_data_head ;
  let head_source = Binary_source.of_local_dir Tezt_wrapper.Base.project_root in
  Log.info "Fetching legacy bundle %s from %s" legacy_version legacy_url ;
  let* legacy_source =
    Binary_source.from_url
      ~cache_key:legacy_cache_key
      ~url:legacy_url
      ~label:legacy_version
      ()
  in
  Log.info
    "Legacy binaries available under %s"
    (Binary_source.root legacy_source) ;
  let common_node_args =
    Node.
      [
        Network "ghostnet";
        Private_mode;
        No_bootstrap_peers;
        Connections 2;
        Synchronisation_threshold 0;
      ]
  in
  Log.info "Starting data-dir node (v%s) from %s" legacy_version data_dir ;
  let data_node =
    Node.create
      ~name:"ghostnet-data-source"
      ~binary_source:legacy_source
      ~data_dir
      ~net_addr:Constant.default_host
      []
  in
  let* () = Node.run data_node common_node_args in
  let* () = Node.wait_for_ready data_node in
  let data_client =
    Client.create
      ~binary_source:legacy_source
      ~endpoint:(Node data_node)
      ()
  in
  let data_point = Node.point_str data_node in
  Log.info "Data node listening on %s" data_point ;
  let snapshot_args more = more @ common_node_args in
  Log.info "Starting legacy snapshot node on v%s (data dir: %s)"
    legacy_version
    snapshot_data_legacy ;
  let snapshot_legacy =
    Node.create
      ~name:"ghostnet-snapshot-legacy"
      ~binary_source:legacy_source
      ~net_addr:Constant.default_host
      ~data_dir:snapshot_data_legacy
      ~net_port:(Port.fresh ())
      (snapshot_args [Peer data_point])
  in
  let* () = Node.identity_generate snapshot_legacy in
  let* () = Node.config_init snapshot_legacy [] in
  let* () = Node.run snapshot_legacy [] in
  let* () = Node.wait_for_ready snapshot_legacy in
  let snapshot_legacy_client =
    Client.create
      ~binary_source:legacy_source
      ~endpoint:(Node snapshot_legacy)
      ()
  in
  Log.info "Starting head snapshot node (current branch binaries, data dir: %s)"
    snapshot_data_head ;
  let snapshot_head =
    Node.create
      ~name:"ghostnet-snapshot-head"
      ~binary_source:head_source
      ~net_addr:Constant.default_host
      ~data_dir:snapshot_data_head
      ~net_port:(Port.fresh ())
      (snapshot_args [Peer data_point])
  in
  let* () = Node.identity_generate snapshot_head in
  let* () = Node.config_init snapshot_head [] in
  let* () = Node.run snapshot_head [] in
  let* () = Node.wait_for_ready snapshot_head in
  let snapshot_head_client =
    Client.create
      ~binary_source:head_source
      ~endpoint:(Node snapshot_head)
      ()
  in
  let monitored =
    [
      create_monitored
        ~label:"data-dir (v23.2)"
        ~node:data_node
        ~client:data_client;
      create_monitored
        ~label:"snapshot data-dir (v23.2)"
        ~node:snapshot_legacy
        ~client:snapshot_legacy_client;
      create_monitored
        ~label:"snapshot data-dir (head)"
        ~node:snapshot_head
        ~client:snapshot_head_client;
    ]
  in
  let connect a_client peers =
    Lwt_list.iter_s
      (fun peer ->
        let* () = Client.Admin.trust_address a_client ~peer in
        Client.Admin.connect_address a_client ~peer)
      peers
  in
  let* () =
    connect data_client [snapshot_legacy; snapshot_head]
  in
  let* () = connect snapshot_legacy_client [data_node] in
  let* () = connect snapshot_head_client [data_node] in
  let* () = Node.wait_for_connections data_node 2 in
  let* () = Node.wait_for_connections snapshot_legacy 1 in
  let* () = Node.wait_for_connections snapshot_head 1 in
  Log.info "All nodes connected. Monitoring bootstrap progress every %.0fs"
    status_interval ;
  Log.info "Press Ctrl+C to stop monitoring and display a detailed report." ;
  let signal_id = ref None in
  let stop_waiter, stop_wakener = Lwt.wait () in
  let cleanup () =
    (match !signal_id with
    | Some id -> Lwt_unix.disable_signal_handler id
    | None -> ()) ;
    let* () =
      Lwt_list.iter_s
        (fun monitored -> Node.terminate monitored.node)
        monitored
    in
    Lwt.return_unit
  in
  Lwt.finalize
    (fun () ->
      let id =
        Lwt_unix.on_signal Sys.sigint (fun _ -> Lwt.wakeup_later stop_wakener ())
      in
      signal_id := Some id ;
      let monitor_promise =
        monitor_loop ~interval:status_interval monitored
      in
      let stop_promise =
        let* () = stop_waiter in
        Lwt.return `Interrupted
      in
      let monitor_finished =
        let* () = monitor_promise in
        Lwt.return `Completed
      in
      let* outcome = Lwt.pick [stop_promise; monitor_finished] in
      (match outcome with
      | `Interrupted ->
          Log.info "Interrupt received — stopping monitor and preparing report."
      | `Completed ->
          Log.info "Monitoring loop finished (nodes may have terminated).") ;
      Lwt.cancel monitor_promise ;
      final_report monitored ;
      Lwt.return_unit)
    cleanup
