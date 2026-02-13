(*****************************************************************************)
(*                                                                           *)
(* SPDX-License-Identifier: MIT                                              *)
(* Copyright (c) 2026 Nomadic Labs, <contact@nomadic-labs.com>               *)
(*                                                                           *)
(*****************************************************************************)

open Authenticator_repr

let get_for_validate ctxt address =
  let open Lwt_result_syntax in
  let address = Implicit_hash.pkh_of_implicit_hash_when_pkh_backed address in
  let* auth_opt =
    Storage.Contract.Authenticator.find ctxt (Contract_repr.Implicit address)
  in
  match auth_opt with
  | Some auth -> return auth
  | None ->
      let* pk = Contract_manager_storage.get_manager_key ctxt address in
      (* TODO: remove Alpha_context.Contract.get_manager_key? *)
      return (Single_pk pk)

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
