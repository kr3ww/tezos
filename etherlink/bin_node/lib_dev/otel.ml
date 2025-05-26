(*****************************************************************************)
(*                                                                           *)
(* SPDX-License-Identifier: MIT                                              *)
(* Copyright (c) 2025 Nomadic Labs <contact@nomadic-labs.com>                *)
(*                                                                           *)
(*****************************************************************************)

open Opentelemetry

let initialize_telemetry ~service_name =
  Globals.service_name := service_name ;
  GC_metrics.basic_setup () ;
  Opentelemetry_client_cohttp_lwt.setup ()

let serialize_scope (scope : (Trace_id.t * Span_id.t) option) : string option =
  match scope with
  | Some (trace_id, span_id) ->
      Some
        (Printf.sprintf
           "%s,%s"
           (Opentelemetry.Trace_id.to_hex trace_id)
           (Opentelemetry.Span_id.to_hex span_id))
  | None -> None

let deserialize_scope (s : string option) : (Trace_id.t * Span_id.t) option =
  match s with
  | Some str -> (
      match String.split_on_char ',' str with
      | [trace_hex; span_hex] ->
          Some
            ( Opentelemetry.Trace_id.of_hex trace_hex,
              Opentelemetry.Span_id.of_hex span_hex )
      | _ -> None)
  | None -> None
