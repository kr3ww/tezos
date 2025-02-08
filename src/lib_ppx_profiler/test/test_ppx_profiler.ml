(*****************************************************************************)
(*                                                                           *)
(* SPDX-License-Identifier: MIT                                              *)
(* Copyright (c) 2024 Trilitech <contact@trili.tech>                         *)
(*                                                                           *)
(*****************************************************************************)

(* These examples and their [start:]/[end:] anchors need to be kept synced
   with the [/docs/developer/ppx_profiler.rst] documentation page. *)

let my_profiler = Profiler.unplugged ()

(* [start:module-declaration] *)
module Profiler = (val Profiler.wrap my_profiler)
(* [end:module-declaration] *)

module My_profiler = (val Tezos_base.Profiler.wrap my_profiler)

let some_function () = ()

let some_lwt_function () = Lwt.return_unit

let test_example_1 () =
  (*[start:profile-example-1] *)
  Profiler.aggregate_f Info ("some_function", []) @@ fun () ->
  some_function () ;

  let* _res =
    Profiler.aggregate_s Info ("some_lwt_function", []) @@ fun () ->
    some_lwt_function ()
  in
  (* [end:profile-example-1] *)
  Tezt_core.Base.unit

let test_example_2 () =
  (* [start:profile-example-2] *)
  some_function () [@profiler.aggregate_f {verbosity = Info} "some_function"] ;
  let* _res =
    (some_lwt_function
       () [@profiler.aggregate_s {verbosity = Info} "some_lwt_function"])
  in
  (* [end:profile-example-2] *)
  Tezt_core.Base.unit

let test_example_3 () =
  (* [start:profile-example-3] *)
  some_function
    ()
  [@profiler.record_f
    {verbosity = Info; profiler_module = My_profiler} "some_function"] ;
  (* [end:profile-example-3] *)
  Tezt_core.Base.unit

let test_example_4 () =
  (* [start:profile-example-4] *)
  My_profiler.record_f Info ("some_function", []) @@ fun () ->
  some_function () ;
  (* [end:profile-example-4] *)
  Tezt_core.Base.unit

let test_example_5 () =
  (* [start:profile-example-5] *)
  Profiler.stop () ;
  Profiler.record Info ("unit", []) ;
  (* [end:profile-example-5] *)
  Tezt_core.Base.unit

let test_example_6 () =
  (* [start:profile-example-6] *)
  () [@profiler.stop] [@profiler.record {verbosity = Info} "unit"] ;
  (* [end:profile-example-6] *)
  Tezt_core.Base.unit

let test_example_7 () =
  (* [start:profile-example-7] *)
  () [@profiler.stop] ;
  () [@profiler.record {verbosity = Info} "unit"] ;
  (* [end:profile-example-7] *)
  Tezt_core.Base.unit

let test_example_8 () =
  (* [start:profile-example-8] *)
  Profiler.record_f Info ("some_function", []) @@ fun () ->
  some_function () ;
  (* [end:profile-example-8] *)
  Tezt_core.Base.unit

let test_example_9 () =
  (* [start:profile-example-9] *)
  some_function () [@profiler.record_f {verbosity = Info} "some_function"] ;
  (* [end:profile-example-9] *)
  Tezt_core.Base.unit

let test_example_10 () =
  (* [start:profile-example-10] *)
  let* () =
    (some_lwt_function
       () [@profiler.aggregate_s {verbosity = Info} "some_lwt_function"])
  in
  some_function
    ()
  [@profiler.span_f
    {verbosity = Debug; profiler_module = My_profiler} ["some_function"]] ;
  (* [end:profile-example-10] *)
  Tezt_core.Base.unit

let test_example_11 () =
  (* [start:profile-example-11] *)
  let* () =
    Profiler.aggregate_s Info ("some_lwt_function", []) @@ fun () ->
    some_lwt_function ()
  in
  My_profiler.span_f Debug (["some_function"], []) @@ fun () ->
  some_function () ;
  (* [end:profile-example-11] *)
  Tezt_core.Base.unit

let () =
  Tezt_core.Regression.register
    ~__FILE__
    ~title:"Profiler: Test profiler syntax"
    ~tags:["unix"; "profiler"; "docs"]
  @@ fun () -> Tezt_core.Base.unit
