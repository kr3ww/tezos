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

(* SA-v2 (owner-field drop): admin entrypoints at an implicit address
   are protocol-gated to self-Transactions ([sender == destination]) —
   the v1 template's in-script [SENDER == owner] assertion stays as
   defensive duplication for v1 accounts, and the v2 template has no
   owner to assert against. *)
type error +=
  | Admin_not_self_call of {
      source : Implicit_account_repr.t;
      destination : Implicit_account_repr.t;
    }

let () =
  let open Data_encoding in
  register_error_kind
    `Permanent
    ~id:"authenticator.admin_not_self_call"
    ~title:"Authenticator admin entrypoint requires a self-call"
    ~description:
      "The admin entrypoints (%set_keys, %add_key, %remove_key) of an implicit \
       account's authenticator can only be invoked by the account itself, via \
       a self-Transaction."
    ~pp:(fun ppf (source, destination) ->
      Format.fprintf
        ppf
        "Authenticator.Admin_not_self_call: source %a is not the destination \
         account %a"
        Implicit_account_repr.pp
        source
        Implicit_account_repr.pp
        destination)
    (obj2
       (req "source" Implicit_account_repr.encoding)
       (req "destination" Implicit_account_repr.encoding))
    (function
      | Admin_not_self_call {source; destination} -> Some (source, destination)
      | _ -> None)
    (fun (source, destination) -> Admin_not_self_call {source; destination})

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

(* SA-v2: structural validation of an [Init_account]'s initial storage.
   The submitted value must already be the v2 KeyRing storage in
   Optimized form (ground-type values as [Bytes]); validation rejects
   Readable submissions so the address-consistency check stays a pure
   hash of the submitted bytes (no typecheck / re-unparse on the
   validate path) — see the "Storage normalization for hashing"
   decision in the SA-v2 design notes. *)
type error += Invalid_initial_storage of {reason : string}

let () =
  let open Data_encoding in
  register_error_kind
    `Permanent
    ~id:"authenticator.invalid_initial_storage"
    ~title:"Invalid initial storage in Init_account"
    ~description:
      "The initial storage submitted in an Init_account operation is not a \
       well-formed v2 KeyRing storage in Optimized form: a non-empty Michelson \
       sequence of at most 10 (pair string key) entries with the keys as raw \
       bytes."
    ~pp:(fun ppf reason ->
      Format.fprintf ppf "Authenticator.Invalid_initial_storage: %s" reason)
    (obj1 (req "reason" (string Plain)))
    (function Invalid_initial_storage {reason} -> Some reason | _ -> None)
    (fun reason -> Invalid_initial_storage {reason})

let max_keys_per_ring = 10

(* Parse (and thereby validate) the keyring committed by an
   [Init_account]'s initial storage: a Michelson sequence of
   [Pair (String name) (Bytes pk)] entries, with [pk] the canonical
   binary encoding of a public key (the Optimized form of the
   Michelson [key] type) and [name] subject to the same format rules
   as the admin path. Bounds mirror the template's admin entrypoints:
   1..10 entries. *)
let keyring_of_initial_storage (expr : Script_repr.expr) :
    Authenticator_repr.keys tzresult =
  let open Result_syntax in
  let open Micheline in
  let invalid reason = tzfail (Invalid_initial_storage {reason}) in
  match root expr with
  | Seq (_, entries) ->
      let* () =
        if Compare.List_length_with.(entries = 0) then invalid "empty keys list"
        else if Compare.List_length_with.(entries > max_keys_per_ring) then
          invalid "more than 10 keys"
        else return_unit
      in
      List.map_e
        (fun entry ->
          match entry with
          | Prim
              ( _,
                Michelson_v1_primitives.D_Pair,
                [String (_, name); Bytes (_, pk_bytes)],
                [] ) -> (
              match
                Data_encoding.Binary.of_bytes_opt
                  Signature.Public_key.encoding
                  pk_bytes
              with
              | Some pk ->
                  let* () = check_key_name_format name in
                  return (name, pk)
              | None -> invalid "undecodable public-key bytes")
          | Prim (_, Michelson_v1_primitives.D_Pair, [String _; String _], _) ->
              invalid
                "Readable-form key (b58check string); the storage must be \
                 submitted in Optimized form"
          | _ ->
              invalid
                "expected a sequence of (pair string key) entries with keys as \
                 bytes")
        entries
  | _ -> invalid "expected a Michelson sequence"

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
  match reveal with
  | Old_reveal {public_key; proof} ->
      (* SA-v2 cross-arm rule: [Reveal] targets pkh-backed sources
         only; tzx accounts are created via [Init_account]. *)
      let*? () =
        error_when
          (Implicit_account_repr.is_tzx address)
          (Validate_errors.Manager.Reveal_with_tzx_source {source = address})
      in
      let*? () = Contract_manager_storage.check_public_key public_key address in
      let*? () =
        check_bls_proof_for_manager_pk remaining_gas address public_key proof
      in
      return_unit

(* SA-v2 validation of an [Init_account] operation. Cross-arm rule,
   template pin, structural Optimized-form check of the keyring, the
   counterfactual address-consistency hash, and the at-most-once
   guard. The signature check against the supplied keyring runs in
   [Authenticator_contract.check]'s bootstrap path. Decoding gas for
   [initial_storage] was consumed by the caller. *)
let validate_init_account ctxt source ~code_ref ~initial_storage ~salt =
  let open Lwt_result_syntax in
  let*? () =
    error_unless
      (Implicit_account_repr.is_tzx source)
      (Validate_errors.Manager.Init_account_with_non_tzx_source {source})
  in
  let*? () =
    error_unless
      (Script_expr_hash.equal code_ref Authenticator_template.key_ring_v2_hash)
      (Validate_errors.Manager.Init_account_unknown_code_ref {code_ref})
  in
  let*? storage_expr = Script_repr.force_decode initial_storage in
  let*? (_keys : Authenticator_repr.keys) =
    keyring_of_initial_storage storage_expr
  in
  let storage_bytes =
    Data_encoding.Binary.to_bytes_exn Script_repr.expr_encoding storage_expr
  in
  let expected =
    Implicit_account_repr.hash_tzx
      [Script_expr_hash.to_bytes code_ref; storage_bytes; salt]
  in
  let*? () =
    error_unless
      (Implicit_account_repr.equal expected source)
      (Validate_errors.Manager.Init_account_address_mismatch {source; expected})
  in
  let* installed =
    Internal_for_authenticator_contract.is_installed ctxt source
  in
  fail_when
    installed
    (Validate_errors.Manager.Init_account_already_initialized {source})

(* Seed keys for the authenticator installed at the implicit account
   at reveal time. The single revealed pk is seeded under the
   reserved "default" name. *)
let seed_keys_of_reveal reveal =
  match reveal with
  | Old_reveal {public_key; proof = _} -> [("default", public_key)]

let apply_reveal ~ctxt ~ctxt_before_op address reveal =
  let open Lwt_result_syntax in
  let open Apply_results in
  let* ctxt, result =
    match reveal with
    | Old_reveal {public_key; proof} ->
        let source_contract = Contract.Implicit address in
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
        (* Validate the reveal's [Hash -> Public_key] consistency
           without persisting the [Public_key] entry. The slot is
           removed atomically by [install_at_implicit] below; writing
           [Public_key] just to delete it in the same step is wasted
           work. [~check_consistency:false] is sound because validate
           has already cross-checked the pkh against the address. *)
        let* () =
          Contract.check_reveal_consistency
            ~check_consistency:false
            ctxt
            address
            public_key
        in
        return
          ( ctxt,
            Old_reveal_result
              {consumed_gas = Gas.consumed ~since:ctxt_before_op ~until:ctxt} )
  in
  (* SA-V1 item 9: install the authenticator at the implicit account's
     address. This is a protocol-mandated side-effect of the reveal,
     not work the user explicitly requested, so we run it with
     unlimited gas (matching [Authenticator_migration.init]) and
     restore the user-facing gas state on the way out so
     [Gas.consumed] reports only what the reveal itself spent. *)
  let saved_gas_level = Gas.level ctxt in
  let ctxt_unlimited = Gas.set_unlimited ctxt in
  let keys = seed_keys_of_reveal reveal in
  let* ctxt_after_install =
    Internal_for_authenticator_contract.install_at_implicit
      ctxt_unlimited
      address
      ~keys
  in
  let ctxt =
    match saved_gas_level with
    | Gas.Unaccounted -> ctxt_after_install
    | Gas.Limited {remaining} -> Gas.set_limit ctxt_after_install remaining
  in
  return (ctxt, result, [])

(* SA-v2 apply of an [Init_account]: install the v2 authenticator at
   the tzx address. All counterfactual checks ran at validate time;
   here we re-check allocation (fees may have emptied the source
   between validate and apply, mirroring [apply_reveal]) and write the
   two storage slots. The operation's own counter bump (handled by the
   generic manager machinery) establishes the account's manager-op
   counter; there is no [Manager] slot to touch. The storage writes
   are carbonated, so they charge the operation's gas directly —
   unlike the v1 install, which is a protocol-mandated side-effect of
   [Reveal] and runs gas-unlimited. *)
let apply_init_account ~ctxt ~ctxt_before_op source ~initial_storage =
  let open Lwt_result_syntax in
  let open Apply_results in
  let* () = Contract.must_be_allocated ctxt (Contract.Implicit source) in
  let* ctxt, storage_size =
    Internal_for_authenticator_contract.install_v2_at_implicit
      ctxt
      source
      ~initial_storage
  in
  return
    ( ctxt,
      Init_account_result
        {
          (* The storage burn is debited by the generic
             storage-fees step in [Apply], which appends its
             balance updates to this list. *)
          balance_updates = [];
          consumed_gas = Gas.consumed ~since:ctxt_before_op ~until:ctxt;
          storage_size;
        },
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

let encode_sig_multiple_pks ~key_name si =
  Format.sprintf
    "%s%c%s%c%s"
    multiple_pks_prefix
    separator
    key_name
    separator
    (Signature.to_b58check si)
