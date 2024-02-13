(*****************************************************************************)
(*                                                                           *)
(* Open Source License                                                       *)
(* Copyright (c) 2024 Trili Tech, <contact@trili.tech>                       *)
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
    Component:    Counter_storage
    Invocation:   dune exec src/proto_alpha/lib_protocol/test/unit/main.exe \
                  -- --file test_counter_storage.ml
    Subject:      Tests for counter storage module
*)

open Protocol

let assert_equal_Z ~loc =
  Assert.equal ~loc Z.equal "Z.t's aren't equal" Z.pp_print

module Counter_storage_test = struct
  let test_initialise () =
    let open Lwt_result_syntax in
    let* ctxt = Context.default_raw_context () in
    let*! v, _ = Counter_storage.get_or_init ctxt in
    assert_equal_Z v Z.zero ~loc:__LOC__

  let test_incr n =
    let open Lwt_result_syntax in
    let* ctxt = Context.default_raw_context () in
    let*! _, new_ctxt = Counter_storage.incr_or_init ctxt n in
    let*! v, _ = Counter_storage.get_or_init new_ctxt in
    assert_equal_Z v n ~loc:__LOC__

  let test_incr_res n =
    let open Lwt_result_syntax in
    let* ctxt = Context.default_raw_context () in
    let*! n, new_ctxt = Counter_storage.incr_or_init ctxt n in
    let*! v, _ = Counter_storage.get_or_init new_ctxt in
    assert_equal_Z v n ~loc:__LOC__

  let test_incrs ns =
    let open Lwt_result_syntax in
    let rec incr_cons ns ctxt =
      match ns with
      | n :: tail ->
          let*! _, new_ctxt = Counter_storage.incr_or_init ctxt n in
          incr_cons tail new_ctxt
      | [] -> Counter_storage.get_or_init ctxt
    in
    let rec sum_cons ns cum =
      match ns with h :: t -> sum_cons t (Z.add cum h) | [] -> cum
    in
    let* ctxt = Context.default_raw_context () in
    let*! n, _ = incr_cons ns ctxt in
    assert_equal_Z (sum_cons ns Z.zero) n ~loc:__LOC__
end

let tests =
  [
    Tztest.tztest
      "initialise global counter with get_or_init to zero"
      `Quick
      Counter_storage_test.test_initialise;
    Tztest.tztest
      "initialise global counter with incr_or_init to one"
      `Quick
      (fun () -> Counter_storage_test.test_incr Z.one);
    Tztest.tztest
      "initialise global counter with incr_or_init to ten"
      `Quick
      (fun () -> Counter_storage_test.test_incr (Z.of_int 10));
    Tztest.tztest
      "increment global counter: compare result of incr with get"
      `Quick
      (fun () -> Counter_storage_test.test_incr_res (Z.of_int 6));
      
    Tztest.tztest
      "increment global counter multiple times"
      `Quick
      (fun () ->
        Counter_storage_test.test_incrs
          [Z.of_int 1; Z.of_int 9; Z.of_int 3]);
  ]

let () =
  Alcotest_lwt.run ~__FILE__ Protocol.name [("Counter_storage.ml", tests)]
  |> Lwt_main.run