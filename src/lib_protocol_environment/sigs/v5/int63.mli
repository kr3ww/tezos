(**************************************************************************)
(*                                                                        *)
(*                                 OCaml                                  *)
(*                                                                        *)
(*             Xavier Leroy, projet Cristal, INRIA Rocquencourt           *)
(*                                                                        *)
(*   Copyright 1996 Institut National de Recherche en Informatique et     *)
(*     en Automatique.                                                    *)
(*                                                                        *)
(*   All rights reserved.  This file is distributed under the terms of    *)
(*   the GNU Lesser General Public License version 2.1, with the          *)
(*   special exception on linking described in the file LICENSE.          *)
(*                                                                        *)
(**************************************************************************)

(** 63-bit integers. *)

type t [@@immediate64]

(** The 63-bit integer 0. *)
val zero : t

(** The 63-bit integer 1. *)
val one : t

(** The 63-bit integer -1. *)
val minus_one : t

(** Unary negation. *)
val neg : t -> t

(** Addition. *)
val add : t -> t -> t

(** Subtraction. *)
val sub : t -> t -> t

(** Multiplication. *)
val mul : t -> t -> t

(** Integer division.
   @raise Division_by_zero if the second
   argument is zero.  This division rounds the real quotient of
   its arguments towards zero, as specified for {!Stdlib.(/)}. *)
val div : t -> t -> t

(** Integer remainder.  If [y] is not zero, the result
   of [Int63.rem x y] satisfies the following property:
   [x = Int63.add (Int63.mul (Int63.div x y) y) (Int63.rem x y)].
   If [y = 0], [Int63.rem x y] raises [Division_by_zero]. *)
val rem : t -> t -> t

(** Successor.  [Int63.succ x] is [Int63.add x Int63.one]. *)
val succ : t -> t

(** Predecessor.  [Int63.pred x] is [Int63.sub x Int63.one]. *)
val pred : t -> t

(** Return the absolute value of its argument. *)
val abs : t -> t

(** The greatest representable 63-bit integer, 2{^62} - 1. *)
val max_int : t

(** The smallest representable 63-bit integer, -2{^62}. *)
val min_int : t

(** Bitwise logical and. *)
val logand : t -> t -> t

(** Bitwise logical or. *)
val logor : t -> t -> t

(** Bitwise logical exclusive or. *)
val logxor : t -> t -> t

(** Bitwise logical negation. *)
val lognot : t -> t

(** [Int63.shift_left x y] shifts [x] to the left by [y] bits.
   The result is unspecified if [y < 0] or [y >= 63]. *)
val shift_left : t -> int -> t

(** [Int63.shift_right x y] shifts [x] to the right by [y] bits.
   This is an arithmetic shift: the sign bit of [x] is replicated
   and inserted in the vacated bits.
   The result is unspecified if [y < 0] or [y >= 63]. *)
val shift_right : t -> int -> t

(** [Int63.shift_right_logical x y] shifts [x] to the right by [y] bits.
   This is a logical shift: zeroes are inserted in the vacated bits
   regardless of the sign of [x].
   The result is unspecified if [y < 0] or [y >= 63]. *)
val shift_right_logical : t -> int -> t

(** Convert the given integer (type [int]) to a 63-bit integer
    (type [t]). *)
val of_int : int -> t

(** Convert the given 63-bit integer (type [t]) to an
   integer (type [int]).  On 64-bit platforms, the 63-bit integer
   is returned as is.  On 32-bit platforms, the 63-bit integer
   is taken modulo 2{^31}, i.e. the top 33 bits are lost
   during the conversion. *)
val to_int : t -> int

(** Convert the given 32-bit integer (type [int32])
   to a 63-bit integer (type [t]). *)
val of_int32 : int32 -> t

(** Convert the given 63-bit integer (type [t]) to a
   32-bit integer (type [int32]). The 63-bit integer
   is taken modulo 2{^32}, i.e. the top 32 bits are lost
   during the conversion.  *)
val to_int32 : t -> int32

val to_int64 : t -> int64

(** Return the string representation of its argument, in decimal. *)
val to_string : t -> string

(** The comparison function for 63-bit integers, with the same specification as
    {!Stdlib.compare}.  Along with the type [t], this function [compare]
    allows the module [Int63] to be passed as argument to the functors
    {!Set.Make} and {!Map.Make}. *)
val compare : t -> t -> int

(** The equal function for ts. *)
val equal : t -> t -> bool
