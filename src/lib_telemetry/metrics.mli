(*****************************************************************************)
(*                                                                           *)
(* SPDX-License-Identifier: MIT                                              *)
(* Copyright (c) 2025 Nomadic Labs <contact@nomadic-labs.com>                *)
(*                                                                           *)
(*****************************************************************************)

(** Prometheus-compatible metrics API.

    This module provides a compatibility layer for metrics instrumentation.
    Currently it wraps Prometheus directly; future versions will add
    OpenTelemetry push capability while maintaining backward compatibility. *)

module Compat : sig
  (** {1 Metric Names and Labels} *)

  module MetricName : sig
    type t

    val v : string -> t
  end

  module LabelName : sig
    type t

    val v : string -> t
  end

  (** {1 Metric Types} *)

  type metric_type = Gauge | Counter | Summary | Histogram

  module MetricInfo : sig
    type t = {
      name : MetricName.t;
      help : string;
      metric_type : metric_type;
      label_names : LabelName.t list;
    }
  end

  (** {1 Sample Data} *)

  module Sample_set : sig
    type sample

    val sample : ?labels:(string * string) list -> float -> sample
  end

  module LabelSetMap : sig
    type 'a t

    val of_list : (string list * 'a) list -> 'a t
  end

  (** {1 Collector Registry} *)

  module CollectorRegistry : sig
    (** Note: These types are exposed for compatibility with
        {!Octez_performance_metrics}. New code should not depend on
        the concrete Prometheus types. *)

    type t = Prometheus.CollectorRegistry.t

    type snapshot = Prometheus.CollectorRegistry.snapshot

    val create : unit -> t

    val collect : t -> snapshot Lwt.t

    val register_lwt :
      t ->
      MetricInfo.t ->
      (unit -> Sample_set.sample list LabelSetMap.t Lwt.t) ->
      unit
  end

  (** {1 Histogram Specification} *)

  module Histogram_spec : sig
    type t

    val of_list : float list -> t
  end

  (** {1 Counter Metric} *)

  module Counter : sig
    type t

    val v :
      registry:CollectorRegistry.t ->
      help:string ->
      ?namespace:string ->
      ?subsystem:string ->
      string ->
      t

    val v_label :
      registry:CollectorRegistry.t ->
      label_name:string ->
      help:string ->
      ?namespace:string ->
      ?subsystem:string ->
      string ->
      string ->
      t

    val inc : t -> float -> unit

    val inc_one : t -> unit
  end

  (** {1 Gauge Metric} *)

  module Gauge : sig
    type t

    type family

    val v_label :
      registry:CollectorRegistry.t ->
      label_name:string ->
      help:string ->
      ?namespace:string ->
      ?subsystem:string ->
      string ->
      string ->
      t

    val v_labels :
      registry:CollectorRegistry.t ->
      help:string ->
      ?namespace:string ->
      ?subsystem:string ->
      label_names:string list ->
      string ->
      family

    val labels : family -> string list -> t

    val set : t -> float -> unit

    val read : t -> float
  end

  (** {1 Summary Metric} *)

  module Summary : sig
    type t

    type family

    val v_labels :
      registry:CollectorRegistry.t ->
      label_names:string list ->
      help:string ->
      ?namespace:string ->
      ?subsystem:string ->
      string ->
      family

    val labels : family -> string list -> t

    val time : t -> (unit -> float) -> (unit -> 'a Lwt.t) -> 'a Lwt.t
  end

  (** {1 Histogram Metric} *)

  module Histogram (Spec : sig
    val spec : Histogram_spec.t
  end) : sig
    type t

    val v :
      registry:CollectorRegistry.t ->
      help:string ->
      ?namespace:string ->
      ?subsystem:string ->
      string ->
      t

    val observe : t -> float -> unit
  end

  (** {1 Text Format Output} *)

  module TextFormat : sig
    val output : CollectorRegistry.snapshot Fmt.t
  end
end
