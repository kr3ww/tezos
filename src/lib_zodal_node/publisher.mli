(*****************************************************************************)
(*                                                                           *)
(* SPDX-License-Identifier: MIT                                              *)
(* SPDX-FileCopyrightText: 2026 Nomadic Labs <contact@nomadic-labs.com>      *)
(*                                                                           *)
(*****************************************************************************)

(** Injects ZODA DAL [Publish_commitment] operations on Layer 1.

    The post-quantum DAL node does {b not} link the protocol (cf. {!L1_tracker});
    this module describes the operation as JSON, forges it through the L1
    [helpers/forge/operations] RPC ([L1_tracker.forge_operation]), signs it, and
    injects it through the shell RPCs — the writer counterpart of
    {!L1_tracker}'s reads. Because the forge RPC (not a hand-written encoder)
    produces the binary, and the signature is attached in proto_alpha's
    split-prefix layout, all signer kinds work — including the large post-quantum
    signatures tz5 (ML-DSA) and tz6 (XMSS), whose 2420-/large-byte signatures do
    not fit the fixed 64-byte trailing-signature slot.

    The KZG node instead publishes through a protocol plugin
    ([Slot_production.Tests.publish_slot_using_client]); that plugin path is
    disabled on alpha ("publish through octez-dal-node instead"). *)

module Cryptobox = Tezos_crypto_zodal.Cryptobox

(** [inject_publish_commitment cctxt ~secret_key ~slot_index
    ~publication_commitment] forges a [Dal_publish_commitment] operation carrying
    [publication_commitment] for [slot_index], signs it with [secret_key], and
    injects it on the chain reachable through [cctxt]. The operation's branch
    (the current head) and the source account's counter are read from L1.
    Returns the injected operation's hash.

    [cctxt] must use the JSON media type (see {!Rpc_context.make_json}), as the
    forge RPC ({!L1_tracker.forge_operation}) sends the operation as JSON. *)
val inject_publish_commitment :
  Tezos_rpc.Context.generic ->
  secret_key:Signature.Secret_key.t ->
  slot_index:int ->
  publication_commitment:Cryptobox.publication_commitment ->
  Operation_hash.t tzresult Lwt.t
