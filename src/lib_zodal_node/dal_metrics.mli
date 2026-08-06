(*****************************************************************************)
(*                                                                           *)
(* SPDX-License-Identifier: MIT                                              *)
(* SPDX-FileCopyrightText: 2026 Nomadic Labs <contact@nomadic-labs.com>      *)
(*                                                                           *)
(*****************************************************************************)

(** Prometheus collectors for the ZODA DAL node, served by {!Metrics}. Registered
    as a side effect of linking this module. *)

module Cryptobox = Tezos_crypto_zodal.Cryptobox

(** [observe_proximity_coverage_latency ~dimension seconds] records [seconds] in
    the per-dimension coverage-latency histogram
    ([dal_node_proximity_coverage_row_latency_seconds] / [..._col_latency_seconds]).
    [seconds] is the delay from a published slot's inputs becoming available (its
    publication commitment and proof vectors both cached — the "inputs-available"
    origin) to the node having proximity-verified every line it is accountable for
    on [dimension].

    Named for what it times — completion of the ZODA proximity test over the
    node's accountable lines — not the emitted verdict, which a trap line can
    downgrade to [false] even once coverage is complete (see
    dal-pq-notes/metrics-review-findings.md F6). *)
val observe_proximity_coverage_latency :
  dimension:Cryptobox.line_kind -> float -> unit

(** Increment [dal_node_number_of_stored_lines], the count of lines received over
    gossip and stored (validated). *)
val line_stored : unit -> unit

(** [observe_lines_reception_span seconds] records [seconds] — the delay between
    a slot's first and last line received over gossip — in the propagation-spread
    histogram [dal_node_lines_reception_span_seconds]. *)
val observe_lines_reception_span : float -> unit

(** [observe_dissemination_hold seconds] records [seconds] — the delay from a
    locally produced slot being staged to the node broadcasting its lines once
    its publication is finalized on L1 (the producer hold, metric #2) — in
    [dal_node_slot_dissemination_hold_seconds]. *)
val observe_dissemination_hold : float -> unit

(** [lines_broadcast n] adds [n] to [dal_node_number_of_broadcast_lines], the
    count of lines this node has broadcast on gossip as a producer. *)
val lines_broadcast : int -> unit

(** [collect_gossipsub_metrics gs_worker] registers a Prometheus pre-collect
    callback that, on each scrape, refreshes the [dal_gs_*] collectors from
    [gs_worker]'s introspection (message tallies, per-topic mesh degree, peer
    scores, worker stream lengths). Faithful sibling of the KZG node's
    collector; registers a callback only, so it is harmless when no metrics
    server is running (the callback runs only when the registry is scraped). *)
val collect_gossipsub_metrics : Gossipsub.Worker.t -> unit
