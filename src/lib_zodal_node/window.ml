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
   it is a flat constant, clamped below to never drop under [bundle_retention].

   TODO (ZODA PoC steps 13 and 14-15): make this profile-dependent. Every profile
   currently retains for the same [line_retention]. The KZG node keeps an
   operator's attested slots longer still (see [operator_slot_storage_period] in
   [src/lib_dal_node/node_context.ml], the refutation window). Once
   amplification/reconstruction (step 13) and page proofs / refutation (steps
   14-15) land, observer and operator profiles will need a longer floor than an
   attester. *)
let shard_retention_period = 150

(* How many levels of publication bundles to retain for line verification. A
   bundle is only useful while its slot's lines are still gossip-acceptable, so
   retention is sized to that window ([attestation_lag + validation_slack]); a
   line or proof-vec for a slot older than this can no longer be verified (its
   bundle is gone), so [Message_validation.validate] drops it ([`Outdated])
   rather than keeping it for retry. *)
let bundle_retention ~attestation_lag =
  Int32.of_int (attestation_lag + validation_slack)

(* How many levels of a slot's lines the on-disk store retains before pruning
   (see [shard_retention_period]). Clamped to at least [bundle_retention] so a
   slot's lines are never pruned while its verification bundle is still kept. *)
let line_retention ~attestation_lag =
  Int32.of_int (max (attestation_lag + validation_slack) shard_retention_period)

(* How many finalized levels of DAL skip-list cells the node keeps in memory for
   serving the rollup's DAL-page refutation walk (step 15, Gap 1a — see
   [dal-pq-notes/step-15-refutation-game.md]). A refutation game may open long
   after a slot was confirmed, and its proof walk reaches back across the confirmed
   history, so cells must outlive attestation: sized like [line_retention] (the KZG
   node keeps received shards ~150 levels for the same serving/reconstruction/
   refutation reason).

   PoC limit (booked, zoda-agents §2): a rollup [challenge_window] longer than this
   would age out cells the honest node's walk still needs. The retention is a flat
   data-retention window, not an attestation window — hence the deliberate reuse of
   the [shard_retention_period] magnitude rather than an [attestation_lag]-derived
   size. *)
let skip_list_cell_retention ~attestation_lag =
  Int32.of_int (max (attestation_lag + validation_slack) shard_retention_period)

(* How many finalized levels a produced (or reconstructed) slot's prover handle is
   kept in the in-memory {!Slot_cache} (steps 14-15, Gap 4 — see
   [dal-pq-notes/step-15-refutation-game.md]). The handle serves the slot's pages
   and page proofs; a refutation game reaches back across the confirmed history, so
   like [skip_list_cell_retention] it must outlive attestation. Sized the same
   ([line_retention] magnitude, ~150), so the handle is available for exactly as
   long as the lines that could otherwise reconstruct it (step 13 / Gap 2) — past
   this floor both are gone and the slot is out of the serving window.

   Without this the cache grew one square per produced slot for the node's whole
   lifetime (the Gap-4 leak). PoC limit (booked, zoda-agents §2): a rollup
   [challenge_window] longer than this would age out a handle the honest operator
   still needs to defend a page; a tighter bound (small hot cache + reconstruct
   older slots from the on-disk line store, now that Gap 2 is wired) is a possible
   follow-up. *)
let slot_cache_retention ~attestation_lag =
  Int32.of_int (max (attestation_lag + validation_slack) shard_retention_period)
