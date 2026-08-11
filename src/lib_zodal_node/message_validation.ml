(*****************************************************************************)
(*                                                                           *)
(* SPDX-License-Identifier: MIT                                              *)
(* SPDX-FileCopyrightText: 2026 Nomadic Labs <contact@nomadic-labs.com>      *)
(*                                                                           *)
(*****************************************************************************)

module Cryptobox = Tezos_crypto_zodal.Cryptobox

let batch_validation_interval_ms = 100

let max_parallel_line_validation_tasks = 4

(* Validate a gossip message against the on-chain publication bundle (ZODA step
   8). A [Line] must Merkle-prove against the committed row/col root for the
   coordinates it announces; a [Proof_vecs] must hash to the on-chain
   [proof_digest]. When the publication bundle is not known yet — the publish operation may
   not have been seen — return [`Unknown] so gossipsub re-evaluates later rather
   than dropping an honest-but-early message.

   [finalized_level] is a reference to the node's latest finalized L1 level,
   updated once per head by {!Daemon.track_layer1} (the single source of truth
   for "where is the chain"). The freshness floor [finalized_level -
   Window.publication_bundle_retention] is checked {e first, from the message level alone},
   before the publication bundle is looked up: a message for a publication below it can never
   be verified again, so it is [`Outdated] (dropped) rather than [`Unknown] (kept
   for retry, as the gossipsub automaton does for messages it expects from a
   future level). Deciding this from the level — not from whether the publication bundle is
   still cached — keeps the freshness policy from widening when the publication bundle cache is
   retained longer for serving. This is the {e validation} slack ([attestation_lag
   + Window.validation_slack]); it is independent of, and much tighter than, the
   on-disk [Window.line_retention] used for pruning. *)
let validate cryptobox published ~attestation_lag finalized_level ?message
    ~message_id () =
  let Types.Message_id.{commitment; level; slot_index; content} = message_id in
  let publication_bundle_floor =
    Int32.sub
      !finalized_level
      (Window.publication_bundle_retention ~attestation_lag)
  in
  (* Freshness is decided from [level] alone, before consulting [published]: a
     publication below the floor can never be verified again, so it is dropped
     regardless of whether its publication bundle happens to still be cached. Keeping this
     independent of [Published_commitments.find] is what lets that cache's
     retention be chosen for serving (e.g. an operator keeping produced slots for
     the refutation window) without ever relaxing the gossip freshness policy —
     the [Some] branch below has no level check of its own, so a check only in the
     [None] branch would silently accept an old line the moment its publication bundle is
     retained for any reason. *)
  if Compare.Int32.(level < publication_bundle_floor) then `Outdated
  else
    match Published_commitments.find published ~level ~slot_index with
    | None ->
        (* In the freshness window but no publication bundle cached: the publication has not
           been seen yet — the node's L1 view can lag gossip, or the message is a
           few levels ahead — so defer and retry. A bogus [(level, slot_index)]
           with no publication also lands here and simply ages out to [`Outdated]
           as [finalized_level] advances. *)
        `Unknown
    | Some pc -> (
        if not (Cryptobox.Commitment.equal commitment pc.Cryptobox.commitment)
        then
          (* The identifier does not even match the published row-root. *)
          `Invalid
        else
          match message with
          | None ->
              (* Identifier-only pre-check (an IHave, and the re-evaluation of
               messages that were Unknown at receive time): the publication bundle is known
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
                    | Cryptobox.Row, Cryptobox.Row
                    | Cryptobox.Col, Cryptobox.Col ->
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

type line_to_validate = {
  position : int;
  commitment : Cryptobox.commitment;
  expected_kind : Cryptobox.line_kind;
  expected_index : int;
  line : Cryptobox.line;
}

let validate_line cryptobox commitment ~expected_kind ~expected_index line =
  let coordinates_match =
    Compare.Int.(Cryptobox.line_index line = expected_index)
    &&
    match (expected_kind, Cryptobox.line_kind line) with
    | Cryptobox.Row, Cryptobox.Row | Cryptobox.Col, Cryptobox.Col -> true
    | (Cryptobox.Row | Cryptobox.Col), _ -> false
  in
  coordinates_match && Cryptobox.verify_line cryptobox commitment line

let split_round_robin number_of_tasks lines =
  let buckets = Array.make number_of_tasks [] in
  List.iteri
    (fun position line ->
      let bucket_index = position mod number_of_tasks in
      buckets.(bucket_index) <- line :: buckets.(bucket_index))
    lines ;
  Array.to_list buckets

let validate_lines cryptobox lines =
  List.map
    (fun {position; commitment; expected_kind; expected_index; line} ->
      ( position,
        validate_line cryptobox commitment ~expected_kind ~expected_index line
      ))
    lines

let validate_batch cryptobox published ~attestation_lag finalized_level batch =
  let results = Array.make (List.length batch) `Unknown in
  let lines_to_validate = ref [] in
  List.iteri
    (fun position (_peer, _topic, message_id, message, _peers) ->
      let Types.Message_id.{commitment; level; slot_index; content} =
        message_id
      in
      match Published_commitments.find published ~level ~slot_index with
      | None ->
          let bundle_floor =
            Int32.sub
              !finalized_level
              (Window.publication_bundle_retention ~attestation_lag)
          in
          results.(position) <-
            (if Compare.Int32.(level < bundle_floor) then `Outdated
             else `Unknown)
      | Some publication_commitment -> (
          if
            not
              (Cryptobox.Commitment.equal
                 commitment
                 publication_commitment.Cryptobox.commitment)
          then results.(position) <- `Invalid
          else
            match (message, content) with
            | Types.Message.Line line, Types.Message_id.Line_id {kind; index} ->
                let number_of_topics = Cryptobox.number_of_rows cryptobox in
                let expected_index =
                  Topic_permutation.permutation
                    publication_commitment.Cryptobox.commitment
                    ~number_of_topics
                    index
                in
                lines_to_validate :=
                  {
                    position;
                    commitment = publication_commitment.Cryptobox.commitment;
                    expected_kind = kind;
                    expected_index;
                    line;
                  }
                  :: !lines_to_validate
            | ( Types.Message.Proof_vecs proof_vectors,
                Types.Message_id.Proof_vecs_id ) ->
                results.(position) <-
                  (if
                     Cryptobox.check_proof_digest
                       publication_commitment.Cryptobox.proof_digest
                       proof_vectors
                   then `Valid
                   else `Invalid)
            | Types.Message.Line _, Types.Message_id.Proof_vecs_id
            | Types.Message.Proof_vecs _, Types.Message_id.Line_id _ ->
                results.(position) <- `Invalid))
    batch ;
  let lines_to_validate = List.rev !lines_to_validate in
  let number_of_tasks =
    min
      (min
         max_parallel_line_validation_tasks
         (max 1 Tezos_bees.Task_worker.number_of_domains))
      (List.length lines_to_validate)
  in
  (if number_of_tasks > 0 then
     let task_results =
       Tezos_bees.Task_worker.launch_tasks_and_wait
         ~max_fibers:number_of_tasks
         "zodal_line_validation"
         (validate_lines cryptobox)
         (split_round_robin number_of_tasks lines_to_validate)
     in
     Tezos_bees.Task_worker.bind_and_raise_all task_results
     |> List.iter
          (List.iter (fun (position, is_valid) ->
               results.(position) <- (if is_valid then `Valid else `Invalid)))) ;
  Array.to_list results
