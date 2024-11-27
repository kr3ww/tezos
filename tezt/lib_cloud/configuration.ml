(*****************************************************************************)
(*                                                                           *)
(* SPDX-License-Identifier: MIT                                              *)
(* SPDX-FileCopyrightText: 2024 Nomadic Labs <contact@nomadic-labs.com>      *)
(*                                                                           *)
(*****************************************************************************)

type t = {
  machine_type : string;
  docker_image : Env.docker_image;
  max_run_duration : int option;
  binaries_path : string;
  os : string;
  docker_systemd : bool;
  docker_args : string list;
  docker_mount_points : (string * string) list;
}

let make ?os ?binaries_path ?max_run_duration ?machine_type ?docker_image
    ?(docker_systemd = true) ?docker_mount_points () =
  let os = Option.value ~default:Env.os os in
  let docker_image = Option.value ~default:Env.docker_image docker_image in
  let machine_type = Option.value ~default:Env.machine_type machine_type in
  let default_binaries_path =
    match docker_image with
    | Env.Gcp _ -> Path.default_binaries_path ()
    | Octez_release _ -> "/usr/local/bin"
  in
  let binaries_path =
    Option.value ~default:default_binaries_path binaries_path
  in
  let max_run_duration =
    match max_run_duration with
    | None ->
        if Env.no_max_run_duration then None else Some Env.max_run_duration
    | Some max_run_duration -> Some max_run_duration
  in
  let docker_mount_points =
    Option.value ~default:[] docker_mount_points
    @ [
        (* Teztcloud dependencies *)
        ("/tmp/website", "/tmp/website");
        ("/tmp/prometheus", "/tmp/prometheus");
        ("/tmp/grafana", "/tmp/grafana");
        (* Docker in docker *)
        ("/var/run/docker.sock", "/var/run/docker.sock");
      ]
  in
  let docker_args =
    if docker_systemd then
      [
        "--privileged";
        "--cap-add";
        "SYSADMIN";
        "--security-opt";
        "seccomp=unconfined";
        "--cap-add";
        "SYS_ADMIN";
        "--security-opt";
        "seccomp=unconfined";
        "--cgroup-parent=docker.slice";
        "--cgroupns";
        "private";
        "--tmpfs";
        "/tmp";
        "--tmpfs";
        "/run";
        "--tmpfs";
        "/run/lock";
      ]
    else ["--privileged"]
  in
  {
    machine_type;
    docker_image;
    max_run_duration;
    binaries_path;
    os;
    docker_systemd;
    docker_mount_points;
    docker_args;
  }
