(*****************************************************************************)
(*                                                                           *)
(* SPDX-License-Identifier: MIT                                              *)
(* SPDX-FileCopyrightText: 2026 Nomadic Labs <contact@nomadic-labs.com>      *)
(*                                                                           *)
(*****************************************************************************)

module Cryptobox = Tezos_crypto_zodal.Cryptobox

(* Validate a gossip message against the on-chain publication bundle (ZODA step
   8). A [Line] must Merkle-prove against the committed row/col root for the
   coordinates it announces; a [Proof_vecs] must hash to the on-chain
   [proof_digest]. When the bundle is not known yet — the publish operation may
   not have been seen — return [`Unknown] so gossipsub re-evaluates later rather
   than dropping an honest-but-early message.

   [finalized_level] is a reference to the node's latest finalized L1 level,
   updated once per head by {!Daemon.track_layer1} (the single source of truth
   for "where is the chain"). The freshness floor below which a publication's
   bundle has been garbage-collected is derived from it as [finalized_level -
   Window.bundle_retention]: a message for a publication below that floor can
   never be verified again, so it is [`Outdated] (dropped) rather than [`Unknown]
   (kept for retry) — the gossipsub automaton keeps [`Unknown] messages around
   expecting them to be from a future level. This is the {e validation} slack
   ([attestation_lag + Window.validation_slack]); it is independent of, and much
   tighter than, the on-disk [Window.line_retention] used for pruning. *)
let validate cryptobox published ~attestation_lag finalized_level ?message
    ~message_id () =
  let Types.Message_id.{commitment; level; slot_index; content} = message_id in
  match Published_commitments.find published ~level ~slot_index with
  | None ->
      (* No bundle cached: either the publication has not been seen yet (defer
         and retry) or it has aged out below the freshness floor (its bundle is
         gone, so drop it). *)
      let bundle_floor =
        Int32.sub !finalized_level (Window.bundle_retention ~attestation_lag)
      in
      if Compare.Int32.(level < bundle_floor) then `Outdated else `Unknown
  | Some pc -> (
      if not (Cryptobox.Commitment.equal commitment pc.Cryptobox.commitment)
      then
        (* The identifier does not even match the published row-root. *)
        `Invalid
      else
        match message with
        | None ->
            (* Identifier-only pre-check (an IHave, and the re-evaluation of
               messages that were Unknown at receive time): the bundle is known
               and the id matches it, so admit the message. Its payload is then
               crypto-checked by the [Some _] branch when the full message is
               processed — gossipsub runs [Message.valid] with the payload before
               delivering it. *)
            `Valid
        | Some (Types.Message.Line line) -> (
            match content with
            | Types.Message_id.Line_id {kind; index} ->
                (* The line is announced on the {e virtual} topic [index]; under
                   the per-slot permutation π (step 9-b) that topic carries the
                   physical line π(index), so the received line's physical index
                   must equal π(index). π is recomputed from the published
                   commitment exactly as the protocol does it. The data square is
                   square (m = m', guaranteed by {!Cryptobox.make}), so the row
                   and column topic-index spaces coincide and one [number_of_rows]
                   serves both kinds. *)
                let number_of_topics = Cryptobox.number_of_rows cryptobox in
                let expected_index =
                  Topic_permutation.permutation
                    pc.Cryptobox.commitment
                    ~number_of_topics
                    index
                in
                let coords_match =
                  (match (kind, Cryptobox.line_kind line) with
                  | Cryptobox.Row, Cryptobox.Row | Cryptobox.Col, Cryptobox.Col
                    ->
                      true
                  | (Cryptobox.Row | Cryptobox.Col), _ -> false)
                  && Compare.Int.(Cryptobox.line_index line = expected_index)
                in
                if
                  coords_match
                  && Cryptobox.verify_line
                       cryptobox
                       pc.Cryptobox.commitment
                       line
                then `Valid
                else `Invalid
            | Types.Message_id.Proof_vecs_id ->
                (* The message kind disagrees with its identifier's content. *)
                `Invalid)
        | Some (Types.Message.Proof_vecs pv) -> (
            match content with
            | Types.Message_id.Proof_vecs_id ->
                if Cryptobox.check_proof_digest pc.Cryptobox.proof_digest pv
                then `Valid
                else `Invalid
            | Types.Message_id.Line_id _ ->
                (* The message kind disagrees with its identifier's content. *)
                `Invalid))
