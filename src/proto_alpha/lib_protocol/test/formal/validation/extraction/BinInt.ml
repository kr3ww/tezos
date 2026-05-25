(******************************************************************************)
(*                                                                            *)
(* SPDX-License-Identifier: MIT                                               *)
(* SPDX-FileCopyrightText: 2026 Nomadic Labs <contact@nomadic-labs.com>       *)
(*                                                                            *)
(******************************************************************************)

(** Shim: modules expected by Rocq-extracted ValidationTypes via [open BinInt].

    The extracted file emits [open BinInt] which must provide:
    - [type ('a,'b) vres_result] with constructors [VErr] / [VOk]
      (mapped from Rocq's [sum] via Extract Inductive sum => "vres_result")
    - [module Z] with arithmetic and comparison operations on [int]
      (mapped from Rocq's [Z] via Extract Constant / Extract Inductive)
    - [existsb : ('a -> bool) -> 'a list -> bool]  (from Rocq's List) *)

(** Result type for validation operations (mapped from Rocq [sum]). *)
type ('a, 'b) vres_result = VErr of 'a | VOk of 'b

module Z = struct
  (** Boolean integer equality. *)
  let eqb (x : int) (y : int) : bool = x = y

  (** Boolean less-than-or-equal. *)
  let leb (x : int) (y : int) : bool = x <= y

  (** Boolean strict less-than. *)
  let ltb (x : int) (y : int) : bool = x < y

  (** Integer subtraction. *)
  let sub (x : int) (y : int) : int = x - y

  (** Integer addition. *)
  let add (x : int) (y : int) : int = x + y

  (** Integer maximum. *)
  let max (x : int) (y : int) : int = max x y
end

(** [existsb f l] returns [true] iff some element of [l] satisfies [f].
    Mirrors Rocq's [List.existsb]. *)
let existsb = List.exists
