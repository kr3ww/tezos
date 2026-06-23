(*****************************************************************************)
(*                                                                           *)
(* SPDX-License-Identifier: MIT                                              *)
(* SPDX-FileCopyrightText: 2026 Nomadic Labs <contact@nomadic-labs.com>      *)
(*                                                                           *)
(*****************************************************************************)

module Layer_1 = Octez_crawler.Layer_1
module Cryptobox = Tezos_crypto_zodal.Cryptobox

(* Initial delay (seconds) before the first reconnection attempt to the L1
   node; used in an exponential backoff by the crawler. *)
let initial_l1_crawler_reconnection_delay = 2.0

(* How many finalized levels back the node keeps re-evaluating a published
   slot's attestability (Seam 1, see {!track_layer1}). A subscriber receives a
   slot's lines over gossip a few levels {e after} the publication finalizes, so
   attestability is re-checked over this window until the lines are in the store
   (or the slot ages out). Seam-1 simplification: a real node would re-evaluate
   on data arrival rather than poll a bounded window each head. *)
let attestable_window = 8

(* The P2P network name of the post-quantum DAL shownet. All ZODA DAL nodes use
   the same name, which is what lets them connect to one another. *)
let network_name = Distributed_db_version.Name.of_string "ZODA-DAL-SHOWNET"

(* How many levels of publication bundles to retain for line verification. A
   bundle is only useful during its slot's attestation window; this is a
   generous shownet placeholder, comfortably larger than the lag. *)
let bundle_retention_levels = 256l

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

(* Broadcast every row and every column of a cached slot, each on its own
   [Line {kind; index}] topic (ZODA step 7b). Returns the number of lines
   published. Receivers gate each line through {!validate_message} (step 8)
   before accepting it. *)
let broadcast_lines gs_worker cryptobox (entry : Slot_cache.entry) ~level =
  let publish ~kind ~index =
    match Cryptobox.extract_line entry.encoding ~kind ~index with
    | Error (`Index_out_of_range _) ->
        (* Unreachable: indices range over the geometry of the very cryptobox
           that produced [entry.encoding]. *)
        ()
    | Ok line ->
        let topic =
          Types.Topic.
            {slot_index = entry.slot_index; topic_nb = Line {kind; index}}
        in
        let message = Types.Message.Line line in
        let message_id =
          Types.Message_id.
            {
              commitment = entry.publication_commitment.Cryptobox.commitment;
              level;
              slot_index = entry.slot_index;
              content = Line_id {kind; index};
            }
        in
        Gossipsub.Worker.(
          app_input gs_worker (Publish_message {message; topic; message_id}))
  in
  let nb_rows = Cryptobox.number_of_rows cryptobox in
  let nb_cols = Cryptobox.number_of_columns cryptobox in
  for index = 0 to nb_rows - 1 do
    publish ~kind:Cryptobox.Row ~index
  done ;
  for index = 0 to nb_cols - 1 do
    publish ~kind:Cryptobox.Col ~index
  done ;
  nb_rows + nb_cols

(* Publish a dummy slot: ZODA-encode deterministic content, inject its
   [Publish_commitment] operation on L1, and — on success — cache the encoding
   so its proof vectors and lines are disseminated once the publication is seen
   on L1 (the L1-triggered dissemination in {!track_layer1}). Never fails the
   head loop: encode/inject errors are logged and swallowed. Mirrors the KZG
   node's [publish_slots_regularly]. *)
let publish_dummy_slot cctxt cache cryptobox ~peer_id ~level
    {Configuration.frequency = _; slot_index; secret_key} =
  let open Lwt_syntax in
  let content = Format.asprintf "%ld:%d:%s" level slot_index peer_id in
  let parameters = Cryptobox.parameters cryptobox in
  match Slot_production.encode ~parameters ~padding:'\000' content with
  | Error (`Fail msg) ->
      Event.emit
        Event.publication_failed
        (level, [error_of_fmt "cannot encode the slot to publish: %s" msg])
  | Ok (encoding, publication_commitment, proof_vectors) -> (
      let* res =
        Publisher.inject_publish_commitment
          cctxt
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

(* Seam 1: compute the dimensions this node can vouch for on [slot_id] and
   broadcast an [Attestable_slot] on [attestable_input] (the stream the
   [monitor/attestable_slots] RPC serves), also logging it for tracing. *)
let emit_attestable_event attestable_input store cryptobox
    (slot_id : Store.slot_id) =
  let open Lwt_result_syntax in
  let* dimensions = Attestable.attestable_dimensions store cryptobox slot_id in
  let Types.Attestable_event.{row; col} = dimensions in
  Lwt_watcher.notify
    attestable_input
    (Types.Attestable_event.Attestable_slot
       {slot_id = to_services_slot_id slot_id; dimensions}) ;
  let*! () =
    Event.emit
      Event.attestable_slot
      (slot_id.slot_index, slot_id.published_level, row, col)
  in
  return_unit

(* Follow the L1 chain. On each new head, inspect the finalized block (head-2)
   for published ZODA slot headers; for each one this node produced locally
   (matched in the cache), broadcast its proof vectors (step 6c-ii) and all of
   its rows and columns (step 7b) — the L1-triggered dissemination. When
   [publish_slots_regularly] is configured, also publish a fresh dummy slot once
   every [frequency] finalized levels.

   Seam 1: on each head it also (re-)evaluates the attestability of the slots
   published in the last [attestable_window] finalized levels and broadcasts an
   [Attestable_slot] for each (see {!emit_attestable_event}). *)
let track_layer1 cctxt json_cctxt gs_worker cryptobox store cache published l1
    ~(config : Configuration.t) ~peer_id ~attestable_input =
  let open Lwt_result_syntax in
  (* Slots published in the recent window, re-evaluated each head. *)
  let recent = ref [] in
  Layer_1.iter_heads
    ~name:"zodal_node"
    l1
    (fun (_hash, (header : Block_header.t)) ->
      let head_level = header.shell.level in
      let*! () = Event.emit Event.layer1_new_head head_level in
      let finalized_level = Int32.sub head_level 2l in
      if finalized_level < 1l then return_unit
      else
        (* A level with no DAL activity has no published-headers bucket, so the
           RPC errors; treat any read failure as "nothing published here". *)
        let*! result =
          L1_tracker.get_published_slot_headers cctxt ~level:finalized_level
        in
        let*! headers =
          match result with
          | Ok headers -> Lwt.return headers
          | Error _ ->
              let*! () =
                Event.emit Event.published_headers_unavailable finalized_level
              in
              Lwt.return []
        in
        (* Record the full publication bundles of this level (the transient
           col-root + proof-digest) so the validation hook can verify received
           lines (step 8). Keep only bundles whose row-root is an actually
           registered header, and forget bundles past their attestation
           window. *)
        let*! bundles_result =
          L1_tracker.get_published_commitments json_cctxt ~level:finalized_level
        in
        let bundles =
          match bundles_result with Ok bundles -> bundles | Error _ -> []
        in
        let is_registered pc =
          List.exists
            (fun (h : L1_tracker.published_header) ->
              Cryptobox.Commitment.equal h.commitment pc.Cryptobox.commitment)
            headers
        in
        List.iter
          (fun (slot_index, pc) ->
            if is_registered pc then
              Published_commitments.add
                published
                ~level:finalized_level
                ~slot_index
                pc)
          bundles ;
        Published_commitments.gc
          published
          ~below_level:(Int32.sub finalized_level bundle_retention_levels) ;
        let* () =
          List.iter_es
            (fun (h : L1_tracker.published_header) ->
              match Slot_cache.find cache h.commitment with
              | None -> return_unit
              | Some entry ->
                  broadcast_proof_vecs gs_worker entry ~level:finalized_level ;
                  let nb_lines =
                    broadcast_lines
                      gs_worker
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
        (* Seam 1: fold this level's published slots into the re-evaluation
           window (pruning those that aged out), then broadcast an
           [Attestable_slot] for every slot still in the window — so a
           subscriber that received its lines after the publication level
           finalized still gets a positive vouch on a later head. *)
        let window_start =
          Int32.sub finalized_level (Int32.of_int (attestable_window - 1))
        in
        let newly_published =
          List.map
            (fun (h : L1_tracker.published_header) ->
              Store.
                {published_level = h.published_level; slot_index = h.slot_index})
            headers
        in
        recent :=
          List.filter
            (fun (s : Store.slot_id) -> s.published_level >= window_start)
            (newly_published @ !recent) ;
        let* () =
          List.iter_es
            (emit_attestable_event attestable_input store cryptobox)
            !recent
        in
        (* Config-driven producer: publish a fresh dummy slot every [frequency]
           finalized levels. *)
        match config.publish_slots_regularly with
        | Some ({frequency; _} as params)
          when frequency > 0
               && Int32.rem finalized_level (Int32.of_int frequency) = 0l ->
            let*! () =
              publish_dummy_slot
                cctxt
                cache
                cryptobox
                ~peer_id
                ~level:finalized_level
                params
            in
            return_unit
        | Some _ | None -> return_unit)

(* Validate a gossip message against the on-chain publication bundle (ZODA step
   8). A [Line] must Merkle-prove against the committed row/col root for the
   coordinates it announces; a [Proof_vecs] must hash to the on-chain
   [proof_digest]. When the bundle is not known yet — the publish operation may
   not have been seen — return [`Unknown] so gossipsub re-evaluates later rather
   than dropping an honest-but-early message. *)
let validate_message cryptobox published ?message ~message_id () =
  let Types.Message_id.{commitment; level; slot_index; content} = message_id in
  match Published_commitments.find published ~level ~slot_index with
  | None ->
      (* The publication has not been seen yet: defer (the message is retried
         once {!track_layer1} caches its bundle) rather than dropped. *)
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
               messages that were Unknown at receive time): the bundle is known
               and the id matches it, so admit the message. Its payload is then
               crypto-checked by the [Some _] branch when the full message is
               processed — gossipsub runs [Message.valid] with the payload before
               delivering it. *)
            `Valid
        | Some (Types.Message.Line line) -> (
            match content with
            | Types.Message_id.Line_id {kind; index} ->
                let coords_match =
                  (match (kind, Cryptobox.line_kind line) with
                  | Cryptobox.Row, Cryptobox.Row | Cryptobox.Col, Cryptobox.Col
                    ->
                      true
                  | (Cryptobox.Row | Cryptobox.Col), _ -> false)
                  && Compare.Int.(index = Cryptobox.line_index line)
                in
                if coords_match && Cryptobox.verify_line cryptobox pc line then
                  `Valid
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

(* Create and start the gossipsub worker over the ZODA data model, wiring the
   step-8 message-validation hook ([verify_line] + proof-digest check) against
   the [published] bundle cache. *)
let make_gs_worker (config : Configuration.t) ~self ~cryptobox ~published =
  let rng =
    let seed =
      Random.self_init () ;
      Random.bits ()
    in
    Random.State.make [|seed|]
  in
  let gs_worker =
    Gossipsub.Worker.(
      make
        ~events_logging:(Gossipsub.Worker.Logging.event ~verbose:false)
        ~self
        rng
        Worker_parameters.limits
        Worker_parameters.peer_filter_parameters)
  in
  ignore config ;
  Gossipsub.Worker.start [] gs_worker ;
  Gossipsub.Worker.Validate_message_hook.set
    (validate_message cryptobox published) ;
  gs_worker

(* Persist a message received over gossip (step 7c). Only messages that passed
   the step-8 validation hook ([verify_line] / proof-digest check) reach here, so
   stored lines are verified. Lines are stored under their published slot id;
   proof vectors are not persisted yet. *)
let store_received_message store (message : Types.Message.t)
    (message_id : Types.Message_id.t) =
  let open Lwt_result_syntax in
  match message with
  | Proof_vecs _ -> return_unit
  | Line line ->
      let Types.Message_id.{level; slot_index; _} = message_id in
      let slot_id = Store.{published_level = level; slot_index} in
      let* () = Store.save store slot_id line in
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
  let*! l1 =
    Layer_1.start
      ~name:"zodal_node_crawler"
      ~chain:`Main
      ~reconnection_delay:initial_l1_crawler_reconnection_delay
      cctxt
  in
  (* Set up the gossipsub / P2P data plane. *)
  let* p2p_config = Transport_layer_parameters.p2p_config config in
  let p2p_limits = Transport_layer_parameters.p2p_limits in
  let identity = p2p_config.P2p.identity in
  let self =
    Types.Peer.
      {peer_id = identity.peer_id; maybe_reachable_point = config.public_addr}
  in
  (* DAL cryptobox parameters come from L1's protocol constants, so the node's
     square geometry (number of rows/columns, hence the line-topic space) matches
     the protocol's by construction — no hardcoded geometry. Read over a JSON
     context: [cctxt] is binary-only, but the node has no binary-compatible
     replica of the (large, evolving) constants encoding, so it navigates the raw
     JSON instead. *)
  let* dal_parameters =
    L1_tracker.get_cryptobox_parameters
      (Rpc_context.make_json (Uri.of_string config.endpoint))
  in
  let* cryptobox =
    match Cryptobox.make dal_parameters with
    | Ok cryptobox -> return cryptobox
    | Error (`Fail msg) -> failwith "invalid DAL parameters: %s" msg
  in
  (* Bundles of slots published on L1: filled by {!track_layer1} and read by the
     gossip validation hook to verify received lines (step 8). *)
  let published = Published_commitments.create () in
  let gs_worker = make_gs_worker config ~self ~cryptobox ~published in
  let* transport_layer =
    Gossipsub.Transport_layer.create
      ~network_name
      ~public_addr:config.public_addr
      ~is_bootstrap_peer:false
      p2p_config
      p2p_limits
  in
  let canceler = Lwt_canceler.create () in
  let* store = Store.init ~root_dir:(Filename.concat config.data_dir "lines") in
  (* Broadcast input feeding the [monitor/attestable_slots] RPC subscribers: the
     L1 tracker notifies it (Seam 1), each RPC client gets a stream of it. *)
  let attestable_input = Lwt_watcher.create_input () in
  let gossip_promise =
    Gossipsub.Transport_layer_hooks.activate
      gs_worker
      transport_layer
      ~app_out_callback:(store_received_message store)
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
  (* Subscribe to slot 0's proof-vectors and line topics so this node receives
     them (step 7c). The fixed slot index is the step-9 debt — see
     {!subscribe_to_slot}. *)
  subscribe_to_slot gs_worker cryptobox ~slot_index:0 ;
  let cache = Slot_cache.create () in
  let peer_id = Format.asprintf "%a" P2p_peer.Id.pp identity.peer_id in
  (* Start the RPC server (serves [POST /slots]); it shares [cache] so a slot
     posted on demand is disseminated like a config-driven one. *)
  let* rpc_server =
    Rpc_server.start config ~parameters:dal_parameters ~attestable_input cache
  in
  let (_ : Lwt_exit.clean_up_callback_id) =
    Lwt_exit.register_clean_up_callback ~loc:__LOC__ (fun _exit_status ->
        let open Lwt_syntax in
        let* () = Event.emit Event.shutting_down () in
        let* () = Rpc_server.shutdown rpc_server in
        let* _ = Lwt_canceler.cancel canceler in
        Layer_1.shutdown l1)
  in
  let*! () =
    Event.emit
      Event.p2p_server_ready
      (P2p_point.Id.to_string config.listen_addr)
  in
  let*! () = Event.emit Event.rpc_server_ready config.rpc_addr in
  let*! () =
    Event.emit Event.joined_topic "slot 0 (proof-vectors + all line topics)"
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
        store
        cache
        published
        l1
        ~config
        ~peer_id
        ~attestable_input;
    ]
