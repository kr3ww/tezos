(*****************************************************************************)
(*                                                                           *)
(* SPDX-License-Identifier: MIT                                              *)
(* Copyright (c) 2025 Trilitech <contact@trili.tech>                         *)
(*                                                                           *)
(*****************************************************************************)

(** This module offers transformation tools from protocol-independent types to
    protocol specific ones. In this particular instance, the agnostic baker CLI
    arguments are defined in a single place, outside the protocol code, and then
    they are mapped, depending on the protocol context. *)

open Protocol
open Alpha_context

(** [parse_minimal_fees] parses integer valued fees to [Tez] values. *)
val parse_minimal_fees : int64 -> Tez.t

(** [parse_per_block_vote] parses string valued voting options to protocol
    specific [Per_block_votes] values. *)
val parse_per_block_vote :
  string option -> Per_block_votes_repr.per_block_vote option

(** [parse_operations] parses uri's to either [Remote] or [Local] operations sources. *)
val parse_operations :
  Uri.t option -> Baking_configuration.Operations_source.t option

(** [parse_state_recorder] parses a boolean flag to either [Filesystem] or [Memory]
    baking configuration. *)
val parse_state_recorder : bool -> Baking_configuration.state_recorder_config

(** [parse_baking_mode baking_mode] transforms a [None] into a [Remote] baking mode,
    and a [Some path] into a [Local {local_data_dir_path = path}] baking mode. *)
val parse_baking_mode : string option -> Baking_commands.baking_mode

(** [parse_sources sources] transforms signatures to [V1] version. *)
val parse_sources :
  Tezos_base.TzPervasives.Signature.public_key_hash trace ->
  (Tezos_base.TzPervasives.Signature.V1.public_key_hash trace, tztrace) result
  Lwt.t
