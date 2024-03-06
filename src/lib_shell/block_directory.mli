(*****************************************************************************)
(*                                                                           *)
(* Open Source License                                                       *)
(* Copyright (c) 2018 Dynamic Ledger Solutions, Inc. <contact@tezos.com>     *)
(* Copyright (c) 2019-2021 Nomadic Labs, <contact@nomadic-labs.com>          *)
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

val build_raw_rpc_directory :
  (module Block_services.PROTO) ->
  (module Registered_protocol.T) ->
  (Store.chain_store * Store.Block.t) Tezos_rpc.Directory.directory

val build_rpc_directory :
  Store.chain_store -> Block_services.block -> 'a Tezos_rpc.Directory.t Lwt.t

module Make (Proto : Block_services.PROTO) (Next_proto : Registered_protocol.T) : sig
  module Block_services :
      module type of Block_services.Make (Proto) (Next_proto)

  module S = Block_services.S

  val convert_with_metadata :
    Chain_id.t ->
    Operation.t ->
    Block_validation.operation_metadata ->
    Block_services.operation

  val convert_without_metadata :
    Chain_id.t -> Operation.t -> Block_services.operation

  val operations_without_metadata :
    Store.chain_store ->
    Store.Block.t ->
    (Block_services.operation trace trace, 'a) result Lwt.t

  val operations :
    Store.chain_store ->
    Store.Block.t ->
    (Block_services.operation trace trace, 'a) result Lwt.t

  val force_operation_metadata :
    Chain_id.t ->
    Store.chain_store ->
    Store.Block.t ->
    (Block_validation.operation_metadata trace trace, tztrace) result Lwt.t

  val block_metadata :
    Store.chain_store ->
    Store.Block.t ->
    (Block_services.block_metadata, tztrace) result Lwt.t

  val block_info :
    force_metadata:bool ->
    metadata:[< `Always | `Never] option ->
    Store.chain_store ->
    Store.Block.t ->
    (Block_services.block_info, tztrace) result Lwt.t
end
