(*****************************************************************************)
(*                                                                           *)
(* SPDX-License-Identifier: MIT                                              *)
(* Copyright (c) 2026 Nomadic Labs, <contact@nomadic-labs.com>               *)
(*                                                                           *)
(*****************************************************************************)

(** This module handles registration of delegates in the storage, and the
    maintenance from pending registration to finalized registration. *)

(** [of_delegate ctxt delegates] returns the CLST parameters of [delegates].
    Returns None if the delegate is not registered. *)
val of_delegate :
  Raw_context.t ->
  Signature.Public_key_hash.t ->
  Clst_delegates_parameters_repr.t option tzresult Lwt.t

(** [pending_updates ctxt delegate] returns the list of cycles at which newly
    registered parameters will activate. *)
val pending_updates :
  Raw_context.t ->
  Signature.Public_key_hash.t ->
  (Cycle_repr.t * Clst_delegates_parameters_repr.update) list tzresult Lwt.t

(** [register_update ctxt delegate parameters] updates [delegate]'s [parameters]
    to be activated after
    {!Constant_storage.delegate_parameters_activation_delay} cycles. *)
val register_update :
  Raw_context.t ->
  Signature.Public_key_hash.t ->
  Clst_delegates_parameters_repr.t ->
  Raw_context.t tzresult Lwt.t

(** [unregister ctxt delegate] unregisters [delegate] after
    {!Constant_storage.delegate_parameters_activation_delay} cycles. *)
val unregister :
  Raw_context.t -> Signature.Public_key_hash.t -> Raw_context.t tzresult Lwt.t

(** [activate ctxt ~new_cycle] is the maintenance of staking parameters at the
    beginning of cycle [new_cycle]. This function iterates on all registered
    delegates. *)
val activate : Raw_context.t -> new_cycle:Cycle_repr.t -> Raw_context.t Lwt.t
