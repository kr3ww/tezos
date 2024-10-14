(*****************************************************************************)
(*                                                                           *)
(* SPDX-License-Identifier: MIT                                              *)
(* Copyright (c) 2024 Nomadic Labs <contact@nomadic-labs.com>                *)
(*                                                                           *)
(*****************************************************************************)

module Client = Opentelemetry_client_cohttp_lwt

let name =
  (* This environment variable is compliant with the standard:

     https://opentelemetry.io/docs/languages/sdk-configuration/general/

     When using opentelemtry it is strongly recommended to use a
     service name, hence the placeholder when no service name is
     provided.

     In theory, this should be supported by the [Opentelemtry] library
     itself, but meanwhile we handle it here. *)
  let name =
    match Sys.getenv_opt "OTEL_SERVICE_NAME" with
    | None -> "unknown_service"
    | Some name -> name
  in
  Opentelemetry.Globals.service_name := name

(* Entrypoints for metrics/traces/etc... can be provided via environment variables to the [Opentelemetry] library itself.

   Environment variables supported:
   - "OTEL_EXPORTER_OTLP_TRACES_ENDPOINT"
   - "OTEL_EXPORTER_OTLP_METRICS_ENDPOINT"
   - "OTEL_EXPORTER_OTLP_LOGS_ENDPOINT"

   The semantics associated with those entrypoints is defined here:

   https://opentelemetry.io/docs/languages/sdk-configuration/general/#otel_traces_exporter
*)
let config = Client.Config.make ()

let start () =
  Opentelemetry.GC_metrics.basic_setup () ;
  Client.setup ~config ()
