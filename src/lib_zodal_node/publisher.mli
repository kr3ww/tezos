(*****************************************************************************)
(*                                                                           *)
(* SPDX-License-Identifier: MIT                                              *)
(* SPDX-FileCopyrightText: 2026 Nomadic Labs <contact@nomadic-labs.com>      *)
(*                                                                           *)
(*****************************************************************************)

(** Injects ZODA DAL [Publish_commitment] operations on Layer 1.

    The post-quantum DAL node does {b not} link the protocol (cf. {!L1_tracker});
    this module forges the operation with a binary-compatible replica of
    proto_alpha's unsigned manager-operation encoding, signs it, and injects it
    through the shell RPCs — the writer counterpart of {!L1_tracker}'s reads.
    The KZG node does the same through a protocol plugin
    ([Slot_production.Tests.publish_slot_using_client]); that plugin path is
    disabled on alpha ("publish through octez-dal-node instead"). *)

module Cryptobox = Tezos_crypto_zodal.Cryptobox

(** [inject_publish_commitment cctxt ~secret_key ~slot_index
    ~publication_commitment] forges a [Dal_publish_commitment] operation carrying
    [publication_commitment] for [slot_index], signs it with [secret_key], and
    injects it on the chain reachable through [cctxt]. The operation's branch
    (the current head) and the source account's counter are read from L1.
    Returns the injected operation's hash. *)
val inject_publish_commitment :
  Tezos_rpc.Context.generic ->
  secret_key:Signature.Secret_key.t ->
  slot_index:int ->
  publication_commitment:Cryptobox.publication_commitment ->
  Operation_hash.t tzresult Lwt.t
