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

let get ctxt = 
  let open Lwt_result_syntax in
  let*! exists = Storage.Counter_storage.mem ctxt in
  match exists with
  | true -> Storage.Counter_storage.get ctxt (*this is always true*)
  | false -> Lwt.return @@ Ok Z.zero  (*todo: Need to decide if this returns 0 or an error*)

let get_or_init ctxt = 
  let open Lwt_syntax in
  let* res = Storage.Counter_storage.get ctxt in
  match res with
  | Ok value -> Lwt.return (value, ctxt)
  | Error _ -> let* init = Storage.Counter_storage.init ctxt Z.zero in
      match init with
      | Ok init -> Lwt.return (Z.zero, init)
      | Error _ -> assert false

let increment_or_init ctxt value = 
  let open Lwt_syntax in
    let* new_ctxt = Storage.Counter_storage.add ctxt value in
      let* value = Storage.Counter_storage.get new_ctxt in
        match value with
        | Ok value -> Lwt.return (value, new_ctxt)
        | Error _ -> assert false