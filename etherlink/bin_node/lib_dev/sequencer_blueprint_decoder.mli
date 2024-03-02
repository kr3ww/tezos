(*****************************************************************************)
(*                                                                           *)
(* SPDX-License-Identifier: MIT                                              *)
(* Copyright (c) 2024 Nomadic Labs <contact@nomadic-labs.com>                *)
(*                                                                           *)
(*****************************************************************************)

val decode_blueprint_from_chunks :
  bytes list ->
  ( string * string list * (string * string) trace * Time.Protocol.t,
    tztrace )
  result

val decode_blueprint_from_payload :
  Blueprint_types.payload ->
  ( string * string list * (string * string) trace * Time.Protocol.t,
    tztrace )
  result
