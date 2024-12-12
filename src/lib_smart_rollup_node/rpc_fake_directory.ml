(*****************************************************************************)
(*                                                                           *)
(* Open Source License                                                       *)
(* Copyright (c) 2022 Nomadic Labs, <contact@nomadic-labs.com>               *)
(* Copyright (c) 2022-2023 TriliTech <contact@trili.tech>                    *)
(* Copyright (c) 2023 Functori, <contact@functori.com>                       *)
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

open Rpc_directory_helpers

module Monitor_directory = Make_directory (struct
  type prefix = unit

  let prefix = Tezos_rpc.Path.open_root

  type context = Node_context.rw

  type subcontext = Node_context.rw

  let context_of_prefix ctxt () = Lwt_result.return ctxt
end)

(* This help function takes a stream in parameter and forwards it *)
let stream_call_helper stream =
  match stream with
  | Error err -> Tezos_rpc.Answer.fail err
  | Ok (stream, stopper) ->
      let next () = Lwt_stream.get stream in
      Tezos_rpc.Answer.return_stream {next; shutdown = stopper}

let () =
  Monitor_directory.gen_register1
    Monitor_services.S.heads
    (fun node_ctxt chain query () ->
      let open Lwt_syntax in
      let* stream =
        Monitor_services.heads
          node_ctxt.cctxt
          ~protocols:query#protocols
          ~next_protocols:query#next_protocols
          chain
      in
      stream_call_helper stream)

let () =
  Monitor_directory.gen_register0
    Monitor_services.S.bootstrapped
    (fun node_ctxt () () ->
      let open Lwt_syntax in
      let* stream = Monitor_services.bootstrapped node_ctxt.cctxt in
      stream_call_helper stream)
