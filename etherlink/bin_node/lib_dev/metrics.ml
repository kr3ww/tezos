(*****************************************************************************)
(*                                                                           *)
(* SPDX-License-Identifier: MIT                                              *)
(* Copyright (c) 2024 Nomadic Labs <contact@nomadic-labs.com>                *)
(*                                                                           *)
(*****************************************************************************)

open Prometheus

(* The registry and the callback needs to be redefined because
   Prometheus always use the {!CollectRegistry.default}. However, if
   we use the default one, we link the metrics of the octez-node, the
   solution is to create a new registry and implement the callback
   that serves this new registry specifically. *)

let registry = CollectorRegistry.create ()

module Cohttp (Server : Cohttp_lwt.S.Server) = struct
  let callback _conn req _body =
    let open Cohttp in
    let open Lwt_syntax in
    let uri = Request.uri req in
    match (Request.meth req, Uri.path uri) with
    | `GET, "/metrics" ->
        let* data = CollectorRegistry.collect registry in
        let body =
          Fmt.to_to_string Prometheus_app.TextFormat_0_0_4.output data
        in
        let headers =
          Header.init_with "Content-Type" "text/plain; version=0.0.4"
        in
        Server.respond_string ~status:`OK ~headers ~body ()
    | _ -> Server.respond_error ~status:`Bad_request ~body:"Bad request" ()
end

module Metrics_server = Cohttp (Cohttp_lwt_unix.Server)

let namespace = Tezos_version.Octez_node_version.namespace

let subsystem = "evm_node"

module Chain = struct
  type t = {head : Gauge.t; confirmed_head : Gauge.t}

  let init name =
    let head =
      Gauge.v_label
        ~registry
        ~label_name:"head"
        ~help:"Level of the current node's head"
        ~namespace
        ~subsystem
        "head"
        name
    in
    let confirmed_head =
      Gauge.v_label
        ~registry
        ~label_name:"confirmed_head"
        ~help:"Level of the rollup node's head"
        ~namespace
        ~subsystem
        "confirmed_head"
        name
    in
    {head; confirmed_head}
end

module Info = struct
  let init ~devmode ~mode =
    let commit_hash =
      Tezos_version_value.Current_git_info.abbreviated_commit_hash
    in
    let commit_date = Tezos_version_value.Current_git_info.committer_date in
    let metric =
      Gauge.v_labels
        ~registry
        ~help:"Information"
        ~namespace
        ~subsystem
        ~label_names:["commit_hash"; "commit_date"; "devmode"; "mode"]
        "info"
    in
    ignore
      (Gauge.labels
         metric
         [commit_hash; commit_date; string_of_bool devmode; mode])
end

module Block = struct
  type t = {time_processed : Gauge.t}

  module Process_time_histogram = Histogram (struct
    let spec = Histogram_spec.of_list [0.1; 0.1; 0.5; 1.; 2.; 5.; 10.]
  end)

  let process_time_histogram =
    Process_time_histogram.v
      ~registry
      ~namespace
      ~subsystem
      ~help:"The time the EVM node spent processing a block"
      "block_process_time_histogram"

  module Transactions = struct
    let counter_transactions = ref 0.

    let counter_delayed_transactions = ref 0.
  end

  let init name =
    let time_processed =
      Gauge.v_label
        ~registry
        ~label_name:"time_processed"
        ~help:"Time to process the head block"
        ~namespace
        ~subsystem
        "time_processed"
        name
    in
    CollectorRegistry.register
      registry
      MetricInfo.
        {
          name =
            MetricName.v
              (String.concat "_" [namespace; subsystem; "transactions"]);
          help = "Number of transactions";
          metric_type = Gauge;
          label_names = [];
        }
      (fun () ->
        let transactions = !Transactions.counter_transactions in
        Transactions.counter_transactions := 0. ;
        LabelSetMap.singleton [] [Prometheus.Sample_set.sample transactions]) ;
    CollectorRegistry.register
      registry
      MetricInfo.
        {
          name =
            MetricName.v
              (String.concat "_" [namespace; subsystem; "delayed_transactions"]);
          help = "Number of delayed transactions";
          metric_type = Gauge;
          label_names = [];
        }
      (fun () ->
        let transactions = !Transactions.counter_transactions in
        Transactions.counter_transactions := 0. ;
        LabelSetMap.singleton [] [Prometheus.Sample_set.sample transactions]) ;
    {time_processed}
end

module Rpc = struct
  let metrics =
    Prometheus.Summary.v_labels
      ~registry
      ~label_names:["endpoint"; "method"]
      ~help:"RPC endpoint call counts and sum of execution times."
      ~namespace
      ~subsystem
      "calls"
end

type t = {chain : Chain.t; block : Block.t}

let metrics =
  let name = "Etherlink" in
  let chain = Chain.init name in
  let block = Block.init name in
  {chain; block}

let set_level ~level = Gauge.set metrics.chain.head (Z.to_float level)

let set_confirmed_level ~level =
  Gauge.set metrics.chain.confirmed_head (Z.to_float level)

let set_block ~time_processed ~transactions ~delayed_transactions =
  let pt = Ptime.Span.to_float_s time_processed in
  Block.(Process_time_histogram.(observe process_time_histogram pt)) ;
  Gauge.set metrics.block.time_processed pt ;
  Block.Transactions.counter_transactions :=
    !Block.Transactions.counter_transactions +. Int.to_float transactions ;
  Block.Transactions.counter_delayed_transactions :=
    !Block.Transactions.counter_delayed_transactions
    +. Int.to_float delayed_transactions
