(*****************************************************************************)
(*                                                                           *)
(* SPDX-License-Identifier: MIT                                              *)
(* Copyright (c) 2024 Trilitech <contact@trili.tech>                         *)
(*                                                                           *)
(*****************************************************************************)

(* Testing
   -------
   Component:    Base, Unix
   Invocation:   dune exec src/lib_base/unix/test/main.exe -- --file test_simple_profiler.ml
                 Use --verbose flag for detailed logs.
   Subject:      Testing simple profiler
*)
open Tezt
open Tezos_base.TzPervasives
open Profiler
module WithExceptions = Tezos_error_monad.TzLwtreslib.WithExceptions
open Lwt_syntax

let replace_variables string =
  let replacements =
    [
      ("  +\\d{1,3}\\.\\d{3}ms +\\d{1,3}% +\\+\\d{1,3}\\.\\d{3}ms", "[PROF]");
      ("  +\\+?\\d{1,3}\\.\\d{3}ms *\\d*%?", "[PROF]");
      ("20\\d{2}-\\d{2}-\\d{2}T\\d{2}:\\d{2}:\\d{2}\\.\\d{3}", "[TIMESTAMP]");
    ]
  in
  List.fold_left
    (fun string (replace, by) ->
      replace_string ~all:true (rex replace) ~by string)
    string
    replacements

let check_file_content file_path =
  let rec read_and_print file =
    try
      let line = input_line file in
      Log.info "%s" line ;
      Regression.capture (replace_variables line) ;
      read_and_print file
    with
    | End_of_file -> close_in file
    | ex ->
        close_in file ;
        raise ex
  in
  try
    let file = open_in file_path in
    read_and_print file
  with Sys_error msg ->
    Printf.eprintf "Error: %s\n" msg ;
    Sys.remove file_path

let noop profiler =
  Profiler.record profiler "noop" ;
  Profiler.stop profiler

let sleep10ms profiler =
  Profiler.record profiler "sleep10ms" ;
  Log.info "---sleep10---" ;
  Unix.sleepf 0.01 ;
  noop profiler ;
  Profiler.stop profiler

let sleep70ms profiler =
  Profiler.record profiler "sleep70ms" ;
  Log.info "---sleep70---" ;
  Unix.sleepf 0.07 ;
  Profiler.stop profiler

let foo profiler =
  Profiler.record profiler "foo" ;
  sleep10ms profiler ;
  sleep70ms profiler ;
  sleep10ms profiler ;
  Profiler.stop profiler

let bar profiler =
  Profiler.record profiler "bar" ;
  sleep70ms profiler ;
  sleep10ms profiler ;
  foo profiler ;
  foo profiler ;
  Profiler.stop profiler

let test70 profiler =
  Log.info "\nTEST: test 70\n" ;
  Profiler.record profiler "test70" ;
  bar profiler ;
  foo profiler ;
  Profiler.stop profiler

let sleep_until_next_second () =
  let current_time = Unix.gettimeofday () in
  let time_in_seconds = int_of_float current_time in
  let next_second = time_in_seconds + 1 in
  let remaining_time = float_of_int next_second -. current_time in
  Lwt_unix.sleep remaining_time

let slp tag profiler =
  let* () =
    Profiler.record_s profiler ("slp " ^ tag) (fun () ->
        Log.info "sleep in %s" tag ;
        let* () = Lwt_unix.sleep 0.01 in
        Log.info "sleep done" ;
        Lwt.return_unit)
  in
  return_unit

let sequences profiler =
  let* () =
    Profiler.record_s profiler "a_seq" (fun () -> slp "a_seq" profiler)
  in
  let* () =
    Profiler.record_s profiler "b_seq" (fun () ->
        let* () =
          Profiler.record_s profiler "b_a_seq" (fun () ->
              slp "b_a_seq" profiler)
        in
        let* () =
          Profiler.record_s profiler "b_b_seq" (fun () ->
              slp "b_b_seq" profiler)
        in
        slp "b_seq" profiler)
  in
  return_unit

let aggregates profiler =
  let* () =
    Profiler.aggregate_s profiler "a_aggr" (fun () -> slp "a_aggr" profiler)
  in
  let* () =
    Profiler.aggregate_s profiler "b_aggr" (fun () -> slp "b_aggr" profiler)
  in
  let* () =
    Profiler.aggregate_s profiler "a_aggr" (fun () ->
        let* () =
          Profiler.aggregate_s profiler "a_a_aggr" (fun () ->
              slp "a_a_aggr" profiler)
        in
        let* () =
          Profiler.aggregate_s profiler "a_b_aggr" (fun () ->
              slp "a_b_aggr" profiler)
        in
        let* () =
          Profiler.aggregate_s profiler "a_c_aggr" (fun () ->
              slp "a_c_aggr" profiler)
        in
        slp "a_aggr1" profiler)
  in
  let* () =
    Profiler.aggregate_s profiler "a_aggr" (fun () ->
        let* () =
          Profiler.aggregate_s profiler "a_a_aggr" (fun () ->
              Profiler.aggregate_s profiler "a_a_a_aggr" (fun () ->
                  slp "a_a_a_aggr" profiler))
        in
        slp "a_aggr2" profiler)
  in
  return_unit

let buggy_aggregates profiler =
  let t1 =
    Profiler.aggregate_s profiler "bug_aggr1" (fun () ->
        slp "bug_aggr1" profiler)
  in
  let t2 =
    Profiler.aggregate_s profiler "bug_aggr2" (fun () ->
        let* () = slp "bug_aggr2-1" profiler in
        slp "bug_aggr2-2" profiler)
  in
  Lwt.join [t1; t2]

let spans profiler =
  let t1 =
    Profiler.span_s profiler ["span1"] (fun () -> slp "span1" profiler)
  in
  let t2 =
    Profiler.span_s profiler ["span2"; "inner1"] (fun () ->
        let* () = slp "span2, inner1/1" profiler in
        slp "span2, inner1/2" profiler)
  in
  let t3 =
    Profiler.span_s profiler ["span2"; "inner2"] (fun () ->
        let* () = slp "span2, inner2/1" profiler in
        slp "span2, inner2/2" profiler)
  in
  Lwt.join [t1; t2; t3]

let sequences_with_mark_and_stamp profiler =
  let* () =
    Profiler.record_s profiler "a_seq" (fun () -> slp "a_seq" profiler)
  in
  let* () =
    Profiler.record_s profiler "b_seq" (fun () ->
        let* () =
          Profiler.record_s profiler "b_a_seq" (fun () ->
              slp "b_a_seq" profiler)
        in
        let () =
          List.iter (fun _ -> Profiler.mark profiler ["mark"]) (1 -- 10)
        in
        let () = Profiler.stamp profiler "stamp" in
        let* () =
          Profiler.record_s profiler "b_b_seq" (fun () ->
              slp "b_b_seq" profiler)
        in
        let () =
          List.iter (fun _ -> Profiler.mark profiler ["mark"]) (1 -- 10)
        in
        let () = Profiler.stamp profiler "stamp" in
        slp "b_seq" profiler)
  in
  return_unit

let test_profiler_actions profiler =
  Log.info "\nTEST: test_profiler_actions\n" ;
  let main () =
    let* () = sleep_until_next_second () in
    Profiler.record_s profiler "main" (fun () ->
        let* () = sequences profiler in
        let* () = aggregates profiler in
        let* () = buggy_aggregates profiler in
        let* () = spans profiler in
        let* () = sequences_with_mark_and_stamp profiler in
        Lwt.return_unit)
  in
  Lwt_main.run (main ())
  
let parse_res_to_string (lod : Profiler.lod option)
    (file_format : Simple_profiler.file_format) (slot_size : int)
    (path : string) : string =
  let s_lod : string option =
    match lod with
    | Some Profiler.Detailed -> Some "detailed"
    | Some Profiler.Verbose -> Some "verbose"
    | Some Profiler.Terse -> Some "terse"
    | None -> None
  in
  match s_lod with
  | None -> "{no_lod}"
  | Some s_lod ->
      let s_file_format =
        match file_format with
        | Plain_text -> "txt"
        | Json -> "json"
        | Txt_and_json -> "txt_and_json"
      in
      Format.asprintf "{%s %s %d %s}" s_lod s_file_format slot_size path

let test_parse_profiling_config () =
  let open Simple_profiler in
  let default_dir = "my_dir" in
  Log.info "\nTEST: test_parse_profiling_config\n" ;
  let run_test (test_name : string) (config_line : string)
      (exp_lod : Profiler.lod option)
      (exp_file_format : Simple_profiler.file_format) (exp_slot_size : int)
      (exp_path : string) =
    let res_lod, res_file_format, res_slot_size, res_path =
      parse_profiling_config config_line default_dir
    in
    Log.info "%20s : {%s} %s" "config" config_line default_dir ;
    Log.info "%20s : %s" "expected" (parse_res_to_string exp_lod exp_file_format exp_slot_size exp_path) ;
    Log.info "%20s : %s\n" test_name (parse_res_to_string res_lod res_file_format res_slot_size res_path) ;
    Check.(
      (parse_res_to_string res_lod res_file_format res_slot_size res_path
      = parse_res_to_string exp_lod exp_file_format exp_slot_size exp_path)
        string
        ~error_msg:(Printf.sprintf "%s: Expected %%R, got %%L" test_name)
        ~__LOC__)
  in
  let lod_detailed = Some Profiler.Detailed in
  let lod_terse = Some Profiler.Terse in
  run_test "empty" "" None Plain_text 0 "" ;
  run_test
    "full"
    "YES:txt:999:/my/path/here"
    lod_terse
    Plain_text
    999
    "/my/path/here" ;
  run_test
    "lod_path"
    "YES:/my/path/here"
    lod_terse
    Txt_and_json
    1000
    "/my/path/here" ;
  run_test
    "lod_ff_path"
    "detailed:txt:/my/path/here"
    lod_detailed
    Plain_text
    1000
    "/my/path/here" ;
  run_test
    "lod_ss_path"
    "detailed:999:/my/path/here"
    lod_detailed
    Txt_and_json
    999
    "/my/path/here" ;
  run_test "ff_ss_path" "txt:999:/my/path/here" None Plain_text 0 "" ;
  run_test "ff" "txt" None Plain_text 0 "" ;
  run_test "ss" "999" None Plain_text 0 "" ;
  run_test "lod" "terse" lod_terse Txt_and_json 1000 default_dir ;
  run_test "path" "/my/path/here" None Plain_text 0 ""

  let () =
  Tezt_core.Test.register
    ~__FILE__
    ~title:"Simple profiler: parse profiling config"
    ~tags:["unix"; "profiler"]
  @@ fun () ->

  test_parse_profiling_config () ;
  Tezt_core.Base.unit

let get_profiler file_name =
  let profiler = unplugged () in
  let test_profiler_instance =
    Profiler.instance
      Tezos_base_unix.Simple_profiler.auto_write_to_txt_and_json_file (file_name, Profiler.Detailed, 10)
  in
  plug profiler test_profiler_instance ;
  profiler

let run_test_with_profiler test_name test_fn =
  let file_name =
    Temp.file ("output_test_simple_profiling_" ^ test_name ^ ".txt")
  in
  let json_file =
    Temp.file ("output_test_simple_profiling_" ^ test_name ^ ".txt.json")
  in
  let profiler = get_profiler file_name in

  test_fn profiler ;
  Log.info "\nProfiling result for %s" test_name ;
  Log.info "==================================" ;
  check_file_content file_name ;
  Log.info "==================================" ;
  Log.info "JSON log: %s" json_file

let () =
  Tezt_core.Regression.register
    ~__FILE__
    ~title:"Simple profiler: basic profiler test"
    ~tags:["unix"; "profiler"]
  @@ fun () ->
  run_test_with_profiler "test70" test70 ;
  Tezt_core.Base.unit

let () =
  Tezt_core.Regression.register
    ~__FILE__
    ~title:"Simple profiler: all profiler actions"
    ~tags:["unix"; "profiler"]
  @@ fun () ->
  run_test_with_profiler "test_actions" test_profiler_actions ;

  Tezt_core.Base.unit
