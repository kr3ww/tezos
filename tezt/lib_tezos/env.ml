(*****************************************************************************)
(*                                                                           *)
(* SPDX-License-Identifier: MIT                                              *)
(* SPDX-FileCopyrightText: 2025 Nomadic Labs. <contact@nomadic-labs.com>     *)
(*                                                                           *)
(*****************************************************************************)

type t = string String_map.t

let empty = String_map.empty

let add = String_map.add

let singleton = String_map.singleton

let may_add cond var value env = if cond then add var value env else env

let memtrace_env enable filename env = may_add enable "MEMTRACE" filename env

let otel_env otel_endpoint service_name env =
  match otel_endpoint with
  | None -> env
  | Some endpoint ->
      add "OTEL" "true" env
      |> add "OTEL_SERVICE_NAME" service_name
      |> add "OTEL_EXPORTER_OTLP_ENDPOINT" endpoint

let disable_shard_validation_environment_variable =
  "TEZOS_DISABLE_SHARD_VALIDATION_I_KNOW_WHAT_I_AM_DOING"

let ignore_topics_environment_variable =
  "TEZOS_IGNORE_TOPICS_I_KNOW_WHAT_I_AM_DOING"

let txt_profiler_backend = "txt"

let json_profiler_backed = "json"

let prometheus_profiler_backend = "prometheus"

let opentelemetry_profiler_backend = "opentelemetry"

let disable_shard_validation_env enable env =
  may_add enable disable_shard_validation_environment_variable "yes" env

let ignore_topics_env ignore_pkhs env =
  match ignore_pkhs with
  | Some (_ :: _) -> add ignore_topics_environment_variable "yes" env
  | _ -> env

let ppx_profiling_backends ?prometheus ?otel backends =
  let cons_if b v l = if b then v :: l else l in
  let is_selected backend = backends = [] || List.mem backend backends in
  let profiling_backends =
    []
    |> cons_if
         (Option.is_some otel && is_selected opentelemetry_profiler_backend)
         opentelemetry_profiler_backend
    |> cons_if
         (Option.is_some prometheus && is_selected prometheus_profiler_backend)
         prometheus_profiler_backend
    |> cons_if (is_selected txt_profiler_backend) txt_profiler_backend
    |> cons_if (is_selected json_profiler_backed) json_profiler_backed
  in
  "\"" ^ String.concat ";" profiling_backends ^ "\""

let ppx_profiler_env ?prometheus ?otel verbosity backends env =
  match verbosity with
  | None | Some "" -> env
  | Some verbosity ->
      let backends = ppx_profiling_backends ?prometheus ?otel backends in
      env |> add "PROFILING" verbosity |> add "PROFILING_BACKENDS" backends

let initialize_env ~memtrace ~memtrace_output_filename ~disable_shard_validation
    ~prometheus ~otel_endpoint ~service_name ~ignore_pkhs
    ~(ppx_profiling_verbosity : string option)
    ~(ppx_profiling_backends : string list) =
  empty
  |> memtrace_env memtrace memtrace_output_filename
  |> otel_env otel_endpoint service_name
  |> disable_shard_validation_env disable_shard_validation
  |> ignore_topics_env ignore_pkhs
  |> ppx_profiler_env
       ?prometheus
       ?otel:otel_endpoint
       ppx_profiling_verbosity
       ppx_profiling_backends

let may_add_profiling_to_env ~ppx_profiling_verbosity:verbosity
    ~ppx_profiling_backends:backends = function
  | Some env -> Some (ppx_profiler_env verbosity backends env)
  | None -> (
      match verbosity with
      | None | Some "" -> None
      | Some _ -> Some (ppx_profiler_env verbosity backends empty))
