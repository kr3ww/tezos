(*****************************************************************************)
(*                                                                           *)
(* SPDX-License-Identifier: MIT                                              *)
(* Copyright (c) 2025 Nomadic Labs <contact@nomadic-labs.com>                *)
(*                                                                           *)
(*****************************************************************************)

(** Abstract type representing a lock. *)
type t

(** [find_lock x] looks up a lock by its configuration value. *)
val find_lock : Configuration.signer_lock -> t

(** [try_acquire t] attempts to acquire the lock. Returns true if
    successful, false otherwise. *)
val try_acquire : t -> bool tzresult Lwt.t

(** [release t] releases the lock. Returns true if successful, false
    otherwise. *)
val release : t -> bool tzresult Lwt.t
