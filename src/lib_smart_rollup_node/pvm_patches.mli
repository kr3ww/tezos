(*****************************************************************************)
(*                                                                           *)
(* SPDX-License-Identifier: MIT                                              *)
(* Copyright (c) 2024 Functori <contact@functori.com>                        *)
(*                                                                           *)
(*****************************************************************************)

(** The type of registered patches for the PVM. *)
type t

(** The type of individual unsafe patch content. *)
type unsafe_patch =
  | Increase_max_nb_ticks of int64
      (** Increase the maximum number of ticks.  *)

(** Encoding for unsafe patches. *)
val unsafe_patch_encoding : unsafe_patch Data_encoding.t

(** [make address patches] builds the patches from the provided list [patches]
    and adds the hardcoded PVM patches for the rollup [address]. *)
val make : Address.t -> (int32 * unsafe_patch) list -> t

(** [level ~level patches] retrieves the patches to apply to the PVM state at
    the end of level [level]. *)
val get : level:int32 -> t -> unsafe_patch list
