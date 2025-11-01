(*****************************************************************************)
(*                                                                           *)
(* SPDX-License-Identifier: MIT                                              *)
(*                                                                           *)
(*****************************************************************************)

open Tezt_wrapper

type t = {root : string; label : string}

let root t = t.root

let strip_prefix prefix s =
  let len = String.length prefix in
  if String.length s >= len && String.sub s 0 len = prefix then
    Some (String.sub s len (String.length s - len))
  else None

let normalize_relative_path path =
  match strip_prefix "./" path with Some rest -> rest | None -> path

let combine root path =
  if Filename.is_relative path then Filename.concat root path else path

let fail_lwt fmt =
  Printf.ksprintf
    (fun msg -> try Test.fail "%s" msg with exn -> Lwt.fail exn)
    fmt

let fail_not_executable label path =
  fail_lwt "Binary '%s' from source '%s' is not executable" path label

let binary_path t ~name =
  let path = combine t.root (normalize_relative_path name) in
  let* exists = Lwt_unix.file_exists path in
  if not exists then
    fail_lwt
      "Binary '%s' not found in source '%s' (looked under %s)"
      name t.label path
  else
    let* stats = Lwt_unix.stat path in
    if stats.Lwt_unix.st_perm land 0o111 = 0 then fail_not_executable t.label path
    else Lwt.return path

let resolve t ~name = combine t.root (normalize_relative_path name)

let binary_for_uses t uses =
  let raw = Uses.path uses in
  let relative = normalize_relative_path raw in
  Lwt.catch
    (fun () -> binary_path t ~name:relative)
    (fun _ ->
      let fallback = Filename.basename relative in
      binary_path t ~name:fallback)

let realpath path =
  try Unix.realpath path with Unix.Unix_error (_err, _, _) -> path

let of_local_dir ?(label = "local") dir =
  let root =
    let dir =
      if Filename.is_relative dir then Filename.concat project_root dir
      else dir
    in
    realpath dir
  in
  if Sys.file_exists root then (
    let stats = Unix.stat root in
    if stats.st_kind <> Unix.S_DIR then
      Test.fail "Binary source directory '%s' is not a directory" root ;
    {root; label})
  else
    Test.fail "Binary source directory '%s' does not exist" root

let resolve_with_fallback ~default ~binary_name ?binary_source ?binary_dir () =
  match (binary_source, binary_dir) with
  | (Some _, Some _) ->
      invalid_arg
        "binary_source and binary_dir are mutually exclusive overrides"
  | (Some source, None) -> resolve source ~name:binary_name
  | (None, Some dir) -> resolve (of_local_dir dir) ~name:binary_name
  | (None, None) -> default

let resolve_of_use ?binary_source ?binary_dir use =
  let default = Uses.path use in
  let binary_name =
    default |> normalize_relative_path |> Filename.basename
  in
  resolve_with_fallback
    ~default
    ~binary_name
    ?binary_source
    ?binary_dir
    ()

let cache_root () =
  match Sys.getenv_opt "TEZT_BINARY_CACHE" with
  | Some path -> path
  | None ->
      let home =
        match Sys.getenv_opt "HOME" with Some h -> h | None -> Sys.getcwd ()
      in
      Filename.concat (Filename.concat home ".cache") "tezt-binaries"

let rec ensure_dir path =
  if path = "" || path = "/" then ()
  else if Sys.file_exists path then ()
  else (
    let parent = Filename.dirname path in
    if parent <> path then ensure_dir parent ;
    Unix.mkdir path 0o755)

let with_temp_dir prefix f =
  let tmp = Temp.dir prefix in
  f tmp

let list_dir path =
  Sys.readdir path
  |> Array.to_list
  |> List.filter (fun name ->
         not (String.equal name "." || String.equal name ".."))

let discover_root path =
  match list_dir path with
  | [single] ->
      let candidate = Filename.concat path single in
      if Sys.file_exists candidate then
        let stats = Unix.stat candidate in
        if stats.Unix.st_kind = Unix.S_DIR then candidate else path
      else path
  | _ -> path

let is_directory path =
  Sys.file_exists path && Unix.(stat path).st_kind = Unix.S_DIR

let sha256sum file =
  let open Lwt.Syntax in
  let* output =
    Process.run_and_read_stdout "sh"
      [
        "-c";
        Printf.sprintf "sha256sum %s" (Filename.quote file);
      ]
  in
  match String.split_on_char ' ' (String.trim output) with
  | hash :: _ -> Lwt.return hash
  | [] ->
      fail_lwt
        "Failed to parse sha256sum output for %s"
        file

let download ~cache_key ~url ?checksum ?label () =
  let label = Option.value ~default:cache_key label in
  let root = cache_root () in
  ensure_dir root ;
  let target_dir = Filename.concat root cache_key in
  let* exists = Lwt_unix.file_exists target_dir in
  let* () =
    if exists then (
      let stats = Unix.stat target_dir in
      if stats.Unix.st_kind <> Unix.S_DIR then
        fail_lwt
          "Binary source cache entry '%s' exists but is not a directory (%s)"
          cache_key target_dir
      else Lwt.return_unit)
    else
      with_temp_dir ("binary-source-" ^ cache_key) @@ fun tmp_dir ->
      let archive = Filename.concat tmp_dir "archive" in
      let* () =
        Process.run "curl" ["-fsSL"; url; "-o"; archive]
      in
      let* () =
        match checksum with
        | None -> Lwt.return_unit
        | Some expected ->
            let* computed = sha256sum archive in
            if String.equal computed expected then Lwt.return_unit
            else
              Test.fail
                "Checksum mismatch for binary source '%s': expected %s got %s"
                label
                expected
                computed
      in
      let extracted = Filename.concat tmp_dir "extracted" in
      ensure_dir extracted ;
      let* () = Process.run "tar" ["-xf"; archive; "-C"; extracted] in
      let actual_root = discover_root extracted in
      ensure_dir target_dir ;
      let copy_source =
        if is_directory actual_root then Filename.concat actual_root "."
        else actual_root
      in
      let* () = Process.run "cp" ["-a"; copy_source; target_dir] in
      Lwt.return_unit
  in
  Lwt.return {root = target_dir; label}

let from_url ~cache_key ~url ?checksum ?label () =
  download ~cache_key ~url ?checksum ?label ()
