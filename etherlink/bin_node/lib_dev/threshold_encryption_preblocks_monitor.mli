(*****************************************************************************)
(*                                                                           *)
(* SPDX-License-Identifier: MIT                                              *)
(* Copyright (c) 2024 TriliTech <contact@trili.tech>                         *)
(*                                                                           *)
(*****************************************************************************)

(** Module for monitoring preblocks produced by the Dsn node sequencer sidecar.
    Exactly one instance of [Threshold_encryption_preblocks_monitor.t] is
    created and used by the EVM node, when running in
    `threshold encryption sequencer` mode.
    The instance of [Threshold_encryption_preblocks_monitor.t] connects to the
    monitor endpoint where the Dsn node sequencer sidecar publishes preblocks.
    It also monitors notifications from the Evm node that a request to
    submit a proposal, handled by the [Threshold_encryption_proposals_handler],
    did not lead to a proposal being constructed and sent to the Dsn node,
    and therefore no preblock will be published by the latter. This
    ensures that there is a one-to-one mapping between proposal submission
    requests and items streamed by the
    [Threshold_encryption_preblocks_monitor], as long as the Dsn node sequencer
    sidecar is running. Because components that send requests to submit a
    proposal to the [Threshold_encryption_proposals_handler] (namely the
    [Threshold_encryption_sequencer] main loop and the `produceBlock` private
    RPC handler) always wait for an item to
    be delivered by the [Threshold_encryption_preblocks_monitor.t] instance,
    the one-to-one mapping property between proposal submission requests and
    items delivered to the [Threshold_encryption_preblocks_monitor.t]
    guarantees that these components will not wait indefinitely for a preblock.
    *)

type t

(** [init ~sidecar_endpoint ~time_between_blocks] initializes the threshold
    encryption preblocks monitor. *)
val init :
  timeout:float ->
  sidecar_endpoint:Uri.t ->
  time_between_blocks:Configuration.time_between_blocks ->
  t tzresult Lwt.t

(** [start t] starts the threshold encryption preblocks monitor. *)
val start : t -> unit tzresult Lwt.t

val shutdown : t -> unit Lwt.t
