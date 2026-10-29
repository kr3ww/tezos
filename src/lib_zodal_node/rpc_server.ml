(*****************************************************************************)
(*                                                                           *)
(* SPDX-License-Identifier: MIT                                              *)
(* SPDX-FileCopyrightText: 2026 Nomadic Labs <contact@nomadic-labs.com>      *)
(*                                                                           *)
(*****************************************************************************)

open Tezos_rpc_http
open Tezos_rpc_http_server
module Cryptobox = Tezos_crypto_zodal.Cryptobox

(* [POST /slots], [slot_query] and its [char_arg] now live in the shared
   [Tezos_zodal_node_services.Services] contract (so the smart-rollup-node DAL
   injector can call the same service — ZODA producer port, M4). *)

(* Streaming [GET /profiles/<pkh>/monitor/attestable_slots] (Seam 1): each
   subscriber first receives the node's current per-slot verdicts (a backfill
   replayed from [attestable_state]), then a fresh broadcast stream of live
   {!Attestable_event.t} values produced off the L1 tracker loop (see
   {!Daemon.track_layer1}).

   The backfill matters for short-lived subscribers — e.g. a one-shot
   [octez-client bake]'s DAL worker, which subscribes, reads its cache and
   forges an attestation in a single shot: without a replay it would see nothing
   until the next head's re-broadcast and attest empty (this is why the KZG node
   also backfills on subscribe).

   Events are tagged with a [pkh option] (see {!Daemon.emit_attestable_event}):
   [None] is a node-global verdict (legacy full-subscription mode) streamed to
   every subscriber; [Some served] is a verdict for the served delegate [served]
   (step 9-c) and is streamed only when [served] is the requested [pkh]. This
   filter applies to both the backfill and the live stream. *)
let monitor_attestable_slots_handler attestable_input attestable_state pkh () ()
    =
  let serves = function
    | None -> true
    | Some served -> Signature.Public_key_hash.equal served pkh
  in
  let backfill =
    Stdlib.Hashtbl.fold
      (fun (tag, _level, _slot_index) event acc ->
        if serves tag then event :: acc else acc)
      attestable_state
      []
  in
  let stream, stopper = Lwt_watcher.create_stream attestable_input in
  let pending = ref backfill in
  let rec next () =
    match !pending with
    | event :: rest ->
        pending := rest ;
        Lwt.return_some event
    | [] -> (
        let open Lwt_syntax in
        let* item = Lwt_stream.get stream in
        match item with
        | None -> Lwt.return_none
        | Some (tag, event) ->
            if serves tag then Lwt.return_some event else next ())
  in
  let shutdown () = Lwt_watcher.shutdown stopper in
  Tezos_rpc.Answer.return_stream {next; shutdown}

(* Resolve the prover handle ({!Slot_cache.entry}) for the slot published at
   [(slot_level, slot_index)] with on-chain publication bundle [pc], for the
   page-serving RPCs below, through a three-tier fallback (fastest first):

   1. {!Slot_cache} (RAM, hot) — a slot this node produced, or one served
      recently; keyed by the durable commitment [pc.commitment].
   2. {!Slot_payload_store} (disk, kept for the refutation window) — re-encode the
      handle from the stored 1× payload ({!Cryptobox.encode}). This is the durable
      serving path once the RAM handle has been evicted (steps 14-15): the producer
      stores its payload at dissemination, so it can still defend a page long after
      the hot cache aged out.
   3. {!Amplificator.reconstruct_entry} from the lines in [store] — a node that
      only {e received} the slot rebuilds the handle from its lines; the decoded
      payload is then persisted to [payload_store] so later serves take tier 2.

   A resolved handle is cached in {!Slot_cache} (stamped with the level, so it ages
   out with the producer's handles, Gap 4) — the many page/proof fetches a rollup
   makes for one slot then reconstruct/re-encode it only once. Fails if the node
   holds none of the three — the honest operator must hold (or have amplified,
   step 13) the slot's data within its retention window to defend a page. *)
let resolve_entry cryptobox store payload_store cache
    (pc : Cryptobox.publication_commitment) ~slot_level ~slot_index =
  let open Lwt_result_syntax in
  let cache_and_return entry =
    Slot_cache.add ~published_level:slot_level cache entry ;
    return entry
  in
  match Slot_cache.find cache pc.Cryptobox.commitment with
  | Some entry -> return entry
  | None -> (
      (* Tier 2: re-encode from the stored payload. *)
      let* payload =
        Slot_payload_store.find
          payload_store
          ~published_level:slot_level
          ~slot_index
      in
      match payload with
      | Some slot -> (
          match Cryptobox.encode cryptobox slot with
          | Ok (encoding, publication_commitment, proof_vectors) ->
              cache_and_return
                Slot_cache.
                  {publication_commitment; proof_vectors; encoding; slot_index}
          | Error (`Slot_wrong_size msg | `Fail msg) ->
              failwith
                "ZODA DAL node could not re-encode the stored payload of the \
                 slot published at level %ld, index %d: %s"
                slot_level
                slot_index
                msg)
      | None -> (
          (* Tier 3: reconstruct from the received lines, and persist the decoded
             payload so subsequent serves take tier 2. *)
          let* reconstruction =
            Amplificator.reconstruct_entry
              ~cryptobox
              ~store
              ~on_chain_commitment:pc.Cryptobox.commitment
              ~level:slot_level
              ~slot_index
          in
          match reconstruction with
          | Amplificator.Reconstructed {entry; slot} ->
              let* () =
                Slot_payload_store.save
                  payload_store
                  ~published_level:slot_level
                  ~slot_index
                  slot
              in
              cache_and_return entry
          | Amplificator.Reconstruction_failed msg ->
              failwith
                "ZODA DAL node holds neither the prover handle, the slot \
                 payload, nor enough lines to serve the slot published at \
                 level %ld, index %d (%s)"
                slot_level
                slot_index
                msg
          | Amplificator.Commitment_mismatch ->
              failwith
                "ZODA DAL node reconstructed the slot published at level %ld, \
                 index %d, but it re-encoded to a different commitment"
                slot_level
                slot_index))

(* [GET /levels/<level>/slots/<index>/pages] — serve a produced slot as its
   ordered list of raw [page_size]-byte pages, so a rollup can consume its data
   (ZODA step 14). Each page is opened from the cached prover [encoding] via
   {!Cryptobox.open_page}, which returns exactly the raw slot bytes
   [slot.[i*page_size .. +page_size)] (the page↔cell packing is internal to the
   crypto lib, made lossless by the [page_size*8 = cells_per_page*30] alignment).

   The RPC is keyed by [(published_level, slot_index)] — the coordinates a rollup
   reveals against — so we honour [slot_level]: we resolve it to the slot's
   commitment through {!Published_commitments} (the node's authoritative
   [(level, index) -> publication bundle] map, filled from L1 by {!Daemon.track_layer1}) and
   then fetch the cached prover handle by that commitment. This disambiguates a
   producer holding several slots at the same index across the attestation
   window; the KZG node's [get_slot_pages] is keyed the same way.

   The prover handle is resolved through {!resolve_entry}: served from the
   producer's in-memory {!Slot_cache} if this node encoded the slot, otherwise
   reconstructed from the lines it received on gossip and stored (Gap 2). This
   mirrors the KZG node's [get_slot_content ~reconstruct_if_missing] (which
   reconstructs from stored shards). *)
let get_slot_pages_handler cryptobox store payload_store published cache
    slot_level slot_index () () =
  let open Lwt_result_syntax in
  match Published_commitments.find published ~level:slot_level ~slot_index with
  | None ->
      failwith
        "ZODA DAL node has seen no slot published at level %ld, index %d"
        slot_level
        slot_index
  | Some pc ->
      let* (entry : Slot_cache.entry) =
        resolve_entry
          cryptobox
          store
          payload_store
          cache
          pc
          ~slot_level
          ~slot_index
      in
      let pages_per_slot = Cryptobox.pages_per_slot cryptobox in
      let rec loop i acc =
        if i < 0 then return acc
        else
          match Cryptobox.open_page entry.encoding ~page_index:i with
          | Ok (page, _proof) -> loop (i - 1) (page :: acc)
          | Error `Page_index_out_of_range ->
              failwith "open_page: index %d out of range" i
      in
      loop (pages_per_slot - 1) []

(* [GET /levels/<level>/slots/<index>/pages/<page_index>/proof] — compute the
   ZODA proof that page [page_index] belongs to the slot published at
   [(slot_level, slot_index)], so a smart rollup can reveal-and-defend an
   imported DAL page during a refutation game (ZODA step 14). The proof is the
   second component of {!Cryptobox.open_page} — the in-square Merkle path opening
   the page against the slot's [row_root] — which {!get_slot_pages_handler}
   discards. Faithful sibling of the KZG node's [get_slot_page_proof]
   ([src/lib_dal_node/RPC_server.ml]); mirrors {!get_slot_pages_handler}'s
   [Published_commitments.find] + [Slot_cache.find] resolution exactly.

   Like {!get_slot_pages_handler}, the prover handle is resolved through
   {!resolve_entry}: the producer serves from its {!Slot_cache}, and a node that
   only {e received} the slot's lines reconstructs the handle from them (Gap 2), so
   an honest rollup operator that is not the slot producer can still produce the
   layer-(a) page proof it needs to defend a refutation. *)
let get_slot_page_proof_handler cryptobox store payload_store published cache
    slot_level slot_index page_index () () =
  let open Lwt_result_syntax in
  match Published_commitments.find published ~level:slot_level ~slot_index with
  | None ->
      failwith
        "ZODA DAL node has seen no slot published at level %ld, index %d"
        slot_level
        slot_index
  | Some pc -> (
      let* (entry : Slot_cache.entry) =
        resolve_entry
          cryptobox
          store
          payload_store
          cache
          pc
          ~slot_level
          ~slot_index
      in
      match Cryptobox.open_page entry.encoding ~page_index with
      | Ok (_page, proof) -> return proof
      | Error `Page_index_out_of_range ->
          failwith "open_page: index %d out of range" page_index)

(* [GET /plugin/<proto_hash>/commitments_history/hash/<cell_hash>] — serve a DAL
   confirmed-slots skip-list cell by its [Pointer_hash], so a smart-rollup node
   producing a DAL-page refutation proof can walk the skip list by hash (step 15,
   Gap 1a). Faithful sibling of the KZG DAL node's plugin RPC
   ([src/proto_alpha/lib_dal/dal_services.ml] [Commitments_history.hash_content] +
   [RPC_directory.ml], mounted under [/plugin] by the KZG node's [register_plugin]).

   {b Divergence from the KZG node} (zoda-agents §1): the ZODA node does not link
   [proto_alpha], so it neither decodes nor re-encodes the cell — it stores and
   serves the opaque cell JSON exactly as L1's [skip_list_cells_of_level] produced
   it (see {!Skip_list_cell_store} / {!L1_tracker.get_skip_list_cells}). Content
   negotiation lands on JSON (its media type carries the highest quality value),
   and that JSON is precisely [Slots_history.encoding]'s JSON form, so the rollup's
   [Dal_proto_client] decodes it natively. The [<proto_hash>] path segment is
   matched as an opaque string (the rollup builds it from its linked
   [Protocol.hash]); the node ignores it, which also keeps the route stable across
   proto-hash changes on the demo-net.

   {b Producer/serving limit} (booked, zoda-agents §2): the cell is served for any
   confirmed slot the node tracked from L1 — unlike page {e content}/proof serving,
   this does not require the node to have produced the slot. So the honest node can
   produce the layer-(b) skip-list proof for any slot; the producer-only limit
   remains only on the layer-(a) page content/proof (see
   {!get_slot_page_proof_handler}). *)
let commitments_history_hash_content =
  Tezos_rpc.Service.get_service
    ~description:
      "Serve a DAL confirmed-slots skip-list cell by its Pointer_hash (opaque \
       JSON), for a rollup's DAL-page refutation walk."
    ~query:Tezos_rpc.Query.empty
    ~output:Data_encoding.json
    Tezos_rpc.Path.(
      open_root / "plugin" /: Tezos_rpc.Arg.string / "commitments_history"
      / "hash" /: Tezos_rpc.Arg.string)

(* Gossipsub-worker introspection backing the [/p2p/gossipsub] RPCs. Adapted from
   the KZG DAL node's [Node_context.P2P.Gossipsub]
   ([src/lib_dal_node/node_context.ml]); the ZODA node has no [Node_context]
   wrapper, so these read the {!Gossipsub.Worker} state directly. Named
   [Gs_introspection] (not [Gossipsub]) so it does not shadow the {!Gossipsub}
   library module used below for the transport layer.

   Divergence from the KZG node (zoda-agents §1): a ZODA topic [(slot_index,
   topic_nb)] carries no delegate pkh, so {!get_mesh} filters on [slot_index]
   only and the KZG [get_pkhs_peers] accessor is not ported. *)
module Gs_introspection = struct
  let get_mesh ?slot_index gs_worker =
    let open Gossipsub.Worker in
    let state = state gs_worker in
    let keep Types.Topic.{slot_index = idx; _} =
      Option.fold slot_index ~none:true ~some:(Int.equal idx)
    in
    GS.Topic.Map.fold
      (fun topic peers acc ->
        if keep topic then (topic, GS.Peer.Set.elements peers) :: acc else acc)
      state.mesh
      []

  let get_topics gs_worker =
    let state = Gossipsub.Worker.state gs_worker in
    Gossipsub.Worker.GS.Topic.Map.fold
      (fun topic _peers acc -> topic :: acc)
      state.mesh
      []

  let get_topics_peers ~subscribed gs_worker =
    let open Gossipsub.Worker in
    let state = state gs_worker in
    let open GS in
    let topic_to_peers_map =
      Introspection.Connections.peers_per_topic_map state.connections
    in
    let subscribed_topics = state.mesh in
    Topic.Map.fold
      (fun topic peers acc ->
        if (not subscribed) || Topic.Map.mem topic subscribed_topics then
          (topic, Peer.Set.elements peers) :: acc
        else acc)
      topic_to_peers_map
      []

  let get_fanout gs_worker =
    let open Gossipsub.Worker in
    let state = state gs_worker in
    let open GS in
    let fanout = Introspection.get_fanout state in
    fanout |> Topic.Map.to_seq
    |> Seq.map (fun (topic, Introspection.{peers; last_published_time}) ->
           (topic, Peer.Set.elements peers, last_published_time))
    |> List.of_seq

  (* TODO: https://gitlab.com/tezos/tezos/-/issues/7462
     We could improve the performance of this function. *)
  let get_slot_indexes_peers ~subscribed gs_worker =
    let open Gossipsub.Worker in
    let state = state gs_worker in
    let open GS in
    let topic_to_peers_map =
      Introspection.Connections.peers_per_topic_map state.connections
    in
    let subscribed_topics = state.mesh in
    let module IndexMap = Map.Make (Int) in
    let res_map =
      Topic.Map.fold
        (fun topic peers acc ->
          if (not subscribed) || Topic.Map.mem topic subscribed_topics then
            IndexMap.update
              topic.slot_index
              (function
                | None -> Some peers
                | Some acc_peers -> Some (Peer.Set.union acc_peers peers))
              acc
          else acc)
        topic_to_peers_map
        IndexMap.empty
    in
    IndexMap.fold
      (fun index peers acc -> (index, Peer.Set.elements peers) :: acc)
      res_map
      []

  let get_connections ?(ignore_bootstrap_topics = false) gs_worker =
    let state = Gossipsub.Worker.state gs_worker in
    Gossipsub.Worker.GS.Introspection.Connections.fold
      (fun peer {topics; direct; outbound; bootstrap} acc ->
        let topics =
          if bootstrap && ignore_bootstrap_topics then []
          else Gossipsub.Worker.GS.Topic.Set.elements topics
        in
        (peer, Types.Gossipsub.{topics; direct; outbound; bootstrap}) :: acc)
      state.connections
      []

  let get_reconnection_delays gs_worker =
    Gossipsub.Worker.reconnection_delays gs_worker

  let get_scores gs_worker =
    let state = Gossipsub.Worker.state gs_worker in
    Gossipsub.Worker.GS.Peer.Map.fold
      (fun peer score acc ->
        let v =
          Gossipsub.Worker.GS.Score.value score
          |> Gossipsub.Worker.GS.Score.Introspection.to_float
        in
        (peer, v) :: acc)
      state.scores
      []

  let get_backoffs gs_worker =
    let state = Gossipsub.Worker.state gs_worker in
    Gossipsub.Worker.GS.Topic.Map.fold
      (fun topic peer_map acc ->
        (topic, Gossipsub.Worker.GS.Peer.Map.bindings peer_map) :: acc)
      state.backoff
      []

  let get_message_cache gs_worker =
    let module Cache = Gossipsub.Worker.GS.Introspection.Message_cache in
    let state = Gossipsub.Worker.state gs_worker in
    let map = Cache.Introspection.get_message_ids state.message_cache in
    Cache.Introspection.Map.fold
      (fun tick map acc ->
        let list =
          Cache.Topic.Map.fold
            (fun topic ids acc -> (topic, List.length ids) :: acc)
            map
            []
        in
        (tick, list) :: acc)
      map
      []
end

let directory ~profile ~parameters ~transport_layer ~gs_worker ~cryptobox
    ~published ~store ~payload_store ~attestable_input ~attestable_state
    ~cell_store cache =
  let dir =
    Tezos_rpc.Directory.register0
      Tezos_rpc.Directory.empty
      Services.post_slot
      (fun query slot ->
        let open Lwt_result_syntax in
        match
          Slot_production.encode ~parameters ~padding:query#padding slot
        with
        | Error (`Fail msg) -> failwith "cannot ZODA-encode the slot: %s" msg
        | Ok (encoding, publication_commitment, proof_vectors) ->
            Slot_cache.add
              cache
              {
                publication_commitment;
                proof_vectors;
                encoding;
                slot_index = query#slot_index;
              } ;
            let publication_bundle =
              Data_encoding.Binary.to_bytes_exn
                Cryptobox.publication_commitment_encoding
                publication_commitment
              |> Hex.of_bytes |> Hex.show
            in
            return publication_bundle)
  in
  (* Baker-bootstrap RPCs (HLP step 10, Track C). The unforked octez-baker drives
     the DAL node through these services for health and attester-profile
     registration before subscribing to [monitor_attestable_slots]. They are part
     of the ZODA node's own [Tezos_zodal_node_services] contract (shared with the
     alpha baker). [health] reports healthy; [get_profiles] reflects the node's
     CLI-configured profile (so a baker started against [--attester <its-pkh>]
     sees its delegate registered); [patch_profiles] remains a no-op stub —
     runtime registration is not supported, the node must be started with the
     right profile. *)
  let dir =
    Tezos_rpc.Directory.register0 dir Services.health (fun () () ->
        Lwt.return_ok Types.Health.{status = Up; checks = []})
  in
  let dir =
    Tezos_rpc.Directory.register0 dir Services.get_profiles (fun () () ->
        (* Report the node's CLI-configured profile so the baker sees its
           delegate registered (no "no attester profile" warning). Runtime
           registration via [patch_profiles] is still a no-op stub below. *)
        Lwt.return_ok
          (match profile with
          | Configuration.Bootstrap -> Types.Bootstrap
          | Configuration.Controller controller -> Types.Controller controller))
  in
  let dir =
    Tezos_rpc.Directory.register0
      dir
      Services.patch_profiles
      (fun () (_profiles : Controller_profiles.t) -> Lwt.return_ok ())
  in
  let dir =
    Tezos_rpc.Directory.register2
      dir
      Services.get_slot_pages
      (get_slot_pages_handler cryptobox store payload_store published cache)
  in
  let dir =
    Tezos_rpc.Directory.register3
      dir
      Services.get_slot_page_proof
      (get_slot_page_proof_handler
         cryptobox
         store
         payload_store
         published
         cache)
  in
  (* [GET /plugin/<proto>/commitments_history/hash/<hash>] — the refutation
     skip-list cell walk (step 15, Gap 1a). [opt_register2]: an unknown/aged-out
     cell hash yields [None] (a 404), which the rollup's [Dal_proto_client] maps
     back to [None] via [Result.to_option]. The [proto_hash] path segment is
     ignored (see {!commitments_history_hash_content}). *)
  let dir =
    Tezos_rpc.Directory.opt_register2
      dir
      commitments_history_hash_content
      (fun _proto_hash hash () () ->
        Lwt.return_ok (Skip_list_cell_store.find cell_store hash))
    (* [PATCH /p2p/peers/by-id/<peer_id>] — ban/trust/open a peer, delegating to
     the gossipsub transport layer (mirrors the KZG node's [P2P.patch_peer]).
     [opt_register1] because a peer the node has never heard of yields [None]
     (a 404). *)
  in
  let dir =
    Tezos_rpc.Directory.opt_register1
      dir
      Services.patch_peer
      (fun peer () acl ->
        Gossipsub.Transport_layer.patch_peer transport_layer peer acl)
  in
  (* [/p2p/gossipsub/*] introspection RPCs (faithful siblings of the KZG node's
     [P2P.Gossipsub] handlers). Each reads the {!Gossipsub.Worker} state through
     {!Gs_introspection} and never fails, hence [Lwt.return_ok]. The KZG
     [pkhs/peers] RPC is omitted (ZODA topics carry no pkh; see {!Gs_introspection}
     and the [Services.P2P.Gossipsub] note). *)
  let dir =
    Tezos_rpc.Directory.register0
      dir
      Services.P2P.Gossipsub.get_mesh
      (fun q () ->
        Lwt.return_ok
          (Gs_introspection.get_mesh ?slot_index:q#slot_index gs_worker))
  in
  let dir =
    Tezos_rpc.Directory.register0
      dir
      Services.P2P.Gossipsub.get_topics
      (fun () () -> Lwt.return_ok (Gs_introspection.get_topics gs_worker))
  in
  let dir =
    Tezos_rpc.Directory.register0
      dir
      Services.P2P.Gossipsub.get_topics_peers
      (fun q () ->
        Lwt.return_ok
          (Gs_introspection.get_topics_peers ~subscribed:(not q#all) gs_worker))
  in
  let dir =
    Tezos_rpc.Directory.register0
      dir
      Services.P2P.Gossipsub.get_fanout
      (fun () () -> Lwt.return_ok (Gs_introspection.get_fanout gs_worker))
  in
  let dir =
    Tezos_rpc.Directory.register0
      dir
      Services.P2P.Gossipsub.get_slot_indexes_peers
      (fun q () ->
        Lwt.return_ok
          (Gs_introspection.get_slot_indexes_peers
             ~subscribed:(not q#all)
             gs_worker))
  in
  let dir =
    Tezos_rpc.Directory.register0
      dir
      Services.P2P.Gossipsub.get_connections
      (fun () () ->
        Lwt.return_ok
          (Gs_introspection.get_connections
             ~ignore_bootstrap_topics:true
             gs_worker))
  in
  let dir =
    Tezos_rpc.Directory.register0
      dir
      Services.P2P.Gossipsub.get_reconnection_delays
      (fun () () ->
        Lwt.return_ok (Gs_introspection.get_reconnection_delays gs_worker))
  in
  let dir =
    Tezos_rpc.Directory.register0
      dir
      Services.P2P.Gossipsub.get_scores
      (fun () () -> Lwt.return_ok (Gs_introspection.get_scores gs_worker))
  in
  let dir =
    Tezos_rpc.Directory.register0
      dir
      Services.P2P.Gossipsub.get_backoffs
      (fun () () -> Lwt.return_ok (Gs_introspection.get_backoffs gs_worker))
  in
  let dir =
    Tezos_rpc.Directory.register0
      dir
      Services.P2P.Gossipsub.get_message_cache
      (fun () () ->
        Lwt.return_ok (Gs_introspection.get_message_cache gs_worker))
  in
  Tezos_rpc.Directory.gen_register1
    dir
    Services.monitor_attestable_slots
    (monitor_attestable_slots_handler attestable_input attestable_state)

(* Split a ["host:port"] address into its host and port parts. *)
let parse_addr addr =
  let invalid () = invalid_arg (Format.sprintf "invalid RPC address %S" addr) in
  match String.rindex_opt addr ':' with
  | Some i -> (
      let host = String.sub addr 0 i in
      match
        int_of_string_opt (String.sub addr (i + 1) (String.length addr - i - 1))
      with
      | Some port -> (host, port)
      | None -> invalid ())
  | None -> invalid ()

let start (config : Configuration.t) ~parameters ~cryptobox ~published ~store
    ~payload_store ~transport_layer ~gs_worker ~attestable_input
    ~attestable_state ~cell_store cache =
  let open Lwt_result_syntax in
  let host, port = parse_addr config.rpc_addr in
  let dir =
    directory
      ~profile:config.profile
      ~parameters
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
  let server =
    RPC_server.init_server
      dir
      ~acl:RPC_server.Acl.allow_all
      ~media_types:Media_type.all_media_types
  in
  let*! () =
    Lwt.catch
      (fun () ->
        RPC_server.launch
          ~host
          server
          ~callback:(RPC_server.resto_callback server)
          (`TCP (`Port port)))
      (fun exn ->
        Format.kasprintf
          Stdlib.failwith
          "ZODA DAL node RPC server failed to start on %s: %s"
          config.rpc_addr
          (Printexc.to_string exn))
  in
  return server

let shutdown = RPC_server.shutdown
