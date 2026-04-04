(******************************************************************************)
(*                                                                            *)
(* SPDX-License-Identifier: MIT                                               *)
(* SPDX-FileCopyrightText: 2026 Nomadic Labs <contact@nomadic-labs.com>       *)
(*                                                                            *)
(******************************************************************************)

(** Shim: [module Z] expected by Rocq-extracted code via [open BinInt].

    Rocq's extraction emits [open BinInt] when [Z.compare] or [Z.mul] are used
    and the [Extract Constant] directives do not fully eliminate the module
    reference.  This shim provides exactly the operations the extracted
    [OpCmpFunction] uses. *)

open Datatypes

module Z = struct
  (** Integer comparison, returning [Datatypes.comparison]. *)
  let compare (x : int) (y : int) : comparison =
    let c = Stdlib.compare x y in
    if c < 0 then Lt else if c > 0 then Gt else Eq

  (** Integer multiplication. *)
  let mul (x : int) (y : int) : int = x * y
end
