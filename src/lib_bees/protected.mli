(*****************************************************************************)
(*                                                                           *)
(* SPDX-License-Identifier: MIT                                              *)
(* SPDX-FileCopyrightText: 2025 Nomadic Labs <contact@nomadic-labs.com       *)
(*                                                                           *)
(*****************************************************************************)

(** A module for value with reading and writing operations protected by an
    [Eio.Mutex.t] *)

(** This type is a value associated with an [Eio.Mutex.t], hidden behind an
    abstract type in order to ensure that you don't access or modify it without
    using the mutex. *)
type 'a t

(** [create v] associate [v] with a mutex. *)
val create : 'a -> 'a t

(** [get t fn] get locks [t] value, pass it to [fn], release it once [fn t] is
    done, and returns the result of [fn t]. *)
val get_and_apply : 'a t -> ('a -> 'b) -> 'b

(** [get_value t] get the value of [t] but does not hold a lock on it. Since [t]
    is mutable, the returned value is a snapshot of a [t]'s value at a given
    point in time. *)
val unsafe_get : 'a t -> 'a

(** [set t fn] locks [t], set its value with the result of [fn t], and release
    it. *)
val apply_and_set : 'a t -> ('a -> 'a) -> unit

(** [replace t v] locks [t], set [t] its value to [v], and release *)
val set : 'a t -> 'a -> unit

(** [apply_with_setter t fn] locks [t], and call [fn] with to arguments: the
    value of [t], and a function to set the value of [t]. It releases lock on
    [t] once [fn v set] as finished and return the result of this [fn] call. *)
val apply_with_setter : 'a t -> ('a -> ('a -> unit) -> 'b) -> 'b
