(*****************************************************************************)
(*                                                                           *)
(* SPDX-License-Identifier: MIT                                              *)
(* Copyright (c) 2025 Nomadic Labs. <contact@nomadic-labs.com>               *)
(*                                                                           *)
(*****************************************************************************)

type error +=
  | Cryptobox_proof_error of string
  | Post_slot_too_large of {expected : int; got : int}
  | No_prover_profile

(** [produce_commitment_and_proof ctxt padding msg] computes the commitment and
    proof associated to the slot containing [msg] padded with character
    [padding]. *)
val produce_commitment_and_proof :
  Node_context.t ->
  char ->
  string ->
  (Cryptobox.commitment * Cryptobox.commitment_proof, [> Errors.other]) result
  Lwt.t

(** [check_publish_crosses_migration ctxt ~published_level] checks if publishing
    at [~published_level] would cross a protocol migration boundary. *)
val check_publish_crosses_migration :
  Node_context.t ->
  published_level:int32 ->
  (bool, [> Errors.other]) result Lwt.t

module Tests : sig
  (** [publish_slot_using_client ctxt block_level slot_index msg] computes the
      commitment of [msg] on [slot_index] and enqueues its publication in the
      DAL injector (see {!Dal_injector}), which must have been started with
      {!Dal_injector.start}. *)
  val publish_slot_using_client :
    Node_context.t ->
    int32 ->
    int ->
    string ->
    (unit, [> Errors.other]) result Lwt.t
end
