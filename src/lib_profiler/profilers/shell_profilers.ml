(*****************************************************************************)
(*                                                                           *)
(* SPDX-License-Identifier: MIT                                              *)
(* SPDX-FileCopyrightText: 2025 Nomadic Labs <contact@nomadic-labs.com>      *)
(*                                                                           *)
(*****************************************************************************)

open Tezos_profiler.Profiler

let mempool_profiler = unplugged ()

let store_profiler = unplugged ()

(** [merge_profiler] needs to be distinct from {!store_profiler} because
    {!Block_store.merge_stores} creates an asynchronous thread where
    [merge_profiler] is used. *)
let merge_profiler = unplugged ()

let chain_validator_profiler = unplugged ()

let block_validator_profiler = unplugged ()

let peer_validator_profiler = unplugged ()

let rpc_server_profiler = unplugged ()

let p2p_reader_profiler = unplugged ()

let requester_profiler = unplugged ()
