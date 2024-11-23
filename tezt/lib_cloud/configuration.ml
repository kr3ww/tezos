(*****************************************************************************)
(*                                                                           *)
(* SPDX-License-Identifier: MIT                                              *)
(* SPDX-FileCopyrightText: 2024 Nomadic Labs <contact@nomadic-labs.com>      *)
(*                                                                           *)
(*****************************************************************************)

(** This configuration contains local information. It includes data
    that falls into one of the following categories:

    - Common data shared across all scenarios run with tezt-cloud.
    - Sensitive data that should not be shared publicly, such as secrets.
*)

type t = {tezt_cloud : string}

let encoding =
  let open Data_encoding in
  conv
    (fun {tezt_cloud} -> tezt_cloud)
    (fun tezt_cloud -> {tezt_cloud})
    (obj1 (req "tezt_cloud" string))

let config_dir =
  match Sys.getenv_opt "XDG_CONFIG_HOME" with
  | None -> Option.value Cli.config_dir ~default:Path.config_dir
  | Some home -> home

let config_filename = config_dir // "tezt-cloud.yaml"

let filename = config_filename

let make ~tezt_cloud () = {tezt_cloud}

let load () =
  match Cli.tezt_cloud with
  | Some tezt_cloud -> {tezt_cloud}
  | None -> (
      match Sys.getenv_opt "TEZT_CLOUD" with
      | Some tezt_cloud -> {tezt_cloud}
      | None ->
          Log.info "Reading the configuration file..." ;
          if Sys.file_exists config_filename then
            let content = read_file config_filename in
            match Yaml.of_string content with
            | Error (`Msg message) ->
                Test.fail
                  "Content of configuration file '%s' is invalid:@.  %s"
                  message
                  config_filename
            | Ok json -> (
                try Data_encoding.Json.destruct encoding json
                with _ ->
                  Test.fail
                    "Decoding failed while reading content of configuration \
                     file '%s'. Please fix it."
                    config_filename)
          else
            Test.fail
              "Unknown configuration file '%s'. Please check the configuration \
               directory or run the 'config init' job to create a \
               configuration file"
              config_filename)

let save configuration =
  (* We can assume a configuration produces always a valid YAML. *)
  let content = Data_encoding.Json.construct encoding configuration in
  let* () = Process.run "mkdir" [config_dir] in
  write_file config_filename ~contents:(Yaml.to_string_exn content) ;
  Lwt.return_unit
