(*****************************************************************************)
(*                                                                           *)
(* SPDX-License-Identifier: MIT                                              *)
(* Copyright (c) 2026 Nomadic Labs, <contact@nomadic-labs.com>               *)
(*                                                                           *)
(*****************************************************************************)

open Alpha_context
include Authenticator_repr

(** Retrieves the authenticator of a user contract.

    Returns [None] if the contract doesn't exist, or has no
    authenticator because it has not been revealed.

    Currently used in [authenticator] RPC. *)
let find ctxt address =
  let open Lwt_result_syntax in
  let* auth_opt = Internal_for_authenticator.find_authenticator ctxt address in
  match auth_opt with
  | Some auth -> return_some auth
  | None -> (
      let* key_opt = Internal_for_authenticator.find_key ctxt address in
      match key_opt with
      | None | Some (Hash _) -> return_none
      | Some (Public_key pk) -> return_some (Single_pk pk))

let get_for_validate ctxt address reveal_opt =
  let open Lwt_result_syntax in
  match reveal_opt with
  | Some (Old_reveal {public_key; proof = _}) -> return (Single_pk public_key)
  | Some (Tzx_reveal {auth; vanity = _}) -> return auth
  | None -> (
      let* auth_opt =
        Internal_for_authenticator.find_authenticator ctxt address
      in
      match auth_opt with
      | Some auth -> return auth
      | None ->
          let* pk =
            Contract.get_manager_key
              ctxt
              (pkh_of_implicit_hash_when_pkh_backed address)
          in
          return (Single_pk pk))

let result_error = Result_syntax.tzfail

let gas_cost_for_bls_proof bls_pk =
  let open Saturation_repr.Syntax in
  let size = Bls.Public_key.size bls_pk in
  Operation_costs.serialization_cost size
  + Michelson_v1_gas.Cost_of.Interpreter.check_signature_on_algo Bls size

let check_bls_proof_for_manager_pk remaining_gas source
    (public_key : Signature.Public_key.t) proof =
  let open Result_syntax in
  match (public_key, proof) with
  | Bls _bls_public_key, None ->
      tzfail
        (Validate_errors.Manager.Missing_bls_proof
           {kind = Manager_pk; source; public_key})
  | Bls bls_public_key, Some proof ->
      (* Compute the gas cost to encode the manager public key and
           check the proof. *)
      let* (_ : Gas.Arith.fp) =
        record_trace
          Validate_errors.Manager.Insufficient_gas_for_manager
          (Gas.consume_from
             (Gas.Arith.fp remaining_gas)
             (gas_cost_for_bls_proof bls_public_key))
      in
      let* () =
        error_unless
          (Signature.pop_verify bls_public_key (Bls.to_bytes proof))
          (Validate_errors.Manager.Incorrect_bls_proof
             {kind = Manager_pk; public_key; proof})
      in
      return_unit
  | (Ed25519 _ | Secp256k1 _ | P256 _ | Mldsa44 _), Some _proof ->
      result_error
        (Validate_errors.Manager.Unused_bls_proof
           {kind = Manager_pk; source; public_key})
  | (Ed25519 _ | Secp256k1 _ | P256 _ | Mldsa44 _), None -> return_unit

(*TODO: move these errors to Validate_errors.Manager and register them*)
type error +=
  | Previously_revealed_key of Contract_repr.t
  | Already_has_an_authenticator of Implicit_hash.t
  | Inconsistent_storage of {
      address : Implicit_hash.t;
      storage_hash : Implicit_hash.t; (* should not be possible *)
    }
  | Old_reveal_with_tzx of Implicit_hash.t
  | Tzx_reveal_with_pkh of Implicit_hash.t
  | Inconsistent_old_reveal of {
      public_key : Signature.Public_key.t;
      expected_hash : Signature.Public_key_hash.t;
      provided_hash : Signature.Public_key_hash.t;
    }
  | Inconsistent_tzx_reveal of {
      address : Implicit_hash.t;
      revealed_hash : Implicit_hash.t;
      auth : authenticator;
      vanity : bytes;
    }

(* Validation of a Reveal operation.

   It's important to check that the storage doesn't have an
   authenticator. Before, we could skip the storage check because the
   consistency check of the hash would ensure that even if the pk is
   already revealed, we are still using the right pk (which we got
   from the reveal but they're the same) to check the signature so
   fees could indeed be taken, then the reveal operation would fail
   and become a no-op at application time. But now it's possible that
   the key has been revealed and then replaced with an auth; if we
   don't check the storage, we would take the fees for an operation
   signed with the pk corresponding to the account address (if it's a
   tzN) even though the pk has been overwritten by an auth.

   We could presumably get away with not checking
   [Storage.Contract.Manager], but might as well be thorough and avoid
   issues with unexpected corner cases. *)
let validate_reveal ctxt remaining_gas address reveal =
  let open Lwt_result_syntax in
  let contract =
    Contract_repr.Implicit
      (Implicit_hash.pkh_of_implicit_hash_when_pkh_backed address)
  in
  let* () =
    let* key_opt = Internal_for_authenticator.find_key ctxt address in
    match key_opt with
    | None ->
        (* TODO: check that key is tzx? because for an unrevealed tzN
           there should be a storage entry *)
        return_unit
    | Some (Public_key _) -> tzfail (Previously_revealed_key contract)
    | Some (Hash hash) ->
        let storage_hash = Implicit_hash.of_pkh hash in
        let*? () =
          error_unless
            (Implicit_hash.equal storage_hash address)
            (Inconsistent_storage {address; storage_hash})
        in
        return_unit
  in
  let* () =
    let* auth_opt =
      Internal_for_authenticator.find_authenticator ctxt address
    in
    let*? () =
      error_unless
        (Option.is_none auth_opt)
        (Already_has_an_authenticator address)
    in
    return_unit
  in
  match (reveal, address) with
  | Old_reveal _, Tzx_id _ -> tzfail (Old_reveal_with_tzx address)
  | Tzx_reveal _, Public_key_hash _ -> tzfail (Tzx_reveal_with_pkh address)
  | Old_reveal {public_key; proof}, Public_key_hash pkh ->
      let*? () = Contract_manager_storage.check_public_key public_key pkh in
      let*? () =
        check_bls_proof_for_manager_pk remaining_gas pkh public_key proof
      in
      return_unit
  | Tzx_reveal {auth; vanity}, Tzx_id _ ->
      let revealed_hash =
        Implicit_hash.of_tzx_hash (Authenticator_repr.hash auth ~vanity)
      in
      let*? () =
        error_unless
          (Implicit_hash.equal address revealed_hash)
          (Inconsistent_tzx_reveal {address; revealed_hash; auth; vanity})
      in
      return_unit

(* Seed keys for the auto-originated validator KT1 attached to the
   account at reveal time. Single-pk-style reveals seed a one-entry
   list under the reserved "default" name; multi-pk-style reveals
   seed the list directly. The opt-in [Validator_contract] case
   short-circuits since the user has already pointed the account at
   their own validator — that case will go away in a later commit. *)
let seed_keys_of_reveal reveal =
  match reveal with
  | Old_reveal {public_key; proof = _} -> Some [("default", public_key)]
  | Tzx_reveal {auth = Single_pk pk; vanity = _} -> Some [("default", pk)]
  | Tzx_reveal {auth = Multiple_pks keys; vanity = _} -> Some keys
  | Tzx_reveal {auth = Validator_contract _; vanity = _} -> None

let apply_reveal ~ctxt ~ctxt_before_op address reveal =
  let open Lwt_result_syntax in
  let open Apply_results in
  let* ctxt, result =
    match reveal with
    | Old_reveal {public_key; proof = _} ->
        (* Note: made some assumptions that need to be discussed:
           - Contract.must_be_allocated is no longer needed since pipelining
           - BLS proof is checked during validation and not application *)

        (* Consume gas for BLS proof check (the check itself has been done in validate) *)
        let* ctxt =
          match public_key with
          | Bls bls_pk ->
              let*? ctxt = Gas.consume ctxt (gas_cost_for_bls_proof bls_pk) in
              return ctxt
          | _ -> return ctxt
        in
        let* ctxt =
          Contract.reveal_manager_key
            ~check_consistency:false
            ctxt
            (pkh_of_implicit_hash_when_pkh_backed address)
            public_key
        in
        return
          ( ctxt,
            Old_reveal_result
              {consumed_gas = Gas.consumed ~since:ctxt_before_op ~until:ctxt} )
    | Tzx_reveal {auth; vanity = _} ->
        (* We use [init] rather than [add] to fail if the storage entry
           already exists, because this should not be possible:
           {!validate_reveal} should have failed. *)
        let* ctxt =
          Internal_for_authenticator.init_authenticator ctxt address auth
        in
        return
          ( ctxt,
            Tzx_reveal_result
              {consumed_gas = Gas.consumed ~since:ctxt_before_op ~until:ctxt} )
  in
  (* Auto-originate the validator KT1 alongside the legacy reveal
     bookkeeping. Storage gets populated for every newly-revealed
     implicit account; existing accounts will get theirs from the
     activation-time migration walker (next commit). The hook still
     reads the legacy state for now — the switchover lands later. *)
  let* ctxt =
    match seed_keys_of_reveal reveal with
    | None -> return ctxt
    | Some keys ->
        let+ ctxt, _validator_kt1 =
          Internal_for_validator_contract.originate ctxt address ~keys
        in
        ctxt
  in
  return (ctxt, result, [])

let check_key_name_format (_key_name : string) =
  (*TODO-PA: check that the name does not contain any forbidden
  characters, is not too long, etc.*)
  Result.return_unit

(*TODO-PA: move these errors to Validate_errors.Manager and register them*)
type error += Validator_contract_not_originated of Contract_hash.t

let () =
  let open Data_encoding in
  register_error_kind
    `Permanent
    ~id:"authenticator.validator_contract_not_originated"
    ~title:"Validator contract does not exist"
    ~description:
      "The update_authenticator operation references a validator contract that \
       is not originated on this chain."
    ~pp:(fun ppf kt1 ->
      Format.fprintf
        ppf
        "Authenticator.Validator_contract_not_originated: %a"
        Contract_hash.pp
        kt1)
    (obj1 (req "contract" Contract_hash.encoding))
    (function Validator_contract_not_originated kt1 -> Some kt1 | _ -> None)
    (fun kt1 -> Validator_contract_not_originated kt1)

let validate_update_authenticator ctxt auth =
  let open Lwt_result_syntax in
  match auth with
  | Single_pk _ -> return_unit
  | Multiple_pks keys ->
      let*? () =
        List.iter_e
          (fun (key_name, (_pk : public_key)) -> check_key_name_format key_name)
          keys
      in
      return_unit
  | Validator_contract kt1 ->
      (* Minimal sanity check for Phase 1: the referenced KT1 must exist.
         Deep checks (that %validate_manager view exists and has the
         right type) are TODO-PA and will be added with the hook in
         Phase 2, where view-type machinery is already in scope. *)
      let*! exists = Contract.exists ctxt (Contract.Originated kt1) in
      if exists then return_unit
      else tzfail (Validator_contract_not_originated kt1)

let apply_update_authenticator ~ctxt ~ctxt_before_op address auth =
  let open Lwt_result_syntax in
  let*! ctxt = Internal_for_authenticator.remove_key ctxt address in
  let*! ctxt = Internal_for_authenticator.add_authenticator ctxt address auth in
  (* Keep [Storage.Contract.Validator] (and the mapped KT1's Michelson
     storage) consistent with the new authenticator state. The
     transitions matter because the per-op signature hook reads the
     validator KT1's storage as the source of truth after commit E.
     This sync code goes away when [Update_authenticator] /
     [Authenticator_repr.t] are dropped in later commits. *)
  let* ctxt =
    let* current = Internal_for_validator_contract.find ctxt address in
    match (current, auth) with
    | Some _, Single_pk pk ->
        Internal_for_validator_contract.update_keys
          ctxt
          address
          ~keys:[("default", pk)]
    | Some _, Multiple_pks keys ->
        Internal_for_validator_contract.update_keys ctxt address ~keys
    | Some _, Validator_contract kt1 ->
        Internal_for_validator_contract.remap ctxt address kt1
    | None, Single_pk pk ->
        let+ ctxt, _kt1 =
          Internal_for_validator_contract.originate
            ctxt
            address
            ~keys:[("default", pk)]
        in
        ctxt
    | None, Multiple_pks keys ->
        let+ ctxt, _kt1 =
          Internal_for_validator_contract.originate ctxt address ~keys
        in
        ctxt
    | None, Validator_contract kt1 ->
        Internal_for_validator_contract.register_existing ctxt address kt1
  in
  return
    ( ctxt,
      Apply_results.Update_authenticator_result
        {consumed_gas = Gas.consumed ~since:ctxt_before_op ~until:ctxt},
      [] )

(* type input = {chain_id : Chain_id.t; signature : signature} *)

(* let gas_cost auth op = *)
(*   match auth with *)
(*   | Single_pk pk -> *)
(*       Operation_costs.check_signature_cost *)
(*         (Michelson_v1_gas.Cost_of.Interpreter.algo_of_public_key pk) *)
(*         op *)

(* TODO: make it a protocol constant with an appropriate value *)
let global_gas_limit =
  (* let module S = Saturation_repr in *)
  (* let open S.Syntax in *)
  (* let size = Constants_repr.max_operation_data_length in *)
  (* let serialization_cost = Operation_costs.serialization_cost size in *)
  (* let check_signature_cost = *)
  (*   let open Michelson_v1_gas.Cost_of.Interpreter in *)
  (*   S.max *)
  (*     (check_signature_on_algo Ed25519 size) *)
  (*     (S.max *)
  (*        (check_signature_on_algo Secp256k1 size) *)
  (*        (S.max *)
  (*           (check_signature_on_algo P256 size) *)
  (*           (S.max *)
  (*              (check_signature_on_algo Bls size) *)
  (*              (check_signature_on_algo Mldsa44 size)))) *)
  (* in *)
  (* Gas.atomic_step_cost (serialization_cost + check_signature_cost) *)
  Gas.atomic_step_cost (Saturation_repr.safe_int 100)
(* TODO: tmp for testing *)

(*TODO-PA: move these errors to Validate_errors.Manager and register them*)
type error +=
  | Unexpected_signature_format of string
  | No_key_with_name of {key_name : string}

let () =
  let open Data_encoding in
  register_error_kind
    `Permanent
    ~id:"authenticator.unexpected_signature_format"
    ~title:"Unexpected signature encoding"
    ~description:"The delegate has committed too many misbehaviours."
    ~pp:(fun ppf msg ->
      Format.fprintf ppf "Authenticator.Unexpected_signature_format: %s" msg)
    (obj1 (req "message" (string Plain)))
    (function Unexpected_signature_format msg -> Some msg | _ -> None)
    (fun msg -> Unexpected_signature_format msg)

(*TODO-PA: choose a separator that will not be usable in key names,
  cannot appear in signature b58check, and does not cause issues with
  any parsing e.g. JSON, comments...*)
let separator = '.'

let multiple_pks_prefix = "multiple_keys"

let decode_sig_multiple_pks s =
  let open Result_syntax in
  match String.split_on_char separator s with
  | [prefix; key_name; si_str] when String.equal prefix multiple_pks_prefix -> (
      match Signature.of_b58check_opt si_str with
      | Some si -> return (key_name, si)
      | None ->
          tzfail
            (Unexpected_signature_format
               (Format.sprintf "%s: si_str = %s" __LOC__ si_str)))
  | _ ->
      tzfail
        (Unexpected_signature_format (Format.sprintf "%s: s = %s" __LOC__ s))

let encode_sig_multiple_pks ~key_name si =
  Format.sprintf
    "%s%c%s%c%s"
    multiple_pks_prefix
    separator
    key_name
    separator
    (Signature.to_b58check si)

(* TODO: ensure that global constant gas_limit is not exceeded *)
let check (type kind) auth (op : kind Kind.manager operation) =
  let open Result_syntax in
  let open Operation_repr in
  let* op_signature =
    match op.protocol_data.signature with
    | None -> tzfail Missing_signature
    | Some op_signature -> return op_signature
  in
  let* pk, signature =
    match (auth, op_signature) with
    | Single_pk pk, Signature_alone signature -> return (pk, signature)
    | Single_pk _, For_auth _ ->
        tzfail (Unexpected_signature_format (Format.sprintf "%s" __LOC__))
    | Multiple_pks keys, For_auth s -> (
        let* key_name, si = decode_sig_multiple_pks s in
        match List.assoc ~equal:String.equal key_name keys with
        | Some pk -> return (pk, si)
        | None -> tzfail (No_key_with_name {key_name}))
    | Multiple_pks _, Signature_alone _ ->
        (*TODO-PA: or use "default" key?*)
        tzfail (Unexpected_signature_format (Format.sprintf "%s" __LOC__))
    | Validator_contract _, _ ->
        (* Should be unreachable: [Validate.Manager.check_manager_operation]
           routes the [Validator_contract] cohort through
           [Validator_contract.check] before ever calling this function.
           Kept as a defensive [assert false] so a future refactor that
           forgets to branch fails loud instead of silently accepting. *)
        assert false
  in
  Operation.check_manager_op_signature pk op signature
