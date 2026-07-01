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

(* How many levels of publication bundles to retain for line verification. A
   bundle is only useful during its slot's attestation window, so retention is
   sized to it ([attestation_lag + attestation_slack]). A line or proof-vec for a
   slot older than this can no longer be attested, so [Message_validation.validate]
   drops it ([`Outdated]) rather than keeping it for retry. *)
let bundle_retention ~attestation_lag =
  Int32.of_int (attestation_lag + attestation_slack)
