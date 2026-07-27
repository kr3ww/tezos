(*****************************************************************************)
(*                                                                           *)
(* SPDX-License-Identifier: MIT                                              *)
(* SPDX-FileCopyrightText: 2026 Nomadic Labs <contact@nomadic-labs.com>      *)
(*                                                                           *)
(*****************************************************************************)

(* Dissemination/safety slack added to [attestation_lag] when sizing every
   retention window below. A slot's lines arrive a few levels {e after} its
   publication finalizes, and its verdict must stay available across the whole
   [1..attestation_lag] dynamic-lag attestation range, so each window is
   [attestation_lag + attestation_slack] — never a hardcoded level count. The KZG
   node sizes its equivalent windows the same way ([attestation_lag + 2], see
   [src/lib_dal_node/attestable_slots_watcher_table.ml] and
   [Attestable_slots.get_backfill_payload]). *)
let attestation_slack = 2

(* How many finalized levels back the node keeps a published slot's attestability
   verdict (and its committee assignment) cached, for the backfill served to a
   freshly-subscribing [monitor/attestable_slots] client. The verdict itself is
   computed event-driven, on each data arrival; this only bounds the
   backfill/cache retention. Also used as the cross-cycle subscription band
   [±(attestation_lag + attestation_slack)] (see [Daemon.track_layer1]'s
   [reconcile_subscription]). *)
let attestable_window ~attestation_lag = attestation_lag + attestation_slack

(* Gossip-freshness slack (in levels), independent of [attestation_slack]. A line
   or proof-vec stays gossip-acceptable for [attestation_lag + validation_slack]
   levels after its publication finalizes; older messages are dropped by
   [Message_validation.validate] as [`Outdated]. Mirrors the KZG node's
   [Constants.validation_slack] (= 4, see [src/lib_dal_node/constants.ml]), which
   governs exactly the same "too old for gossip" decision. Kept deliberately
   {e separate and much smaller} than [line_retention] below — see the note
   there. *)
let validation_slack = 4

(* On-disk line-store retention, in levels — the {e pruning} slack, deliberately
   decoupled from and far larger than [validation_slack] above. A line the gossip
   layer still accepts sits within [attestation_lag + validation_slack] of the
   head; the line store is only pruned below [head - line_retention]. Because
   [line_retention] dwarfs that acceptance window, a line that is (or was recently)
   valid can never fall inside the prune range, so on-disk pruning never races a
   concurrent write of a still-live line — the [rmdir]-vs-[save] hazard this
   decoupling closes.

   Sized to the KZG node's flat [Constants.shard_retention_period_in_levels]
   (= 150, see [src/lib_dal_node/constants.ml]): the KZG node keeps received shards
   ~150 levels for the same reason (serving / reconstruction / refutation) despite
   only needing them briefly for attestation. Named divergence from the
   "[attestation_lag + slack], never a hardcoded level count" rule above: this is a
   long-term {e data-retention} window, not an attestation window, so — like KZG —
   it is a flat constant, clamped below to never drop under [publication_bundle_retention].

   Profile-independent (like the KZG node's shards): lines are the short-lived
   reconstruction/amplification source, not the durable serving source. The
   profile-dependent, refutation-window retention — the counterpart of the KZG
   node's operator [operator_slot_storage_period] — lives in
   {!attested_data_retention} below and applies to the durable slot payloads and
   skip-list cells, which an operator reconstructs/re-encodes from long after the
   lines are gone. *)
let line_retention_period = 150

(* How many levels of publication bundles to retain for line verification. A
   publication bundle is only useful while its slot's lines are still gossip-acceptable, so
   retention is sized to that window ([attestation_lag + validation_slack]); a
   line or proof-vec for a slot older than this can no longer be verified (its
   publication bundle is gone), so [Message_validation.validate] drops it ([`Outdated])
   rather than keeping it for retry. *)
let publication_bundle_retention ~attestation_lag =
  Int32.of_int (attestation_lag + validation_slack)

(* How many levels of a slot's lines the on-disk store retains before pruning
   (see [line_retention_period]). Clamped to at least [publication_bundle_retention] so a
   slot's lines are never pruned while its verification publication bundle is still kept. *)
let line_retention ~attestation_lag =
  Int32.of_int (max (attestation_lag + validation_slack) line_retention_period)

(* How many finalized levels of {e refutation-serving} data the node keeps: the
   confirmed-slots skip-list cells (layer (b), {!Skip_list_cell_store}) and the
   decoded slot payloads (layer (a), {!Slot_payload_store}) — both are only needed
   to defend a DAL-page refutation (steps 14-15), which reaches back across the
   confirmed history up to a full challenge window after publication. So the
   retention is {e profile-dependent}, mirroring the KZG node's
   [get_attested_data_default_store_period] ([src/lib_dal_node/profile_manager.ml]):

   - an {b operator} (a node that must defend a rollup) keeps them for the whole
     refutation window with slack — [2 * refutation_game_period]
     ([challenge_window + commitment_period + dal_attested_slots_validity_lag],
     learned from L1 at startup, {!L1_tracker.dal_constants.refutation_game_period});
   - every other profile (observer, attester, bootstrap — which does not defend a
     game) keeps only the flat [line_retention_period] (KZG shard parity), also the
     fallback when the smart-rollup constants were unreadable
     ([refutation_game_period = None]).

   Clamped to at least the attestation window so it never drops below where data is
   still gossip-live. *)
let attested_data_retention ~attestation_lag ~has_operator
    ~refutation_game_period =
  let levels =
    match (has_operator, refutation_game_period) with
    | true, Some period -> max (2 * period) (attestation_lag + validation_slack)
    | true, None | false, _ -> line_retention_period
  in
  Int32.of_int levels

(* How many finalized levels a produced (or reconstructed) slot's prover handle is
   kept in the in-memory {!Slot_cache} (steps 14-15). Unlike the durable stores
   above, this is a {e hot cache}: the encoded square is large (~4x the data), so
   it is kept only for the dissemination/attestation window ([publication_bundle_retention]),
   when a freshly produced slot is actively served to consuming rollups. Serving it
   later (e.g. during a refutation) falls back to re-encoding from the compact
   on-disk {!Slot_payload_store} ({!Rpc_server.resolve_entry}), so the RAM cost is
   bounded to the hot set — not the whole refutation window, which would keep one
   square per produced slot resident for weeks. *)
let slot_cache_retention ~attestation_lag =
  publication_bundle_retention ~attestation_lag
