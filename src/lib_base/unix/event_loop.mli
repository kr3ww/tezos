(*****************************************************************************)
(*                                                                           *)
(* SPDX-License-Identifier: MIT                                              *)
(* Copyright (c) 2025 Nomadic Labs. <contact@nomadic-labs.com>               *)
(*                                                                           *)
(*****************************************************************************)

(** The [Event_loop] module provides an abstraction layer on top of promises
    for use in the Octez codebase.

    Some components will use [eio*] libs, and if your library or binary uses
    these components, you *MUST* use this module instead of the traditionnal
    [Lwt_main.run].
*)

exception Not_initialized

val env : unit -> Eio_unix.Stdenv.base option

val env_exn : unit -> Eio_unix.Stdenv.base

val main_switch : unit -> Eio.Switch.t option

val main_switch_exn : unit -> Eio.Switch.t

(** [main_run] should be used as a replacement for [Lwt_main.run], as it also
    handles `Eio` env initialization internal calls to the `Eio` event loop
    if [~eio] is set to [true] ([false] by default). *)
val main_run : ?eio:bool -> 'a Lwt.t -> 'a
