(*****************************************************************************)
(*                                                                           *)
(* Open Source License                                                       *)
(* Copyright (c) 2023 Trili Tech, <contact@trili.tech>                       *)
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

let get_or_init ctxt =
  let open Lwt_syntax in
  let* res = Storage.Counter_storage.get ctxt in
  match res with
  | Ok value -> Lwt.return (value, ctxt)
  | Error _ -> (
      let* init = Storage.Counter_storage.add ctxt Z.zero in
      Lwt.return (Z.zero, init))

let incr_or_init ctxt value = 
  let open Lwt_syntax in
  let* res = Storage.Counter_storage.get ctxt in
  match res with
  | Ok (v) -> 
    let new_v = Z.add v value in
    let* update_res = Storage.Counter_storage.add ctxt new_v in
    Lwt.return(new_v, update_res)
  | Error _ -> 
    let* update_res = Storage.Counter_storage.add ctxt value in
    Lwt.return(value, update_res)

  