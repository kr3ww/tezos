(*****************************************************************************)
(*                                                                           *)
(* SPDX-License-Identifier: MIT                                              *)
(* SPDX-FileCopyrightText: 2026 Nomadic Labs <contact@nomadic-labs.com>      *)
(*                                                                           *)
(*****************************************************************************)

(* Prometheus collectors for the ZODA DAL node, served by {!Metrics}. A faithful
   sibling of [src/lib_dal_node/dal_metrics.ml]: the ZODA-specific
   proximity-coverage latency histograms ({!Node_metrics}) plus a port of the KZG
   gossipsub-worker introspection collectors ({!GS}). The KZG shard / store /
   amplification collectors are not ported yet. *)

module Cryptobox = Tezos_crypto_zodal.Cryptobox

(* Same [dal_node_*] namespace/subsystem as the KZG node, so an existing DAL
   dashboard scrapes the ZODA node unchanged. *)
let namespace = "dal"

module Node_metrics = struct
  let subsystem = "node"

  (* Bespoke bucket spec shared by the node's seconds-scale duration histograms
     (proximity-coverage latency, line-reception span, dissemination hold).
     [DefaultHistogram] tops out at 10s — the KZG shard/amplification-timing scale
     — but these are deadline-anchored: the alert they exist to raise is a
     distribution creeping toward the attestation deadline, which sits at
     [attestation_lag × block_delay] ≈ tens of seconds. With the default buckets
     every observation past 10s collapses into [+Inf] and [histogram_quantile]
     cannot tell "12s" from "60s". These buckets span sub-second to ~2 minutes so
     the deadline regime stays resolvable, mirroring how the KZG node builds a
     bespoke [Attestation_lag_histogram] rather than reusing [DefaultHistogram]. *)
  module Seconds_histogram = Prometheus.Histogram (struct
    let spec =
      Prometheus.Histogram_spec.of_list
        [
          0.05;
          0.1;
          0.25;
          0.5;
          1.;
          2.;
          3.;
          5.;
          8.;
          12.;
          20.;
          30.;
          45.;
          60.;
          90.;
          120.;
        ]
  end)

  (* Seconds from the moment a slot's proximity test can first run (its
     publication commitment and proof vectors are both cached — the
     "inputs-available" origin) to the moment the node has verified every line it
     is accountable for on the dimension, i.e. can vouch that dimension. This is
     the node-local verdict latency. One histogram per dimension keeps the two
     arrival paths (rows vs columns) separable. *)
  let proximity_coverage_row_latency =
    Seconds_histogram.v
      ~help:
        "Seconds between a published slot's inputs becoming available (its \
         publication commitment and proof vectors are both cached) and the \
         node having verified every row it is accountable for."
      ~namespace
      ~subsystem
      "proximity_coverage_row_latency_seconds"

  let proximity_coverage_col_latency =
    Seconds_histogram.v
      ~help:
        "Seconds between a published slot's inputs becoming available (its \
         publication commitment and proof vectors are both cached) and the \
         node having verified every column it is accountable for."
      ~namespace
      ~subsystem
      "proximity_coverage_col_latency_seconds"

  (* --- Line reception / propagation (#3), the ZODA counterpart of the KZG
     node's shard-reception timing (number_of_stored_shards + slot_metrics). --- *)

  let number_of_stored_lines =
    Prometheus.Counter.v
      ~help:"Number of lines stored (received over gossip and validated)"
      ~namespace
      ~subsystem
      "number_of_stored_lines"

  (* First-line-to-last-line spread of a slot's line arrivals — how long the set
     of lines took to propagate to this node once the first arrived. Same seconds
     scale (and bespoke buckets) as the coverage-latency histograms. *)
  let lines_reception_span =
    Seconds_histogram.v
      ~help:
        "Seconds between the first and last line of a slot received over \
         gossip by this node (line-arrival propagation spread)."
      ~namespace
      ~subsystem
      "lines_reception_span_seconds"

  (* --- Producer dissemination (#2) --- *)

  (* Seconds from a locally produced slot being staged (encoded and cached, before
     its [Publish_commitment] lands) to the node broadcasting its lines once the
     publication is finalized on L1. This is the producer hold and structurally
     includes the ~2-block finalization wait the note points at. Same seconds
     scale (and bespoke buckets) as the latency histograms. *)
  let slot_dissemination_hold =
    Seconds_histogram.v
      ~help:
        "Seconds from a locally produced slot being staged (encoded and \
         cached) to the node broadcasting its lines once its publication is \
         finalized on L1 (producer dissemination hold, incl. the finalization \
         wait)."
      ~namespace
      ~subsystem
      "slot_dissemination_hold_seconds"

  let number_of_broadcast_lines =
    Prometheus.Counter.v
      ~help:"Number of lines broadcast on gossip by this node (as a producer)"
      ~namespace
      ~subsystem
      "number_of_broadcast_lines"
end

let observe_proximity_coverage_latency ~dimension seconds =
  let histogram =
    match dimension with
    | Cryptobox.Row -> Node_metrics.proximity_coverage_row_latency
    | Cryptobox.Col -> Node_metrics.proximity_coverage_col_latency
  in
  Node_metrics.Seconds_histogram.observe histogram seconds

let line_stored () =
  Prometheus.Counter.inc_one Node_metrics.number_of_stored_lines

let observe_lines_reception_span seconds =
  Node_metrics.Seconds_histogram.observe
    Node_metrics.lines_reception_span
    seconds

let observe_dissemination_hold seconds =
  Node_metrics.Seconds_histogram.observe
    Node_metrics.slot_dissemination_hold
    seconds

let lines_broadcast n =
  Prometheus.Counter.inc Node_metrics.number_of_broadcast_lines (float_of_int n)

(* Gossipsub-worker introspection collectors — a faithful sibling of the KZG
   node's [Dal_metrics.GS] (src/lib_dal_node/dal_metrics.ml). It exposes, under
   the [dal_gs_*] names, the worker's message tallies (received valid / invalid /
   outdated / unknown-validity, and sent/received grafts, prunes, ihaves, iwants),
   topic/connection counts, worker stream lengths, the per-topic MESH DEGREE
   ([count_peers_per_topic]) and per-peer scores. The single ZODA adaptation is
   the per-topic label: a ZODA topic is [(slot_index, topic_nb)] — a line or the
   proof-vectors topic — not the KZG [(slot_index, pkh)].

   The shared worker stats carry no dedicated "duplicate / Already_received"
   counter (that is a message-validation outcome, not a stat), so the note's ×4
   duplicate signal is read here via the per-topic mesh degree rather than a
   direct counter. *)
module GS = struct
  let subsystem = "gs"

  let metric ~help ~name collector =
    let info =
      {
        Prometheus.MetricInfo.name =
          Prometheus.MetricName.v
            (String.concat "_" [namespace; subsystem; name]);
        help;
        metric_type = Gauge;
        label_names = [];
      }
    in
    let collect () =
      Prometheus.LabelSetMap.singleton
        []
        [Prometheus.Sample_set.sample (collector ())]
    in
    (info, collect)

  let labeled_metric ~help ~name ~label_names collectors =
    let info =
      {
        Prometheus.MetricInfo.name =
          Prometheus.MetricName.v
            (String.concat "_" [namespace; subsystem; name]);
        help;
        metric_type = Gauge;
        label_names = List.map Prometheus.LabelName.v label_names;
      }
    in
    (info, collectors)

  let add_metric (info, collector) =
    Prometheus.CollectorRegistry.(register default) info collector

  module Stats = struct
    let gs_stats = ref (Gossipsub.Worker.Introspection.empty_stats ())

    let input_events_stream_length = ref 0

    let p2p_output_stream_length = ref 0

    let app_output_stream_length = ref 0

    let count_peers_per_topic :
        Prometheus.Sample_set.sample trace Prometheus.LabelSetMap.t ref =
      ref Prometheus.LabelSetMap.empty

    let scores_of_peers :
        Prometheus.Sample_set.sample trace Prometheus.LabelSetMap.t ref =
      ref Prometheus.LabelSetMap.empty

    (* A ZODA topic labels as [(slot_index, topic)] with [topic] one of
       ["proof_vecs"], ["row_<i>"], ["col_<i>"] — the counterpart of the KZG
       [(slot_index, pkh)] label. *)
    let topic_as_label Types.Topic.{slot_index; topic_nb} =
      let topic =
        match topic_nb with
        | Types.Topic.Proof_vecs -> "proof_vecs"
        | Types.Topic.Line {kind; index} ->
            Format.asprintf
              "%s_%d"
              (match kind with
              | Cryptobox.Row -> "row"
              | Cryptobox.Col -> "col")
              index
      in
      [string_of_int slot_index; topic]

    let collect_peers_per_topic_metrics gs_state =
      let module W = Gossipsub.Worker in
      W.GS.Topic.Map.fold
        (fun topic peers accu ->
          Prometheus.LabelSetMap.add
            (topic_as_label topic)
            [
              W.GS.Peer.Set.cardinal peers
              |> float |> Prometheus.Sample_set.sample;
            ]
            accu)
        gs_state.W.GS.Introspection.mesh
        Prometheus.LabelSetMap.empty

    let collect_scores_of_peers_metrics gs_state =
      let module W = Gossipsub.Worker in
      W.GS.Peer.Map.fold
        (fun peer score accu ->
          Prometheus.LabelSetMap.add
            [Format.asprintf "%a" W.GS.Peer.pp peer]
            [
              W.GS.Score.(value score |> Introspection.to_float)
              |> Prometheus.Sample_set.sample;
            ]
            accu)
        gs_state.W.GS.Introspection.scores
        Prometheus.LabelSetMap.empty

    (* Called by Prometheus to refresh the Gossipsub data on each scrape. *)
    let collectors_callback gs_worker =
      let module W = Gossipsub.Worker in
      gs_stats := W.stats gs_worker ;
      input_events_stream_length :=
        W.input_events_stream gs_worker |> W.Stream.length ;
      p2p_output_stream_length :=
        W.p2p_output_stream gs_worker |> W.Stream.length ;
      app_output_stream_length :=
        W.app_output_stream gs_worker |> W.Stream.length ;
      let gs_state = W.state gs_worker in
      (* For [count_peers_per_topic] and [scores_of_peers] we store the data in
         the format Prometheus expects, to avoid re-folding it. *)
      count_peers_per_topic := collect_peers_per_topic_metrics gs_state ;
      scores_of_peers := collect_scores_of_peers_metrics gs_state
  end

  (* Metrics about the stats gathered by the worker *)

  let count_topics =
    metric
      ~name:"count_topics"
      ~help:"The number of topics of the node"
      (fun () -> Int64.to_float !Stats.gs_stats.count_topics)

  let count_connections =
    metric
      ~name:"count_connections"
      ~help:"Count the number connections of the node"
      (fun () -> Int64.to_float !Stats.gs_stats.count_connections)

  let count_bootstrap_connections =
    metric
      ~name:"count_bootstrap_connections"
      ~help:"Count the number of bootstrap connections of the node"
      (fun () -> Int64.to_float !Stats.gs_stats.count_bootstrap_connections)

  let count_received_valid_messages =
    metric
      ~name:"count_received_valid_messages"
      ~help:
        "Count the number of received valid application messages by the node"
      (fun () -> Int64.to_float !Stats.gs_stats.count_recv_valid_app_messages)

  let count_received_invalid_messages =
    metric
      ~name:"count_received_invalid_messages"
      ~help:
        "Count the number of received invalid application messages by the node"
      (fun () -> Int64.to_float !Stats.gs_stats.count_recv_invalid_app_messages)

  let count_received_outdated_messages =
    metric
      ~name:"count_received_outdated_messages"
      ~help:
        "Count the number of received outdated application messages by the node"
      (fun () ->
        Int64.to_float !Stats.gs_stats.count_recv_outdated_app_messages)

  let count_received_unknown_validity_messages =
    metric
      ~name:"count_received_unknown_validity_messages"
      ~help:
        "Count the number of received application messages by the node with \
         unknown validity"
      (fun () ->
        Int64.to_float !Stats.gs_stats.count_recv_unknown_validity_app_messages)

  let count_received_grafts =
    metric
      ~name:"count_received_grafts"
      ~help:"Count the number of received grafts by the node"
      (fun () -> Int64.to_float !Stats.gs_stats.count_recv_grafts)

  let count_received_prunes =
    metric
      ~name:"count_received_prunes"
      ~help:"Count the number of received prunes by the node"
      (fun () -> Int64.to_float !Stats.gs_stats.count_recv_prunes)

  let count_received_ihaves =
    metric
      ~name:"count_received_ihaves"
      ~help:"Count the number of received ihaves by the node"
      (fun () -> Int64.to_float !Stats.gs_stats.count_recv_ihaves)

  let count_received_iwants =
    metric
      ~name:"count_received_iwants"
      ~help:"Count the number of received iwants by the node"
      (fun () -> Int64.to_float !Stats.gs_stats.count_recv_iwants)

  let count_sent_messages =
    metric
      ~name:"count_sent_messages"
      ~help:"Count the number of sent application messages by the node"
      (fun () -> Int64.to_float !Stats.gs_stats.count_sent_app_messages)

  let count_sent_grafts =
    metric
      ~name:"count_sent_grafts"
      ~help:"Count the number of sent grafts by the node"
      (fun () -> Int64.to_float !Stats.gs_stats.count_sent_grafts)

  let count_sent_prunes =
    metric
      ~name:"count_sent_prunes"
      ~help:"Count the number of sent prunes by the node"
      (fun () -> Int64.to_float !Stats.gs_stats.count_sent_prunes)

  let count_sent_ihaves =
    metric
      ~name:"count_sent_ihaves"
      ~help:"Count the number of sent ihaves by the node"
      (fun () -> Int64.to_float !Stats.gs_stats.count_sent_ihaves)

  let count_sent_iwants =
    metric
      ~name:"count_sent_iwants"
      ~help:"Count the number of sent iwants by the node"
      (fun () -> Int64.to_float !Stats.gs_stats.count_sent_iwants)

  (* Metrics about the worker's streams *)

  let input_events_stream_length =
    metric
      ~name:"input_events_stream_length"
      ~help:
        "The number of elements currently in the Gossipsub worker's input \
         events stream"
      (fun () -> float !Stats.input_events_stream_length)

  let p2p_output_stream_length =
    metric
      ~name:"p2p_output_stream_length"
      ~help:
        "The number of elements currently in the Gossipsub worker's P2P output \
         stream"
      (fun () -> float !Stats.p2p_output_stream_length)

  let app_output_stream_length =
    metric
      ~name:"app_output_stream_length"
      ~help:
        "The number of elements currently in the Gossipsub worker's \
         application output stream"
      (fun () -> float !Stats.app_output_stream_length)

  (* Labeled metrics about the automaton's state *)

  let count_peers_per_topic =
    labeled_metric
      ~name:"count_peers_per_topic"
      ~help:"The number of peers the node is connected to per topic in the mesh"
      ~label_names:["slot_index"; "topic"]
      (fun () -> !Stats.count_peers_per_topic)

  let scores_of_peers =
    labeled_metric
      ~name:"scores_of_peers"
      ~help:"The score of peers connected to the node"
      ~label_names:["peer"]
      (fun () -> !Stats.scores_of_peers)

  let metrics =
    [
      count_topics;
      count_connections;
      count_bootstrap_connections;
      count_received_valid_messages;
      count_received_invalid_messages;
      count_received_unknown_validity_messages;
      count_received_outdated_messages;
      count_received_grafts;
      count_received_prunes;
      count_received_ihaves;
      count_received_iwants;
      count_sent_messages;
      count_sent_grafts;
      count_sent_prunes;
      count_sent_ihaves;
      count_sent_iwants;
      input_events_stream_length;
      p2p_output_stream_length;
      app_output_stream_length;
      count_peers_per_topic;
      scores_of_peers;
    ]

  let () = List.iter add_metric metrics
end

let collect_gossipsub_metrics gs_worker =
  Prometheus.CollectorRegistry.(register_pre_collect default) (fun () ->
      GS.Stats.collectors_callback gs_worker)
