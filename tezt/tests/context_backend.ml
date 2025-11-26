(*****************************************************************************)
(*                                                                           *)
(* SPDX-License-Identifier: MIT                                              *)
(* Copyright (c) 2025 Nomadic Labs <contact@nomadic-labs.com>                *)
(*                                                                           *)
(*****************************************************************************)

open Tezt
module Ops = Tezos_context_ops.Context_ops
module DV = Octez_node_config.Data_version.Internal_for_tests

let string_contains ~sub s =
  let len = String.length s and sub_len = String.length sub in
  let rec loop i =
    if sub_len = 0 then true
    else if i + sub_len > len then false
    else if String.sub s i sub_len = sub then true
    else loop (i + 1)
  in
  loop 0

let backend_to_string = function
  | Ops.Backend_brassaia -> "brassaia"
  | Ops.Backend_irmin -> "irmin"
  | Ops.Backend_tezedge -> "tezedge"
  | Ops.Backend_duo -> "duo"

let check_backend ?layout value expected_backend =
  let spec = Ops.Internal_for_tests.backend_spec_from_string value in
  Check.(
    (backend_to_string spec.backend = expected_backend)
      string
      ~__LOC__
      ~error_msg:"unexpected backend") ;
  match (layout, spec.duo_disk_layout) with
  | None, None -> ()
  | Some (expected_first, expected_second), Some layout' ->
      let get_path field = Option.value ~default:"" field in
      Check.(
        (get_path layout'.Ops.first_context_path = expected_first)
          string
          ~__LOC__
          ~error_msg:"expected first context path %R, got %L") ;
      Check.(
        (get_path layout'.Ops.second_context_path = expected_second)
          string
          ~__LOC__
          ~error_msg:"expected second context path %R, got %L")
  | _ -> Test.fail "unexpected duo layout presence"

let register_backend_parsing () =
  let success_cases =
    [
      (None, "brassaia", None);
      (Some "irmin", "irmin", None);
      (Some "duo", "duo", Some ("irmin_context", "brassaia_context"));
      (Some "duo(irmin:ctx,brassaia:bra)", "duo", Some ("ctx", "bra"));
      (Some "duo(brassaia:bra,irmin:ctx)", "duo", Some ("bra", "ctx"));
      (Some "duo(irmin:ctx,tezedge:tz)", "duo", Some ("ctx", "tz"));
      (Some "duo_tezedge", "duo", Some ("irmin_context", "tezedge_context"));
      (Some "duo(irmin: ,brassaia:dir)", "duo", Some ("", "dir"));
      (Some "duo(irmin:foo,brassaia: )", "duo", Some ("foo", ""));
      ( Some "duo  (  irmin : foo , brassaia : bar  )",
        "duo",
        Some ("foo", "bar") );
    ]
  in
  let error_cases =
    [
      ("duo()", "expected exactly two entries in duo specification");
      ("duo(irmin:foo)", "expected exactly two entries in duo specification");
      ( "duo(irmin:foo,irmin:bar)",
        "the same backend cannot be specified twice in duo mode" );
      ( "duo(brassaia:foo,brassaia:bar)",
        "the same backend cannot be specified twice in duo mode" );
      ( "duo(irmin:foo,brassaia:bar,tezedge:baz)",
        "expected exactly two entries in duo specification" );
      ("duo(unknown:foo,brassaia:bar)", "unknown context backend 'unknown'");
      ("duo(irmin:foo", "missing closing ')' when parsing duo backend");
    ]
  in
  Test.register
    ~__FILE__
    ~title:"context_ops backend parsing"
    ~tags:["context"; "backend"; "duo"]
  @@ fun () ->
  List.iter
    (fun (value, expected, layout) -> check_backend value expected ?layout)
    success_cases ;
  List.iter
    (fun (value, expected_msg) ->
      let raised =
        try
          ignore (Ops.Internal_for_tests.backend_spec_from_string (Some value)) ;
          None
        with
        | Invalid_argument msg | Failure msg -> Some msg
        | _ -> None
      in
      match raised with
      | None -> Test.fail "expected parsing failure for %s" value
      | Some msg ->
          if not (string_contains ~sub:expected_msg msg) then
            Test.fail
              "unexpected error message: %s\nexpected substring: %s"
              msg
              expected_msg)
    error_cases ;
  let classify_error_cases =
    [
      ( "duo(brassaia:foo,tezedge:bar)",
        "duo mode requires either (irmin, brassaia) or (irmin, tezedge) \
         contexts" );
    ]
  in
  List.iter
    (fun (value, expected_msg) ->
      match
        Ops.Internal_for_tests.classify_duo_layout_from_string (Some value)
      with
      | Ok () -> Test.fail "expected duo classification failure for %s" value
      | Error msg ->
          if not (string_contains ~sub:expected_msg msg) then
            Test.fail
              "unexpected duo classification error: %s\nexpected substring: %s"
              msg
              expected_msg)
    classify_error_cases ;
  Lwt.return_unit

let write_file path contents =
  let oc = open_out path in
  output_string oc contents ;
  close_out oc

let make_dir path = if not (Sys.file_exists path) then Unix.mkdir path 0o700

let write_marker data_dir dir_name kind =
  write_file (Filename.concat data_dir (dir_name ^ ".kind")) kind

let detect_backend dir =
  let open Lwt.Syntax in
  let* res = DV.detect_backend_from_disk ~data_dir:dir in
  return res

let write_version_file dir =
  write_file (Filename.concat dir "version.json") "{\"version\":\"3.2\"}"

let with_temp_dir f =
  Tezos_stdlib_unix.Lwt_utils_unix.with_tempdir
    "context_backend_tests"
    (fun dir ->
      let open Lwt.Syntax in
      let+ () = f dir in
      ())

let expect_marker_enforcement ?marker backend should_fail =
  with_temp_dir (fun dir ->
      let open Lwt.Syntax in
      let context_dir = Filename.concat dir "context" in
      make_dir context_dir ;
      Option.iter (fun kind -> write_marker dir "context" kind) marker ;
      let* res =
        Ops.Internal_for_tests.check_marker_matches_backend
          ~data_dir:dir
          ~dir_name:"context"
          backend
      in
      match (should_fail, res) with
      | false, Ok () -> Lwt.return_unit
      | true, Error _ -> Lwt.return_unit
      | false, Error msg -> Test.fail "unexpected enforcement failure: %s" msg
      | true, Ok () -> Test.fail "expected enforcement failure")

type detection_expectation =
  | Expect_none
  | Expect_irmin
  | Expect_brassaia
  | Expect_tezedge
  | Expect_duo_irmin_brassaia of {irmin_path : string; brassaia_path : string}
  | Expect_duo_irmin_tezedge of {irmin_path : string; tezedge_path : string}

let detection_to_string = function
  | None -> "none"
  | Some DV.Detected_irmin -> "irmin"
  | Some DV.Detected_brassaia -> "brassaia"
  | Some DV.Detected_tezedge -> "tezedge"
  | Some (DV.Detected_duo_irmin_brassaia {irmin_path; brassaia_path}) ->
      Format.asprintf "duo(irmin:%s,brassaia:%s)" irmin_path brassaia_path
  | Some (DV.Detected_duo_irmin_tezedge {irmin_path; tezedge_path}) ->
      Format.asprintf "duo(irmin:%s,tezedge:%s)" irmin_path tezedge_path

let expectation_to_string = function
  | Expect_none -> "none"
  | Expect_irmin -> "irmin"
  | Expect_brassaia -> "brassaia"
  | Expect_tezedge -> "tezedge"
  | Expect_duo_irmin_brassaia {irmin_path; brassaia_path} ->
      Format.asprintf "duo(irmin:%s,brassaia:%s)" irmin_path brassaia_path
  | Expect_duo_irmin_tezedge {irmin_path; tezedge_path} ->
      Format.asprintf "duo(irmin:%s,tezedge:%s)" irmin_path tezedge_path

let check_detection expectation detection =
  match (expectation, detection) with
  | Expect_none, None -> ()
  | Expect_irmin, Some DV.Detected_irmin -> ()
  | Expect_brassaia, Some DV.Detected_brassaia -> ()
  | Expect_tezedge, Some DV.Detected_tezedge -> ()
  | ( Expect_duo_irmin_brassaia expected,
      Some (DV.Detected_duo_irmin_brassaia actual) ) ->
      Check.(
        (actual.irmin_path = expected.irmin_path)
          string
          ~__LOC__
          ~error_msg:"unexpected irmin path") ;
      Check.(
        (actual.brassaia_path = expected.brassaia_path)
          string
          ~__LOC__
          ~error_msg:"unexpected brassaia path")
  | ( Expect_duo_irmin_tezedge expected,
      Some (DV.Detected_duo_irmin_tezedge actual) ) ->
      Check.(
        (actual.irmin_path = expected.irmin_path)
          string
          ~__LOC__
          ~error_msg:"unexpected irmin path") ;
      Check.(
        (actual.tezedge_path = expected.tezedge_path)
          string
          ~__LOC__
          ~error_msg:"unexpected tezedge path")
  | _ ->
      Test.fail
        "unexpected detection: expected %s, got %s"
        (expectation_to_string expectation)
        (detection_to_string detection)

type detection_case = {
  title : string;
  directories : string list;
  markers : (string * string) list;
  expected : detection_expectation;
  expect_error : string option;
}

let trace_to_string trace =
  Format.asprintf "%a" Tezos_base.TzPervasives.pp_print_trace trace

let register_detect_layout case =
  Test.register
    ~__FILE__
    ~title:case.title
    ~tags:["context"; "backend"; "migration"]
  @@ fun () ->
  with_temp_dir (fun dir ->
      write_version_file dir ;
      List.iter
        (fun subdir -> make_dir (Filename.concat dir subdir))
        case.directories ;
      List.iter
        (fun (relative_path, contents) ->
          write_file (Filename.concat dir relative_path) contents)
        case.markers ;
      let open Lwt.Syntax in
      let* res = detect_backend dir in
      match (case.expect_error, res) with
      | Some expected, Error trace ->
          let msg = trace_to_string trace in
          if not (string_contains ~sub:expected msg) then
            Test.fail "unexpected error message: %s" msg
          else Lwt.return_unit
      | Some _, Ok _ ->
          Test.fail "expected detection failure but migration succeeded"
      | None, Ok detection ->
          check_detection case.expected detection ;
          Lwt.return_unit
      | None, Error trace ->
          Test.fail
            "detect_backend_from_disk failed: %s"
            (trace_to_string trace))

let register_marker_enforcement () =
  let all_backends = [Ops.Disk_irmin; Ops.Disk_brassaia; Ops.Disk_tezedge] in
  let marker_kinds =
    [
      ("irmin", Ops.Disk_irmin);
      ("brassaia", Ops.Disk_brassaia);
      ("tezedge", Ops.Disk_tezedge);
      ("none", Ops.Disk_irmin);
    ]
  in
  List.iter
    (fun backend ->
      List.iter
        (fun (marker_label, marker_backend) ->
          let marker_value =
            match marker_label with "none" -> None | _ -> Some marker_label
          in
          let title =
            Format.sprintf
              "marker %s vs %s"
              marker_label
              (match backend with
              | Ops.Disk_irmin -> "irmin"
              | Ops.Disk_brassaia -> "brassaia"
              | Ops.Disk_tezedge -> "tezedge")
          in
          let should_fail =
            match marker_value with
            | None -> false
            | Some _ -> marker_backend <> backend
          in
          Test.register ~__FILE__ ~title ~tags:["context"; "backend"; "marker"]
          @@ fun () ->
          expect_marker_enforcement ?marker:marker_value backend should_fail)
        marker_kinds)
    all_backends

let register () =
  register_backend_parsing () ;
  register_marker_enforcement () ;
  let detection_cases =
    [
      {
        title = "detect default layout";
        directories = [];
        markers = [];
        expected = Expect_none;
        expect_error = None;
      };
      {
        title = "detect irmin layout";
        directories = ["context"];
        markers = [];
        expected = Expect_irmin;
        expect_error = None;
      };
      {
        title = "detect brassaia layout";
        directories = ["brassaia_context"];
        markers = [];
        expected = Expect_brassaia;
        expect_error = None;
      };
      {
        title = "detect tezedge layout";
        directories = ["tezedge_context"];
        markers = [];
        expected = Expect_tezedge;
        expect_error = None;
      };
      {
        title = "detect duo irmin/brassaia layout";
        directories = ["context"; "brassaia_context"];
        markers = [];
        expected =
          Expect_duo_irmin_brassaia
            {irmin_path = "context"; brassaia_path = "brassaia_context"};
        expect_error = None;
      };
      {
        title = "detect duo irmin/tezedge layout";
        directories = ["context"; "tezedge_context"];
        markers = [];
        expected =
          Expect_duo_irmin_tezedge
            {irmin_path = "context"; tezedge_path = "tezedge_context"};
        expect_error = None;
      };
      {
        title = "respect context.kind marker";
        directories = ["context"];
        markers = [("context.kind", "brassaia")];
        expected = Expect_brassaia;
        expect_error = None;
      };
      {
        title = "detect duo with markers on both dirs";
        directories = ["context"; "brassaia_context"];
        markers =
          [("context.kind", "irmin"); ("brassaia_context.kind", "brassaia")];
        expected =
          Expect_duo_irmin_brassaia
            {irmin_path = "context"; brassaia_path = "brassaia_context"};
        expect_error = None;
      };
      {
        title = "detect custom duo paths with markers";
        directories = ["my_irmin"; "my_brassaia"];
        markers = [("my_irmin.kind", "irmin"); ("my_brassaia.kind", "brassaia")];
        expected =
          Expect_duo_irmin_brassaia
            {irmin_path = "my_irmin"; brassaia_path = "my_brassaia"};
        expect_error = None;
      };
      {
        title = "detect custom brassaia directory via marker";
        directories = ["my_brassaia_dir"];
        markers = [("my_brassaia_dir.kind", "brassaia")];
        expected = Expect_brassaia;
        expect_error = None;
      };
      {
        title = "detect duo irmin/tezedge markers on custom paths";
        directories = ["custom_irmin"; "custom_tezedge"];
        markers =
          [("custom_irmin.kind", "irmin"); ("custom_tezedge.kind", "tezedge")];
        expected =
          Expect_duo_irmin_tezedge
            {irmin_path = "custom_irmin"; tezedge_path = "custom_tezedge"};
        expect_error = None;
      };
      {
        title = "invalid marker content";
        directories = ["context"];
        markers = [("context.kind", "unknown")];
        expected = Expect_none;
        expect_error = Some "invalid content";
      };
      {
        title = "marker with uppercase content";
        directories = ["context"];
        markers = [("context.kind", "IRMIN")];
        expected = Expect_irmin;
        expect_error = None;
      };
      {
        title = "context marker wins over location";
        directories = ["context"];
        markers = [("context.kind", "brassaia")];
        expected = Expect_brassaia;
        expect_error = None;
      };
      {
        title = "marker without directory is ignored";
        directories = [];
        markers = [("ghost.kind", "irmin")];
        expected = Expect_none;
        expect_error = None;
      };
    ]
  in
  List.iter register_detect_layout detection_cases
