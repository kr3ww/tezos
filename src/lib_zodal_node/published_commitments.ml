(*****************************************************************************)
(*                                                                           *)
(* SPDX-License-Identifier: MIT                                              *)
(* SPDX-FileCopyrightText: 2026 Nomadic Labs <contact@nomadic-labs.com>      *)
(*                                                                           *)
(*****************************************************************************)

module Cryptobox = Tezos_crypto_zodal.Cryptobox

(* The full ZODA publication bundles ({!Cryptobox.publication_commitment}) seen
   published on L1, kept so the gossip validation hook (step 8) can check
   received lines against [col_root]/[proof_digest]. Those two are transient:
   they live only in the [dal_publish_commitment] operation during the
   attestation window, not in durable storage (see
   {!L1_tracker.get_published_commitments}). Keyed by the slot's published level
   and index — the same coordinates a line's gossip [message_id] carries. Stale
   entries are dropped by {!gc} once their attestation window has passed. *)
type t = (int32 * int, Cryptobox.publication_commitment) Stdlib.Hashtbl.t

let create () : t = Stdlib.Hashtbl.create 16

let add t ~level ~slot_index publication_commitment =
  Stdlib.Hashtbl.replace t (level, slot_index) publication_commitment

let find t ~level ~slot_index = Stdlib.Hashtbl.find_opt t (level, slot_index)

(* Drop every publication bundle published strictly below [below_level]. The
   caller ({!Daemon.track_layer1}) sets the floor to the refutation-serving window
   ({!Window.attested_data_retention}), {e not} the shorter gossip window: the
   page-serving RPC resolves [(level, index) -> commitment] through this map
   ([Rpc_server.resolve_entry]), so a publication bundle must live as long as its slot's
   pages/proofs are served — across the whole refutation window for an operator.
   (Earlier this was tied to the {!Slot_cache} via a [keep] predicate; the cache is
   now a short hot cache, so the publication bundles are retained by level instead — see the
   retention note in {!Window}.) *)
let gc t ~below_level =
  Stdlib.Hashtbl.filter_map_inplace
    (fun (level, _slot_index) publication_bundle ->
      if Int32.compare level below_level < 0 then None
      else Some publication_bundle)
    t
