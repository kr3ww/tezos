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
