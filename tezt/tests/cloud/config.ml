(*****************************************************************************)
(*                                                                           *)
(* SPDX-License-Identifier: MIT                                              *)
(* Copyright (c) 2025 Functori <contact@functori.com>                        *)
(*                                                                           *)
(*****************************************************************************)

type t = {
  evm_endpoint : string;
  bridge : string;
  sr_address : string;
  network : string;
  xtz_wrapper : string option;
}

let get_config path =
  let conf = JSON.parse_file path in
  let evm_endpoint = JSON.(conf |-> "evm_endpoint" |> as_string) in
  let bridge = JSON.(conf |-> "bridge" |> as_string) in
  let sr_address = JSON.(conf |-> "sr_address" |> as_string) in
  let network = JSON.(conf |-> "network" |> as_string) in
  let xtz_wrapper = JSON.(conf |-> "xtz_wrapper" |> as_string_opt) in

  {evm_endpoint; bridge; sr_address; network; xtz_wrapper}
