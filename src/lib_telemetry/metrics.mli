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

module Compat : sig
  (** {1 Metric Types} *)

  type metric_type = Counter | Gauge | Summary | Histogram

  (** {1 Names and Labels} *)

  module type NAME = sig
    type t = private string

    val v : string -> t

    val pp : Format.formatter -> t -> unit

    val compare : t -> t -> int
  end

  module MetricName : NAME

  module LabelName : NAME

  module MetricInfo : sig
    type t = {
      name : MetricName.t;
      metric_type : metric_type;
      help : string;
      label_names : LabelName.t list;
    }
  end

  (** {1 Sample Data} *)

  module LabelSetMap : Asetmap.Map.S with type key = string list

  module MetricFamilyMap : Asetmap.Map.S with type key = MetricInfo.t

  module Sample_set : sig
    type sample = {
      ext : string;
      value : float;
      bucket : (LabelName.t * float) option;
    }

    type t = sample list

    val sample : ?ext:string -> ?bucket:LabelName.t * float -> float -> sample
  end

  (** {1 Registry} *)

  module CollectorRegistry : sig
    type t

    type snapshot = Sample_set.t LabelSetMap.t MetricFamilyMap.t

    val create : unit -> t

    val default : t

    val collect : t -> snapshot Lwt.t

    val register :
      t -> MetricInfo.t -> (unit -> Sample_set.t LabelSetMap.t) -> unit

    val register_lwt :
      t -> MetricInfo.t -> (unit -> Sample_set.t LabelSetMap.t Lwt.t) -> unit

    val register_pre_collect : t -> (unit -> unit) -> unit

    val register_pre_collect_lwt : t -> (unit -> unit Lwt.t) -> unit
  end

  (** {1 Metric Module Types} *)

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

  (** {1 Counter} *)

  module Counter : sig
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

    val inc_one : t -> unit

    val inc : t -> float -> unit

    val set : t -> float -> unit
  end

  (** {1 Gauge} *)

  module Gauge : sig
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

    val read : t -> float

    val inc_one : t -> unit

    val inc : t -> float -> unit

    val dec_one : t -> unit

    val dec : t -> float -> unit

    val set : t -> float -> unit

    val track_inprogress : t -> (unit -> 'a Lwt.t) -> 'a Lwt.t

    val time : t -> (unit -> float) -> (unit -> 'a Lwt.t) -> 'a Lwt.t
  end

  (** {1 Summary} *)

  module Summary : sig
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

    val observe : ?n:float -> t -> float -> unit

    val time : t -> (unit -> float) -> (unit -> 'a Lwt.t) -> 'a Lwt.t
  end

  (** {1 Histogram} *)

  module Histogram_spec : sig
    type t

    val of_linear : float -> float -> int -> t

    val of_exponential : float -> float -> int -> t

    val of_list : float list -> t
  end

  module type HISTOGRAM = sig
    include METRIC

    val observe : t -> float -> unit

    val time : t -> (unit -> float) -> (unit -> 'a Lwt.t) -> 'a Lwt.t
  end

  module Histogram (Buckets : sig
    val spec : Histogram_spec.t
  end) : HISTOGRAM

  module DefaultHistogram : HISTOGRAM

  (** {1 Output Formats} *)

  module TextFormat_0_0_4 : sig
    val output : CollectorRegistry.snapshot Fmt.t
  end

  (** {1 Performance Metrics} *)

  module PerformanceMetrics : sig
    type data_dir_element

    val data_dir_element : ?metrics_suffix:string -> string -> data_dir_element

    module type CONFIG = sig
      val registry : CollectorRegistry.t

      val subsystem : string

      val directories : data_dir_element list
    end

    module Unix : sig
      module Make : functor (_ : CONFIG) -> sig
        val set_stats : data_dir:string -> unit
      end
    end

    val supports_performance_metrics : unit -> bool Lwt.t
  end
end
