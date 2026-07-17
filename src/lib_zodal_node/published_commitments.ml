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

(* Drop every bundle published strictly below [below_level]: once a slot's
   attestation window has closed, its lines are no longer disseminated or
   verified and the transient bundle is dead weight.

   Exception — [keep]: a bundle for which [keep bundle] holds is retained past the
   floor. The producer passes [keep = "this node still holds the slot's prover
   handle in its Slot_cache"] so a slot it {e produced} keeps its
   [(level, index) -> bundle] mapping for as long as it can serve the slot's
   pages/proofs (i.e. indefinitely). Without this, the page-proof serving path
   ([Rpc_server.get_slot_page_proof_handler]) — which resolves the commitment
   through this map — stops finding a produced slot ~[attestation_lag] levels after
   publication, long before a DAL-page {e refutation game} (step 15) reaches back
   for its proof. This is the ZODA counterpart of the KZG node's
   [operator_slot_storage_period] (the refutation-window retention an operator
   keeps its attested slots for); see the retention note in {!Window}. *)
let gc ?(keep = fun _ -> false) t ~below_level =
  Stdlib.Hashtbl.filter_map_inplace
    (fun (level, _slot_index) bundle ->
      if Int32.compare level below_level < 0 && not (keep bundle) then None
      else Some bundle)
    t
