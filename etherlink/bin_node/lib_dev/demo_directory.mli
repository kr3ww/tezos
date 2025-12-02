(*****************************************************************************)
(*                                                                           *)
(* SPDX-License-Identifier: MIT                                              *)
(* Copyright (c) 2025 Nomadic Labs <contact@nomadic-labs.com>                *)
(*                                                                           *)
(*****************************************************************************)
val register_services :
  tx_container:L2_types.demo_chain_family Services_backend_sig.tx_container ->
  unit Tezos_rpc.Directory.t
