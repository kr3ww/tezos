open Tezt
module Ops = Tezos_context_ops.Context_ops
module DV = Octez_node_config.Data_version.Internal_for_tests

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
  Test.register
    ~__FILE__
    ~title:"context_ops backend parsing"
    ~tags:["context"; "backend"; "duo"]
  @@ fun () ->
  check_backend None "brassaia" ;
  check_backend (Some "irmin") "irmin" ;
  check_backend (Some "duo") "duo" ~layout:("irmin_context", "brassaia_context") ;
  check_backend (Some "duo(irmin:ctx,brassaia:bra)") "duo" ~layout:("ctx", "bra") ;
  check_backend (Some "duo(brassaia:bra,irmin:ctx)") "duo" ~layout:("bra", "ctx") ;
  check_backend (Some "duo(irmin:ctx,tezedge:tz)") "duo" ~layout:("ctx", "tz") ;
  check_backend
    (Some "duo_tezedge")
    "duo"
    ~layout:("irmin_context", "tezedge_context") ;
  let invalid_duo_layout_raises () =
    try
      ignore
        (Ops.Internal_for_tests.backend_spec_from_string (Some "duo(irmin)")) ;
      false
    with
    | Invalid_argument msg | Failure msg ->
        String.equal
          msg
          "Invalid value for TEZOS_CONTEXT_BACKEND (duo(irmin)): expected \
           exactly two entries in duo specification"
    | _ -> false
  in
  let invalid_duo_layout_raised = invalid_duo_layout_raises () in
  Check.(
    (invalid_duo_layout_raised = true)
      bool
      ~__LOC__
      ~error_msg:"expected parsing failure") ;
  Lwt.return_unit

let write_file path contents =
  let oc = open_out path in
  output_string oc contents ;
  close_out oc

let make_dir path = if not (Sys.file_exists path) then Unix.mkdir path 0o700

let detect_backend dir =
  let open Lwt.Syntax in
  let* res = DV.detect_backend_from_disk ~data_dir:dir in
  match res with
  | Ok v -> return v
  | Error err ->
      let msg =
        Format.asprintf
          "detect_backend_from_disk failed: %a"
          Tezos_base.TzPervasives.pp_print_trace
          err
      in
      Test.fail "%s" msg

let with_temp_dir f =
  Tezos_stdlib_unix.Lwt_utils_unix.with_tempdir
    "context_backend_tests"
    (fun dir ->
      let open Lwt.Syntax in
      let+ () = f dir in
      ())

type detection_expectation =
  | Expect_none
  | Expect_irmin
  | Expect_brassaia
  | Expect_tezedge
  | Expect_duo_irmin_brassaia of {
      irmin_path : string;
      brassaia_path : string;
    }
  | Expect_duo_irmin_tezedge of {
      irmin_path : string;
      tezedge_path : string;
    }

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
      Check.
        ( (actual.irmin_path = expected.irmin_path)
        string
        ~__LOC__
        ~error_msg:"unexpected irmin path" ) ;
      Check.
        ( (actual.brassaia_path = expected.brassaia_path)
        string
        ~__LOC__
        ~error_msg:"unexpected brassaia path" )
  | ( Expect_duo_irmin_tezedge expected,
      Some (DV.Detected_duo_irmin_tezedge actual) ) ->
      Check.
        ( (actual.irmin_path = expected.irmin_path)
        string
        ~__LOC__
        ~error_msg:"unexpected irmin path" ) ;
      Check.
        ( (actual.tezedge_path = expected.tezedge_path)
        string
        ~__LOC__
        ~error_msg:"unexpected tezedge path" )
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
}

let register_detect_layout ~title setup expect =
  Test.register ~__FILE__ ~title ~tags:["context"; "backend"; "migration"]
  @@ fun () ->
  with_temp_dir (fun dir ->
      setup dir ;
      let open Lwt.Syntax in
      let* detection = detect_backend dir in
      expect detection ;
      Lwt.return_unit)

let register () =
  let write_version dir =
    write_file (Filename.concat dir "version.json") "{\"version\":\"3.2\"}"
  in
  register_backend_parsing () ;
  let detection_cases =
    [
      {
        title = "detect default layout";
        directories = [];
        markers = [];
        expected = Expect_none;
      };
      {
        title = "detect irmin layout";
        directories = ["context"];
        markers = [];
        expected = Expect_irmin;
      };
      {
        title = "detect brassaia layout";
        directories = ["brassaia_context"];
        markers = [];
        expected = Expect_brassaia;
      };
      {
        title = "detect tezedge layout";
        directories = ["tezedge_context"];
        markers = [];
        expected = Expect_tezedge;
      };
      {
        title = "detect duo irmin/brassaia layout";
        directories = ["context"; "brassaia_context"];
        markers = [];
        expected =
          Expect_duo_irmin_brassaia
            {irmin_path = "context"; brassaia_path = "brassaia_context"};
      };
      {
        title = "detect duo irmin/tezedge layout";
        directories = ["context"; "tezedge_context"];
        markers = [];
        expected =
          Expect_duo_irmin_tezedge
            {irmin_path = "context"; tezedge_path = "tezedge_context"};
      };
      {
        title = "respect context.kind marker";
        directories = ["context"];
        markers = [("context.kind", "brassaia")];
        expected = Expect_brassaia;
      };
    ]
  in
  List.iter
    (fun case ->
      register_detect_layout
        ~title:case.title
        (fun dir ->
          write_version dir ;
          List.iter
            (fun subdir -> make_dir (Filename.concat dir subdir))
            case.directories ;
          List.iter
            (fun (relative_path, contents) ->
              write_file (Filename.concat dir relative_path) contents)
            case.markers)
        (fun detection -> check_detection case.expected detection))
    detection_cases
