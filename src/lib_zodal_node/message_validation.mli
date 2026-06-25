(*****************************************************************************)
(*                                                                           *)
(* SPDX-License-Identifier: MIT                                              *)
(* SPDX-FileCopyrightText: 2026 Nomadic Labs <contact@nomadic-labs.com>      *)
(*                                                                           *)
(*****************************************************************************)

(** Step-8 validation of ZODA gossip messages received from peers, checked
    against the on-chain publication bundle. *)

module Cryptobox = Tezos_crypto_zodal.Cryptobox

(** [validate cryptobox published ?message ~message_id ()] is the gossipsub
    validation verdict for a received ZODA message, against the publication
    bundle cached by {!Published_commitments} and keyed by the [message_id]'s
    level and slot index:

    - [`Unknown] when no bundle is known yet for that publication — the message
      is deferred and re-evaluated once the bundle is cached, rather than
      dropped;
    - [`Invalid] when the identifier's commitment does not match the published
      row-root, the announced coordinates do not match the line, the message
      kind disagrees with its identifier, the line fails
      {!Cryptobox.verify_line} (Merkle path against the row/col root), or the
      proof vectors fail {!Cryptobox.check_proof_digest};
    - [`Valid] otherwise.

    [message] is omitted on the identifier-only call (an IHave, or the
    re-evaluation of a previously-[`Unknown] message): once the bundle is known
    and the identifier matches it, the message is admitted as [`Valid] so its
    payload is then crypto-checked when gossipsub processes the full message.

    [gc_floor] is the level below which publication bundles have been
    garbage-collected: a message for a publication below it yields [`Outdated]
    (no bundle will ever be available again, so drop it) rather than [`Unknown]
    (kept for retry). *)
val validate :
  Cryptobox.t ->
  Published_commitments.t ->
  int32 ref ->
  ?message:Types.Message.t ->
  message_id:Types.Message_id.t ->
  unit ->
  [`Valid | `Invalid | `Unknown | `Outdated]
