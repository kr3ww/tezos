(*****************************************************************************)
(*                                                                           *)
(* SPDX-License-Identifier: MIT                                              *)
(* Copyright (c) 2025 Nomadic Labs, <contact@nomadic-labs.com>               *)
(*                                                                           *)
(*****************************************************************************)

(* A compact representation of multiple DAL attestations at different lags. *)
type t = Bitset.t

let encoding = Bitset.encoding

let rpc_arg =
  let construct t = Z.to_string (Bitset.to_z t) in
  let destruct s =
    match Bitset.from_z (Z.of_string s) with
    | Ok t -> Ok t
    | Error _ -> Error "Invalid DAL attestation bitset"
    | exception _ -> Error "Cannot parse DAL attestation bitset"
  in
  RPC_arg.make
    ~descr:"A DAL attestation bitset as a decimal integer"
    ~name:"dal_attestation_bitset"
    ~construct
    ~destruct
    ()

let empty = Bitset.empty

let is_empty = Bitset.is_empty

let to_z = Bitset.to_z

(* Errors when reading/writing the [dal_content] of an attestation. *)
type dal_indices = Lag_index of int | Slot_index of int

let dal_indices_encoding =
  let open Data_encoding in
  union
    [
      case
        (Tag 0)
        ~title:"Lag_index"
        int31
        (function Lag_index i -> Some i | _ -> None)
        (fun i -> Lag_index i);
      case
        (Tag 1)
        ~title:"Slot_index"
        int31
        (function Slot_index i -> Some i | _ -> None)
        (fun i -> Slot_index i);
    ]

type error +=
  | Dal_invalid_attestation_bitset of Bitset.t
  | Dal_invalid_read_of_attestation_bitset of dal_indices

let () =
  register_error_kind
    `Permanent
    ~id:"dal_invalid_attestation_bitset"
    ~title:"Dal invalid attestation bitset"
    ~description:"The attestation features an invalid DAL content"
    ~pp:(fun ppf bitset ->
      Format.fprintf
        ppf
        "DAL content of the attestation is %a which is not a valid \
         representation of a DAL attestation."
        Z.pp_print
        (Bitset.to_z bitset))
    Data_encoding.(obj1 (req "bitset" Bitset.encoding))
    (function
      | Dal_invalid_attestation_bitset bitset -> Some bitset | _ -> None)
    (fun bitset -> Dal_invalid_attestation_bitset bitset) ;
  register_error_kind
    `Permanent
    ~id:"dal_invalid_read_of_attestation_bitset"
    ~title:"Dal invalid read of attestation bitset"
    ~description:"The DAL attestation bitset was read with invalid indices"
    ~pp:(fun ppf dal_index ->
      match dal_index with
      | Lag_index i ->
          Format.fprintf
            ppf
            "The DAL attestation bitset cannot be read at lag index %d."
            i
      | Slot_index i ->
          Format.fprintf
            ppf
            "The DAL attestation bitset cannot be read at slot index %d."
            i)
    Data_encoding.(obj1 (req "index" dal_indices_encoding))
    (function
      | Dal_invalid_read_of_attestation_bitset dal_index -> Some dal_index
      | _ -> None)
    (fun dal_index -> Dal_invalid_read_of_attestation_bitset dal_index)

(* ZODA (HLP step 10): a DAL attestation carries *two* bits per slot — one for
   the row dimension and one for the column dimension of the encoded square [Z]
   (design §3 "Bitset encoding — two bits per slot"). The bits are set
   independently (all-rows / missing-a-column is a legal {row=true; col=false}).

   The chunked/lag encoding below is unchanged in shape; it now lays out
   [data_bits_per_slot] data bits per slot in a lag's data section. The position
   of (slot, dimension) within that section is its "data index"
   [data_index ~dimension slot = data_bits_per_slot * slot + dimension_offset].
   [Dal_slot_index_repr] keeps meaning a real published slot ([0, number_of_slots)):
   the doubling lives entirely in the data section, so no slot index is ever out
   of range. [Slot_availability] (the block's per-slot availability result) keeps
   one data bit per slot and shares the same chunk machinery. *)
type dimension = Row | Col

let dimension_encoding =
  let open Data_encoding in
  union
    [
      case
        (Tag 0)
        ~title:"Row"
        (constant "row")
        (function Row -> Some () | _ -> None)
        (fun () -> Row);
      case
        (Tag 1)
        ~title:"Col"
        (constant "col")
        (function Col -> Some () | _ -> None)
        (fun () -> Col);
    ]

let dimension_offset = function Row -> 0 | Col -> 1

(* A DAL attestation is made of chunks with 1 bit [is_last] followed by
   [slots_per_chunk] data bits. *)
let slots_per_chunk = 7

(* In a chunk there are [slots_per_chunk] data bits, starting at index 1. *)
let slots_per_chunk_list = Misc.(1 --> slots_per_chunk)

let bits_per_chunk = slots_per_chunk + 1

(* Number of data bits a single slot occupies in an attestation: a row bit and a
   column bit. [Slot_availability] overrides this to 1. *)
let data_bits_per_slot = 2

(* [number_of_data_bits ~number_of_slots] is the width (in data bits) of a lag's
   data section for an attestation. *)
let number_of_data_bits ~number_of_slots = data_bits_per_slot * number_of_slots

(* [data_index ~dimension slot] is the position of (slot, dimension)'s bit within
   a lag's data section. *)
let data_index ~dimension slot =
  (data_bits_per_slot * slot) + dimension_offset dimension

let max_chunks ~number_of_data_bits =
  let ceil_div a b = (a + b - 1) / b in
  ceil_div number_of_data_bits slots_per_chunk

(* [lag_data] contains the information about the representation of a specific
   lag in the attestation.
   We assume that the represented lag is non empty, so [nb_chunks > 0] and
   [offset_start < offset_after] *)
type lag_data = {offset_start : int; offset_after : int; nb_chunks : int}

(* Helper to safely check membership in a bitset, returning false on error. *)
let bitset_mem bitset idx =
  match Bitset.mem bitset idx with Ok b -> b | Error _ -> false

(* Helper to safely add to a bitset, returning the original bitset on error. *)
let bitset_add bitset idx =
  match Bitset.add bitset idx with Ok b -> b | Error _ -> bitset

(* Helper to safely remove from a bitset, returning the original bitset on error. *)
let bitset_remove bitset idx =
  match Bitset.remove bitset idx with Ok b -> b | Error _ -> bitset

(* Check if the attestation at [lag_index] is empty *)
let is_empty_at_lag_index t ~lag_index = not @@ bitset_mem t lag_index

(* Shift all bits at or after [from] by [shift] positions. *)
let shift_bits_after bitset ~from ~shift =
  if Compare.Int.(shift = 0) then bitset
  else
    List.fold_left
      (fun res index ->
        let new_index =
          if Compare.Int.(index >= from) then index + shift else index
        in
        bitset_add res new_index)
      Bitset.empty
      (Bitset.to_list bitset)

(* Scan chunks starting at [start] and return (chunks_count, end_offset). *)
let scan_chunks t ~start ~max_chunks =
  let rec loop nb_chunks offset =
    let open Result_syntax in
    (* The last chunk has to have the [is_last] bit to true. *)
    let* () =
      error_unless
        Compare.Int.(nb_chunks < max_chunks)
        (Dal_invalid_attestation_bitset t)
    in
    let next_offset = offset + bits_per_chunk in
    let is_last = bitset_mem t offset in
    if is_last then return (nb_chunks + 1, next_offset)
    else loop (nb_chunks + 1) next_offset
  in
  loop 0 start

(* Scan the data section from lag 0 up to [lag_index], returning the lag data
   for [lag_index] (if any) and its offset.  *)
let scan_to_lag t ~number_of_data_bits ~number_of_lags ~lag_index =
  let max_chunks = max_chunks ~number_of_data_bits in
  let rec scan current_lag_index offset =
    let open Result_syntax in
    let* () =
      error_unless
        Compare.Int.(current_lag_index < number_of_lags)
        (Dal_invalid_attestation_bitset t)
    in
    if bitset_mem t current_lag_index then
      let* nb_chunks, next_offset = scan_chunks t ~start:offset ~max_chunks in
      if Compare.Int.(current_lag_index = lag_index) then
        return
          ( Some {offset_start = offset; offset_after = next_offset; nb_chunks},
            offset )
      else scan (current_lag_index + 1) next_offset
    else if Compare.Int.(current_lag_index = lag_index) then
      return (None, offset)
    else scan (current_lag_index + 1) offset
  in
  scan 0 number_of_lags

let find_lag_data t ~number_of_data_bits ~number_of_lags ~lag_index =
  Result.map fst (scan_to_lag t ~number_of_data_bits ~number_of_lags ~lag_index)

(* Return the data offset before [lag_index]. *)
let data_offset_before_lag t ~number_of_data_bits ~number_of_lags ~lag_index =
  Result.map snd (scan_to_lag t ~number_of_data_bits ~number_of_lags ~lag_index)

let data_bit_position ~offset_start ~data_index =
  let chunk_index = data_index / slots_per_chunk in
  (* The first bit in each chunk is [is_last] which tells if the chunk is the
     last associated to current lag. *)
  let bit_in_chunk = 1 + (data_index mod slots_per_chunk) in
  offset_start + (chunk_index * bits_per_chunk) + bit_in_chunk

(* Helper: compute the bit position for a data index at a given lag_index.
   Returns None if the attestation at lag_index is empty or the data index is
   not within the recorded chunks. *)
let compute_data_bit_position t ~number_of_data_bits ~number_of_lags ~lag_index
    data_index =
  let open Result_syntax in
  (* Check if the attestation at [lag_index] is non-empty *)
  let is_non_empty = bitset_mem t lag_index in
  if not is_non_empty then return None
  else
    let* lag_data =
      find_lag_data t ~number_of_data_bits ~number_of_lags ~lag_index
    in
    match lag_data with
    | None -> return_none
    | Some {offset_start; nb_chunks = chunks; _} ->
        let chunk_index = data_index / slots_per_chunk in
        if Compare.Int.(chunk_index >= chunks) then return_none
        else return_some (data_bit_position ~offset_start ~data_index)

(* [is_data_index_attested t ~number_of_data_bits ~number_of_lags ~lag_index
   data_index] reads the data bit at [data_index] (a position in a lag's data
   section), validating [lag_index] and [data_index] against their bounds. *)
let is_data_index_attested t ~number_of_data_bits ~number_of_lags ~lag_index
    data_index =
  let open Result_syntax in
  let read_attested =
    let* () =
      error_unless
        Compare.Int.(lag_index >= 0 && lag_index < number_of_lags)
        (Dal_invalid_read_of_attestation_bitset (Lag_index lag_index))
    in
    let* () =
      error_unless
        Compare.Int.(data_index >= 0 && data_index < number_of_data_bits)
        (Dal_invalid_read_of_attestation_bitset (Slot_index data_index))
    in
    let* data_bit_pos =
      compute_data_bit_position
        t
        ~number_of_data_bits
        ~number_of_lags
        ~lag_index
        data_index
    in
    match data_bit_pos with
    | None -> return false
    | Some data_bit_pos -> return (bitset_mem t data_bit_pos)
  in
  match read_attested with Ok is_attested -> is_attested | Error _ -> false

let is_attested t ~number_of_slots ~number_of_lags ~lag_index ~dimension
    slot_index =
  let slot = Dal_slot_index_repr.to_int slot_index in
  is_data_index_attested
    t
    ~number_of_data_bits:(number_of_data_bits ~number_of_slots)
    ~number_of_lags
    ~lag_index
    (data_index ~dimension slot)

(* The decoded representation of the slots attested for a given lag_index, split
   per dimension. *)
type unfolded_lag_attestation = {
  lag_index : int;
  row_slot_indices : int list;
  col_slot_indices : int list;
}

let unfolded_lag_attestation_encoding =
  let open Data_encoding in
  conv
    (fun {lag_index; row_slot_indices; col_slot_indices} ->
      (lag_index, row_slot_indices, col_slot_indices))
    (fun (lag_index, row_slot_indices, col_slot_indices) ->
      {lag_index; row_slot_indices; col_slot_indices})
    (obj3
       (req "lag_index" int31)
       (req "row_slot_indices" (list int31))
       (req "col_slot_indices" (list int31)))

(* Split the (ascending) data indices of a lag into its row and column slot
   indices: even data index = row of [data_index / 2], odd = column. *)
let split_dimensions data_indices =
  let rows_rev, cols_rev =
    List.fold_left
      (fun (rows_rev, cols_rev) data_index ->
        let slot = data_index / data_bits_per_slot in
        if Compare.Int.(data_index mod data_bits_per_slot = 0) then
          (slot :: rows_rev, cols_rev)
        else (rows_rev, slot :: cols_rev))
      ([], [])
      data_indices
  in
  (List.rev rows_rev, List.rev cols_rev)

(* Walk the encoded bitset and return, per attested lag, the (ascending) list of
   set data indices. [number_of_data_bits] is the width of a lag's data section:
   [2 * number_of_slots] for per-dimension attestations (see {!decode}),
   [number_of_slots] for slot availability (see {!Slot_availability.decode}). *)
let decode_raw t ~number_of_data_bits ~number_of_lags =
  let open Result_syntax in
  let max_chunks = max_chunks ~number_of_data_bits in
  let rec decode_chunks ~offset ~chunk_index ~data_rev =
    let* () =
      error_unless
        Compare.Int.(chunk_index < max_chunks)
        (Dal_invalid_attestation_bitset t)
    in
    let is_last = bitset_mem t offset in
    let data_rev =
      List.fold_left
        (fun acc bit ->
          let data_idx = (chunk_index * slots_per_chunk) + (bit - 1) in
          if
            Compare.Int.(data_idx < number_of_data_bits)
            && bitset_mem t (offset + bit)
          then data_idx :: acc
          else acc)
        data_rev
        slots_per_chunk_list
    in
    let next_offset = offset + bits_per_chunk in
    if is_last then return (data_rev, next_offset)
    else
      decode_chunks ~offset:next_offset ~chunk_index:(chunk_index + 1) ~data_rev
  in
  let rec decode_lags lag_index offset acc_rev =
    if Compare.Int.(lag_index >= number_of_lags) then
      let+ () =
        error_unless
          Compare.Int.(Bitset.occupied_size_in_bits t <= offset)
          (Dal_invalid_attestation_bitset t)
      in
      List.rev acc_rev
    else if bitset_mem t lag_index then
      let* data_rev, next_offset =
        decode_chunks ~offset ~chunk_index:0 ~data_rev:[]
      in
      decode_lags
        (lag_index + 1)
        next_offset
        ((lag_index, List.rev data_rev) :: acc_rev)
    else decode_lags (lag_index + 1) offset acc_rev
  in
  decode_lags 0 number_of_lags []

let decode t ~number_of_slots ~number_of_lags =
  let open Result_syntax in
  let+ raw =
    decode_raw
      t
      ~number_of_data_bits:(number_of_data_bits ~number_of_slots)
      ~number_of_lags
  in
  List.map
    (fun (lag_index, data_indices) ->
      let row_slot_indices, col_slot_indices = split_dimensions data_indices in
      {lag_index; row_slot_indices; col_slot_indices})
    raw

(* Set the data bit at [data_index] in a given lag in the encoded bitset.
   [bitset] is the full attestations bitset.
   [number_of_data_bits] is the width of a lag's data section.
   [lag_index] is the index of the attestation lag (0-based).
   [number_of_lags] is the total number of lags.
   Returns the updated attestations bitset (unchanged if the indices are out of
   bounds or the bitset is malformed).

   This only sets bits (never clears them), so transitions are:
   - Empty -> Non-empty (slow path: inserts attestation data)
   - Non-empty -> Non-empty (fast path: sets bit in place) *)
let commit_data_index bitset ~number_of_data_bits ~number_of_lags ~lag_index
    data_index =
  let open Result_syntax in
  (* Write chunk data for a lag at [offset_start] into [bitset].
   [data_indices] is a list of attested data indices.
   [chunks_needed] is the number of chunks to allocate.
   Sets the [is_last] bit on the last chunk and each data bit.
   Does NOT clear the potentially already existing [is_last] bits.
   Does NOT set the prefix bit — the caller must do that. *)
  let write_lag_data bitset ~offset_start ~chunks_needed data_indices =
    let result =
      bitset_add bitset (offset_start + ((chunks_needed - 1) * bits_per_chunk))
    in
    List.fold_left
      (fun acc data_index ->
        bitset_add acc (data_bit_position ~offset_start ~data_index))
      result
      data_indices
  in
  let is_non_empty_at idx = bitset_mem bitset idx in
  let chunk_index = data_index / slots_per_chunk in
  let chunks_needed = chunk_index + 1 in
  let commit_result =
    let* () =
      error_unless
        Compare.Int.(lag_index >= 0 && lag_index < number_of_lags)
        (Dal_invalid_read_of_attestation_bitset (Lag_index lag_index))
    in
    let* () =
      error_unless
        Compare.Int.(data_index >= 0 && data_index < number_of_data_bits)
        (Dal_invalid_read_of_attestation_bitset (Slot_index data_index))
    in
    if is_non_empty_at lag_index then
      let* lag_data =
        find_lag_data bitset ~number_of_data_bits ~number_of_lags ~lag_index
      in
      match lag_data with
      | None ->
          tzfail (Dal_invalid_read_of_attestation_bitset (Lag_index lag_index))
      | Some {offset_start; nb_chunks; offset_after} ->
          if Compare.Int.(chunk_index < nb_chunks) then
            (* Fast path: data index is within existing chunks. *)
            return
              (bitset_add bitset (data_bit_position ~offset_start ~data_index))
          else
            (* Extend the lag with extra chunks. *)
            let extra_chunks = chunks_needed - nb_chunks in
            let shift = extra_chunks * bits_per_chunk in
            let result = shift_bits_after bitset ~from:offset_after ~shift in
            let result =
              (* The previously last chunk is not the last anymore. *)
              bitset_remove
                result
                (offset_start + ((nb_chunks - 1) * bits_per_chunk))
            in
            return
              (write_lag_data result ~offset_start ~chunks_needed [data_index])
    else
      (* Lag is empty: insert its chunks in order. *)
      let* insertion_point =
        data_offset_before_lag
          bitset
          ~number_of_data_bits
          ~number_of_lags
          ~lag_index
      in
      let shift = chunks_needed * bits_per_chunk in
      let result = shift_bits_after bitset ~from:insertion_point ~shift in
      (* The lag index is not empty anymore, so one has to update the prefix. *)
      let result = bitset_add result lag_index in
      return
        (write_lag_data
           result
           ~offset_start:insertion_point
           ~chunks_needed
           [data_index])
  in
  match commit_result with Ok bitset -> bitset | Error _ -> bitset

let commit bitset ~number_of_slots ~number_of_lags ~lag_index ~dimension
    slot_index =
  let slot = Dal_slot_index_repr.to_int slot_index in
  commit_data_index
    bitset
    ~number_of_data_bits:(number_of_data_bits ~number_of_slots)
    ~number_of_lags
    ~lag_index
    (data_index ~dimension slot)

let occupied_size_in_bits = Bitset.occupied_size_in_bits

let expected_max_size_in_bits ~number_of_slots ~number_of_lags =
  (* [number_of_lags] for the prefix and [number_of_lags] chunks of 8 bits. *)
  let max_chunks =
    max_chunks ~number_of_data_bits:(number_of_data_bits ~number_of_slots)
  in
  number_of_lags + (number_of_lags * max_chunks * bits_per_chunk)

let weight t = Bitset.cardinal t

(** Type alias for use in submodules. *)
type attestation = t

(** Slot availability represents the protocol's attestation result for a block.
    Unlike an attestation, it carries a single bit per slot (available or not),
    so it uses one data bit per slot in the shared chunk encoding. *)
module Slot_availability = struct
  type nonrec t = t

  let empty = empty

  let encoding = encoding

  let rpc_arg = rpc_arg

  let is_attested t ~number_of_slots ~number_of_lags ~lag_index slot_index =
    let slot = Dal_slot_index_repr.to_int slot_index in
    is_data_index_attested
      t
      ~number_of_data_bits:number_of_slots
      ~number_of_lags
      ~lag_index
      slot

  let commit t ~number_of_slots ~number_of_lags ~lag_index slot_index =
    let slot = Dal_slot_index_repr.to_int slot_index in
    commit_data_index
      t
      ~number_of_data_bits:number_of_slots
      ~number_of_lags
      ~lag_index
      slot

  (* The decoded representation of the available slots for a given lag_index.
     Unlike {!unfolded_lag_attestation}, availability is a single bitset (one bit
     per slot), so there is no per-dimension split. *)
  type unfolded_lag_slot_availability = {
    lag_index : int;
    slot_indices : int list;
  }

  let unfolded_lag_slot_availability_encoding =
    let open Data_encoding in
    conv
      (fun {lag_index; slot_indices} -> (lag_index, slot_indices))
      (fun (lag_index, slot_indices) -> {lag_index; slot_indices})
      (obj2 (req "lag_index" int31) (req "slot_indices" (list int31)))

  let decode t ~number_of_slots ~number_of_lags =
    let open Result_syntax in
    let+ raw =
      decode_raw t ~number_of_data_bits:number_of_slots ~number_of_lags
    in
    List.map (fun (lag_index, slot_indices) -> {lag_index; slot_indices}) raw
end

module Accountability = struct
  type attested_slots = t

  module SlotMap = Dal_slot_index_repr.Map
  module PublishedLevelMap = Raw_level_repr.Map
  (* the keys represent published levels *)

  let empty_attester_set = Implicit_account_repr.Set.empty

  (* During a single block we record, per slot, the delegates that set the row
     bit and those that set the column bit. The two are tracked independently
     (design §3): a delegate that holds all its rows but is missing a column
     contributes to [row_attesters] only. *)
  type slot_attestation_info = {
    row_attesters : Implicit_account_repr.Set.t;
    col_attesters : Implicit_account_repr.Set.t;
  }

  type t = {
    shard_attestations : slot_attestation_info SlotMap.t PublishedLevelMap.t;
    number_of_slots : int;
    number_of_lags : int;
  }

  let init ~number_of_slots ~number_of_lags =
    {
      shard_attestations = PublishedLevelMap.empty;
      number_of_slots;
      number_of_lags;
    }

  let get_shard_attestations t = t.shard_attestations

  let empty_info =
    {row_attesters = empty_attester_set; col_attesters = empty_attester_set}

  let add_attester delegate dimension info =
    match dimension with
    | Row ->
        {
          info with
          row_attesters =
            Implicit_account_repr.Set.add delegate info.row_attesters;
        }
    | Col ->
        {
          info with
          col_attesters =
            Implicit_account_repr.Set.add delegate info.col_attesters;
        }

  let record_number_of_attested_shards t ~number_of_slots ~attestation_lag ~lags
      ~delegate ~attested_level delegate_attested_slots
      committee_level_to_line_count =
    let open Result_syntax in
    let record_slot published_level_map ~published_level ~slot_index ~dimension
        =
      PublishedLevelMap.update
        published_level
        (function
          | None ->
              Some
                (SlotMap.singleton
                   slot_index
                   (add_attester delegate dimension empty_info))
          | Some slot_map ->
              Some
                (SlotMap.update
                   slot_index
                   (function
                     | None -> Some (add_attester delegate dimension empty_info)
                     | Some info -> Some (add_attester delegate dimension info))
                   slot_map))
        published_level_map
    in
    let number_of_lags = List.length lags in
    let* decoded_lags =
      decode delegate_attested_slots ~number_of_slots ~number_of_lags
    in
    let published_level_map =
      List.fold_left
        (fun published_level_map
             {lag_index; row_slot_indices; col_slot_indices}
           ->
          match List.nth lags lag_index with
          | None -> published_level_map
          | Some lag -> (
              match Raw_level_repr.sub attested_level lag with
              | None -> published_level_map
              | Some published_level ->
                  let committee_level =
                    Raw_level_repr.add published_level (attestation_lag - 1)
                  in
                  let number_of_delegate_lines =
                    match
                      Raw_level_repr.Map.find
                        committee_level
                        committee_level_to_line_count
                    with
                    | None -> 0
                    | Some v -> v
                  in
                  if Compare.Int.(number_of_delegate_lines > 0) then
                    let record_dimension published_level_map ~dimension
                        slot_indices =
                      List.fold_left
                        (fun published_level_map slot_idx ->
                          match
                            Dal_slot_index_repr.of_int_opt
                              ~number_of_slots
                              slot_idx
                          with
                          | None -> published_level_map
                          | Some slot_index ->
                              record_slot
                                published_level_map
                                ~published_level
                                ~slot_index
                                ~dimension)
                        published_level_map
                        slot_indices
                    in
                    let published_level_map =
                      record_dimension
                        published_level_map
                        ~dimension:Row
                        row_slot_indices
                    in
                    record_dimension
                      published_level_map
                      ~dimension:Col
                      col_slot_indices
                  else published_level_map))
        t.shard_attestations
        decoded_lags
    in
    return {t with shard_attestations = published_level_map}

  (* Given a dimension encoded as [number_of_shards] (attestable) lines and for
     which [attested_shards] are attested by the bakers. The dimension clears
     IFF at least [threshold] % of those lines are attested.

     On rationals, the condition above means:

       attested_shards / number_of_shards >= threshold / 100,

     which is equivalent, on rationals, to:

       attested_shards >= (threshold * number_of_shards) / 100

     Below we do the computation of the right-hand side,
     [threshold_number_of_shards], on integers. Therefore, the real threshold is
     actually smaller. *)
  let is_threshold_reached ~threshold ~number_of_shards ~attested_shards =
    Compare.Int.(attested_shards >= threshold * number_of_shards / 100)

  (* The recorded information for one dimension of one slot: who attested that
     dimension, and the total committee *stake* they carry between them
     ([attested_stake] = Σ σ_a over [attesters]; availability-accounting.md /
     design §3). Each delegate counts at its stake, never at its ~k·σ
     assigned-line coverage — so a single large staker cannot vouch beyond its
     stake (the union of covered lines was unsound: a whale of stake ≥ 1/k is
     assigned every line). [attested_stake] is derived from [attesters] and the
     committee's per-delegate stake weights; see {!stake_sum}. *)
  type dimension_status = {
    attesters : Implicit_account_repr.Set.t;
    attested_stake : int64;
  }

  let empty_dimension_status =
    {attesters = empty_attester_set; attested_stake = 0L}

  (* Informational coverage summary stored in the skip-list cell: a dimension's
     attested-stake fraction in basis points (0..[coverage_bps_denom]). The two
     dimensions are summed, so the cell's denominator is [2 * coverage_bps_denom]
     — small enough for the cell's [uint16] fields. It is a human-facing stat
     only; the availability verdict is [is_proto_attested]. *)
  let coverage_bps_denom = 10_000

  let stake_coverage_bps ~total_stake ~attested_stake =
    if Compare.Int64.(total_stake <= 0L) then 0
    else
      Z.to_int
        (Z.div
           (Z.mul (Z.of_int64 attested_stake) (Z.of_int coverage_bps_denom))
           (Z.of_int64 total_stake))

  (* [attested_stake] clears a dimension IFF it is at least [threshold]% of the
     total committee stake: [attested_stake >= threshold * total_stake / 100],
     rewritten as [100 * attested_stake >= threshold * total_stake] and evaluated
     over [Z] to avoid Int64 overflow at mutez-scale weights. A committee with no
     stake ([total_stake <= 0]) is never attested. *)
  let stake_threshold_reached ~threshold ~total_stake ~attested_stake =
    Compare.Int64.(total_stake > 0L)
    && Compare.Z.(
         Z.mul (Z.of_int64 attested_stake) (Z.of_int 100)
         >= Z.mul (Z.of_int threshold) (Z.of_int64 total_stake))

  type attestation_status = {
    rows : dimension_status;
    cols : dimension_status;
    is_proto_attested : bool;
        (** [true] IFF *both* dimensions cleared their stake threshold (design §3:
            availability inherits the AND). *)
    attesters : Implicit_account_repr.Set.t;
        (** Union of the row and column attesters (used for DAL participation
            and the skip-list cell). *)
    attested_shards : int;
        (** Informational stake-coverage summary (skip-list cell): the two
            dimensions' attested-stake fractions in basis points, summed
            ([stake_coverage_bps rows + stake_coverage_bps cols],
            0..[2 * coverage_bps_denom]). Name kept from the KZG cell for shape
            parity; it no longer counts shards. *)
    total_shards : int;
        (** [2 * coverage_bps_denom] — the denominator of [attested_shards]
            (skip-list cell, informational). *)
  }

  let mk_status ~threshold_rows ~threshold_cols ~total_stake ~rows ~cols =
    let is_proto_attested =
      stake_threshold_reached
        ~threshold:threshold_rows
        ~total_stake
        ~attested_stake:rows.attested_stake
      && stake_threshold_reached
           ~threshold:threshold_cols
           ~total_stake
           ~attested_stake:cols.attested_stake
    in
    {
      rows;
      cols;
      is_proto_attested;
      attesters = Implicit_account_repr.Set.union rows.attesters cols.attesters;
      attested_shards =
        stake_coverage_bps ~total_stake ~attested_stake:rows.attested_stake
        + stake_coverage_bps ~total_stake ~attested_stake:cols.attested_stake;
      total_shards = 2 * coverage_bps_denom;
    }

  let empty_status =
    {
      rows = empty_dimension_status;
      cols = empty_dimension_status;
      is_proto_attested = false;
      attesters = empty_attester_set;
      attested_shards = 0;
      total_shards = 2 * coverage_bps_denom;
    }

  type history =
    attestation_status Dal_slot_index_repr.Map.t Raw_level_repr.Map.t

  let empty_history = Raw_level_repr.Map.empty

  (** {2 Bitset-based storage types}

      These types support a more compact storage format where attestations
      are represented as bitsets indexed by delegate position in the cycle's
      stake distribution. *)

  (** A pair of bitsets representing the row- and column-bit attesters for a
      single slot. Bit [i] is set if the delegate at position [i] (in the
      cycle's stake distribution) attested that dimension. *)
  type slot_attestation_bitsets = {row_bitset : Bitset.t; col_bitset : Bitset.t}

  (** Compressed representation of the attestation history, using bitsets
      instead of explicit attester sets. *)
  type packed_history = slot_attestation_bitsets SlotMap.t PublishedLevelMap.t

  (** [attesters_to_bitset ~ordered_delegates ~attesters] converts a set
    of attester public key hashes to a bitset representation.

    Each bit in the result corresponds to a delegate's position in the cycle's
    stake distribution. Bit [i] is set if the delegate at position [i] is in the
    [attesters] set. *)
  let attesters_to_bitset ~ordered_delegates ~attesters =
    (* Build index map: delegate -> index *)
    let delegate_to_index =
      List.fold_left_i
        (fun i acc delegate -> Implicit_account_repr.Map.add delegate i acc)
        Implicit_account_repr.Map.empty
        ordered_delegates
    in
    (* Set bits for attesters *)
    Implicit_account_repr.Set.fold
      (fun attester acc ->
        match Implicit_account_repr.Map.find attester delegate_to_index with
        | Some i -> (
            (* Set bit at index i *)
            match Bitset.add acc i with
            | Ok bs -> bs
            | Error _ ->
                (* index cannot be negative *)
                assert false)
        | None ->
            (* by construction only bakers in the distribution can attest *)
            assert false)
      attesters
      Bitset.empty

  (** [bitset_to_attesters ~ordered_delegates ~bitset] converts a bitset
    representation back to a set of attester public key hashes. *)
  let bitset_to_attesters ~ordered_delegates ~bitset =
    (* Build set from bitset indices *)
    List.fold_left_i
      (fun i acc delegate ->
        let is_set =
          match Bitset.mem bitset i with
          | Ok b -> b
          | Error _ -> (* [i] cannot be negative *) assert false
        in
        if is_set then Implicit_account_repr.Set.add delegate acc else acc)
      Implicit_account_repr.Set.empty
      ordered_delegates

  (** [attested_shards ~delegate_to_shard_count ~attesters] calculates the
      total number of attested lines for a given set of attesters.

      For each attester in [attesters], looks up its line count in
      [delegate_to_shard_count] and sums them. *)
  let attested_shards ~delegate_to_shard_count ~attesters =
    (* Sum lines for delegates with bit set *)
    Implicit_account_repr.Set.fold
      (fun delegate acc ->
        let shard_count =
          match
            Implicit_account_repr.Map.find delegate delegate_to_shard_count
          with
          | None -> 0
          | Some n -> n
        in
        acc + shard_count)
      attesters
      0

  (** [stake_sum ~delegate_to_stake ~attesters] is the total committee stake
      carried by [attesters]: Σ_{a∈attesters} delegate_to_stake[a] (0 for a
      delegate absent from the map). This is the per-dimension numerator of the
      availability threshold (availability-accounting.md): each delegate counts
      at its stake, so no delegate can vouch beyond its stake. *)
  let stake_sum ~delegate_to_stake ~attesters =
    Implicit_account_repr.Set.fold
      (fun delegate acc ->
        match Implicit_account_repr.Map.find delegate delegate_to_stake with
        | None -> acc
        | Some weight -> Int64.add acc weight)
      attesters
      0L

  (** [bitset_to_attestation_status ~threshold_rows ~threshold_cols ~total_stake
      ~row_bitset ~col_bitset ~ordered_delegates ~delegate_to_stake] reconstructs
      an {!attestation_status} from the per-dimension attester bitsets,
      recomputing each dimension's attested stake from the committee's
      per-delegate stake weights. *)
  let bitset_to_attestation_status ~threshold_rows ~threshold_cols ~total_stake
      ~row_bitset ~col_bitset ~ordered_delegates ~delegate_to_stake =
    let dimension_status bitset =
      let attesters = bitset_to_attesters ~ordered_delegates ~bitset in
      {attesters; attested_stake = stake_sum ~delegate_to_stake ~attesters}
    in
    let rows = dimension_status row_bitset in
    let cols = dimension_status col_bitset in
    mk_status ~threshold_rows ~threshold_cols ~total_stake ~rows ~cols

  (** [attestation_status_to_bitsets ~ordered_delegates attestation_status]
      converts an {!attestation_status} to its per-dimension bitset
      representation. *)
  let attestation_status_to_bitsets ~ordered_delegates attestation_status =
    {
      row_bitset =
        attesters_to_bitset
          ~ordered_delegates
          ~attesters:attestation_status.rows.attesters;
      col_bitset =
        attesters_to_bitset
          ~ordered_delegates
          ~attesters:attestation_status.cols.attesters;
    }

  (** [levels_of_packed_history h] returns the list of published levels present
      in the packed history [h]. *)
  let levels_of_packed_history h =
    Raw_level_repr.Map.fold (fun level _ acc -> level :: acc) h []

  (** Precondition: all published levels in [history] must have an entry in
      [committee_level_map] and the corresponding committee level must have an
      entry in [ordered_delegates_for_level].  *)
  let unpack_history ~delegate_to_stake ~total_stake
      ~ordered_delegates_for_level ~threshold_rows ~threshold_cols
      ~committee_level_map stored_history =
    PublishedLevelMap.(
      fold
        (fun published_level history_of_level decoded_history ->
          let committee_level =
            match
              Raw_level_repr.Map.find published_level committee_level_map
            with
            | None ->
                (* The precondition ensures that we always have an entry for
                   levels of [committee_level_map] *)
                assert false
            | Some level -> level
          in
          let ordered_delegates =
            match ordered_delegates_for_level ~committee_level with
            | None ->
                (* The precondition ensures that we always have an entry for
                   levels of the [stored_history] *)
                assert false
            | Some ordered_delegates -> ordered_delegates
          in
          let delegate_to_stake =
            match Raw_level_repr.Map.find committee_level delegate_to_stake with
            | None -> Implicit_account_repr.Map.empty
            | Some map -> map
          in
          let total_stake =
            match Raw_level_repr.Map.find committee_level total_stake with
            | None -> 0L
            | Some w -> w
          in
          let decoded_history_of_level =
            Dal_slot_index_repr.Map.(
              fold
                (fun slot_index {row_bitset; col_bitset} acc ->
                  let attestation_status =
                    bitset_to_attestation_status
                      ~threshold_rows
                      ~threshold_cols
                      ~total_stake
                      ~row_bitset
                      ~col_bitset
                      ~ordered_delegates
                      ~delegate_to_stake
                  in
                  add slot_index attestation_status acc)
                history_of_level
                empty)
          in
          add published_level decoded_history_of_level decoded_history)
        stored_history
        empty)

  (** [pack_history ~ordered_delegates_for_level ~committee_level_map history]
      converts an unpacked {!history} into a {!packed_history}.

      Precondition: all published levels in [history] must have an entry in
      [committee_level_map] and the corresponding committee level must have an
      entry in [ordered_delegates_for_level].  *)
  let pack_history ~ordered_delegates_for_level ~committee_level_map history =
    PublishedLevelMap.(
      fold
        (fun published_level history_of_level history ->
          let committee_level =
            match
              Raw_level_repr.Map.find published_level committee_level_map
            with
            | None ->
                (* The precondition ensures that we always have an entry for
                 levels of [committee_level_map] *)
                assert false
            | Some level -> level
          in
          let ordered_delegates =
            match ordered_delegates_for_level ~committee_level with
            | None ->
                (* The precondition ensures that we always have an entry for
                   levels of [history] *)
                assert false
            | Some ordered_delegates -> ordered_delegates
          in
          let encoded_history_of_level =
            Dal_slot_index_repr.Map.(
              fold
                (fun slot_index status acc ->
                  let bitsets =
                    attestation_status_to_bitsets ~ordered_delegates status
                  in
                  add slot_index bitsets acc)
                history_of_level
                empty)
          in
          add published_level encoded_history_of_level history)
        history
        empty)

  (** Encoding for a single slot's per-dimension attestation bitsets. *)
  let slot_attestation_encoding =
    let open Data_encoding in
    conv
      (fun {row_bitset; col_bitset} -> (row_bitset, col_bitset))
      (fun (row_bitset, col_bitset) -> {row_bitset; col_bitset})
      (obj2 (req "row" Bitset.encoding) (req "col" Bitset.encoding))

  (** Encoding for a single level's attestation data: a list of
      (slot_index, bitsets) pairs. *)
  let level_attestations_encoding =
    let open Data_encoding in
    conv
      (fun m -> Dal_slot_index_repr.Map.bindings m)
      (fun bindings ->
        List.fold_left
          (fun m (k, v) -> Dal_slot_index_repr.Map.add k v m)
          Dal_slot_index_repr.Map.empty
          bindings)
      (list (tup2 Dal_slot_index_repr.encoding slot_attestation_encoding))

  (** Encoding for {!packed_history}: a list of
      (published_level, level_attestations) pairs. *)
  let packed_history_encoding =
    let open Data_encoding in
    conv
      (fun m -> Raw_level_repr.Map.bindings m)
      (fun bindings ->
        List.fold_left
          (fun m (k, v) -> Raw_level_repr.Map.add k v m)
          Raw_level_repr.Map.empty
          bindings)
      (list (tup2 Raw_level_repr.encoding level_attestations_encoding))
end

module Dal_dependent_signing = struct
  module HashModule =
    Blake2B.Make
      (Base58)
      (struct
        let name = "DAL attestations hash"

        let title = "DAL attestations hash"

        let b58check_prefix = "\056\012\165" (* dba(53) *)

        let size = Some 32
      end)

  (* Computes the hash of the public keys, the message [op] and the DAL attestation slot.
     This hash is used as a weight for the companion key and companion signature
     in the aggregated linear combinations, in [aggregate_pk] and [aggregate_sig]. *)
  let weight ~consensus_pk ~companion_pk ~op t =
    let consensus_bytes =
      Bls.Public_key.hash consensus_pk |> Bls.Public_key_hash.to_bytes
    in
    let companion_bytes =
      Bls.Public_key.hash companion_pk |> Bls.Public_key_hash.to_bytes
    in
    let bitset_bytes = Z.to_bits (to_z t) |> Bytes.of_string in
    HashModule.(
      hash_bytes [consensus_bytes; companion_bytes; op; bitset_bytes]
      |> to_bytes)
    |> Bytes.to_string |> Z.of_bits

  (* Computes [(weight t) * companion_agg + consensus_agg].

     Produces the same result but is faster than calling
     [aggregate_weighted_opt
       [(weight t, companion_agg); (Z.one, consensus_agg)]]. *)
  let aggregate ~subgroup_check ~aggregate_opt ~aggregate_weighted_opt
      ~consensus_pk ~companion_pk ~consensus_agg ~companion_agg ~op t =
    let subgroup_check = Some subgroup_check in
    let z = weight ~consensus_pk ~companion_pk ~op t in
    let weighted_companion_opt =
      aggregate_weighted_opt ?subgroup_check [(z, companion_agg)]
    in
    Option.bind weighted_companion_opt (fun weighted_companion ->
        aggregate_opt ?subgroup_check [weighted_companion; consensus_agg])

  let aggregate_pk ~subgroup_check ~consensus_pk ~companion_pk ~op t =
    aggregate
      ~subgroup_check
      ~aggregate_opt:Bls.aggregate_public_key_opt
      ~aggregate_weighted_opt:Bls.aggregate_public_key_weighted_opt
      ~consensus_pk
      ~companion_pk
      ~consensus_agg:consensus_pk
      ~companion_agg:companion_pk
      ~op
      t

  let aggregate_sig ~subgroup_check ~consensus_pk ~companion_pk ~consensus_sig
      ~companion_sig ~op t =
    aggregate
      ~subgroup_check
      ~aggregate_opt:Bls.aggregate_signature_opt
      ~aggregate_weighted_opt:Bls.aggregate_signature_weighted_opt
      ~consensus_pk
      ~companion_pk
      ~consensus_agg:consensus_sig
      ~companion_agg:companion_sig
      ~op
      t
end

module Internal_for_tests = struct
  let of_z = Bitset.from_z

  let attesters_to_bitset = Accountability.attesters_to_bitset

  let bitset_to_attesters = Accountability.bitset_to_attesters

  let attested_shards = Accountability.attested_shards

  (* Build an {!Accountability.attestation_status} with the derived fields set
     explicitly — used by skip-list / encoding tests that only read
     [is_proto_attested] / [attested_shards] / [total_shards]. The per-dimension
     breakdown is set consistently (rows carry the attesters; [attested_shards] is
     stored verbatim as the informational coverage summary). *)
  let make_attestation_status ~is_proto_attested ~attested_shards:attested_n
      ~total_shards:total_n ~attesters =
    let rows =
      Accountability.{attesters; attested_stake = Int64.of_int attested_n}
    in
    let cols =
      Accountability.
        {attesters = Implicit_account_repr.Set.empty; attested_stake = 0L}
    in
    Accountability.
      {
        rows;
        cols;
        is_proto_attested;
        attesters;
        attested_shards = attested_n;
        total_shards = total_n;
      }

  let to_z = to_z
end
