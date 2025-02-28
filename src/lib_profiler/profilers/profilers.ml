(*****************************************************************************)
(*                                                                           *)
(* SPDX-License-Identifier: MIT                                              *)
(* SPDX-FileCopyrightText: 2025 Nomadic Labs <contact@nomadic-labs.com>      *)
(*                                                                           *)
(*****************************************************************************)

module Shell_profilers = Shell_profilers
module RPC_profilers = RPC_profilers
module Baking_profilers = Baking_profilers
module Environment_profilers = Environment_profilers

let create_reset_block_section =
  Profiler.section_maker Block_hash.equal Block_hash.to_b58check

let activate name profiler profiler_maker =
  match profiler_maker ~name with
  | Some instance -> Profiler.plug profiler instance
  | None -> ()
