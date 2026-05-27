(*****************************************************************************)
(*                                                                           *)
(* SPDX-License-Identifier: MIT                                              *)
(* SPDX-FileCopyrightText: 2025 Nomadic Labs <contact@nomadic-labs.com       *)
(*                                                                           *)
(*****************************************************************************)

(** The error used when a worker has terminated *)
type error = exn

(** Time module using [float] (seconds since Unix epoch). *)
module Time : sig
  module System : sig
    type t = float

    val now : unit -> float

    module Span : sig
      (** Duration in seconds. *)
      type t = float
    end
  end
end

(** The Running status of an individual worker. *)
type worker_status =
  | Launching of Time.System.t
  | Running of Time.System.t
  | Closing of Time.System.t * Time.System.t
  | Closed of Time.System.t * Time.System.t * error list option

(** Introspection data for a worker group. *)
type worker_information = {
  instances_number : int;
  wstatus : worker_status;
  queue_length : int;
}

(** The running status of an individual request. *)
type request_status = {
  pushed : Time.System.t;
  treated : Time.System.t;
  completed : Time.System.t;
}

(** The Full status of an individual worker. *)
type 'req full_status = {
  status : worker_status;
  pending_requests : (Time.System.t * 'req) list;
  current_request : (Time.System.t * Time.System.t * 'req) option;
}

(** Exhaustive status pretty-printer. *)
val pp_status : Format.formatter -> request_status -> unit

(** Pretty-prints the completion time. *)
val pp_status_completed : Format.formatter -> request_status -> unit
