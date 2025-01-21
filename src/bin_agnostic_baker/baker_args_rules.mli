(*****************************************************************************)
(*                                                                           *)
(* SPDX-License-Identifier: MIT                                              *)
(* Copyright (c) 2025 TriliTech <contact@trili.tech>                         *)
(*                                                                           *)
(*****************************************************************************)

type t

module Rules : sig
  (** The [--liquidity-baking-toggle-vote] option must appear in the baking
      command arguments, if it is not provided, its defaulted to ["pass"] *)
  val mandatory_liquidity_rule : t

  (** Either one of the [--dal-node] or [--without-dal] options must appear 
      in the baking command arguments, otherwise the default is [--without-dal]. *)
  val optional_dal_node_rule : t
end

(** [warning_msg rule] returns a warning message regarding a broken [rule] *)
val warning_msg : t -> string

(** [solution_msg rule] returns the message after solving the issue generated
    by a broken [rule] *)
val solution_msg : t -> string

(** [get_broken_rules ~baker_ags rules] returns all broken rules from 
    [rules] in the list of baker command arguments from [~baker_args]. *)
val get_broken_rules : baker_args:string trace -> t trace -> t trace

(** [solve_broken_rule ~baker_args broken_rule] takes a list of baker
    command arguments [~baker_args] and returns a new list which solves
    the issue encountered in the [broken_rule]. *)
val solve_broken_rule : baker_args:string trace -> t -> string trace
