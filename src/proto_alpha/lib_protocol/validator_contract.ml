(*****************************************************************************)
(*                                                                           *)
(* SPDX-License-Identifier: MIT                                              *)
(* SPDX-FileCopyrightText: 2026 Nomadic Labs, <contact@nomadic-labs.com>     *)
(*                                                                           *)
(*****************************************************************************)

open Alpha_context

(* Hard cap on gas the view is allowed to consume. Expressed both as
   [Gas.cost] (for the pre-charge in [Validate.Manager.check_contents_list
   via [consume_gas_for_sig_check]]) and [Arith.fp] (for [Gas.set_limit]
   when bounding the interpreter run). 100_000 milligas covers one
   [CHECK_SIGNATURE] on a bounded list of up to 10 keys plus the
   synthetic-viewer-script decode + interpreter overhead, with headroom.
   TODO-PA: derive from actual measurement once the reference contract
   is benchmarked. *)
let global_gas_cap_cost =
  Gas.atomic_step_cost (Saturation_repr.safe_int 100_000)

let global_gas_cap = Gas.fp_of_milligas_int 100_000

type error +=
  | Validator_contract_missing_script of {
      source : Signature.Public_key_hash.t;
      validator : Contract_hash.t;
    }
  | Validator_contract_missing_view of {
      source : Signature.Public_key_hash.t;
      validator : Contract_hash.t;
    }
  | Validator_contract_wrong_view_type of {
      source : Signature.Public_key_hash.t;
      validator : Contract_hash.t;
    }
  | Validator_rejected of {
      source : Signature.Public_key_hash.t;
      validator : Contract_hash.t;
    }
  | Validator_out_of_gas of {
      source : Signature.Public_key_hash.t;
      validator : Contract_hash.t;
    }
  | Validator_unexpected_failure of {
      source : Signature.Public_key_hash.t;
      validator : Contract_hash.t;
    }

let register_variant ~id ~title ~description ~proj ~inj =
  let open Data_encoding in
  register_error_kind
    `Permanent
    ~id:("validator_contract." ^ id)
    ~title
    ~description
    ~pp:(fun ppf (source, validator) ->
      Format.fprintf
        ppf
        "Validator_contract.%s: source=%a, validator=%a"
        id
        Signature.Public_key_hash.pp
        source
        Contract_hash.pp
        validator)
    (obj2
       (req "source" Signature.Public_key_hash.encoding)
       (req "validator" Contract_hash.encoding))
    proj
    inj

let () =
  register_variant
    ~id:"missing_script"
    ~title:"Validator contract has no script"
    ~description:
      "The account's mapped validator contract is not originated or has no \
       script."
    ~proj:(function
      | Validator_contract_missing_script {source; validator} ->
          Some (source, validator)
      | _ -> None)
    ~inj:(fun (source, validator) ->
      Validator_contract_missing_script {source; validator}) ;
  register_variant
    ~id:"missing_view"
    ~title:"Validator contract is missing %validate_manager view"
    ~description:
      "The mapped validator contract does not expose a %validate_manager \
       on-chain view."
    ~proj:(function
      | Validator_contract_missing_view {source; validator} ->
          Some (source, validator)
      | _ -> None)
    ~inj:(fun (source, validator) ->
      Validator_contract_missing_view {source; validator}) ;
  register_variant
    ~id:"wrong_view_type"
    ~title:"Validator contract %validate_manager view has wrong type"
    ~description:
      "The %validate_manager view does not match the expected parameter or \
       return type."
    ~proj:(function
      | Validator_contract_wrong_view_type {source; validator} ->
          Some (source, validator)
      | _ -> None)
    ~inj:(fun (source, validator) ->
      Validator_contract_wrong_view_type {source; validator}) ;
  register_variant
    ~id:"rejected"
    ~title:"Validator contract rejected the operation"
    ~description:
      "The %validate_manager view executed FAILWITH — the operation is not \
       authorized by the validator."
    ~proj:(function
      | Validator_rejected {source; validator} -> Some (source, validator)
      | _ -> None)
    ~inj:(fun (source, validator) -> Validator_rejected {source; validator}) ;
  register_variant
    ~id:"out_of_gas"
    ~title:"Validator contract exceeded the gas cap"
    ~description:
      "The %validate_manager view exhausted the protocol-imposed gas cap \
       during validation."
    ~proj:(function
      | Validator_out_of_gas {source; validator} -> Some (source, validator)
      | _ -> None)
    ~inj:(fun (source, validator) -> Validator_out_of_gas {source; validator}) ;
  register_variant
    ~id:"unexpected_failure"
    ~title:"Validator contract raised an unexpected runtime error"
    ~description:
      "The %validate_manager view failed with a runtime error other than \
       FAILWITH or out-of-gas."
    ~proj:(function
      | Validator_unexpected_failure {source; validator} ->
          Some (source, validator)
      | _ -> None)
    ~inj:(fun (source, validator) ->
      Validator_unexpected_failure {source; validator})

(* The [Generic_operation] watermark byte. Constant [0x03]; this is
   shell-level state that the protocol environment does not expose as
   a function, so we spell it out here. Must stay in sync with
   [Signature_v2.bytes_of_watermark] in [src/lib_crypto/]. Only kept
   in OCaml: the view receives bytes that [CHECK_SIGNATURE] can verify
   directly, so the contract does not embed protocol-specific
   watermark knowledge. *)
let generic_operation_watermark = Bytes.of_string "\x03"

(* Unsigned operation bytes with the [Generic_operation] watermark
   prepended, matching what [Operation_repr.check_manager_op_signature]
   verifies in the legacy path. *)
let signed_bytes_of_manager_op (type kind) (op : kind Kind.manager operation) =
  let unsigned =
    Operation.serialize_unsigned_operation Operation.unsigned_encoding op
  in
  Bytes.cat generic_operation_watermark unsigned

(* Build the Michelson value of type
   [pair bytes (or signature (pair string signature))] from the parsed
   signature case. Returned at [int] locations so it can be embedded
   directly inside the viewer script body (which strips locations once
   at the top). *)
let build_view_input ~unsigned_bytes ~sig_case =
  let open Micheline in
  let loc = 0 in
  let sig_expr signature =
    (* Signatures can be passed as bytes; the typechecker accepts bytes
       for a [signature] target via the binary encoding. Alternative: a
       [String (loc, Signature.to_b58check signature)] — less compact but
       easier to inspect in traces. *)
    Bytes (loc, Data_encoding.Binary.to_bytes_exn Signature.encoding signature)
  in
  let sig_case_expr =
    match sig_case with
    | `Signature_alone signature ->
        Prim (loc, Michelson_v1_primitives.D_Left, [sig_expr signature], [])
    | `For_auth (name, signature) ->
        Prim
          ( loc,
            Michelson_v1_primitives.D_Right,
            [
              Prim
                ( loc,
                  Michelson_v1_primitives.D_Pair,
                  [String (loc, name); sig_expr signature],
                  [] );
            ],
            [] )
  in
  Prim
    ( loc,
      Michelson_v1_primitives.D_Pair,
      [Bytes (loc, unsigned_bytes); sig_case_expr],
      [] )

(* Build the synthetic viewer script that calls the [%validate_manager]
   view on the target validator KT1. Pattern (identical in spirit to
   [View_helpers.make_michelson_viewer_script] in [lib_plugin/]):

   parameter unit ;
   storage (option unit) ;
   code { DROP ;
          PUSH address "<kt1>" ;
          PUSH <input_ty> <input> ;
          VIEW "validate_manager" unit ;
          NIL operation ; PAIR } *)
let make_viewer_script validator view_input =
  let open Micheline in
  let loc = 0 in
  let address_expr =
    String (loc, Contract.to_b58check (Contract.Originated validator))
  in
  let push ty value =
    Prim (loc, Michelson_v1_primitives.I_PUSH, [ty; value], [])
  in
  (* Input Michelson type:
       pair bytes (or signature (pair string signature)) *)
  let input_ty =
    Prim
      ( loc,
        Michelson_v1_primitives.T_pair,
        [
          Prim (loc, Michelson_v1_primitives.T_bytes, [], []);
          Prim
            ( loc,
              Michelson_v1_primitives.T_or,
              [
                Prim (loc, Michelson_v1_primitives.T_signature, [], []);
                Prim
                  ( loc,
                    Michelson_v1_primitives.T_pair,
                    [
                      Prim (loc, Michelson_v1_primitives.T_string, [], []);
                      Prim (loc, Michelson_v1_primitives.T_signature, [], []);
                    ],
                    [] );
              ],
              [] );
        ],
        [] )
  in
  let unit_ty = Prim (loc, Michelson_v1_primitives.T_unit, [], []) in
  let body =
    Seq
      ( loc,
        [
          Prim (loc, Michelson_v1_primitives.I_DROP, [], []);
          push
            (Prim (loc, Michelson_v1_primitives.T_address, [], []))
            address_expr;
          push input_ty view_input;
          Prim
            ( loc,
              Michelson_v1_primitives.I_VIEW,
              [String (loc, "validate_manager"); unit_ty],
              [] );
          Prim
            ( loc,
              Michelson_v1_primitives.I_NIL,
              [Prim (loc, Michelson_v1_primitives.T_operation, [], [])],
              [] );
          Prim (loc, Michelson_v1_primitives.I_PAIR, [], []);
        ] )
  in
  let storage_ty =
    Prim (loc, Michelson_v1_primitives.T_option, [unit_ty], [])
  in
  let code =
    strip_locations
      (Seq
         ( loc,
           [
             Prim (loc, Michelson_v1_primitives.K_parameter, [unit_ty], []);
             Prim (loc, Michelson_v1_primitives.K_storage, [storage_ty], []);
             Prim (loc, Michelson_v1_primitives.K_code, [body], []);
           ] ))
  in
  let initial_storage =
    strip_locations (Prim (loc, Michelson_v1_primitives.D_None, [], []))
  in
  Script.{code = lazy_expr code; storage = lazy_expr initial_storage}

(* Success state of the viewer: its storage is [Some Unit]. Anything else
   means the VIEW call returned [None] at the Michelson level — the
   target script was missing, had no [%validate_manager] view, or the
   view's type didn't match. *)
let is_some_unit storage =
  match Micheline.root storage with
  | Micheline.Prim
      ( _,
        Michelson_v1_primitives.D_Some,
        [Micheline.Prim (_, Michelson_v1_primitives.D_Unit, [], [])],
        _ ) ->
      true
  | _ -> false

type error += Validator_not_mapped of Signature.Public_key_hash.t

let () =
  let open Data_encoding in
  register_error_kind
    `Permanent
    ~id:"validator_contract.not_mapped"
    ~title:"Source has no validator KT1 in Storage.Contract.Validator"
    ~description:
      "The source's per-account validator KT1 was not found in the protocol \
       storage; this should be unreachable post-migration for any allocated \
       account."
    ~pp:(fun ppf source ->
      Format.fprintf
        ppf
        "Validator_contract.Validator_not_mapped: source=%a"
        Signature.Public_key_hash.pp
        source)
    (obj1 (req "source" Signature.Public_key_hash.encoding))
    (function Validator_not_mapped source -> Some source | _ -> None)
    (fun source -> Validator_not_mapped source)

let check ctxt ~chain_id source (op : 'kind Kind.manager operation) =
  let open Lwt_result_syntax in
  let* validator =
    let* opt =
      Internal_for_validator_contract.find ctxt (Implicit_hash.of_pkh source)
    in
    match opt with
    | Some kt1 -> return kt1
    | None -> tzfail (Validator_not_mapped source)
  in
  (* Parse [op_signature] into a structured [sig_case] before handing
     the view a string it would have to re-parse. *)
  let*? sig_case =
    let open Result_syntax in
    match op.protocol_data.signature with
    | None -> tzfail Operation.Missing_signature
    | Some (Signature_alone s) -> return (`Signature_alone s)
    | Some (For_auth s) ->
        let* name, signature = Authenticator.decode_sig_multiple_pks s in
        return (`For_auth (name, signature))
  in
  let unsigned_bytes = signed_bytes_of_manager_op op in
  let view_input = build_view_input ~unsigned_bytes ~sig_case in
  let viewer_script = make_viewer_script validator view_input in
  let now = Script_timestamp.now ctxt in
  let level =
    Script_int.abs
      (Script_int.of_int32 (Raw_level.to_int32 (Level.current ctxt).level))
  in
  (* [self] points at the target contract rather than the (non-existent)
     viewer. The viewer never reads SELF/SENDER, so these are cosmetic. *)
  let step_constants : Script_typed_ir.step_constants =
    {
      sender = Destination.Contract (Contract.Originated validator);
      payer = source;
      self = validator;
      amount = Tez.zero;
      balance = Tez.zero;
      chain_id;
      now;
      level;
    }
  in
  (* TODO-PA: bound the interpreter to exactly [global_gas_cap] without
     blowing the rest of the operation's accounting. [Gas.set_limit]
     resets the remaining gas rather than capping it relative to the
     currently-consumed amount, which would double-charge the
     pre-charged cap. For v1 the view runs within the operation's
     existing budget; the pre-charge in
     [consume_gas_for_sig_check = global_gas_cap_cost] is the symbolic
     debit, and the actual consumption is whatever the view costs.
     Phase 6 hardening will introduce a true cap once the gas APIs
     allow it. *)
  let*! execute_result =
    Script_interpreter.execute
      ctxt
      Script_ir_unparser.Readable
      step_constants
      ~cached_script:None
      ~script:(Script.Script viewer_script)
      ~entrypoint:Entrypoint.default
      ~parameter:
        (Micheline.strip_locations
           (Micheline.Prim (0, Michelson_v1_primitives.D_Unit, [], [])))
      ~internal:true
  in
  (* Any interpreter error is wrapped with [Validator_rejected] on top
     so wallets can match on a stable protocol error; the raw
     [Script_interpreter] trace (FAILWITH payload, out-of-gas, etc.)
     stays underneath as a diagnostic. TODO-PA: once the protocol
     environment exposes trace inspection, split into
     [Validator_rejected] vs [Validator_out_of_gas] vs
     [Validator_unexpected_failure]. *)
  match
    Error_monad.record_trace
      (Validator_rejected {source; validator})
      execute_result
  with
  | Error _ as e -> Lwt.return e
  | Ok ({Script_interpreter.storage; _}, _ctxt_after) ->
      if is_some_unit storage then return_unit
      else tzfail (Validator_contract_missing_view {source; validator})
