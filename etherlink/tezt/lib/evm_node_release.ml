(*****************************************************************************)
(*                                                                           *)
(* SPDX-License-Identifier: MIT                                              *)
(* SPDX-FileCopyrightText: 2026 Nomadic Labs <contact@nomadic-labs.com>      *)
(*                                                                           *)
(*****************************************************************************)

type t = Dev | Release of string

let supported_releases = ["0.65"; "0.64"; "0.63"]

let all = Dev :: List.map (fun version -> Release version) supported_releases

let to_string = function Dev -> "dev" | Release version -> version

let to_tag = function
  | Dev -> "dev"
  | Release version -> "v" ^ String.map (function '.' -> '_' | c -> c) version

(* [tezos/tezos] on gitlab.com. The static binaries built for each
   [octez-evm-node-vX.Y] tag are uploaded to the generic package registry of
   that project by [scripts/ci/create_gitlab_octez_evm_node_release.sh].
   They are publicly readable, so no token is needed. *)
let project_id = "3836952"

let package_url ~version ~arch =
  sf
    "https://gitlab.com/api/v4/projects/%s/packages/generic/octez-evm-node-%s/%s/linux-%s-octez-evm-node"
    project_id
    version
    version
    arch

let cache_dir () =
  match Sys.getenv_opt "ETHERLINK_RELEASED_BINARIES_DIR" with
  | Some dir -> dir
  | None ->
      let base =
        match Sys.getenv_opt "XDG_CACHE_HOME" with
        | Some dir -> dir
        | None -> (
            match Sys.getenv_opt "HOME" with
            | Some home -> Filename.concat home ".cache"
            | None -> Filename.get_temp_dir_name ())
      in
      Filename.concat base "etherlink-released-binaries"

let arch () =
  let* machine = Process.run_and_read_stdout "uname" ["-m"] in
  match String.trim machine with
  | "x86_64" | "amd64" -> return "x86_64"
  | "aarch64" | "arm64" -> return "arm64"
  | machine ->
      Test.fail
        "No released octez-evm-node binary for architecture %s: releases only \
         publish linux x86_64 and arm64."
        machine

(* [.] is the only regexp-significant character a version can contain. *)
let escape_dots version = String.concat "\\." (String.split_on_char '.' version)

(* A truncated download, or a cache entry left behind by a previous
   version of [supported_releases], would otherwise be run as if it were
   the version under test. *)
let check_version ~version path =
  let* output = Process.run_and_read_stdout path ["--version"] in
  if output =~ rex (sf "octez-evm-node %s " (escape_dots version)) then unit
  else
    Test.fail
      "%s should be octez-evm-node %s but reports: %s"
      path
      version
      (String.trim output)

let download ~version ~dest =
  let* arch = arch () in
  let url = package_url ~version ~arch in
  let* () = Process.run "mkdir" ["-p"; Filename.dirname dest] in
  (* Download to a process-unique file and rename it into place, so that
     Tezt workers running in parallel cannot observe a partial binary. *)
  let tmp = sf "%s.tmp.%d" dest (Unix.getpid ()) in
  Log.info "Fetching octez-evm-node %s from %s" version url ;
  let* () =
    Process.run
      "curl"
      [
        "--fail";
        "--silent";
        "--show-error";
        "--location";
        "--retry";
        "3";
        "--max-time";
        "600";
        "--output";
        tmp;
        url;
      ]
  in
  let* () = Process.run "chmod" ["+x"; tmp] in
  let* () = check_version ~version tmp in
  Sys.rename tmp dest ;
  unit

let path = function
  | Dev -> return (Uses.path Constant.octez_evm_node)
  | Release version ->
      let dest =
        Filename.concat (cache_dir ()) (sf "octez-evm-node-%s" version)
      in
      let* () =
        if Sys.file_exists dest then unit else download ~version ~dest
      in
      (* Also checked for a cache hit: the cache outlives a checkout. *)
      let* () = check_version ~version dest in
      return dest
