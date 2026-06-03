(*****************************************************************************)
(*                                                                           *)
(* SPDX-License-Identifier: MIT                                              *)
(* SPDX-FileCopyrightText: 2026 Nomadic Labs, <contact@nomadic-labs.com>     *)
(*                                                                           *)
(*****************************************************************************)

(** Protocol hook for the authenticator-contract PoC.

    Every implicit account carries a per-account authenticator script in
    [Storage.Authenticator.{Code, Storage}] keyed by [Implicit_account_repr.t]
    (auto-installed at activation via [Authenticator_migration] for
    existing accounts and at reveal via [Authenticator.apply_reveal] for
    new ones — SA-V1 item 9, see
    [session-notes/poc-vs-sa-v1-differences.md]). On every manager
    operation, this hook checks that the source has an authenticator
    installed and runs its [%authenticate_manager] on-chain view. The
    view receives the unsigned operation bytes (watermark-prepended,
    matching {!Operation_repr.check_manager_op_signature}) and a
    structured signature case (either the bare signature, or a
    {e (name, signature)} pair after the protocol has already parsed
    the legacy [For_auth] envelope). *)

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
    [source] pkh so wallets and indexers can attribute the failure.
    Raw Michelson [FAILWITH] payloads are {b not} part of the stable
    API; they are folded into {!Authenticator_contract_rejected} and
    {!Authenticator_contract_unexpected_failure}.

    SA-V1 item 9 / C2b-cleanup: the pre-C2b variants additionally
    carried an [authenticator : Contract_hash.t] field pointing at
    the auto-originated KT1. With the authenticator now at the
    source's own implicit address, that field was redundant with
    [source] and is dropped. *)
type error +=
  | Authenticator_contract_missing_script of {source : Implicit_account_repr.t}
  | Authenticator_contract_missing_view of {source : Implicit_account_repr.t}
  | Authenticator_contract_wrong_view_type of {source : Implicit_account_repr.t}
  | Authenticator_contract_rejected of {source : Implicit_account_repr.t}
  | Authenticator_contract_out_of_gas of {source : Implicit_account_repr.t}
  | Authenticator_contract_unexpected_failure of {
      source : Implicit_account_repr.t;
    }

(** Raised when the source has no installed authenticator at its
    implicit address. Should be unreachable post-migration for any
    allocated account, but kept as a defensive signal for bug-hunting. *)
type error += Authenticator_contract_not_mapped of Implicit_account_repr.t

(* SA-v2 bootstrap-path errors. *)
type error += Tzx_account_not_initialized of Implicit_account_repr.t

type error += Init_account_unknown_key_name of {key_name : string}

type error += Init_account_passkey_unsupported

(** [check ctxt ~chain_id source op] checks that [source] has an
    installed authenticator at [Storage.Authenticator], runs its
    [%authenticate_manager] view over the unsigned bytes of [op] and
    its parsed signature material, and returns [()] on accept (a
    normalized protocol error otherwise). [chain_id] is threaded in
    because it is not available from a bare [context] in the protocol
    environment. *)
val check :
  context ->
  chain_id:Chain_id.t ->
  Implicit_account_repr.t ->
  'kind Kind.manager operation ->
  unit tzresult Lwt.t

(** {1 View-input helpers — exposed for Tezt and client tooling.} *)

(** Watermarked unsigned bytes of [op]: matches what
    {!Operation.check_manager_op_signature} verifies. *)
val signed_bytes_of_manager_op : 'kind Kind.manager operation -> bytes

(** [op_digest_of_signed_bytes signed] = [Blake2b256(signed)]. ABI
    invariant: the Michelson view's passkey arm derives the WebAuthn
    challenge from this digest. *)
val op_digest_of_signed_bytes : bytes -> bytes

(** [op_digest_b64_of_digest digest] = base64url(digest), no padding,
    RFC 4648 §5 alphabet. For a 32-byte input this returns 43 bytes
    of ASCII; the Michelson passkey arm relies on this fixed length
    when slicing the WebAuthn [challenge] field out of
    [clientDataJSON]. *)
val op_digest_b64_of_digest : bytes -> bytes

(** Build the tagged opaque-bytes envelope from a parsed
    [op_signature]. Tag map:
    - [0x01]: [Signature_alone] — payload is [PACK(signature)].
    - [0x02]: [For_auth] — payload is [PACK(pair string signature)].
    - [0x03]: [Passkey] — payload is the wire envelope as-is
      (already shaped as [PACK(pair bytes (pair bytes signature))]
      with the [0x03] tag at position 0).

    Tags [0x04..] are reserved for future authentication schemes. *)
val envelope_of_sig_case : op_signature -> bytes
