(*****************************************************************************)
(*                                                                           *)
(* SPDX-License-Identifier: MIT                                              *)
(* Copyright (c) 2024 Nomadic Labs <contact@nomadic-labs.com>                *)
(*                                                                           *)
(*****************************************************************************)

(** [applied_migration name] advertizes that the migration [name] is applied
    on a store that was previously missing it. *)
val applied_migration : string -> unit Lwt.t

(** [migration_from_the_future ~applied ~known] advertizes that there is more
    migrations applied to the store than known from the DAL node, which
    suggests the DAL node is outdated. *)
val migrations_from_the_future : applied:int -> known:int -> unit Lwt.t
