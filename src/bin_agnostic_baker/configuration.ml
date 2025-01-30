(*****************************************************************************)
(*                                                                           *)
(* SPDX-License-Identifier: MIT                                              *)
(* Copyright (c) 2025 TriliTech <contact@trili.tech>                         *)
(*                                                                           *)
(*****************************************************************************)

module StringMap = Map.Make (String)

let default_config_file = "agnostic_baker.json"

let encoding =
  let open Data_encoding in
  def "configuration"
  @@ conv
       StringMap.bindings
       (fun lst ->
         List.fold_left
           (fun acc (name, arguments) -> StringMap.add name arguments acc)
           StringMap.empty
           lst)
       (list (obj2 (req "protocol" string) (req "arguments" (list string))))

let write_config config_file new_config =
  Lwt_utils_unix.Json.write_file
    config_file
    (Json.construct encoding new_config)

(** [get_file ~config_dir] returns the configuration file which will be used by
    the agnostic baker, given the directory location [~config_dir]. If the file
    does not already exist, one is created. *)
let get_file ~config_dir =
  let open Lwt_result_syntax in
  if Sys.is_directory config_dir then
    let config_file = Filename.Infix.(config_dir // default_config_file) in
    let* () =
      if Sys.file_exists config_file then
        let*! () = Agnostic_baker_events.(emit use_config_file) config_file in
        return_unit
      else
        let*! () =
          Agnostic_baker_events.(emit create_config_file) config_file
        in
        write_config config_file StringMap.empty
    in
    return config_file
  else tzfail (Agnostic_baker_errors.Invalid_config_dir config_dir)

let get_args ~protocol ~config_dir =
  let open Lwt_result_syntax in
  let* config_file = get_file ~config_dir in
  let*! config_string = Lwt_utils_unix.read_file config_file in
  match Json.from_string config_string with
  | Ok json -> (
      let config = Json.destruct encoding json in
      match StringMap.find_opt protocol config with
      | Some arguments ->
          let*! () =
            Agnostic_baker_events.(emit use_existing_protocol_entry)
              (config_file, protocol, String.concat " " arguments)
          in
          return_some arguments
      | None ->
          let*! () =
            Agnostic_baker_events.(emit missing_protocol_config)
              (protocol, config_file)
          in
          return_none)
  | Error err ->
      let*! () =
        Agnostic_baker_events.(emit cannot_decode_config_file) (config_file, err)
      in
      return_none

let update ~protocol ~baker_args ~config_dir =
  let open Lwt_result_syntax in
  let* config_file = get_file ~config_dir in
  let*! config_string = Lwt_utils_unix.read_file config_dir in
  match Json.from_string config_string with
  | Ok json ->
      let config = Json.destruct encoding json in
      let*! () =
        Agnostic_baker_events.(emit update_protocol_entry)
          (config_file, protocol, String.concat " " baker_args)
      in
      write_config config_file (StringMap.add protocol baker_args config)
  | Error err ->
      let*! () =
        Agnostic_baker_events.(emit cannot_decode_config_file) (config_file, err)
      in
      return_unit
