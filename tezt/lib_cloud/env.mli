(*****************************************************************************)
(*                                                                           *)
(* SPDX-License-Identifier: MIT                                              *)
(* SPDX-FileCopyrightText: 2024 Nomadic Labs <contact@nomadic-labs.com>      *)
(*                                                                           *)
(*****************************************************************************)

(** This module contains values that depend on environment
    variables. *)

(** Value of the environment variable [TEZT_CLOUD_BASENAME]. *)
val tezt_cloud : string

(** Path to the ssh private key that will be used with the docker
    image. Depends on [workspace]. *)
val ssh_private_key : string

(** Path to the ssh public key that will be used with the docker
    image. Depends on [workspace]. *)
val ssh_public_key : string

(** Path to the docker image that will be used when running
    VMs. Depends on [workspace]. *)
val dockerfile : string

(** URI where to find the custom docker image based on the [tezt_cloud] value. *)
val custom_docker_image :
  ?docker_image_name:string -> project_id:string -> unit -> string
