(*****************************************************************************)
(*                                                                           *)
(* SPDX-License-Identifier: MIT                                              *)
(* SPDX-FileCopyrightText: 2024 Nomadic Labs <contact@nomadic-labs.com>      *)
(*                                                                           *)
(*****************************************************************************)

let name = "docker"

let color = Log.Color.FG.yellow

type parameters =
  | Gcp of {
      ssh_public_key : string;
      zcash_params : string;
      dal_trusted_setup : string;
      binaries_path : string;
    }
  | Octez of {ssh_public_key : string; release_tag : string}

let parameters_of_gcp_docker_image ~ssh_public_key ~zcash_params
    ~dal_trusted_setup ~binaries_path =
  Gcp {ssh_public_key; zcash_params; dal_trusted_setup; binaries_path}

let parameters_of_octez_docker_image ~ssh_public_key ~release_tag =
  Octez {ssh_public_key; release_tag}

let dockerfile ~tezt_cloud docker_image =
  match docker_image with
  | Env.Octez_release _ -> Path.dockerfile ~alias:"octez"
  | Gcp {alias = None} -> Path.dockerfile ~alias:tezt_cloud
  | Gcp {alias = Some alias} -> Path.dockerfile ~alias

let build ~tezt_cloud docker_image parameters =
  let build_args =
    match parameters with
    | Gcp {ssh_public_key; zcash_params; dal_trusted_setup; binaries_path} ->
        ["--build-arg"; Format.asprintf "SSH_PUBLIC_KEY=%s" ssh_public_key]
        @ ["--build-arg"; Format.asprintf "ZCASH_PARAMS_PATH=%s" zcash_params]
        @ [
            "--build-arg";
            Format.asprintf "DAL_TRUSTED_SETUP_PATH=%s" dal_trusted_setup;
          ]
        @ [
            "--build-arg";
            Format.asprintf "BINARIES_DESTINATION_PATH=%s" binaries_path;
          ]
    | Octez {ssh_public_key; release_tag} ->
        ["--build-arg"; Format.asprintf "SSH_PUBLIC_KEY=%s" ssh_public_key]
        @ ["--build-arg"; Format.asprintf "RELEASE_TAG=%s" release_tag]
  in
  let image_name = tezt_cloud in
  let dockerfile = dockerfile ~tezt_cloud docker_image in
  if not (Sys.file_exists dockerfile) then
    Test.fail
      "Could not find the dockerfile %s. See README for more information why \
       this dockerfile is necessary."
      dockerfile ;
  let tag = "latest" in
  let tag = ["-t"; Format.asprintf "%s:%s" image_name tag] in
  let args = ["build"; "-f"; dockerfile] @ build_args @ tag @ ["."] in
  Process.spawn ~name ~color "docker" args

let tag ~tezt_cloud ~registry_uri =
  let image_name = tezt_cloud in
  let tag = "latest" in
  let args =
    [
      "tag";
      Format.asprintf "%s:%s" image_name tag;
      Format.asprintf "%s/%s:%s" registry_uri image_name tag;
    ]
  in
  Process.spawn ~name ~color "docker" args

let push ~tezt_cloud ~registry_uri =
  let image_name = tezt_cloud in
  let tag = "latest" in
  let args = ["push"; Format.asprintf "%s/%s:%s" registry_uri image_name tag] in
  Process.spawn ~name ~color "docker" args

let pull ~tezt_cloud ~registry_uri () =
  let image_name = tezt_cloud in
  let tag = "latest" in
  let args = ["pull"; Format.asprintf "%s/%s:%s" registry_uri image_name tag] in
  Process.spawn ~name ~color "docker" args

let run ?(rm = false) ?name ?network ?publish_ports image args =
  let publish_ports =
    match publish_ports with
    | None -> []
    | Some (hstart, hstop, rstart, rstop) ->
        ["-p"; Format.asprintf "%s-%s:%s-%s" hstart hstop rstart rstop]
  in
  let network =
    match network with None -> [] | Some network -> ["--network"; network]
  in
  let name = match name with None -> [] | Some name -> ["--name"; name] in
  let rm = if rm then ["--rm"] else [] in
  (* [init] can be used to ensure signals are forwarded properly to
     the entrypoint run by the container. *)
  Process.spawn
    ~color
    "docker"
    (["run"] @ rm @ name @ network @ publish_ports
    @ [Format.asprintf "%s" image]
    @ args)

let kill container_name = Process.spawn ~color "docker" ["kill"; container_name]

let rm container_name = Process.spawn ~color "docker" ["rm"; container_name]

let cp container_name ~kind ~source ~destination =
  match kind with
  | `From_host ->
      Process.spawn
        ~color
        "docker"
        ["cp"; source; Format.asprintf "%s:%s" container_name destination]
  | `To_host ->
      Process.spawn
        ~color
        "docker"
        ["cp"; Format.asprintf "%s:%s" container_name source; destination]
