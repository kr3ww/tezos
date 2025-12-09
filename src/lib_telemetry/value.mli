(*****************************************************************************)
(*                                                                           *)
(* SPDX-License-Identifier: MIT                                              *)
(* Copyright (c) 2025 Nomadic Labs <contact@nomadic-labs.com>                *)
(*                                                                           *)
(*****************************************************************************)

(** [encode_any_value encoding v] generates an OpenTelemetry value which can
    notably be used for structured logs.

    [encoding] is used to generate a JSON value from [v], which is then mapped
    to OpenTelemetry values.

    [v] is the value encoded as OpenTelemetry key-value pairs. *)
val encode_any_value :
  'a Data_encoding.t -> 'a -> Opentelemetry.Proto.Common.any_value option

(** [encode_key_values ?string_max_length ~prefix encoding v] generates a list
    of OpenTelemetry key/value pairs that can be used as attributes for traces.

    (Optional) [string_max_length] may be provided to ensure at most a given
    number of characters appear in the trace.

    [prefix] is preppened to the resulting keys.

    [encoding] is used to generate a JSON value from [v], which is then mapped
    to OpenTelemetry values.

    [v] is the value encoded as OpenTelemetry key-value pairs. *)
val encode_key_values :
  ?string_max_length:int ->
  prefix:string ->
  'a Data_encoding.t ->
  'a ->
  Opentelemetry.key_value list
