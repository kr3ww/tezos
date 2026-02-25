(******************************************************************************)
(*                                                                            *)
(* SPDX-License-Identifier: MIT                                               *)
(* SPDX-FileCopyrightText: 2025 Nomadic Labs <contact@nomadic-labs.com>       *)
(*                                                                            *)
(******************************************************************************)

(** Extensible type for key-value storage used by secondary host functions.

    The eval engine threads a value of this type through execution without
    inspecting it. Concrete implementations (e.g. [Kv_durable]) extend this
    type with their own constructors via [type Kv_storage.t += ...]. *)
type t = ..

(** The empty (uninitialized) KV storage. *)
type t += Empty
