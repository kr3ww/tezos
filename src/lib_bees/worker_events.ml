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

module type S = sig
  type view

  type critical_error

  type request_status

  val request_error :
    (view * request_status * critical_error) Worker_tools.Events.t

  val request_no_errors : (view * request_status) Worker_tools.Events.t

  val terminated : unit Worker_tools.Events.t

  val triggering_shutdown : unit Worker_tools.Events.t

  val crashed : critical_error Worker_tools.Events.t

  val started : unit Worker_tools.Events.t

  val started_for : string Worker_tools.Events.t

  val emit : 'a Worker_tools.Events.t -> 'a -> unit Lwt.t

  val emit__dont_wait__use_with_care : 'a Worker_tools.Events.t -> 'a -> unit
end

module type CRITICAL_ERROR = sig
  type t

  val pp : Format.formatter -> t -> unit
end

module Make
    (N : Worker_tools.NAME)
    (R : Worker_tools.REQUEST)
    (C : CRITICAL_ERROR)
    (RS : Worker_tools.REQUEST_STATUS) =
struct
  include Worker_tools.Events

  type view = R.view

  type critical_error = C.t

  type request_status = RS.t

  let base_name = String.concat "-" N.base

  let section = N.base

  let request_error =
    declare_3
      ~section
      ~name:("bees_request_" ^ base_name)
      ~msg:"{view} {request_status} {errors}"
      ~level:Debug
      ~pp1:R.pp
      ~pp2:RS.pp
      ~pp3:C.pp
      "view"
      "request_status"
      "errors"

  let request_no_errors =
    declare_2
      ~section
      ~name:("bees_request_no_errors_" ^ base_name)
      ~msg:"{view} {request_status}"
      ~level:Debug
      ~pp1:R.pp
      ~pp2:RS.pp
      "view"
      "request_status"

  let terminated =
    declare_0
      ~section
      ~name:("bees_terminate_" ^ base_name)
      ~msg:(Format.asprintf "worker terminated [%s]" base_name)
      ~level:Info
      ()

  let triggering_shutdown =
    declare_0
      ~section
      ~name:("bees_triggering_" ^ base_name)
      ~msg:"triggering shutting down"
      ~level:Debug
      ()

  let crashed =
    declare_1
      ~section
      ~name:("bees_crashed_" ^ base_name)
      ~msg:(Format.asprintf "worker crashed [%s]: {error}" base_name)
      ~level:Error
      ~pp1:C.pp
      "error"

  let started =
    declare_0
      ~section
      ~name:("bees_started_" ^ base_name)
      ~msg:"worker bee started"
      ~level:Info
      ()

  let started_for =
    declare_1
      ~section
      ~name:("bees_started_for_" ^ base_name)
      ~msg:"worker bee started for {name}"
      ~level:Info
      ~pp1:Format.pp_print_string
      "name"
end
