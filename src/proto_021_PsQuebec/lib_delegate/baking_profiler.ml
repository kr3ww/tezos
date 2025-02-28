(*****************************************************************************)
(*                                                                           *)
(* SPDX-License-Identifier: MIT                                              *)
(* SPDX-FileCopyrightText: 2024 Nomadic Labs <contact@nomadic-labs.com>      *)
(*                                                                           *)
(*****************************************************************************)

include Profilers.Baking_profilers

(* This environment profiler was added to get insights on the signature checking. *)
let environment_profiler =
  Tezos_protocol_environment.Environment_profiler.environment_profiler

let all_profilers =
  [
    ("nonce", nonce_profiler);
    ("op_worker", operation_worker_profiler);
    ("node_rpc", node_rpc_profiler);
    ("baker", baker_profiler);
    ("baker", environment_profiler);
  ]

let activate_all ~profiler_maker =
  List.iter
    (fun (name, profiler) -> Profilers.activate name profiler profiler_maker)
    all_profilers
