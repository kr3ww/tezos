(*****************************************************************************)
(*                                                                           *)
(* SPDX-License-Identifier: MIT                                              *)
(* SPDX-FileCopyrightText: 2026 Nomadic Labs <contact@nomadic-labs.com>      *)
(*                                                                           *)
(*****************************************************************************)

open Tezos_rpc_http
open Tezos_rpc_http_server
module Cryptobox = Tezos_crypto_zodal.Cryptobox

(* Single-character query argument, used for the [padding] byte. *)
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

(* [POST /slots] — ZODA-encode a posted slot, cache it for dissemination, and
   return the hexadecimal of its on-chain publication-commitment bundle, ready
   to hand to [octez-client publish dal commitment]. The on-demand counterpart
   of the [--publish-slots-regularly] producer and of the offline
   [compute-publication-commitment] tool; mirrors the KZG node's [POST /slots].
   Unlike there, [slot_index] is not routing-only — it keys the cached entry, so
   the node disseminates the slot's proof vectors on that index once it sees the
   matching publication on L1. *)
let post_slot_service =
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

(* [GET /levels/<level>/slots/<index>/pages] — serve a produced slot as its
   ordered list of raw [page_size]-byte pages, so a rollup can consume its data
   (ZODA step 14). Each page is opened from the cached prover [encoding] via
   {!Cryptobox.open_page}, which returns exactly the raw slot bytes
   [slot.[i*page_size .. +page_size)] (the page↔cell packing is internal to the
   crypto lib, made lossless by the [page_size*8 = cells_per_page*30] alignment).

   The RPC is keyed by [(published_level, slot_index)] — the coordinates a rollup
   reveals against — so we honour [slot_level]: we resolve it to the slot's
   commitment through {!Published_commitments} (the node's authoritative
   [(level, index) -> bundle] map, filled from L1 by {!Daemon.track_layer1}) and
   then fetch the cached prover handle by that commitment. This disambiguates a
   producer holding several slots at the same index across the attestation
   window; the KZG node's [get_slot_pages] is keyed the same way.

   {b Divergence from the KZG node} (zoda-agents §1): the KZG node reconstructs
   the slot from stored shards via [get_slot_content ~reconstruct_if_missing];
   here we serve directly from the producer's in-memory {!Slot_cache} handle
   (design/implementation-plan Phase 7 "page serving uses [open_page]"). So only
   the node that {e produced} the slot serves its pages — sufficient for a rollup
   consuming a locally-produced slot; reconstruct-from-lines serving (for a node
   that only received lines) is left to the amplification/repair work. *)
let get_slot_pages_handler cryptobox published cache slot_level slot_index () ()
    =
  let open Lwt_result_syntax in
  match Published_commitments.find published ~level:slot_level ~slot_index with
  | None ->
      failwith
        "ZODA DAL node has seen no slot published at level %ld, index %d"
        slot_level
        slot_index
  | Some pc -> (
      match Slot_cache.find cache pc.Cryptobox.commitment with
      | None ->
          (* Published on L1 but not in the producer cache: this node did not
             produce the slot, so it holds no prover handle to open its pages. *)
          failwith
            "ZODA DAL node did not produce the slot published at level %ld, \
             index %d, so it cannot serve its pages"
            slot_level
            slot_index
      | Some (entry : Slot_cache.entry) ->
          let pages_per_slot = Cryptobox.pages_per_slot cryptobox in
          let rec loop i acc =
            if i < 0 then return acc
            else
              match Cryptobox.open_page entry.encoding ~page_index:i with
              | Ok (page, _proof) -> loop (i - 1) (page :: acc)
              | Error `Page_index_out_of_range ->
                  failwith "open_page: index %d out of range" i
          in
          loop (pages_per_slot - 1) [])

let directory ~profile ~parameters ~cryptobox ~published ~attestable_input
    ~attestable_state cache =
  let dir =
    Tezos_rpc.Directory.register0
      Tezos_rpc.Directory.empty
      post_slot_service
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
            let bundle =
              Data_encoding.Binary.to_bytes_exn
                Cryptobox.publication_commitment_encoding
                publication_commitment
              |> Hex.of_bytes |> Hex.show
            in
            return bundle)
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
      (get_slot_pages_handler cryptobox published cache)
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

let start (config : Configuration.t) ~parameters ~cryptobox ~published
    ~attestable_input ~attestable_state cache =
  let open Lwt_result_syntax in
  let host, port = parse_addr config.rpc_addr in
  let dir =
    directory
      ~profile:config.profile
      ~parameters
      ~cryptobox
      ~published
      ~attestable_input
      ~attestable_state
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
