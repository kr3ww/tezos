(*****************************************************************************)
(*                                                                           *)
(* SPDX-License-Identifier: MIT                                              *)
(* Copyright (c) 2026 Nomadic Labs, <contact@nomadic-labs.com>               *)
(*                                                                           *)
(*****************************************************************************)

open Authenticator_repr

let get_for_validate ctxt address (reveal_opt : Operation_repr.reveal option) =
  let open Lwt_result_syntax in
  let address = Implicit_hash.tmp_to_pkh address in
  match reveal_opt with
  | Some (Old_reveal {public_key; proof = _}) -> return (Single_pk public_key)
  | Some (Tzx_reveal {auth; vanity = _}) -> return auth
  | None -> (
      let* auth_opt =
        Storage.Contract.Authenticator.find
          ctxt
          (Contract_repr.Implicit address)
      in
      match auth_opt with
      | Some auth -> return auth
      | None ->
          let* pk = Contract_manager_storage.get_manager_key ctxt address in
          (* TODO: remove Alpha_context.Contract.get_manager_key? *)
          return (Single_pk pk))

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
      auth : t;
      vanity : bytes;
    }
(*TODO: register errors*)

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
let validate_reveal ctxt remaining_gas address (reveal : Operation_repr.reveal)
    ~check_bls_proof_for_manager_pk =
  let open Lwt_result_syntax in
  let contract = Contract_repr.Implicit (Implicit_hash.tmp_to_pkh address) in
  let* () =
    let* key_opt = Storage.Contract.Manager.find ctxt contract in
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
    let* auth_opt = Storage.Contract.Authenticator.find ctxt contract in
    let*? () =
      error_unless
        (Option.is_none auth_opt)
        (Already_has_an_authenticator address)
    in
    return_unit
  in
  match (reveal, address) with
  | Old_reveal _, Saucisse _ -> tzfail (Old_reveal_with_tzx address)
  | Tzx_reveal _, Public_key_hash _ -> tzfail (Tzx_reveal_with_pkh address)
  | Old_reveal {public_key; proof}, Public_key_hash pkh ->
      let*? () = Contract_manager_storage.check_public_key public_key pkh in
      let*? () =
        check_bls_proof_for_manager_pk remaining_gas pkh public_key proof
      in
      return_unit
  | Tzx_reveal {auth; vanity}, Saucisse _ ->
      let revealed_hash =
        Implicit_hash.of_saucisse (Authenticator_repr.hash auth ~vanity)
      in
      let*? () =
        error_unless
          (Implicit_hash.equal address revealed_hash)
          (Inconsistent_tzx_reveal {address; revealed_hash; auth; vanity})
      in
      return_unit

let apply_reveal ctxt address auth =
  (* We use [init] to fail if the storage entry already exists,
     because this should not be possible: [validate_reveal] should
     have failed. *)
  Storage.Contract.Authenticator.init ctxt (Contract_repr.Implicit address) auth

(* type input = {chain_id : Chain_id.t; signature : signature} *)

(* let gas_cost auth op = *)
(*   match auth with *)
(*   | Single_pk pk -> *)
(*       Operation_costs.check_signature_cost *)
(*         (Michelson_v1_gas.Cost_of.Interpreter.algo_of_public_key pk) *)
(*         op *)

(* TODO: make it a protocol constant with an appropriate value *)
let global_gas_limit =
  let module S = Saturation_repr in
  let open S.Syntax in
  let size = Constants_repr.max_operation_data_length in
  (* copied from operation_costs.ml *)
  let serialization_cost = S.safe_int size lsl 5 in
  let check_signature_cost =
    let open Michelson_v1_gas_costs_generated in
    S.max
      (cost_N_ICheck_signature_ed25519 size)
      (S.max
         (cost_N_ICheck_signature_secp256k1 size)
         (S.max
            (cost_N_ICheck_signature_p256 size)
            (S.max
               (cost_N_ICheck_signature_bls size)
               (cost_N_ICheck_signature_mldsa44 size))))
  in
  S.may_saturate (serialization_cost + check_signature_cost)

(* TODO: ensure that global constant gas_limit is not exceeded *)
let check (type kind) auth
    (op : kind Operation_repr.Kind.manager Operation_repr.operation) =
  let open Result_syntax in
  let open Operation_repr in
  match auth with
  | Single_pk pk -> (
      match op.protocol_data.signature with
      | None -> tzfail Missing_signature
      | Some signature ->
          let serialized_operation =
            (* It's ok to use directly unsigned_operation_encoding because
           this function is only used for manager operations. *)
            serialize_unsigned_operation unsigned_operation_encoding op
          in
          if
            Signature.check
              ~watermark:Generic_operation
              pk
              signature
              serialized_operation
          then return_unit
          else tzfail Invalid_signature)
