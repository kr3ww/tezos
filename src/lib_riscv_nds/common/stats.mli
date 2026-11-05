(*****************************************************************************)
(*                                                                           *)
(* SPDX-License-Identifier: MIT                                              *)
(* SPDX-FileCopyrightText: 2026 Functori <contact@functori.com>              *)
(*                                                                           *)
(*****************************************************************************)

(** Counters of live NDS registry handles. *)

(** The kind of a registry handle. *)
type kind =
  | Mutable  (** A [Normal]-mode registry that can be written to. *)
  | Immutable  (** A snapshot or a read-only checkout of a registry. *)
  | Prove  (** A [Prove]-mode session. *)
  | Verify  (** A [Verify]-mode session. *)

val all_kinds : kind list

val kind_label : kind -> string

(** [track_live kind handle] counts [handle] as live until the GC collects it. *)
val track_live : kind -> 'a -> 'a

(** [live_count kind] is the number of live handles of [kind]. *)
val live_count : kind -> int
