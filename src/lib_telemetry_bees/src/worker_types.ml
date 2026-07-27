(*****************************************************************************)
(*                                                                           *)
(* SPDX-License-Identifier: MIT                                              *)
(* SPDX-FileCopyrightText: 2025 Nomadic Labs <contact@nomadic-labs.com       *)
(*                                                                           *)
(*****************************************************************************)

(** Time module.
    Uses [float] (seconds since Unix epoch) for portability. *)
module Time = struct
  module System = struct
    type t = float

    let now = Unix.gettimeofday

    module Span = struct
      (** Duration in seconds. *)
      type t = float
    end
  end
end

type error = exn

type worker_status =
  | Launching of Time.System.t
  | Running of Time.System.t
  | Closing of Time.System.t * Time.System.t
  | Closed of Time.System.t * Time.System.t * error list option

type worker_information = {
  instances_number : int;
  wstatus : worker_status;
  queue_length : int;
}

type request_status = {
  pushed : Time.System.t;
  treated : Time.System.t;
  completed : Time.System.t;
}

type 'req full_status = {
  status : worker_status;
  pending_requests : (Time.System.t * 'req) list;
  current_request : (Time.System.t * Time.System.t * 'req) option;
}

let pp_status fmt {pushed; treated; completed} =
  Format.fprintf
    fmt
    "{pushed: %.3f; treated: %.3f; completed: %.3f}"
    pushed
    treated
    completed

let pp_status_completed fmt {completed; treated; _} =
  Format.fprintf fmt "%.3fs" (completed -. treated)
