(*****************************************************************************)
(*                                                                           *)
(* SPDX-License-Identifier: MIT                                              *)
(* Copyright (c) 2026 Nomadic Labs, <contact@nomadic-labs.com>               *)
(*                                                                           *)
(*****************************************************************************)

open Error_monad

type t =
  | Public_key_hash of Signature.Public_key_hash.t
  | Saucisse of Saucisse_hash.t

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

type error += Invalid_implicit_hash_notation of string (* `Permanent *)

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

val rpc_arg : t Tezos_rpc.Arg.t
