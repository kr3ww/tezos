(*****************************************************************************)
(*                                                                           *)
(* Open Source License                                                       *)
(* Copyright (c) 2022 Nomadic Labs, <contact@nomadic-labs.com>               *)
(*                                                                           *)
(* Permission is hereby granted, free of charge, to any person obtaining a   *)
(* copy of this software and associated documentation files (the "Software"),*)
(* to deal in the Software without restriction, including without limitation *)
(* the rights to use, copy, modify, merge, publish, distribute, sublicense,  *)
(* and/or sell copies of the Software, and to permit persons to whom the     *)
(* Software is furnished to do so, subject to the following conditions:      *)
(*                                                                           *)
(* The above copyright notice and this permission notice shall be included   *)
(* in all copies or substantial portions of the Software.                    *)
(*                                                                           *)
(* THE SOFTWARE IS PROVIDED "AS IS", WITHOUT WARRANTY OF ANY KIND, EXPRESS OR*)
(* IMPLIED, INCLUDING BUT NOT LIMITED TO THE WARRANTIES OF MERCHANTABILITY,  *)
(* FITNESS FOR A PARTICULAR PURPOSE AND NONINFRINGEMENT. IN NO EVENT SHALL   *)
(* THE AUTHORS OR COPYRIGHT HOLDERS BE LIABLE FOR ANY CLAIM, DAMAGES OR OTHER*)
(* LIABILITY, WHETHER IN AN ACTION OF CONTRACT, TORT OR OTHERWISE, ARISING   *)
(* FROM, OUT OF OR IN CONNECTION WITH THE SOFTWARE OR THE USE OR OTHER       *)
(* DEALINGS IN THE SOFTWARE.                                                 *)
(*                                                                           *)
(*****************************************************************************)

open Worker_tools

(** The type for representing the status of a request. *)

module type S = sig
  type view

  type 'a event

  type critical_error

  type request_status

  val request_error : (view * request_status * critical_error) event

  val request_no_errors : (view * request_status) event

  val terminated : unit event

  val triggering_shutdown : unit event

  val crashed : critical_error event

  val started : unit event

  val started_for : string event

  val emit : 'a event -> 'a -> unit Lwt.t

  val emit__dont_wait__use_with_care : 'a event -> 'a -> unit
end

module type CRITICAL_ERROR = sig
  type t

  val pp : Format.formatter -> t -> unit
end

module Make
    (Name : NAME)
    (Request : REQUEST)
    (Critical_error : CRITICAL_ERROR)
    (Request_status : REQUEST_STATUS)
    (Encoding : ENCODING)
    (Event : EVENT with type 'a encoding = 'a Encoding.t) =
struct
  type 'a event = 'a Event.t

  let emit = Event.emit

  let emit__dont_wait__use_with_care = Event.emit__dont_wait__use_with_care

  type view = Request.view

  type critical_error = Critical_error.t

  type request_status = Request_status.t

  let base_name = String.concat "-" Name.base

  let section = Name.base

  let encoding ~pp = Encoding.of_pp pp

  let request_error =
    Event.declare_3
      ~section
      ~name:("bees_request_" ^ base_name)
      ~msg:"{view} {request_status} {errors}"
      ~level:Debug
      ("view", encoding ~pp:Request.pp)
      ("request_status", encoding ~pp:Request_status.pp)
      ("errors", encoding ~pp:Critical_error.pp)

  let request_no_errors =
    Event.declare_2
      ~section
      ~name:("bees_request_no_errors_" ^ base_name)
      ~msg:"{view} {request_status}"
      ~level:Debug
      ("view", encoding ~pp:Request.pp)
      ("request_status", encoding ~pp:Request_status.pp)

  let terminated =
    Event.declare_0
      ~section
      ~name:("bees_terminate_" ^ base_name)
      ~msg:(Format.asprintf "worker terminated [%s]" base_name)
      ~level:Info
      ()

  let triggering_shutdown =
    Event.declare_0
      ~section
      ~name:("bees_triggering_" ^ base_name)
      ~msg:"triggering shutting down"
      ~level:Debug
      ()

  let crashed =
    Event.declare_1
      ~section
      ~name:("bees_crashed_" ^ base_name)
      ~msg:(Format.asprintf "worker crashed [%s]: {error}" base_name)
      ~level:Error
      ("error", encoding ~pp:Critical_error.pp)

  let started =
    Event.declare_0
      ~section
      ~name:("bees_started_" ^ base_name)
      ~msg:"worker bee started"
      ~level:Info
      ()

  let started_for =
    Event.declare_1
      ~section
      ~name:("bees_started_for_" ^ base_name)
      ~msg:"worker bee started for {name}"
      ~level:Info
      ("name", Encoding.string)
end
