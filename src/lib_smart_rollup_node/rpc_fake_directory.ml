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

module Block = Block_services.Empty

let block_prefix = Block.path

module Block_directory = Make_directory (struct
  type prefix = Block_services.prefix

  let prefix = block_prefix

  type context = Node_context.rw

  type subcontext =
    Node_context.rw * Block_services.chain * Block_services.block

  let context_of_prefix ctxt (((), chain), block) =
    Lwt_result.return (ctxt, chain, block)
end)

let block_proxy_service0 service (node_ctxt, chain, block) query () =
  let service = Tezos_rpc.Service.prefix block_prefix service in
  Tezos_rpc.Context.make_call2
    service
    node_ctxt.Node_context.cctxt
    chain
    block
    query
    ()

let block_proxy_service1 service (node_ctxt, chain, block) param query () =
  let service = Tezos_rpc.Service.prefix block_prefix service in
  Tezos_rpc.Context.make_call3
    service
    node_ctxt.Node_context.cctxt
    chain
    block
    param
    query
    ()

let () =
  Block_directory.register0
    Block.S.Header.shell_header
    (block_proxy_service0 Block.S.Header.shell_header)

let () =
  Block_directory.register0
    Block.S.protocols
    (block_proxy_service0 Block.S.protocols)

let () =
  Block_directory.register0 Block.S.info (block_proxy_service0 Block.S.info)

let () =
  Block_directory.register0 Block.S.hash (block_proxy_service0 Block.S.hash)

let () =
  Block_directory.register0
    Block.S.Operation_hashes.operation_hashes
    (block_proxy_service0 Block.S.Operation_hashes.operation_hashes)

let () =
  Block_directory.register1
    Block.S.Operations.operations_in_pass
    (block_proxy_service1 Block.S.Operations.operations_in_pass)

let () =
  Block_directory.register1
    Block.S.Operation_hashes.operation_hashes_in_pass
    (block_proxy_service1 Block.S.Operation_hashes.operation_hashes_in_pass)

module Chain_directory = Make_directory (struct
  type prefix = Chain_services.prefix

  let prefix = Chain_services.path

  type context = Node_context.rw

  type subcontext = Node_context.rw * Chain_services.chain

  let context_of_prefix node_ctxt ((), chain) =
    Lwt_result.return (node_ctxt, chain)
end)

let () =
  Chain_directory.register0
    Chain_services.S.chain_id
    (fun (node_ctxt, chain) () () ->
      Chain_services.chain_id node_ctxt.cctxt ~chain ())

module Injection_directory = Make_directory (struct
  type prefix = unit

  let prefix = Tezos_rpc.Path.open_root

  type context = Node_context.rw

  type subcontext = Node_context.rw

  let context_of_prefix node_context () = Lwt_result.return node_context
end)

let () =
  Injection_directory.register0
    Shell_services.Injection.S.operation
    (fun node_ctxt query input ->
      Shell_services.Injection.operation
        node_ctxt.Node_context.cctxt
        ~async:query#async
        ?chain:query#chain
        input)

let build_directory node_context =
  let open Tezos_rpc in
  List.fold_left
    (fun dir f -> Directory.merge dir (f node_context))
    Directory.empty
    [
      Monitor_directory.build_directory;
      Block_directory.build_directory;
      Chain_directory.build_directory;
      Injection_directory.build_directory;
    ]
