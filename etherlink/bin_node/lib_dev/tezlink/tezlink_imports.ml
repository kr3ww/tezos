(*****************************************************************************)
(*                                                                           *)
(* SPDX-License-Identifier: MIT                                              *)
(* Copyright (c) 2025 Nomadic Labs <contact@nomadic-labs.com>                *)
(*                                                                           *)
(*****************************************************************************)

module Imported_protocol = Tezos_protocol_022_PsRiotum.Protocol
module Imported_protocol_plugin = Tezos_protocol_plugin_022_PsRiotum
module Imported_protocol_parameters = Tezos_protocol_022_PsRiotum_parameters
module Imported_env = Tezos_protocol_environment_022_PsRiotum
module Alpha_context = Imported_protocol.Alpha_context
module Genesis_protocol = Tezos_protocol_000_Ps9mPmXa.Protocol
module Zero_protocol = Tezos_shell_services.Block_services.Fake_protocol
module Zero_block_services =
  Tezos_shell_services.Block_services.Make (Zero_protocol) (Genesis_protocol)
module Genesis_block_services =
  Tezos_shell_services.Block_services.Make
    (Genesis_protocol)
    (Imported_protocol)
module Block_services =
  Tezos_shell_services.Block_services.Make
    (Imported_protocol)
    (Imported_protocol)
