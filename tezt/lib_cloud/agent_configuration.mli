(*****************************************************************************)
(*                                                                           *)
(* SPDX-License-Identifier: MIT                                              *)
(* SPDX-FileCopyrightText: 2024 Nomadic Labs <contact@nomadic-labs.com>      *)
(*                                                                           *)
(*****************************************************************************)

type t = private {
  machine_type : string;
  docker_image : Env.docker_image;
  max_run_duration : int option;
  binaries_path : string;
  os : string;
}

(** [make ?machine_type ()] is a smart-constructor to make a VM
      configuration.

    Default value for [max_run_duration] is [7200].

    Default value for [machine_type] is [n1-standard-2].

    Default value for [docker_image] is [Custom {tezt_cloud}] where [tezt_cloud]
    is the value provided by the environement variable [$TEZT_CLOUD].
    *)
val make :
  ?os:string ->
  ?binaries_path:string ->
  ?max_run_duration:int ->
  ?machine_type:string ->
  ?docker_image:Env.docker_image ->
  unit ->
  t

val encoding : t Data_encoding.t
