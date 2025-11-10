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
  Check.(backend_to_string spec.backend = expected_backend)
    ~__LOC__
    "unexpected backend" ;
  match (layout, spec.duo_disk_layout) with
  | None, None -> ()
  | Some (expected_first, expected_second), Some layout' ->
      let get_path field = Option.value ~default:"" field in
      Check.(get_path layout'.Ops.first_context_path = expected_first)
        ~__LOC__
        "unexpected first context path" ;
      Check.(get_path layout'.Ops.second_context_path = expected_second)
        ~__LOC__
        "unexpected second context path"
  | _ -> Test.fail "unexpected duo layout presence"

let test_backend_parsing =
  Test.register
    ~__FILE__
    ~title:"context_ops backend parsing"
    ~tags:["context"; "backend"; "duo"]
  @@ fun () ->
  check_backend None "brassaia" ;
  check_backend (Some "irmin") "irmin" ;
  check_backend (Some "duo(irmin:ctx,brassaia:bra)") "duo" ~layout:("ctx", "bra") ;
  check_backend (Some "duo(brassaia:bra,irmin:ctx)") "duo" ~layout:("ctx", "bra") ;
  check_backend (Some "duo(irmin:ctx,tezedge:tz)") "duo" ~layout:("ctx", "tz") ;
  Check.(
    raises
      (Invalid_argument
         "Invalid value for TEZOS_CONTEXT_BACKEND (duo(irmin)): expected \
          exactly two entries in duo specification")
      (fun () ->
        ignore
          (Ops.Internal_for_tests.backend_spec_from_string (Some "duo(irmin)"))))
    ~__LOC__
    ~error_msg:"expected parsing failure"

let write_file path contents =
  let oc = open_out path in
  output_string oc contents ;
  close_out oc

let make_dir path = if not (Sys.file_exists path) then Unix.mkdir path 0o700

let detect_backend dir =
  let open Lwt_syntax in
  let* res = DV.detect_backend_from_disk ~data_dir:dir in
  match res with
  | Ok v -> return v
  | Error err ->
      Test.failf
        "detect_backend_from_disk failed: %a"
        Tezos_base.TzPervasives.pp_print_trace
        err

let with_temp_dir f =
  Lwt_utils_unix.with_tempdir "context_backend_tests" (fun dir ->
      let open Lwt_syntax in
      let+ () = f dir in
      ())

let test_detect_layout title setup expect =
  Test.register ~__FILE__ ~title ~tags:["context"; "backend"; "migration"]
  @@ fun () ->
  with_temp_dir (fun dir ->
      setup dir ;
      let open Lwt_syntax in
      let* detection = detect_backend dir in
      expect detection ;
      return_unit)

let () =
  let write_version dir =
    write_file (Filename.concat dir "version.json") "{\"version\":\"3.2\"}"
  in
  ignore test_backend_parsing ;
  ignore
    (test_detect_layout
       "detect irmin layout"
       (fun dir ->
         write_version dir ;
         make_dir (Filename.concat dir "context"))
       (function
         | Some DV.Detected_irmin -> ()
         | _ -> Test.fail "expected irmin detection")) ;
  ignore
    (test_detect_layout
       "detect brassaia layout"
       (fun dir ->
         write_version dir ;
         make_dir (Filename.concat dir "brassaia_context"))
       (function
         | Some DV.Detected_brassaia -> ()
         | _ -> Test.fail "expected brassaia detection")) ;
  ignore
    (test_detect_layout
       "detect duo irmin/brassaia layout"
       (fun dir ->
         write_version dir ;
         make_dir (Filename.concat dir "context") ;
         make_dir (Filename.concat dir "brassaia_context"))
       (function
         | Some (DV.Detected_duo_irmin_brassaia {irmin_path; brassaia_path}) ->
             Check.(irmin_path = "context") ~__LOC__ "unexpected ir path" ;
             Check.(brassaia_path = "brassaia_context")
               ~__LOC__
               "unexpected bra path"
         | _ -> Test.fail "expected duo irmin/brassaia detection")) ;
  ignore
    (test_detect_layout
       "detect duo irmin/tezedge layout"
       (fun dir ->
         write_version dir ;
         make_dir (Filename.concat dir "context") ;
         make_dir (Filename.concat dir "tezedge_context"))
       (function
         | Some (DV.Detected_duo_irmin_tezedge {irmin_path; tezedge_path}) ->
             Check.(irmin_path = "context") ~__LOC__ "unexpected ir path" ;
             Check.(tezedge_path = "tezedge_context")
               ~__LOC__
               "unexpected tz path"
         | _ -> Test.fail "expected duo irmin/tezedge detection")) ;
  ignore
    (test_detect_layout
       "respect context.kind marker"
       (fun dir ->
         write_version dir ;
         let context = Filename.concat dir "context" in
         make_dir context ;
         write_file (Filename.concat dir "context.kind") "brassaia")
       (function
         | Some DV.Detected_brassaia -> ()
         | _ -> Test.fail "expected marker to enforce brassaia"))
