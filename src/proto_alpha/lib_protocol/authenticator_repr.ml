(*****************************************************************************)
(*                                                                           *)
(* SPDX-License-Identifier: MIT                                              *)
(* Copyright (c) 2026 Nomadic Labs, <contact@nomadic-labs.com>               *)
(*                                                                           *)
(*****************************************************************************)

(** Wire-format helpers for the [(name, pk)] keys list that seeds an
    account's authenticator storage at install time. The legacy
    [Authenticator_repr.t] sum type (Single_pk / Multiple_pks) was
    dropped once every implicit account routes its manager-op
    signature check through the authenticator hook; what remains is
    the encoding and pretty-printer used by
    [Internal_for_authenticator_contract.install_at_implicit] and its
    callers. *)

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

let default_key_name = "default"
