(*****************************************************************************)
(*                                                                           *)
(* SPDX-License-Identifier: MIT                                              *)
(* SPDX-FileCopyrightText: 2024 Nomadic Labs <contact@nomadic-labs.com>      *)
(*                                                                           *)
(*****************************************************************************)

include Tezos_profilers.Shell_profilers

let all_profilers =
  [
    ("mempool", mempool_profiler);
    ("store", store_profiler);
    ("chain_validator", chain_validator_profiler);
    ("block_validator", block_validator_profiler);
    ("peer_validator", peer_validator_profiler);
    ("merge", merge_profiler);
    ("p2p_reader", p2p_reader_profiler);
    ("requester", requester_profiler);
    ("rpc_server", rpc_server_profiler);
  ]

let activate_all ~profiler_maker =
  List.iter
    (fun (name, profiler) -> Profilers.activate name profiler profiler_maker)
    all_profilers
