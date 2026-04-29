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

(** Per-algorithm gas cap for the view's [CHECK_SIGNATURE]. The cap
    depends on the algorithm of the key the view will run against, so
    cheaper algos pay tighter pre-charges. Multi-key authenticators
    signing via [For_auth _] envelopes pay the worst-case
    {!Multi_key_cap} to avoid forcing validate to crack the envelope
    and look up the named key — see
    [session-notes/per-algo-gas-cap-tradeoff.md]. *)
type gas_cap_kind =
  | Ed25519_cap
  | Secp256k1_cap
  | P256_cap
  | Bls_cap
  | Mldsa44_cap
  | Multi_key_cap

(** Cap as a [Gas.cost] (used by [Validate] to pre-charge via
    [consume_gas_for_sig_check]). *)
val gas_cap_cost_of_kind : gas_cap_kind -> Gas.cost

(** Cap as a [Gas.Arith.fp] (used to bound the interpreter via
    [Gas.set_limit] in {!check}). *)
val gas_cap_of_kind : gas_cap_kind -> Gas.Arith.fp

(** [gas_cap_kind_for_op op] picks the cap kind for [op] from its
    on-the-wire signature shape. Returns {!Multi_key_cap} for any
    flow that would otherwise require an authenticator-storage
    lookup at validate time. *)
val gas_cap_kind_for_op : 'kind Kind.manager operation -> gas_cap_kind

(** Convenience wrapper around {!gas_cap_cost_of_kind} +
    {!gas_cap_kind_for_op}. *)
val gas_cap_cost_for_op : 'kind Kind.manager operation -> Gas.cost

(** Same dispatch as {!gas_cap_kind_for_op}, with signature and the
    manager contents-list passed separately so that a caller (notably
    [Apply]) can reach it after a [Manager_operation] pattern match
    on a kind-erased operation. *)
val gas_cap_kind_for_manager_contents :
  signature:op_signature option ->
  'kind Kind.manager contents_list ->
  gas_cap_kind

val gas_cap_cost_for_manager_contents :
  signature:op_signature option -> 'kind Kind.manager contents_list -> Gas.cost

(** Same dispatch as {!gas_cap_kind_for_op}, exposed on the
    kind-erased {!packed_operation} type for callers that don't (and
    can't) refine the kind statically — protocol-test [Op] helpers
    sit above the GADT layer and need this entry point. *)
val gas_cap_kind_for_packed_op : packed_operation -> gas_cap_kind

val gas_cap_cost_for_packed_op : packed_operation -> Gas.cost

(** Worst-case cap (= {!Multi_key_cap} cost). Kept for callers that
    don't have an op in hand even in packed form. *)
val global_gas_cap_cost : Gas.cost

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
