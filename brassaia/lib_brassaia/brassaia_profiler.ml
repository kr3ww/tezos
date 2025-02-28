(*****************************************************************************)
(*                                                                           *)
(* SPDX-License-Identifier: MIT                                              *)
(* SPDX-FileCopyrightText: 2025 Nomadic Labs <contact@nomadic-labs.com>      *)
(*                                                                           *)
(*****************************************************************************)

module Profiler : Tezos_profiler.Profiler.GLOBAL_PROFILER =
  (val Tezos_profiler.Profiler.wrap
         Tezos_profilers.Profilers.Shell_profilers.block_validator_profiler)

include Profiler
