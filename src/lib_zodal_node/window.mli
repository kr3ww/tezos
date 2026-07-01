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

(** [bundle_retention ~attestation_lag] is the number of levels of publication
    bundles the node retains for line verification — i.e. how long a line stays
    gossip-acceptable after publication before [Message_validation.validate]
    drops it as [`Outdated]. Sized to a slot's attestation window
    ([attestation_lag + attestation_slack]). *)
val bundle_retention : attestation_lag:int -> int32
