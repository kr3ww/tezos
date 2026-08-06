(*****************************************************************************)
(*                                                                           *)
(* SPDX-License-Identifier: MIT                                              *)
(* SPDX-FileCopyrightText: 2026 Nomadic Labs <contact@nomadic-labs.com>      *)
(*                                                                           *)
(*****************************************************************************)

(** RPC server of the post-quantum (ZODA) DAL node.

    It serves [POST /slots] (the on-demand counterpart of the
    [--publish-slots-regularly] producer: ZODA-encode a posted slot, cache it
    for dissemination, and return the publication commitment to publish on L1)
    and the streaming [GET /profiles/<pkh>/monitor/attestable_slots] of Seam 1
    ([dal-pq-notes/attestation-interface.md]). *)

(** [start config ~parameters ~attestable_input cache] launches the RPC server
    on [config.rpc_addr].

    [POST /slots] ZODA-encodes a posted slot with [parameters], adds it to
    [cache] (so its proof vectors are disseminated once the publication is seen
    on L1), and returns the hexadecimal of its publication bundle —
    ready to pass to [octez-client publish dal commitment].

    [GET /levels/<level>/slots/<index>/pages] serves a published slot as its
    ordered raw pages (opened via [cryptobox]), so a rollup can consume its data
    (ZODA step 14). The [(level, index)] coordinates are resolved to the slot's
    commitment through [published] (the node's [(level, index) -> publication bundle] map).
    The prover handle is resolved by a three-tier fallback (see
    {!Rpc_server.resolve_entry}): the RAM [cache] (hot); else re-encoded from the
    decoded payload in [payload_store] (kept for the refutation window, steps
    14-15); else reconstructed from the lines in [store] (Gap 2) — so a
    non-producer operator can serve too, and a producer can serve long after its
    hot handle has aged out.

    [GET /profiles/<pkh>/monitor/attestable_slots] first replays the node's
    current per-slot verdicts from [attestable_state] (a backfill, so a
    short-lived subscriber such as a one-shot [octez-client bake] sees them at
    once), then streams the live {!Tezos_zodal_node_services.Types.Attestable_event.t}
    values broadcast on [attestable_input] (both fed by {!Daemon.track_layer1});
    each subscriber gets its own stream.

    Verdicts are tagged with a [pkh option]: [None] is node-global (legacy
    full-subscription mode) and streamed to every subscriber; [Some served] is
    for the served delegate [served] (step 9-c) and streamed only to that
    delegate's [pkh].

    [GET /plugin/<proto>/commitments_history/hash/<hash>] serves a DAL
    confirmed-slots skip-list cell by its [Pointer_hash] from [cell_store] (the
    cells tracked from L1 by {!Daemon.track_layer1}), so a smart-rollup node can
    walk the skip list while producing a DAL-page refutation proof (step 15, Gap
    1a). The cell is served as opaque JSON, exactly as L1 produced it.

    [GET /p2p/gossipsub/*] serves gossipsub-worker introspection (mesh, topics,
    fanout, connections, scores, backoffs, ...) read from [gs_worker] — faithful
    siblings of the KZG node's [P2P.Gossipsub] RPCs, minus the KZG [pkhs/peers]
    RPC (a ZODA topic carries no delegate pkh; see
    {!Tezos_zodal_node_services.Services.P2P.Gossipsub}). *)
val start :
  Configuration.t ->
  parameters:Tezos_crypto_zodal.Cryptobox.parameters ->
  cryptobox:Tezos_crypto_zodal.Cryptobox.t ->
  published:Published_commitments.t ->
  store:Store.t ->
  payload_store:Slot_payload_store.t ->
  transport_layer:Gossipsub.Transport_layer.t ->
  gs_worker:Gossipsub.Worker.t ->
  attestable_input:
    (Signature.Public_key_hash.t option * Types.Attestable_event.t)
    Lwt_watcher.input ->
  attestable_state:
    ( Signature.Public_key_hash.t option * int32 * int,
      Types.Attestable_event.t )
    Stdlib.Hashtbl.t ->
  cell_store:Skip_list_cell_store.t ->
  Slot_cache.t ->
  Tezos_rpc_http_server.RPC_server.server tzresult Lwt.t

(** [shutdown server] stops the RPC server. *)
val shutdown : Tezos_rpc_http_server.RPC_server.server -> unit Lwt.t
