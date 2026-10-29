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

(** [publication_bundle_retention ~attestation_lag] is the number of levels of publication
    bundles the node retains for line verification — i.e. how long a line stays
    gossip-acceptable after publication before [Message_validation.validate]
    drops it as [`Outdated]. Sized to [attestation_lag + validation_slack]. *)
val publication_bundle_retention : attestation_lag:int -> int32

(** [line_retention ~attestation_lag] is how many levels of a slot's lines the
    on-disk store keeps before pruning them. This is the {e pruning} slack, and
    it is decoupled from and far larger than {!publication_bundle_retention}: pruning below
    [head - line_retention] can therefore never target a line the gossip layer
    still accepts, so it never races a concurrent line write. Sized to the KZG
    node's flat [Constants.shard_retention_period_in_levels] (150), clamped to at
    least [publication_bundle_retention]. *)
val line_retention : attestation_lag:int -> int32

(** [attested_data_retention ~attestation_lag ~has_operator
    ~refutation_game_period] is how many finalized levels of {e refutation-serving}
    data — the confirmed-slots skip-list cells ({!Skip_list_cell_store}) and the
    decoded slot payloads ({!Slot_payload_store}) — the node keeps (steps 14-15).
    Both are only needed to defend a DAL-page refutation, so the retention is
    profile-dependent, mirroring the KZG node's
    [get_attested_data_default_store_period]: an operator keeps them for the whole
    refutation window with slack ([2 * refutation_game_period]); every other
    profile keeps only the flat [line_retention_period] (also the fallback when
    [refutation_game_period] is [None]). Clamped to at least the attestation
    window. *)
val attested_data_retention :
  attestation_lag:int ->
  has_operator:bool ->
  refutation_game_period:int option ->
  int32

(** [slot_cache_retention ~attestation_lag] is how many finalized levels a
    produced (or reconstructed) slot's prover handle is kept in the in-memory
    {!Slot_cache} before {!Slot_cache.gc} evicts it (steps 14-15, Gap 4). This is a
    {e hot cache} (the encoded square is ~4× the data), so it is sized to the
    dissemination/attestation window ({!publication_bundle_retention}) — when a fresh slot is
    actively served to consuming rollups — {e not} the refutation window. Serving
    a slot later re-encodes it from the compact on-disk {!Slot_payload_store}
    ({!Rpc_server.resolve_entry}), so RAM stays bounded to the hot set rather than
    holding one square per produced slot for weeks. *)
val slot_cache_retention : attestation_lag:int -> int32
