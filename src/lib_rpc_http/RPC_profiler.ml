(*****************************************************************************)
(*                                                                           *)
(* SPDX-License-Identifier: MIT                                              *)
(* Copyright (c) 2023 Marigold, <contact@marigold.dev>                       *)
(*                                                                           *)
(*****************************************************************************)

include Profilers.RPC_profilers

let init profiler_maker =
  Profilers.activate "rpc_client" rpc_client_profiler profiler_maker
