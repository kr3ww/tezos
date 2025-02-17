(*****************************************************************************)
(*                                                                           *)
(* SPDX-License-Identifier: MIT                                              *)
(* SPDX-FileCopyrightText: 2025 Nomadic Labs <contact@nomadic-labs.com>      *)
(*                                                                           *)
(*****************************************************************************)

module Os = struct
  type t = Cos | Debian

  let default = Cos

  let of_string_exn = function
    | "cos" -> Cos
    | "debian" -> Debian
    | _ -> invalid_arg "Os.of_string"

  let of_string_opt str =
    try of_string_exn str |> Option.some with Invalid_argument _ -> None

  let to_string = function Cos -> "cos" | Debian -> "debian"

  let typ = Clap.typ ~name:"os" ~dummy:Cos ~parse:of_string_opt ~show:to_string

  let encoding =
    let open Data_encoding in
    conv to_string of_string_exn string
end

module Agent_configuration = struct
  type docker_image =
    | Gcp of {alias : string}
    | Octez_release of {tag : string}

  type provisioning =
    | Terraform of {
        machine_type : string;
        max_run_duration : int option;
        os : Os.t;
      }
    | Ssh of {address : string}

  let provisioning_encoding =
    let open Data_encoding in
    union
      [
        case
          ~title:"terraform"
          Json_only
          Data_encoding.(
            obj3
              (req "machine_type" string)
              (req "max_run_duration" (option int31))
              (req "os" Os.encoding))
          (function
            | Terraform {machine_type; max_run_duration; os} ->
                Some (machine_type, max_run_duration, os)
            | _ -> None)
          (fun (machine_type, max_run_duration, os) ->
            Terraform {machine_type; max_run_duration; os});
        case
          ~title:"ssh"
          Json_only
          Data_encoding.(obj1 (req "ssh" string))
          (function Ssh {address} -> Some address | _ -> None)
          (fun address -> Ssh {address});
      ]

  type vm = {
    provisioning : provisioning;
    docker_image : docker_image;
    binaries_path : string;
  }

  type t = {name : string; vm : vm}

  let docker_image_encoding =
    let open Data_encoding in
    union
      [
        case
          ~title:"gcp"
          Json_only
          Data_encoding.(obj1 (req "gcp" string))
          (function Gcp {alias} -> Some alias | _ -> None)
          (fun alias -> Gcp {alias});
        case
          ~title:"octez_release"
          Json_only
          Data_encoding.(obj1 (req "octez" string))
          (function Octez_release {tag} -> Some tag | _ -> None)
          (fun tag -> Octez_release {tag});
      ]

  let encoding =
    let open Data_encoding in
    conv
      (fun {name; vm = {binaries_path; docker_image; provisioning}} ->
        (name, provisioning, binaries_path, docker_image))
      (fun (name, provisioning, binaries_path, docker_image) ->
        {name; vm = {binaries_path; provisioning; docker_image}})
      (obj4
         (req "name" string)
         (req "provisioning" provisioning_encoding)
         (req "binaries_path" string)
         (req "docker_image" docker_image_encoding))

  let default_gcp_machine_type = "n1-standard-2"

  let default_docker_image ~tezt_cloud = Gcp {alias = tezt_cloud}

  let default_max_run_duration = Some 7200

  let default_gcp_binaries_path =
    Filename.get_temp_dir_name () // "tezt-runners"

  let make ~binaries_path ~provisioning ~docker_image ~name () =
    let binaries_path =
      match docker_image with
      | Gcp _ -> binaries_path
      | Octez_release _ -> "/usr/local/bin"
    in
    {name; vm = {provisioning; docker_image; binaries_path}}
end
