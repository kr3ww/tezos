(*****************************************************************************)
(*                                                                           *)
(* SPDX-License-Identifier: MIT                                              *)
(* SPDX-FileCopyrightText: 2026 Nomadic Labs, <contact@nomadic-labs.com>     *)
(*                                                                           *)
(*****************************************************************************)

(** Build the validator's initial storage as Michelson Micheline:

      Pair "<owner_b58>" { Pair "<name1>" "<pk1_b58>" ; ... }

    Owner is encoded as an [address] (b58check string); each key as a
    [key] (b58check string). The view's [CHECK_SIGNATURE] accepts the
    string form. *)
let init_storage_micheline ~owner ~keys =
  let open Micheline in
  let loc = 0 in
  let owner_expr =
    String (loc, Contract_repr.to_b58check (Contract_repr.Implicit owner))
  in
  let key_entries =
    List.map
      (fun (name, pk) ->
        Prim
          ( loc,
            Michelson_v1_primitives.D_Pair,
            [
              String (loc, name);
              String (loc, Signature.Public_key.to_b58check pk);
            ],
            [] ))
      keys
  in
  let keys_seq = Seq (loc, key_entries) in
  strip_locations
    (Prim (loc, Michelson_v1_primitives.D_Pair, [owner_expr; keys_seq], []))

let originate ctxt source ~keys =
  let open Lwt_result_syntax in
  let owner = Implicit_hash.pkh_of_implicit_hash_when_pkh_backed source in
  let storage_expr = init_storage_micheline ~owner ~keys in
  let script : Script_repr.t =
    {
      code = Script_repr.lazy_expr Validator_template.script;
      storage = Script_repr.lazy_expr storage_expr;
    }
  in
  let*? ctxt, validator_hash =
    Contract_storage.fresh_contract_from_current_nonce ctxt
  in
  let* ctxt =
    Contract_storage.raw_originate
      ctxt
      ~prepaid_bootstrap_storage:true
      validator_hash
      ~script:(script, None)
  in
  let* ctxt =
    Storage.Contract.Validator.init
      ctxt
      (Contract_repr.Implicit owner)
      validator_hash
  in
  return (ctxt, validator_hash)

let find ctxt source =
  let owner = Implicit_hash.pkh_of_implicit_hash_when_pkh_backed source in
  Storage.Contract.Validator.find ctxt (Contract_repr.Implicit owner)

let register_existing ctxt source kt1 =
  let owner = Implicit_hash.pkh_of_implicit_hash_when_pkh_backed source in
  Storage.Contract.Validator.init ctxt (Contract_repr.Implicit owner) kt1

let remap ctxt source kt1 =
  let owner = Implicit_hash.pkh_of_implicit_hash_when_pkh_backed source in
  Storage.Contract.Validator.update ctxt (Contract_repr.Implicit owner) kt1

let update_keys ctxt source ~keys =
  let open Lwt_result_syntax in
  let owner = Implicit_hash.pkh_of_implicit_hash_when_pkh_backed source in
  let* kt1 =
    Storage.Contract.Validator.get ctxt (Contract_repr.Implicit owner)
  in
  let storage_expr = init_storage_micheline ~owner ~keys in
  Contract_storage.update_script_storage ctxt kt1 storage_expr None
