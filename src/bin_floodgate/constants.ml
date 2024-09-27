(*****************************************************************************)
(*                                                                           *)
(* SPDX-License-Identifier: MIT                                              *)
(* SPDX-FileCopyrightText: 2024 Functori <contact@functori.com>              *)
(* SPDX-FileCopyrightText: 2024 Nomadic Labs <contact@nomadic-labs.com>      *)
(*                                                                           *)
(*****************************************************************************)

let desired_number_of_accounts = 338

let base_fee_per_gas = Z.(to_int (pow (of_int 2) 56))

let bootstrap_balance = Z.of_string "10000000000000000000000000000000000000"

let receiver_account_addr = "0x6a6b7F2e2f733289aee5485465F96f285033f237"

let flood_transaction_amount = Z.one

let chain_id = 1337

let gas_limit = 100_000

let max_batch_length = 338

let number_of_indices = 16
