(*****************************************************************************)
(*                                                                           *)
(* SPDX-License-Identifier: MIT                                              *)
(* SPDX-FileCopyrightText: 2026 Nomadic Labs, <contact@nomadic-labs.com>     *)
(*                                                                           *)
(*****************************************************************************)

(** Derive seed keys for [contract]'s validator KT1 from whatever
    authenticator state already exists. Returns [None] when the
    account has no key material to seed with (unallocated, or in the
    [Validator_contract] opt-in transitional state which keeps the
    user's own KT1). *)
let seed_keys_for_account ctxt contract =
  let open Lwt_result_syntax in
  let* auth_opt = Storage.Contract.Authenticator.find ctxt contract in
  match auth_opt with
  | Some (Authenticator_repr.Single_pk pk) -> return_some [("default", pk)]
  | Some (Authenticator_repr.Multiple_pks keys) -> return_some keys
  | Some (Authenticator_repr.Validator_contract _) -> return_none
  | None -> (
      let* mgr_opt = Storage.Contract.Manager.find ctxt contract in
      match mgr_opt with
      | Some (Manager_repr.Public_key pk) -> return_some [("default", pk)]
      | Some (Manager_repr.Hash _) | None -> return_none)

let originate_for_implicit ctxt contract =
  let open Lwt_result_syntax in
  let* existing = Storage.Contract.Validator.find ctxt contract in
  match existing with
  | Some _ ->
      (* Already populated (e.g. by [apply_reveal] for an account
         revealed in this same activation block). Don't double-originate. *)
      return ctxt
  | None ->
      let pkh =
        match contract with
        | Contract_repr.Implicit pkh -> pkh
        | Contract_repr.Originated _ ->
            (* [originate_for_implicit] is only ever called on
               implicit-typed contracts, see [init] below. *)
            assert false
      in
      let address = Implicit_hash.of_pkh pkh in
      let* auth_opt = Storage.Contract.Authenticator.find ctxt contract in
      (* Legacy [Validator_contract] opt-in case: the user already
         pointed their account at a KT1. Lift it into
         [Storage.Contract.Validator] directly so the post-E hook
         finds it; no fresh origination. The opt-in constructor goes
         away in a later commit. *)
      let lift_or_seed =
        match auth_opt with
        | Some (Authenticator_repr.Validator_contract kt1) -> `Lift kt1
        | _ -> `Seed
      in
      let* result =
        match lift_or_seed with
        | `Lift kt1 ->
            let+ ctxt =
              Validator_origination.register_existing ctxt address kt1
            in
            ctxt
        | `Seed -> (
            let* keys_opt = seed_keys_for_account ctxt contract in
            match keys_opt with
            | None -> return ctxt
            | Some keys ->
                let+ ctxt, _kt1 =
                  Validator_origination.originate ctxt address ~keys
                in
                ctxt)
      in
      return result

let init ctxt =
  let open Lwt_result_syntax in
  let*! contracts = Storage.Contract.list ctxt in
  let implicits =
    List.filter_map
      (function
        | Contract_repr.Implicit _ as c -> Some c
        | Contract_repr.Originated _ -> None)
      contracts
  in
  let* ctxt = List.fold_left_es originate_for_implicit ctxt implicits in
  return (ctxt, [])
