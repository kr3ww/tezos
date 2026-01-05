module Aches_legacy = Aches
module Aches_lwt_legacy = Aches_lwt

module Metrics = struct
  let size_gauge =
    Prometheus.Gauge.v_label
      ~label_name:"cache"
      ~help:"Number of elements stored in caches"
      ~registry:Prometheus.CollectorRegistry.default
      "octez_cache_size"

  let hits_gauge =
    Prometheus.Gauge.v_label
      ~label_name:"cache"
      ~help:"Cache hits (cumulative)"
      ~registry:Prometheus.CollectorRegistry.default
      "octez_cache_hits"

  let misses_gauge =
    Prometheus.Gauge.v_label
      ~label_name:"cache"
      ~help:"Cache misses (cumulative)"
      ~registry:Prometheus.CollectorRegistry.default
      "octez_cache_misses"

  let capacity_gauge =
    Prometheus.Gauge.v_label
      ~label_name:"cache"
      ~help:"Cache capacity"
      ~registry:Prometheus.CollectorRegistry.default
      "octez_cache_capacity"

  let fresh_label =
    let counter = ref 0 in
    fun ?name () ->
      let v = !counter in
      incr counter ;
      Printf.sprintf "%s_%d" (Option.value ~default:"cache" name) v

  let callback ?name () =
    let label = fresh_label ?name () in
    let size = size_gauge label in
    let hits = hits_gauge label in
    let misses = misses_gauge label in
    let capacity = capacity_gauge label in
    fun (stats : Aches.Introspection.stats) ->
      Prometheus.Gauge.set size (float_of_int stats.size) ;
      Prometheus.Gauge.set hits (float_of_int stats.hits) ;
      Prometheus.Gauge.set misses (float_of_int stats.misses) ;
      Prometheus.Gauge.set capacity (float_of_int stats.capacity)
end

module Aches = struct
  (* Proxy around the upstream Aches library.
   When callers do not provide an [on_stats_update] callback, we register a
   Prometheus-backed one that tracks cache size, hits and misses. *)

  module Vache = struct
    module type MAP = sig
      include Aches.Vache.MAP

      val create : ?name:string -> int -> 'a t
    end

    module type SET = sig
      include Aches.Vache.SET

      val create : ?name:string -> int -> t
    end

    module type REPLACEMENT_AND_ACCOUNTING =
      Aches.Vache.REPLACEMENT_AND_ACCOUNTING

    module type OVERFLOW = Aches.Vache.OVERFLOW

    module LRU_Precise : REPLACEMENT_AND_ACCOUNTING = Aches.Vache.LRU_Precise

    module LRU_Sloppy : REPLACEMENT_AND_ACCOUNTING = Aches.Vache.LRU_Sloppy

    module FIFO_Precise : REPLACEMENT_AND_ACCOUNTING = Aches.Vache.FIFO_Precise

    module FIFO_Sloppy : REPLACEMENT_AND_ACCOUNTING = Aches.Vache.FIFO_Sloppy

    module Strong : OVERFLOW = Aches.Vache.Strong

    module Weak : OVERFLOW = Aches.Vache.Weak

    module Map
        (Collection : REPLACEMENT_AND_ACCOUNTING)
        (Tabler : OVERFLOW)
        (H : Hashtbl.HashedType) : MAP with type key = H.t = struct
      module Underlying = Aches.Vache.Map (Collection) (Tabler) (H)
      include Underlying

      let create ?name = create ~on_stats_update:(Metrics.callback ?name ())
    end

    module Set
        (Collection : REPLACEMENT_AND_ACCOUNTING)
        (Tabler : OVERFLOW)
        (H : Hashtbl.HashedType) : SET with type elt = H.t = struct
      module Underlying = Aches.Vache.Set (Collection) (Tabler) (H)
      include Underlying

      let create ?name = create ~on_stats_update:(Metrics.callback ?name ())
    end

    module EmptyMap (H : Hashtbl.HashedType) : MAP with type key = H.t = struct
      module Underlying = Aches.Vache.EmptyMap (H)
      include Underlying

      let create ?name = create ~on_stats_update:(Metrics.callback ?name ())
    end

    module SingletonMap (H : Hashtbl.HashedType) : MAP with type key = H.t =
    struct
      module Underlying = Aches.Vache.SingletonMap (H)
      include Underlying

      let create ?name = create ~on_stats_update:(Metrics.callback ?name ())
    end

    module EmptySet (H : Hashtbl.HashedType) : SET with type elt = H.t = struct
      module Underlying = Aches.Vache.EmptySet (H)
      include Underlying

      let create ?name = create ~on_stats_update:(Metrics.callback ?name ())
    end

    module SingletonSet (H : Hashtbl.HashedType) : SET with type elt = H.t =
    struct
      module Underlying = Aches.Vache.SingletonSet (H)
      include Underlying

      let create ?name = create ~on_stats_update:(Metrics.callback ?name ())
    end
  end

  module Rache = struct
    module type TRANSFER = sig
      include Aches.Rache.TRANSFER

      module Underlying : Aches.Rache.TRANSFER with type key = key

      val create :
        ?name:string -> (key -> 'resource -> unit) -> int -> 'resource t
    end

    module type BORROW = sig
      include Aches.Rache.BORROW

      val create :
        ?name:string -> (key -> 'resource -> unit) -> int -> 'resource t
    end

    module type REPLACEMENT = Aches.Rache.REPLACEMENT

    module LRU : REPLACEMENT = Aches.Rache.LRU

    module FIFO : REPLACEMENT = Aches.Rache.FIFO

    module Transfer (Collection : REPLACEMENT) (H : Hashtbl.HashedType) :
      TRANSFER with type key = H.t = struct
      module Underlying = Aches.Rache.Transfer (Collection) (H)
      include Underlying

      let create ?name = create ~on_stats_update:(Metrics.callback ?name ())
    end

    module Borrow (Collection : REPLACEMENT) (H : Hashtbl.HashedType) :
      BORROW with type key = H.t = struct
      module Underlying = Aches.Rache.Borrow (Collection) (H)
      include Underlying

      let create ?name = create ~on_stats_update:(Metrics.callback ?name ())
    end

    module EmptyTransferMap (H : Hashtbl.HashedType) :
      TRANSFER with type key = H.t = struct
      module Underlying = Aches.Rache.EmptyTransferMap (H)
      include Underlying

      let create ?name = create ~on_stats_update:(Metrics.callback ?name ())
    end

    module SingletonTransferMap (H : Hashtbl.HashedType) :
      TRANSFER with type key = H.t = struct
      module Underlying = Aches.Rache.SingletonTransferMap (H)
      include Underlying

      let create ?name = create ~on_stats_update:(Metrics.callback ?name ())
    end

    module EmptyBorrowMap (H : Hashtbl.HashedType) :
      BORROW with type key = H.t = struct
      module Underlying = Aches.Rache.EmptyBorrowMap (H)
      include Underlying

      let create ?name = create ~on_stats_update:(Metrics.callback ?name ())
    end

    module SingletonBorrowMap (H : Hashtbl.HashedType) :
      BORROW with type key = H.t = struct
      module Underlying = Aches.Rache.SingletonBorrowMap (H)
      include Underlying

      let create ?name = create ~on_stats_update:(Metrics.callback ?name ())
    end
  end
end

module Aches_lwt = struct
  (* Proxy around the upstream Aches_lwt library, reusing the Prometheus-backed
   default [on_stats_update] when callers do not supply one. *)

  module Lache = struct
    module type MAP = sig
      include Aches_lwt_legacy.Lache.MAP

      val create : ?name:string -> int -> 'a t
    end

    module type MAP_OPTION = sig
      include Aches_lwt_legacy.Lache.MAP_OPTION

      val create : ?name:string -> int -> 'a t
    end

    module type MAP_RESULT = sig
      include Aches_lwt_legacy.Lache.MAP_RESULT

      val create : ?name:string -> int -> ('a, 'error) t
    end

    module Make (R : Aches.Rache.TRANSFER) : MAP with type key = R.key = struct
      module Underlying = Aches_lwt_legacy.Lache.Make (R.Underlying)
      include Underlying

      let create ?name = create ~on_stats_update:(Metrics.callback ?name ())
    end

    module Make_option (R : Aches.Rache.TRANSFER) :
      MAP_OPTION with type key = R.key = struct
      module Underlying = Aches_lwt_legacy.Lache.Make_option (R.Underlying)
      include Underlying

      let create ?name = create ~on_stats_update:(Metrics.callback ?name ())
    end

    module Make_result (R : Aches.Rache.TRANSFER) :
      MAP_RESULT with type key = R.key = struct
      module Underlying = Aches_lwt_legacy.Lache.Make_result (R.Underlying)
      include Underlying

      let create ?name = create ~on_stats_update:(Metrics.callback ?name ())
    end
  end
end
