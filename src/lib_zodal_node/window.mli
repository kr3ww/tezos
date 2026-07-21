(*****************************************************************************)
(*                                                                           *)
(* SPDX-License-Identifier: MIT                                              *)
(* SPDX-FileCopyrightText: 2026 Nomadic Labs <contact@nomadic-labs.com>      *)
(*                                                                           *)
(*****************************************************************************)

(** Level-window sizing for the ZODA DAL node, all derived from the protocol's
    [attestation_lag]. Kept in a leaf module with no gossipsub / data-plane
    dependency so a test (e.g. [test/test_message_validation.ml]) can assert
    against the very values the daemon uses, without linking the node's gossip
    stack (and its event/encoding registrations) into the test binary. *)

(** Dissemination/safety slack added to [attestation_lag] when sizing the
    retention windows below: a slot's lines arrive a few levels after its
    publication finalizes, and its verdict must stay available across the whole
    [1..attestation_lag] dynamic-lag range. *)
val attestation_slack : int

(** [attestable_window ~attestation_lag] is how many finalized levels back the
    node keeps a published slot's attestability verdict (and committee
    assignment) cached for backfill, and the half-width of the cross-cycle
    line-topic subscription band. *)
val attestable_window : attestation_lag:int -> int

(** Gossip-freshness slack, independent of {!attestation_slack}: a line stays
    gossip-acceptable for [attestation_lag + validation_slack] levels after
    publication before [Message_validation.validate] drops it as [`Outdated].
    Mirrors the KZG node's [Constants.validation_slack]. Kept deliberately
    separate from — and much smaller than — the on-disk {!line_retention}. *)
val validation_slack : int

(** [bundle_retention ~attestation_lag] is the number of levels of publication
    bundles the node retains for line verification — i.e. how long a line stays
    gossip-acceptable after publication before [Message_validation.validate]
    drops it as [`Outdated]. Sized to [attestation_lag + validation_slack]. *)
val bundle_retention : attestation_lag:int -> int32

(** [line_retention ~attestation_lag] is how many levels of a slot's lines the
    on-disk store keeps before pruning them. This is the {e pruning} slack, and
    it is decoupled from and far larger than {!bundle_retention}: pruning below
    [head - line_retention] can therefore never target a line the gossip layer
    still accepts, so it never races a concurrent line write. Sized to the KZG
    node's flat [Constants.shard_retention_period_in_levels] (150), clamped to at
    least [bundle_retention]. *)
val line_retention : attestation_lag:int -> int32

(** [skip_list_cell_retention ~attestation_lag] is how many finalized levels of
    DAL skip-list cells the node keeps in memory for serving the rollup's
    DAL-page refutation walk (step 15, Gap 1a). Sized like {!line_retention}
    (flat data-retention window ≈ 150 levels): a refutation game may open long
    after a slot was confirmed, and its proof walk reaches back across the
    confirmed history, so cells must outlive attestation. Booked PoC limit: a
    rollup [challenge_window] longer than this ages out cells the walk still
    needs. *)
val skip_list_cell_retention : attestation_lag:int -> int32

(** [slot_cache_retention ~attestation_lag] is how many finalized levels a
    produced (or reconstructed) slot's prover handle is kept in the in-memory
    {!Slot_cache} before {!Slot_cache.gc} evicts it (steps 14-15, Gap 4). Sized
    like {!skip_list_cell_retention} / {!line_retention} (≈ 150 levels), so the
    handle outlives attestation and is available for the same window as the lines
    that could otherwise reconstruct it; past this floor both are gone and the
    slot is out of the serving window. Bounds the cache, which previously grew one
    square per produced slot for the node's whole lifetime. *)
val slot_cache_retention : attestation_lag:int -> int32
