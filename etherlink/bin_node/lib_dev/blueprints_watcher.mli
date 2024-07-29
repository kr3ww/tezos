(*****************************************************************************)
(*                                                                           *)
(* SPDX-License-Identifier: MIT                                              *)
(* Copyright (c) 2024 Nomadic Labs <contact@nomadic-labs.com>                *)
(*                                                                           *)
(*****************************************************************************)

val notify : Blueprint_types.with_events -> unit

val create_stream :
  unit -> Blueprint_types.with_events Lwt_stream.t * Lwt_watcher.stopper
