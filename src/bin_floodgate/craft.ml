(*****************************************************************************)
(*                                                                           *)
(* SPDX-License-Identifier: MIT                                              *)
(* SPDX-FileCopyrightText: 2024 Functori <contact@functori.com>              *)
(* SPDX-FileCopyrightText: 2024 Nomadic Labs <contact@nomadic-labs.com>      *)
(*                                                                           *)
(*****************************************************************************)

let prepare_and_forge_tx ~nonce ~value ~sk ~to_ =
  let open Efunc in
  let unsigned =
    Eth.
      {
        ti_max_priority_fee = Z.of_int (Constants.base_fee_per_gas + 1);
        ti_max_fee = Z.of_int Constants.base_fee_per_gas;
        ti_value = value;
        ti_data = None;
        ti_chain_id = Constants.chain_id;
        ti_nonce = nonce;
        ti_gas_limit = Constants.gas_limit;
        ti_access_list = [];
        ti_signature = None;
        ti_to = Some to_;
        ti_max_fee_per_blob_gas = None;
        ti_blob_versioned_hashes = [];
        ti_blobs = [];
      }
  in
  let ti_signature =
    Some (Crypto.sign sk (Rope.to_string (Forge.transaction unsigned)))
  in
  Evm.of_rope @@ Forge.transaction {unsigned with ti_signature}

let craft ~from ~to_ ~value =
  let nonce = from.Account.nonce in
  Account.increment_nonce from ;
  prepare_and_forge_tx ~sk:from.secret_key ~nonce ~to_ ~value
