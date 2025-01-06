(*****************************************************************************)
(*                                                                           *)
(* SPDX-License-Identifier: MIT                                              *)
(* Copyright (c) 2024 Nomadic Labs <contact@nomadic-labs.com>                *)
(*                                                                           *)
(*****************************************************************************)

(** [is_ready chain_id base_fee_per_gas] advertises that Floodgate has started
    and is ready to spam. *)
val is_ready : Ethereum_types.quantity -> Z.t -> unit Lwt.t

val tx_queue_is_ready : unit -> unit Lwt.t

(** [mainnet_experiment ()] advertises that an experiment is about to start on
    Etherlink Mainnet. That is, real funds will be spent. *)
val mainnet_experiment : unit -> unit Lwt.t

val received_blueprint : Ethereum_types.quantity -> unit Lwt.t

val spam_started : Ethereum_types.address -> unit Lwt.t

val transaction_confirmed : Account.t -> Ptime.Span.t -> unit Lwt.t

val reimbursed_controller : Account.t -> unit Lwt.t

val setup_completed : unit -> unit Lwt.t

val injecting_transactions : int -> unit Lwt.t
