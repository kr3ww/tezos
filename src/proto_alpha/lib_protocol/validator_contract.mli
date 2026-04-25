(*****************************************************************************)
(*                                                                           *)
(* SPDX-License-Identifier: MIT                                              *)
(* SPDX-FileCopyrightText: 2026 Nomadic Labs, <contact@nomadic-labs.com>     *)
(*                                                                           *)
(*****************************************************************************)

(** Protocol hook for the smart-contract validator PoC.

    When an implicit account's authenticator is
    [Authenticator_repr.Validator_contract kt1], signature authorization
    for that account's manager operations is delegated to the originated
    contract [kt1] via its [%validate_manager] on-chain view. The view
    receives the unsigned operation bytes (watermark-prepended, matching
    {!Operation_repr.check_manager_op_signature}) and a structured
    signature case (either the bare signature, or a {e (name, signature)}
    pair after the protocol has already parsed the legacy [For_auth]
    envelope).

    See [session-notes/validator-poc-spec.md] for the specification. *)

open Alpha_context

(** Maximum gas (in milligas) the view may consume during one
    manager-operation check. Exposed in two shapes for the two gas
    APIs the protocol uses: {!global_gas_cap_cost} as a [Gas.cost]
    (for pre-charging via [consume_gas_for_sig_check] in [Validate])
    and {!global_gas_cap} as an [Arith.fp] (for [Gas.set_limit] when
    bounding the interpreter). Views that exceed this budget are
    rejected with {!Validator_out_of_gas}. Picked as a static constant
    for v1; tunable via TODO-PA once the reference contract is
    measured. *)
val global_gas_cap_cost : Gas.cost

val global_gas_cap : Gas.Arith.fp

(** Normalized protocol errors produced by {!check}. Each carries the
    [source] implicit account and the mapped [validator] contract hash
    so wallets and indexers can attribute the failure. Raw Michelson
    [FAILWITH] payloads are {b not} part of the stable API; they are
    folded into {!Validator_rejected} and
    {!Validator_unexpected_failure}. *)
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

(** [check ctxt ~chain_id source validator op] runs the
    [%validate_manager] view of [validator] over the unsigned bytes of
    [op] and its parsed signature material, returning [()] on accept
    and a normalized protocol error otherwise. [chain_id] is threaded
    in because it is not available from a bare [context] in the
    protocol environment. *)
val check :
  context ->
  chain_id:Chain_id.t ->
  Signature.Public_key_hash.t ->
  Contract_hash.t ->
  'kind Kind.manager operation ->
  unit tzresult Lwt.t
