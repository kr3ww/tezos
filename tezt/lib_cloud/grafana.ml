(*****************************************************************************)
(*                                                                           *)
(* SPDX-License-Identifier: MIT                                              *)
(* SPDX-FileCopyrightText: 2024 Nomadic Labs <contact@nomadic-labs.com>      *)
(*                                                                           *)
(*****************************************************************************)

include Tezt_tezos_tezt_performance_regression.Grafana

type t = {
  provisioning_directory : string;
  dashboard_directory : string;
  password : string;
  admin_api_key : string;
  configuration : config;
}

let provisioning_directory () =
  let provisioning_directory =
    Filename.get_temp_dir_name () // "grafana" // "provisioning"
  in
  let provisioning_file =
    provisioning_directory // "datasources" // "datasource.yml"
  in
  let* () = Process.run "mkdir" ["-p"; provisioning_file |> Filename.dirname] in
  let content =
    {|
apiVersion: 1

datasources:
  - name: Prometheus
    type: prometheus
    access: proxy
    url: http://localhost:9090
    isDefault: true
|}
  in
  with_open_out provisioning_file (fun oc ->
      Stdlib.seek_out oc 0 ;
      output_string oc content) ;
  Lwt.return provisioning_directory

let shutdown _t = Process.run "docker" ["kill"; "grafana"]

let generate_password () = "saucisse"

let generate_admin_api_key password =
  let cmd = "curl" in
  let args =
    [
      "-X";
      "POST";
      "-H";
      "Content-Type: application/json";
      "-d";
      "\n\
      \  {\n\
      \        \"name\": \"admin_api_key\",\n\
      \        \"role\": \"Admin\"\n\
      \      }";
      "-u";
      Format.asprintf "admin:%s" password;
      "http://localhost:3000/api/auth/keys";
    ]
  in
  let* output = Process.run_and_read_stdout cmd args in
  let json = JSON.parse ~origin:"Grafana.generate_admin_api_key" output in
  let key = JSON.(json |-> "key" |> as_string) in
  Lwt.return key

let configuration admin_api_key : config =
  {
    url = Uri.of_string "http://localhost:3000";
    api_token = Some admin_api_key;
    data_source = "Prometheus";
    timeout = 2.0;
  }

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
  let* provisioning_directory = provisioning_directory () in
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
      Format.asprintf "%s:/etc/grafana/provisioning" provisioning_directory;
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
  let* admin_api_key = generate_admin_api_key password in
  let configuration = configuration admin_api_key in
  let basenames = ["octez-basic"; "dal-basic"; "octez-compact"; "octez-full"] in
  let dashboard basename =
    {
      uid = "uid-test";
      title = "dashboard-test";
      description = "Here is the description";
      panels = [];
      templates = [];
      file =
        Some
          (Format.asprintf
             "./tezt/lib_cloud/grafana/dashboards/%s.json"
             basename);
    }
  in
  let rec loop = function
    | [] -> Lwt.return_unit
    | name :: l ->
        let* () = update_dashboard configuration (dashboard name) in
        loop l
  in
  let* () = loop basenames in
  Lwt.return
    {
      provisioning_directory;
      dashboard_directory;
      password;
      admin_api_key;
      configuration;
    }
