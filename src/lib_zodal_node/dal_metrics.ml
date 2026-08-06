(*****************************************************************************)
(*                                                                           *)
(* SPDX-License-Identifier: MIT                                              *)
(* SPDX-FileCopyrightText: 2026 Nomadic Labs <contact@nomadic-labs.com>      *)
(*                                                                           *)
(*****************************************************************************)

(* Prometheus collectors for the ZODA DAL node, served by {!Metrics}. A faithful
   sibling of [src/lib_dal_node/dal_metrics.ml], but carrying only the
   ZODA-specific verdict-latency histograms so far (the KZG node's shard/GS
   collectors are not ported yet). *)

module Cryptobox = Tezos_crypto_zodal.Cryptobox

(* Same [dal_node_*] namespace/subsystem as the KZG node, so an existing DAL
   dashboard scrapes the ZODA node unchanged. *)
let namespace = "dal"

module Node_metrics = struct
  let subsystem = "node"

  (* Bespoke buckets for the verdict-latency histograms. [DefaultHistogram] tops
     out at 10s — the KZG shard/amplification-timing scale — but verdict latency
     is deadline-anchored: the alert this metric exists to raise is a distribution
     creeping toward the attestation deadline, which sits at
     [attestation_lag × block_delay] ≈ tens of seconds. With the default buckets
     every observation past 10s collapses into [+Inf] and [histogram_quantile]
     cannot tell "12s" from "60s". These buckets span sub-second to ~2 minutes so
     the deadline regime stays resolvable, mirroring how the KZG node builds a
     bespoke [Attestation_lag_histogram] rather than reusing [DefaultHistogram]. *)
  module Coverage_latency_histogram = Prometheus.Histogram (struct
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
    Coverage_latency_histogram.v
      ~help:
        "Seconds between a published slot's inputs becoming available (its \
         publication commitment and proof vectors are both cached) and the \
         node having verified every row it is accountable for."
      ~namespace
      ~subsystem
      "proximity_coverage_row_latency_seconds"

  let proximity_coverage_col_latency =
    Coverage_latency_histogram.v
      ~help:
        "Seconds between a published slot's inputs becoming available (its \
         publication commitment and proof vectors are both cached) and the \
         node having verified every column it is accountable for."
      ~namespace
      ~subsystem
      "proximity_coverage_col_latency_seconds"
end

let observe_proximity_coverage_latency ~dimension seconds =
  let histogram =
    match dimension with
    | Cryptobox.Row -> Node_metrics.proximity_coverage_row_latency
    | Cryptobox.Col -> Node_metrics.proximity_coverage_col_latency
  in
  Node_metrics.Coverage_latency_histogram.observe histogram seconds
