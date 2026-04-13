(*****************************************************************************)
(*                                                                           *)
(* SPDX-License-Identifier: MIT                                              *)
(* Copyright (c) 2025 Nomadic Labs <contact@nomadic-labs.com>                *)
(*                                                                           *)
(*****************************************************************************)

val transaction_hashes :
  chain_family:'f L2_types.chain_family ->
  Blueprint_types.with_events ->
  Ethereum_types.hash list tzresult
