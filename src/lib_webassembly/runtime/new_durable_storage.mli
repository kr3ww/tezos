(******************************************************************************)
(*                                                                            *)
(* SPDX-License-Identifier: MIT                                               *)
(* SPDX-FileCopyrightText: 2025 Nomadic Labs <contact@nomadic-labs.com>       *)
(*                                                                            *)
(******************************************************************************)

(** Extensible type for new durable storage used by secondary host functions.

    The eval engine threads a value of this type through execution without
    inspecting it. Concrete implementations (e.g. [New_durable]) extend this
    type with their own constructors via [type New_durable_storage.t += ...]. *)
type t = ..

(** The empty (uninitialized) new durable storage. *)
type t += Empty
