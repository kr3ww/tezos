(*****************************************************************************)
(*                                                                           *)
(* SPDX-License-Identifier: MIT                                              *)
(* SPDX-FileCopyrightText: 2025 Nomadic Labs. <contact@nomadic-labs.com>     *)
(*                                                                           *)
(*****************************************************************************)

(* The type needs to be explicit since the [tezt] packages uses it *)
type t = string String_map.t

val empty : t

(** [add key value t] adds an environment variable represented by [key]
    with its associated [value]. *)
val add : string -> string -> t -> t

(** [singleton key value] creates an env containing the environment
    variable [key] associated to [value]. *)
val singleton : string -> string -> t

val ignore_topics_environment_variable : string

val disable_shard_validation_environment_variable : string

(** [initialize_env] creates a new [env] with the chosen options enabled. *)
val initialize_env :
  memtrace:bool ->
  memtrace_output_filename:string ->
  disable_shard_validation:bool ->
  prometheus:bool option ->
  otel_endpoint:string option ->
  service_name:string ->
  ignore_pkhs:'b list option ->
  ppx_profiling_verbosity:string option ->
  ppx_profiling_backends:string list ->
  t

(** [may_add_profiling_to_env] adds profiling (if enabled):
    - if [env] is [Some env], adds the options to [env]
    - if [env] is [None], adds the options to [empty] *)
val may_add_profiling_to_env :
  ppx_profiling_verbosity:string option ->
  ppx_profiling_backends:string list ->
  t option ->
  t option
