(*****************************************************************************)
(*                                                                           *)
(* SPDX-License-Identifier: MIT                                              *)
(* SPDX-FileCopyrightText: 2026 Nomadic Labs <contact@nomadic-labs.com>       *)
(*                                                                           *)
(*****************************************************************************)

(* Post-quantum (ZODA) DAL tezt-cloud scenario — a sandbox-only sibling of
   {!Dal} ([tezt/tests/cloud/dal.ml]) driving the ZODA DAL node
   ([octez-dal-node]) instead of the KZG one. See
   [dal-pq-notes/cloud-dal-zodal-port.md].

   It deploys a bootstrap L1 node with a bootstrap ZODA DAL node, ZODA
   producers/observers, and a set of DAL-attesting bakers — each an [octez-baker]
   daemon with its own ZODA [--attester] node — then runs a per-level loop that
   publishes slots and observes their availability, the DAL committee, and
   per-delegate / per-dimension (row/col) attestation.

   Divergences from {!Dal}, deliberate for this MVP: sandbox only
   ([network = `Sandbox], [simulate_network = Disabled]; public-network /
   yes-crypto / snapshot deferred); no etherlink / echo-rollup / teztale /
   disconnect / stresstest / Prometheus node scraping. *)

module Cryptobox = Dal_common.Cryptobox
open Agent_kind
open Scenarios_helpers
open Tezos

(* ZODA sandbox DAL parameters, mirroring [tezt/tests/zodal.ml]'s
   [init_layer1_with_dal]: a small 32x32 square (page_size 15, slot_size 1024 ⇒
   128 lines) and few slots, so the node's per-line work and topic set stay
   small. [dal_topic_coverage = 4] keeps a delegate's topic assignment a strict
   subset of all topics (zoda-agents.md §3). *)
let zoda_page_size = 15

let default_slot_size = 1024

let default_number_of_slots = 4

let default_dal_topic_coverage = 4

let default_attestation_threshold = 10

(* Every [summary_period] observed levels, [observe_level] rolls up a Notice
   summary line (and a windowed availability-rate gauge) over the window. *)
let summary_period = 50

type summary_acc = {
  mutable window_start : int;
  mutable levels : int;
  mutable available_levels : int;
  mutable sum_attesters : int;
  mutable sum_rows : int;
  mutable sum_cols : int;
}

let summary =
  {
    window_start = 0;
    levels = 0;
    available_levels = 0;
    sum_attesters = 0;
    sum_rows = 0;
    sum_cols = 0;
  }

type configuration = {
  stake : int64 list Lwt.t;
  bakers : string list; (* unencrypted secret keys *)
  dal_node_producers : int list; (* slot indices *)
  observers_slot_indices : int list list;
  observer_pkhs : string list;
  protocol : Protocol.t;
  network : Network.t;
  simulate_network : Network_simulation.t;
  bootstrap : bool;
  data_dir : string option;
  external_rpc : bool;
  memtrace : bool;
  ppx_profiling_verbosity : string option;
  ppx_profiling_backends : string list;
  slot_size : int option;
  number_of_slots : int option;
  attestation_lag : int option;
  parameters_file : string option;
      (* [--parameters-file]: a base protocol-parameters JSON used as-is (e.g.
         mainnet-scale params) instead of the built-in default + small ZODA
         sandbox square. *)
  producers_delay : int;
  publish_slots_regularly : bool;
  octez_release : string option;
  refresh_binaries : bool;
  proxy_localhost : bool;
}

type bootstrap = {
  node : Node.t;
  dal_node : Zodal_node.t;
  baker_pkhs : string list; (* the delegates baking (and DAL-attesting) *)
  client : Client.t;
  node_p2p_endpoint : string;
  node_rpc_endpoint : Endpoint.t;
  dal_node_p2p_endpoint : string option;
}

type t = {
  configuration : configuration;
  cloud : Cloud.t;
  bootstrap : bootstrap;
  some_node_rpc_endpoint : Endpoint.t;
  bakers : Zodal_baker_helpers.baker list;
  producers : Zodal_node_helpers.producer list;
  observers : Zodal_node_helpers.observer list;
  parameters : Dal_common.Parameters.t;
  first_level : int;
}

let number_of_slots configuration =
  match configuration.number_of_slots with
  | Some n -> n
  | None ->
      (* Enough slots to cover every producer index. *)
      max
        default_number_of_slots
        (1 + List.fold_left max (-1) configuration.dal_node_producers)

let init_sandbox_and_activate_protocol cloud (configuration : configuration)
    agent =
  let dal_bootstrap_node_net_port = Agent.next_available_port agent in
  let dal_config : Cryptobox.Config.t =
    {
      activated = true;
      bootstrap_peers =
        [Format.asprintf "127.0.0.1:%d" dal_bootstrap_node_net_port];
    }
  in
  let name = "bootstrap-node" in
  let data_dir =
    configuration.data_dir |> Option.map (fun data_dir -> data_dir // name)
  in
  toplog "Init: bootstrap L1 node" ;
  let* bootstrap_node =
    Node_helpers.init
      ?data_dir
      ~rpc_external:configuration.external_rpc
      ~dal_config
      ~name
      configuration.network
      ~with_yes_crypto:false
      ~snapshot:Snapshot_helpers.No_snapshot
      ~ppx_profiling_verbosity:configuration.ppx_profiling_verbosity
      ~ppx_profiling_backends:configuration.ppx_profiling_backends
      cloud
      agent
  in
  let* () = Node.wait_for_ready bootstrap_node in
  let* () = init_explorus cloud bootstrap_node in
  toplog "Init: create bootstrap ZODA DAL node" ;
  let* dal_bootstrap_node =
    Zodal_node.Agent.create
      ~net_port:dal_bootstrap_node_net_port
      ~name:"bootstrap-dal-node"
      ~node:bootstrap_node
      ~bootstrap:true
      cloud
      agent
  in
  let* stake = configuration.stake in
  if stake = [] then
    Test.fail
      ~__LOC__
      "The ZODAL scenario needs at least one baker delegate: pass --stake (for \
       example --stake 1)." ;
  let* client = Client.init ~endpoint:(Node bootstrap_node) () in
  toplog "Init: generate baker accounts" ;
  let* baker_accounts =
    Lwt_list.mapi_s
      (fun i _stake ->
        let* delegates =
          Client.stresstest_gen_keys
            ~alias_prefix:(Format.sprintf "baker-%d" i)
            1
            client
        in
        List.map
          (fun delegate -> Baker_helpers.{delegate; consensus_key = None})
          delegates
        |> return)
      stake
  in
  toplog "Init: generate producer accounts" ;
  let* producer_accounts =
    Client.stresstest_gen_keys
      ~alias_prefix:"dal_producer"
      (List.length configuration.dal_node_producers)
      client
  in
  let slot_size =
    Option.value configuration.slot_size ~default:default_slot_size
  in
  let number_of_slots = number_of_slots configuration in
  (match configuration.parameters_file with
  | Some path when not (Sys.file_exists path) ->
      Test.fail ~__LOC__ "--parameters-file %s does not exist." path
  | Some path -> toplog "Init: base parameters from %s; activate protocol" path
  | None -> toplog "Init: write parameter file and activate protocol") ;
  let* parameter_file =
    let base =
      match configuration.parameters_file with
      | Some path -> Either.left path
      | None -> Either.right (configuration.protocol, None)
    in
    let bootstrap_accounts =
      List.mapi
        (fun i Baker_helpers.{delegate; _} ->
          ( delegate,
            Some
              {
                Protocol.balance =
                  Some (Int64.mul (List.nth stake i) 1_000_000_000_000L);
                consensus_key = None;
                delegate = None;
              } ))
        (List.flatten baker_accounts)
    in
    let additional_bootstrap_accounts =
      List.map
        (fun key ->
          ( key,
            Some
              {
                Protocol.balance = Some 1_000_000_000_000L;
                consensus_key = None;
                delegate = None;
              },
            false ))
        producer_accounts
    in
    let attestation_lag_override =
      match configuration.attestation_lag with
      | Some lag -> [(["dal_parametric"; "attestation_lag"], `Int lag)]
      | None -> []
    in
    let overrides =
      match configuration.parameters_file with
      | Some _ ->
          (* Trust the base file's DAL parameters as-is; only force the feature
             on and layer any explicit CLI tweaks
             ([--slot-size] / [--number-of-slots] / [--attestation-lag]). *)
          [(["dal_parametric"; "feature_enable"], `Bool true)]
          @ (match configuration.slot_size with
            | Some s -> [(["dal_parametric"; "slot_size"], `Int s)]
            | None -> [])
          @ (match configuration.number_of_slots with
            | Some n -> [(["dal_parametric"; "number_of_slots"], `Int n)]
            | None -> [])
          @ attestation_lag_override
      | None ->
          (* Built-in default params + the small ZODA sandbox square ([slot_size]
             and [number_of_slots] already fold in their CLI overrides). *)
          [
            (["dal_parametric"; "feature_enable"], `Bool true);
            (["dal_parametric"; "slot_size"], `Int slot_size);
            (["dal_parametric"; "page_size"], `Int zoda_page_size);
            (["dal_parametric"; "number_of_slots"], `Int number_of_slots);
            ( ["dal_parametric"; "dal_topic_coverage"],
              `Int default_dal_topic_coverage );
            ( ["dal_parametric"; "attestation_threshold_rows"],
              `Int default_attestation_threshold );
            ( ["dal_parametric"; "attestation_threshold_cols"],
              `Int default_attestation_threshold );
          ]
          @ attestation_lag_override
    in
    Protocol.write_parameter_file
      ~overwrite_bootstrap_accounts:(Some bootstrap_accounts)
      ~additional_bootstrap_accounts
      ~base
      overrides
  in
  let* () =
    Client.activate_protocol_and_wait
      ~timestamp:Client.Now
      ~parameter_file
      ~protocol:configuration.protocol
      client
  in
  toplog "Init: run bootstrap ZODA DAL node" ;
  let* () =
    Zodal_node.Agent.run
      ~prometheus:Tezt_cloud_cli.prometheus
      ~memtrace:configuration.memtrace
      ~event_level:`Notice
      ~ppx_profiling_verbosity:configuration.ppx_profiling_verbosity
      ~ppx_profiling_backends:configuration.ppx_profiling_backends
      dal_bootstrap_node
  in
  let baker_pkhs =
    List.map
      (fun Baker_helpers.{delegate; _} -> delegate.Account.public_key_hash)
      (List.flatten baker_accounts)
  in
  (* Each baker daemon has its own attester DAL node (see zodal_baker_helpers),
     so none is created here. *)
  let bootstrap =
    {
      node = bootstrap_node;
      dal_node = dal_bootstrap_node;
      baker_pkhs;
      client;
      node_p2p_endpoint = Node.point_str bootstrap_node;
      node_rpc_endpoint = Node.as_rpc_endpoint bootstrap_node;
      dal_node_p2p_endpoint = Some (Zodal_node.point dal_bootstrap_node);
    }
  in
  Lwt.return (bootstrap, baker_accounts, producer_accounts)

let init ~(configuration : configuration) cloud next_agent =
  toplog "Init" ;
  let* bootstrap_agent =
    (* The MVP always runs a bootstrap agent (sandbox). *)
    next_agent ~name:(name_of Bootstrap)
  in
  let* producers_agents =
    Lwt_list.map_s
      (fun slot_index ->
        let* agent = next_agent ~name:(name_of (Producer slot_index)) in
        return (agent, slot_index))
      configuration.dal_node_producers
  in
  let* observers_slot_index_agents =
    Lwt_list.map_s
      (fun slot_indexes ->
        let* agent =
          next_agent ~name:(name_of (Observer (`Indexes slot_indexes)))
        in
        return (`Slot_indexes slot_indexes, agent))
      configuration.observers_slot_indices
  in
  let* observers_bakers_agents =
    Lwt_list.map_s
      (fun pkh ->
        let* agent = next_agent ~name:(name_of (Observer (`Pkh pkh))) in
        return (`Pkh pkh, agent))
      configuration.observer_pkhs
  in
  let* bootstrap, baker_accounts, producer_accounts =
    init_sandbox_and_activate_protocol cloud configuration bootstrap_agent
  in
  toplog "Init: baker daemons (with ZODA attester DAL nodes)" ;
  let* bakers =
    Zodal_baker_helpers.init_bakers
      cloud
      ~data_dir:configuration.data_dir
      ~external_rpc:configuration.external_rpc
      ~network:configuration.network
      ~memtrace:configuration.memtrace
      ~ppx_profiling_verbosity:configuration.ppx_profiling_verbosity
      ~ppx_profiling_backends:configuration.ppx_profiling_backends
      ~with_dal:true
      ~node_p2p_endpoint:bootstrap.node_p2p_endpoint
      ~dal_node_p2p_endpoint:bootstrap.dal_node_p2p_endpoint
      ~baker_accounts
      next_agent
  in
  toplog "Init: producers and observers" ;
  let* producers =
    Lwt_list.mapi_p
      (fun i ((agent, slot_index), account) ->
        Zodal_node_helpers.init_producer
          cloud
          ~data_dir:configuration.data_dir
          ~simulate_network:configuration.simulate_network
          ~external_rpc:configuration.external_rpc
          ~network:configuration.network
          ~snapshot:Snapshot_helpers.No_snapshot
          ~memtrace:configuration.memtrace
          ~ppx_profiling_verbosity:configuration.ppx_profiling_verbosity
          ~ppx_profiling_backends:configuration.ppx_profiling_backends
          ~node_p2p_endpoint:bootstrap.node_p2p_endpoint
          ~dal_node_p2p_endpoint:bootstrap.dal_node_p2p_endpoint
          ?publish_slots_regularly:
            (if configuration.publish_slots_regularly then
               Some configuration.producers_delay
             else None)
          account
          i
          slot_index
          agent)
      (List.combine producers_agents producer_accounts)
  and* observers =
    Lwt_list.mapi_p
      (fun i (topic, agent) ->
        Zodal_node_helpers.init_observer
          cloud
          ~data_dir:configuration.data_dir
          ~simulate_network:configuration.simulate_network
          ~external_rpc:configuration.external_rpc
          ~network:configuration.network
          ~snapshot:Snapshot_helpers.No_snapshot
          ~memtrace:configuration.memtrace
          ~ppx_profiling_verbosity:configuration.ppx_profiling_verbosity
          ~ppx_profiling_backends:configuration.ppx_profiling_backends
          ~node_p2p_endpoint:bootstrap.node_p2p_endpoint
          ~dal_node_p2p_endpoint:bootstrap.dal_node_p2p_endpoint
          ~topic
          i
          agent)
      (observers_slot_index_agents @ observers_bakers_agents)
  in
  let some_node_rpc_endpoint = bootstrap.node_rpc_endpoint in
  let* parameters =
    Dal_common.Parameters.from_endpoint some_node_rpc_endpoint
  in
  let* first_level = Network.get_level some_node_rpc_endpoint in
  Lwt.return
    {
      configuration;
      cloud;
      bootstrap;
      some_node_rpc_endpoint;
      bakers;
      producers;
      observers;
      parameters;
      first_level;
    }

(* Decode a per-delegate DAL attestation bitset, preserving the ZODA row/col
   dimensions (the [Dal_common] wrapper folds them to row ∩ col). Returns the
   number of (slot, lag) cells the delegate attested in the row and in the
   column dimension, summed across lags. *)
let decode_attestation_dimensions endpoint ~level str =
  RPC_core.call endpoint
  @@ RPC_core.make
       GET
       [
         "chains";
         "main";
         "blocks";
         string_of_int level;
         "helpers";
         "decode_dal_attestation";
         str;
       ]
       (fun json ->
         JSON.as_list json
         |> List.fold_left
              (fun (row, col) entry ->
                let len field =
                  JSON.(entry |-> field |> as_list |> List.length)
                in
                (row + len "row_slot_indices", col + len "col_slot_indices"))
              (0, 0))

(* Per-level DAL accounting. Beyond the aggregate slot-availability bitset (one
   bit per slot, set once a slot's row and column dimensions each clear the
   stake-weighted threshold — availability-accounting.md), it reports the DAL
   committee size (from the ZODA per-cycle [topic_assignment]) and, from the
   block's attestation operations, how many delegates attested with DAL content
   and how many row/col cells they covered. All are pushed as gauges. *)
let observe_level t ~level =
  let endpoint = t.some_node_rpc_endpoint in
  (* (1) Aggregate slot availability. *)
  let* metadata =
    Node.RPC.call t.bootstrap.node @@ RPC.get_chain_block_metadata ()
  in
  let* available =
    match metadata.RPC.dal_attestation with
    | Some bitset when not (String.equal bitset "0") ->
        let* decoded =
          Dal_common.Slot_availability.decode
            t.configuration.protocol
            (Node.as_rpc_endpoint t.bootstrap.node)
            t.parameters
            bitset
        in
        (* [decoded] is indexed by attestation lag then slot index; a slot counts
           as available if it is available in some lag. *)
        List.init t.parameters.number_of_slots Fun.id
        |> List.filter (fun slot ->
               Array.exists
                 (fun per_slot ->
                   slot < Array.length per_slot && per_slot.(slot))
                 decoded)
        |> List.length |> return
    | _ -> return 0
  in
  (* (2) DAL committee: delegates with a non-empty per-cycle topic assignment. *)
  let* committee_json =
    RPC_core.call endpoint
    @@ RPC.get_chain_block_context_dal_topic_assignment
         ~delegates:t.bootstrap.baker_pkhs
         ()
  in
  let committee_size, assigned_topics =
    JSON.as_list committee_json
    |> List.fold_left
         (fun (members, topics) entry ->
           let n = JSON.(entry |-> "topics" |> as_list |> List.length) in
           if n > 0 then (members + 1, topics + n) else (members, topics))
         (0, 0)
  in
  (* (3) Per-delegate, per-dimension attestation from the block's consensus
     operations. Sandbox delegates are ed25519, so each attests with a single
     [attestation_with_dal] operation (BLS [attestations_aggregate] is not
     produced here). *)
  let* operations =
    RPC_core.call endpoint
    @@ RPC.get_chain_block_operations ~block:(string_of_int level) ()
  in
  let consensus_operations = JSON.(operations |=> 0 |> as_list) in
  let* dal_attesters, row_cells, col_cells =
    Lwt_list.fold_left_s
      (fun (attesters, row, col) op ->
        let content = JSON.(op |-> "contents" |=> 0) in
        match JSON.(content |-> "kind" |> as_string) with
        | "attestation_with_dal" ->
            let str = JSON.(content |-> "dal_attestation" |> as_string) in
            let* r, c = decode_attestation_dimensions endpoint ~level str in
            return (attesters + 1, row + r, col + c)
        | _ -> return (attesters, row, col))
      (0, 0, 0)
      consensus_operations
  in
  toplog
    "Level %d: available=%d committee=%d (topics=%d) dal_attesters=%d rows=%d \
     cols=%d"
    level
    available
    committee_size
    assigned_topics
    dal_attesters
    row_cells
    col_cells ;
  let push ~name ~help value =
    Cloud.push_metric
      t.cloud
      ~help
      ~typ:`Gauge
      ~name
      ~labels:[]
      (float_of_int value)
  in
  push
    ~name:"zodal_dal_available_slots"
    ~help:"DAL slots marked available at this level"
    available ;
  push
    ~name:"zodal_dal_committee_size"
    ~help:"Delegates with a non-empty DAL topic assignment"
    committee_size ;
  push
    ~name:"zodal_dal_attesters"
    ~help:"Delegates attesting with DAL content"
    dal_attesters ;
  push
    ~name:"zodal_dal_row_cells"
    ~help:"Row-dimension (slot,lag) cells attested across delegates"
    row_cells ;
  push
    ~name:"zodal_dal_col_cells"
    ~help:"Column-dimension (slot,lag) cells attested across delegates"
    col_cells ;
  (* Roll up a periodic summary over the last [summary_period] levels. *)
  if summary.levels = 0 then summary.window_start <- level ;
  summary.levels <- summary.levels + 1 ;
  if available >= 1 then
    summary.available_levels <- summary.available_levels + 1 ;
  summary.sum_attesters <- summary.sum_attesters + dal_attesters ;
  summary.sum_rows <- summary.sum_rows + row_cells ;
  summary.sum_cols <- summary.sum_cols + col_cells ;
  if summary.levels >= summary_period then (
    let n = summary.levels in
    let rate =
      100. *. float_of_int summary.available_levels /. float_of_int n
    in
    toplog
      "Summary [levels %d-%d]: available %d/%d (%.0f%%), committee=%d, avg \
       attesters=%.1f, avg rows=%.1f, avg cols=%.1f"
      summary.window_start
      level
      summary.available_levels
      n
      rate
      committee_size
      (float_of_int summary.sum_attesters /. float_of_int n)
      (float_of_int summary.sum_rows /. float_of_int n)
      (float_of_int summary.sum_cols /. float_of_int n) ;
    push
      ~name:"zodal_dal_availability_rate"
      ~help:
        "Percent of levels with an available DAL slot over the last summary \
         window"
      (int_of_float rate) ;
    summary.window_start <- 0 ;
    summary.levels <- 0 ;
    summary.available_levels <- 0 ;
    summary.sum_attesters <- 0 ;
    summary.sum_rows <- 0 ;
    summary.sum_cols <- 0) ;
  Lwt.return_unit

let wait_for_level t level =
  let* _ = Node.wait_for_level t.bootstrap.node level in
  Lwt.return_unit

(* Publish this level's slots (unless the producers self-publish or are not yet
   ready), injecting via the bootstrap client so the operation reaches the
   baking mempool without waiting for cross-node propagation. *)
let maybe_produce t level =
  if Zodal_node_helpers.producers_not_ready ~producers:t.producers then (
    toplog "Producers not ready for level %d" level ;
    Lwt.return_unit)
  else if t.configuration.publish_slots_regularly then Lwt.return_unit
  else
    List.init (List.length t.configuration.dal_node_producers) Fun.id
    |> Lwt_list.iter_p (fun i ->
           Zodal_node_helpers.produce_slot
             ~client:t.bootstrap.client
             ~producers:t.producers
             ~producers_delay:t.configuration.producers_delay
             level
             i)

(* The [octez-baker] daemons produce blocks; the loop only waits for each level,
   publishes, and observes. *)
let rec loop t level =
  let observe =
    let* () = wait_for_level t level in
    observe_level t ~level
  in
  (* Fire-and-forget the publications so they race the daemons' block
     production, as in {!Dal}'s loop. *)
  let _ = maybe_produce t level in
  let* () = observe in
  loop t (level + 1)

let yes_wallet_exe = Uses.path Constant.yes_wallet

let register (module Cli : Scenarios_cli.Dal) =
  (match (Cli.network, Cli.simulate_network) with
  | `Sandbox, Network_simulation.Disabled -> ()
  | _ ->
      Test.fail
        ~__LOC__
        "The ZODA (ZODAL) cloud scenario is sandbox-only for now: use \
         `--network sandbox` and no `--simulate-network`.") ;
  let parsed_stake =
    Stake_repartition.Dal.parse_arg
      ~stake_arg:Cli.stake
      ~simulation_arg:Cli.simulate_network
  in
  let dal_node_producers =
    let last_index = ref (-1) in
    List.init Cli.producers (fun i ->
        match List.nth_opt Cli.dal_producers_slot_indices i with
        | None ->
            incr last_index ;
            !last_index
        | Some index ->
            last_index := index ;
            index)
  in
  let configuration =
    {
      stake = parsed_stake;
      bakers = Cli.bakers;
      dal_node_producers;
      observers_slot_indices = Cli.observers_slot_indices;
      observer_pkhs = Cli.observer_pkhs;
      protocol = Cli.protocol;
      network = Cli.network;
      simulate_network = Cli.simulate_network;
      bootstrap = Cli.bootstrap;
      data_dir = Cli.data_dir;
      external_rpc = Cli.node_external_rpc_server;
      memtrace = Cli.memtrace;
      ppx_profiling_verbosity = Cli.ppx_profiling_verbosity;
      ppx_profiling_backends = Cli.ppx_profiling_backends;
      slot_size = Cli.slot_size;
      number_of_slots = Cli.number_of_slots;
      attestation_lag = Cli.attestation_lag;
      parameters_file = Cli.parameters_file;
      producers_delay = Cli.producers_delay;
      publish_slots_regularly = Cli.publish_slots_regularly;
      octez_release = Cli.octez_release;
      refresh_binaries = Cli.refresh_binaries;
      proxy_localhost = Cli.proxy_localhost;
    }
  in
  toplog "Parsing CLI done" ;
  let vms =
    (* One [Baker] agent (daemon) per stake entry. *)
    let* stake = configuration.stake in
    return
    @@ List.concat
         [
           (if configuration.bootstrap then [Bootstrap] else []);
           List.mapi (fun i _ -> Baker i) stake;
           List.map (fun i -> Producer i) configuration.dal_node_producers;
           List.map
             (fun indexes -> Observer (`Indexes indexes))
             configuration.observers_slot_indices;
           List.map (fun pkh -> Observer (`Pkh pkh)) configuration.observer_pkhs;
         ]
  in
  let docker_image =
    Option.map
      (fun tag -> Agent.Configuration.Octez_release {tag})
      configuration.octez_release
  in
  let default_vm_configuration ~name =
    Agent.Configuration.make ?docker_image ~name ()
  in
  let vms () =
    let* vms in
    List.map
      (fun agent_kind -> default_vm_configuration ~name:(name_of agent_kind))
      vms
    |> return
  in
  Cloud.register
    ~vms
    ~proxy_files:
      ([
         yes_wallet_exe;
         Format.asprintf
           "src/%s/parameters/mainnet-parameters.json"
           (Protocol.directory configuration.protocol);
         "octez-node";
       ]
      @
      if configuration.refresh_binaries then
        [
          "octez-dal-node";
          "octez-client";
          Tezt_wrapper.Uses.path Constant.octez_agnostic_baker;
        ]
      else [])
    ~proxy_args:[]
    ~__FILE__
    ~title:"ZODA DAL node benchmark"
    ~tags:[]
    (fun cloud ->
      let agents = Cloud.agents cloud in
      let next_agent ~name =
        let agent =
          match List.find_opt (fun agent -> Agent.name agent = name) agents with
          | None ->
              if configuration.proxy_localhost then List.hd agents
              else Test.fail ~__LOC__ "Agent not found: %s" name
          | Some agent -> agent
        in
        Lwt.return agent
      in
      let* t = init ~configuration cloud next_agent in
      toplog "Starting main loop" ;
      (* [t.first_level] is the current head; the loop publishes for and bakes
         [first_level + 1] onward. *)
      loop t t.first_level)
