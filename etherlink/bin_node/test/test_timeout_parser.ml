(*****************************************************************************)
(*                                                                           *)
(* Open Source License                                                       *)
(* Copyright (c) 2024 Nomadic Labs <contact@nomadic-labs.com>                *)
(*                                                                           *)
(* Permission is hereby granted, free of charge, to any person obtaining a   *)
(* copy of this software and associated documentation files (the "Software"),*)
(* to deal in the Software without restriction, including without limitation *)
(* the rights to use, copy, modify, merge, publish, distribute, sublicense,  *)
(* and/or sell copies of the Software, and to permit persons to whom the     *)
(* Software is furnished to do so, subject to the following conditions:      *)
(*                                                                           *)
(* The above copyright notice and this permission notice shall be included   *)
(* in all copies or substantial portions of the Software.                    *)
(*                                                                           *)
(* THE SOFTWARE IS PROVIDED "AS IS", WITHOUT WARRANTY OF ANY KIND, EXPRESS OR*)
(* IMPLIED, INCLUDING BUT NOT LIMITED TO THE WARRANTIES OF MERCHANTABILITY,  *)
(* FITNESS FOR A PARTICULAR PURPOSE AND NONINFRINGEMENT. IN NO EVENT SHALL   *)
(* THE AUTHORS OR COPYRIGHT HOLDERS BE LIABLE FOR ANY CLAIM, DAMAGES OR OTHER*)
(* LIABILITY, WHETHER IN AN ACTION OF CONTRACT, TORT OR OTHERWISE, ARISING   *)
(* FROM, OUT OF OR IN CONNECTION WITH THE SOFTWARE OR THE USE OR OTHER       *)
(* DEALINGS IN THE SOFTWARE.                                                 *)
(*                                                                           *)
(*****************************************************************************)

(** Testing
    -------
    Component:    Bin_evm_node
    Invocation:   dune exec etherlink/bin_node/test/main.exe -- --file test_timeout_parser.ml
    Subject:      Tests for the timeout parser of debug_trace*
*)

type duration = {h : int; m : int; s : int; ms : int}

let duration_to_string compressed d =
  let pp unit ppf d =
    if d = 0 && compressed then () else Format.fprintf ppf "%d%s" d unit
  in
  Format.asprintf
    "%a%a%a%a"
    (pp "h")
    d.h
    (pp "m")
    d.m
    (pp "s")
    d.s
    (pp "ms")
    d.ms

let gen_duration =
  let open QCheck2.Gen in
  let* h = nat in
  let* m = nat in
  let* s = nat in
  let* ms = nat in
  return {h; m; s; ms}

let duration_to_seconds d =
  let seconds = (d.h * 3600) + (d.m * 60) + d.s in
  float_of_int seconds +. (float_of_int d.ms /. 1000.)

let test_parser =
  let name, speed, run =
    QCheck_alcotest.to_alcotest
      (QCheck2.Test.make ~name:"test parsing" gen_duration (fun d ->
           let duration_compressed = duration_to_string true d in
           let duration = duration_to_string false d in
           let seconds = duration_to_seconds d in
           let parsed_seconds_compressed =
             Evm_node_lib_dev_encoding.Tracer_types.Internal_for_tests
             .timeout_parser
               duration_compressed
           in
           let parsed_seconds =
             Evm_node_lib_dev_encoding.Tracer_types.Internal_for_tests
             .timeout_parser
               duration
           in
           assert (seconds = parsed_seconds) ;
           assert (seconds = parsed_seconds_compressed) ;
           true))
  in
  Alcotest.test_case name speed run

let tests = [("Timeout", [test_parser])]

let () = Alcotest.run ~__FILE__ "Test timeout parsing" tests
