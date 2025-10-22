(*****************************************************************************)
(*                                                                           *)
(* SPDX-License-Identifier: MIT                                              *)
(* Copyright (c) 2025 Nomadic Labs, <contact@nomadic-labs.com>               *)
(*                                                                           *)
(*****************************************************************************)

(** Types declaration for native contracts. *)

type ('a, 'b) or_ = L of 'a | R of 'b

type z_n = Script_int.z Script_int.num

module Accumulator_types = struct
  type add = Script_int.z Script_int.num

  type reset = unit

  type arg = (add, reset) or_

  type storage = z_n * z_n
end

module CLST_types = struct
  type arg = unit

  type storage = unit
end

type ('arg, 'storage) kind =
  | Accumulator_kind : (Accumulator_types.arg, Accumulator_types.storage) kind
  | CLST_kind : (CLST_types.arg, CLST_types.storage) kind

module Internal_for_tests = struct
  let eq_native_kind (type arg arg' storage storage')
      (kind : (arg, storage) kind) (kind' : (arg', storage') kind) =
    match (kind, kind') with
    | Accumulator_kind, Accumulator_kind -> true
    | CLST_kind, CLST_kind -> true
    | _, _ -> false
end
