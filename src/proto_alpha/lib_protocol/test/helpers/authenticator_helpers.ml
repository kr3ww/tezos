(*****************************************************************************)
(*                                                                           *)
(* SPDX-License-Identifier: MIT                                              *)
(* SPDX-FileCopyrightText: 2026 Nomadic Labs, <contact@nomadic-labs.com>     *)
(*                                                                           *)
(*****************************************************************************)

open Protocol
open Alpha_context

let read_keyring ctxt contract =
  let open Lwt_result_wrap_syntax in
  let* alpha_ctxt = Context.get_alpha_ctxt ctxt in
  let*@ _ctxt, storage_opt = Contract.get_storage alpha_ctxt contract in
  let storage =
    match storage_opt with
    | Some s -> s
    | None ->
        Stdlib.failwith
          (Format.asprintf
             "Authenticator_helpers.read_keyring: no authenticator installed \
              at %a"
             Contract.pp
             contract)
  in
  let parse_pk_node = function
    | Tezos_micheline.Micheline.String (_, pk_b58) ->
        Signature.Public_key.of_b58check_opt pk_b58
    | Tezos_micheline.Micheline.Bytes (_, pk_bytes) ->
        Data_encoding.Binary.of_bytes_opt Signature.Public_key.encoding pk_bytes
    | _ -> None
  in
  let parse_entry = function
    | Tezos_micheline.Micheline.Prim
        ( _,
          Michelson_v1_primitives.D_Pair,
          [Tezos_micheline.Micheline.String (_, name); pk_node],
          _ ) -> (
        match parse_pk_node pk_node with
        | Some pk -> (name, pk)
        | None ->
            Stdlib.failwith
              "Authenticator_helpers.read_keyring: cannot decode pk node under \
               the v1 KeyRing template")
    | _ ->
        Stdlib.failwith
          "Authenticator_helpers.read_keyring: unexpected entry shape under \
           the v1 KeyRing template"
  in
  match Tezos_micheline.Micheline.root storage with
  | Prim (_, D_Pair, [_owner; Seq (_, entries)], _) ->
      return (List.map parse_entry entries)
  | _ ->
      Stdlib.failwith
        "Authenticator_helpers.read_keyring: storage is not the expected [Pair \
         owner (Seq entries)] shape"
