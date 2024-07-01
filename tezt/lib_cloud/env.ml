(*****************************************************************************)
(*                                                                           *)
(* SPDX-License-Identifier: MIT                                              *)
(* SPDX-FileCopyrightText: 2024 Nomadic Labs <contact@nomadic-labs.com>      *)
(*                                                                           *)
(*****************************************************************************)

let tezt_cloud =
  match Sys.getenv_opt "TEZT_CLOUD" with
  | None ->
      failwith
        "The environment variable 'TEZT_CLOUD' is not defined. See README for \
         more information why this variable must be defined."
  | Some value -> value

let ssh_private_key =
  let home = Sys.getenv "HOME" in
  home // ".ssh" // Format.asprintf "%s-tf" tezt_cloud

let ssh_public_key = Format.asprintf "%s.pub" ssh_private_key

let dockerfile =
  let basename = Option.value ~default:tezt_cloud Cli.dockerfile in
  Path.docker // Format.asprintf "%s.Dockerfile" basename

let docker_registry = Format.asprintf "%s-docker-registry" tezt_cloud

let custom_docker_image ?docker_image_name ~project_id () =
  let artifact_registry = "europe-west1-docker.pkg.dev" in
  let docker_image_name = Option.value ~default:tezt_cloud docker_image_name in
  Format.asprintf
    "%s/%s/%s/%s"
    artifact_registry
    project_id
    docker_registry
    docker_image_name
