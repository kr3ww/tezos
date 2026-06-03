(*****************************************************************************)
(*                                                                           *)
(* SPDX-License-Identifier: MIT                                              *)
(* Copyright (c) 2026 Nomadic Labs, <contact@nomadic-labs.com>               *)
(*                                                                           *)
(*****************************************************************************)

(* Abstracted type of implicit hash *)
(* Used as an ID for a given user account *)
type t = Public_key_hash of Signature.Public_key_hash.t

include Compare.S with type t := t

val in_memory_size : t -> Cache_memory_helpers.sint

val to_b58check : t -> string

val of_b58check : string -> t tzresult

val of_b58data : Base58.data -> t option

val pp : Format.formatter -> t -> unit

val pp_short : Format.formatter -> t -> unit

(** {2 Serializers} *)

val encoding : t Data_encoding.t

val rpc_arg : t RPC_arg.arg

(** Storage index over implicit addresses. Used by [Storage.Authenticator]
    so per-account authenticator code and storage can live keyed by the
    implicit account's address. The path is one hex segment of the canonical
    binary encoding of [t]. *)
module Index : Storage_description.INDEX with type t = t

(** A value [zero] for type {!t}. *)
val zero : t

val of_pkh : Signature.Public_key_hash.t -> t

(** Bridge from the account-id used by [Contract_repr.Implicit] since
    the account_hash work (!21555). *)
val of_implicit_account : Implicit_account_repr.t -> t

val to_implicit_account : t -> Implicit_account_repr.t

val pkh_of_implicit_hash_when_pkh_backed : t -> Signature.Public_key_hash.t

module Map : sig
  include Map.S with type key := t

  val encoding : 'a Data_encoding.t -> 'a t Data_encoding.t
end
