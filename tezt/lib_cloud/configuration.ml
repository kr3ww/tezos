(*****************************************************************************)
(*                                                                           *)
(* SPDX-License-Identifier: MIT                                              *)
(* SPDX-FileCopyrightText: 2024 Nomadic Labs <contact@nomadic-labs.com>      *)
(*                                                                           *)
(*****************************************************************************)

include Types

type vm = {
  machine_type : string;
  docker_image : Env.docker_image;
  max_run_duration : int option;
  binaries_path : string;
  os : Os.t;
}

type t = {name : string; vm : vm; workspace_name : string}

let gen_name =
  let cpt = ref (-1) in
  fun () ->
    incr cpt ;
    Format.asprintf "agent-%03d" !cpt

let gen_workspace_name =
  let cpt = ref (-1) in
  fun () ->
    incr cpt ;
    Format.asprintf "%s-%d" Env.tezt_cloud !cpt

let make ?workspace_name ?os ?binaries_path ?max_run_duration ?machine_type
    ?docker_image ?(name = gen_name ()) =
  let table = Hashtbl.create 11 in
  fun () ->
    let os = Option.value ~default:Os.default os in
    let docker_image = Option.value ~default:Env.docker_image docker_image in
    let machine_type = Option.value ~default:Env.machine_type machine_type in
    let default_binaries_path =
      match docker_image with
      | Env.Gcp _ -> Env.binaries_path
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
    let vm =
      {machine_type; docker_image; max_run_duration; binaries_path; os}
    in
    (* We want to generate workspace names as follows:

       - A workspace name defines a unique VM configuration

       - If no workspace name is provided, a new one is generated only
       if there is not yet a workspace name associated for this VM
       configuration. Otherwise the existing one will be used. *)
    match Hashtbl.find_opt table vm with
    | None ->
        let workspace_name =
          match workspace_name with
          | None -> gen_workspace_name ()
          | Some workspace_name ->
              if
                Hashtbl.to_seq_values table
                |> List.of_seq |> List.mem workspace_name
              then
                Test.fail
                  "There are two different VM configurations associated for \
                   the same workspace name '%s'."
                  workspace_name
              else workspace_name
        in
        Hashtbl.replace table vm workspace_name ;
        {name; vm; workspace_name}
    | Some workspace_name_found ->
        let workspace_name =
          Option.value ~default:workspace_name_found workspace_name
        in
        Hashtbl.replace table vm workspace_name ;
        {name; vm; workspace_name}
