(*****************************************************************************)
(*                                                                           *)
(* SPDX-License-Identifier: MIT                                              *)
(* SPDX-FileCopyrightText: 2025 Nomadic Labs <contact@nomadic-labs.com>      *)
(*                                                                           *)
(*****************************************************************************)

(** Scheduler that mimics cron functionality. *)

(** [Configuration.t] binds useful runtime information to fetch or
    manipulate data, such as the prometheus port for instance. *)
module Configuration : sig
  type t

  val prometheus_port : t -> int
end

(** The scheduler. *)
type t

(** Create an empty chronos scheduler. *)
val init : prometheus_port:int -> t

(** Returns the configuration associated with the chronos scheduler. *)
val configuration : t -> Configuration.t

(** A scheduler task. *)
type task

(** [task ~tm ~action] return a new task performing [action] according
    to [time].

    The time format follows the standard cron syntax with five
    space-separated fields: minute, hour, day of month, month, and day
    of week. Each field can be either a specific number within its
    valid range (minute: 0-59, hour: 0-23, day: 1-31, month: 1-12, day
    of week: 0-6 where 0 is Sunday) or an asterisk '*' to indicate
    "any value".

    Relies on UTC (Coordinated Universal Time), also known as GMT for
    time. Remember Paris is (UTC+1).

    For example, "30 2 * * 1" means "2:30 AM every Monday (GMT)".

    Currently, the implementation only supports single values or
    asterisks - ranges, lists and step values are not yet supported.

    @raise Failure if the time specification is invalid.
    @raise Failure if the time string format is invalid. *)
val task : tm:string -> action:(t -> unit Lwt.t) -> task

(** [register t task] adds a new task to the scheduler. *)
val register : t -> task -> unit

(** [start t] starts the scheduler. *)
val start : t -> unit

(** [shutdown t] triggers a shutdown of the scheduler. *)
val shutdown : t -> unit
