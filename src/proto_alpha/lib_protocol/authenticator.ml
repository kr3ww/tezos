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
      keys : Authenticator_repr.keys;
      vanity : bytes;
    }

(* Maximum byte length of a key name in the authenticator's storage.
   Keeps storage growth bounded and matches the upper bound the client
   enforces locally. *)
let max_key_name_bytes = 31

(* Allowed characters in key names: ASCII alphanumeric plus [_-].
   Rejects:
   - the [For_auth] wire-format separator [.] (decoder splits on it);
   - the client's [<name>:<key>] CLI separator [:];
   - control bytes and non-ASCII (truncates inconsistently in tooling).
   Keeps "default" and other reasonable identifiers valid. *)
let is_valid_key_name_char c =
  let open Compare.Int in
  let code = Char.code c in
  (Char.code 'a' <= code && code <= Char.code 'z')
  || (Char.code 'A' <= code && code <= Char.code 'Z')
  || (Char.code '0' <= code && code <= Char.code '9')
  || Char.equal c '_' || Char.equal c '-'

type error += Invalid_key_name of {key_name : string; reason : string}

let () =
  let open Data_encoding in
  register_error_kind
    `Permanent
    ~id:"authenticator.invalid_key_name"
    ~title:"Invalid key name in authenticator-contract keys list"
    ~description:
      "The proposed key name is empty, too long, or contains characters that \
       conflict with the For_auth wire format or the client's <name>:<key> CLI \
       separator."
    ~pp:(fun ppf (key_name, reason) ->
      Format.fprintf
        ppf
        "Authenticator.Invalid_key_name: key_name=%S reason=%s"
        key_name
        reason)
    (obj2 (req "key_name" (string Plain)) (req "reason" (string Plain)))
    (function
      | Invalid_key_name {key_name; reason} -> Some (key_name, reason)
      | _ -> None)
    (fun (key_name, reason) -> Invalid_key_name {key_name; reason})

(* The protocol environment v17 [String] module exposes [iter] but not
   [exists]; roll our own to spot the first invalid byte. *)
let string_for_all p s =
  let exception Mismatch in
  try
    String.iter (fun c -> if not (p c) then raise Mismatch) s ;
    true
  with Mismatch -> false

let check_key_name_format key_name =
  let open Result_syntax in
  let open Compare.Int in
  let len = String.length key_name in
  if len = 0 then tzfail (Invalid_key_name {key_name; reason = "empty"})
  else if len > max_key_name_bytes then
    tzfail
      (Invalid_key_name
         {
           key_name;
           reason =
             Format.sprintf
               "longer than %d bytes (got %d)"
               max_key_name_bytes
               len;
         })
  else if not (string_for_all is_valid_key_name_char key_name) then
    tzfail
      (Invalid_key_name
         {
           key_name;
           reason = "contains characters outside the allowed set [a-zA-Z0-9_-]";
         })
  else return_unit

let check_keys_format (keys : Authenticator_repr.keys) =
  List.iter_e (fun (name, _pk) -> check_key_name_format name) keys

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
  match (reveal, address) with
  | Old_reveal _, Tzx_id _ -> tzfail (Old_reveal_with_tzx address)
  | Tzx_reveal _, Public_key_hash _ -> tzfail (Tzx_reveal_with_pkh address)
  | Old_reveal {public_key; proof}, Public_key_hash pkh ->
      let*? () = Contract_manager_storage.check_public_key public_key pkh in
      let*? () =
        check_bls_proof_for_manager_pk remaining_gas pkh public_key proof
      in
      return_unit
  | Tzx_reveal {keys; vanity}, Tzx_id _ ->
      let*? () = check_keys_format keys in
      let revealed_hash =
        Implicit_hash.of_tzx_hash (Authenticator_repr.hash_keys keys ~vanity)
      in
      let*? () =
        error_unless
          (Implicit_hash.equal address revealed_hash)
          (Inconsistent_tzx_reveal {address; revealed_hash; keys; vanity})
      in
      return_unit

(* Seed keys for the auto-originated authenticator KT1 attached to the
   account at reveal time. Single-pk-style reveals seed a one-entry
   list under the reserved "default" name; multi-pk-style reveals
   seed the list directly. *)
let seed_keys_of_reveal reveal =
  match reveal with
  | Old_reveal {public_key; proof = _} -> [("default", public_key)]
  | Tzx_reveal {keys; vanity = _} -> keys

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
    | Tzx_reveal _ ->
        (* The authenticator KT1 originated below carries the reveal's
           [keys] in its initial Michelson storage; nothing extra to
           record here. *)
        return
          ( ctxt,
            Tzx_reveal_result
              {consumed_gas = Gas.consumed ~since:ctxt_before_op ~until:ctxt} )
  in
  (* Auto-originate the authenticator KT1 alongside the reveal bookkeeping.
     This is a protocol-mandated side-effect of the reveal, not work
     the user explicitly requested, so we run it with unlimited gas
     (like the activation-time migration in [Authenticator_migration.init])
     and restore the user-facing gas state on the way out so
     [Gas.consumed] reports only what the reveal itself spent. *)
  let saved_gas_level = Gas.level ctxt in
  let ctxt_unlimited = Gas.set_unlimited ctxt in
  let keys = seed_keys_of_reveal reveal in
  let* ctxt_after_origination, _validator_kt1 =
    Internal_for_authenticator_contract.originate ctxt_unlimited address ~keys
  in
  let ctxt =
    match saved_gas_level with
    | Gas.Unaccounted -> ctxt_after_origination
    | Gas.Limited {remaining} -> Gas.set_limit ctxt_after_origination remaining
  in
  return (ctxt, result, [])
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
