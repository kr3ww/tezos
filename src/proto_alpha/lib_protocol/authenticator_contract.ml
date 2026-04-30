(*****************************************************************************)
(*                                                                           *)
(* SPDX-License-Identifier: MIT                                              *)
(* SPDX-FileCopyrightText: 2026 Nomadic Labs, <contact@nomadic-labs.com>     *)
(*                                                                           *)
(*****************************************************************************)

open Alpha_context

(* Hard cap on gas the view is allowed to consume during one
   manager-operation check. The cap depends on the algorithm of the
   key the view will run [CHECK_SIGNATURE] against, so cheaper algos
   pay tighter pre-charges than expensive ones (BLS is the outlier).

   The cap is sized for the worst observed workload — a max-message
   [sc_rollup_add_messages] op with the view processing the entire
   unsigned bytes — so it covers small hot-cache transfers as well as
   pathological cold-cache + huge-op cases. Empirical measurement:
   P256 cold-cache view on a max-size op consumed ~9_740 atomic-step
   gas; the per-algo caps below carry ~20% headroom on top of that
   measurement plus the per-algo [CHECK_SIGNATURE] cost differential.

   Mldsa44 (post-quantum, tz5) shares the classical bucket because
   its bench-derived [CHECK_SIGNATURE] cost curve matches Ed25519's
   (65_800 + 1.125 * size milligas, see
   [michelson_v1_gas_costs_generated.cost_N_ICheck_signature_mldsa44]):
   ML-DSA verification is fast despite the larger key/signature
   material, so Mldsa44 fits inside the same 12_000-gas envelope as
   Ed25519/Secp256k1/P256. {!Bls_cap} stays separate because BLS's
   pairing-based verification adds ~1_500 atomic gas per CHECK
   over the classical baseline. The Signature_alone tz5 path is
   pinned by [test_bench_view_gas_per_algo_mldsa44] in
   [tezt/tests/authenticator_contract.ml].

   The [For_auth] (multi-key authenticator) case pays the
   [Multi_key_cap] (= BLS cap) because resolving the precise key's
   algo at validate would require decoding the [For_auth] envelope
   and looking up the named key in the authenticator's storage — i.e.
   replicating part of the view's own work. The PoC accepts a small
   over-charge for [For_auth] flows in exchange for keeping validate
   cheap; see {!session-notes/per-algo-gas-cap-tradeoff.md}.

   {b Op-size dimension — considered and deferred.} A natural follow-up
   is to make the cap depend on op-size as well as algo, so typical
   small ops (~200 bytes) pay a tighter pre-charge than the
   max-message [sc_rollup_add_messages] worst case. The bench-derived
   per-byte costs the view actually pays, however, are too small to
   move the cap meaningfully: [cost_DECODING_MICHELINE_bytes]
   (= 20 milligas/byte, [script_repr_costs_generated.ml]) plus
   [cost_N_ICheck_signature_*] (= 1.125 milligas/byte for classical,
   3 milligas/byte for BLS, [michelson_v1_gas_costs_generated.ml])
   sum to ~0.02 atomic gas/byte. Across the realistic 0..5_000-byte
   range that is ~100 atomic gas of variation — within the ~20%
   headroom already baked into the flat caps. A linear formula
   [base + per_byte * size] calibrated against the 9_740 max-message
   measurement would collapse to effectively the same flat cap.
   Refining the cap further would require new benches that measure
   view consumption at small/medium/large op sizes (the existing
   [test_bench_view_gas*] tests are acceptance canaries, not
   measurement harnesses). Revisit when such bench data exists; see
   {!session-notes/per-algo-gas-cap-tradeoff.md} §"Op-size
   refinement". *)
type gas_cap_kind =
  | Ed25519_cap
  | Secp256k1_cap
  | P256_cap
  | Bls_cap
  | Mldsa44_cap
  | Multi_key_cap

let gas_cap_milligas_of_kind = function
  | Ed25519_cap | Secp256k1_cap | P256_cap | Mldsa44_cap -> 12_000_000
  | Bls_cap | Multi_key_cap -> 14_000_000

let gas_cap_cost_of_kind kind =
  Gas.atomic_step_cost
    (Saturation_repr.safe_int (gas_cap_milligas_of_kind kind))

let gas_cap_of_kind kind =
  Gas.fp_of_milligas_int (gas_cap_milligas_of_kind kind)

let gas_cap_kind_of_pk : Signature.public_key -> gas_cap_kind = function
  | Ed25519 _ -> Ed25519_cap
  | Secp256k1 _ -> Secp256k1_cap
  | P256 _ -> P256_cap
  | Bls _ -> Bls_cap
  | Mldsa44 _ -> Mldsa44_cap

let gas_cap_kind_of_pkh : Signature.public_key_hash -> gas_cap_kind = function
  | Ed25519 _ -> Ed25519_cap
  | Secp256k1 _ -> Secp256k1_cap
  | P256 _ -> P256_cap
  | Bls _ -> Bls_cap
  | Mldsa44 _ -> Mldsa44_cap

(* Worst-case cap for callers that don't have an op in hand (e.g., the
   protocol-test [Op.default_low_gas_limit] helper). *)
let global_gas_cap_cost = gas_cap_cost_of_kind Multi_key_cap

(* Status of the variants below, as of this commit:

   - [Authenticator_contract_missing_script] / [_missing_view] /
     [_wrong_view_type]: live. Emitted by [check_via_view] when the
     view's [option unit] return is something other than [Some Unit]
     after a successful execute (i.e. the [VIEW] instruction returned
     [None], which the protocol can't tell apart between "no script",
     "no view of that name", and "view existed but typechecker rejected
     the input or output type"). All three currently collapse onto
     [Authenticator_contract_missing_view] as a conservative default;
     the other two are reserved for a future refinement that
     distinguishes them.

   - [Authenticator_contract_rejected]: live umbrella. Wraps every
     interpreter error from the view's [Script_interpreter.execute]
     — FAILWITH (e.g. ["authenticator: bad_signature"]), out-of-gas
     against [global_gas_cap], unexpected runtime errors. The raw
     trace stays underneath via [Error_monad.record_trace] so the
     printed error preserves the diagnostic detail; only the
     wallet-visible top-level id is the umbrella.

   - [Authenticator_contract_out_of_gas] / [_unexpected_failure]:
     reserved but UNREACHABLE today. They have stable error ids so
     wallets and indexers can pin them in advance, but no code path
     emits them. The decision to split the umbrella into these two
     plus [_rejected] is gated on the protocol environment exposing a
     way to inspect the trace from [Script_interpreter.execute] (in
     v17 [type 'err trace] is abstract — see [check_via_view] below
     for the rationale). Until that's available, treating these as
     live emissions would mean string-grepping the trace's printed
     form, which is not a stable contract. *)
type error +=
  | Authenticator_contract_missing_script of {
      source : Signature.Public_key_hash.t;
      authenticator : Contract_hash.t;
    }
  | Authenticator_contract_missing_view of {
      source : Signature.Public_key_hash.t;
      authenticator : Contract_hash.t;
    }
  | Authenticator_contract_wrong_view_type of {
      source : Signature.Public_key_hash.t;
      authenticator : Contract_hash.t;
    }
  | Authenticator_contract_rejected of {
      source : Signature.Public_key_hash.t;
      authenticator : Contract_hash.t;
    }
  | Authenticator_contract_out_of_gas of {
      source : Signature.Public_key_hash.t;
      authenticator : Contract_hash.t;
    }
  | Authenticator_contract_unexpected_failure of {
      source : Signature.Public_key_hash.t;
      authenticator : Contract_hash.t;
    }

let register_variant ~id ~title ~description ~proj ~inj =
  let open Data_encoding in
  register_error_kind
    `Permanent
    ~id:("authenticator_contract." ^ id)
    ~title
    ~description
    ~pp:(fun ppf (source, authenticator) ->
      Format.fprintf
        ppf
        "Authenticator_contract.%s: source=%a, authenticator=%a"
        id
        Signature.Public_key_hash.pp
        source
        Contract_hash.pp
        authenticator)
    (obj2
       (req "source" Signature.Public_key_hash.encoding)
       (req "authenticator" Contract_hash.encoding))
    proj
    inj

let () =
  register_variant
    ~id:"missing_script"
    ~title:"Authenticator contract has no script"
    ~description:
      "The account's mapped authenticator contract is not originated or has no \
       script."
    ~proj:(function
      | Authenticator_contract_missing_script {source; authenticator} ->
          Some (source, authenticator)
      | _ -> None)
    ~inj:(fun (source, authenticator) ->
      Authenticator_contract_missing_script {source; authenticator}) ;
  register_variant
    ~id:"missing_view"
    ~title:"Authenticator contract is missing %authenticate_manager view"
    ~description:
      "The mapped authenticator contract does not expose a \
       %authenticate_manager on-chain view."
    ~proj:(function
      | Authenticator_contract_missing_view {source; authenticator} ->
          Some (source, authenticator)
      | _ -> None)
    ~inj:(fun (source, authenticator) ->
      Authenticator_contract_missing_view {source; authenticator}) ;
  register_variant
    ~id:"wrong_view_type"
    ~title:"Authenticator contract %authenticate_manager view has wrong type"
    ~description:
      "The %authenticate_manager view does not match the expected parameter or \
       return type."
    ~proj:(function
      | Authenticator_contract_wrong_view_type {source; authenticator} ->
          Some (source, authenticator)
      | _ -> None)
    ~inj:(fun (source, authenticator) ->
      Authenticator_contract_wrong_view_type {source; authenticator}) ;
  register_variant
    ~id:"rejected"
    ~title:"Authenticator contract rejected the operation"
    ~description:
      "The %authenticate_manager view executed FAILWITH — the operation is not \
       authorized by the authenticator."
    ~proj:(function
      | Authenticator_contract_rejected {source; authenticator} ->
          Some (source, authenticator)
      | _ -> None)
    ~inj:(fun (source, authenticator) ->
      Authenticator_contract_rejected {source; authenticator}) ;
  register_variant
    ~id:"out_of_gas"
    ~title:"Authenticator contract exceeded the gas cap"
    ~description:
      "The %authenticate_manager view exhausted the protocol-imposed gas cap \
       during validation."
    ~proj:(function
      | Authenticator_contract_out_of_gas {source; authenticator} ->
          Some (source, authenticator)
      | _ -> None)
    ~inj:(fun (source, authenticator) ->
      Authenticator_contract_out_of_gas {source; authenticator}) ;
  register_variant
    ~id:"unexpected_failure"
    ~title:"Authenticator contract raised an unexpected runtime error"
    ~description:
      "The %authenticate_manager view failed with a runtime error other than \
       FAILWITH or out-of-gas."
    ~proj:(function
      | Authenticator_contract_unexpected_failure {source; authenticator} ->
          Some (source, authenticator)
      | _ -> None)
    ~inj:(fun (source, authenticator) ->
      Authenticator_contract_unexpected_failure {source; authenticator})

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

(* Build the synthetic viewer script that calls the [%authenticate_manager]
   view on the target authenticator KT1. Pattern (identical in spirit to
   [View_helpers.make_michelson_viewer_script] in [lib_plugin/]):

   parameter unit ;
   storage (option unit) ;
   code { DROP ;
          PUSH address "<kt1>" ;
          PUSH <input_ty> <input> ;
          VIEW "authenticate_manager" unit ;
          NIL operation ; PAIR } *)
let make_viewer_script authenticator view_input =
  let open Micheline in
  let loc = 0 in
  let address_expr =
    String (loc, Contract.to_b58check (Contract.Originated authenticator))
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
              [String (loc, "authenticate_manager"); unit_ty],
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
   target script was missing, had no [%authenticate_manager] view, or the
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

type error += Authenticator_contract_not_mapped of Signature.Public_key_hash.t

let () =
  let open Data_encoding in
  register_error_kind
    `Permanent
    ~id:"authenticator_contract.not_mapped"
    ~title:
      "Source has no authenticator KT1 in \
       Storage.Contract.Authenticator_contract"
    ~description:
      "The source's per-account authenticator KT1 was not found in the \
       protocol storage; this should be unreachable post-migration for any \
       allocated account."
    ~pp:(fun ppf source ->
      Format.fprintf
        ppf
        "Authenticator_contract.Authenticator_contract_not_mapped: source=%a"
        Signature.Public_key_hash.pp
        source)
    (obj1 (req "source" Signature.Public_key_hash.encoding))
    (function
      | Authenticator_contract_not_mapped source -> Some source | _ -> None)
    (fun source -> Authenticator_contract_not_mapped source)

(* Peek at the head [Reveal] of a manager-op contents list. Tezos
   enforces that [Reveal] (when present) is the first op in a batch,
   so the head is the only place to look. *)
let peek_head_reveal (type kind)
    (contents_list : kind Kind.manager contents_list) : reveal option =
  let head_op : type k. k Kind.manager contents -> _ = function
    | Manager_operation {operation = Reveal r; _} -> Some r
    | Manager_operation _ -> None
  in
  match contents_list with Single c -> head_op c | Cons (c, _) -> head_op c

(* Source pkh of a manager batch (counter sanity ensures all entries
   share the same source). *)
let source_of_op : type kind.
    kind Kind.manager operation -> Signature.public_key_hash =
 fun op ->
  match op.protocol_data.contents with
  | Single (Manager_operation {source; _})
  | Cons (Manager_operation {source; _}, _) ->
      source

(* Cap-kind dispatch for an op whose signature material we have on
   the wire. We only resolve the cap precisely in two cases:

   - the head content is an [Old_reveal]: the public key it carries
     is the algo we will check against;
   - no [Reveal] in the batch and the signature is [Signature_alone _]:
     the source's mapped authenticator's [default] key matches the
     source pkh by the seeding contract in [Authenticator.apply_reveal]
     (single-key authenticators are PKH-shaped), so the source's algo
     is the algo.

   For every other case (including [For_auth _] and [Tzx_reveal _])
   we fall back to {!Multi_key_cap}. Resolving the precise algo for
   [For_auth _] would require decoding the envelope and reading the
   authenticator's parsed keys list at validate, replicating the
   view's own lookup. The PoC accepts the slight over-charge in
   exchange for keeping validate cheap and oblivious to the keys
   list — see [session-notes/per-algo-gas-cap-tradeoff.md]. *)
let gas_cap_kind_for_op : type kind. kind Kind.manager operation -> gas_cap_kind
    =
 fun op ->
  let source = source_of_op op in
  match
    (op.protocol_data.signature, peek_head_reveal op.protocol_data.contents)
  with
  | _, Some (Old_reveal {public_key; _}) -> gas_cap_kind_of_pk public_key
  | Some (Signature_alone _), None -> gas_cap_kind_of_pkh source
  | _ -> Multi_key_cap

let gas_cap_cost_for_op op = gas_cap_cost_of_kind (gas_cap_kind_for_op op)

(* Same dispatch as {!gas_cap_kind_for_op}, but takes signature and
   manager contents-list separately so callers (notably [Apply]) can
   reach it after a [Manager_operation] pattern match without needing
   the operation to be re-typed as [_ Kind.manager operation]. *)
let gas_cap_kind_for_manager_contents : type kind.
    signature:op_signature option ->
    kind Kind.manager contents_list ->
    gas_cap_kind =
 fun ~signature contents ->
  let head_reveal = peek_head_reveal contents in
  let source =
    match contents with
    | Single (Manager_operation {source; _})
    | Cons (Manager_operation {source; _}, _) ->
        source
  in
  match (signature, head_reveal) with
  | _, Some (Old_reveal {public_key; _}) -> gas_cap_kind_of_pk public_key
  | Some (Signature_alone _), None -> gas_cap_kind_of_pkh source
  | _ -> Multi_key_cap

let gas_cap_cost_for_manager_contents ~signature contents =
  gas_cap_cost_of_kind (gas_cap_kind_for_manager_contents ~signature contents)

(* Same dispatch as {!gas_cap_kind_for_op}, exposed on the
   kind-erased {!packed_operation} type for callers that don't (and
   can't) refine the kind statically — e.g. the protocol-test
   {!Op} helpers. Treats [signature = None] like
   [Signature_alone _]: protocol-test helpers build an unsigned
   dummy first to size the gas_limit and only sign afterwards, so
   matching the post-signing default-key path here keeps the
   helper's gas_limit aligned with the cap the protocol will charge
   on the actual signed op. *)
let gas_cap_kind_for_packed_op (packed : packed_operation) : gas_cap_kind =
  let dispatch : type k. op_signature option -> k contents_list -> gas_cap_kind
      =
   fun signature contents ->
    let head_kind : type m. op_signature option -> m Kind.manager contents -> _
        =
     fun signature -> function
       | Manager_operation {source; operation; _} -> (
           match (operation, signature) with
           | Reveal (Old_reveal {public_key; _}), _ ->
               gas_cap_kind_of_pk public_key
           | _, Some (For_auth _) -> Multi_key_cap
           | _, (Some (Signature_alone _) | None) -> gas_cap_kind_of_pkh source)
    in
    match contents with
    | Single (Manager_operation _ as c) -> head_kind signature c
    | Cons ((Manager_operation _ as c), _) -> head_kind signature c
    | Single _ | Cons _ -> Multi_key_cap
  in
  let (Operation_data {contents; signature}) = packed.protocol_data in
  dispatch signature contents

let gas_cap_cost_for_packed_op packed =
  gas_cap_cost_of_kind (gas_cap_kind_for_packed_op packed)

(* Bootstrap path for a source with no mapped authenticator (post-migration
   this is only reachable for unallocated accounts whose first op is a
   [Reveal]). The reveal payload itself carries the keys the source is
   committing to: verify the operation signature directly against
   them, mirroring the legacy [Operation.check_manager_op_signature]
   path. The authenticator KT1 will be originated at apply time of the
   reveal, so subsequent operations from this source go through the
   regular view-based path. *)
let check_first_reveal ctxt source (op : 'kind Kind.manager operation) =
  let open Lwt_result_syntax in
  match peek_head_reveal op.protocol_data.contents with
  | None ->
      (* No [Reveal] in this batch and no authenticator mapped for
         the source — semantically the source is "unrevealed". Defer
         to the legacy manager-key storage to surface the canonical
         [Unrevealed_manager_key] / [Missing_manager_contract] error
         that pre-existing tests (e.g.
         [test_manager_operation_validation.ml::test_unrevealed_key])
         pin. If [get_manager_key] unexpectedly returns [Public_key _]
         (impossible post-migration: a revealed source always has an
         authenticator), fall back to
         [Authenticator_contract_not_mapped] as a defensive signal. *)
      let* (_pk : Signature.Public_key.t) =
        Contract.get_manager_key ctxt source
      in
      tzfail (Authenticator_contract_not_mapped source)
  | Some reveal ->
      Lwt.return
        (let open Result_syntax in
         match (op.protocol_data.signature, reveal) with
         | None, _ -> tzfail Operation.Missing_signature
         | Some (Signature_alone signature), Old_reveal {public_key; _} ->
             Operation.check_manager_op_signature public_key op signature
         | Some (For_auth s), Tzx_reveal {keys; _} ->
             let* name, signature = Authenticator.decode_sig_multiple_pks s in
             let* pk =
               match List.assoc_opt ~equal:String.equal name keys with
               | Some pk -> return pk
               | None ->
                   tzfail (Authenticator.No_key_with_name {key_name = name})
             in
             Operation.check_manager_op_signature pk op signature
         | Some (Signature_alone _), Tzx_reveal _
         | Some (For_auth _), Old_reveal _ ->
             (* Mismatched signature shape and reveal kind. Fall back
                to [Authenticator_contract_not_mapped] rather than
                inventing a new error code: the operation is
                structurally invalid for a source with no
                authenticator. *)
             tzfail (Authenticator_contract_not_mapped source))

let check_via_view ctxt ~chain_id source authenticator
    (op : 'kind Kind.manager operation) =
  let open Lwt_result_syntax in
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
  let viewer_script = make_viewer_script authenticator view_input in
  let now = Script_timestamp.now ctxt in
  let level =
    Script_int.abs
      (Script_int.of_int32 (Raw_level.to_int32 (Level.current ctxt).level))
  in
  (* [self] points at the target contract rather than the (non-existent)
     viewer. The viewer never reads SELF/SENDER, so these are cosmetic. *)
  let step_constants : Script_typed_ir.step_constants =
    {
      sender = Destination.Contract (Contract.Originated authenticator);
      payer = source;
      self = authenticator;
      amount = Tez.zero;
      balance = Tez.zero;
      chain_id;
      now;
      level;
    }
  in
  (* The view runs in a sandboxed gas account: bound the interpreter
     to exactly the cap chosen for [op]'s algo, which the operation
     already paid for via [consume_gas_for_sig_check =
     gas_cap_cost_for_op op] in [Validate.Manager.check_contents_list].
     The kind is computed identically here and at validate so the
     pre-charge and the runtime limit always agree.  We must
     [set_limit] (not [set_unlimited]) because [Script_interpreter]
     reads the int gas counter into a [local_gas_counter] that does
     not carry the unlimited flag — an unlimited [vi.ctxt] with a
     small [remaining_operation_gas] would still trip
     [Operation_quota_exceeded] inside the interpreter. *)
  let viewer_ctxt =
    Gas.set_limit ctxt (gas_cap_of_kind (gas_cap_kind_for_op op))
  in
  let*! execute_result =
    Script_interpreter.execute
      viewer_ctxt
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
  (* Any interpreter error is wrapped with
     [Authenticator_contract_rejected] on top so wallets can match on
     a stable protocol error; the raw [Script_interpreter] trace
     (FAILWITH payload, out-of-gas, etc.) stays underneath as a
     diagnostic.

     Open design question (worth discussing rather than just doing):
     IF a future protocol environment version were to expose trace
     inspection — concretely, a way to ask "does this [error trace]
     contain a [Reject _]? a [Gas.Operation_quota_exceeded]? something
     else?" — then this site could split the umbrella into the three
     reserved sub-errors declared above ([_rejected] for FAILWITH,
     [_out_of_gas] for the cap, [_unexpected_failure] for everything
     else). The unblock is at the env level: [v17/error_monad.mli]
     declares [type 'err trace] as abstract and exposes only the
     constructors ([record_trace], [tzfail], …) and a pretty-printer.
     Adding an introspection primitive (e.g. [find : (err -> bool) ->
     err trace -> err option]) would require an env-version bump and
     coordination with Tezos core; it is not something this PoC can
     unblock on its own.

     Workarounds considered and rejected: (a) string-grepping
     [pp_trace]'s output couples the wallet contract to a
     non-versioned printing format; (b) reading [Gas.consumed] before
     and after fails because [Script_interpreter.execute] returns no
     context on [Error _]; (c) hooking the [~logger] argument tracks
     instruction stepping, not error classification. *)
  match
    Error_monad.record_trace
      (Authenticator_contract_rejected {source; authenticator})
      execute_result
  with
  | Error _ as e -> Lwt.return e
  | Ok ({Script_interpreter.storage; _}, _ctxt_after) ->
      if is_some_unit storage then return_unit
      else tzfail (Authenticator_contract_missing_view {source; authenticator})

let check ctxt ~chain_id source (op : 'kind Kind.manager operation) =
  let open Lwt_result_syntax in
  let* validator_opt =
    Internal_for_authenticator_contract.find ctxt (Implicit_hash.of_pkh source)
  in
  match validator_opt with
  | Some authenticator -> check_via_view ctxt ~chain_id source authenticator op
  | None -> check_first_reveal ctxt source op
