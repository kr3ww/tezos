(*****************************************************************************)
(*                                                                           *)
(* SPDX-License-Identifier: MIT                                              *)
(* Copyright (c) 2025 Nomadic Labs <contact@nomadic-labs.com>                *)
(*                                                                           *)
(*****************************************************************************)
(** Events related to the signer lock lifecycle. *)

val section : string list

(** [created_the_lock ()] advertises that the signer lock has been
    created and is ready to be acquired. *)
val created_the_lock : unit -> unit Lwt.t

(** [acquiring_the_lock ()] advertises that an attempt to acquire
    the signer lock is in progress. *)
val acquiring_the_lock : unit -> unit Lwt.t

(** [acquired_the_lock ()] advertises that the signer lock has been
    successfully acquired and is now held. *)
val acquired_the_lock : unit -> unit Lwt.t

(** [lock_already_owned_by ~owner] advertises that the signer lock
    is already owned by [owner] and cannot be acquired at this time. *)
val lock_already_owned_by : owner:string -> unit Lwt.t

(** [releasing_the_lock ()] advertises that the signer lock is
    being released. *)
val releasing_the_lock : unit -> unit Lwt.t

(** [released_the_lock ()] advertises that the signer lock has been
    successfully released and is now available for acquisition. *)
val released_the_lock : unit -> unit Lwt.t
