(*****************************************************************************)
(*                                                                           *)
(* SPDX-License-Identifier: MIT                                              *)
(* SPDX-FileCopyrightText: 2026 Nomadic Labs <contact@nomadic-labs.com>      *)
(*                                                                           *)
(*****************************************************************************)

(* Testing
   -------
   Component:    Tezt / Binary_source
   Invocation:   dune exec tezt/tests/main.exe -- --file binary_source_test.ml
   Subject:      Run executables from a directory other than the build tree,
                 and from a cached archive downloaded with [from_url].
*)

let team = Tag.layer1

let tags = [team; "binary_source"]

(* Run [f] and check that it fails with an error matching [sub] (a regular
   expression, here always a plain string). *)
let expect_failure ~__LOC__ ~sub f =
  let* error =
    Lwt.catch
      (fun () ->
        let* _ = f () in
        return None)
      (fun exn -> return (Some (Printexc.to_string exn)))
  in
  match error with
  | None -> Test.fail ~__LOC__ "Expected a failure mentioning %S" sub
  | Some error ->
      if not (error =~ rex sub) then
        Test.fail ~__LOC__ "Expected a failure mentioning %S, got: %s" sub error ;
      unit

let write_executable path ~contents =
  write_file path ~contents ;
  Unix.chmod path 0o755

(* An executable which appends its first argument to [log], then runs
   [target] with all its arguments. *)
let write_logging_wrapper path ~log ~target =
  write_executable
    path
    ~contents:
      (sf
         "#!/bin/sh\necho \"$1\" >> %s\nexec %s \"$@\"\n"
         (Filename.quote log)
         (Filename.quote target))

let logged_subcommands log =
  if Sys.file_exists log then
    read_file log |> String.split_on_char '\n'
    |> List.filter (fun line -> line <> "")
  else []

let check_path ~__LOC__ actual source name =
  Check.(
    (actual = Binary_source.root source // name)
      string
      ~__LOC__
      ~error_msg:"Expected executable %R, got %L")

(* Every process of a node started with [~binary_source] runs the executable
   of that source: here, a wrapper around the locally built node which logs
   its subcommand. *)
let test_node_from_local_dir () =
  Test.register
    ~__FILE__
    ~title:"Binary_source: run a node from another directory"
    ~tags
    ~uses_client:false
    ~uses_admin_client:false
  @@ fun () ->
  let built_node = project_root // Uses.path Constant.octez_node in
  let dir = Temp.dir "local-source" in
  let log = dir // "log" in
  write_logging_wrapper (dir // "octez-node") ~log ~target:built_node ;
  let source = Binary_source.of_local_dir ~label:"wrapper" dir in
  let* node = Node.init ~binary_source:source [] in
  check_path ~__LOC__ (Node.path node) source "octez-node" ;
  let subcommands = logged_subcommands log in
  Fun.flip List.iter ["identity"; "config"; "run"] (fun subcommand ->
      Check.list_mem
        Check.string
        subcommand
        subcommands
        ~__LOC__
        ~error_msg:"Expected %L to be run from the binary source, got %R") ;
  Node.terminate node

(* A client created with [~binary_source] runs the executables of that source,
   and [~admin_path] overrides the source for the admin client only. *)
let test_client_from_local_dir () =
  Test.register
    ~__FILE__
    ~title:"Binary_source: run a client from another directory"
    ~tags
    ~uses_node:false
    ~uses_client:false
    ~uses_admin_client:false
  @@ fun () ->
  let dir = Temp.dir "client-source" in
  write_executable
    (dir // "octez-client")
    ~contents:"#!/bin/sh\necho fake-client\n" ;
  let source = Binary_source.of_local_dir ~label:"fake-client" dir in
  let* () =
    expect_failure ~__LOC__ ~sub:"octez-admin-client" @@ fun () ->
    return (Client.create ~binary_source:source ())
  in
  let client = Client.create ~binary_source:source ~admin_path:"true" () in
  let* output =
    Client.spawn_command client ["--version"] |> Process.check_and_read_stdout
  in
  Check.(
    (String.trim output = "fake-client")
      string
      ~__LOC__
      ~error_msg:"Expected the client of the binary source to print %R, got %L") ;
  unit

(* Another use of the locally built node, with a tag that tests do not
   declare. Since [./octez-node] is already known with tag ["node"], this does
   not change the runtime dependencies of any test. *)
let undeclared_octez_node =
  Uses.make ~tag:"binary_source_undeclared" ~path:"./octez-node" ()

(* A source pointing at the build tree yields the locally built executables:
   their use is recorded, so it must be declared. *)
let test_build_tree_source_records_uses () =
  Test.register
    ~__FILE__
    ~title:"Binary_source: a source in the build tree records uses"
    ~tags
    ~uses_client:false
    ~uses_admin_client:false
  @@ fun () ->
  let build_tree =
    Binary_source.of_local_dir ~label:"build tree" project_root
  in
  (* Declared (default [~uses_node]): recorded, which also consumes the
     declared use of the node. *)
  let node = Node.create ~binary_source:build_tree [] in
  check_path ~__LOC__ (Node.path node) build_tree "octez-node" ;
  (* Not declared: recording it fails the test. *)
  expect_failure ~__LOC__ ~sub:"not allowed to use" @@ fun () ->
  return (Binary_source.path build_tree undeclared_octez_node)

(* Client.init_with_node starts its node and creates its client from the
   binary source. *)
let test_init_with_node_from_local_dir () =
  Test.register
    ~__FILE__
    ~title:"Binary_source: Client.init_with_node from another directory"
    ~tags
    ~uses_client:false
    ~uses_admin_client:false
  @@ fun () ->
  let built_node = project_root // Uses.path Constant.octez_node in
  let dir = Temp.dir "init-source" in
  let log = dir // "log" in
  write_logging_wrapper (dir // "octez-node") ~log ~target:built_node ;
  write_executable
    (dir // "octez-client")
    ~contents:"#!/bin/sh\necho fake-client\n" ;
  write_executable (dir // "octez-admin-client") ~contents:"#!/bin/sh\n" ;
  let source = Binary_source.of_local_dir ~label:"init" dir in
  let* () =
    expect_failure ~__LOC__ ~sub:"both given" @@ fun () ->
    Client.init_with_node ~binary_source:source ~path:"octez-client" `Client ()
  in
  Check.(
    (logged_subcommands log = [])
      (list string)
      ~__LOC__
      ~error_msg:"Expected no node to be started, got %L") ;
  let* node, client = Client.init_with_node ~binary_source:source `Client () in
  check_path ~__LOC__ (Node.path node) source "octez-node" ;
  Check.list_mem
    Check.string
    "run"
    (logged_subcommands log)
    ~__LOC__
    ~error_msg:"Expected %L to be run from the binary source, got %R" ;
  let* output =
    Client.spawn_command client ["--version"] |> Process.check_and_read_stdout
  in
  Check.(
    (String.trim output = "fake-client")
      string
      ~__LOC__
      ~error_msg:"Expected the client of the binary source to print %R, got %L") ;
  Node.terminate node

let sha256 = Binary_source.sha256

(* A [.tar.gz] with a single top-level directory containing a fake
   [octez-node] which prints [version]. *)
let make_archive ~name ~version =
  let dir = Temp.dir ("bundle-" ^ name) in
  let top = dir // ("octez-" ^ name) in
  Unix.mkdir top 0o755 ;
  write_executable
    (top // "octez-node")
    ~contents:(sf "#!/bin/sh\necho %s\n" version) ;
  let archive = Temp.file ("bundle-" ^ name ^ ".tar.gz") in
  let* () =
    Process.run "tar" ["-czf"; archive; "-C"; dir; Filename.basename top]
  in
  return (archive, sha256 archive)

let run_version source =
  let* output =
    Process.run_and_read_stdout
      (Binary_source.path source Constant.octez_node)
      []
  in
  return (String.trim output)

let check_version ~__LOC__ source expected =
  let* version = run_version source in
  Check.((version = expected) string ~__LOC__ ~error_msg:"Expected %R, got %L") ;
  unit

let check_cache_entries ~__LOC__ cache_dir expected =
  Check.(
    (List.sort compare (Array.to_list (Sys.readdir cache_dir)) = expected)
      (list string)
      ~__LOC__
      ~error_msg:"Expected cache entries %R, got %L")

let check_same_root ~__LOC__ source1 source2 =
  Check.(
    (Binary_source.root source1 = Binary_source.root source2)
      string
      ~__LOC__
      ~error_msg:"Expected root %R, got %L")

type archive = {file : string; checksum : string; version : string}

let from_url ~cache_dir ?(checksum = true) ~cache_key archive =
  Binary_source.from_url
    ?checksum:(if checksum then Some archive.checksum else None)
    ~cache_dir
    ~cache_key
    ~url:("file://" ^ archive.file)
    ()

let check_download_and_reuse ~cache_dir archive =
  Log.info "Download and unpack." ;
  let* source = from_url ~cache_dir ~cache_key:"fake" archive in
  Check.(
    (Binary_source.root source = Unix.realpath (cache_dir // "fake"))
      string
      ~__LOC__
      ~error_msg:"Expected root %R, got %L") ;
  let* () = check_version ~__LOC__ source archive.version in
  Log.info "Wrappers use the executables of the source." ;
  let node = Node.create ~binary_source:source [] in
  check_path ~__LOC__ (Node.path node) source "octez-node" ;
  Log.info "Reuse the cache entry without downloading." ;
  let archive_copy = Temp.file "archive-copy.tar.gz" in
  let* () = Process.run "cp" [archive.file; archive_copy] in
  Sys.remove archive.file ;
  let* again = from_url ~cache_dir ~cache_key:"fake" archive in
  check_same_root ~__LOC__ again source ;
  let* () = Process.run "mv" [archive_copy; archive.file] in
  return source

let check_checksum_mismatches ~cache_dir archive other_archive =
  Log.info "Reject a cache entry unpacked from another archive." ;
  let* () =
    expect_failure ~__LOC__ ~sub:"Checksum mismatch" @@ fun () ->
    from_url ~cache_dir ~cache_key:"fake" other_archive
  in
  Log.info "Reject a download with the wrong checksum, leaving nothing behind." ;
  let* () =
    expect_failure ~__LOC__ ~sub:"Checksum mismatch" @@ fun () ->
    from_url
      ~cache_dir
      ~cache_key:"bad"
      {archive with file = other_archive.file}
  in
  check_cache_entries ~__LOC__ cache_dir ["fake"] ;
  unit

let check_url_mismatches ~cache_dir archive other_archive =
  Log.info "Without a checksum, reject a cache entry from another URL." ;
  let* () =
    expect_failure ~__LOC__ ~sub:"URL mismatch" @@ fun () ->
    from_url ~cache_dir ~checksum:false ~cache_key:"fake" other_archive
  in
  Log.info "With a checksum, accept a cache entry from another URL (mirror)." ;
  let mirror = Temp.file "mirror.tar.gz" in
  let* () = Process.run "cp" [archive.file; mirror] in
  let* reused = from_url ~cache_dir ~cache_key:"fake" archive in
  let* mirrored =
    from_url ~cache_dir ~cache_key:"fake" {archive with file = mirror}
  in
  check_same_root ~__LOC__ mirrored reused ;
  unit

let check_concurrent_downloads ~cache_dir archive =
  Log.info "Concurrent downloads of the same entry both succeed." ;
  let* first, second =
    Lwt.both
      (from_url ~cache_dir ~cache_key:"concurrent" archive)
      (from_url ~cache_dir ~cache_key:"concurrent" archive)
  in
  let* () = check_version ~__LOC__ first archive.version in
  check_same_root ~__LOC__ first second ;
  check_cache_entries ~__LOC__ cache_dir ["concurrent"; "fake"] ;
  unit

(* A staging directory last modified [age] seconds ago, with a file last
   modified [file_age] seconds ago (default: [age]). *)
let make_staging ~cache_dir ~age ?(file_age = age) name =
  let dir = cache_dir // name in
  Unix.mkdir dir 0o755 ;
  write_file (dir // "archive") ~contents:"partial" ;
  let ago age = Unix.gettimeofday () -. age in
  Unix.utimes (dir // "archive") (ago file_age) (ago file_age) ;
  Unix.utimes dir (ago age) (ago age)

let check_stale_staging_cleanup ~cache_dir archive =
  Log.info "Remove staging directories unmodified for more than a day only." ;
  let stale = ".fake.staging.0000000000000001" in
  (* Named like a staging directory of a process whose pid does not exist
     here, e.g. a live process in another PID namespace: kept while recent. *)
  let recent = ".fake.staging.2147483646.1" in
  (* An old directory whose archive is still being written: kept. *)
  let downloading = ".fake.staging.0000000000000003" in
  let day = 86_400. in
  make_staging ~cache_dir ~age:(2. *. day) stale ;
  make_staging ~cache_dir ~age:3_600. recent ;
  make_staging ~cache_dir ~age:(2. *. day) ~file_age:60. downloading ;
  let* _ = from_url ~cache_dir ~checksum:false ~cache_key:"fake" archive in
  check_cache_entries
    ~__LOC__
    cache_dir
    (List.sort compare [downloading; recent; "concurrent"; "fake"]) ;
  Process.run "rm" ["-rf"; cache_dir // recent; cache_dir // downloading]

let check_errors ~cache_dir source archive =
  Log.info "Report missing executables and invalid arguments." ;
  let* () =
    expect_failure ~__LOC__ ~sub:"is not usable" @@ fun () ->
    return (Binary_source.path source Constant.octez_client)
  in
  let* () =
    expect_failure ~__LOC__ ~sub:"both given" @@ fun () ->
    return
      (Binary_source.resolve
         ~path:"octez-node"
         ~binary_source:source
         Constant.octez_node)
  in
  let* () =
    let dangling = cache_dir // "dangling" in
    Unix.symlink (cache_dir // "does-not-exist") dangling ;
    let* () =
      expect_failure ~__LOC__ ~sub:"is not a directory" @@ fun () ->
      from_url ~cache_dir ~cache_key:"dangling" archive
    in
    Sys.remove dangling ;
    unit
  in
  let* () =
    expect_failure ~__LOC__ ~sub:"invalid cache_key" @@ fun () ->
    from_url ~cache_dir ~cache_key:"../fake" archive
  in
  expect_failure ~__LOC__ ~sub:"invalid SHA-256" @@ fun () ->
  from_url ~cache_dir ~cache_key:"fake" {archive with checksum = "abc"}

(* [from_url] unpacks an archive once, reuses the cache entry, verifies
   checksums (or, without checksum, URLs) on download and on cache hits, and
   leaves nothing behind on failure. The test declares no [~uses]: wrappers given a [~binary_source]
   outside the build tree must not call [Uses.path]. *)
let test_from_url () =
  Test.register
    ~__FILE__
    ~title:"Binary_source: download, cache and verify an archive"
    ~tags
    ~uses_node:false
    ~uses_client:false
    ~uses_admin_client:false
  @@ fun () ->
  let cache_dir = Temp.dir "cache" in
  let make ~name ~version =
    let* file, checksum = make_archive ~name ~version in
    return {file; checksum; version}
  in
  let* v1 = make ~name:"v1" ~version:"fake-v1" in
  let* v2 = make ~name:"v2" ~version:"fake-v2" in
  let* source = check_download_and_reuse ~cache_dir v1 in
  let* () = check_checksum_mismatches ~cache_dir v1 v2 in
  let* () = check_url_mismatches ~cache_dir v1 v2 in
  let* () = check_concurrent_downloads ~cache_dir v2 in
  let* () = check_stale_staging_cleanup ~cache_dir v1 in
  check_errors ~cache_dir source v1

let register_protocol_independent () =
  test_node_from_local_dir () ;
  test_client_from_local_dir () ;
  test_build_tree_source_records_uses () ;
  test_init_with_node_from_local_dir () ;
  test_from_url ()
