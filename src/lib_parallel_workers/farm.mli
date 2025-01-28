(*****************************************************************************)
(*                                                                           *)
(* SPDX-License-Identifier: MIT                                              *)
(* SPDX-FileCopyrightText: 2024 Nomadic Labs <contact@nomadic-labs.com>      *)
(*                                                                           *)
(*****************************************************************************)

(** Farm is a module used to create and launch a pool of workers. A single farm
    should be used per process. Use either main_run OR main_run_eio to intialise
    the farm, it automatically starts the Lwt or Eio (with mwt compattibility)
    main loop *)

type t

(** Starts and Eio event_loop with lwt_eio to ensure compatibility with Lwt *)
val main_run : 'a Lwt.t -> 'a

(** Starts and Eio event_loop with no compatibility with Lwt *)
val main_run_eio : 'a Eio.Promise.t -> 'a

(** [launch_worker worker worker_name domains worker_loop] starts [domains] domains running the worker_loop to handle worker requests *)
val launch_worker :
  'worker -> string -> int -> (int -> 'worker -> [`Stop_daemon]) -> unit

(** [get_error worker_name] returns any eio-related error associated with his worker [worker_name]*)
val get_error : string -> exn option
