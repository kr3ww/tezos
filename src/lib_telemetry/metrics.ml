(*****************************************************************************)
(*                                                                           *)
(* SPDX-License-Identifier: MIT                                              *)
(* Copyright (c) 2025 Nomadic Labs <contact@nomadic-labs.com>                *)
(*                                                                           *)
(*****************************************************************************)

module Compat = struct
  module MetricName = struct
    type t = Prometheus.MetricName.t

    let v = Prometheus.MetricName.v
  end

  module LabelName = struct
    type t = Prometheus.LabelName.t

    let v = Prometheus.LabelName.v
  end

  type metric_type = Gauge | Counter | Summary | Histogram

  let metric_type_to_prometheus = function
    | Gauge -> Prometheus.Gauge
    | Counter -> Prometheus.Counter
    | Summary -> Prometheus.Summary
    | Histogram -> Prometheus.Histogram

  module MetricInfo = struct
    type t = {
      name : MetricName.t;
      help : string;
      metric_type : metric_type;
      label_names : LabelName.t list;
    }

    let to_prometheus {name; help; metric_type; label_names} =
      Prometheus.MetricInfo.
        {
          name;
          help;
          metric_type = metric_type_to_prometheus metric_type;
          label_names;
        }
  end

  module Sample_set = struct
    type sample = Prometheus.Sample_set.sample

    let sample ?labels:_ value = Prometheus.Sample_set.sample value
  end

  module LabelSetMap = struct
    type 'a t = 'a Prometheus.LabelSetMap.t

    let of_list = Prometheus.LabelSetMap.of_list
  end

  module CollectorRegistry = struct
    type t = Prometheus.CollectorRegistry.t

    type snapshot = Prometheus.CollectorRegistry.snapshot

    let create = Prometheus.CollectorRegistry.create

    let collect = Prometheus.CollectorRegistry.collect

    let register_lwt registry info callback =
      Prometheus.CollectorRegistry.register_lwt
        registry
        (MetricInfo.to_prometheus info)
        callback
  end

  module Histogram_spec = struct
    type t = Prometheus.Histogram_spec.t

    let of_list = Prometheus.Histogram_spec.of_list
  end

  module Counter = struct
    type t = Prometheus.Counter.t

    let v ~registry ~help ?namespace ?subsystem name =
      Prometheus.Counter.v ~registry ~help ?namespace ?subsystem name

    let v_label ~registry ~label_name ~help ?namespace ?subsystem name label =
      Prometheus.Counter.v_label
        ~registry
        ~label_name
        ~help
        ?namespace
        ?subsystem
        name
        label

    let inc = Prometheus.Counter.inc

    let inc_one = Prometheus.Counter.inc_one
  end

  module Gauge = struct
    type t = Prometheus.Gauge.t

    type family = Prometheus.Gauge.family

    let v_label ~registry ~label_name ~help ?namespace ?subsystem name label =
      Prometheus.Gauge.v_label
        ~registry
        ~label_name
        ~help
        ?namespace
        ?subsystem
        name
        label

    let v_labels ~registry ~help ?namespace ?subsystem ~label_names name =
      Prometheus.Gauge.v_labels
        ~registry
        ~help
        ?namespace
        ?subsystem
        ~label_names
        name

    let labels = Prometheus.Gauge.labels

    let set = Prometheus.Gauge.set

    let read = Prometheus.Gauge.read
  end

  module Summary = struct
    type t = Prometheus.Summary.t

    type family = Prometheus.Summary.family

    let v_labels ~registry ~label_names ~help ?namespace ?subsystem name =
      Prometheus.Summary.v_labels
        ~registry
        ~label_names
        ~help
        ?namespace
        ?subsystem
        name

    let labels = Prometheus.Summary.labels

    let time = Prometheus.Summary.time
  end

  module Histogram (Spec : sig
    val spec : Histogram_spec.t
  end) =
  struct
    module P = Prometheus.Histogram (Spec)

    type t = P.t

    let v ~registry ~help ?namespace ?subsystem name =
      P.v ~registry ~help ?namespace ?subsystem name

    let observe = P.observe
  end

  module TextFormat = struct
    let output = Prometheus_app.TextFormat_0_0_4.output
  end
end
