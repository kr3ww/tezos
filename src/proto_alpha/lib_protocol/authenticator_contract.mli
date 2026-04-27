(*****************************************************************************)
(*                                                                           *)
(* SPDX-License-Identifier: MIT                                              *)
(* SPDX-FileCopyrightText: 2026 Nomadic Labs, <contact@nomadic-labs.com>     *)
(*                                                                           *)
(*****************************************************************************)

(** Protocol hook for the authenticator-contract PoC.

    Every implicit account has a per-account authenticator [KT1] mapped
    in [Storage.Contract.Authenticator_contract] (auto-originated at activation
    via [Authenticator_migration] for existing accounts and at reveal
    via [Authenticator.apply_reveal] for new ones). On every manager
    operation, this hook looks up the source's mapped authenticator and
    runs its [%authenticate_manager] on-chain view. The view receives
    the unsigned operation bytes (watermark-prepended, matching
    {!Operation_repr.check_manager_op_signature}) and a structured
    signature case (either the bare signature, or a {e (name, signature)}
    pair after the protocol has already parsed the legacy [For_auth]
    envelope).

    See [session-notes/authenticator-contract-poc-spec.md] for the specification. *)

open Alpha_context

(** Maximum gas (in milligas) the view may consume during one
    manager-operation check. Exposed in two shapes for the two gas
    APIs the protocol uses: {!global_gas_cap_cost} as a [Gas.cost]
    (for pre-charging via [consume_gas_for_sig_check] in [Validate])
    and {!global_gas_cap} as an [Arith.fp] (for [Gas.set_limit] when
    bounding the interpreter). Views that exceed this budget are
    rejected with {!Authenticator_contract_out_of_gas}. Picked as a static constant
    for v1; tunable via TODO-PA once the reference contract is
    measured. *)
val global_gas_cap_cost : Gas.cost

val global_gas_cap : Gas.Arith.fp

(** Normalized protocol errors produced by {!check}. Each carries the
    [source authenticator] contract hash
    so wallets and indexers can attribute the failure. Raw Michelson
    [FAILWITH] payloads are {b not} part of the stable API; they are
    folded into {!Authenticator_contract_rejected} and
    {!Authenticator_contract_unexpected_failure}. *)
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

(** Raised when the source authenticator mapped in
    [Storage.Contract.Authenticator_contract]. Should be unreachable post-migration
    for any allocated account, but kept as a defensive signal for
    bug-hunting. *)
type error += Authenticator_contract_not_mapped of Signature.Public_key_hash.t

(** [check ctxt ~chain_id source op] looks up [source]'s authenticator KT1
    in [Storage.Contract.Authenticator_contract], runs its [%authenticate_manager] view
    over the unsigned bytes of [op] and its parsed signature material,
    and returns [()] on accept (a normalized protocol error otherwise).
    [chain_id] is threaded in because it is not available from a bare
    [context] in the protocol environment. *)
val check :
  context ->
  chain_id:Chain_id.t ->
  Signature.Public_key_hash.t ->
  'kind Kind.manager operation ->
  unit tzresult Lwt.t
