(*****************************************************************************)
(*                                                                           *)
(* SPDX-License-Identifier: MIT                                              *)
(* SPDX-FileCopyrightText: 2026 Nomadic Labs <contact@nomadic-labs.com>      *)
(*                                                                           *)
(*****************************************************************************)

(** Step-8 validation of ZODA gossip messages received from peers, checked
    against the on-chain publication bundle. *)

module Cryptobox = Tezos_crypto_zodal.Cryptobox

val batch_validation_interval_ms : int

val max_parallel_line_validation_tasks : int

(** [validate cryptobox published ?message ~message_id ()] is the gossipsub
    validation verdict for a received ZODA message, against the publication
    bundle cached by {!Published_commitments} and keyed by the [message_id]'s
    level and slot index:

    - [`Unknown] when no publication bundle is known yet for that publication —
      the message is deferred and re-evaluated once the publication bundle is
      cached, rather than dropped;
    - [`Invalid] when the identifier's commitment does not match the published
      row-root, the announced coordinates do not match the line, the message
      kind disagrees with its identifier, the line fails
      {!Cryptobox.verify_line} (Merkle path against the row/col root), or the
      proof vectors fail {!Cryptobox.check_proof_digest};
    - [`Valid] otherwise.

    [message] is omitted on the identifier-only call (an IHave, or the
    re-evaluation of a previously-[`Unknown] message): once the publication
    bundle is known and the identifier matches it, the message is admitted as
    [`Valid] so its
    payload is then crypto-checked when gossipsub processes the full message.

    [finalized_level] is a reference to the node's latest finalized L1 level
    (updated per head by {!Daemon.track_layer1}). The freshness floor is derived
    from it as [finalized_level - Window.publication_bundle_retention ~attestation_lag] and is
    checked {e first, from the message level alone}, before the publication
    bundle is looked up: a message for a publication below that floor yields
    [`Outdated] (it can never be verified again, so drop it) rather than
    [`Unknown] (kept for retry) — {e independently of whether its publication
    bundle is still cached}. This decoupling keeps the gossip freshness policy
    from widening as a side effect of retaining publication bundles longer for
    serving (e.g. an operator keeping produced slots for the refutation
    window). *)
val validate :
  Cryptobox.t ->
  Published_commitments.t ->
  attestation_lag:int ->
  int32 ref ->
  ?message:Types.Message.t ->
  message_id:Types.Message_id.t ->
  unit ->
  [`Valid | `Invalid | `Unknown | `Outdated]

(** [validate_batch] validates full Gossipsub messages. Merkle checks for lines
    are spread across at most [max_parallel_line_validation_tasks] domains. *)
val validate_batch :
  Cryptobox.t ->
  Published_commitments.t ->
  attestation_lag:int ->
  int32 ref ->
  (Types.Peer.t
  * Types.Topic.t
  * Types.Message_id.t
  * Types.Message.t
  * Types.Peer.Set.t)
  list ->
  [`Valid | `Invalid | `Unknown | `Outdated] list
