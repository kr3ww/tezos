(*****************************************************************************)
(*                                                                           *)
(* SPDX-License-Identifier: MIT                                              *)
(* Copyright (c) 2024 Nomadic Labs <contact@nomadic-labs.com>                *)
(*                                                                           *)
(*****************************************************************************)

(** Emits a `Notice` log that notifies that the
    [Threshold_encryption_preblocks_monitor] has been started. *)
val started : unit -> unit Lwt.t

(** Emits a `Notice` log that notifies that the
    [Threshold_encryption_preblocks_monitor] is shutting down. *)
val shutdown : unit -> unit Lwt.t

(** Emits a `Debug` log that notifies that the
    [Threshold_encryption_preblocks_monitor] has received a preblock for the
    blueprint number given in input. *)
val received_preblock : Ethereum_types.quantity -> unit Lwt.t

(** Emits a `Debug` log that notifies that the
    [Threshold_encryption_preblocks_monitor] has received a request to submit
    a new proposal to the [Threshold_encryption_proposals_handler]. *)
val received_proposal_submission_request : unit -> unit Lwt.t

val connection_acquired : unit -> unit Lwt.t

val connection_lost : unit -> unit Lwt.t

val trying_reconnection : float -> unit Lwt.t

val timeout_while_waiting_for_preblock : float -> unit Lwt.t

val received_preblock_at_old_level :
  Ethereum_types.quantity -> Ethereum_types.quantity -> unit Lwt.t

val no_preblock_notification : unit -> unit Lwt.t
