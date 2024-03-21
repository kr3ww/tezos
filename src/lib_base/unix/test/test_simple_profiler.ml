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

(* "        378      0    378    378" *)
let replace_variables string =
  let replacements =
    [
      ( "     [\\d ]{2}\\d    [\\d ]{2}\\d    [\\d ]{2}\\d    [\\d ]{2}\\d ",
        "[DUR_OWN_END]" );
      ("\\+\\d{1,3}\\.\\d{3}ms", "[PROF]");
      ("  +\\+?\\d{1,3}\\.\\d{3}ms *\\d*%?", "[PROF]");
      ("20\\d{2}-\\d{2}-\\d{2}T\\d{2}:\\d{2}:\\d{2}\\.\\d{3}", "[TIMESTAMP]");
      ("\\[[ \\dx]{56,80}\\]", "[SLOTS]");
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
  let tag = "sleep10ms" in
  Profiler.record profiler tag ;
  Log.info "%s" tag ;
  Unix.sleepf 0.01 ;
  noop profiler ;
  Profiler.stop profiler

let sleep70ms profiler =
  let tag = "sleep70" in
  Profiler.record profiler tag ;
  Log.info "%s" tag ;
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
  let a_seq = "a_seq" in
  let b_seq = "b_seq" in
  let b_a_seq = "b_a_seq" in
  let b_b_seq = "b_b_seq" in
  let* () = Profiler.record_s profiler a_seq (fun () -> slp a_seq profiler) in
  let* () =
    Profiler.record_s profiler b_seq (fun () ->
        let* () =
          Profiler.record_s profiler b_a_seq (fun () -> slp b_a_seq profiler)
        in
        let* () =
          Profiler.record_s profiler b_b_seq (fun () -> slp b_b_seq profiler)
        in
        slp b_seq profiler)
  in
  return_unit

let aggregates profiler =
  let a_aggr = "a_aggr" in
  let b_aggr = "b_aggr" in
  let a_a_aggr = "a_a_aggr" in
  let a_b_aggr = "a_b_aggr" in
  let a_c_aggr = "a_c_aggr" in
  let a_a_a_aggr = "a_a_a_aggr" in
  let* () =
    Profiler.aggregate_s profiler a_aggr (fun () -> slp a_aggr profiler)
  in
  let* () =
    Profiler.aggregate_s profiler b_aggr (fun () -> slp b_aggr profiler)
  in
  let* () =
    Profiler.aggregate_s profiler a_aggr (fun () ->
        let* () =
          Profiler.aggregate_s profiler a_a_aggr (fun () ->
              slp a_a_aggr profiler)
        in
        let* () =
          Profiler.aggregate_s profiler a_b_aggr (fun () ->
              slp a_b_aggr profiler)
        in
        let* () =
          Profiler.aggregate_s profiler a_c_aggr (fun () ->
              slp a_c_aggr profiler)
        in
        slp a_aggr profiler)
  in
  let* () =
    Profiler.aggregate_s profiler a_aggr (fun () ->
        let* () =
          Profiler.aggregate_s profiler a_a_aggr (fun () ->
              Profiler.aggregate_s profiler a_a_a_aggr (fun () ->
                  slp a_a_a_aggr profiler))
        in
        slp a_aggr profiler)
  in
  return_unit

let buggy_aggregates profiler =
  let bug_aggr_a = "bug_aggr_a" in
  let bug_aggr_b = "bug_aggr_b" in
  let bug_aggr_b_a = "bug_aggr_b_a" in
  let bug_aggr_b_b = "bug_aggr_b_b" in

  let t1 =
    Profiler.aggregate_s profiler bug_aggr_a (fun () -> slp bug_aggr_a profiler)
  in
  let t2 =
    Profiler.aggregate_s profiler bug_aggr_b (fun () ->
        let* () = slp bug_aggr_b_a profiler in
        slp bug_aggr_b_b profiler)
  in
  Lwt.join [t1; t2]

let spans profiler =
  let span1 = "span1" in
  let span2 = "span2" in
  let inner1 = "inner1" in
  let inner2 = "inner2" in
  let inner11 = "inner1/1" in
  let inner12 = "inner1/2" in
  let inner21 = "inner2/1" in
  let inner22 = "inner2/2" in
  let t1 = Profiler.span_s profiler [span1] (fun () -> slp span1 profiler) in
  let t2 =
    Profiler.span_s profiler [span2; inner1] (fun () ->
        let* () = slp (span2 ^ ", " ^ inner11) profiler in
        slp (span2 ^ ", " ^ inner12) profiler)
  in
  let t3 =
    Profiler.span_s profiler [span2; inner2] (fun () ->
        let* () = slp (span2 ^ ", " ^ inner21) profiler in
        slp (span2 ^ ", " ^ inner22) profiler)
  in
  Lwt.join [t1; t2; t3]

let sequences_with_mark_and_stamp profiler =
  let a_seq = "a_seq" in
  let b_seq = "b_seq" in
  let b_a_seq = "b_a_seq" in
  let b_b_seq = "b_b_seq" in
  let mark = "mark" in
  let stamp = "stamp" in
  let* () = Profiler.record_s profiler a_seq (fun () -> slp a_seq profiler) in
  let* () =
    Profiler.record_s profiler b_seq (fun () ->
        let* () =
          Profiler.record_s profiler b_a_seq (fun () -> slp b_a_seq profiler)
        in
        let () = List.iter (fun _ -> Profiler.mark profiler [mark]) (1 -- 10) in
        let () = Profiler.stamp profiler stamp in
        let* () =
          Profiler.record_s profiler b_b_seq (fun () -> slp b_b_seq profiler)
        in
        let () = List.iter (fun _ -> Profiler.mark profiler [mark]) (1 -- 10) in
        let () = Profiler.stamp profiler stamp in
        slp b_seq profiler)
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

let get_wall (Span s) = s.wall

let node_data_to_string nd =
  Format.asprintf
    "{cnt=%d %4.3f - %-4.3f agg=%-3.3f}"
    nd.count
    nd.start.wall
    nd.finish.wall
    (get_wall nd.agg_dur)

let node_data_list_to_string data_list =
  List.fold_left
    (fun acc nd -> acc ^ "::" ^ node_data_to_string nd)
    ""
    data_list

let trace_node_data_list s nd =
  let msg = node_data_list_to_string nd in
  Log.info "%20s: %s" s msg

let test_merge_data_lists () =
  let open Simple_profiler in
  Log.info "TEST: test_merge_data_lists\n" ;
  let run_test test_name l1 l2 max_range expected =
    Log.info "max_range=%.0f" max_range ;
    trace_node_data_list "1" l1 ;
    trace_node_data_list "2" l2 ;
    let res_list = merge_data_lists l1 l2 max_range in
    trace_node_data_list "expected" expected ;
    trace_node_data_list test_name res_list ;
    Log.info "" ;
    Check.(
      (node_data_list_to_string res_list = node_data_list_to_string expected)
        string
        ~error_msg:(Printf.sprintf "%s: Expected %%R, got %%L" test_name)
        ~__LOC__)
  in

  (* Define some sample node_data *)
  let t0 = {wall = 0.0; cpu = 0.0} in
  let t1 = {wall = 0.1; cpu = 0.1} in
  let t2 = {wall = 0.2; cpu = 0.2} in
  let t3 = {wall = 0.3; cpu = 0.3} in
  let t4 = {wall = 1.4; cpu = 1.4} in
  let t5 = {wall = 1.5; cpu = 1.5} in

  (* Define test cases for slot size 1000 *)
  let nd1 = {count = 1; agg_dur = Span t0; start = t1; finish = t2} in
  let res = {count = 2; agg_dur = Span t0; start = t1; finish = t2} in
  run_test "test_identical" [nd1] [nd1] 1000.0 [res] ;

  let nd1 = {count = 1; agg_dur = Span t0; start = t1; finish = t2} in
  let nd2 = {count = 1; agg_dur = Span t0; start = t1; finish = t3} in
  let res = {count = 2; agg_dur = Span t0; start = t1; finish = t3} in
  run_test "test_start_identical" [nd1] [nd2] 1000.0 [res] ;

  let nd1 = {count = 1; agg_dur = Span t1; start = t1; finish = t2} in
  let nd2 = {count = 1; agg_dur = Span t1; start = t4; finish = t5} in
  run_test "test_join_new_old" [nd1] [nd2] 1000.0 [nd2; nd1] ;
  run_test "test_join_old_new" [nd2] [nd1] 1000.0 [nd2; nd1] ;
  run_test "test_join_[]_right" [nd2; nd1] [] 1000.0 [nd2; nd1] ;
  run_test "test_join_[]_left" [] [nd2; nd1] 1000.0 [nd2; nd1] ;

  let nd1 = {count = 1; agg_dur = Span t1; start = t1; finish = t5} in
  let res = {count = 2; agg_dur = Span t2; start = t1; finish = t5} in
  run_test "test_big_identical" [nd1] [nd1] 1000.0 [res] ;

  let nd1 = {count = 1; agg_dur = Span t1; start = t1; finish = t4} in
  let nd2 = {count = 1; agg_dur = Span t2; start = t1; finish = t5} in
  let res = {count = 2; agg_dur = Span t3; start = t1; finish = t5} in
  run_test "test_big_start_identical1" [nd2] [nd1] 1000.0 [res] ;
  run_test "test_big_start_identical2" [nd1] [nd2] 1000.0 [res] ;

  let nd1 = {count = 1; agg_dur = Span t1; start = t1; finish = t2} in
  let nd2 = {count = 1; agg_dur = Span t1; start = t2; finish = t4} in
  let nd3 = {count = 1; agg_dur = Span t1; start = t3; finish = t4} in
  let nd4 = {count = 1; agg_dur = Span t1; start = t2; finish = t3} in
  let nd5 = {count = 1; agg_dur = Span t0; start = t4; finish = t5} in
  let nd6 = {count = 2; agg_dur = Span t2; start = t1; finish = t3} in
  let res = {count = 2; agg_dur = Span t2; start = t2; finish = t4} in
  run_test "test_join1" [nd3] [nd1] 1000.0 [nd3; nd1] ;
  run_test "test_merge1" [nd4] [nd1] 1000.0 [nd6] ;
  run_test "test_merge2" [nd3] [nd2] 1000.0 [res] ;
  run_test "test_norm1" [nd3; nd2] [] 1000.0 [res] ;

  run_test "test_l1" [nd3; nd1] [nd5; nd2] 1000.0 [nd5; res; nd1] ;
  run_test "test_l2" [nd3; nd2] [nd5; nd1] 1000.0 [nd5; res; nd1] ;
  run_test "test_l3" [nd3] [nd5; nd2; nd1] 1000.0 [nd5; res; nd1] ;
  run_test "test_l4" [nd2] [nd5; nd3; nd1] 1000.0 [nd5; res; nd1] ;

  (* Define test cases for slot size 500 *)
  let nd1 = {count = 1; agg_dur = Span t0; start = t1; finish = t2} in
  let res = {count = 2; agg_dur = Span t0; start = t1; finish = t2} in
  run_test "test_identical" [nd1] [nd1] 500.0 [res] ;

  let nd1 = {count = 1; agg_dur = Span t0; start = t1; finish = t2} in
  let nd2 = {count = 1; agg_dur = Span t0; start = t1; finish = t3} in
  let res = {count = 2; agg_dur = Span t0; start = t1; finish = t3} in
  run_test "test_start_identical" [nd1] [nd2] 500.0 [res] ;

  let nd1 = {count = 1; agg_dur = Span t1; start = t1; finish = t2} in
  let nd2 = {count = 1; agg_dur = Span t1; start = t4; finish = t5} in
  run_test "test_join_new_old" [nd1] [nd2] 500.0 [nd2; nd1] ;
  run_test "test_join_old_new" [nd2] [nd1] 500.0 [nd2; nd1] ;
  run_test "test_join_[]_right" [nd2; nd1] [] 500.0 [nd2; nd1] ;
  run_test "test_join_[]_left" [] [nd2; nd1] 500.0 [nd2; nd1] ;

  let nd1 = {count = 1; agg_dur = Span t1; start = t1; finish = t5} in
  let res = {count = 2; agg_dur = Span t2; start = t1; finish = t5} in
  run_test "test_big_identical" [nd1] [nd1] 500.0 [res] ;

  let nd1 = {count = 1; agg_dur = Span t1; start = t1; finish = t4} in
  let nd2 = {count = 1; agg_dur = Span t2; start = t1; finish = t5} in
  let res = {count = 2; agg_dur = Span t3; start = t1; finish = t5} in
  run_test "test_big_start_identical1" [nd2] [nd1] 500.0 [res] ;
  run_test "test_big_start_identical2" [nd1] [nd2] 500.0 [res] ;

  let nd1 = {count = 1; agg_dur = Span t1; start = t1; finish = t2} in
  let nd2 = {count = 1; agg_dur = Span t1; start = t2; finish = t4} in
  let nd3 = {count = 1; agg_dur = Span t1; start = t3; finish = t4} in
  let nd4 =
    {
      count = 1;
      agg_dur = Span {wall = 0.100; cpu = 0.0};
      start = t2;
      finish = t3;
    }
  in
  let nd5 = {count = 1; agg_dur = Span t0; start = t4; finish = t5} in
  let res = {count = 2; agg_dur = Span t2; start = t2; finish = t4} in
  run_test "test_join1" [nd3] [nd1] 500.0 [nd3; nd1] ;
  run_test "test_join2" [nd4] [nd1] 50.0 [nd4; nd1] ;
  run_test "test_merge" [nd3] [nd2] 500.0 [res] ;
  run_test "test_norm1" [nd3; nd2] [] 500.0 [res] ;

  run_test "test_l1" [nd3; nd1] [nd5; nd2] 500.0 [nd5; res; nd1] ;
  run_test "test_l2" [nd3; nd2] [nd5; nd1] 500.0 [nd5; res; nd1] ;
  run_test "test_l3" [nd3] [nd5; nd2; nd1] 500.0 [nd5; res; nd1] ;
  run_test "test_l4" [nd2] [nd5; nd3; nd1] 500.0 [nd5; res; nd1]

let pp_line_res_to_string used_slots str =
  Format.asprintf "{%d|%s}" used_slots str

let trace_pp_line_res header (used_slots, str) =
  let s = pp_line_res_to_string used_slots str in
  Log.info "%16s: %s" header s

let test_pp_line () =
  let open Simple_profiler in
  Log.info "TEST: test_pp_line\n" ;
  let run_test test_name t_top t_par data_list dur_children min_slots slot_size
      expected =
    Log.info "%5s %.3f" "t_top" t_top.wall ;
    Log.info "%5s %.3f" "t_par" t_par.wall ;
    Log.info "data_list=%s" (node_data_list_to_string data_list) ;
    let buf = Buffer.create 2000 in
    let ppf = Format.formatter_of_buffer buf in
    trace_pp_line_res "expected" expected ;
    let used_slots =
      pp_line
        1
        ppf
        "id"
        t_top
        t_par
        data_list
        dur_children
        min_slots
        (float_of_int slot_size)
    in
    let res = Buffer.contents buf in
    trace_pp_line_res test_name (used_slots, res) ;
    Log.info "" ;
    let exp_slots, exp_str = expected in
    Check.(
      (pp_line_res_to_string used_slots res
      = pp_line_res_to_string exp_slots exp_str)
        string
        ~error_msg:(Printf.sprintf "%s: Expected %%R, got %%L" test_name)
        ~__LOC__)
  in
  let initial = initial_time in
  let t_top = {wall = 1710329821.000; cpu = 0.807} in
  let t_par = {wall = t_top.wall +. 0.1; cpu = t_top.cpu +. 0.1} in

  (* Define some sample node_data *)
  let s1 = {wall = 0.1; cpu = 0.1} in
  let s2 = {wall = 0.2; cpu = 0.3} in
  let s3 = {wall = 0.3; cpu = 0.3} in
  let s8 = {wall = 0.8; cpu = 0.8} in
  let s9 = {wall = 5.9; cpu = 5.9} in
  let t1 = t_par +* s8 in
  let t2 = t1 +* s1 in
  let t2 = t2 +* s2 in
  let t3 = t2 +* s3 in
  let t4 = t3 +* s8 in
  let t5 = t4 +* s8 in
  let t6 = t5 +* s8 +* s3 in
  let t7 = t6 +* s2 in
  let t8 = t7 +* s9 in
  let t9 = t8 +* s9 +* s9 in
  let nd1 = {count = 1; agg_dur = Span s1; start = t1; finish = t2} in
  let nd2 = {count = 1; agg_dur = Span s3; start = t3; finish = t4} in
  let nd3 = {count = 1; agg_dur = Span s2; start = t4; finish = t5} in
  let nd4 = {count = 1; agg_dur = Span s2; start = t6; finish = t7} in
  let nd5 = {count = 1; agg_dur = Span s9; start = t7; finish = t8} in
  let nd6 = {count = 1; agg_dur = Span s9; start = t8; finish = t9} in

  let res =
    "  id \
     ........................................................................... \
     0          0      0      0      0  [    0    0    0    0    0    0    \
     0    0    0    0 ] "
  in
  run_test "initial_time_1s" initial initial [] zero_time 10 1000 (10, res) ;
  let res =
    "  id \
     ........................................................................... \
     1        300    100    200   1200  [  100  200    0    0    0    0    \
     0    0    0    0 ] +799.999ms"
  in
  run_test "record_1s" t_top t_par [nd1] zero_time 10 1000 (10, res) ;
  let res =
    "  id \
     ........................................................................... \
     3       1300    600    700   4400  [  100  700  300    0  200    0    \
     0    0    0    0 ] +799.999ms"
  in
  run_test "aggr_1s" t_top t_par [nd4; nd2; nd1] zero_time 10 1000 (10, res) ;
  let res =
    "  id \
     ........................................................................... \
     2       6700   6100    600  10300  [    0  500  300    0  600 1000 1000 \
     1000 1000 1000  300 ] +299.999ms"
  in
  run_test "long_1s" t_top t2 [nd5; nd2] (Span s1) 10 1000 (11, res) ;
  let res =
    "  id \
     ........................................................................... \
     0          0      0      0      0  [    0    0    0    0    0    0    \
     0    0    0    0 ] "
  in
  run_test "initial_250" initial initial [] zero_time 10 250 (10, res) ;
  let res =
    "  id \
     ........................................................................... \
     1        300    100    200   1200  [    0    0    0  100  200    0    \
     0    0    0    0 ] +799.999ms"
  in
  run_test "record_250" t_top t_par [nd1] zero_time 10 250 (10, res) ;
  let res =
    "  id \
     ........................................................................... \
     2       1100    400    700   2300  [    0    0    0  100  200    0  250  \
     250  250   50 ] +799.999ms"
  in
  run_test "aggr_250" t_top t_par [nd2; nd1] zero_time 10 250 (10, res) ;
  let res =
    "  id \
     ........................................................................... \
     2       1600    400   1200   3100  [    0    0    0    0    0    0  250  \
     250  250  250  250  250  100 ] +299.999ms"
  in
  run_test "long_250" t_top t2 [nd3; nd2] (Span s1) 10 250 (13, res) ;
  let res =
    "  id \
     ........................................................................... \
     0          0      0      0      0  [    0    0    0    0    0    0    \
     0    0    0    0 ] "
  in
  run_test "initial_2s" initial initial [] zero_time 10 2000 (10, res) ;
  let res =
    "  id \
     ........................................................................... \
     1        300    100    200   1200  [  300    0    0    0    0    0    \
     0    0    0    0 ] +799.999ms"
  in
  run_test "record_2s" t_top t_par [nd1] zero_time 10 2000 (10, res) ;
  let res =
    "  id \
     ........................................................................... \
     3       1300    600    700   4400  [  800  300  200    0    0    0    \
     0    0    0    0 ] +799.999ms"
  in
  run_test "aggr_2s" t_top t_par [nd4; nd2; nd1] zero_time 10 2000 (10, res) ;
  let res =
    "  id \
     ........................................................................... \
     2      12600   6100   6500  22100  [  500  300    0    0    0 1700 2000 \
     2000 2000 2000 2000  100 ] +299.999ms"
  in
  run_test "long_2s" t_top t2 [nd6; nd2] (Span s1) 10 2000 (12, res)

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
    Log.info
      "%20s : %s"
      "expected"
      (parse_res_to_string exp_lod exp_file_format exp_slot_size exp_path) ;
    Log.info
      "%20s : %s\n"
      test_name
      (parse_res_to_string res_lod res_file_format res_slot_size res_path) ;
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

let () =
  Tezt_core.Test.register
    ~__FILE__
    ~title:"Simple profiler: merging aggregated data lists"
    ~tags:["unix"; "profiler"]
  @@ fun () ->
  test_merge_data_lists () ;
  Tezt_core.Base.unit

let () =
  Tezt_core.Test.register
    ~__FILE__
    ~title:"Simple profiler: pp_line printout"
    ~tags:["unix"; "profiler"]
  @@ fun () ->
  test_pp_line () ;
  Tezt_core.Base.unit

let get_profiler file_name max_range =
  let profiler = unplugged () in
  let test_profiler_instance =
    Profiler.instance
      Tezos_base_unix.Simple_profiler.auto_write_to_txt_and_json_file
      (file_name, Profiler.Detailed, max_range)
  in
  plug profiler test_profiler_instance ;
  profiler

let run_test_with_profiler test_name test_fn max_range =
  let file_name =
    Temp.file ("output_test_simple_profiling_" ^ test_name ^ ".txt")
  in
  let json_file =
    Temp.file ("output_test_simple_profiling_" ^ test_name ^ ".txt.json")
  in
  let profiler = get_profiler file_name max_range in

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
  run_test_with_profiler "test70" test70 100 ;
  Tezt_core.Base.unit

let () =
  Tezt_core.Regression.register
    ~__FILE__
    ~title:"Simple profiler: all profiler actions"
    ~tags:["unix"; "profiler"]
  @@ fun () ->
  run_test_with_profiler "test_actions" test_profiler_actions 20 ;

  Tezt_core.Base.unit
