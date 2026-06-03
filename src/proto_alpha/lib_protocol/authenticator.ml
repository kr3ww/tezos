(*****************************************************************************)
(*                                                                           *)
(* SPDX-License-Identifier: MIT                                              *)
(* Copyright (c) 2026 Nomadic Labs, <contact@nomadic-labs.com>               *)
(*                                                                           *)
(*****************************************************************************)

open Alpha_context
include Authenticator_repr

let result_error = Result_syntax.tzfail

let gas_cost_for_bls_proof bls_pk =
  let open Saturation_repr.Syntax in
  let size = Bls.Public_key.size bls_pk in
  Operation_costs.serialization_cost size
  + Michelson_v1_gas.Cost_of.Interpreter.check_signature_on_algo Bls size

(* Validate-time half of the BLS-proof check: reject [Missing] and
   [Unused] proofs (permanent, validate-time errors so the operation
   never enters the mempool) and reserve the gas budget the apply-time
   [pop_verify] will consume. The cryptographic verification itself is
   deferred to {!apply_bls_proof_for_manager_pk}, matching the
   pre-PoC validate/apply split: an op carrying an invalid proof
   passes validation, may be included in a block, fails at apply, and
   leaves the baker the fees — the block remains valid. *)
let check_bls_proof_for_manager_pk remaining_gas source
    (public_key : Signature.Public_key.t) proof =
  let open Result_syntax in
  match (public_key, proof) with
  | Bls _bls_public_key, None ->
      tzfail
        (Validate_errors.Manager.Missing_bls_proof
           {kind = Manager_pk; source; public_key})
  | Bls bls_public_key, Some _proof ->
      let* (_ : Gas.Arith.fp) =
        record_trace
          Validate_errors.Manager.Insufficient_gas_for_manager
          (Gas.consume_from
             (Gas.Arith.fp remaining_gas)
             (gas_cost_for_bls_proof bls_public_key))
      in
      return_unit
  | (Ed25519 _ | Secp256k1 _ | P256 _ | Mldsa44 _), Some _proof ->
      result_error
        (Validate_errors.Manager.Unused_bls_proof
           {kind = Manager_pk; source; public_key})
  | (Ed25519 _ | Secp256k1 _ | P256 _ | Mldsa44 _), None -> return_unit

(* Apply-time half of the BLS-proof check: consume the gas reserved
   at validate and run [pop_verify] for real. A bad proof becomes
   [Incorrect_bls_proof], which fails the operation under
   [allow_manager_failure] semantics — fees are kept, the block is
   valid. *)
let apply_bls_proof_for_manager_pk ctxt (public_key : Signature.Public_key.t)
    proof =
  let open Lwt_result_syntax in
  match (public_key, proof) with
  | Bls bls_public_key, Some proof ->
      let*? ctxt = Gas.consume ctxt (gas_cost_for_bls_proof bls_public_key) in
      let* () =
        fail_unless
          (Signature.pop_verify bls_public_key (Bls.to_bytes proof))
          (Validate_errors.Manager.Incorrect_bls_proof
             {kind = Manager_pk; public_key; proof})
      in
      return ctxt
  | _, _ -> return ctxt

(* Reveal-validation error variants live in [Validate_errors.Manager]
   (registered with stable [validate.operation.*] ids) and the
   "manager-key already revealed" case reuses
   [Contract_manager_storage.Previously_revealed_key] (registered as
   [contract.previously_revealed_key]). The local module declares no
   error types of its own. *)

(* Validation of a Reveal operation.

   We deliberately do not look up [Storage.Contract.Manager] here:
   the apply path's [Contract.reveal_manager_key] still rejects a
   duplicate reveal with [Previously_revealed_key], matching the
   pre-PoC contract that surrounding tests (e.g. [test_reveal.ml])
   rely on via [allow_manager_failure]. The earlier extra check
   would have shifted that rejection to validate-time and broken
   those tests; the apply-time check is sufficient because
   [reveal_manager_key] is the only writer of
   [Storage.Contract.Manager] in the current PoC. *)
let validate_reveal _ctxt remaining_gas address reveal =
  let open Lwt_result_syntax in
  match (reveal, address) with
  | Old_reveal {public_key; proof}, Implicit_hash.Public_key_hash _pkh ->
      let*? () =
        Contract_manager_storage.check_public_key
          public_key
          (Implicit_hash.to_implicit_account address)
      in
      let*? () =
        check_bls_proof_for_manager_pk
          remaining_gas
          (Implicit_hash.to_implicit_account address)
          public_key
          proof
      in
      return_unit

let apply_reveal ~ctxt ~ctxt_before_op address reveal =
  let open Lwt_result_syntax in
  let open Apply_results in
  match reveal with
  | Old_reveal {public_key; proof} ->
      let air = Implicit_hash.to_implicit_account address in
      let source_contract = Contract.Implicit air in
      (* Re-check allocation: fees may have emptied the source
         between validate and apply, in which case the op must fail
         with [Empty_implicit_contract] (matching the pre-PoC
         contract that [test_reveal.ml]'s [test_empty_account_on_reveal]
         relies on). *)
      let* () = Contract.must_be_allocated ctxt source_contract in
      (* Cryptographic BLS proof verification (gas was reserved at
         validate); a bad proof yields [Incorrect_bls_proof] under
         [allow_manager_failure] semantics. *)
      let* ctxt = apply_bls_proof_for_manager_pk ctxt public_key proof in
      let* ctxt =
        Contract.reveal_manager_key ~check_consistency:false ctxt air public_key
      in
      return
        ( ctxt,
          Old_reveal_result
            {consumed_gas = Gas.consumed ~since:ctxt_before_op ~until:ctxt},
          [] )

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

(* The [For_auth] envelope is [<multiple_pks_prefix>.<key_name>.<sig_b58>].
   [.] is safe as a delimiter because:
   - [check_key_name_format] rejects [.] in [key_name];
   - the b58check alphabet does not contain [.], so the signature
     suffix never collides with a delimiter;
   - [String.split_on_char '.'] is strict: extra delimiters land in a
     four-or-more-element list and the decoder fails closed. *)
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

