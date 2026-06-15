(*****************************************************************************)
(*                                                                           *)
(* SPDX-License-Identifier: MIT                                              *)
(* SPDX-FileCopyrightText: 2026 Nomadic Labs, <contact@nomadic-labs.com>     *)
(*                                                                           *)
(*****************************************************************************)

open Protocol

let code_ref = Authenticator_template.key_ring_v2_hash

let initial_storage_expr ~(keys : (string * Signature.public_key) list) :
    Script_repr.expr =
  let open Environment.Micheline in
  let loc = 0 in
  let entries =
    List.map
      (fun (name, pk) ->
        Prim
          ( loc,
            Michelson_v1_primitives.D_Pair,
            [
              String (loc, name);
              Bytes
                ( loc,
                  Data_encoding.Binary.to_bytes_exn
                    Signature.Public_key.encoding
                    pk );
            ],
            [] ))
      keys
  in
  strip_locations (Seq (loc, entries))

let initial_storage_bytes ~keys =
  Data_encoding.Binary.to_bytes_exn
    Script_repr.expr_encoding
    (initial_storage_expr ~keys)

let derive ~keys ~salt =
  Implicit_account_repr.hash_tzx
    [Script_expr_hash.to_bytes code_ref; initial_storage_bytes ~keys; salt]
