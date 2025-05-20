(*****************************************************************************)
(*                                                                           *)
(* SPDX-License-Identifier: MIT                                              *)
(* Copyright (c) 2025 Functori <contact@functori.com>                        *)
(*                                                                           *)
(*****************************************************************************)

type access_list_item = {
  address : Ethereum_types.address;
  storage_keys : Ethereum_types.hex list;
}

let access_list_item_encoding =
  let open Data_encoding in
  conv
    (fun {address; storage_keys} -> (address, storage_keys))
    (fun (address, storage_keys) -> {address; storage_keys})
    Ethereum_types.(
      obj2
        (req "address" address_encoding)
        (req "storageKeys" (list hex_encoding)))

type t = access_list_item list

let t_encoding = Data_encoding.list access_list_item_encoding

module RPC = struct
  type transaction_call_object = {
    from : Ethereum_types.address option;
    to_ : Ethereum_types.address;
    gas : Ethereum_types.quantity option;
    gas_price : Ethereum_types.quantity option;
    max_fee_per_gas : Ethereum_types.quantity option;
    max_priority_fee_per_gas : Ethereum_types.quantity option;
    value : Ethereum_types.quantity option;
    data : Ethereum_types.hex option;
  }

  let transaction_call_object_encoding =
    let open Data_encoding in
    conv
      (fun {
             from;
             to_;
             gas;
             gas_price;
             max_fee_per_gas;
             max_priority_fee_per_gas;
             value;
             data;
           } ->
        ( from,
          to_,
          gas,
          gas_price,
          max_fee_per_gas,
          max_priority_fee_per_gas,
          value,
          data ))
      (fun ( from,
             to_,
             gas,
             gas_price,
             max_fee_per_gas,
             max_priority_fee_per_gas,
             value,
             data ) ->
        {
          from;
          to_;
          gas;
          gas_price;
          max_fee_per_gas;
          max_priority_fee_per_gas;
          value;
          data;
        })
      Ethereum_types.(
        obj8
          (req "from" (option address_encoding))
          (req "to" address_encoding)
          (req "gas" (option quantity_encoding))
          (req "gasPrice" (option quantity_encoding))
          (req "maxFeePerGas" (option quantity_encoding))
          (req "maxPriorityFeePerGas" (option quantity_encoding))
          (req "value" (option quantity_encoding))
          (req "data" (option hex_encoding)))

  type input = {
    transaction_call_object : transaction_call_object;
    block : Ethereum_types.Block_parameter.t;
  }

  let input_encoding =
    let open Data_encoding in
    conv
      (fun {transaction_call_object; block} -> (transaction_call_object, block))
      (fun (transaction_call_object, block) -> {transaction_call_object; block})
      (tup2
         transaction_call_object_encoding
         Ethereum_types.Block_parameter.encoding)

  type output = {access_list : t; gas_used : Ethereum_types.quantity}

  let output_encoding =
    let open Data_encoding in
    conv
      (fun {access_list; gas_used} -> (access_list, gas_used))
      (fun (access_list, gas_used) -> {access_list; gas_used})
      Ethereum_types.(
        obj2 (req "accessList" t_encoding) (req "gasUsed" quantity_encoding))
end
