(*****************************************************************************)
(*                                                                           *)
(* SPDX-License-Identifier: MIT                                              *)
(* SPDX-FileCopyrightText: 2026 Nomadic Labs <contact@nomadic-labs.com>      *)
(*                                                                           *)
(*****************************************************************************)

(** Main run loop of the post-quantum (ZODA) DAL node.

    Milestone M3 step 6a — the daemon skeleton: it connects to a Layer 1 node
    and follows the chain, logging new heads, until an exit signal is received.
    The data plane (gossipsub/P2P, store, slot production and dissemination) is
    added in the later steps. *)

(** [run config] connects to the Layer 1 node at [config.endpoint], starts
    following the chain, and runs until shutdown. *)
val run : Configuration.t -> unit tzresult Lwt.t

(**/**)

module Internal_for_tests : sig
  (** [bundle_retention ~attestation_lag] is the number of levels of publication
      bundles the node retains for line verification — i.e. how long a line stays
      gossip-acceptable after publication before {!Message_validation.validate}
      drops it as [`Outdated]. Sized to a slot's attestation window
      ([attestation_lag + attestation_slack]). *)
  val bundle_retention : attestation_lag:int -> int32

  (** Dissemination/safety slack added to [attestation_lag] when sizing the
      retention windows. *)
  val attestation_slack : int
end
