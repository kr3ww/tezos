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
module Block = Block_services.Empty

let simulate_operation = RPC.Scripts.S.simulate_operation

let constants = Protocol.Constants_services.S.all

let genesis_info = RPC.Sc_rollup.S.genesis_info

let sc_rollups_inbox = RPC.Sc_rollup.S.inbox

let counter = Contract_services.External_S.counter

let manager_key = Contract_services.External_S.manager_key

let last_cemented_commitment_hash_with_level =
  RPC.Sc_rollup.S.last_cemented_commitment_hash_with_level

let kind = RPC.Sc_rollup.S.kind

let last_whitelist_update = RPC.Sc_rollup.S.last_whitelist_update

let whitelist = RPC.Sc_rollup.S.whitelist

let block_prefix = Block.path

module Fake_directory = Make_directory (struct
  type prefix = Block_services.prefix

  let prefix = block_prefix

  type context = Node_context.rw

  type subcontext =
    Node_context.rw * Block_services.chain * Block_services.block

  let context_of_prefix node_context (((), chain), block) =
    Lwt_result.return (node_context, chain, block)
end)

let proxy_service0 service (node_ctxt, chain, block) query input =
  let open Lwt_result_syntax in
  let service =
    Tezos_rpc.Service.prefix block_prefix (Tezos_rpc.Service.subst0 service)
  in
  let*! result =
    Tezos_rpc.Context.make_call2
      service
      node_ctxt.Node_context.cctxt
      chain
      block
      query
      input
  in
  match result with
  | Error err -> Tezos_rpc.Answer.fail err
  | Ok result -> Tezos_rpc.Answer.return result

let proxy_service1 service (node_ctxt, chain, block) arg query input =
  let open Lwt_result_syntax in
  let service =
    Tezos_rpc.Service.prefix block_prefix (Tezos_rpc.Service.subst1 service)
  in
  let*! result =
    Tezos_rpc.Context.make_call3
      service
      node_ctxt.Node_context.cctxt
      chain
      block
      arg
      query
      input
  in
  match result with
  | Error err -> Tezos_rpc.Answer.fail err
  | Ok result -> Tezos_rpc.Answer.return result

let () =
  Fake_directory.gen_register0 constants (proxy_service0 constants) ;
  Fake_directory.gen_register1 genesis_info (proxy_service1 genesis_info) ;
  Fake_directory.gen_register0
    sc_rollups_inbox
    (proxy_service0 sc_rollups_inbox) ;
  Fake_directory.gen_register1 counter (proxy_service1 counter) ;
  Fake_directory.gen_register1 manager_key (proxy_service1 manager_key) ;
  Fake_directory.gen_register1
    last_cemented_commitment_hash_with_level
    (proxy_service1 last_cemented_commitment_hash_with_level) ;
  Fake_directory.gen_register1 kind (proxy_service1 kind) ;
  Fake_directory.gen_register1
    last_whitelist_update
    (proxy_service1 last_whitelist_update) ;
  Fake_directory.gen_register1 whitelist (proxy_service1 whitelist) ;
  Fake_directory.gen_register0
    simulate_operation
    (proxy_service0 simulate_operation)

let directory node_context = Fake_directory.build_directory node_context
