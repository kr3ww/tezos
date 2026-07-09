(*****************************************************************************)
(*                                                                           *)
(* SPDX-License-Identifier: MIT                                              *)
(* Copyright (c) 2025 Nomadic Labs, <contact@nomadic-labs.com>               *)
(*                                                                           *)
(*****************************************************************************)

(** Multiple attestations representation for the data-availability layer.

    {1 Overview}

    This module manages groups of multiple DAL attestations at different
    attestation lags. An attestation lag represents the difference between the
    attested level of a slot and its published level.

    The structure stores a fixed number of attestations, determined by
    [number_of_lags]. Each attestation is indexed by [lag_index] (0-based) and
    is a bitset encoding which slots are attested at a particular level. The
    slots' (published) level is implicit (it is obtained as "attested level"
    minus the lag corresponding to the given lag index), and is not relevant for
    this module.

    {1 Encoding}

    The encoding uses a compact bitset representation that minimizes space
    when small slot indices are attested:

    {2 Bitset structure}

    The bitset is stored as an integer, with bit positions starting at 0 (LSB).
    The structure is:

    - {b Prefix} ([number_of_lags] bits at positions 0 to [number_of_lags-1]):
    Indicates which attestations are non-empty. Bit [i] corresponds to lag
    index [i]. If bit [i] = 1, the attestation at lag index [i] is non-empty.
    We call this a "prefix" because it logically comes first in the structure,
    even though it occupies the {i lowest} bit positions.

    - {b Data section} (starting at bit position [number_of_lags]): For each
    non-empty attestation (in order from lag index [0] to [number_of_lags-1]),
    a sequence of 8-bit chunks is stored:
    - bit 0 of each chunk is an {b is_last} flag (1 iff this is the last chunk
      for the current lag).
    - bits 1..7 encode slots, with the first chunk covering slots 0..6, the
      next chunk slots 7..13, etc.
    Empty attestations are not stored in the data section.

    - {b Empty case}: An empty bitset (value 0) represents the case where all
    attestations are empty.

    {3 Example}

    For [number_of_lags = 4] and [number_of_slots = 160]:
    - Attestation at lag index 0: empty
    - Attestation at lag index 1: slots 1 and 5 attested
    - Attestation at lag index 2: empty
    - Attestation at lag index 3: slots 0 and 11 attested

    The prefix has bits 1 and 3 set. The data section contains:
    - Lag 1: one chunk (is_last=1) with slot bits for 0..6, where 1 and 5 are set.
    - Lag 3: two chunks with slot bits for 0..6 and 7..13 respectively, where 0 and 11 are set.

{v
00100001 00000010 01000101    1010
<- lag 3 data --> <-lag 1>    <-->
  (16 bits)       (8 bits)    prefix
  slots 0, 11     slots 1, 5  lags 1, 3
v}

The order of the bits is:
{v
[slot13]...[slot7][is_last] [slot6]...[slot0][is_last] [slot6]...[slot0][is_last] [lag3]...[lag0]
<-------------- lag 3 data (2 chunks) ---------------> <---- lag 1 (1 chunk) ---> <-- prefix --->
v}
    *)

type t = private Bitset.t

type error += Dal_invalid_attestation_bitset of Bitset.t

(** The size of the encoding is not bounded. However, the size of a DAL
    attestations bitset is checked during validation of an attestation; and
    there is a bound on the size of a generic operation. *)
val encoding : t Data_encoding.t

(** RPC path argument for parsing a DAL attestation bitset from a
    decimal integer string in URL paths. *)
val rpc_arg : t RPC_arg.t

(** [empty] returns an empty attestation structure where all slots at all lags
    are marked as unavailable. *)
val empty : t

(** [is_empty t] returns [true] if all attestations at all lags are empty. *)
val is_empty : t -> bool

(** [is_empty_at_lag_index t] returns [true] if the attestation at [lag_index]
    is empty. *)
val is_empty_at_lag_index : t -> lag_index:int -> bool

(** The two dimensions of the encoded square [Z] a delegate attests
    independently (ZODA, design §3): [Row] (its assigned rows verified against
    [row_root]) and [Col] (its assigned columns verified against [col_root]). A
    DAL attestation carries one bit per slot per dimension. *)
type dimension = Row | Col

val dimension_encoding : dimension Data_encoding.t

(** [is_attested t ~number_of_slots ~number_of_lags ~lag_index ~dimension
    slot_index] returns [true] if the attestation at [lag_index] commits that
    the [dimension] of the slot at [slot_index] is available. [lag_index] must
    satisfy [0 <= lag_index < number_of_lags], and [slot_index] must satisfy
    [0 <= slot_index < number_of_slots]. *)
val is_attested :
  t ->
  number_of_slots:int ->
  number_of_lags:int ->
  lag_index:int ->
  dimension:dimension ->
  Dal_slot_index_repr.t ->
  bool

(** The decoded representation of the slots attested for a given lag_index,
    split per dimension. *)
type unfolded_lag_attestation = {
  lag_index : int;
  row_slot_indices : int list;
  col_slot_indices : int list;
}

val unfolded_lag_attestation_encoding : unfolded_lag_attestation Data_encoding.t

(** [decode t ~number_of_slots ~number_of_lags] decodes the attestation bitset
    [t] into an explicit representation. Returns a list of
    [unfolded_lag_attestation], one entry per non-empty lag, in increasing lag
    order. [row_slot_indices] (resp. [col_slot_indices]) contains the slot
    indices whose row (resp. column) bit is set for that lag, in increasing
    order. Empty lags are omitted from the result.
    Fails with [Dal_invalid_attestation_bitset] if [t] is malformed. *)
val decode :
  t ->
  number_of_slots:int ->
  number_of_lags:int ->
  unfolded_lag_attestation list tzresult

(** [commit t ~number_of_slots ~number_of_lags ~lag_index ~dimension slot_index]
    commits into the attestation at [lag_index] that the [dimension] of the slot
    [slot_index] is available. [lag_index] must satisfy [0 <= lag_index <
    number_of_lags], and [slot_index] must satisfy [0 <= slot_index <
    number_of_slots]. *)
val commit :
  t ->
  number_of_slots:int ->
  number_of_lags:int ->
  lag_index:int ->
  dimension:dimension ->
  Dal_slot_index_repr.t ->
  t

(** [occupied_size_in_bits v] returns the size in bits of [v]. *)
val occupied_size_in_bits : t -> int

(** [expected_max_size_in_bits ~number_of_slots ~number_of_lags] returns the
    maximum size (in bits) of a [t] value. *)
val expected_max_size_in_bits : number_of_slots:int -> number_of_lags:int -> int

val weight : t -> int

(** Type alias for use in submodules. *)
type attestation = t

(** Slot availability represents the protocol's attestation result for a block.

    This wraps {!t} but is kept as a separate module to allow for potential
    interface differences between attestations in operations and attestation
    results in block metadata. *)
module Slot_availability : sig
  (** The slot availability type. Currently identical to {!t}. *)
  type t = private Bitset.t

  (** [empty] is the empty slot availability. *)
  val empty : t

  (** [encoding] is the data encoding for slot availability (bitset). *)
  val encoding : t Data_encoding.t

  (** [rpc_arg] parses a slot-availability bitset from a decimal integer in an
      RPC path. *)
  val rpc_arg : t RPC_arg.t

  (** [is_attested t ~number_of_slots ~number_of_lags ~lag_index slot_index]
      returns [true] if the attestation at [lag_index] commits that the slot at
      [slot_index] is available. [lag_index] must satisfy [0 <= lag_index <
      number_of_lags], and [slot_index] must satisfy [0 <= slot_index <
      number_of_slots]. *)
  val is_attested :
    t ->
    number_of_slots:int ->
    number_of_lags:int ->
    lag_index:int ->
    Dal_slot_index_repr.t ->
    bool

  (** [commit t ~number_of_slots ~number_of_lags ~lag_index slot_index] commits
      into the attestation at [lag_index] that the slot [slot_index] is
      available. [lag_index] must satisfy [0 <= lag_index < number_of_lags],
      and [slot_index] must satisfy [0 <= slot_index < number_of_slots]. *)
  val commit :
    t ->
    number_of_slots:int ->
    number_of_lags:int ->
    lag_index:int ->
    Dal_slot_index_repr.t ->
    t

  (** The decoded representation of the available slots for a given [lag_index].
      Unlike {!unfolded_lag_attestation}, availability is a single bitset (one
      bit per slot), so there is no per-dimension split. *)
  type unfolded_lag_slot_availability = {
    lag_index : int;
    slot_indices : int list;
  }

  val unfolded_lag_slot_availability_encoding :
    unfolded_lag_slot_availability Data_encoding.t

  (** [decode t ~number_of_slots ~number_of_lags] decodes the slot-availability
      bitset into the list of {!unfolded_lag_slot_availability}, one entry per
      non-empty lag, in increasing lag order. *)
  val decode :
    t ->
    number_of_slots:int ->
    number_of_lags:int ->
    unfolded_lag_slot_availability list tzresult
end

(** This module records the per-dimension line attestations (ZODA, design §3).

    For each attester, a number of lines is associated (the same in each
    dimension, by the symmetric committee assignment). For each slot (see
    {!type:t}) we record, independently for the row and the column dimension,
    which attesters deemed that dimension available and the total number of
    lines they cover.

    This information is used at the end of block finalisation to have the
    protocol declare a slot available IFF *both* dimensions clear their
    thresholds (the AND of design §3). *)
module Accountability : sig
  type attested_slots = t

  (** The data-structure used to record the line attestations. *)
  type t

  (** The recorded information for one slot during a single block: the
      delegates that set the row bit and those that set the column bit, tracked
      independently. *)
  type slot_attestation_info = {
    row_attesters : Implicit_account_repr.Set.t;
    col_attesters : Implicit_account_repr.Set.t;
  }

  (** The recorded information for one dimension of one slot: who attested that
      dimension, and the total committee {e stake} they carry between them
      ([attested_stake] = Σ σ_a over the attesters — see {!stake_sum}). Each
      delegate counts at its stake, not its ~k·σ assigned-line coverage
      (availability-accounting.md). *)
  type dimension_status = {
    attesters : Implicit_account_repr.Set.t;
    attested_stake : int64;
  }

  type attestation_status = {
    rows : dimension_status;  (** Row dimension. *)
    cols : dimension_status;  (** Column dimension. *)
    is_proto_attested : bool;
        (** [true] IFF *both* dimensions cleared their stake threshold (the AND of
            design §3: availability requires both row and column coverage). *)
    attesters : Implicit_account_repr.Set.t;
        (** Union of the row and column attesters (DAL participation and the
            skip-list cell). *)
    attested_shards : int;
        (** Informational stake-coverage summary (skip-list cell): the two
            dimensions' attested-stake fractions in basis points, summed. Name
            kept from the KZG cell for shape parity; no longer counts shards. *)
    total_shards : int;
        (** The denominator of [attested_shards] (skip-list cell,
            informational). *)
  }

  val empty_dimension_status : dimension_status

  (** [mk_status ~threshold_rows ~threshold_cols ~total_stake ~rows ~cols] builds
      an {!attestation_status}, computing [is_proto_attested] as
      [rows.attested_stake >= threshold_rows * total_stake / 100 AND
       cols.attested_stake >= threshold_cols * total_stake / 100] and the derived
      ([attesters], [attested_shards], [total_shards]) fields. [total_stake] is
      the total committee stake (the threshold denominator). *)
  val mk_status :
    threshold_rows:int ->
    threshold_cols:int ->
    total_stake:int64 ->
    rows:dimension_status ->
    cols:dimension_status ->
    attestation_status

  (** [empty_status] is the status of a slot no one has attested:
      [is_proto_attested = false]. *)
  val empty_status : attestation_status

  (** [init ~number_of_slots ~number_of_lags] initialises a new accountability
      data-structure with [number_of_slots] slots and [number_of_lags] lags, and
      where for every slot and lag, no line is available. *)
  val init : number_of_slots:int -> number_of_lags:int -> t

  (** [record_number_of_attested_shards t ~number_of_slots ~attestation_lag
      ~lags ~attested_level attested_slots line_counts] records, for all slots
      and dimensions declared available in [attested_slots], the attester among
      that (slot, dimension)'s attesters, gated on the attester having a positive
      line count at the committee level in [line_counts]. The attesters are
      accumulated into per-dimension sets, so calling this more than once for the
      same attester is idempotent; the attested stake is computed later from those
      sets (see {!stake_sum}). *)
  val record_number_of_attested_shards :
    t ->
    number_of_slots:int ->
    attestation_lag:int ->
    lags:int list ->
    delegate:Implicit_account_repr.t ->
    attested_level:Raw_level_repr.t ->
    attested_slots ->
    int Raw_level_repr.Map.t ->
    t tzresult

  (** [is_threshold_reached ~threshold ~number_of_shards ~attested_shards]
      returns [true] if [attested_shards] is sufficient to meet the attestation
      threshold for one dimension. The threshold is a percentage (e.g., 50 for
      50%) and [number_of_shards] is the total assigned lines for that
      dimension. *)
  val is_threshold_reached :
    threshold:int -> number_of_shards:int -> attested_shards:int -> bool

  (** [stake_sum ~delegate_to_stake ~attesters] is the total committee stake
      carried by [attesters] together — Σ_{a∈attesters} delegate_to_stake[a] (0
      for a delegate absent from the map). The per-dimension threshold numerator
      (availability-accounting.md): each delegate counts at its stake, so no
      delegate can vouch beyond its stake. *)
  val stake_sum :
    delegate_to_stake:int64 Implicit_account_repr.Map.t ->
    attesters:Implicit_account_repr.Set.t ->
    int64

  (** [get_shard_attestations t] returns the internal level map from the accountability
      data structure. The map is indexed by published level, and for each level
      contains a slot map with slot attestation information. *)
  val get_shard_attestations :
    t -> slot_attestation_info Dal_slot_index_repr.Map.t Raw_level_repr.Map.t

  (** The following type is used to persist attestation accountability
      across blocks in a sliding window indexed by absolute published level.

      This is separate from {!type:t} which is used during block application
      to accumulate attestations within a single block.

      Maps published level to slot index to attestation status and it represents
      a sliding window of attestation statuses.

      Invariant: Does not contain entries for published levels equal or smaller
      than [current_level - attestation_lag + 1]. *)
  type history =
    attestation_status Dal_slot_index_repr.Map.t Raw_level_repr.Map.t

  val empty_history : history

  (** Compressed representation of the attestation history, using bitsets
      instead of explicit attester sets. See {!unpack_history} and
      {!pack_history} for conversion functions. *)
  type packed_history

  (** Encoding for {!packed_history}. *)
  val packed_history_encoding : packed_history Data_encoding.t

  (** [levels_of_packed_history h] returns the list of published levels present
      in the packed history [h]. The order is not specified and should not be
      relied on. *)
  val levels_of_packed_history : packed_history -> Raw_level_repr.t list

  (** [unpack_history ~delegate_to_stake ~total_stake
      ~ordered_delegates_for_level ~threshold_rows ~threshold_cols
      ~committee_level_map packed_history] converts a compact bitset-based
      [packed_history] into the full map-based [history] representation,
      recomputing each dimension's attested stake from the committee's
      per-delegate stake weights.

      For each published level in the [packed_history]:
      - Looks up the committee level in [committee_level_map]
      - Retrieves the ordered list of delegates for that level
      - Converts each slot's attester bitsets back to a full [attestation_status]

      Parameters:
      - [delegate_to_stake]: Maps committee levels to per-delegate stake weights
      - [total_stake]: Maps committee levels to the total committee stake (the
        per-dimension threshold denominator; varies per cycle)
      - [ordered_delegates_for_level]: Lookup function returning the ordered
        list of delegates for a given committee level
      - [threshold_rows] / [threshold_cols]: Per-dimension attestation threshold
        percentages (e.g., 50 for 50%)
      - [committee_level_map]: Map from published levels to the corresponding
        committee levels

      Precondition: all levels in [packed_history] must have an entry in
      [ordered_delegates_for_level]. *)
  val unpack_history :
    delegate_to_stake:int64 Implicit_account_repr.Map.t Raw_level_repr.Map.t ->
    total_stake:int64 Raw_level_repr.Map.t ->
    ordered_delegates_for_level:
      (committee_level:Raw_level_repr.t -> Implicit_account_repr.t list option) ->
    threshold_rows:int ->
    threshold_cols:int ->
    committee_level_map:Raw_level_repr.t Raw_level_repr.Map.t ->
    packed_history ->
    history

  (** [pack_history ~ordered_delegates_for_level ~committee_level_map history]
      converts a full map-based [history] into the compact bitset-based
      [packed_history] representation for storage.

      For each published level in the [history]:
      - Looks up the shard assignment level in [committee_level_map]
      - Retrieves the ordered list of delegates for that level
      - Converts each slot's [attestation_status] to a bitset by mapping
        each attester to their position in the ordered delegate list

      Parameters:
      - [ordered_delegates_for_level]: Lookup function returning the ordered
        list of delegates for a given shard assignment level
      - [committee_level_map]: Map from published levels to the corresponding
        shard assignment levels (committee levels)

      Precondition: all levels in [history] must have an entry in
      [ordered_delegates_for_level]. *)
  val pack_history :
    ordered_delegates_for_level:
      (committee_level:Raw_level_repr.t -> Implicit_account_repr.t list option) ->
    committee_level_map:Raw_level_repr.t Raw_level_repr.Map.t ->
    history ->
    packed_history
end

(** {!type-t}-dependent combination of public keys or signatures. *)
module Dal_dependent_signing : sig
  (** Encodes a {!type-t} into an integer that can be used as a weight
      for the companion key when signing an attestation with DAL. *)
  val weight :
    consensus_pk:Bls.Public_key.t ->
    companion_pk:Bls.Public_key.t ->
    op:Bytes.t ->
    t ->
    Z.t

  (** Efficiently computes [consensus_pk + (weight t) * companion_pk].

      If [subgroup_check] is set, also checks whether the points are
      in the appropriate subgroup.

      Returns [None] if the deserialization of points fails or the
      subgroup check fails -- this cannot happen when the provided
      keys are valid BLS keys. *)
  val aggregate_pk :
    subgroup_check:bool ->
    consensus_pk:Bls.Public_key.t ->
    companion_pk:Bls.Public_key.t ->
    op:Bytes.t ->
    t ->
    Bls.Public_key.t option

  (** Computes the same {!type-t}-dependent combination as
      {!aggregate_pk}, but with signatures instead of public keys. *)
  val aggregate_sig :
    subgroup_check:bool ->
    consensus_pk:Bls.Public_key.t ->
    companion_pk:Bls.Public_key.t ->
    consensus_sig:Bls.t ->
    companion_sig:Bls.t ->
    op:Bytes.t ->
    t ->
    Bls.t option
end

module Internal_for_tests : sig
  (** Builds a {!type-t} from its integer representation, that is, the
      sum of powers of two of the indexes of attested slots.

      Returns an error when the given argument is negative. *)
  val of_z : Z.t -> t tzresult

  val attesters_to_bitset :
    ordered_delegates:Implicit_account_repr.t list ->
    attesters:Implicit_account_repr.Set.t ->
    Bitset.t

  val bitset_to_attesters :
    ordered_delegates:Implicit_account_repr.t list ->
    bitset:Bitset.t ->
    Implicit_account_repr.Set.t

  val attested_shards :
    delegate_to_shard_count:int Implicit_account_repr.Map.t ->
    attesters:Implicit_account_repr.Set.t ->
    int

  (** Builds an {!Accountability.attestation_status} with the legacy derived
      fields ([is_proto_attested], [attested_shards], [total_shards],
      [attesters]) set explicitly. For tests that only read those fields. *)
  val make_attestation_status :
    is_proto_attested:bool ->
    attested_shards:int ->
    total_shards:int ->
    attesters:Implicit_account_repr.Set.t ->
    Accountability.attestation_status

  (** The raw integer representation of an attestation bitset. *)
  val to_z : t -> Z.t
end
