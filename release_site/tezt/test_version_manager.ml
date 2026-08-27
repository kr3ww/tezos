(*****************************************************************************)
(*                                                                           *)
(* SPDX-License-Identifier: MIT                                              *)
(* Copyright (c) 2026 Nomadic Labs. <contact@nomadic-labs.com>               *)
(*                                                                           *)
(*****************************************************************************)

(** Testing
    -------
    Component:    Release Page / version_manager
    Invocation:   dune exec release_site/tezt/main.exe --file test_version_manager.exe
    Subject:      Tests for the version_manager tool
*)

let version_manager =
  project_root // "_build/default/release_site/src/version_manager.exe"

(** [fresh_versions_file ()] creates a temporary file containing an empty
    JSON array, suitable for use as a [versions.json] input. *)
let fresh_versions_file () =
  let file = Temp.file "versions.json" in
  write_file file ~contents:"[]" ;
  file

let run ?(expect_failure = false) ~file args =
  Process.run
    ~name:"version_manager"
    ~expect_failure
    version_manager
    (["--file"; file] @ args)

let run_stdout ~file args =
  Process.run_and_read_stdout
    ~name:"version_manager"
    version_manager
    (["--file"; file] @ args)

let list file = run_stdout ~file ["list"]

let test_add =
  Test.register
    ~__FILE__
    ~title:"add stable version"
    ~tags:["version_manager"; "add"]
  @@ fun () ->
  let file = fresh_versions_file () in
  let* () = run ~file ["add"; "--major"; "123"; "--minor"; "4"] in
  let* output = list file in
  Check.((output =~ rex "v123\\.4") ~error_msg:"Expected v123.4 in list output") ;
  unit

let test_add_rc =
  Test.register
    ~__FILE__
    ~title:"add release candidate"
    ~tags:["version_manager"; "add"; "rc"]
  @@ fun () ->
  let file = fresh_versions_file () in
  let* () = run ~file ["add"; "--major"; "123"; "--minor"; "4"; "--rc"; "1"] in
  let* output = list file in
  Check.(
    (output =~ rex "v123\\.4-rc1")
      ~error_msg:"Expected v123.4-rc1 in list output") ;
  unit

let test_add_beta =
  Test.register
    ~__FILE__
    ~title:"add beta version"
    ~tags:["version_manager"; "add"; "beta"]
  @@ fun () ->
  let file = fresh_versions_file () in
  let* () =
    run ~file ["add"; "--major"; "123"; "--minor"; "4"; "--beta"; "1"]
  in
  let* output = list file in
  Check.(
    (output =~ rex "v123\\.4-beta1")
      ~error_msg:"Expected v123.4-beta1 in list output") ;
  unit

let test_add_beta_and_rc_fails =
  Test.register
    ~__FILE__
    ~title:"add with both --rc and --beta fails"
    ~tags:["version_manager"; "add"; "rc"; "beta"]
  @@ fun () ->
  let file = fresh_versions_file () in
  let* () =
    run
      ~expect_failure:true
      ~file
      ["add"; "--major"; "123"; "--minor"; "4"; "--rc"; "1"; "--beta"; "1"]
  in
  unit

let test_add_beta_distinct_from_stable =
  Test.register
    ~__FILE__
    ~title:"beta and stable with same major.minor are distinct"
    ~tags:["version_manager"; "add"; "beta"; "duplicate"]
  @@ fun () ->
  let file = fresh_versions_file () in
  let* () =
    run ~file ["add"; "--major"; "123"; "--minor"; "4"; "--beta"; "1"]
  in
  (* Adding the stable version should succeed, not be treated as a duplicate. *)
  let* () = run ~file ["add"; "--major"; "123"; "--minor"; "4"] in
  let* output = list file in
  Check.(
    (output =~ rex "v123\\.4-beta1")
      ~error_msg:"Expected v123.4-beta1 in list output") ;
  Check.(
    (output =~ rex "v123\\.4\n") ~error_msg:"Expected v123.4 in list output") ;
  unit

let test_add_duplicate =
  Test.register
    ~__FILE__
    ~title:"adding a duplicate version fails"
    ~tags:["version_manager"; "add"; "duplicate"]
  @@ fun () ->
  let file = fresh_versions_file () in
  let* () = run ~file ["add"; "--major"; "123"; "--minor"; "4"] in
  let* () =
    run ~expect_failure:true ~file ["add"; "--major"; "123"; "--minor"; "4"]
  in
  unit

(* Test setting a version as latest *)
let test_set_latest =
  Test.register
    ~__FILE__
    ~title:"set-latest marks one version and clears others"
    ~tags:["version_manager"; "set_latest"]
  @@ fun () ->
  let file = fresh_versions_file () in
  let* () = run ~file ["add"; "--major"; "122"; "--minor"; "4"] in
  let* () = run ~file ["add"; "--major"; "123"; "--minor"; "4"] in
  let* () = run ~file ["set-latest"; "--major"; "123"; "--minor"; "4"] in
  let* output = list file in
  Check.(
    (output =~ rex "v123\\.4 \\(latest\\)")
      ~error_msg:"Expected v123.4 to be marked (latest)") ;
  Check.(
    (output =~! rex "v122\\.4 \\(latest\\)")
      ~error_msg:"Expected v122.4 not to be marked (latest)") ;
  unit

let test_set_active =
  Test.register
    ~__FILE__
    ~title:"set-active and set-inactive"
    ~tags:["version_manager"; "set_active"; "set_inactive"]
  @@ fun () ->
  let file = fresh_versions_file () in
  let* () = run ~file ["add"; "--major"; "123"; "--minor"; "4"] in
  (* set-active prints all currently active versions after the operation. *)
  let* active_output =
    run_stdout ~file ["set-active"; "--major"; "123"; "--minor"; "4"]
  in
  Check.(
    (active_output =~ rex "v123\\.4")
      ~error_msg:"Expected v123.4 in set-active output") ;
  (* set-inactive prints which versions were deactivated and which remain active. *)
  let* inactive_output =
    run_stdout ~file ["set-inactive"; "--major"; "123"; "--minor"; "4"]
  in
  Check.(
    (inactive_output =~ rex "v123\\.4")
      ~error_msg:"Expected v123.4 in set-inactive output") ;
  unit

let test_update_build_number =
  Test.register
    ~__FILE__
    ~title:"update-build-number sets build mark"
    ~tags:["version_manager"; "update_build_number"]
  @@ fun () ->
  let file = fresh_versions_file () in
  let* () = run ~file ["add"; "--major"; "123"; "--minor"; "4"] in
  let* () =
    run
      ~file
      [
        "update-build-number";
        "--major";
        "123";
        "--minor";
        "4";
        "--build-number";
        "5";
      ]
  in
  let* output = list file in
  Check.(
    (output =~ rex "v123\\.4 \\[build 5\\]")
      ~error_msg:"Expected v123.4 [build 5] in list output") ;
  unit

let test_generate_rss =
  Test.register
    ~__FILE__
    ~title:"generate-rss"
    ~tags:["version_manager"; "generate_rss"]
  @@ fun () ->
  let file = fresh_versions_file () in
  let output = Filename.temp_file "feed" ".xml" in
  (* Add two versions, with build numbers on the second. *)
  let* () = run ~file ["add"; "--major"; "122"; "--minor"; "4"] in
  let* () = run ~file ["add"; "--major"; "123"; "--minor"; "4"] in
  let* () =
    run
      ~file
      [
        "update-build-number";
        "--major";
        "123";
        "--minor";
        "4";
        "--build-number";
        "1";
      ]
  in
  let* () =
    run
      ~file
      [
        "update-build-number";
        "--major";
        "123";
        "--minor";
        "4";
        "--build-number";
        "2";
      ]
  in
  let* () =
    run
      ~file
      ["generate-rss"; "--path"; "octez.tezos.com/releases"; "--output"; output]
  in
  Check.is_true
    (Sys.file_exists output)
    ~error_msg:"Expected RSS feed file to be created" ;
  let content = read_file output in
  (* Each version generates a base RSS item. *)
  Check.(
    (content =~ rex "Octez v122\\.4") ~error_msg:"Expected RSS item for v122.4") ;
  Check.(
    (content =~ rex "Octez v123\\.4") ~error_msg:"Expected RSS item for v123.4") ;
  (* Each build number generates an additional RSS item. *)
  Check.(
    (content =~ rex "packaging revision 1")
      ~error_msg:"Expected RSS item for packaging revision 1") ;
  Check.(
    (content =~ rex "packaging revision 2")
      ~error_msg:"Expected RSS item for packaging revision 2") ;
  unit

(* generate-switcher probes the existence of documentation trees with
   [aws s3 ls s3://<bucket>/<key>] when --check-bucket is given. [stub_aws]
   makes [aws] resolve to aws-stub.sh, which only knows the keys in
   [existing], and returns the environment to run version_manager with. *)
let stub_aws ~existing =
  let dir = Temp.dir "aws-stub" in
  let existing_file = dir // "existing-keys" in
  write_file existing_file ~contents:(String.concat "\n" existing ^ "\n") ;
  let* () =
    Process.run
      "cp"
      ["-p"; project_root // "release_site/tezt/aws-stub.sh"; dir // "aws"]
  in
  Lwt.return
    (String_map.of_list
       [
         ("PATH", dir ^ ":" ^ Sys.getenv "PATH");
         ("AWS_STUB_EXISTING", existing_file);
       ])

(* Populate [file] with the versions used by the switcher tests:
   - v121.0: stable but inactive;
   - v122.4: active stable, not the latest;
   - v122.9-rc1: active prerelease, superseded by the latest release;
   - v123.4: active stable, the latest release;
   - v123.5-rc1: active prerelease, more recent than the latest release. *)
let setup_switcher_versions file =
  let add ?rc active major minor =
    let version =
      ["--major"; string_of_int major; "--minor"; string_of_int minor]
      @ match rc with None -> [] | Some n -> ["--rc"; string_of_int n]
    in
    let* () = run ~file ("add" :: version) in
    if active then
      let* (_ : string) = run_stdout ~file ("set-active" :: version) in
      unit
    else unit
  in
  let* () = add false 121 0 in
  let* () = add true 122 4 in
  let* () = add ~rc:1 true 122 9 in
  let* () = add true 123 4 in
  let* () = add ~rc:1 true 123 5 in
  let* () = run ~file ["set-latest"; "--major"; "123"; "--minor"; "4"] in
  unit

let generate_switcher ?env ~file ?check_bucket output =
  Process.run
    ?env
    ~name:"version_manager"
    version_manager
    ([
       "--file";
       file;
       "generate-switcher";
       "--base-url";
       "https://example.com/docs";
       "--output";
       output;
     ]
    @
    match check_bucket with
    | None -> []
    | Some bucket -> ["--check-bucket"; bucket])

let test_generate_switcher =
  Test.register
    ~__FILE__
    ~title:"generate-switcher lists master, latest, actives"
    ~tags:["version_manager"; "generate_switcher"]
  @@ fun () ->
  let file = fresh_versions_file () in
  let* () = setup_switcher_versions file in
  let output = Temp.file "switcher.json" in
  let* () = generate_switcher ~file output in
  let content = read_file output in
  Check.(
    (content =~ rex {|"name": "master \(development\)"|})
      ~error_msg:"Expected a master entry in the switcher") ;
  Check.(
    (content =~ rex {|"url": "https://example.com/docs/master/"|})
      ~error_msg:"Expected the master entry to link to the master tree: %L") ;
  (* The latest stable release is served at the root and preferred. *)
  Check.(
    (content =~ rex {|"name": "v123 \(latest\)"|})
      ~error_msg:"Expected a latest entry for v123: %L") ;
  Check.(
    (content =~ rex {|"url": "https://example.com/docs/"|})
      ~error_msg:"Expected the latest entry to link to the root: %L") ;
  Check.(
    (content =~ rex {|"preferred": true|})
      ~error_msg:"Expected the latest entry to be preferred: %L") ;
  (* Other active stable majors keep their versioned tree. *)
  Check.(
    (content =~ rex {|"name": "v122"|}) ~error_msg:"Expected a v122 entry: %L") ;
  Check.(
    (content =~ rex {|"url": "https://example.com/docs/v122/"|})
      ~error_msg:"Expected the v122 entry to link to its tree: %L") ;
  (* Prereleases more recent than the latest release are listed... *)
  Check.(
    (content =~ rex {|"name": "v123\.5-rc1"|})
      ~error_msg:"Expected a v123.5-rc1 entry: %L") ;
  (* ...but prereleases superseded by the latest release are not,
     and neither are inactive versions. *)
  Check.(
    (content =~! rex {|v122\.9-rc1|})
      ~error_msg:"Expected no entry for the superseded v122.9-rc1: %L") ;
  Check.(
    (content =~! rex {|"v121|})
      ~error_msg:"Expected no entry for the inactive v121: %L") ;
  unit

let test_generate_switcher_check_bucket =
  Test.register
    ~__FILE__
    ~title:"generate-switcher --check-bucket drops missing trees"
    ~tags:["version_manager"; "generate_switcher"; "check_bucket"]
  @@ fun () ->
  let file = fresh_versions_file () in
  let* () = setup_switcher_versions file in
  let output = Temp.file "switcher.json" in
  (* Only the root and the v122 tree exist in the bucket: the master and
     v123.5-rc1 entries must be dropped. *)
  let* env =
    stub_aws
      ~existing:
        ["docs-bucket/docs/index.html"; "docs-bucket/docs/v122/index.html"]
  in
  let* () =
    generate_switcher ~env ~file ~check_bucket:"docs-bucket/docs" output
  in
  let content = read_file output in
  Check.(
    (content =~ rex {|"name": "v123 \(latest\)"|})
      ~error_msg:"Expected the latest entry to be kept: %L") ;
  Check.(
    (content =~ rex {|"name": "v122"|})
      ~error_msg:"Expected the v122 entry to be kept: %L") ;
  Check.(
    (content =~! rex {|master \(development\)|})
      ~error_msg:"Expected the master entry to be dropped: %L") ;
  Check.(
    (content =~! rex {|v123\.5-rc1|})
      ~error_msg:"Expected the v123.5-rc1 entry to be dropped: %L") ;
  unit

let test_get_latest =
  Test.register
    ~__FILE__
    ~title:"get-latest prints the latest version"
    ~tags:["version_manager"; "get_latest"]
  @@ fun () ->
  let file = fresh_versions_file () in
  (* Without any version marked as latest, get-latest fails. *)
  let* () = run ~expect_failure:true ~file ["get-latest"] in
  let* () = setup_switcher_versions file in
  let* latest = run_stdout ~file ["get-latest"] in
  Check.(
    (String.trim latest = "v123.4")
      string
      ~error_msg:"Expected get-latest to print %R, got %L") ;
  unit
