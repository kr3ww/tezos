(*****************************************************************************)
(*                                                                           *)
(* SPDX-License-Identifier: MIT                                              *)
(* Copyright (c) 2025 Nomadic Labs <contact@nomadic-labs.com>                *)
(*                                                                           *)
(*****************************************************************************)

(** This module mimics the behavior of the [gas_price] Rust module (in
    [kernel/src/gas_price]). It needs to take into account the storage version
    to be able to be backward compatible. *)

type constants = {target : Z.t; alpha : float}

let ticks_constants =
  {target = Z.of_int (40_000_000 * 50); alpha = 0.000_000_000_007}

let mk ~capacity ~alpha = {target = Z.of_int (capacity / 2); alpha}

let latest_gas_constants = mk ~capacity:27_000_000 ~alpha:0.000_000_000_99

let gas_constants () =
  if Storage_version.gas_price_calypso () then
    mk ~capacity:4_000_000 ~alpha:0.000_000_007
  else if Storage_version.gas_price_dionysus () then
    mk ~capacity:8_000_000 ~alpha:0.000_000_004
  else if Storage_version.gas_price_ebisu () then
    mk ~capacity:14_000_000 ~alpha:0.000_000_0019
  else latest_gas_constants

let tolerance {target; _} = Z.(mul target (of_int 10))

let constants_from_storage_version () =
  (* See migrations V32 in [migration.rs] *)
  if Storage_version.backlog_uses_gas () then gas_constants ()
  else ticks_constants

let price_from_backlog ~minimum backlog =
  let constants = constants_from_storage_version () in
  let tolerance = tolerance constants in
  if Compare.Z.(backlog < tolerance) then minimum
  else
    let min = Z.to_float minimum in
    let price =
      min *. Float.exp (constants.alpha *. Z.(to_float (sub backlog tolerance)))
    in
    Z.of_float price
