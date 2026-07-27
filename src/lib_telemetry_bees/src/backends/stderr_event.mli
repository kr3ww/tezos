(*****************************************************************************)
(*                                                                           *)
(* SPDX-License-Identifier: MIT                                              *)
(* SPDX-FileCopyrightText: 2025 Nomadic Labs <contact@nomadic-labs.com>      *)
(*                                                                           *)
(*****************************************************************************)

(** Concrete implementation of [Worker_tools.EVENT] that writes events to
    stderr using [Format.eprintf]. *)

module Make (Encoding : Octez_telemetry_bees.Worker_tools.ENCODING) :
  Octez_telemetry_bees.Worker_tools.EVENT with type 'a encoding = 'a Encoding.t

module Events :
  Octez_telemetry_bees.Worker_tools.EVENT
    with type 'a encoding = 'a Bees_encoding.t
