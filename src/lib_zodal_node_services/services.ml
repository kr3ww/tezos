(*****************************************************************************)
(*                                                                           *)
(* SPDX-License-Identifier: MIT                                              *)
(* SPDX-FileCopyrightText: 2026 Nomadic Labs <contact@nomadic-labs.com>      *)
(*                                                                           *)
(*****************************************************************************)

(** RPC services served by the post-quantum (ZODA) DAL node. *)

module Cryptobox = Tezos_crypto_zodal.Cryptobox

(** [monitor_attestable_slots] is the streaming
    [GET /profiles/<pkh>/monitor/attestable_slots] of Seam 1
    ([dal-pq-notes/attestation-interface.md]): the node streams a
    {!Types.Attestable_event.t} per published slot, reporting which ZODA
    dimensions it can vouch for, for the delegate [pkh].

    The ZODA counterpart of the KZG node's same-named service (see
    [src/lib_dal_node_services/services.ml]). The deprecated per-level pull form
    [GET /profiles/<pkh>/attested_levels/<l>/attestable_slots] is not provided —
    only the streaming monitor, which is what the baker consumes
    ([proto_alpha/lib_delegate/node_rpc.ml]). *)
let monitor_attestable_slots :
    ( [`GET],
      unit,
      unit * Signature.public_key_hash,
      unit,
      unit,
      Types.Attestable_event.t )
    Tezos_rpc.Service.service =
  Tezos_rpc.Service.get_service
    ~description:
      "Stream, per published slot, the ZODA dimensions ({row; col}) this node \
       can vouch for, for the given public key hash."
    ~query:Tezos_rpc.Query.empty
    ~output:Types.Attestable_event.encoding
    Tezos_rpc.Path.(
      open_root / "profiles" /: Signature.Public_key_hash.rpc_arg / "monitor"
      / "attestable_slots")

(** Baker-bootstrap RPCs (HLP step 10, Track C). These mirror the KZG node's
    [health]/[get_profiles]/[patch_profiles] (same paths and wire shapes, see
    [src/lib_dal_node_services/services.ml]) so the alpha baker bootstraps
    against the ZODA node without the ZODA stack depending on the KZG services
    library. The ZODA node serves them trivially until step 9-c. *)

let health :
    ([`GET], unit, unit, unit, unit, Types.Health.t) Tezos_rpc.Service.service =
  Tezos_rpc.Service.get_service
    ~description:"Report the health of the ZODA DAL node."
    ~query:Tezos_rpc.Query.empty
    ~output:Types.Health.encoding
    Tezos_rpc.Path.(open_root / "health")

let get_profiles :
    ([`GET], unit, unit, unit, unit, Types.profile) Tezos_rpc.Service.service =
  Tezos_rpc.Service.get_service
    ~description:"Return the profile tracked by the ZODA DAL node."
    ~query:Tezos_rpc.Query.empty
    ~output:Types.profile_encoding
    Tezos_rpc.Path.(open_root / "profiles")

let patch_profiles :
    ( [`PATCH],
      unit,
      unit,
      unit,
      Controller_profiles.t,
      unit )
    Tezos_rpc.Service.service =
  Tezos_rpc.Service.patch_service
    ~description:
      "Register profiles with the ZODA DAL node. Ignored until step 9-c (the \
       node serves attestability node-globally)."
    ~query:Tezos_rpc.Query.empty
    ~input:Controller_profiles.encoding
    ~output:Data_encoding.unit
    Tezos_rpc.Path.(open_root / "profiles")

(** [get_slot_pages] serves a published slot as its ordered list of raw pages
    (each [page_size] bytes, page [i] being [slot.[i*page_size .. +page_size)]),
    so a rollup can consume the slot's data (ZODA step 14). The {b path and wire
    encoding are identical to the KZG node's [get_slot_pages]}
    ([src/lib_dal_node_services/services.ml]) — [GET
    /levels/<level>/slots/<index>/pages] returning a [bytes list] — so the smart
    rollup node's existing (crypto-agnostic) [Dal_node_client.get_slot_pages]
    reaches the ZODA node unchanged. *)
let get_slot_pages :
    ( [`GET],
      unit,
      (unit * int32) * int,
      unit,
      unit,
      bytes list )
    Tezos_rpc.Service.service =
  Tezos_rpc.Service.get_service
    ~description:"Fetch a published slot as its ordered list of raw pages."
    ~query:Tezos_rpc.Query.empty
    ~output:(Data_encoding.list Data_encoding.bytes)
    Tezos_rpc.Path.(
      open_root / "levels" /: Tezos_rpc.Arg.int32 / "slots" /: Tezos_rpc.Arg.int
      / "pages")

(** [get_slot_page_proof] computes the ZODA page proof for page [page_index] of
    the slot published at [(level, index)] — the in-square Merkle path opening
    that page against the slot's [row_root], which a smart rollup reveals to
    defend an imported DAL page during a refutation game (ZODA step 14).
    Mirrors the KZG node's [get_slot_page_proof]
    ([src/lib_dal_node_services/services.ml]): same path shape [GET
    /levels/<level>/slots/<index>/pages/<page_index>/proof], but with the ZODA
    {!Cryptobox.page_proof} as output. Unlike the crypto-agnostic
    {!get_slot_pages}, the proof is ZODA-typed, so the smart rollup node needs a
    ZODA-typed client to call it (see
    [src/lib_zodal_node_client/dal_node_client.ml]). *)
let get_slot_page_proof :
    ( [`GET],
      unit,
      ((unit * int32) * int) * int,
      unit,
      unit,
      Cryptobox.page_proof )
    Tezos_rpc.Service.service =
  Tezos_rpc.Service.get_service
    ~description:"Compute the ZODA proof of a page of a given published slot."
    ~query:Tezos_rpc.Query.empty
    ~output:Cryptobox.page_proof_encoding
    Tezos_rpc.Path.(
      open_root / "levels" /: Tezos_rpc.Arg.int32 / "slots" /: Tezos_rpc.Arg.int
      / "pages" /: Tezos_rpc.Arg.int / "proof")

(* Single-character query argument, used for the [post_slot] [padding] byte. *)
let char_arg =
  Resto.Arg.make
    ~name:"char"
    ~destruct:(fun str ->
      if String.length str = 1 then Ok (String.get str 0)
      else Error "a single character is expected")
    ~construct:(fun c -> String.make 1 c)
    ()

let slot_query =
  let open Tezos_rpc.Query in
  query (fun padding slot_index ->
      object
        method padding = padding

        method slot_index = slot_index
      end)
  |+ field "padding" char_arg '\000' (fun obj -> obj#padding)
  |+ field "slot_index" Tezos_rpc.Arg.int 0 (fun obj -> obj#slot_index)
  |> seal

(** [post_slot] — [POST /slots] — ZODA-encode a posted slot, cache it for
    dissemination, and return the hexadecimal of its on-chain
    publication-commitment bundle (row-root, column-root, proof-vector digest),
    ready to hand to [octez-client publish dal commitment] {e or} to the
    smart-rollup-node's DAL injector (which forwards the bundle opaquely — ZODA
    rollup-node producer port, M4). Mirrors the KZG node's [POST /slots]; unlike
    there, [slot_index] is not routing-only — it keys the cached entry so the node
    disseminates the slot's proof vectors on that index once it sees the matching
    publication on L1. *)
let post_slot :
    ( [`POST],
      unit,
      unit,
      < padding : char ; slot_index : int >,
      string,
      string )
    Tezos_rpc.Service.service =
  Tezos_rpc.Service.post_service
    ~description:
      "ZODA-encode a slot, cache it, and return the hexadecimal of its \
       on-chain publication-commitment bundle (row-root, column-root, \
       proof-vector digest). Data shorter than the slot size is right-padded \
       with the [padding] query byte (default \\000). The slot is cached under \
       [slot_index] so its proof vectors are disseminated once the matching \
       publication is seen on L1."
    ~query:slot_query
      (* [Variable.string] keeps the request body to a single length prefix; see
         the KZG node's [post_slot]. *)
    ~input:Data_encoding.Variable.string
    ~output:Data_encoding.string
    Tezos_rpc.Path.(open_root / "slots")

(** [patch_peer] changes a peer's P2P permissions ([ban]/[trust]/[open]). The
    ZODA counterpart of the KZG node's [P2P.Peers.patch_peer] (same path and
    wire shape, see [src/lib_dal_node_services/services.ml]). Banning a peer
    disconnects it and blacklists it — used by the step-13 amplification test to
    withhold part of a slot's lines from an observer, so it must reconstruct the
    missing dimension and rebroadcast it. *)
let patch_peer :
    ( [`PATCH],
      unit,
      unit * P2p_peer.Id.t,
      unit,
      [`Ban | `Trust | `Open] option,
      Types.P2P.Peer.Info.t )
    Tezos_rpc.Service.service =
  Tezos_rpc.Service.patch_service
    ~description:
      "Change the permissions of a given peer. With `{acl: ban}`: blacklist \
       the peer and disconnect it. With `{acl: open}`: remove it from the \
       blacklist and whitelist. With `{acl: trust}`: trust it permanently. The \
       updated peer information is returned."
    ~query:Tezos_rpc.Query.empty
    ~input:
      Data_encoding.(
        obj1
          (opt
             "acl"
             (string_enum [("ban", `Ban); ("trust", `Trust); ("open", `Open)])))
    ~output:Data_encoding.(obj1 (req "info" Types.P2P.Peer.Info.encoding))
    Tezos_rpc.Path.(
      open_root / "p2p" / "peers" / "by-id" /: P2p_peer.Id.rpc_arg)

(* [all_query] toggles a subscription-scoped RPC ([topics/peers],
   [slot_indexes/peers]) between "topics this node is subscribed to" (default) and
   "all topics seen among connected peers" (with [?all=true]). Mirrors the KZG
   node's [all_query]. *)
let all_query =
  let open Tezos_rpc.Query in
  query (fun all ->
      object
        method all = all
      end)
  |+ flag "all" (fun t -> t#all)
  |> seal

(* The optional [slot_index] filter of [/p2p/gossipsub/mesh]. This is the KZG
   node's [topic_query] shorn of its [delegate] (pkh) field: a ZODA gossip topic
   carries no delegate public-key-hash (see the {!P2P.Gossipsub} note below), so
   only the [slot_index] filter survives. *)
let mesh_query =
  let open Tezos_rpc.Query in
  query (fun slot_index ->
      object
        method slot_index = slot_index
      end)
  |+ opt_field "slot_index" Tezos_rpc.Arg.int (fun obj -> obj#slot_index)
  |> seal

(** Gossipsub-worker introspection RPCs, under [/p2p/gossipsub]. Faithful
    siblings of the KZG DAL node's [P2P.Gossipsub] services
    ([src/lib_dal_node_services/services.ml]): same paths, methods and wire
    shapes, so the same tooling (dashboards, [octez-dal-node] RPC listings)
    reaches the ZODA node unchanged.

    {b Divergence from the KZG node} (zoda-agents §1): a ZODA gossip topic is
    [(slot_index, topic_nb)] with [topic_nb] a line ([Row]/[Col] of an index) or
    the per-slot proof vectors ({!Types.Topic}) — it carries {e no} delegate
    public-key-hash, unlike the KZG [(slot_index, pkh)] topic. Consequently:
    - the KZG [GET /p2p/gossipsub/pkhs/peers] RPC, which aggregates peers by a
      topic's pkh, has no ZODA analog and is {b not} ported;
    - [get_mesh] keeps only the [slot_index] query filter; the KZG [delegate]
      (pkh) filter is dropped. *)
module P2P = struct
  module Gossipsub = struct
    let topic_with_peers =
      Data_encoding.(
        obj2
          (req "topic" Types.Topic.encoding)
          (req "peers" (list Types.Peer.encoding)))

    let get_mesh :
        ( [`GET],
          unit,
          unit,
          < slot_index : Types.slot_index option >,
          unit,
          (Types.Topic.t * Types.Peer.t list) list )
        Tezos_rpc.Service.service =
      Tezos_rpc.Service.get_service
        ~description:
          "Get the mesh of the node. The RPC returns a list of topics, each \
           associated to the remote peers with which this node shares a full \
           connection (on that topic). The optional [slot_index] argument \
           restricts the output to topics of that slot index."
        ~query:mesh_query
        ~output:(Data_encoding.list topic_with_peers)
        Tezos_rpc.Path.(open_root / "p2p" / "gossipsub" / "mesh")

    let get_topics :
        ( [`GET],
          unit,
          unit,
          unit,
          unit,
          Types.Topic.t list )
        Tezos_rpc.Service.service =
      Tezos_rpc.Service.get_service
        ~description:"Get the topics this node is currently subscribed to."
        ~query:Tezos_rpc.Query.empty
        ~output:(Data_encoding.list Types.Topic.encoding)
        Tezos_rpc.Path.(open_root / "p2p" / "gossipsub" / "topics")

    let get_topics_peers :
        ( [`GET],
          unit,
          unit,
          < all : bool >,
          unit,
          (Types.Topic.t * Types.Peer.t list) list )
        Tezos_rpc.Service.service =
      Tezos_rpc.Service.get_service
        ~description:
          "When the 'all' flag is given, get an association list between each \
           topic subscribed to by the connected peers and the remote peers \
           subscribed to that topic. If the 'all' flag is not given, then \
           restrict the output to the topics this node is subscribed to."
        ~query:all_query
        ~output:Data_encoding.(list topic_with_peers)
        Tezos_rpc.Path.(open_root / "p2p" / "gossipsub" / "topics" / "peers")

    let get_fanout :
        ( [`GET],
          unit,
          unit,
          unit,
          unit,
          (Types.Topic.t * Types.Peer.t list * Types.Time.t) list )
        Tezos_rpc.Service.service =
      Tezos_rpc.Service.get_service
        ~description:
          "Returns the fanout peers per topic alongside the last publication \
           time on the topic."
        ~query:Tezos_rpc.Query.empty
        ~output:
          Data_encoding.(
            list
              (obj3
                 (req "topic" Types.Topic.encoding)
                 (req "peers" (list Types.Peer.encoding))
                 (req "last_publication_time" Types.Time.encoding)))
        Tezos_rpc.Path.(open_root / "p2p" / "gossipsub" / "fanout")

    let get_slot_indexes_peers :
        ( [`GET],
          unit,
          unit,
          < all : bool >,
          unit,
          (Types.slot_index * Types.Peer.t list) list )
        Tezos_rpc.Service.service =
      Tezos_rpc.Service.get_service
        ~description:
          "When the 'all' flag is given, get an association list between each \
           slot index part of a topic subscribed to by the connected peers and \
           the remote peers subscribed to such topics. If the 'all' flag is \
           not given, then restrict the output to the topics this node is \
           subscribed to."
        ~query:all_query
        ~output:
          Data_encoding.(
            list
              (obj2
                 (req "slot_index" uint8)
                 (req "peers" (list Types.Peer.encoding))))
        Tezos_rpc.Path.(
          open_root / "p2p" / "gossipsub" / "slot_indexes" / "peers")

    let get_connections :
        ( [`GET],
          unit,
          unit,
          unit,
          unit,
          (Types.Peer.t * Types.Gossipsub.connection) list )
        Tezos_rpc.Service.service =
      Tezos_rpc.Service.get_service
        ~description:"Get this node's currently active connections."
        ~query:Tezos_rpc.Query.empty
        ~output:
          Data_encoding.(
            list
              (obj2
                 (req "peer" Types.Peer.encoding)
                 (req "connection" Types.Gossipsub.connection_encoding)))
        Tezos_rpc.Path.(open_root / "p2p" / "gossipsub" / "connections")

    let get_reconnection_delays :
        ( [`GET],
          unit,
          unit,
          unit,
          unit,
          (Types.Point.t * Types.Span.t) list )
        Tezos_rpc.Service.service =
      Tezos_rpc.Service.get_service
        ~description:
          "For each unreachable point, retrieve the time remaining until the \
           next reconnection attempt."
        ~query:Tezos_rpc.Query.empty
        ~output:
          Data_encoding.(
            list
              (obj2
                 (req "point" Types.Point.encoding)
                 (req "delay" Types.Span.rpc_encoding)))
        Tezos_rpc.Path.(open_root / "p2p" / "gossipsub" / "reconnection_delays")

    let get_scores :
        ( [`GET],
          unit,
          unit,
          unit,
          unit,
          (Types.Peer.t * Types.Score.t) list )
        Tezos_rpc.Service.service =
      Tezos_rpc.Service.get_service
        ~description:"Get the scores of the peers with a known score."
        ~query:Tezos_rpc.Query.empty
        ~output:
          Data_encoding.(
            list
              (obj2
                 (req "peer" Types.Peer.encoding)
                 (req "score" Types.Score.encoding)))
        Tezos_rpc.Path.(open_root / "p2p" / "gossipsub" / "scores")

    let get_backoffs :
        ( [`GET],
          unit,
          unit,
          unit,
          unit,
          (Types.Topic.t * (Types.Peer.t * Types.Time.t) list) list )
        Tezos_rpc.Service.service =
      Tezos_rpc.Service.get_service
        ~description:"Get the backoffs of the peers with a backoff, per topic."
        ~query:Tezos_rpc.Query.empty
        ~output:
          Data_encoding.(
            list
              (obj2
                 (req "topic" Types.Topic.encoding)
                 (req
                    "backoffs"
                    (list
                       (obj2
                          (req "peer" Types.Peer.encoding)
                          (req "backoff" Types.Time.encoding))))))
        Tezos_rpc.Path.(open_root / "p2p" / "gossipsub" / "backoffs")

    let get_message_cache :
        ( [`GET],
          unit,
          unit,
          unit,
          unit,
          (int64 * (Types.Topic.t * int) list) list )
        Tezos_rpc.Service.service =
      Tezos_rpc.Service.get_service
        ~description:
          "Get the number of message ids in the message cache, grouped by \
           heartbeat tick and topic."
        ~query:Tezos_rpc.Query.empty
        ~output:
          Data_encoding.(
            list
              (obj2
                 (req "tick" int64)
                 (req
                    "per_topic_cache_size"
                    (list
                       (obj2
                          (req "topic" Types.Topic.encoding)
                          (req "num_ids" int31))))))
        Tezos_rpc.Path.(open_root / "p2p" / "gossipsub" / "message_cache")
  end
end
