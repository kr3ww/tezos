(*****************************************************************************)
(*                                                                           *)
(* SPDX-License-Identifier: MIT                                              *)
(* SPDX-FileCopyrightText: 2024 Nomadic Labs <contact@nomadic-labs.com>      *)
(*                                                                           *)
(*****************************************************************************)

(** Wrapper module for docker commands. By default, [tag] is ["latest"]. *)

type parameters

val parameters_of_gcp_docker_image :
  ssh_public_key:string ->
  zcash_params:string ->
  dal_trusted_setup:string ->
  binaries_path:string ->
  parameters

val parameters_of_octez_docker_image :
  ssh_public_key:string -> release_tag:string -> parameters

(** [build] is an alias for [docker build]. *)
val build : tezt_cloud:string -> Env.docker_image -> parameters -> Process.t

(** [tag] is an alias for [docker tag]. *)
val tag : tezt_cloud:string -> registry_uri:string -> Process.t

(** [push] is an alias for [docker push]. *)
val push : tezt_cloud:string -> registry_uri:string -> Process.t

(** [pull] is an alias for [docker pull]. *)
val pull : tezt_cloud:string -> registry_uri:string -> unit -> Process.t

(** [run] is an alias for [docker run]. *)
val run :
  ?rm:bool ->
  ?name:string ->
  ?network:string ->
  ?publish_ports:string * string * string * string ->
  string ->
  string list ->
  Process.t

(** [kill] is an alias for [docker kill]. *)
val kill : string -> Process.t

(** [rm] is an alias for [docker rm]. *)
val rm : string -> Process.t

(** [cp] is an alias for [docker cp]. *)
val cp :
  string ->
  kind:[`From_host | `To_host] ->
  source:string ->
  destination:string ->
  Process.t
