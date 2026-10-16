(*****************************************************************************)
(*                                                                           *)
(* SPDX-License-Identifier: MIT                                              *)
(* SPDX-FileCopyrightText: 2026 Nomadic Labs <contact@nomadic-labs.com>      *)
(*                                                                           *)
(*****************************************************************************)

module Cryptobox = Tezos_crypto_zodal.Cryptobox

(* A set of (virtual line-topic = physical line at B=1) indices, used to track
   the committee-driven subscription (step 9-c). *)
module Topic_set = Set.Make (Compare.Int)

(* Initial delay (seconds) before the first reconnection attempt to the L1
   node; used in an exponential backoff by the crawler. *)
let initial_l1_crawler_reconnection_delay = 2.0

let trace_contains needle trace =
  let msg = Format.asprintf "%a" Error_monad.pp_print_trace trace in
  let nl = String.length needle and ml = String.length msg in
  let rec search i =
    i + nl <= ml && (String.equal (String.sub msg i nl) needle || search (i + 1))
  in
  search 0

(* A level with no DAL publications makes the protocol answer
   [published_slot_headers] with the [published_slot_headers_not_initialized]
   error — the common, non-failure case. The node does not link [proto_alpha], so
   it cannot pattern-match that error type: it recognises it in the formatted
   trace either by the error id (the [Unregistered_error] JSON path, which is what
   the un-linked node actually sees) or by the human-readable message (belt and
   braces, should the error ever decode to its registered variant). Any other
   error is a genuine Layer 1 RPC/transport failure worth a warning. *)
let is_no_publications_error trace =
  trace_contains "published_slot_headers_not_initialized" trace
  || trace_contains "published slot headers bucket is not initialized" trace

(* Level-window sizing (slack, retention, attestability cache) lives in the leaf
   {!module:Window} module — no gossipsub dependency — so the gossip-retention
   regression test can read the very values the daemon uses without linking the
   node's gossip stack into the test binary. *)

(* The P2P network name of the post-quantum DAL shownet. All ZODA DAL nodes use
   the same name, which is what lets them connect to one another. *)
let network_name = Distributed_db_version.Name.of_string "ZODA-DAL-SHOWNET"

(* Broadcast a cached slot's proof vectors on its [Proof_vecs] topic, keyed to
   the on-chain publication (level + slot index + commitment). *)
let broadcast_proof_vecs gs_worker (entry : Slot_cache.entry) ~level =
  let topic =
    Types.Topic.{slot_index = entry.slot_index; topic_nb = Proof_vecs}
  in
  let message = Types.Message.Proof_vecs entry.proof_vectors in
  let message_id =
    Types.Message_id.
      {
        commitment = entry.publication_commitment.Cryptobox.commitment;
        level;
        slot_index = entry.slot_index;
        content = Proof_vecs_id;
      }
  in
  Gossipsub.Worker.(
    app_input gs_worker (Publish_message {message; topic; message_id}))

(* Broadcast every row and every column of a cached slot (ZODA step 7b),
   routed by the per-slot permutation π (step 9-b): virtual line topic [t]
   carries the physical line π(t), so a subscriber to [t] receives the line the
   committee assigns to that topic for this slot. Returns the number of lines
   published. Receivers gate each line through {!Message_validation.validate}
   (step 8 + the π-index check) before accepting it.

   Square data (m = m'), so the topic-index space [0, number_of_topics) is
   shared by rows and columns; at [lines_per_topic = 1] it equals the number of
   rows. *)
let broadcast_lines gs_worker cryptobox (entry : Slot_cache.entry) ~level =
  let number_of_topics = Cryptobox.number_of_rows cryptobox in
  let pi =
    Topic_permutation.permutation
      entry.publication_commitment.Cryptobox.commitment
      ~number_of_topics
  in
  let publish ~kind ~topic_index =
    (* Topic [topic_index] carries physical line [pi topic_index]. *)
    match
      Cryptobox.extract_line entry.encoding ~kind ~index:(pi topic_index)
    with
    | Error (`Index_out_of_range _) ->
        (* Unreachable: indices range over the geometry of the very cryptobox
           that produced [entry.encoding]. *)
        ()
    | Ok line ->
        let topic =
          Types.Topic.
            {
              slot_index = entry.slot_index;
              topic_nb = Line {kind; index = topic_index};
            }
        in
        let message = Types.Message.Line line in
        let message_id =
          Types.Message_id.
            {
              commitment = entry.publication_commitment.Cryptobox.commitment;
              level;
              slot_index = entry.slot_index;
              content = Line_id {kind; index = topic_index};
            }
        in
        Gossipsub.Worker.(
          app_input gs_worker (Publish_message {message; topic; message_id}))
  in
  for topic_index = 0 to number_of_topics - 1 do
    publish ~kind:Cryptobox.Row ~topic_index ;
    publish ~kind:Cryptobox.Col ~topic_index
  done ;
  2 * number_of_topics

(* Store a produced slot's own lines locally, exactly as if they had arrived and
   passed validation over gossip (see {!store_received_message}). Gossipsub does
   not self-deliver, so a node that is both a producer/operator {e and} an
   attester never receives the lines it broadcast — without this it could not
   attest a slot it produced. This mirrors the KZG node, which writes all the
   shards it produced to its store ([Store.Shards.write_all] in
   [src/lib_dal_node/slot_manager.ml]) precisely so a single producer+attester
   node self-attests. Stores every physical line (all rows and columns); the
   attestation verdict ({!Attestable.collect_verified}) then picks the served
   delegates' assigned lines out of the store. *)
let self_store_lines store cryptobox (entry : Slot_cache.entry) ~level =
  let open Lwt_result_syntax in
  let slot_id =
    Store.{published_level = level; slot_index = entry.slot_index}
  in
  let number_of_lines = Cryptobox.number_of_rows cryptobox in
  let save ~kind ~index =
    match Cryptobox.extract_line entry.encoding ~kind ~index with
    | Error (`Index_out_of_range _) -> return_unit
    | Ok line -> Store.save store slot_id line
  in
  let rec loop index =
    if index >= number_of_lines then return_unit
    else
      let* () = save ~kind:Cryptobox.Row ~index in
      let* () = save ~kind:Cryptobox.Col ~index in
      loop (index + 1)
  in
  loop 0

(* Persist the producer's own slot payload to the compact {!Slot_payload_store}
   (steps 14-15): concatenate the encoding's pages — [Cryptobox.open_page] returns
   exactly [slot.[i*page_size .. +page_size)] — to recover the 1x slot bytes and
   store them under [(level, slot_index)]. This is the durable source the producer
   re-encodes from to serve the slot's pages/proofs across the (long) refutation
   window, long after its RAM handle ({!Slot_cache}) and lines have aged out. Best
   effort: an [open_page] failure (unreachable for the producer's own valid
   encoding) skips the save rather than storing a truncated payload — the lines
   remain a reconstruction fallback. One-time O(pages) per produced slot. *)
let self_store_payload payload_store cryptobox (entry : Slot_cache.entry) ~level
    =
  let open Lwt_result_syntax in
  let pages_per_slot = Cryptobox.pages_per_slot cryptobox in
  let buf = Buffer.create 0 in
  let rec collect i =
    if i >= pages_per_slot then true
    else
      match Cryptobox.open_page entry.encoding ~page_index:i with
      | Ok (page, _proof) ->
          Buffer.add_bytes buf page ;
          collect (i + 1)
      | Error `Page_index_out_of_range -> false
  in
  if collect 0 then
    Slot_payload_store.save
      payload_store
      ~published_level:level
      ~slot_index:entry.slot_index
      (Buffer.to_bytes buf)
  else return_unit

(* The dummy slot is [header] followed by pseudorandom filler, Blake2B in counter
   mode seeded by [header], up to [slot_size]. Not zero padding: the trap draw of
   a line depends on its position and cells but not on the slot (see
   dal-pq-notes/trap-preimage-slot-binding.md), so zero lines repeated at every
   level would give every attester the same traps at every level ("permanent
   traps"), and the bakers holding one would keep abstaining from that dimension.
   Pseudorandom content makes the draws independent across slots. *)
let dummy_slot_content ~slot_size header =
  let header_length = String.length header in
  if header_length >= slot_size then header
  else
    let buf = Bytes.create slot_size in
    Bytes.blit_string header 0 buf 0 header_length ;
    let seed = Tezos_crypto.Blake2B.(hash_string [header] |> to_string) in
    let rec fill counter pos =
      if pos < slot_size then (
        let block =
          Tezos_crypto.Blake2B.(
            hash_string [seed; string_of_int counter] |> to_string)
        in
        let n = min (String.length block) (slot_size - pos) in
        Bytes.blit_string block 0 buf pos n ;
        fill (counter + 1) (pos + n))
    in
    fill 0 header_length ;
    Bytes.to_string buf

(* Publish a dummy slot: ZODA-encode pseudorandom content, inject its
   [Publish_commitment] operation on L1, and — on success — cache the encoding
   so its proof vectors and lines are disseminated once the publication is seen
   on L1 (the L1-triggered dissemination in {!track_layer1}). Never fails the
   head loop: encode/inject errors are logged and swallowed. Mirrors the KZG
   node's [publish_slots_regularly].

   Takes the JSON-media context ([json_cctxt]): {!Publisher} forges through the
   L1 [helpers/forge/operations] RPC, whose operation JSON the L1 node only
   accepts over the JSON media type (the binary [cctxt] would send it as
   octet-stream and be rejected). *)
let publish_dummy_slot json_cctxt cache cryptobox ~peer_id ~level
    {Configuration.frequency = _; slot_index; secret_key} =
  let open Lwt_syntax in
  (* [level] only seeds the deterministic dummy content and the log lines below;
     it is NOT the slot's on-chain [published_level]. The operation is forged
     against [Head 0] (see {!Publisher.inject_publish_commitment}) with no
     [published_level] field, so the protocol sets [published_level] to the level
     of the block that includes it (head+1). The node later matches this slot back
     by commitment, so the seed and the published level need not coincide. *)
  let parameters = Cryptobox.parameters cryptobox in
  let content =
    dummy_slot_content
      ~slot_size:parameters.slot_size
      (Format.asprintf "%ld:%d:%s" level slot_index peer_id)
  in
  match Slot_production.encode ~parameters ~padding:'\000' content with
  | Error (`Fail msg) ->
      Event.emit
        Event.publication_failed
        (level, [error_of_fmt "cannot encode the slot to publish: %s" msg])
  | Ok (encoding, publication_commitment, proof_vectors) -> (
      let* res =
        Publisher.inject_publish_commitment
          json_cctxt
          ~secret_key
          ~slot_index
          ~publication_commitment
      in
      match res with
      | Ok op_hash ->
          Slot_cache.add
            cache
            {publication_commitment; proof_vectors; encoding; slot_index} ;
          Event.emit Event.published_commitment (slot_index, level, op_hash)
      | Error trace -> Event.emit Event.publication_failed (level, trace))

(* The node-side {!Store.slot_id} and the RPC-services {!Types.slot_id} are
   structurally identical; convert across the library boundary. *)
let to_services_slot_id Store.{published_level; slot_index} : Types.slot_id =
  {published_level; slot_index}

(* Per-slot attestation-verification cache (option (a) + proof-vector memo): the
   slot-global [verify_proof_vectors] verdict, computed once; and the sets of row
   / column line indices whose per-line proximity proof has been checked and
   passed. Persisting these across a slot's incremental gossip arrivals means each
   line folds at most once — and the slot-global check runs once — instead of
   re-folding every held line on every arrival (the costly primitive; see the
   benchmark in [src/lib_crypto_zodal/test/test_cryptobox.ml]). Keyed by
   (published_level, slot_index) in {!run}'s table and GC'd by [gc_attestability]. *)
type attest_verif = {
  mutable proof_vectors_valid : bool option;
  mutable verified_rows : Attestable.Index_set.t;
  mutable verified_cols : Attestable.Index_set.t;
  mutable candidates : Attestable.Index_set.t option;
      (* The served delegates' physical candidate lines [π(T_A)] (the same set on
         both dimensions for square data), built once from [assignment] — both are
         a function of (published_level, slot_index), so memoising here is sound.
         Used for the O(1)-per-arrival in-hand membership test. *)
  mutable caught_up : bool;
      (* Whether the one-shot [Store] scan ({!Attestable.collect_verified}) that
         picks up candidate lines received {e before} the proof vectors became
         available here has run. Once set, later arrivals are folded in hand by
         {!Attestable.verify_arrived} — so the per-arrival [Store.find] re-scan
         (the former O(n²) over a slot's ~n line arrivals) runs once, not n
         times. *)
  mutable progress_logged : (string * (int * int)) list;
      (* Per-served-delegate (b58 pkh -> last surfaced [(rows, cols)] verified
         counts) throttle for {!Event.attestable_progress}: the coverage trace is
         emitted at milestones (first line, each ~1/8-of-assignment step, and the
         moment a dimension becomes fully verified) rather than on every one of a
         slot's ~n line arrivals — that per-line volume is both log spam and, at
         [Info] in the gossip hot path, self-inflicted latency. *)
  tracked_at : float;
      (* Wall-clock (Unix seconds) when this record was created — i.e. when the
         slot's publication commitment and proof vectors were both first cached
         here, the earliest moment the proximity test can run ("inputs-available"
         origin). Origin for the [Dal_metrics] verdict-latency histograms. *)
  mutable row_latency_observed : bool;
  mutable col_latency_observed : bool;
      (* Whether the row / column verdict-latency has already been recorded for
         this slot, so the histogram observes the {e first} completion only (a
         later arrival cannot retract a full-coverage dimension, and re-observing
         would double-count). *)
}

(* Per-slot line-reception timing for the propagation metrics (#3): the
   wall-clock (Unix seconds) of the first and most-recent line this node received
   over gossip for a slot, and the running count. Keyed by (published_level,
   slot_index) in {!run}'s table, updated by {!store_received_message} and GC'd
   with the verdict caches — the first->last span is observed into
   {!Dal_metrics.observe_lines_reception_span} at eviction. Receipt-only: it times
   line arrival (network propagation), independent of the proximity verification
   the coverage-latency metric times. *)
type line_reception = {
  first_line_at : float;
  mutable last_line_at : float;
  mutable lines : int;
}

(* Seam 1: compute the dimensions this node can vouch for on [slot_id] and
   broadcast an [Attestable_slot] on [attestable_input] (the stream the
   [monitor/attestable_slots] RPC serves), also logging it for tracing.

   One event is emitted per served [attester] (a delegate in the node's profile),
   tagged [Some pkh] and streamed only to that pkh's subscriber (see
   {!Rpc_server.monitor_attestable_slots_handler}). The verdict is restricted to
   the delegate's assigned lines [T_A] (from [assignment]); a delegate with no
   assignment this cycle (not in committee) gets no event. Operator/observer and
   bootstrap nodes have no attesters and so emit nothing.

   The verdict is the ZODA {b proximity test} (design §3): it needs the
   publication bundle (the two roots, from [published]) and the slot's proof
   vectors [(u, u')] (from [proof_vecs], cached when received on the [Proof_vecs]
   topic). Until both are cached the node cannot vouch and stays silent
   (re-evaluated on a later head). *)
let emit_attestable_event attestable_input attestable_state verif
    no_assignment_notified store cryptobox published proof_vecs ~attesters
    ~assignment ~committee_level ~traps_fraction ~just_arrived
    (slot_id : Store.slot_id) =
  let open Lwt_result_syntax in
  let services_slot_id = to_services_slot_id slot_id in
  let emit ~tag (dimensions : Types.Attestable_event.dimension_attestation) =
    let Types.Attestable_event.{row; col} = dimensions in
    let event =
      Types.Attestable_event.Attestable_slot
        {slot_id = services_slot_id; dimensions}
    in
    let key = (tag, slot_id.published_level, slot_id.slot_index) in
    match Stdlib.Hashtbl.find_opt attestable_state key with
    | Some previous when previous = event ->
        (* Verdict unchanged since the last evaluation: do not re-notify. The
           node now evaluates on every data arrival (not once per head), so
           without this guard a slot would be re-streamed on each of its line
           arrivals. Mirrors the KZG node's notify-once ([notified_slots] LRU,
           [src/lib_dal_node/attestable_slots_watcher_table.ml]). *)
        Lwt.return_unit
    | _ ->
        (* Remember the latest verdict per (tag, slot) so a freshly-subscribing
           client (e.g. a one-shot baker bake) is backfilled with it on connect. *)
        Stdlib.Hashtbl.replace attestable_state key event ;
        Lwt_watcher.notify attestable_input (tag, event) ;
        Event.emit
          Event.attestable_slot
          (slot_id.slot_index, slot_id.published_level, row, col)
  in
  let pc =
    Published_commitments.find
      published
      ~level:slot_id.published_level
      ~slot_index:slot_id.slot_index
  in
  let pv =
    Published_proof_vectors.find
      proof_vecs
      ~level:slot_id.published_level
      ~slot_index:slot_id.slot_index
  in
  match (pc, pv) with
  | None, _ | _, None ->
      (* The publication bundle / proof vectors are not both cached yet, so the proximity
         test cannot run (π is also unknown). Re-evaluated on a later head once
         {!track_layer1} / the gossip hook cache them. *)
      return_unit
  | Some pc, Some pv ->
      let number_of_topics = Cryptobox.number_of_rows cryptobox in
      let pi =
        Topic_permutation.permutation pc.Cryptobox.commitment ~number_of_topics
      in
      (* Option (a) + proof-vector memo: fetch (or create) this slot's
         verification cache, run the slot-global [verify_proof_vectors] once, then
         fold its not-yet-verified, now-present accountable lines into the
         verified sets. Each line's proximity proof is thus checked at most once
         across its arrivals (the costly primitive), and a delegate's verdict
         below is a cheap subset test rather than a per-arrival re-fold. *)
      let key = (slot_id.published_level, slot_id.slot_index) in
      let st =
        match Stdlib.Hashtbl.find_opt verif key with
        | Some st -> st
        | None ->
            let st =
              {
                proof_vectors_valid = None;
                verified_rows = Attestable.Index_set.empty;
                verified_cols = Attestable.Index_set.empty;
                candidates = None;
                caught_up = false;
                progress_logged = [];
                (* Inputs-available origin: both [pc] and [pv] are in hand on this
                   branch, so this is the first moment the proximity test can run. *)
                tracked_at = Unix.gettimeofday ();
                row_latency_observed = false;
                col_latency_observed = false;
              }
            in
            Stdlib.Hashtbl.replace verif key st ;
            st
      in
      let* proof_vectors_valid =
        match st.proof_vectors_valid with
        | Some b -> return b
        | None ->
            let b = Cryptobox.verify_proof_vectors cryptobox pc pv in
            st.proof_vectors_valid <- Some b ;
            (* Cross-check runs once per slot; warn once if it fails (a mis-encoded
               or malicious producer), since the {false;false} verdict it forces is
               otherwise indistinguishable from "lines not yet arrived". *)
            let*! () =
              if b then Lwt.return_unit
              else
                Event.emit
                  Event.invalid_proof_vectors
                  (slot_id.slot_index, slot_id.published_level)
            in
            return b
      in
      (* Candidate lines = the served delegates' physical lines [π(T_A)] (the same
         set on both dimensions for square data), as a set: built once and memoised
         in [st] for the O(1) membership test below. Nothing to fold if the proof
         vectors are invalid — no line can then be vouched. *)
      (* [rows_changed]/[cols_changed]: whether this evaluation could have grown a
         dimension's verified set — [true] for a dimension the one-shot catch-up
         scanned or the just-arrived line folded into. A head re-evaluation with no
         new line changes nothing, so the verdict-latency block below skips its
         O(|candidates|) coverage test on that hot no-op path. *)
      let* rows_changed, cols_changed =
        if not proof_vectors_valid then return (false, false)
        else
          let candidates =
            match st.candidates with
            | Some candidates -> candidates
            | None ->
                let candidates =
                  List.fold_left
                    (fun acc (a : L1_tracker.topic_assignment) ->
                      List.fold_left
                        (fun acc t -> Attestable.Index_set.add (pi t) acc)
                        acc
                        a.topics)
                    Attestable.Index_set.empty
                    assignment
                in
                st.candidates <- Some candidates ;
                candidates
          in
          (* Merge by UNION, not overwrite — and never retract. Both this path and
             {!track_layer1} are concurrent [Lwt.pick] fibers that can evaluate the
             same slot, so between reading [st.verified_*] and writing it back a
             sibling fiber may have recorded another line; union is monotone and
             both sets only ever hold genuinely-verified indices, so merging can
             neither lose a concurrent addition nor admit a false positive (the
             per-delegate verdict below relies on "a later line cannot retract a
             [true]"). *)
          if not st.caught_up then (
            (* One-shot catch-up: pick up candidate lines stored {e before} the
               proof vectors became available here (a line can arrive on gossip
               before its slot's [Proof_vecs]). [collect_verified] suspends in
               [Store.find]/[Lwt_utils_unix.read_file], so this scan is the costly
               part — it runs once per slot, then later arrivals fold in hand via
               [verify_arrived], instead of re-scanning all candidates against the
               store on every one of the slot's ~n arrivals (the former O(n²)). *)
            let candidate_list = Attestable.Index_set.elements candidates in
            let* verified_rows =
              Attestable.collect_verified
                store
                cryptobox
                pc
                pv
                slot_id
                ~kind:Cryptobox.Row
                ~candidates:candidate_list
                ~verified:st.verified_rows
            in
            st.verified_rows <-
              Attestable.Index_set.union st.verified_rows verified_rows ;
            let* verified_cols =
              Attestable.collect_verified
                store
                cryptobox
                pc
                pv
                slot_id
                ~kind:Cryptobox.Col
                ~candidates:candidate_list
                ~verified:st.verified_cols
            in
            st.verified_cols <-
              Attestable.Index_set.union st.verified_cols verified_cols ;
            st.caught_up <- true ;
            return (true, true))
          else
            (* Steady state: fold only the line that triggered this evaluation, in
               hand (no [Store] read). [notify_attestable] passes [Some line] from
               the gossip arrival; publication-bundle-/proof-vec re-evaluations pass [None] and
               rely on the catch-up above having run. *)
            match just_arrived with
            | None -> return (false, false)
            | Some line -> (
                let fold verified =
                  Attestable.verify_arrived
                    cryptobox
                    pc
                    pv
                    ~candidates
                    ~verified
                    line
                in
                match Cryptobox.line_kind line with
                | Cryptobox.Row ->
                    st.verified_rows <-
                      Attestable.Index_set.union
                        st.verified_rows
                        (fold st.verified_rows) ;
                    return (true, false)
                | Cryptobox.Col ->
                    st.verified_cols <-
                      Attestable.Index_set.union
                        st.verified_cols
                        (fold st.verified_cols) ;
                    return (false, true))
      in
      (* Proximity-coverage latency (Seam-1 diagnostic): the first time every
         candidate line of a dimension is proximity-verified, the node can vouch
         that dimension. Record the delay from [tracked_at] — the inputs-available
         origin — once per dimension per slot; a distribution drifting toward the
         attestation deadline is the leading DAL-miss signal. [None]/empty candidates means the proof vectors
         were invalid or this node holds no accountable line of the slot, so there
         is nothing to time.

         Two caveats on what is timed (see dal-pq-notes/metrics-review-findings.md
         F2, F6):
         - [candidates] is the UNION of every served delegate's lines, so this
           times whole-node coverage — the slowest served delegate — not a single
           delegate's ability to vouch; a served delegate whose lines never arrive
           suppresses the observation entirely.
         - it times proximity coverage, not the emitted verdict: a trap line
           downgrades the emitted verdict for a dimension but does not undo its
           coverage here.

         Cost: gated on [rows_changed]/[cols_changed] so a head re-evaluation that
         folded no line (and the already-observed path) does no coverage test — the
         subset runs only for a dimension that just changed and is not yet timed. *)
      (match st.candidates with
      | Some candidates when not (Attestable.Index_set.is_empty candidates) ->
          let row_pending = rows_changed && not st.row_latency_observed in
          let col_pending = cols_changed && not st.col_latency_observed in
          if row_pending || col_pending then (
            (* One timestamp read per observing evaluation; clamp so a backward
               wall-clock step (NTP correction, VM resume) cannot feed a negative
               sample into the histogram. *)
            let elapsed =
              Float.max 0. (Unix.gettimeofday () -. st.tracked_at)
            in
            if
              row_pending
              && Attestable.Index_set.subset candidates st.verified_rows
            then (
              Dal_metrics.observe_proximity_coverage_latency
                ~dimension:Cryptobox.Row
                elapsed ;
              st.row_latency_observed <- true) ;
            if
              col_pending
              && Attestable.Index_set.subset candidates st.verified_cols
            then (
              Dal_metrics.observe_proximity_coverage_latency
                ~dimension:Cryptobox.Col
                elapsed ;
              st.col_latency_observed <- true))
      | _ -> ()) ;
      List.iter_es
        (fun pkh ->
          match
            List.find_opt
              (fun (a : L1_tracker.topic_assignment) ->
                Signature.Public_key_hash.equal a.delegate pkh)
              assignment
          with
          | None | Some {topics = []; _} ->
              (* The served delegate is not in this slot's committee (no assigned
                 topics), so the node vouches nothing — correct for the step-10
                 happy path (the baker attests only positively-vouched slots).
                 Log it once per (pkh, committee level) so it is distinguishable
                 from "in committee, lines pending"; the dedup keeps it to one line
                 per committee level rather than one per slot/arrival.

                 TODO: HLP steps 11-12 (traps/denunciation) will additionally need
                 this over the monitor stream (live + backfill), see
                 dal-pq-notes/attestation-interface.md. *)
              let key =
                (Signature.Public_key_hash.to_b58check pkh, committee_level)
              in
              if Stdlib.Hashtbl.mem no_assignment_notified key then return_unit
              else (
                Stdlib.Hashtbl.replace no_assignment_notified key () ;
                let*! () =
                  Event.emit Event.no_assignment (pkh, committee_level)
                in
                return_unit)
          | Some {topics; _} ->
              (* Virtual topics [T_A] ride physical lines [π(T_A)] this slot; the
                 verdict is whether every such line (the same set on both
                 dimensions for square data) is in the verified set — a subset
                 test, no crypto. A later line cannot retract a [true], and [emit]
                 below de-dups unchanged verdicts.

                 Traps (HLP step 11): with incentives enabled an honest baker
                 holding a trap line abstains from that dimension, so a dimension
                 otherwise vouched is downgraded to [false] when any of its held
                 lines is a trap for [pkh]. The trap check re-reads the held lines
                 (a cheap hash), never the proximity fold, so the O(1)-per-arrival
                 fold accounting is preserved.

                 Note: unlike the proximity fold, the trap check is NOT memoized.
                 Once [dimension_vouched] holds, [dimension_has_trap] re-scans all
                 [t = |T_A|] of this delegate's assigned lines (a store read + hash
                 each, both dimensions) on every later evaluation of this slot —
                 any [Line]/[Proof_vecs] arrival and each head's publication-bundle re-eval,
                 and once per served delegate since this loop runs over all
                 [attesters] — even though the verdict cannot change once the
                 accountable set is complete. Bounded and cheap (the hash is
                 ~1/100 of a proximity fold, [t] small, one delegate in the common
                 case), so left as is; memoize the verdict per [(slot, kind, pkh)]
                 if it ever shows up in profiling. {!Event.trap_check} (Info)
                 fires once per re-scan, so a high rate is the cue to do so. *)
              let indices = List.map pi topics in
              let vouched ~verified ~kind =
                if not (Attestable.dimension_vouched ~verified ~indices) then
                  return_false
                else
                  match traps_fraction with
                  | None -> return_true
                  | Some traps_fraction ->
                      let* has_trap =
                        Attestable.dimension_has_trap
                          store
                          slot_id
                          ~kind
                          ~indices
                          ~pkh
                          ~traps_fraction
                      in
                      return (not has_trap)
              in
              let* row =
                vouched ~verified:st.verified_rows ~kind:Cryptobox.Row
              in
              let* col =
                vouched ~verified:st.verified_cols ~kind:Cryptobox.Col
              in
              let dimensions = Types.Attestable_event.{row; col} in
              (* Coverage trace (Info): how many of this delegate's [t = |T_A|]
                 assigned lines are verified on each dimension. Its count reaching
                 [t] is necessary (though, with traps, no longer sufficient) for a
                 [true] verdict; a count that stalls below [t] is the signature of
                 assigned lines that never arrived.

                 Throttled to milestones — the first verified line, each
                 ~1/8-of-assignment step, and the transition where a dimension
                 becomes fully verified ([t/t]) — using the last counts surfaced
                 for this delegate ([st.progress_logged]). Emitting on every one of
                 a slot's ~n arrivals is log spam, and at [Info] in the gossip hot
                 path it is itself part of the per-line latency. *)
              let total = List.length indices in
              let verified_count verified =
                List.fold_left
                  (fun n index ->
                    if Attestable.Index_set.mem index verified then n + 1 else n)
                  0
                  indices
              in
              let rows = verified_count st.verified_rows in
              let cols = verified_count st.verified_cols in
              let key = Signature.Public_key_hash.to_b58check pkh in
              let last_rows, last_cols =
                Option.value
                  ~default:(0, 0)
                  (List.assoc_opt ~equal:String.equal key st.progress_logged)
              in
              let step = if total < 8 then 1 else total / 8 in
              let first = last_rows = 0 && last_cols = 0 && rows + cols > 0 in
              let stepped = rows - last_rows + (cols - last_cols) >= step in
              let dimension_completed =
                (rows = total && last_rows < total)
                || (cols = total && last_cols < total)
              in
              let*! () =
                if first || stepped || dimension_completed then (
                  st.progress_logged <-
                    (key, (rows, cols))
                    :: List.filter
                         (fun (k, _) -> not (String.equal k key))
                         st.progress_logged ;
                  Event.emit
                    Event.attestable_progress
                    ( pkh,
                      slot_id.slot_index,
                      slot_id.published_level,
                      rows,
                      cols,
                      total ))
                else Lwt.return_unit
              in
              let*! () = emit ~tag:(Some pkh) dimensions in
              return_unit)
        attesters

(* Join the proof-vectors topic of [slot_index]. In step-9-c mode this is the
   only topic joined at startup; the line topics are joined dynamically from the
   committee assignment (see {!set_line_subscription}). *)
let subscribe_proof_vecs gs_worker ~slot_index =
  Gossipsub.Worker.(
    app_input gs_worker (Join Types.Topic.{slot_index; topic_nb = Proof_vecs}))

(* Reconcile the line-topic subscription to exactly the topic indices in
   [wanted] (a served delegate's assigned lines, step 9-c): [Join] the indices
   newly assigned, [Leave] those no longer assigned, diffing against the
   currently-joined set [current]. The assignment [T_A] is the same for every
   slot (it is per cycle, not per slot), so each index is (un)subscribed across
   all [number_of_slots] slot indices, and on both its row and its column line
   topic (square data, symmetric assignment — see
   [dal-pq-notes/step-9b-line-assignment.md]). Returns the new joined set. *)
let set_line_subscription gs_worker ~number_of_slots ~skip_slots ~current
    ~wanted =
  let app input = Gossipsub.Worker.app_input gs_worker input in
  let line slot_index kind t =
    Types.Topic.{slot_index; topic_nb = Line {kind; index = t}}
  in
  (* [skip_slots] are the operator/observer slots, which already hold {e all}
     their line topics statically; the attester reconcile must not (un)subscribe
     their lines, or a [Leave] here would drop a line the operator still needs. *)
  let on_every_slot make t =
    for slot_index = 0 to number_of_slots - 1 do
      if not (Topic_set.mem slot_index skip_slots) then (
        app (make slot_index Cryptobox.Row t) ;
        app (make slot_index Cryptobox.Col t))
    done
  in
  let join = on_every_slot (fun s kind t -> Join (line s kind t)) in
  let leave = on_every_slot (fun s kind t -> Leave (line s kind t)) in
  Topic_set.iter join (Topic_set.diff wanted current) ;
  Topic_set.iter leave (Topic_set.diff current wanted) ;
  wanted

(* The union of the assigned line-topic indices over a [topic_assignment] list
   (the [Join] target for a node serving several delegates). *)
let topics_union (assignment : L1_tracker.topic_assignment list) =
  List.fold_left
    (fun acc (a : L1_tracker.topic_assignment) ->
      List.fold_left (fun acc t -> Topic_set.add t acc) acc a.topics)
    Topic_set.empty
    assignment

(* Follow the L1 chain. On each new head, inspect the finalized block (head-2)
   for published ZODA slot headers; for each one this node produced locally
   (matched in the cache), broadcast its proof vectors (step 6c-ii) and all of
   its rows and columns (step 7b) — the L1-triggered dissemination. When
   [publish_slots_regularly] is configured, also publish a fresh dummy slot once
   every [frequency] finalized levels.

   Seam 1: attestability is evaluated event-driven, not polled over a window. On
   each head this only re-checks the slots whose publication bundle just became
   available here — the one verdict input that arrives via L1 rather than gossip
   — by calling [notify_attestable]; a slot's lines and proof vectors re-trigger
   [notify_attestable] from the gossip hook as they arrive (see {!run}'s
   [app_out_callback]). It also GCs the verdict/assignment caches past the
   retention window ([gc_attestability]). *)
let track_layer1 cctxt json_cctxt gs_worker cryptobox cache published proof_vecs
    l1 store ~cell_store ~payload_store ~(config : Configuration.t)
    ~number_of_slots ~attestation_lag ~attestation_lags ~refutation_game_period
    ~traps_fraction ~peer_id ~notify_attestable ~gc_attestability ~finalized_ref
    =
  let open Lwt_result_syntax in
  (* Only an operator (a node that defends a rollup) keeps the refutation-serving
     data — slot payloads and skip-list cells — for the whole refutation window;
     others keep the flat floor ({!Window.attested_data_retention}). *)
  let has_operator =
    Controller_profiles.has_operator (Configuration.controller_profile config)
  in
  let attested_data_floor ~finalized_level =
    Int32.sub
      finalized_level
      (Window.attested_data_retention
         ~attestation_lag
         ~has_operator
         ~refutation_game_period)
  in
  (* Step-9-c subscription state (only used when the profile has attesters): the
     set of line-topic indices currently joined for the attesters. It tracks the
     current cycle's assignment [T_A] (per cycle and stable), refreshed each head
     below. *)
  let subscribed = ref Topic_set.empty in
  (* Operator/observer slots already hold all their line topics statically; the
     attester reconcile leaves them alone (see {!set_line_subscription}). *)
  let skip_slots =
    Topic_set.of_list
      (Controller_profiles.get_all_slot_indexes
         (Configuration.controller_profile config))
  in
  (* Reconcile the line-topic subscription to the served delegates' assignment,
     unioned over a band of levels [finalized_level ± (attestation_lag +
     attestation_slack)]. Since [topic_assignment ~level] resolves to that
     level's *cycle*, the band pre-joins the next cycle's topics before a
     boundary (the lookahead probe) and keeps the previous cycle's after it (the
     lookback probe), so a slot published in the last [attestation_lag] levels of
     a cycle — attested under the next cycle's committee — still has its lines
     received. A probe whose read fails is skipped; the set is reconciled again
     next head. *)
  let reconcile_subscription ~finalized_level ~delegates =
    let open Lwt_syntax in
    let band = Int32.of_int (attestation_lag + Window.attestation_slack) in
    let probe_levels =
      List.sort_uniq
        Int32.compare
        [
          Int32.max 1l (Int32.sub finalized_level band);
          finalized_level;
          Int32.add finalized_level band;
        ]
    in
    let* probes =
      List.map_s
        (fun level ->
          let* result =
            L1_tracker.get_topic_assignment cctxt ~level ~delegates
          in
          return (Result.to_option result))
        probe_levels
    in
    if not (List.exists Option.is_some probes) then
      (* Every probe errored: the assignment RPC is unreachable/failing, so the
         subscription can't be refreshed this head. *)
      Event.emit Event.topic_assignment_unavailable finalized_level
    else
      let wanted =
        List.fold_left
          (fun acc -> function
            | None -> acc
            | Some assignment -> Topic_set.union acc (topics_union assignment))
          Topic_set.empty
          probes
      in
      let* () =
        if Topic_set.equal wanted !subscribed then return_unit
        else
          Event.emit
            Event.subscription_updated
            (finalized_level, Topic_set.cardinal wanted)
      in
      subscribed :=
        set_line_subscription
          gs_worker
          ~number_of_slots
          ~skip_slots
          ~current:!subscribed
          ~wanted ;
      return_unit
  in
  (* Read the ZODA slot headers published at [finalized_level]. A level with no
     DAL activity has no published-headers bucket, so the RPC returns
     [published_slot_headers_not_initialized] — not a failure, so stay silent;
     any other error is a genuine Layer 1 RPC problem and is warned about. Either
     way the head is processed as "nothing published here". *)
  let read_published_headers ~finalized_level =
    let open Lwt_syntax in
    let* result =
      L1_tracker.get_published_slot_headers cctxt ~level:finalized_level
    in
    match result with
    | Ok headers -> return headers
    | Error trace ->
        let* () =
          if is_no_publications_error trace then return_unit
          else
            Event.emit
              Event.published_headers_rpc_failed
              (finalized_level, trace)
        in
        return []
  in
  (* Record this level's full publication bundles (the transient col-root +
     proof-digest) so the validation hook can verify received lines (step 8) —
     keeping only publication bundles whose row-root is a registered header —
     then GC the publication-bundle and proof-vector caches past the retention
     window and publish the same floor to the gossip hook, so a message for an
     aged-out publication is dropped ([`Outdated]) rather than kept for retry
     ([`Unknown]). *)
  let cache_publication_bundles_and_gc ~finalized_level ~headers =
    let open Lwt_syntax in
    let* publication_bundles_result =
      L1_tracker.get_published_commitments json_cctxt ~level:finalized_level
    in
    let* publication_bundles =
      match publication_bundles_result with
      | Ok publication_bundles -> return publication_bundles
      | Error trace ->
          let* () =
            Event.emit
              Event.published_commitments_unavailable
              (finalized_level, trace)
          in
          return []
    in
    let is_registered pc =
      List.exists
        (fun (h : L1_tracker.published_header) ->
          Cryptobox.Commitment.equal h.commitment pc.Cryptobox.commitment)
        headers
    in
    List.iter
      (fun (slot_index, pc) ->
        if is_registered pc then (
          Published_commitments.add
            published
            ~level:finalized_level
            ~slot_index
            pc ;
          (* Stamp a produced slot's cached prover handle with the level it is now
             seen published at, so {!Slot_cache.gc} can age it out (Gap 4). A no-op
             for a slot this node did not produce (not in the cache). *)
          Slot_cache.set_published_level
            cache
            pc.Cryptobox.commitment
            finalized_level))
      publication_bundles ;
    (* Publish the finalized level as the single source of truth read by the
       gossip validation hook ([Message_validation.validate] derives its own
       freshness floor from it). *)
    finalized_ref := finalized_level ;
    let publication_bundle_floor =
      Int32.sub
        finalized_level
        (Window.publication_bundle_retention ~attestation_lag)
    in
    (* Publication bundles must outlive the hot {!Slot_cache}: the page-serving RPC
       resolves [(level, index) -> commitment] through {!Published_commitments}, and
       a slot is served (re-encoded from the payload store) across the whole
       refutation window — long after its RAM handle is evicted. So retain the
       publication bundles on the same profile-aware floor as the payloads/cells,
       {e not} the short gossip floor. This does not relax gossip freshness: the
       gossip hook ([Message_validation.validate]) checks its own
       [publication_bundle_retention] floor from the message level {e before}
       consulting this cache, so an aged-out line is dropped even though its
       publication bundle is still retained for serving. *)
    Published_commitments.gc
      published
      ~below_level:(attested_data_floor ~finalized_level) ;
    (* Evict produced/reconstructed prover handles past the short hot-cache floor
       (Gap 4): the {!Slot_cache} previously grew one square per produced slot for
       the node's lifetime. Kept only for the dissemination/attestation window;
       serving a slot later re-encodes it from the on-disk payload store. Logged at
       Notice (memory held). *)
    let slot_cache_floor =
      Int32.sub finalized_level (Window.slot_cache_retention ~attestation_lag)
    in
    let evicted = Slot_cache.gc cache ~below_level:slot_cache_floor in
    let* () =
      if evicted > 0 then
        Event.emit Event.slot_cache_gc (evicted, slot_cache_floor)
      else return_unit
    in
    Published_proof_vectors.gc proof_vecs ~below_level:publication_bundle_floor ;
    (* On-disk GC of the line store: prune below the {e line-retention} floor,
       deliberately far older than [publication_bundle_floor] (see {!Window.line_retention}).
       Because a line the gossip layer still accepts sits at or above
       [publication_bundle_floor] ≫ [line_floor], pruning never targets a still-live slot and
       so never races a concurrent [Store.save]. Best-effort: a failed removal is
       reported (never raised — see {!Store.gc}) and retried on the next head
       rather than aborting head processing. *)
    let line_floor =
      Int32.sub finalized_level (Window.line_retention ~attestation_lag)
    in
    let* prune_result = Store.gc store ~below_level:line_floor in
    let* () =
      match prune_result with
      | Error trace ->
          (* Non-per-directory failure (should not happen — [Store.gc] collects
             per-directory failures in [failures]); surface it and move on. *)
          Event.emit Event.lines_pruned_failed (line_floor, trace)
      | Ok (count, failures) ->
          let* () =
            if count > 0 then Event.emit Event.lines_pruned (count, line_floor)
            else return_unit
          in
          List.iter_s
            (fun failure ->
              Event.emit Event.lines_pruned_failed (line_floor, failure))
            failures
    in
    (* Slot payloads (steps 14-15): the compact durable serving source, pruned on
       the profile-aware refutation-window floor (an operator keeps them across the
       whole window; others briefly). *)
    let payload_floor = attested_data_floor ~finalized_level in
    let* payload_result =
      Slot_payload_store.gc payload_store ~below_level:payload_floor
    in
    match payload_result with
    | Error trace ->
        Event.emit Event.slot_payload_pruned_failed (payload_floor, trace)
    | Ok (count, failures) ->
        let* () =
          if count > 0 then
            Event.emit Event.slot_payload_pruned (count, payload_floor)
          else return_unit
        in
        List.iter_s
          (fun failure ->
            Event.emit Event.slot_payload_pruned_failed (payload_floor, failure))
          failures
  in
  (* Step 15 (Gap 1a): track this finalized block's DAL confirmed-slots skip-list
     cells into [cell_store], keyed by hash, so the [commitments_history/hash_content]
     RPC can serve the rollup node's DAL-page refutation walk. Best-effort: a read
     failure is warned and retried next head (a level with no cells returns an empty
     list, not an error). Then GC the store past the refutation-window floor
     ([attested_data_retention]) — deliberately far older than attestation, since a
     game may open long after confirmation (an operator keeps cells the whole
     window; others briefly). *)
  let track_skip_list_cells ~finalized_level =
    let open Lwt_syntax in
    let* result =
      L1_tracker.get_skip_list_cells json_cctxt ~level:finalized_level
    in
    match result with
    | Error trace ->
        Event.emit Event.skip_list_cells_unavailable (finalized_level, trace)
    | Ok cells ->
        List.iter
          (fun (hash, cell) ->
            Skip_list_cell_store.add
              cell_store
              ~level:finalized_level
              ~hash
              ~cell)
          cells ;
        let cell_floor = attested_data_floor ~finalized_level in
        Skip_list_cell_store.gc cell_store ~below_level:cell_floor ;
        if List.is_empty cells then return_unit
        else
          Event.emit
            Event.skip_list_cells_tracked
            (List.length cells, finalized_level)
  in
  (* L1-triggered dissemination: for each registered header this node produced
     locally (matched in the cache), broadcast its proof vectors (step 6c-ii) and
     all of its rows and columns (step 7b). *)
  let disseminate_local ~finalized_level ~headers =
    List.iter_es
      (fun (h : L1_tracker.published_header) ->
        match Slot_cache.find cache h.commitment with
        | None -> return_unit
        | Some entry ->
            broadcast_proof_vecs gs_worker entry ~level:finalized_level ;
            let nb_lines =
              broadcast_lines gs_worker cryptobox entry ~level:finalized_level
            in
            (* #2 producer dissemination: count the broadcast lines and, from the
               slot's staging time, observe the hold to this broadcast — the
               producer latency that structurally includes the ~2-block
               finalization wait. [disseminate_local] only fires for a header just
               seen in the finalized block, so this is a genuine producer hold. *)
            Dal_metrics.lines_broadcast nb_lines ;
            (match Slot_cache.staged_at cache h.commitment with
            | Some staged_at ->
                Dal_metrics.observe_dissemination_hold
                  (Float.max 0. (Unix.gettimeofday () -. staged_at))
            | None -> ()) ;
            (* Cache this slot's proof vectors and self-store its lines, so this
               node's own attester profiles can vouch for a slot it produced
               (gossipsub does not self-deliver; KZG parity — see
               {!self_store_lines}). *)
            Published_proof_vectors.add
              proof_vecs
              ~level:finalized_level
              ~slot_index:entry.slot_index
              entry.proof_vectors ;
            let* () =
              self_store_lines store cryptobox entry ~level:finalized_level
            in
            (* Also persist the compact payload for long-window serving (steps
               14-15): the producer defends a page from this after its hot handle
               and lines age out. *)
            let* () =
              self_store_payload
                payload_store
                cryptobox
                entry
                ~level:finalized_level
            in
            let*! () =
              Event.emit
                Event.broadcast_proof_vecs
                (entry.slot_index, finalized_level)
            in
            let*! () =
              Event.emit
                Event.broadcast_lines
                (entry.slot_index, nb_lines, finalized_level)
            in
            return_unit)
      headers
  in
  (* Config-driven producer: publish a fresh dummy slot every [frequency]
     finalized levels. *)
  let maybe_produce ~finalized_level =
    match config.publish_slots_regularly with
    | Some ({frequency; _} as params)
      when frequency > 0
           && Int32.rem finalized_level (Int32.of_int frequency) = 0l ->
        let*! () =
          publish_dummy_slot
            json_cctxt
            cache
            cryptobox
            ~peer_id
            ~level:finalized_level
            params
        in
        return_unit
    | Some _ | None -> return_unit
  in
  (* HLP step 12: on each finalized block, denounce delegates that attested a
     slot while holding a trap line the node also holds. Only runs with incentives
     enabled ([traps_fraction = Some]). Best-effort: every input is read from L1,
     and per-level/per-slot read failures (e.g. a level with no publications)
     collapse to "nothing to denounce" rather than aborting the pass; only a
     failure to read the block's attestations is surfaced (at Warning) and
     retried next block. *)
  let run_accuser ~finalized_level ~own_delegates =
    let open Lwt_syntax in
    match traps_fraction with
    | None -> return_unit
    | Some traps_fraction -> (
        let number_of_lags = List.length attestation_lags in
        let* attesters =
          L1_tracker.get_dal_attesters
            json_cctxt
            ~attested_level:finalized_level
        in
        match attesters with
        | Error trace -> Event.emit Event.accuser_failed (finalized_level, trace)
        | Ok [] -> return_unit
        | Ok attesters -> (
            (* The trap lines a delegate held are those it was assigned for a
               slot published [lag] levels ago; iterate every dynamic lag. *)
            let collect_slot ~published_level ~lag_index slot_index =
              let* line_assignment =
                L1_tracker.get_line_assignment
                  json_cctxt
                  ~level:published_level
                  ~slot_index
                  ~delegates:[]
              in
              match line_assignment with
              | Error _ -> return []
              | Ok line_assignment -> (
                  let slot_id = Store.{published_level; slot_index} in
                  let* candidates =
                    Accuser.candidates
                      store
                      ~slot_id
                      ~lag_index
                      ~number_of_slots
                      ~number_of_lags
                      ~traps_fraction
                      ~line_assignment
                      ~attesters
                  in
                  match candidates with
                  | Ok cs -> return cs
                  | Error _ -> return [])
            in
            let collect_lag lag_index lag =
              let published_level =
                Int32.sub finalized_level (Int32.of_int lag)
              in
              if published_level < 1l then return []
              else
                let* headers =
                  L1_tracker.get_published_slot_headers
                    json_cctxt
                    ~level:published_level
                in
                match headers with
                | Error _ -> return []
                | Ok headers ->
                    List.concat_map_s
                      (fun (h : L1_tracker.published_header) ->
                        collect_slot ~published_level ~lag_index h.slot_index)
                      headers
            in
            let* per_lag =
              List.mapi_s
                (fun lag_index lag -> collect_lag lag_index lag)
                attestation_lags
            in
            let candidates = List.concat per_lag in
            if List.is_empty candidates then return_unit
            else
              let* res = Accuser.inject cctxt ~own_delegates candidates in
              match res with
              | Ok () -> return_unit
              | Error trace ->
                  Event.emit Event.accuser_failed (finalized_level, trace)))
  in
  (* Consume the crawler's {e deduplicated, gap-filled} finalized-heads stream
     (see {!Crawler}): each finalized level is delivered exactly once and in
     order, so a level (re)proposed across several consensus rounds no longer
     re-runs dissemination / verdict / publication, and a finalized level skipped
     while the node lagged is still processed. [Crawler] also emits
     [layer1_new_head] per raw head. Mirrors the KZG node's finalized-heads
     consumer ([on_new_finalized_head] in [src/lib_dal_node/daemon.ml]). *)
  let stream = Crawler.finalized_heads_stream l1 in
  (* The served delegates are fixed for the daemon's lifetime (immutable
     [config]), so compute them once rather than per finalized level. *)
  let own_attesters =
    Controller_profiles.Pkh_set.elements
      (Controller_profiles.attesters (Configuration.controller_profile config))
  in
  let own_delegates = Signature.Public_key_hash.Set.of_list own_attesters in
  (* The crawler delivers each finalized level exactly once, in order, and only
     for levels >= 1. *)
  let rec loop () =
    let*! next = Lwt_stream.get stream in
    match next with
    | None ->
        (* The finalized-heads stream only closes on a deliberate
           {!Crawler.shutdown}; any other closure is a bug, so fail loudly
           rather than let the node exit as if it finished normally (which the
           enclosing [Lwt.pick]s would otherwise report as success). *)
        if Crawler.is_stopped l1 then return_unit
        else failwith "ZODA finalized-heads stream closed unexpectedly"
    | Some (_finalized_hash, finalized_level) ->
        (* Step 9-c: refresh the served delegates' line-topic subscription from
           L1 (cross-cycle pre-subscription); cycle-stable, so it only churns
           around cycle boundaries. *)
        let*! () =
          match own_attesters with
          | [] -> Lwt.return_unit
          | delegates -> reconcile_subscription ~finalized_level ~delegates
        in
        let*! headers = read_published_headers ~finalized_level in
        let*! () = cache_publication_bundles_and_gc ~finalized_level ~headers in
        let*! () = track_skip_list_cells ~finalized_level in
        let* () = disseminate_local ~finalized_level ~headers in
        (* Event-driven attestability replaces the per-head poll: the gossip
           [app_out_callback] re-evaluates a slot the moment its data arrives;
           here we evaluate the slots whose publication bundle just became
           available this head (the one verdict input that arrives via L1, not
           gossip), and GC the verdict/assignment caches past the retention
           window. *)
        let window_start =
          Int32.sub
            finalized_level
            (Int32.of_int (Window.attestable_window ~attestation_lag - 1))
        in
        gc_attestability ~below_level:window_start ;
        let* () =
          List.iter_es
            (fun (h : L1_tracker.published_header) ->
              (* Publication-bundle-arrival re-evaluation: no specific line arrived, so this
                 relies on the per-slot catch-up scan in [emit_attestable_event]. *)
              notify_attestable
                ~just_arrived:None
                Store.
                  {
                    published_level = h.published_level;
                    slot_index = h.slot_index;
                  })
            headers
        in
        let*! () = run_accuser ~finalized_level ~own_delegates in
        let* () = maybe_produce ~finalized_level in
        (* Head fully processed (disseminate + self-store + verdict done):
             signal it — reconstructing the head level [finalized_level + 2]
             whose finalized data this is — so a test can pace baking to the node
             (see {!Event.layer1_head_processed}). *)
        let*! () =
          Event.emit Event.layer1_head_processed (Int32.add finalized_level 2l)
        in
        loop ()
  in
  Lwt.pick [loop (); Crawler.monitor_promise l1]

(* Gossipsub limits for a bootstrap node: every mesh degree is forced to 0 so the
   node never keeps a mesh and answers each received [Graft] with a [Prune]
   carrying PX (the [Mesh_full] case in {!Gossipsub.Worker}), and
   [max_sent_iwant_per_heartbeat = 0] so it downloads no data via IHave/IWant. A
   short [prune_backoff] lets reconnecting peers obtain PX again quickly. Mirrors
   the KZG node (see [src/lib_dal_node/daemon.ml]). *)
let bootstrap_limits =
  let open Worker_parameters in
  {
    limits with
    degree_low = 0;
    degree_high = 0;
    degree_out = 0;
    degree_optimal = 0;
    degree_score = 0;
    max_sent_iwant_per_heartbeat = 0;
    prune_backoff = Types.Span.of_int_s 10;
  }

(* Create and start the gossipsub worker over the ZODA data model, wiring the
   step-8 message-validation hook ([verify_line] + proof-digest check) against
   the [published] publication-bundle cache (see {!Message_validation}). A [bootstrap] worker
   uses {!bootstrap_limits} so it behaves as a PX hub. *)
let make_gs_worker ~bootstrap ~self ~cryptobox ~published ~attestation_lag
    ~finalized_ref =
  let rng =
    let seed =
      Random.self_init () ;
      Random.bits ()
    in
    Random.State.make [|seed|]
  in
  let limits =
    if bootstrap then bootstrap_limits else Worker_parameters.limits
  in
  let gs_worker =
    Gossipsub.Worker.(
      make
        ~events_logging:(Gossipsub.Worker.Logging.event ~verbose:false)
        ~batching_interval:
          (Types.Span.of_float_s
             (float_of_int Message_validation.batch_validation_interval_ms
             /. 1000.))
        ~self
        rng
        limits
        Worker_parameters.peer_filter_parameters)
  in
  Gossipsub.Worker.start [] gs_worker ;
  let validate =
    Message_validation.validate
      cryptobox
      published
      ~attestation_lag
      finalized_ref
  in
  Gossipsub.Worker.Validate_message_hook.set validate ;
  (* Batch validation preserves the per-message verdict semantics while
     dispatching line Merkle checks to the shared domain pool. *)
  Gossipsub.Worker.Validate_message_hook.set_batch
    (Message_validation.validate_batch
       cryptobox
       published
       ~attestation_lag
       finalized_ref) ;
  gs_worker

(* Persist a message received over gossip (step 7c). Only messages that passed
   the step-8 validation hook ([verify_line] / proof-digest check) reach here, so
   stored lines are verified and a cached [Proof_vecs] is the committed [(u, u')].
   Lines are stored under their published slot id; proof vectors are cached in
   memory (not persisted) so the attestation proximity test (step 10, see
   {!Attestable}) can fold a slot's held lines against them. *)
let store_received_message store line_reception_table proof_vecs
    (message : Types.Message.t) (message_id : Types.Message_id.t) =
  let open Lwt_result_syntax in
  match message with
  | Proof_vecs pv ->
      let Types.Message_id.{level; slot_index; _} = message_id in
      Published_proof_vectors.add proof_vecs ~level ~slot_index pv ;
      let*! () = Event.emit Event.proof_vecs_stored (slot_index, level) in
      return_unit
  | Line line ->
      let Types.Message_id.{level; slot_index; _} = message_id in
      let slot_id = Store.{published_level = level; slot_index} in
      let* () = Store.save store slot_id line in
      (* #3 propagation timing: count the stored line and record its arrival, so
         the first->last reception span is exposed. Only validated lines reach
         here (the step-8 gossip hook), so this is exactly "lines received at this
         node". *)
      Dal_metrics.line_stored () ;
      let now = Unix.gettimeofday () in
      let reception =
        match
          Stdlib.Hashtbl.find_opt line_reception_table (level, slot_index)
        with
        | Some reception -> reception
        | None ->
            let reception =
              {first_line_at = now; last_line_at = now; lines = 0}
            in
            Stdlib.Hashtbl.replace
              line_reception_table
              (level, slot_index)
              reception ;
            reception
      in
      reception.last_line_at <- now ;
      reception.lines <- reception.lines + 1 ;
      let*! () =
        Event.emit
          Event.line_stored
          ( slot_index,
            (match Cryptobox.line_kind line with
            | Cryptobox.Row -> "row"
            | Col -> "col"),
            Cryptobox.line_index line )
      in
      return_unit

(* Subscribe to a slot's gossip topics: its proof-vectors topic and every line
   (row/column) topic, so this node receives them. The slot index is fixed here
   — an explicit security debt (a knowable subscription lets a coalition stack a
   topic and beat the [f^k] bound), closed by the protocol-driven subscription
   of step 9. *)
let subscribe_to_slot gs_worker cryptobox ~slot_index =
  let join topic_nb =
    Gossipsub.Worker.(
      app_input gs_worker (Join Types.Topic.{slot_index; topic_nb}))
  in
  join Types.Topic.Proof_vecs ;
  let nb_rows = Cryptobox.number_of_rows cryptobox in
  let nb_cols = Cryptobox.number_of_columns cryptobox in
  for index = 0 to nb_rows - 1 do
    join (Types.Topic.Line {kind = Cryptobox.Row; index})
  done ;
  for index = 0 to nb_cols - 1 do
    join (Types.Topic.Line {kind = Cryptobox.Col; index})
  done

let run (config : Configuration.t) =
  let open Lwt_result_syntax in
  let*! () = Tezos_base_unix.Internal_event_unix.init () in
  let*! () = Event.emit Event.starting_node () in
  let cctxt = Rpc_context.make (Uri.of_string config.endpoint) in
  (* A JSON context is needed to read the manager-operation pass, from which the
     transient publication bundle is recovered (see {!L1_tracker}). *)
  let json_cctxt = Rpc_context.make_json (Uri.of_string config.endpoint) in
  (* The L1 crawler is started later (after the RPC server is up and the
     clean-up callback is registered): {!Crawler.start} can block until the
     first L1 head is seen, so starting it here would delay the RPC server and
     leave a window with no shutdown handler. *)
  (* Set up the gossipsub / P2P data plane. *)
  let* p2p_config = Transport_layer_parameters.p2p_config config in
  let p2p_limits = Transport_layer_parameters.p2p_limits in
  let identity = p2p_config.P2p.identity in
  let self =
    Types.Peer.
      {peer_id = identity.peer_id; maybe_reachable_point = config.public_addr}
  in
  (* The DAL constants come from L1's protocol constants, in a single RPC over
     the JSON context already opened above ([cctxt] is binary-only, but the node
     has no binary-compatible replica of the large, evolving constants encoding,
     so it navigates the raw JSON instead): the cryptobox [parameters], so the
     node's square geometry (rows/columns, hence the line-topic space) matches
     the protocol's by construction — no hardcoded geometry; [number_of_slots],
     since an attester serves every slot, not just slot 0 (HLP step 9-c); and
     [attestation_lag], to align a slot's verdict to its committee level
     [published_level + attestation_lag - 1]. *)
  let* {
         L1_tracker.parameters = dal_parameters;
         number_of_slots;
         attestation_lag;
         attestation_lags;
         incentives_enable;
         traps_fraction;
         minimal_block_delay;
         refutation_game_period;
       } =
    L1_tracker.get_dal_constants json_cctxt
  in
  (* Log the refutation window learned from L1 (steps 14-15): it sizes an
     operator's slot retention ({!Window.slot_payload_retention}). If unreadable,
     warn — retention then falls back to the flat non-operator floor. Only an
     operator profile is affected by this window (every other profile keeps the
     flat floor regardless of [refutation_game_period]), so the message is only
     relevant — and only emitted — for a node that defends a rollup. *)
  let*! () =
    if
      Controller_profiles.has_operator (Configuration.controller_profile config)
    then
      match refutation_game_period with
      | Some period -> Event.emit Event.refutation_period_learned period
      | None -> Event.emit Event.refutation_period_unavailable ()
    else Lwt.return_unit
  in
  (* Traps (HLP step 11) only bite when DAL incentives are enabled; otherwise the
     node never abstains on a trap line. *)
  let traps_fraction =
    if incentives_enable then Some traps_fraction else None
  in
  let* cryptobox =
    match Cryptobox.make dal_parameters with
    | Ok cryptobox -> return cryptobox
    | Error (`Fail msg) -> failwith "invalid DAL parameters: %s" msg
  in
  (* Startup sanity check (best-effort): the gossipsub "seen" cache dedups a
     message-id for [seen_history_length] heartbeats; once it lapses a re-delivered
     stale line is re-validated and, if accepted, re-amplified. For that copy to be
     dropped ([`Outdated]) instead, a slot's publication-bundle retention must
     expire before its seen-window does — i.e. [publication_bundle_retention] (in levels) must
     stay below the seen-window measured in levels [seen_history_length *
     heartbeat_s / block_delay_s]. Warn if the live constants violate it; this
     pins, at runtime against the real constants, what the seen-window regression
     in [test/test_message_validation.ml] pins against assumed values. Skipped
     when the block delay was unreadable (the check is non-critical). *)
  let*! () =
    match minimal_block_delay with
    | Some block_delay_s when block_delay_s > 0 ->
        let open Gs_default_parameters.Limits in
        let seen_window_levels =
          seen_history_length
          * Types.Span.to_int_s heartbeat_interval
          / block_delay_s
        in
        let retention_levels =
          Int32.to_int (Window.publication_bundle_retention ~attestation_lag)
        in
        if seen_window_levels <= retention_levels then
          Event.emit
            Event.seen_window_too_short
            (seen_window_levels, retention_levels)
        else Lwt.return_unit
    | _ -> Lwt.return_unit
  in
  (* Publication bundles of slots published on L1: filled by {!track_layer1} and read by the
     gossip validation hook to verify received lines (step 8). *)
  let published = Published_commitments.create () in
  (* Proof vectors [(u, u')] received on the [Proof_vecs] topic, kept so the
     attestation proximity test (step 10) can fold a slot's held lines against
     them. Filled by {!store_received_message}, read by {!emit_attestable_event}. *)
  let published_proof_vectors = Published_proof_vectors.create () in
  (* Latest finalized L1 level — the single source of truth for "where is the
     chain", updated each head by {!track_layer1} and read by the gossip
     validation hook, which derives its freshness floor ([_ -
     Window.publication_bundle_retention]) from it to drop aged-out messages. Starts at [0]
     so nothing is deemed outdated before the first head (the derived floor is
     then negative, below any real level). *)
  let finalized_ref = ref 0l in
  let bootstrap = Configuration.is_bootstrap config in
  let gs_worker =
    make_gs_worker
      ~bootstrap
      ~self
      ~cryptobox
      ~published
      ~attestation_lag
      ~finalized_ref
  in
  (* Register the Gossipsub worker's introspection collectors ([dal_gs_*]:
     per-topic mesh degree, message tallies, peer scores, ...). This only adds a
     pre-collect callback to the registry, run when [/metrics] is scraped, so it
     is a no-op when no metrics server is configured. Mirrors the KZG node. *)
  Dal_metrics.collect_gossipsub_metrics gs_worker ;
  let* transport_layer =
    Gossipsub.Transport_layer.create
      ~network_name
      ~public_addr:config.public_addr
      ~is_bootstrap_peer:bootstrap
      p2p_config
      p2p_limits
  in
  let canceler = Lwt_canceler.create () in
  let* store = Store.init ~root_dir:(Filename.concat config.data_dir "lines") in
  (* Steps 14-15: on-disk store of decoded slot payloads (1x the data), the compact
     durable source the serving path re-encodes from once the RAM handle has been
     evicted — so a produced/received slot's pages/proofs stay servable across the
     refutation window. Filled at dissemination / reconstruction, read by
     {!Rpc_server.resolve_entry}, GC'd each head by {!track_layer1}. *)
  let* payload_store =
    Slot_payload_store.init ~root_dir:(Filename.concat config.data_dir "slots")
  in
  (* Step 15 (Gap 1a): in-memory cache of DAL confirmed-slots skip-list cells,
     keyed by hash, filled each finalized head by {!track_layer1} and read by the
     [commitments_history/hash_content] RPC to serve a rollup node's DAL-page
     refutation walk. *)
  let cell_store = Skip_list_cell_store.create () in
  (* Line amplification (step 13): an observer/operator that gathers a whole
     dimension reconstructs the square and rebroadcasts under-propagated lines. *)
  let amplificator = Amplificator.create () in
  (* Mirror the KZG [determine_amplification_delays]: split the propagation
     window (attestation_lag - 3 blocks) into thirds and enter the amplification
     window after a random delay in [period, 2·period], so gossip gets a chance
     to deliver missing lines first and nodes don't all reconstruct at once.
     Falls back to no delay when the block delay is unknown or the lag is tiny. *)
  let amplification_delay_range =
    match minimal_block_delay with
    | Some block_delay_s when block_delay_s > 0 && attestation_lag > 3 ->
        let propagation_period =
          float_of_int ((attestation_lag - 3) * block_delay_s)
        in
        let period = propagation_period /. 3. in
        (period, 2. *. period)
    | _ -> (0., 0.)
  in
  (* Broadcast input feeding the [monitor/attestable_slots] RPC subscribers: the
     L1 tracker notifies it (Seam 1), each RPC client gets a stream of it. *)
  let attestable_input = Lwt_watcher.create_input () in
  (* Latest per-slot attestability verdict, keyed by (published_level,
     slot_index); updated by the tracker and replayed to new monitor
     subscribers as a backfill (Seam 1 / step 10, Track C). *)
  let attestable_state = Stdlib.Hashtbl.create 16 in
  (* Per-slot proof-vector memo + proximity-verified line sets (option (a), see
     {!attest_verif}), keyed by (published_level, slot_index). GC'd by
     [gc_attestability] alongside [attestable_state]. *)
  let verif : (int32 * int, attest_verif) Stdlib.Hashtbl.t =
    Stdlib.Hashtbl.create 16
  in
  (* Per-slot line-reception timing for the propagation metrics (#3), keyed by
     (published_level, slot_index). Filled by {!store_received_message}; GC'd by
     [gc_attestability], which observes the first->last span on eviction. *)
  let line_reception_table : (int32 * int, line_reception) Stdlib.Hashtbl.t =
    Stdlib.Hashtbl.create 16
  in
  (* De-dup for the [no_assignment] event, keyed by (delegate b58, committee
     level): emit once per served delegate per committee level it is out of, not
     once per slot/arrival. GC'd by [gc_attestability]. *)
  let no_assignment_notified : (string * int32, unit) Stdlib.Hashtbl.t =
    Stdlib.Hashtbl.create 16
  in
  (* Served delegates (empty unless the profile has attesters); the attestability
     verdict is computed only for these. *)
  let attester_delegates =
    Controller_profiles.Pkh_set.elements
      (Controller_profiles.attesters (Configuration.controller_profile config))
  in
  (* Per-committee-level assignment cache for the verdict: a slot published at [L]
     is attested under the committee at [L + attestation_lag - 1], whose
     assignment is cycle-stable. Fetched lazily once that level is on-chain and
     GC'd by [gc_attestability]. *)
  let committee_assignments :
      (int32, L1_tracker.topic_assignment list) Stdlib.Hashtbl.t =
    Stdlib.Hashtbl.create 16
  in
  (* De-dup for the [verdict_assignment_unavailable] event, keyed by committee
     level: the verdict path re-queries the assignment on every gossip line
     arrival, so a persistently-unresolvable committee level would otherwise log
     once per arrival. Emit once per committee level, cleared once the level
     resolves (so a later transient failure is surfaced again). GC'd by
     [gc_attestability]. *)
  let verdict_assignment_unavailable_notified : (int32, unit) Stdlib.Hashtbl.t =
    Stdlib.Hashtbl.create 16
  in
  let committee_assignment_for ~delegates committee_level =
    match Stdlib.Hashtbl.find_opt committee_assignments committee_level with
    | Some assignment -> Lwt.return_some assignment
    | None ->
        let open Lwt_syntax in
        let* result =
          L1_tracker.get_topic_assignment
            cctxt
            ~level:committee_level
            ~delegates
        in
        let* () =
          match result with
          | Ok assignment ->
              Stdlib.Hashtbl.replace
                committee_assignments
                committee_level
                assignment ;
              Stdlib.Hashtbl.remove
                verdict_assignment_unavailable_notified
                committee_level ;
              return_unit
          | Error trace ->
              (* Surface the swallowed failure: a topic-assignment RPC that
                 resolves the current level but not this future committee level
                 leaves subscription/line-receipt working while the verdict is
                 silently never computed. Deduped per committee level. *)
              if
                Stdlib.Hashtbl.mem
                  verdict_assignment_unavailable_notified
                  committee_level
              then return_unit
              else (
                Stdlib.Hashtbl.replace
                  verdict_assignment_unavailable_notified
                  committee_level
                  () ;
                Event.emit
                  Event.verdict_assignment_unavailable
                  (committee_level, trace))
        in
        Lwt.return (Result.to_option result)
  in
  (* Re-run the proximity-test verdict for [slot_id] and notify subscribers. A
     no-op when this node serves no attesters; [emit_attestable_event] stays
     silent until the publication bundle and proof vectors are both cached, so it
     is safe to call eagerly. This is the event-driven evaluation: invoked on each
     gossip data arrival (the [app_out_callback] below) and on publication-bundle arrival each
     head ({!track_layer1}), mirroring the KZG node's
     [Attestable_slots.may_notify_attestable_slot_or_trap]
     (src/lib_dal_node/daemon.ml).

     The verdict is anchored to the slot's committee level [published_level +
     attestation_lag - 1] — a function of [published_level] alone (the same
     committee validates the slot whatever the dynamic lag at which it is
     attested), so a single verdict per [(published_level, delegate)] is correct
     across the whole [1..attestation_lag] range. *)
  let notify_attestable ~just_arrived (slot_id : Store.slot_id) =
    let open Lwt_result_syntax in
    match attester_delegates with
    | [] -> return_unit
    | delegates -> (
        let committee_level =
          Int32.add slot_id.published_level (Int32.of_int (attestation_lag - 1))
        in
        let*! assignment =
          committee_assignment_for ~delegates committee_level
        in
        match assignment with
        | None -> return_unit
        | Some assignment ->
            emit_attestable_event
              attestable_input
              attestable_state
              verif
              no_assignment_notified
              store
              cryptobox
              published
              published_proof_vectors
              ~attesters:delegates
              ~assignment
              ~committee_level
              ~traps_fraction
              ~just_arrived
              slot_id)
  in
  (* Drop the per-window verdict and committee-assignment caches below
     [below_level] (called each head by {!track_layer1}); [attestable_state] is
     replayed in full to every new [monitor/attestable_slots] subscriber, so it
     must stay bounded.

     TODO (tech debt, now due): there are four per-slot caches —
     [committee_assignments], [attestable_state], [verif] and [line_reception_table]
     — each created on-miss inline and aged out here by an all-but-identical
     [filter_map_inplace] keyed on the level. The right depth is a single
     "per-slot-window cache" abstraction (one creation + one GC keyed by
     [(published_level, slot_index)]) that all four instantiate, instead of four
     hand-rolled tables and four copy-pasted GC blocks that must be kept in
     lockstep (a forgotten block silently leaks memory or evicts live state). Note
     the abstraction needs an on-evict hook: [line_reception_table] observes a
     histogram on eviction and uses a wider floor than the others, so it is not a
     pure identity GC. This diff (#3) is the 4th cache the deferral was waiting on. *)
  let gc_attestability ~below_level =
    (* The line-reception table (#3) must outlive the line-acceptance window: the
       verdict caches use the attestable-window floor [below_level], but gossip
       keeps accepting a slot's lines down to the wider [finalized -
       publication_bundle_retention]. Evicting reception entries at [below_level]
       would drop a slot while lines can still arrive, and a late arrival would
       recreate it — observing a second, truncated span. Recover [finalized] from
       [below_level] (= finalized - (attestable_window - 1)) and evict at the wider
       gossip floor instead. *)
    let line_reception_floor =
      Int32.sub
        (Int32.add
           below_level
           (Int32.of_int (Window.attestable_window ~attestation_lag - 1)))
        (Window.publication_bundle_retention ~attestation_lag)
    in
    Stdlib.Hashtbl.filter_map_inplace
      (fun committee_level assignment ->
        if Compare.Int32.(committee_level < below_level) then None
        else Some assignment)
      committee_assignments ;
    Stdlib.Hashtbl.filter_map_inplace
      (fun (_tag, published_level, _slot_index) event ->
        if Compare.Int32.(published_level < below_level) then None
        else Some event)
      attestable_state ;
    Stdlib.Hashtbl.filter_map_inplace
      (fun (published_level, _slot_index) st ->
        if Compare.Int32.(published_level < below_level) then None else Some st)
      verif ;
    (* On eviction (at the wider gossip floor, so all a slot's lines have arrived),
       record its first->last line-reception span (#3). Needs >= 2 lines: a
       single-line slot has first = last, a meaningless 0s "spread". *)
    Stdlib.Hashtbl.filter_map_inplace
      (fun (published_level, _slot_index) (reception : line_reception) ->
        if Compare.Int32.(published_level < line_reception_floor) then (
          if reception.lines >= 2 then
            Dal_metrics.observe_lines_reception_span
              (Float.max 0. (reception.last_line_at -. reception.first_line_at)) ;
          None)
        else Some reception)
      line_reception_table ;
    Stdlib.Hashtbl.filter_map_inplace
      (fun (_delegate, committee_level) () ->
        if Compare.Int32.(committee_level < below_level) then None else Some ())
      no_assignment_notified ;
    Stdlib.Hashtbl.filter_map_inplace
      (fun committee_level () ->
        if Compare.Int32.(committee_level < below_level) then None else Some ())
      verdict_assignment_unavailable_notified
  in
  let gossip_promise =
    Gossipsub.Transport_layer_hooks.activate
      gs_worker
      transport_layer
      ~app_out_callback:(fun message message_id ->
        let* () =
          store_received_message
            store
            line_reception_table
            published_proof_vectors
            message
            message_id
        in
        (* Event-driven attestability: re-evaluate the slot the moment its data
           lands, instead of polling a window each head (the KZG node does the
           same from its shards-received handler, src/lib_dal_node/daemon.ml). A
           [Line] arrival is folded in hand (no store read); a [Proof_vecs]
           arrival ([just_arrived = None]) instead triggers the one-shot catch-up
           scan of lines already held. *)
        let Types.Message_id.{level; slot_index; _} = message_id in
        let just_arrived =
          match message with
          | Types.Message.Line line -> Some line
          | Types.Message.Proof_vecs _ -> None
        in
        (* Step 13: a served (operator/observer) slot whose lines this node
           accumulates may reach a reconstruction threshold on this arrival —
           try to amplify. The publication bundle pins the on-chain commitment
           the reconstruction must reproduce; if it is not yet known the slot is
           not amplifiable anyway. *)
        let* () =
          match message with
          | Types.Message.Line _
            when Controller_profiles.can_publish_on_slot_index
                   slot_index
                   (Configuration.controller_profile config) -> (
              match Published_commitments.find published ~level ~slot_index with
              | None -> return_unit
              | Some pc ->
                  Amplificator.try_amplification
                    amplificator
                    ~cryptobox
                    ~store
                    ~on_chain_commitment:pc.Cryptobox.commitment
                    ~level
                    ~slot_index
                    ~delay_range:amplification_delay_range
                    ~broadcast:(fun entry ~level ->
                      ignore (broadcast_lines gs_worker cryptobox entry ~level))
                    ())
          | Types.Message.Line _ | Types.Message.Proof_vecs _ -> return_unit
        in
        notify_attestable
          ~just_arrived
          Store.{published_level = level; slot_index})
      ~app_in_callback:(fun _message_id _peer -> return_unit)
      ~canceler
      ~verbose:false
  in
  let additional_points =
    List.filter_map
      (fun s -> Result.to_option (P2p_point.Id.of_string ~default_port:11732 s))
      config.peers
  in
  let*! () =
    Gossipsub.Transport_layer.activate ~additional_points transport_layer
  in
  (* Profile-driven startup subscription (step 7c / 9-c):
     - a bootstrap node joins {e all} topics of {e every} slot (proof-vectors +
       every line topic), so it is graftable on any topic; with zero mesh degree
       (see {!bootstrap_limits}) it keeps no mesh and answers each graft with a
       PX prune, acting as a peer-discovery hub;
     - an operator/observer of slot [s] takes the fixed full subscription of
       that slot (proof-vectors + every line topic) — the whole square;
     - an attester joins only the proof-vectors topic of every slot now; its line
       topics are joined from the committee assignment in {!track_layer1}. *)
  if bootstrap then
    for slot_index = 0 to number_of_slots - 1 do
      subscribe_to_slot gs_worker cryptobox ~slot_index
    done
  else (
    List.iter
      (fun slot_index -> subscribe_to_slot gs_worker cryptobox ~slot_index)
      (Controller_profiles.get_all_slot_indexes
         (Configuration.controller_profile config)) ;
    if
      Controller_profiles.has_attester (Configuration.controller_profile config)
    then
      for slot_index = 0 to number_of_slots - 1 do
        subscribe_proof_vecs gs_worker ~slot_index
      done) ;
  let cache = Slot_cache.create () in
  let peer_id = Format.asprintf "%a" P2p_peer.Id.pp identity.peer_id in
  (* Start the RPC server (serves [POST /slots]); it shares [cache] so a slot
     posted on demand is disseminated like a config-driven one. *)
  let* rpc_server =
    Rpc_server.start
      config
      ~parameters:dal_parameters
      ~cryptobox
      ~published
      ~store
      ~payload_store
      ~transport_layer
      ~gs_worker
      ~attestable_input
      ~attestable_state
      ~cell_store
      cache
  in
  (* Launch the Prometheus metrics server if configured. Placed after the
     in-process amplificator ([Amplificator.create] above) and the RPC server so
     it does not inherit any forked sockets, mirroring the KZG node. *)
  let* () =
    match config.metrics_addr with
    | None ->
        let*! () = Event.emit Event.metrics_server_not_starting () in
        return_unit
    | Some metrics_addr ->
        let*! () = Event.emit Event.metrics_server_starting metrics_addr in
        let*! (_ : Metrics.t) = Metrics.launch metrics_addr in
        return_unit
  in
  (* Start the L1 crawler now — after the RPC server is up and before the
     clean-up callback below (which shuts it down) is registered — because
     {!Crawler.start} may block until the first L1 head is seen. *)
  let*! l1 =
    Crawler.start
      ~name:"zodal_node_crawler"
      ~chain:`Main
      ~reconnection_delay:initial_l1_crawler_reconnection_delay
      cctxt
  in
  let (_ : Lwt_exit.clean_up_callback_id) =
    Lwt_exit.register_clean_up_callback ~loc:__LOC__ (fun _exit_status ->
        let open Lwt_syntax in
        let* () = Event.emit Event.shutting_down () in
        let* () = Rpc_server.shutdown rpc_server in
        let* _ = Lwt_canceler.cancel canceler in
        Crawler.shutdown l1)
  in
  let*! () =
    Event.emit
      Event.p2p_server_ready
      (P2p_point.Id.to_string config.listen_addr)
  in
  let*! () = Event.emit Event.rpc_server_ready config.rpc_addr in
  let*! () =
    let descr =
      if bootstrap then
        "bootstrap node (all topics, zero mesh degree — peer-exchange hub)"
      else
        let profile = Configuration.controller_profile config in
        let parts =
          (match Controller_profiles.get_all_slot_indexes profile with
          | [] -> []
          | slots ->
              [
                Format.asprintf
                  "operator/observer slots [%s] (proof-vectors + all line \
                   topics)"
                  (String.concat "; " (List.map string_of_int slots));
              ])
          @
          if Controller_profiles.has_attester profile then
            [
              "attesters (proof-vectors every slot; line topics from the \
               committee assignment)";
            ]
          else []
        in
        String.concat " + " parts
    in
    Event.emit Event.joined_topic descr
  in
  let*! () = Event.emit Event.node_is_ready config.endpoint in
  (* Run the gossip loops and the L1 tracker concurrently. *)
  Lwt.pick
    [
      gossip_promise;
      track_layer1
        cctxt
        json_cctxt
        gs_worker
        cryptobox
        cache
        published
        published_proof_vectors
        l1
        store
        ~cell_store
        ~payload_store
        ~config
        ~number_of_slots
        ~attestation_lag
        ~attestation_lags
        ~refutation_game_period
        ~traps_fraction
        ~peer_id
        ~notify_attestable
        ~gc_attestability
        ~finalized_ref;
    ]

module Internal_for_tests = struct
  let dummy_slot_content = dummy_slot_content
end
