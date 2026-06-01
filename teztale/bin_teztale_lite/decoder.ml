(*****************************************************************************)
(*                                                                           *)
(* SPDX-License-Identifier: MIT                                              *)
(* SPDX-FileCopyrightText: 2026 Nomadic Labs <contact@nomadic-labs.com>      *)
(*                                                                           *)
(*****************************************************************************)

(** Protocol-aware byte-level decoders for the two pieces of information the
    monitor needs from raw P2P messages:

    1. The round of a block (from the block header's fitness).
    2. The classification of a consensus operation as
       [Attestation] / [Preattestation], aggregated or not, with its
       [(level, round, slot)] triple.

    {1 Why byte-level and not via [Tezos_protocol_alpha]?}

    The teztale-archiver dispatches per-protocol decoding via a 27-machine
    [(select ...)] mechanism that adds ~10 kLOC of generated code.  This
    binary only needs two fields per shape, and the wire encoding for both
    has been stable across Tenderbake protocols (Ithaca onwards).  A direct
    byte-level decoder is ~50 LOC, has no per-protocol selects, and works
    across mainnet / shadownet / protocolnet uniformly.

    {1 Maintenance contract}

    If a future protocol changes either:
    - the [Fitness] list layout (currently five elements ending with the
      round), or
    - the consensus-op tag bytes (currently 20, 21, 23, 30, 31) or their
      consensus-content prefix (slot+level+round+payload_hash, all
      big-endian),

    then this file must be updated.  The signal of silent breakage after a
    protocol upgrade is: rights keep populating ([endorsing_rights] grows)
    but the [blocks] / [operations] tables stop receiving new rows. *)

(* === Fitness → round ===

   Reference: [src/proto_alpha/lib_protocol/fitness_repr.ml:203-217], [to_raw].

   Modern fitness is a list of five bytes blobs:
       [ version_byte_string
       ; level (int32 BE, 4B)
       ; locked_round_or_empty
       ; neg_predecessor_round (int32 BE, 4B)
       ; round (int32 BE, 4B) ]

   The current round is always the last element.  Older fitness shapes
   (genesis, pre-Ithaca) have fewer elements and no concept of round; we
   return [None] for those.  *)
let round_of_fitness (f : Fitness.t) : int32 option =
  match List.rev f with
  | last :: _ when Bytes.length last = 4 -> Some (Bytes.get_int32_be last 0)
  | _ -> None

let round_of_block_header (hdr : Block_header.t) : int32 option =
  round_of_fitness hdr.shell.fitness

(* === Consensus op classification ===

   References:
   - src/proto_alpha/lib_protocol/operation_repr.ml:1156-1265 (case tags)
   - src/proto_alpha/lib_protocol/operation_repr.ml:182-202 (encodings)

   Tag bytes:
   - 0x14 (20)  preattestation         { slot; level; round; payload_hash }
   - 0x15 (21)  attestation            { slot; level; round; payload_hash }
   - 0x17 (23)  attestation_with_dal   { slot; level; round; payload_hash; ... }
   - 0x1e (30)  preattestations_aggregate { level; round; payload_hash; committee }
   - 0x1f (31)  attestations_aggregate    { level; round; payload_hash; committee }

   The first three carry a slot (2B) before the level/round/payload-hash;
   the last two do not (they carry a committee list after the payload-hash). *)

type kind = Attestation | Preattestation

type info = {
  kind : kind;
  level : int32;
  round : int32;
  slot : int;
      (** Representative committee slot for aggregates (the first slot); the
          slot of the attester for singletons. *)
  aggregated : bool;
  committee : int list;
      (** Full list of committee slots for aggregates; empty for singletons.
          Used by the router to insert one row per committee member into the
          [aggregated_operations] table. *)
}

(* Walk the committee list of an aggregated op.

   Layout (verified empirically on shadownet, see ad-hoc hex dump in MR
   diagnostics):
   - 4-byte size prefix at the list start (offset 45 in the parent op);
   - then entries until [size] bytes are consumed.

   For [0x1f] (attestations_aggregate), each entry is:
       slot (2B) || opt_tag (1B: 0x00=None, 0xff=Some) || dal (2B if Some)
   For [0x1e] (preattestations_aggregate), each entry is just:
       slot (2B)

   We tolerate truncation: walk until we hit the size limit or the buffer
   limit, whichever comes first.  Returns slots in encoding order. *)
let walk_committee ~has_dal proto ~off ~size_bytes =
  let limit = min (off + size_bytes) (Bytes.length proto) in
  let rec walk pos acc =
    if pos + 2 > limit then List.rev acc
    else
      let slot = Bytes.get_uint16_be proto pos in
      let next_pos =
        if has_dal then
          if pos + 3 > limit then limit
          else
            let opt_tag = Char.code (Bytes.get proto (pos + 2)) in
            if opt_tag = 0xff then pos + 5 else pos + 3
        else pos + 2
      in
      walk next_pos (slot :: acc)
  in
  walk off []

let parse_consensus_op (op : Operation.t) : info option =
  let proto = op.proto in
  if Bytes.length proto < 1 then None
  else
    let tag = Char.code (Bytes.get proto 0) in
    match tag with
    | 0x14 | 0x15 | 0x17 ->
        if Bytes.length proto < 1 + 2 + 4 + 4 then None
        else
          let kind = if tag = 0x14 then Preattestation else Attestation in
          let slot = Bytes.get_uint16_be proto 1 in
          let level = Bytes.get_int32_be proto 3 in
          let round = Bytes.get_int32_be proto 7 in
          Some {kind; level; round; slot; aggregated = false; committee = []}
    | 0x1e | 0x1f ->
        (* tag(1) + level(4) + round(4) + payload_hash(32) = 41 bytes prefix,
           then committee list = size(4) + entries.  First entry at offset 45. *)
        if Bytes.length proto < 47 then None
        else
          let kind = if tag = 0x1e then Preattestation else Attestation in
          let level = Bytes.get_int32_be proto 1 in
          let round = Bytes.get_int32_be proto 5 in
          let size_bytes = Int32.to_int (Bytes.get_int32_be proto 41) in
          let has_dal = tag = 0x1f in
          let committee = walk_committee ~has_dal proto ~off:45 ~size_bytes in
          let slot = match committee with s :: _ -> s | [] -> 0 in
          Some {kind; level; round; slot; aggregated = true; committee}
    | _ -> None
