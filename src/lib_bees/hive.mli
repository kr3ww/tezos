(*****************************************************************************)
(*                                                                           *)
(* SPDX-License-Identifier: MIT                                              *)
(* SPDX-FileCopyrightText: 2025 Nomadic Labs <contact@nomadic-labs.com       *)
(*                                                                           *)
(*****************************************************************************)

(** Hive is used to abstract and launch a pool of worker bees. A single hive
    should be used per process. Must be used within [Event_loop.main_run]
    continuation. *)

type t

(** [create env:env switch:switch] creates a new hive with the given environment and switch. *)
val create : env:Eio_unix.Stdenv.base -> switch:Eio.Switch.t -> t

(** [async hive f] schedules the execution of [f] on the hive's event loop. *)
val async : t -> (unit -> unit) -> unit

(** [launch_worker worker bee_name domains worker_loop] starts [domains] domains
    running the worker_loop to handle worker requests. [worker_loop] takes the
    domain number.
    If no [switch] is provided, the Event_loop's main switch will be used.
    *)
val launch_worker :
  t ->
  ?switch:Eio.Switch.t ->
  'worker ->
  bee_name:string ->
  domains:int ->
  (int -> 'worker -> [`Stop_daemon]) ->
  unit

(** [get_error bee_name] returns any eio-related error associated with the worker
    [bee_name]. *)
val get_error : t -> string -> exn option

(** Delegate the execution of an Lwt promise to a specialized worker. Beware of
    the fact that the Lwt.t promise won't be resolved as soon as [async_lwt]
    returns, but (as suggested by the function name) asynchronously.

    This means that [try async_lwt closure with _ -> ...] will not catch an
    exception raised by the execution of the closure.
    If the closure raises an exception, it will break the internal lwt loop
    and prevent any subsequent asynchronous call to be executed. It's
    consequently advised to handle exceptions directly in the closure and return
    a [result].

    Warning: Promises added to this loop are expected to perform only very short
    computations (typically just sending events). Longer computations may
    congest promise scheduling and cause blocking [async_lwt] calls.*)
val async_lwt : t -> (unit -> unit Lwt.t) -> unit

(** Schedule [f] to run on the Event_loop main switch and return its result.
    Callers can invoke this from any domain to ensure main-domain execution. *)
val run_on_main : t -> (unit -> 'a) -> 'a

(** Return the Eio clock from the hive's environment, for use with
    [Eio.Time.with_timeout] etc. *)
val clock : t -> float Eio.Time.clock_ty Eio.Resource.t

(** Register [h] as the process-wide default hive. Call once at startup
    (typically via [Task_worker.init]). *)
val set_default : t -> unit

(** Return the process-wide default hive.
    Raises [Failure] if [set_default] has not been called yet. *)
val get_default : unit -> t
