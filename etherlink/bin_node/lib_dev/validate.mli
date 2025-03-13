(*****************************************************************************)
(*                                                                           *)
(* SPDX-License-Identifier: MIT                                              *)
(* Copyright (c) 2024 Nomadic Labs <contact@nomadic-labs.com>                *)
(*                                                                           *)
(*****************************************************************************)

val validate_encoding :
  string ->
  ( Transaction.transaction * Ethereum_types.legacy_transaction_object,
    string )
  result
  tzresult
  Lwt.t

val validate_balance_and_gas :
  (module Services_backend_sig.S) ->
  string ->
  (unit, string) result tzresult Lwt.t

val partial_validate :
  (module Services_backend_sig.S) ->
  string ->
  ( Ethereum_types.quantity * Ethereum_types.legacy_transaction_object,
    string )
  result
  tzresult
  Lwt.t
