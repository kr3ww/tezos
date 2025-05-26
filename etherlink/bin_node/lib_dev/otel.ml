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

let serialize_scope (scope : Scope.t option) : string option =
  match scope with
  | Some s ->
      Some
        (Printf.sprintf
           "%s,%s"
           (Opentelemetry.Trace_id.to_hex s.trace_id)
           (Opentelemetry.Span_id.to_hex s.span_id))
  | None -> None

let deserialize_scope (s : string option) : Scope.t option =
  match s with
  | Some str -> (
      match String.split_on_char ',' str with
      | [trace_hex; span_hex] ->
          Some
            {
              Scope.trace_id = Opentelemetry.Trace_id.of_hex trace_hex;
              span_id = Opentelemetry.Span_id.of_hex span_hex;
              events = [];
              attrs = [];
            }
      | _ -> None)
  | None -> None
