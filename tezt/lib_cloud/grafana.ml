(*****************************************************************************)
(*                                                                           *)
(* SPDX-License-Identifier: MIT                                              *)
(* SPDX-FileCopyrightText: 2024 Nomadic Labs <contact@nomadic-labs.com>      *)
(*                                                                           *)
(*****************************************************************************)

include Tezt_tezos_tezt_performance_regression.Grafana

type t = {
  provisioning_file : string;
  dashboard_directory : string;
  password : string;
}

let provisioning_file () =
  let provisioning_file =
    Filename.get_temp_dir_name ()
    // "grafana" // "provisioning" // "provisioning.yml"
  in
  let* () = Process.run "mkdir" ["-p"; provisioning_file |> Filename.dirname] in
  let content =
    {|
apiVersion: 1

datasources:
  - name: Prometheus
    type: prometheus
    access: proxy
    url: http://prometheus:9090
    isDefault: true

providers:
  - name: 'default'
    orgId: 1
    folder: ''
    type: file
    disableDeletion: true
    options:
      path: /var/lib/grafana/dashboards
|}
  in
  with_open_out provisioning_file (fun oc ->
      Stdlib.seek_out oc 0 ;
      output_string oc content) ;
  Lwt.return provisioning_file

let shutdown _t = Process.run "docker" ["kill"; "grafana"]

let generate_password () = "saucisse"

let run () =
  let cmd = "docker" in
  let* () =
    Process.run "mkdir" ["-p"; Filename.get_temp_dir_name () // "grafana"]
  in
  let dashboard_directory =
    Filename.get_temp_dir_name () // "grafana" // "dashboards"
  in
  let* () =
    Process.run "mkdir" ["-p"; dashboard_directory |> Filename.dirname]
  in
  let* provisioning_file = provisioning_file () in
  (* We generate a password to use admin features. This is not completely
     secured but this should prevent easy attacks if the grafana port is opened. *)
  let password = generate_password () in
  Log.info "Grafana admin password: %s" password ;
  let args =
    [
      "run";
      "-d";
      "--rm";
      "--name";
      "grafana";
      "--network";
      "host";
      "-p";
      "3000:3000";
      "-e";
      "GF_AUTH_ANONYMOUS_ENABLED=true";
      "-e";
      "GF_AUTH_ANONYMOUS_ORG_ROLE=Viewer";
      "-e";
      Format.asprintf "GF_SECURITY_ADMIN_PASSWORD=%s" password;
      "-v";
      Format.asprintf
        "%s:/etc/grafana/provisioning"
        (Filename.dirname provisioning_file);
      "-v";
      Format.asprintf "%s:/var/lib/grafana/dashboards" dashboard_directory;
      "grafana/grafana";
    ]
  in
  let* status = Process.spawn cmd args |> Process.wait in
  let* () =
    match status with
    | WEXITED 0 -> Lwt.return_unit
    | _ ->
        (* For some reason the container is already alive, we restart it. *)
        let* () = shutdown () in
        Process.run cmd args
  in
  let rec wait_for_ready () =
    let process =
      Process.spawn
        "curl"
        [
          "-s";
          "-o";
          "/dev/null";
          "-w";
          "%{http_code}";
          "http://localhost:3000/api/health";
        ]
    in
    let* status = Process.wait process in
    match status with
    | Unix.WEXITED 0 ->
        let* status = Process.check_and_read_stdout process in
        if String.trim status = "200" then Lwt.return_unit
        else (
          Log.info
            "Grafana container is not ready, let's wait 2 seconds and check \
             again..." ;
          let* () = Lwt_unix.sleep 2. in
          wait_for_ready ())
    | _ ->
        Log.info
          "Grafana container is not ready, let's wait 2 seconds and check \
           again..." ;
        let* () = Lwt_unix.sleep 2. in
        wait_for_ready ()
  in
  let* () = wait_for_ready () in
  Lwt.return {provisioning_file; dashboard_directory; password}
