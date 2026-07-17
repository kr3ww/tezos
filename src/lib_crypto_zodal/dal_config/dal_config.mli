(*****************************************************************************)
(*                                                                           *)
(* SPDX-License-Identifier: MIT                                              *)
(* SPDX-FileCopyrightText: 2026 Nomadic Labs <contact@nomadic-labs.com>      *)
(*                                                                           *)
(*****************************************************************************)

(** L1/node parameters for the post-quantum (ZODA) DAL.

    Sibling of {!Tezos_crypto_dal.Dal_config} (the KZG DAL); kept separate
    because the parameter shape differs: there is no [number_of_shards], and
    [redundancy_factor] is the per-dimension inverse code rate. *)

(** Parameters of the ZODA DAL cryptographic primitives.

    Unlike the KZG DAL there is no [number_of_shards]: the per-dimension line
    counts ([m = redundancy_factor * n], [m' = redundancy_factor * n']) are
    {e derived} from these parameters (see {!Tezos_crypto_zodal.Cryptobox}). *)
type parameters = {
  redundancy_factor : int;
      (** Inverse code rate 1/ρ, per dimension (2 ⇒ rate ½ ⇒ [m = 2n]). *)
  page_size : int;  (** Rollup page size, in bytes. *)
  slot_size : int;  (** Slot size, in bytes. *)
}

val parameters_encoding : parameters Data_encoding.t

(** Node-level DAL configuration (same shape as the KZG DAL's). *)
type t = {activated : bool; bootstrap_peers : string list}

val encoding : t Data_encoding.t

(** [{activated = true; bootstrap_peers = []}]. *)
val default : t
