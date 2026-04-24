(*****************************************************************************)
(*                                                                           *)
(* SPDX-License-Identifier: MIT                                              *)
(* Copyright (c) 2026 Nomadic Labs, <contact@nomadic-labs.com>               *)
(*                                                                           *)
(*****************************************************************************)

type keys = (string * Signature.Public_key.t) list
(* Could use a map, but it may not be worth it to build the map each
   time we load a [Multiple_pks] authenticator from the storage, when
   often we will just retrieve one key from it. *)

(*TODO-PA: maybe Single_key and Multiple_keys would be more
  appropriate names: in this type we store the pk, but the other parts
  of the keys are relevant too (sk for signing, pkh for looking the
  key up in the client's wallet). In doc we will probably talk of
  single-key and multiple-key authenticators. *)
type t =
  | Single_pk of Signature.Public_key.t
  | Multiple_pks of keys
  | Validator_contract of Contract_hash.t
      (** Points the account at an originated validator contract that
          exposes the %validate_manager view. Signature authorization
          for manager operations from this account is delegated to that
          contract; see [session-notes/validator-poc-spec.md]. *)

let pp_keys fmt keys =
  Format.pp_print_string fmt "[ " ;
  Format.pp_print_list
    ~pp_sep:(fun fmt () -> Format.pp_print_string fmt "; ")
    (fun fmt (name, pk) ->
      Format.fprintf fmt "%s: %a" name Signature.Public_key.pp pk)
    fmt
    keys ;
  Format.pp_print_string fmt " ]"

let pp fmt = function
  | Single_pk pk ->
      Format.fprintf fmt "{single public key: %a}" Signature.Public_key.pp pk
  | Multiple_pks keys ->
      Format.fprintf fmt "{multiple public keys: %a}" pp_keys keys
  | Validator_contract kt1 ->
      Format.fprintf fmt "{validator contract: %a}" Contract_hash.pp kt1

let keys_encoding =
  Data_encoding.(
    list
      (obj2
         (req "name" (string ~length_kind:`N Plain))
         (req "public_key" Signature.Public_key.encoding)))

let encoding =
  let open Data_encoding in
  union
    [
      case
        (Tag 0)
        ~title:"single_public_key"
        Signature.Public_key.encoding
        (function Single_pk pk -> Some pk | _ -> None)
        (fun pk -> Single_pk pk);
      case
        (Tag 1)
        ~title:"multiple_public_keys"
        keys_encoding
        (function Multiple_pks keys -> Some keys | _ -> None)
        (fun keys -> Multiple_pks keys);
      case
        (Tag 2)
        ~title:"validator_contract"
        Contract_hash.encoding
        (function Validator_contract kt1 -> Some kt1 | _ -> None)
        (fun kt1 -> Validator_contract kt1);
    ]

let to_bytes t = Data_encoding.Binary.to_bytes_exn encoding t

let hash t ~vanity = Tzx_hash.hash_bytes [to_bytes t; vanity]

let default_key_name = "default"
