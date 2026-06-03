(*****************************************************************************)
(*                                                                           *)
(* SPDX-License-Identifier: MIT                                              *)
(* Copyright (c) 2026 Nomadic Labs, <contact@nomadic-labs.com>               *)
(*                                                                           *)
(*****************************************************************************)

(** Protocol-side representation of an implicit account identifier.

    A thin wrapper that re-exports {!Account_hash} and adds the storage
    {!Index}. Kept abstract so the protocol manipulates account ids without
    depending on their underlying encoding. *)

type t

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

val is_tz5 : t -> bool

(** [is_tzx h] is [true] iff [h] identifies a tzx (counterfactual)
    account rather than a tz1..tz5 (public-key-hash-backed) one. *)
val is_tzx : t -> bool

(** [to_pkh_opt h] is the underlying public key hash for tz1..tz5
    accounts and [None] for tzx accounts. The blessed class dispatcher
    for code paths that genuinely behave differently on the two classes
    (e.g. Michelson's [IS_IMPLICIT_ACCOUNT], whose [key_hash] result
    type cannot represent a tzx account); prefer it over
    {!Forbidden.to_pkh} wherever a [None] case makes sense. *)
val to_pkh_opt : t -> Signature.Public_key_hash.t option

(** [hash_tzx bytes_list] is the account id of the tzx account whose
    authentication-policy commitment is the concatenation of
    [bytes_list]: a 20-byte Blake2b digest, as for tz1..tz5 public key
    hashes. SA-v2 passes
    [[template_hash; initial_storage_bytes; salt]]. *)
val hash_tzx : bytes list -> t

type error += Account_hash_invalid_notation of string (* `Permanent *)

module Map : sig
  include Map.S with type key := t

  val encoding : 'a Data_encoding.t -> 'a t Data_encoding.t
end

module Set : sig
  include Set.S with type elt := t

  val encoding : t Data_encoding.t
end

(* Usage of the functions in the [Forbidden] module SHOULD be avoided.
   If it seems unavoidable, their use MUST be indicated with a
   comment starting with "FIXME-PA" *)
(* FIXME-PA: remove all occurences of this module *)
module Forbidden : sig
  val to_pkh : t -> Signature.Public_key_hash.t

  val of_pkh : Signature.Public_key_hash.t -> t
end

val rpc_arg : t RPC_arg.arg

module Index : Storage_description.INDEX with type t = t
