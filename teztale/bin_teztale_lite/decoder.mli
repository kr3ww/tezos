(*****************************************************************************)
(*                                                                           *)
(* SPDX-License-Identifier: MIT                                              *)
(* SPDX-FileCopyrightText: 2026 Nomadic Labs <contact@nomadic-labs.com>      *)
(*                                                                           *)
(*****************************************************************************)

(** Byte-level decoders for block-header round and consensus-op
    classification.  See module documentation in [decoder.ml] for the
    encoding-stability assumptions and maintenance contract. *)

type kind = Attestation | Preattestation

type info = {
  kind : kind;
  level : int32;
  round : int32;
  slot : int;
  aggregated : bool;
  committee : int list;
}

val round_of_block_header : Block_header.t -> int32 option

val parse_consensus_op : Operation.t -> info option
