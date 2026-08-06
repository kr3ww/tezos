(*****************************************************************************)
(*                                                                           *)
(* SPDX-License-Identifier: MIT                                              *)
(* SPDX-FileCopyrightText: 2026 Nomadic Labs <contact@nomadic-labs.com>      *)
(*                                                                           *)
(*****************************************************************************)

(** Tezt daemon wrapper for the post-quantum (ZODA) DAL node ([octez-dal-node]).

    This is a {b skeleton} mirroring (a small part of) {!Dal_node}, for the ZODA
    stack at milestone M3 step 6a: the node connects to a Layer 1 node and
    follows the chain. It has no RPC server / data plane yet, so readiness and
    head tracking are observed through the node's internal events. *)

module Parameters = struct
  type persistent_state = {
    data_dir : string;
    rpc_addr : string;
    net_addr : string;
    metrics_addr : string option;
    peers : string list;
    publish_slots_regularly : string option;
    attesters : string list;
    operators : int list;
    observers : int list;
    bootstrap : bool;
    l1_node_endpoint : Endpoint.t;
    mutable pending_ready : unit option Lwt.u list;
    runner : Runner.t option;
  }

  type session_state = {mutable ready : bool}

  let base_default_name = "octez-zodal-node"

  let default_colors = Log.Color.[|FG.gray; FG.magenta; FG.yellow; FG.green|]
end

open Parameters
include Daemon.Make (Parameters)

let trigger_ready node value =
  let pending = node.persistent_state.pending_ready in
  node.persistent_state.pending_ready <- [] ;
  List.iter (fun pending -> Lwt.wakeup_later pending value) pending

let set_ready node =
  (match node.status with
  | Not_running -> ()
  | Running status -> status.session_state.ready <- true) ;
  trigger_ready node (Some ())

let check_event ?timeout ?where node name promise =
  let* result =
    match timeout with
    | None -> promise
    | Some timeout ->
        Lwt.pick
          [
            promise;
            (let* () = Lwt_unix.sleep timeout in
             Lwt.return None);
          ]
  in
  match result with
  | None ->
      raise (Terminated_before_event {daemon = node.name; event = name; where})
  | Some x -> return x

let wait_for_ready node =
  match node.status with
  | Running {session_state = {ready = true; _}; _} -> unit
  | Not_running | Running {session_state = {ready = false; _}; _} ->
      let promise, resolver = Lwt.task () in
      node.persistent_state.pending_ready <-
        resolver :: node.persistent_state.pending_ready ;
      check_event node "zodal_node_is_ready.v0" promise

(** [wait_for_layer1_head node] resolves once the node reports a new Layer 1
    head, returning its level. *)
let wait_for_layer1_head node =
  wait_for node "zodal_layer1_new_head.v0" (fun json -> Some (JSON.as_int json))

(** [wait_for_layer1_head_processed node] resolves once the node has {e finished}
    processing the finalized data for a head (dissemination, self-storage and the
    attestation verdict all done), returning that head level (the processed
    finalized level + 2). It fires once per finalized level — after the node has
    lagged, also for a gap-filled level whose head was not observed live. Unlike
    {!wait_for_layer1_head} (which fires at the start of head processing), this
    lets a test pace baking to the node so a produced slot is vouched for within
    its attestation-lag window. *)
let wait_for_layer1_head_processed node =
  wait_for node "zodal_layer1_head_processed.v0" (fun json ->
      Some (JSON.as_int json))

(** [wait_for_new_connection node] resolves when the node's gossipsub worker
    processes a new P2P connection. *)
let wait_for_new_connection node =
  wait_for node "new_connection.v0" (fun _json -> Some ())

(** [wait_for_message node] resolves when the node receives an application
    message (with its header) from a peer over gossip. *)
let wait_for_message node =
  wait_for node "dal_gs_message_with_header.v0" (fun _json -> Some ())

(** [point node] is the [host:port] P2P address other nodes can peer with. *)
let point node = node.persistent_state.net_addr

(** [wait_for_published_commitment node] resolves once the node injects a
    [Publish_commitment] operation on L1, returning [(slot_index, op_hash)]. *)
let wait_for_published_commitment node =
  wait_for node "zodal_published_commitment.v0" (fun json ->
      Some
        JSON.(json |-> "slot_index" |> as_int, json |-> "op_hash" |> as_string))

(** [wait_for_publication_failed node] resolves if the node fails to publish a
    slot, returning the level at which it failed. *)
let wait_for_publication_failed node =
  wait_for node "zodal_publication_failed.v0" (fun json ->
      Some JSON.(json |-> "level" |> as_int))

(** [as_rpc_endpoint node] is the HTTP endpoint of the node's RPC server. *)
let as_rpc_endpoint node =
  let addr = node.persistent_state.rpc_addr in
  let host, port =
    match String.rindex_opt addr ':' with
    | Some i ->
        ( String.sub addr 0 i,
          int_of_string (String.sub addr (i + 1) (String.length addr - i - 1))
        )
    | None -> Test.fail "invalid ZODA DAL node RPC address %S" addr
  in
  Endpoint.make ~scheme:"http" ~host ~port ()

(** [fetch_metrics node] scrapes the node's Prometheus [/metrics] endpoint and
    returns the raw exposition text. Fails if the metrics server was not enabled
    (no [~metrics_addr] passed at creation). *)
let fetch_metrics node =
  match node.persistent_state.metrics_addr with
  | None ->
      Test.fail
        "ZODA DAL node %s was started without a metrics server"
        node.name
  | Some addr ->
      Curl.get_raw
        ?runner:node.persistent_state.runner
        ~name:(node.name ^ "-metrics")
        (Format.sprintf "http://%s/metrics" addr)
      |> Runnable.run

(** [get_metric_value body ~name] reads the value of the single unlabelled
    Prometheus sample [name] from an exposition [body] (from {!fetch_metrics}),
    or [None] if absent. Labelled samples ([name{...} v]) are ignored, so this
    matches e.g. a histogram's [..._count] / [..._sum] lines but not its
    per-bucket lines. *)
let get_metric_value body ~name =
  String.split_on_char '\n' body
  |> List.find_map (fun line ->
         match String.split_on_char ' ' line with
         | [n; v] when String.equal n name -> float_of_string_opt v
         | _ -> None)

(* Encode a possibly non-UTF-8 string as the JSON [Data_encoding.string] expects
   (its "unistring" representation), mirroring [Dal_common]'s helper so binary
   slot content round-trips. *)
let unistring_to_json s =
  let bytes =
    String.to_seq s
    |> Seq.map (fun c -> `Float (float_of_int (Char.code c)))
    |> List.of_seq
  in
  `O [("invalid_utf8_string", `A bytes)]

(** [post_slot node ?slot_index content] posts [content] to the node's
    [POST /slots] RPC and returns the hexadecimal of its publication-commitment
    bundle (ready for [octez-client publish dal commitment]). *)
let post_slot node ?(slot_index = 0) content =
  RPC_core.call (as_rpc_endpoint node)
  @@ RPC_core.make
       ~data:(Data (unistring_to_json content))
       ~query_string:[("slot_index", string_of_int slot_index)]
       POST
       ["slots"]
       JSON.as_string

(** [get_slot_pages node ~published_level ~slot_index] fetches the published
    slot as its ordered list of raw pages (hex-encoded), via the
    [GET /levels/<level>/slots/<index>/pages] RPC — the same endpoint a smart
    rollup node uses to consume the slot's data. *)
let get_slot_pages node ~published_level ~slot_index =
  RPC_core.call (as_rpc_endpoint node)
  @@ RPC_core.make
       GET
       [
         "levels";
         Int32.to_string published_level;
         "slots";
         string_of_int slot_index;
         "pages";
       ]
       JSON.(fun json -> as_list json |> List.map as_string)

(** [get_slot_page_proof node ~published_level ~slot_index ~page_index] fetches
    the ZODA proof that page [page_index] belongs to the published slot, via the
    [GET /levels/<level>/slots/<index>/pages/<page_index>/proof] RPC — the same
    endpoint the smart rollup node calls to defend an imported DAL page in a
    refutation game (ZODA step 14). Returns the raw JSON so the caller can assert
    on the served proof. *)
let get_slot_page_proof node ~published_level ~slot_index ~page_index =
  RPC_core.call (as_rpc_endpoint node)
  @@ RPC_core.make
       GET
       [
         "levels";
         Int32.to_string published_level;
         "slots";
         string_of_int slot_index;
         "pages";
         string_of_int page_index;
         "proof";
       ]
       Fun.id

(** [wait_for_broadcast_lines node] resolves once the node broadcasts the rows
    and columns of a published slot, returning how many lines it broadcast. *)
let wait_for_broadcast_lines node =
  wait_for node "zodal_broadcast_lines.v0" (fun json ->
      Some JSON.(json |-> "count" |> as_int))

(** [wait_for_lines_pruned node] resolves once the node prunes at least one
    slot's lines from its store, returning the [(count, level)] of that sweep:
    how many slot directories were removed, and the retention floor they fell
    below. *)
let wait_for_lines_pruned node =
  wait_for node "zodal_lines_pruned.v0" (fun json ->
      Some JSON.(json |-> "count" |> as_int, json |-> "level" |> as_int))

(** [wait_for_slot_cache_gc node] resolves once the node evicts at least one
    slot's prover handle from its in-memory slot cache, returning the
    [(count, level)] of that sweep: how many entries were evicted and the
    retention floor they fell below (Gap 4). *)
let wait_for_slot_cache_gc node =
  wait_for node "zodal_slot_cache_gc.v0" (fun json ->
      Some JSON.(json |-> "count" |> as_int, json |-> "level" |> as_int))

(** [data_dir node] is the directory backing [node]; the line store lives under
    [data_dir/lines]. *)
let data_dir node = node.persistent_state.data_dir

(** [read_identity node] reads the node's P2P [peer_id] from its
    [data_dir/identity.json] (written at startup — call after {!run}). *)
let read_identity node =
  let filename = Filename.concat (data_dir node) "identity.json" in
  match node.persistent_state.runner with
  | None -> Lwt.return JSON.(parse_file filename |-> "peer_id" |> as_string)
  | Some runner ->
      let* content =
        Process.spawn ~runner "cat" [filename] |> Process.check_and_read_stdout
      in
      JSON.(
        parse ~origin:"Zodal_node.read_identity" content
        |-> "peer_id" |> as_string)
      |> Lwt.return

(** [ban_peer node ~peer_id] bans [peer_id] on [node] via
    [PATCH /p2p/peers/by-id/<peer_id>] (acl [ban]): the node disconnects it and
    blacklists it, so it cannot reconnect. Used to withhold part of a slot's
    lines from an observer so it must amplify (step 13). *)
let ban_peer node ~peer_id =
  RPC_core.call (as_rpc_endpoint node)
  @@ RPC_core.make
       ~data:(Data (`O [("acl", `String "ban")]))
       PATCH
       ["p2p"; "peers"; "by-id"; peer_id]
       (fun _json -> ())

(** [get_gossipsub_connections node] lists [node]'s active gossipsub connections
    via [GET /p2p/gossipsub/connections] (one JSON entry per connected peer),
    returning them as a raw JSON list. *)
let get_gossipsub_connections node =
  RPC_core.call (as_rpc_endpoint node)
  @@ RPC_core.make GET ["p2p"; "gossipsub"; "connections"] JSON.as_list

(** [get_gossipsub_topics node] lists the topics [node] is currently subscribed
    to via [GET /p2p/gossipsub/topics], returning them as a raw JSON list. *)
let get_gossipsub_topics node =
  RPC_core.call (as_rpc_endpoint node)
  @@ RPC_core.make GET ["p2p"; "gossipsub"; "topics"] JSON.as_list

(** [wait_for_disconnection node ~peer_id] resolves once [node]'s gossipsub layer
    processes the disconnection of [peer_id]. *)
let wait_for_disconnection node ~peer_id =
  (* The event's [Types.Peer] payload is an [obj2], so its fields are inlined at
     the top level (there is no ["peer"] wrapper). *)
  wait_for node "dal_gs_disconnection.v0" (fun json ->
      if String.equal JSON.(json |-> "peer_id" |> as_string) peer_id then
        Some ()
      else None)

(** [wait_for_amplification_done node] resolves once [node] reconstructs a slot's
    square and rebroadcasts its lines (step 13), returning
    [(slot_index, lines)]. *)
let wait_for_amplification_done node =
  wait_for node "zodal_amplification_done.v0" (fun json ->
      Some JSON.(json |-> "slot_index" |> as_int, json |-> "lines" |> as_int))

(** [collect_stored_lines node] accumulates the [(kind, index)] of every line the
    node persists (over its [zodal_line_stored] events), where [kind] is ["row"]
    or ["col"] and [index] is the {e physical} line index. Returns a ref to read
    once the lines of interest have been stored (e.g. after
    {!wait_for_stored_lines}). *)
let collect_stored_lines node =
  let acc = ref [] in
  on_event node (fun {name; value; _} ->
      if String.equal name "zodal_line_stored.v0" then
        let kind = JSON.(value |-> "kind" |> as_string) in
        let index = JSON.(value |-> "index" |> as_int) in
        acc := (kind, index) :: !acc) ;
  acc

(** [collect_subscription_updates node] accumulates the [(level, count)] of every
    line-topic subscription change the node makes (over its
    [zodal_subscription_updated] events), where [count] is the number of joined
    topic indices (per slot). Returns a ref to read after the relevant heads have
    been processed. *)
let collect_subscription_updates node =
  let acc = ref [] in
  on_event node (fun {name; value; _} ->
      if String.equal name "zodal_subscription_updated.v0" then
        let level = JSON.(value |-> "level" |> as_int) in
        let count = JSON.(value |-> "count" |> as_int) in
        acc := (level, count) :: !acc) ;
  acc

(** [wait_for_stored_lines node ~count] resolves once the node has persisted
    [count] lines received over gossip, returning the number seen. *)
let wait_for_stored_lines node ~count =
  let seen = ref 0 in
  let resolved = ref false in
  let promise, resolver = Lwt.task () in
  on_event node (fun {name; _} ->
      if (not !resolved) && String.equal name "zodal_line_stored.v0" then (
        incr seen ;
        if !seen >= count then (
          resolved := true ;
          Lwt.wakeup_later resolver !seen))) ;
  promise

(** A live subscription to a node's streamed [monitor/attestable_slots] RPC. *)
type attestable_monitor = {process : Process.t; stdout : Lwt_io.input_channel}

(** [monitor_attestable_slots node ~pkh] subscribes to the streamed RPC
    [GET /profiles/<pkh>/monitor/attestable_slots] of [node] (over [curl -N]) and
    returns a live handle. Subscribe {e before} the slot's publication finalizes
    so its event is not missed; read events with {!wait_for_attestable_slot} and
    release the [curl] process with {!stop_attestable_monitor}. *)
let monitor_attestable_slots node ~pkh =
  let url =
    Format.sprintf
      "%s/profiles/%s/monitor/attestable_slots"
      (Endpoint.as_string (as_rpc_endpoint node))
      pkh
  in
  let process =
    Process.spawn
      ~name:(node.name ^ "-attestable-monitor")
      ~log_output:false
      "curl"
      ["-sN"; url]
  in
  {process; stdout = Process.stdout process}

(** [wait_for_attestable_slot monitor f] reads the streamed events (one JSON
    value per line, see [Media_type.json]) and resolves with the first [x] such
    that [f json = Some x]; fails if the stream closes first. *)
let rec wait_for_attestable_slot monitor f =
  let* line = Lwt_io.read_line_opt monitor.stdout in
  match line with
  | None ->
      Test.fail
        "the ZODA attestable-slots monitor stream closed before a matching \
         event"
  | Some line -> (
      match JSON.parse_opt ~origin:"monitor_attestable_slots" line with
      | None -> wait_for_attestable_slot monitor f
      | Some json -> (
          match f json with
          | Some result -> return result
          | None -> wait_for_attestable_slot monitor f))

(** [stop_attestable_monitor monitor] terminates the underlying [curl] process. *)
let stop_attestable_monitor monitor = Process.terminate monitor.process

let handle_event node {name; value = _; timestamp = _} =
  match name with "zodal_node_is_ready.v0" -> set_ready node | _ -> ()

let create_from_endpoint ?runner ?path ?name ?color ?data_dir ?event_pipe
    ?rpc_addr ?net_addr ?metrics_addr ?(peers = []) ?publish_slots_regularly
    ?(attesters = []) ?(operators = []) ?(observers = []) ?(bootstrap = false)
    ~l1_node_endpoint () =
  let name = match name with None -> fresh_name () | Some name -> name in
  let publish_slots_regularly =
    Option.map
      (fun (frequency, slot_index, secret_key) ->
        Format.sprintf "%d-%d-%s" frequency slot_index secret_key)
      publish_slots_regularly
  in
  let data_dir =
    match data_dir with None -> Temp.dir name | Some dir -> dir
  in
  let fresh_local_addr () =
    Format.sprintf "%s:%d" Constant.default_host (Port.fresh ())
  in
  let rpc_addr =
    match rpc_addr with None -> fresh_local_addr () | Some addr -> addr
  in
  let net_addr =
    match net_addr with None -> fresh_local_addr () | Some addr -> addr
  in
  let path = Option.value path ~default:(Uses.path Constant.octez_zodal_node) in
  let node =
    create
      ?runner
      ~path
      ~name
      ?color
      ?event_pipe
      {
        data_dir;
        rpc_addr;
        net_addr;
        metrics_addr;
        peers;
        publish_slots_regularly;
        attesters;
        operators;
        observers;
        bootstrap;
        l1_node_endpoint;
        pending_ready = [];
        runner;
      }
  in
  on_event node (handle_event node) ;
  node

(** [create_from_l1_node l1_node] builds a ZODA DAL node configured to follow
    [l1_node]. [peers] lists [host:port] addresses to connect to at startup;
    [publish_slots_regularly], when set to [(frequency, slot_index, secret_key)],
    makes the node publish a dummy slot every [frequency] finalized levels. *)
let create_from_l1_node ?runner ?path ?name ?color ?data_dir ?event_pipe
    ?rpc_addr ?net_addr ?metrics_addr ?peers ?publish_slots_regularly ?attesters
    ?operators ?observers ?bootstrap l1_node =
  let l1_node_endpoint =
    Node.as_rpc_endpoint ~local:(Node.runner l1_node = runner) l1_node
  in
  create_from_endpoint
    ?runner
    ?path
    ?name
    ?color
    ?data_dir
    ?event_pipe
    ?rpc_addr
    ?net_addr
    ?metrics_addr
    ?peers
    ?publish_slots_regularly
    ?attesters
    ?operators
    ?observers
    ?bootstrap
    ~l1_node_endpoint
    ()

let do_runlike_command ?env ?(event_level = `Info) node arguments =
  if node.status <> Not_running then
    Test.fail "ZODA DAL node %s is already running" node.name ;
  let on_terminate _status =
    trigger_ready node None ;
    unit
  in
  run
    ?runner:node.persistent_state.runner
    ?env
    ~event_level
    node
    {ready = false}
    arguments
    ~on_terminate

(** [run ?wait_ready node] starts the node daemon. When [wait_ready] (the
    default), it resolves once the node reports it is ready. *)
let run ?(wait_ready = true) ?env ?event_level node =
  let peers_args =
    List.concat_map (fun peer -> ["--peers"; peer]) node.persistent_state.peers
  in
  let publish_slots_regularly_args =
    match node.persistent_state.publish_slots_regularly with
    | None -> []
    | Some value -> ["--publish-slots-regularly"; value]
  in
  let attesters_args =
    List.concat_map
      (fun pkh -> ["--attester"; pkh])
      node.persistent_state.attesters
  in
  let operators_args =
    List.concat_map
      (fun s -> ["--operator"; string_of_int s])
      node.persistent_state.operators
  in
  let observers_args =
    List.concat_map
      (fun s -> ["--observer"; string_of_int s])
      node.persistent_state.observers
  in
  let bootstrap_args =
    if node.persistent_state.bootstrap then ["--bootstrap"] else []
  in
  let metrics_args =
    match node.persistent_state.metrics_addr with
    | None -> []
    | Some addr -> ["--metrics-addr"; addr]
  in
  let* () =
    do_runlike_command
      ?env
      ?event_level
      node
      ([
         "run";
         "--data-dir";
         node.persistent_state.data_dir;
         "--endpoint";
         Endpoint.as_string node.persistent_state.l1_node_endpoint;
         "--rpc-addr";
         node.persistent_state.rpc_addr;
         "--net-addr";
         node.persistent_state.net_addr;
         (* PoW 0 keeps identity generation instant in tests. *)
         "--expected-pow";
         "0";
       ]
      @ peers_args @ publish_slots_regularly_args @ attesters_args
      @ operators_args @ observers_args @ bootstrap_args @ metrics_args)
  in
  if wait_ready then wait_for_ready node else unit
