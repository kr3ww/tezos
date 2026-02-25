(*****************************************************************************)
(*                                                                           *)
(* SPDX-License-Identifier: MIT                                              *)
(* Copyright (c) 2026 Nomadic Labs, <contact@nomadic-labs.com>               *)
(*                                                                           *)
(*****************************************************************************)

(* Abstracted type of implicit hash *)
(* Used as an ID for a given user account *)
type t = Tezos_protocol_environment_alpha.Implicit_hash.t

include Compare.S with type t := t

val to_b58check : t -> string

val of_b58check : string -> t tzresult

val of_b58check_opt : string -> t option

val of_b58data : Base58.data -> t option

val pp : Format.formatter -> t -> unit

val pp_short : Format.formatter -> t -> unit

(** {2 Serializers} *)

val encoding : t Data_encoding.t

(** A value [zero] for type {!t}. *)
val zero : t

val of_pkh : Signature.Public_key_hash.t -> t

val get_bls_pkh_opt : t -> Bls.Public_key_hash.t option

val is_tz5 : t -> bool

module Map : sig
  include Map.S with type key := t

  val encoding : 'a Data_encoding.t -> 'a t Data_encoding.t
end

module Set : sig
  include Set.S with type elt := t

  val encoding : t Data_encoding.t
end

module Internal_for_tests : sig
  (* Best effort, fails if can't *)
  val to_pkh : t -> Signature.Public_key_hash.t
end

module Index : Storage_description.INDEX with type t = t

val rpc_arg : t RPC_arg.arg

val in_memory_size : t -> Cache_memory_helpers.sint
