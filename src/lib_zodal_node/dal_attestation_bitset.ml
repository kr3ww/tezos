(*****************************************************************************)
(*                                                                           *)
(* SPDX-License-Identifier: MIT                                              *)
(* SPDX-FileCopyrightText: 2026 Nomadic Labs <contact@nomadic-labs.com>      *)
(*                                                                           *)
(*****************************************************************************)

(** Decoupled reader for the on-chain DAL attestation bitset — just enough for
    the trap accuser (HLP step 12, part 5b) to answer "did this delegate attest
    slot [s] in dimension [d] at lag [l]?" for the attesters observed in a block
    (see {!L1_tracker.get_dal_attesters}).

    This is a byte-for-byte replica of the reader in proto_alpha's
    [Dal_attestations_repr] (the node does not link [proto_alpha]): the bitset is
    a decimal [Z] made of a [number_of_lags]-bit header (bit [i] set ⇔ lag [i]
    non-empty) followed, for each non-empty lag, by chunks of [bits_per_chunk]
    bits — a leading [is_last] bit then [slots_per_chunk] data bits. A slot's two
    data bits (row then column) sit at [data_index = 2*slot + dimension_offset]
    within the lag's data section (design §3 "two bits per slot").

    The layout must match the protocol exactly; the e2e tezt guards against drift
    (a wrong decode makes the accuser miss a genuine trap-attester, or inject a
    denunciation the protocol then rejects). It is {b not} safety-critical: the
    protocol re-validates [is_attested] when the denunciation is applied, so a
    decode error can only drop or waste a denunciation, never cause wrong
    slashing. *)

type dimension = Row | Col

(* Mirrors [Dal_attestations_repr]: [slots_per_chunk = 7], a chunk is one
   [is_last] bit then [slots_per_chunk] data bits, two data bits per slot. *)
let slots_per_chunk = 7

let bits_per_chunk = slots_per_chunk + 1

let data_bits_per_slot = 2

let dimension_offset = function Row -> 0 | Col -> 1

let number_of_data_bits ~number_of_slots = data_bits_per_slot * number_of_slots

let data_index ~dimension slot =
  (data_bits_per_slot * slot) + dimension_offset dimension

(* Bit membership in the decimal-[Z] bitset; out-of-range (negative) is [false]. *)
let mem z idx = Compare.Int.(idx >= 0) && Z.testbit z idx

let max_chunks ~number_of_data_bits =
  let ceil_div a b = (a + b - 1) / b in
  ceil_div number_of_data_bits slots_per_chunk

(* Scan the chunks of one lag starting at bit [start]; returns the chunk count
   and the offset just past them, or [None] if no chunk carries the terminating
   [is_last] bit within [max_chunks] (a malformed bitset). *)
let scan_chunks z ~start ~max_chunks =
  let rec loop nb_chunks offset =
    if Compare.Int.(nb_chunks >= max_chunks) then None
    else
      let next_offset = offset + bits_per_chunk in
      if mem z offset then Some (nb_chunks + 1, next_offset)
      else loop (nb_chunks + 1) next_offset
  in
  loop 0 start

(* Walk the lag header + data section up to [lag_index]. Returns
   [Some (offset_start, nb_chunks)] for a non-empty target lag (its data section
   begins at [offset_start] and spans [nb_chunks] chunks), or [None] if the lag
   is empty or the bitset is malformed. The data section starts right after the
   [number_of_lags]-bit header, exactly as [Dal_attestations_repr.scan_to_lag]. *)
let find_lag_data z ~number_of_data_bits ~number_of_lags ~lag_index =
  let max_chunks = max_chunks ~number_of_data_bits in
  let rec scan current_lag_index offset =
    if Compare.Int.(current_lag_index >= number_of_lags) then None
    else if mem z current_lag_index then
      match scan_chunks z ~start:offset ~max_chunks with
      | None -> None
      | Some (nb_chunks, next_offset) ->
          if Compare.Int.(current_lag_index = lag_index) then
            Some (offset, nb_chunks)
          else scan (current_lag_index + 1) next_offset
    else if Compare.Int.(current_lag_index = lag_index) then None
    else scan (current_lag_index + 1) offset
  in
  scan 0 number_of_lags

let data_bit_position ~offset_start ~data_index =
  let chunk_index = data_index / slots_per_chunk in
  let bit_in_chunk = 1 + (data_index mod slots_per_chunk) in
  offset_start + (chunk_index * bits_per_chunk) + bit_in_chunk

(** [is_attested z ~number_of_slots ~number_of_lags ~lag_index ~dimension slot]
    is [true] iff the bit for [(slot, dimension)] at [lag_index] is set in the
    bitset [z]. Returns [false] on any out-of-range index or malformed bitset
    (the protocol re-validation is authoritative). *)
let is_attested z ~number_of_slots ~number_of_lags ~lag_index ~dimension slot =
  let number_of_data_bits = number_of_data_bits ~number_of_slots in
  let di = data_index ~dimension slot in
  if
    Compare.Int.(lag_index < 0 || lag_index >= number_of_lags)
    || Compare.Int.(di < 0 || di >= number_of_data_bits)
  then false
  else if not (mem z lag_index) then false
  else
    match find_lag_data z ~number_of_data_bits ~number_of_lags ~lag_index with
    | None -> false
    | Some (offset_start, nb_chunks) ->
        let chunk_index = di / slots_per_chunk in
        if Compare.Int.(chunk_index >= nb_chunks) then false
        else mem z (data_bit_position ~offset_start ~data_index:di)

(** [of_string s] parses the decimal-integer bitset carried on-chain
    ([dal_attestation] JSON field). [None] on a non-integer string. *)
let of_string s = try Some (Z.of_string s) with _ -> None
