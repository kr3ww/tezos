(*****************************************************************************)
(*                                                                           *)
(* SPDX-License-Identifier: MIT                                              *)
(* SPDX-FileCopyrightText: 2025 Nomadic Labs <contact@nomadic-labs.com       *)
(*                                                                           *)
(*****************************************************************************)

type 'a message_error =
  | Closed of TzPervasives.error list option
  | Request_error of 'a
  | Any of exn

type ('input, 'output, 'error) dropbox = {
  put_request : 'input -> unit;
  put_request_eio : 'input -> unit;
  put_request_and_wait : 'input -> ('output, 'error message_error) result Lwt.t;
  put_request_and_wait_eio :
    'input -> ('output, 'error message_error) result Eio.Promise.t;
}

val dropbox :
  'input0 'output0 'error0.
  name:string ->
  on_request:('input0 -> 'output0) ->
  merge:('input0 -> 'input0 -> 'input0) ->
  ('input0, 'output0, 'error0) dropbox
