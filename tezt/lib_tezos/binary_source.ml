(*****************************************************************************)
(*                                                                           *)
(* SPDX-License-Identifier: MIT                                              *)
(* SPDX-FileCopyrightText: 2025-2026 Nomadic Labs <contact@nomadic-labs.com> *)
(*                                                                           *)
(*****************************************************************************)

open Tezt_wrapper
open Base

type t = {root : string; label : string}

let label t = t.label

let root t = t.root

let of_local_dir ?(label = "local") dir =
  let dir =
    if Filename.is_relative dir then Filename.concat project_root dir else dir
  in
  if not (Sys.file_exists dir && Sys.is_directory dir) then
    Test.fail "Binary source directory '%s' is not a directory" dir ;
  {root = Unix.realpath dir; label}

let realpath_opt path =
  try Some (Unix.realpath path) with Unix.Unix_error _ -> None

let path t uses =
  let name = Uses.basename uses in
  let path = Filename.concat t.root name in
  (match Unix.access path [X_OK] with
  | () when Sys.is_directory path ->
      Test.fail
        "Executable '%s' of binary source '%s' is a directory: %s"
        name
        t.label
        path
  | () -> ()
  | exception Unix.Unix_error (error, _, _) ->
      Test.fail
        "Executable '%s' of binary source '%s' is not usable (%s): %s"
        name
        t.label
        path
        (Unix.error_message error)) ;
  (* A source can point at the build tree, e.g. [of_local_dir project_root].
     The test then does depend on the locally built executable: record the
     use, so that [~uses] and test selection stay accurate. *)
  if realpath_opt path = realpath_opt (Filename.concat project_root name) then
    ignore (Uses.path uses : string) ;
  path

let check_overrides ?path ?binary_source () =
  match (path, binary_source) with
  | Some _, Some _ -> invalid_arg "~path and ~binary_source both given"
  | _ -> ()

let resolve ?path:explicit_path ?binary_source uses =
  check_overrides ?path:explicit_path ?binary_source () ;
  match (explicit_path, binary_source) with
  | Some explicit_path, _ -> explicit_path
  | None, Some source -> path source uses
  | None, None -> Uses.path uses

let cache_root () =
  match Sys.getenv_opt "TEZT_BINARY_CACHE" with
  | Some dir -> dir
  | None ->
      let home =
        match Sys.getenv_opt "HOME" with
        | Some home -> home
        | None ->
            Test.fail "Binary_source: neither TEZT_BINARY_CACHE nor HOME set"
      in
      Filename.concat (Filename.concat home ".cache") "tezt-binaries"

(* Name of the file, inside a cache entry, holding the SHA-256 of the archive
   the entry was unpacked from. Written before the entry is published, so its
   absence means the entry was not created by [from_url]. *)
let checksum_file = ".tezt-binary-source.sha256"

(* Name of the file, inside a cache entry, holding the URL the archive was
   downloaded from. Written with [checksum_file]. *)
let url_file = ".tezt-binary-source.url"

let rec mkdir_p dir =
  if not (Sys.file_exists dir) then (
    mkdir_p (Filename.dirname dir) ;
    (* Another process may create [dir] concurrently. *)
    try Unix.mkdir dir 0o755 with Unix.Unix_error (EEXIST, _, _) -> ())

let sha256 file =
  let module SHA256 = Tezos_crypto.Hacl.Hash.SHA256 in
  let state = SHA256.init () in
  let chunk = Bytes.create 1_048_576 in
  In_channel.with_open_bin file (fun channel ->
      let rec loop () =
        match In_channel.input channel chunk 0 (Bytes.length chunk) with
        | 0 -> ()
        | length ->
            SHA256.update state (Bytes.sub chunk 0 length) ;
            loop ()
      in
      loop ()) ;
  Hex.show (Hex.of_bytes (SHA256.finish state))

let is_sha256 digest =
  String.length digest = 64
  && String.for_all
       (function '0' .. '9' | 'a' .. 'f' -> true | _ -> false)
       digest

let check_entry ~label ~checksum ~url entry =
  (* [Sys.is_directory] raises on a dangling symbolic link. *)
  if not (try Sys.is_directory entry with Sys_error _ -> false) then
    Test.fail "Binary source cache entry '%s' is not a directory" entry ;
  let marker = Filename.concat entry checksum_file in
  if not (Sys.file_exists marker) then
    Test.fail
      "Binary source cache entry '%s' has no %s: it was not created by \
       Binary_source.from_url. Remove it."
      entry
      checksum_file ;
  let recorded = String.trim (read_file marker) in
  match checksum with
  | Some expected ->
      if not (String.equal expected recorded) then
        Test.fail
          "Checksum mismatch for binary source '%s': expected %s, cache entry \
           %s was unpacked from an archive with checksum %s"
          label
          expected
          entry
          recorded
  | None ->
      (* Without a checksum, detect a [cache_key] reused for another URL. *)
      let url_marker = Filename.concat entry url_file in
      let recorded_url =
        if Sys.file_exists url_marker then Some (read_file url_marker) else None
      in
      if recorded_url <> Some url then
        Test.fail
          "URL mismatch for binary source '%s': expected %s, cache entry %s \
           was unpacked from %s. Use another cache_key or remove the entry."
          label
          url
          entry
          (Option.value recorded_url ~default:"an unknown URL")

(* The single top-level directory of an extracted archive, if any. *)
let content_root extracted =
  match Sys.readdir extracted with
  | [|single|] when Sys.is_directory (Filename.concat extracted single) ->
      Filename.concat extracted single
  | _ -> extracted

(* Staging directories are named [.<cache_key>.staging.<random>]. *)
let staging_prefix cache_key = sf ".%s.staging." cache_key

(* Downloads and extractions keep modifying their staging directory, so one
   that has not been modified for this long (in seconds) was left behind by a
   killed process, whatever the machine or PID namespace of this process. *)
let stale_staging_age = 86_400.

(* Create a staging directory with a fresh name, so that it cannot be shared
   with another process, even in another PID namespace. *)
let rec make_staging ~cache_dir ~cache_key ?(attempts = 10) random =
  let name =
    sf
      "%s%016Lx"
      (staging_prefix cache_key)
      (Random.State.int64 random Int64.max_int)
  in
  let dir = Filename.concat cache_dir name in
  match Unix.mkdir dir 0o755 with
  | () -> dir
  | exception Unix.Unix_error (EEXIST, _, _) when attempts > 1 ->
      make_staging ~cache_dir ~cache_key ~attempts:(attempts - 1) random
  | exception Unix.Unix_error (error, _, _) ->
      Test.fail
        "Cannot create a staging directory in %s: %s"
        cache_dir
        (Unix.error_message error)

(* Latest modification time of [dir] and of its direct children. *)
let last_modification dir =
  Array.fold_left
    (fun latest name ->
      Float.max latest (Unix.lstat (Filename.concat dir name)).st_mtime)
    (Unix.lstat dir).st_mtime
    (Sys.readdir dir)

let is_stale ~now dir =
  match last_modification dir with
  | latest -> now -. latest > stale_staging_age
  | exception (Unix.Unix_error _ | Sys_error _) ->
      (* Removed concurrently: nothing to do. *)
      false

let remove_stale_staging ~cache_dir ~cache_key =
  let prefix = staging_prefix cache_key in
  let now = Unix.gettimeofday () in
  Sys.readdir cache_dir |> Array.to_list
  |> List.filter (fun name ->
         String.starts_with ~prefix name
         && is_stale ~now (Filename.concat cache_dir name))
  |> Lwt_list.iter_s (fun name ->
         Process.run "rm" ["-rf"; Filename.concat cache_dir name])

(* Download [url] into [archive] and return its checksum. *)
let fetch ~label ~checksum ~url archive =
  Log.info "Downloading binary source '%s' from %s" label url ;
  let* () =
    Process.run
      "curl"
      [
        "--fail";
        "--silent";
        "--show-error";
        "--location";
        "--output";
        archive;
        url;
      ]
  in
  let digest = sha256 archive in
  (match checksum with
  | Some expected when not (String.equal expected digest) ->
      Test.fail
        "Checksum mismatch for binary source '%s' downloaded from %s: expected \
         %s, got %s"
        label
        url
        expected
        digest
  | _ -> ()) ;
  return digest

(* Unpack [archive] into [extracted] and publish the result as [entry]. *)
let unpack ~digest ~url ~archive ~extracted entry =
  Unix.mkdir extracted 0o755 ;
  let* () = Process.run "tar" ["-xf"; archive; "-C"; extracted] in
  let content = content_root extracted in
  write_file (Filename.concat content url_file) ~contents:url ;
  write_file (Filename.concat content checksum_file) ~contents:digest ;
  (match Unix.rename content entry with
  | () -> ()
  | exception Unix.Unix_error ((EEXIST | ENOTEMPTY), _, _) ->
      (* Another process published the entry first. *)
      ()
  | exception Unix.Unix_error (error, _, _) ->
      Test.fail
        "Cannot publish binary source cache entry %s: %s"
        entry
        (Unix.error_message error)) ;
  unit

(* Download and unpack into a staging directory next to [entry], then rename
   the unpacked tree to [entry]. [rename] is atomic on a single file system:
   other processes see either no entry or a complete one. *)
let download ~label ~checksum ~url ~cache_dir ~cache_key entry =
  let staging =
    make_staging ~cache_dir ~cache_key (Random.State.make_self_init ())
  in
  Lwt.finalize
    (fun () ->
      let archive = Filename.concat staging "archive" in
      let* digest = fetch ~label ~checksum ~url archive in
      unpack
        ~digest
        ~url
        ~archive
        ~extracted:(Filename.concat staging "extracted")
        entry)
    (fun () -> Process.run "rm" ["-rf"; staging])

let from_url ?checksum ?label ?cache_dir ~cache_key ~url () =
  let valid_cache_key =
    cache_key <> ""
    && cache_key.[0] <> '.'
    && String.for_all
         (function
           | 'a' .. 'z' | 'A' .. 'Z' | '0' .. '9' | '.' | '_' | '-' -> true
           | _ -> false)
         cache_key
  in
  if not valid_cache_key then
    invalid_arg (sf "Binary_source.from_url: invalid cache_key %S" cache_key) ;
  let checksum = Option.map String.lowercase_ascii checksum in
  (match checksum with
  | Some checksum when not (is_sha256 checksum) ->
      invalid_arg
        (sf "Binary_source.from_url: invalid SHA-256 checksum %S" checksum)
  | _ -> ()) ;
  let label = Option.value label ~default:cache_key in
  let cache_dir = Option.value cache_dir ~default:(cache_root ()) in
  mkdir_p cache_dir ;
  let* () = remove_stale_staging ~cache_dir ~cache_key in
  let entry = Filename.concat cache_dir cache_key in
  let* () =
    (* [lstat], unlike [Sys.file_exists], does not follow symbolic links: a
       dangling link is an existing entry, rejected by [check_entry]. *)
    match Unix.lstat entry with
    | _ -> unit
    | exception Unix.Unix_error (ENOENT, _, _) ->
        download ~label ~checksum ~url ~cache_dir ~cache_key entry
  in
  check_entry ~label ~checksum ~url entry ;
  return {root = Unix.realpath entry; label}
