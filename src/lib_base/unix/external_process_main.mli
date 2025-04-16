(*****************************************************************************)
(*                                                                           *)
(* SPDX-License-Identifier: MIT                                              *)
(* Copyright (c) 2024 Nomadic Labs. <contact@nomadic-labs.com>               *)
(* Copyright (c) 2020 Metastate AG <hello@metastate.dev>                     *)
(* Copyright (c) 2024 Functori <contact@functori.com>                        *)
(*                                                                           *)
(*****************************************************************************)

(** Module type for argument of functor {!Make} which provides the handler code
    for each request.  *)
module type EXTERNAL_PROCESSING = sig
  type parameters

  type 'response request

  type notification

  (** The type of state for the processing code of the external process. *)
  type state

  (** The initial state for the external processing. *)
  val initial_state :
    notify:(notification -> unit Lwt.t) -> parameters -> state tzresult Lwt.t

  (** [handle_request params state acc req] handles the request [req] and
      returns [`Continue (res, state)] if the external process should continue
      handling requests normally, where [res] is the result and [state] the new
      state. It returns [`Stop] if the external process should stop after
      processing [req]. *)
  val handle_request :
    parameters ->
    state ->
    'response request ->
    [ `Continue of
      ('response * (Profiler.report option * Profiler.report option) option)
      tzresult
      * state
    | `Stop ]
    Lwt.t
end

(** Encodings of messages on the socket, used by the external process and its
    parent. *)
module Make_encodings (P : External_process_parameters.S) : sig
  (** Type of responses that transit on the socket *)
  type 'a socket_response =
    | Result :
        'a P.request
        * ('a * (Profiler.report option * Profiler.report option) option)
          tzresult
        -> 'a socket_response
        (** A result to a request, potentially with profiling information
            attached. *)
    | Notification : P.notification -> 'a socket_response
        (** A notification sent by the external process. *)

  (** Encoding of responses of the socket, exposed to share the format between
      the external process and its parent. Union of {!notification_encoding} and
      {!result_encoding}.  *)
  val socket_response : 'a P.request -> 'a socket_response encoding

  (** Encoding of notification that are sent by the external process on the
      socket. Sub-encoding of {!socket_response_encoding}. *)
  val notification : P.notification t

  (** Encoding of results that are sent by the external process on the
      socket. Sub-encoding of {!socket_response_encoding}. *)
  val result :
    'a P.request ->
    ('a * (Profiler.report option * Profiler.report option) option)
    Error_monad.tzresult
    t
end

module Make
    (Params : External_process_parameters.S)
    (Processing : EXTERNAL_PROCESSING
                    with type parameters := Params.parameters
                     and type notification := Params.notification
                     and type 'response request := 'response Params.request) : sig
  (** Main entry point of the external process. *)
  val main : socket_dir:string -> unit tzresult Lwt.t
end
