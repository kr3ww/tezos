(*****************************************************************************)
(*                                                                           *)
(* SPDX-License-Identifier: MIT                                              *)
(* Copyright (c) 2025 Nomadic Labs, <contact@nomadic-labs.com>               *)
(*                                                                           *)
(*****************************************************************************)

type t = Accumulator | CLST

type with_storage = {kind : t; storage : Script_repr.lazy_expr}

module Accumulator_contract = struct
  let initial_storage =
    Micheline.(
      Prim
        ( dummy_location,
          Michelson_v1_primitives.D_Pair,
          [Int (dummy_location, Z.zero); Int (dummy_location, Z.zero)],
          [] ))
    |> Micheline.strip_locations |> Script_repr.lazy_expr

  let with_initial_storage = {kind = Accumulator; storage = initial_storage}
end

module CLST_contract = struct
  let initial_storage =
    Micheline.(Prim (dummy_location, Michelson_v1_primitives.D_Unit, [], []))
    |> Micheline.strip_locations |> Script_repr.lazy_expr

  let with_initial_storage = {kind = CLST; storage = initial_storage}
end

let encoding : t Data_encoding.t =
  let open Data_encoding in
  union
    [
      case
        (Tag 0)
        ~title:"Accumulator"
        unit
        (function Accumulator -> Some () | _ -> None)
        (fun () -> Accumulator);
      case
        (Tag 1)
        ~title:"CLST"
        unit
        (function CLST -> Some () | _ -> None)
        (fun () -> Accumulator);
    ]

let with_storage_encoding =
  Data_encoding.(
    conv
      (fun {kind; storage} -> (kind, storage))
      (fun (kind, storage) -> {kind; storage})
      (obj2
         (req "kind" encoding)
         (req "storage" Script_repr.lazy_expr_encoding)))

let rpc_arg =
  RPC_arg.make
    ~descr:"A native contract kind"
    ~name:"kind"
    ~construct:(function Accumulator -> "Accumulator" | CLST -> "CLST")
    ~destruct:(function
      | "Accumulator" -> Ok Accumulator
      | "CLST" -> Ok CLST
      | arg -> Error (Format.sprintf "Unknown arg %s" arg))
    ()

let equal k1 k2 =
  match (k1, k2) with
  | Accumulator, Accumulator | CLST, CLST -> true
  | CLST, Accumulator | Accumulator, CLST -> false
