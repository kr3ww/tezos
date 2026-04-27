(*****************************************************************************)
(*                                                                           *)
(* SPDX-License-Identifier: MIT                                              *)
(* Copyright (c) 2026 Nomadic Labs, <contact@nomadic-labs.com>               *)
(*                                                                           *)
(*****************************************************************************)

(** Wire-format and address-derivation helpers for the
    [(name, pk)] keys list that seeds an account's auto-originated
    authenticator KT1 storage. The legacy [Authenticator_repr.t] sum
    type (Single_pk / Multiple_pks) was dropped once every implicit
    account routes its manager-op signature check through the
    authenticator hook; what remains are just the encoding,
    pretty-printer, and tzx-address hash that
    [Operation_repr.Tzx_reveal] still needs. *)

type keys = (string * Signature.Public_key.t) list

let pp_keys fmt keys =
  Format.pp_print_string fmt "[ " ;
  Format.pp_print_list
    ~pp_sep:(fun fmt () -> Format.pp_print_string fmt "; ")
    (fun fmt (name, pk) ->
      Format.fprintf fmt "%s: %a" name Signature.Public_key.pp pk)
    fmt
    keys ;
  Format.pp_print_string fmt " ]"

let keys_encoding =
  Data_encoding.(
    list
      (obj2
         (req "name" (string ~length_kind:`N Plain))
         (req "public_key" Signature.Public_key.encoding)))

let bytes_of_keys keys = Data_encoding.Binary.to_bytes_exn keys_encoding keys

(** Hash the seed-keys list together with [vanity] to derive a tzx
    account address. Must match what {!Operation_repr.Tzx_reveal}
    carries on the wire so the consistency check in
    [Authenticator.validate_reveal] reproduces the address the user
    is revealing. *)
let hash_keys keys ~vanity = Tzx_hash.hash_bytes [bytes_of_keys keys; vanity]

let default_key_name = "default"
