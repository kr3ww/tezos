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

module Internal_for_tests : sig
  (** [dummy_slot_content ~slot_size header] is the content of a
      [publish_slots_regularly] dummy slot: [header] followed by pseudorandom
      filler seeded by [header], [slot_size] bytes in total ([header] itself if
      it is not shorter). *)
  val dummy_slot_content : slot_size:int -> string -> string
end
