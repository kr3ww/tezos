module Aches_legacy = Aches
module Aches_lwt_legacy = Aches_lwt

module Aches : sig
  (* Proxy around the upstream Aches library.
   We register a Prometheus-backed callback that tracks cache size, hits and misses. *)

  module Vache : sig
    module type MAP = sig
      include Aches_legacy.Vache.MAP

      val create : ?name:string -> int -> 'a t
    end

    module type SET = sig
      include Aches_legacy.Vache.SET

      val create : ?name:string -> int -> t
    end

    module type REPLACEMENT_AND_ACCOUNTING

    module type OVERFLOW

    module LRU_Precise : REPLACEMENT_AND_ACCOUNTING

    module LRU_Sloppy : REPLACEMENT_AND_ACCOUNTING

    module FIFO_Precise : REPLACEMENT_AND_ACCOUNTING

    module FIFO_Sloppy : REPLACEMENT_AND_ACCOUNTING

    module Strong : OVERFLOW

    module Weak : OVERFLOW

    module Map
        (Collection : REPLACEMENT_AND_ACCOUNTING)
        (Tabler : OVERFLOW)
        (H : Hashtbl.HashedType) : MAP with type key = H.t

    module Set
        (Collection : REPLACEMENT_AND_ACCOUNTING)
        (Tabler : OVERFLOW)
        (H : Hashtbl.HashedType) : SET with type elt = H.t

    module EmptyMap (H : Hashtbl.HashedType) : MAP with type key = H.t

    module SingletonMap (H : Hashtbl.HashedType) : MAP with type key = H.t

    module EmptySet (H : Hashtbl.HashedType) : SET with type elt = H.t

    module SingletonSet (H : Hashtbl.HashedType) : SET with type elt = H.t
  end

  module Rache : sig
    module type TRANSFER = sig
      include Aches_legacy.Rache.TRANSFER

      module Underlying : Aches_legacy.Rache.TRANSFER with type key = key

      val create :
        ?name:string -> (key -> 'resource -> unit) -> int -> 'resource t
    end

    module type BORROW = sig
      include Aches_legacy.Rache.BORROW

      val create :
        ?name:string -> (key -> 'resource -> unit) -> int -> 'resource t
    end

    module type REPLACEMENT

    module LRU : REPLACEMENT

    module FIFO : REPLACEMENT

    module Transfer (Collection : REPLACEMENT) (H : Hashtbl.HashedType) :
      TRANSFER with type key = H.t

    module Borrow (Collection : REPLACEMENT) (H : Hashtbl.HashedType) :
      BORROW with type key = H.t

    module EmptyTransferMap (H : Hashtbl.HashedType) :
      TRANSFER with type key = H.t

    module SingletonTransferMap (H : Hashtbl.HashedType) :
      TRANSFER with type key = H.t

    module EmptyBorrowMap (H : Hashtbl.HashedType) : BORROW with type key = H.t

    module SingletonBorrowMap (H : Hashtbl.HashedType) :
      BORROW with type key = H.t
  end
end

module Aches_lwt : sig
  module Lache : sig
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

    module Make (R : Aches.Rache.TRANSFER) : MAP with type key = R.key

    module Make_option (R : Aches.Rache.TRANSFER) :
      MAP_OPTION with type key = R.key

    module Make_result (R : Aches.Rache.TRANSFER) :
      MAP_RESULT with type key = R.key
  end
end
