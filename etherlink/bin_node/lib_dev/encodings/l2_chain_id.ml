(*****************************************************************************)
(*                                                                           *)
(* SPDX-License-Identifier: MIT                                              *)
(* Copyright (c) 2024 Nomadic Labs <contact@nomadic-labs.com>                *)
(*                                                                           *)
(*****************************************************************************)

type error +=
  | Incompatible_number_of_chains of {loc : string; n1 : int; n2 : int}

let () =
  register_error_kind
    `Permanent
    ~id:"evm_node_dev_incompatible_number_of_chains"
    ~title:"Incompatible number of chains"
    ~description:"Incompatible number of chains"
    ~pp:(fun ppf (loc, n1, n2) ->
      Format.fprintf
        ppf
        "Incompatible number of chains at %s, left: %d, right: %d"
        loc
        n1
        n2)
    Data_encoding.(
      obj3 (req "loc" string) (req "left" int31) (req "right" int31))
    (function
      | Incompatible_number_of_chains {loc; n1; n2} -> Some (loc, n1, n2)
      | _ -> None)
    (fun (loc, n1, n2) -> Incompatible_number_of_chains {loc; n1; n2})

type t = Z.t

let encoding = Data_encoding.z

let pp = Z.pp_print

let equal = Z.equal

let hash = Hashtbl.hash

let from_int x = Z.of_int x

let compare = Z.compare

let to_z x = x

let from_z x = x

let to_string = Z.to_string

let encode_u256_le x = Ethereum_types.encode_u256_le (Qty x)

let decode_number_le x =
  let (Qty y) = Ethereum_types.decode_number_le x in
  y
