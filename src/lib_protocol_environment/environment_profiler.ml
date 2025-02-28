(*****************************************************************************)
(*                                                                           *)
(* SPDX-License-Identifier: MIT                                              *)
(* SPDX-FileCopyrightText: 2024 Nomadic Labs <contact@nomadic-labs.com>      *)
(*                                                                           *)
(*****************************************************************************)

module Environment_profiler =
  (val Profiler.wrap Tezos_profilers.Environment_profilers.environment_profiler)

let context_ops_profiler = Profiler.unplugged ()

module Context_ops_profiler = (val Profiler.wrap context_ops_profiler)
