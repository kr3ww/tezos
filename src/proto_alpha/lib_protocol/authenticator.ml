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

   For [Public_key_hash _] sources we deliberately do not look up
   [Storage.Contract.Manager] here: the apply path's
   [Contract.reveal_manager_key] still rejects a duplicate reveal
   with [Previously_revealed_key], matching the pre-PoC contract that
   surrounding tests (e.g. [test_reveal.ml]) rely on via
   [allow_manager_failure]. The earlier extra check would have shifted
   that rejection to validate-time and broken those tests; the
   apply-time check is sufficient because [reveal_manager_key] is the
   only writer of [Storage.Contract.Manager] in the current PoC.

   For [Tzx_id _] sources there is no [Storage.Contract.Manager]
   entry to consult; the consistency between the address and the
   revealed keys is checked in the second match below. *)
let validate_reveal _ctxt remaining_gas address reveal =
  let open Lwt_result_syntax in
  match (reveal, address) with
  | Old_reveal _, Implicit_hash.Tzx_id _ ->
      tzfail (Validate_errors.Manager.Old_reveal_with_tzx address)
  | Tzx_reveal _, Public_key_hash _ ->
      tzfail (Validate_errors.Manager.Tzx_reveal_with_pkh address)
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
          (Validate_errors.Manager.Inconsistent_tzx_reveal
             {address; revealed_hash; keys; vanity})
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
    | Old_reveal {public_key; proof} ->
        let pkh = pkh_of_implicit_hash_when_pkh_backed address in
        let source_contract = Contract.Implicit pkh in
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
        (* [~check_consistency:false] is sound because validate has
           already cross-checked the pkh against the address. *)
        let* ctxt =
          Contract.reveal_manager_key
            ~check_consistency:false
            ctxt
            pkh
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

let encode_sig_multiple_pks ~key_name si =
  Format.sprintf
    "%s%c%s%c%s"
    multiple_pks_prefix
    separator
    key_name
    separator
    (Signature.to_b58check si)
