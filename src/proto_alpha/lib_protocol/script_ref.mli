(*****************************************************************************)
(*                                                                           *)
(* SPDX-License-Identifier: MIT                                              *)
(* SPDX-FileCopyrightText: 2024 TriliTech <contact@trili.tech>               *)
(*                                                                           *)
(*****************************************************************************)

type 'a repr

type 'a t = Ref_tag of 'a repr [@@ocaml.unboxed]

type 'a ref := 'a t

val make : 'a -> 'a t

val get : 'a t -> 'a

val set : 'a t -> 'a -> unit

val phys_equal : 'a t -> 'a t -> bool

module Set : sig
  type t

  val empty : t

  val mem : _ ref -> t -> bool

  val add : _ ref -> t -> t

  val remove : _ ref -> t -> t
end
