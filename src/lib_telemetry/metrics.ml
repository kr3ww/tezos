(*****************************************************************************)
(*                                                                           *)
(* SPDX-License-Identifier: MIT                                              *)
(* Copyright (c) 2025 Nomadic Labs <contact@nomadic-labs.com>                *)
(*                                                                           *)
(*****************************************************************************)

(** Prometheus compatibility module for metrics instrumentation.

    This module provides a stable abstraction layer over Prometheus metrics.
    Consumers should use this module exclusively and never import Prometheus
    directly. This enables future migration to OpenTelemetry without changing
    call sites.

    Current implementation: delegates entirely to Prometheus.
    Future: will add OTel dual-write capability. *)

module Compat = struct
  type metric_type = Prometheus.metric_type =
    | Counter
    | Gauge
    | Summary
    | Histogram

  module type NAME = sig
    type t = private string

    val v : string -> t

    val pp : Format.formatter -> t -> unit

    val compare : t -> t -> int
  end

  module MetricName = Prometheus.MetricName
  module LabelName = Prometheus.LabelName
  module MetricInfo = Prometheus.MetricInfo
  module LabelSetMap = Prometheus.LabelSetMap
  module MetricFamilyMap = Prometheus.MetricFamilyMap

  module Sample_set = struct
    type sample = Prometheus.Sample_set.sample = {
      ext : string;
      value : float;
      bucket : (LabelName.t * float) option;
    }

    type t = sample list

    let sample = Prometheus.Sample_set.sample
  end

  module CollectorRegistry = struct
    type t = Prometheus.CollectorRegistry.t

    type snapshot = Sample_set.t LabelSetMap.t MetricFamilyMap.t

    let create = Prometheus.CollectorRegistry.create

    let default = Prometheus.CollectorRegistry.default

    let collect = Prometheus.CollectorRegistry.collect

    let register = Prometheus.CollectorRegistry.register

    let register_lwt = Prometheus.CollectorRegistry.register_lwt

    let register_pre_collect = Prometheus.CollectorRegistry.register_pre_collect

    let register_pre_collect_lwt =
      Prometheus.CollectorRegistry.register_pre_collect_lwt
  end

  module type METRIC = sig
    type family

    type t

    val v_labels :
      label_names:string list ->
      ?registry:CollectorRegistry.t ->
      help:string ->
      ?namespace:string ->
      ?subsystem:string ->
      string ->
      family

    val labels : family -> string list -> t

    val v_label :
      label_name:string ->
      ?registry:CollectorRegistry.t ->
      help:string ->
      ?namespace:string ->
      ?subsystem:string ->
      string ->
      string ->
      t

    val v :
      ?registry:CollectorRegistry.t ->
      help:string ->
      ?namespace:string ->
      ?subsystem:string ->
      string ->
      t

    val clear : family -> unit

    val clear_specific : family -> string list -> unit
  end

  module Counter = struct
    type family = Prometheus.Counter.family

    type t = Prometheus.Counter.t

    let v_labels = Prometheus.Counter.v_labels

    let labels = Prometheus.Counter.labels

    let v_label = Prometheus.Counter.v_label

    let v = Prometheus.Counter.v

    let clear = Prometheus.Counter.clear

    let clear_specific = Prometheus.Counter.clear_specific

    let inc_one = Prometheus.Counter.inc_one

    let inc = Prometheus.Counter.inc

    let set = Prometheus.Counter.set
  end

  module Gauge = struct
    type family = Prometheus.Gauge.family

    type t = Prometheus.Gauge.t

    let v_labels = Prometheus.Gauge.v_labels

    let labels = Prometheus.Gauge.labels

    let v_label = Prometheus.Gauge.v_label

    let v = Prometheus.Gauge.v

    let clear = Prometheus.Gauge.clear

    let clear_specific = Prometheus.Gauge.clear_specific

    let read = Prometheus.Gauge.read

    let inc_one = Prometheus.Gauge.inc_one

    let inc = Prometheus.Gauge.inc

    let dec_one = Prometheus.Gauge.dec_one

    let dec = Prometheus.Gauge.dec

    let set = Prometheus.Gauge.set

    let track_inprogress = Prometheus.Gauge.track_inprogress

    let time = Prometheus.Gauge.time
  end

  module Summary = struct
    type family = Prometheus.Summary.family

    type t = Prometheus.Summary.t

    let v_labels = Prometheus.Summary.v_labels

    let labels = Prometheus.Summary.labels

    let v_label = Prometheus.Summary.v_label

    let v = Prometheus.Summary.v

    let clear = Prometheus.Summary.clear

    let clear_specific = Prometheus.Summary.clear_specific

    let observe = Prometheus.Summary.observe

    let time = Prometheus.Summary.time
  end

  module Histogram_spec = struct
    type t = Prometheus.Histogram_spec.t

    let of_linear = Prometheus.Histogram_spec.of_linear

    let of_exponential = Prometheus.Histogram_spec.of_exponential

    let of_list = Prometheus.Histogram_spec.of_list
  end

  module type HISTOGRAM = sig
    include METRIC

    val observe : t -> float -> unit

    val time : t -> (unit -> float) -> (unit -> 'a Lwt.t) -> 'a Lwt.t
  end

  module Histogram (Buckets : sig
    val spec : Histogram_spec.t
  end) : HISTOGRAM = struct
    module H = Prometheus.Histogram (Buckets)

    type family = H.family

    type t = H.t

    let v_labels = H.v_labels

    let labels = H.labels

    let v_label = H.v_label

    let v = H.v

    let clear = H.clear

    let clear_specific = H.clear_specific

    let observe = H.observe

    let time = H.time
  end

  module DefaultHistogram : HISTOGRAM = struct
    type family = Prometheus.DefaultHistogram.family

    type t = Prometheus.DefaultHistogram.t

    let v_labels = Prometheus.DefaultHistogram.v_labels

    let labels = Prometheus.DefaultHistogram.labels

    let v_label = Prometheus.DefaultHistogram.v_label

    let v = Prometheus.DefaultHistogram.v

    let clear = Prometheus.DefaultHistogram.clear

    let clear_specific = Prometheus.DefaultHistogram.clear_specific

    let observe = Prometheus.DefaultHistogram.observe

    let time = Prometheus.DefaultHistogram.time
  end

  module TextFormat_0_0_4 = struct
    let output = Prometheus_app.TextFormat_0_0_4.output
  end

  (** {1 Performance Metrics} *)

  module PerformanceMetrics = struct
    type data_dir_element = {path : string; metrics_suffix : string}

    let data_dir_element ?metrics_suffix path =
      let metrics_suffix = Option.value ~default:path metrics_suffix in
      {path; metrics_suffix}

    module type CONFIG = sig
      val registry : CollectorRegistry.t

      val subsystem : string

      val directories : data_dir_element list
    end

    module Unix = struct
      module Make (C : CONFIG) = struct
        module R = struct
          let registry = C.registry

          let subsystem = C.subsystem

          let directories =
            List.map
              (fun {path; metrics_suffix} ->
                Octez_performance_metrics.data_dir_element ~metrics_suffix path)
              C.directories
        end

        module M = Octez_performance_metrics.Unix.Make (R)

        let set_stats = M.set_stats
      end
    end

    let supports_performance_metrics =
      Octez_performance_metrics.supports_performance_metrics
  end
end
