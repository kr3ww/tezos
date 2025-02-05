(*****************************************************************************)
(*                                                                           *)
(* SPDX-License-Identifier: MIT                                              *)
(* SPDX-FileCopyrightText: 2025 Nomadic Labs <contact@nomadic-labs.com       *)
(*                                                                           *)
(*****************************************************************************)

(** Hive is used to create and launch a pool of worker bees. A single hive
    should be used per process. Use either main_run OR main_run_eio to
    initialize the hive, it automatically starts the Lwt or Eio main loop *)

type t

(** Starts and Eio event_loop with lwt_eio to ensure compatibility with Lwt *)
val main_run : 'a Lwt.t -> 'a

(** Starts and Eio event_loop with no compatibility with Lwt *)
val main_run_eio : 'a Eio.Promise.t -> 'a

(** [launch_worker worker bee_name domains worker_loop] starts [domains] domains running the worker_loop to handle worker requests *)
val launch_worker :
  'worker -> string -> int -> (int -> 'worker -> [`Stop_daemon]) -> unit

(** [get_error bee_name] returns any eio-related error associated with the worker [bee_name]*)
val get_error : string -> exn option

exception Uninitialized_event_loop

(** [env ()] returns the environment from Eio event loop. *)
val env : unit -> Eio_unix.Stdenv.base option

(** [env_exn ()] returns the environment from Eio event loop.

    @raise Uninitialized_event_loop if not run under `main_run`. *)
val env_exn : unit -> Eio_unix.Stdenv.base
