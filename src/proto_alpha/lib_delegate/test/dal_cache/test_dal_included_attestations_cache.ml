(*****************************************************************************)
(*                                                                           *)
(* SPDX-License-Identifier: MIT                                              *)
(* Copyright (c) 2026 Trilitech <contact@trili.tech>                         *)
(*                                                                           *)
(*****************************************************************************)

(** Testing
    -------
    Component:    Baker, DAL included attestations cache
    Invocation:   dune exec src/proto_alpha/lib_delegate/test/dal_cache/main.exe \
                   -- --file test_dal_included_attestations_cache.ml
    Subject:      Tests for the DAL included attestations cache.

    The cache tracks which DAL slot attestations have already been included
    in proposals to avoid redundant attestations across multiple lags.

    [filter_attestable_slots] uses the cache to remove already-attested slots.

    This file contains:
    - A unit test exercising a concrete fork scenario.
    - A property test simulating chain evolution with forks, checking the
      "no duplicate attestations" property.
*)

open Baking_state_types
module Cache = Dal_included_attestations_cache
module Internal = Cache.Internal_for_tests

let default_attestation_lags = [1; 2; 3; 4; 5]

let default_number_of_slots = 32

let default_published_level = 5l

let default_delegate_id =
  let pkh_str = "tz1KqTpEZ7Yob7QbPE4Hy4Wo8fHG8LhKxZSx" in
  match Signature.Public_key_hash.of_b58check pkh_str with
  | Ok pkh -> Delegate_id.of_pkh pkh
  | Error _trace -> assert false

let dummy_block_hash = Block_hash.of_bytes_exn (Bytes.make 32 '\000')

let make_cache () =
  Cache.create
    ~attestation_lags:default_attestation_lags
    ~number_of_slots:default_number_of_slots

(** Encodes [n]'s low 16 bits into a 32-byte zero buffer, giving up to
    65536 distinct block hashes. Different integers always produce different
    hashes, which chain-membership tests rely on to distinguish "same chain"
    from "different branch". *)
let make_block_hash n =
  let bytes = Bytes.make 32 '\000' in
  Bytes.set_int8 bytes 0 (n land 0xFF) ;
  Bytes.set_int8 bytes 1 ((n lsr 8) land 0xFF) ;
  Block_hash.of_bytes_exn bytes

(** Chain:

      A(10) -- B(11)
            \-- B'(11) -- C'(12)

    published_level = 10 (A's level).
    Slot 0: attested at B and B'.
    Slot 1: attested at B and C'.
    Current chain: A -- B' -- C'.

    The cache state models what [update_from_proposal] would produce after
    processing B, B', C' in that order:
    - Slot 0: same-level accumulation from B and B' ->
      [{attested_level = 11; block_hashes = [H_B'; H_B]}]
    - Slot 1: depth-1 replacement (predecessor B' != B) ->
      [{attested_level = 12; block_hashes = [H_C']}]

    Filtering at head = C' (level 12, predecessor = B') should remove both
    slots, returning the empty set. *)
let test_fork_deduplication () =
  let h_b = make_block_hash 1 in
  let h_b' = make_block_hash 2 in
  let h_c' = make_block_hash 3 in
  let published_level = 10l in
  let cache = make_cache () in
  Internal.insert_slot_attestation
    cache
    ~delegate_id:default_delegate_id
    ~published_level
    ~slot_index:0
    ~slot_attestation:
      Internal.{attested_level = 11l; block_hashes = [h_b'; h_b]} ;
  Internal.insert_slot_attestation
    cache
    ~delegate_id:default_delegate_id
    ~published_level
    ~slot_index:1
    ~slot_attestation:Internal.{attested_level = 12l; block_hashes = [h_c']} ;
  (match
     Cache.filter_attestable_slots
       cache
       ~delegate_id:default_delegate_id
       ~published_level
       ~attestable_slots:(Cache.SlotSet.of_list [0; 1])
       ~head_level:12l
       ~head_hash:h_c'
       ~predecessor_hash:h_b'
   with
  | Ok filtered ->
      if not (Cache.SlotSet.is_empty filtered) then
        Test.fail
          "Expected 0 attestable slots, got %d"
          (Cache.SlotSet.cardinal filtered)
  | Error _trace -> Test.fail "filter_attestable_slots returned an error") ;
  Lwt.return_unit

let num_test_slots = 8

let max_test_level = 20

type step = {branch_level : int; block_slots : int list list}

type scenario = {init_slots : int list list; steps : step list}

let all_test_slots =
  Cache.SlotSet.of_list (Stdlib.List.init num_test_slots Fun.id)

let gen_slot_subset =
  let open QCheck2.Gen in
  let+ flags = list_size (return num_test_slots) bool in
  let _, result =
    List.fold_left
      (fun (i, acc) b -> (i + 1, if b then i :: acc else acc))
      (0, [])
      flags
  in
  List.rev result

let gen_scenario =
  let open QCheck2.Gen in
  let* init_len = 3 -- 6 in
  let* init_slots = list_size (return init_len) gen_slot_subset in
  let* num_steps = 2 -- 5 in
  let rec gen_steps head_level remaining acc =
    if remaining = 0 || head_level >= max_test_level then return (List.rev acc)
    else
      let max_branch = max 0 (head_level - 2) in
      let* branch_level = 0 -- max_branch in
      let min_blocks = head_level - branch_level in
      let max_extra = min 3 (max_test_level - branch_level - min_blocks) in
      let* extra = if max_extra > 0 then 0 -- max_extra else return 0 in
      let num_blocks = min_blocks + extra in
      let new_head = branch_level + num_blocks in
      let* block_slots = list_size (return num_blocks) gen_slot_subset in
      let s = {branch_level; block_slots} in
      gen_steps new_head (remaining - 1) (s :: acc)
  in
  let+ steps = gen_steps init_len num_steps [] in
  {init_slots; steps}

(** At each step: fork at [branch_level], add new blocks, refresh the
    cache by scanning the full chain (last write per slot wins), call
    [filter_attestable_slots], and verify no returned slot is already
    attested on the current chain. *)
let run_scenario {init_slots; steps} =
  let cache = make_cache () in
  let chain =
    Array.make (max_test_level + 1) (dummy_block_hash, Cache.SlotSet.empty)
  in
  let hash_counter = ref 0 in
  let next_hash () =
    incr hash_counter ;
    make_block_hash !hash_counter
  in
  let head_level = ref 0 in
  let add_block slots =
    incr head_level ;
    let level = !head_level in
    let hash = next_hash () in
    chain.(level) <- (hash, Cache.SlotSet.of_list slots)
  in
  (* Scan the full chain earliest-to-latest and insert into cache.
     Last write per slot wins: closest-to-head entry is retained. *)
  let refresh_cache () =
    for l = 1 to !head_level do
      let hash, slots = chain.(l) in
      Cache.SlotSet.iter
        (fun slot_index ->
          Internal.insert_slot_attestation
            cache
            ~delegate_id:default_delegate_id
            ~published_level:default_published_level
            ~slot_index
            ~slot_attestation:
              Internal.{attested_level = Int32.of_int l; block_hashes = [hash]})
        slots
    done
  in
  List.iter add_block init_slots ;
  refresh_cache () ;
  List.for_all
    (fun {branch_level; block_slots} ->
      Array.fill
        chain
        (branch_level + 1)
        (!head_level - branch_level)
        (dummy_block_hash, Cache.SlotSet.empty) ;
      head_level := branch_level ;
      List.iter add_block block_slots ;
      refresh_cache () ;
      let hl = !head_level in
      let head_hash = fst chain.(hl) in
      let predecessor_hash =
        if hl >= 2 then fst chain.(hl - 1) else dummy_block_hash
      in
      match
        Cache.filter_attestable_slots
          cache
          ~delegate_id:default_delegate_id
          ~published_level:default_published_level
          ~attestable_slots:all_test_slots
          ~head_level:(Int32.of_int hl)
          ~head_hash
          ~predecessor_hash
      with
      | Error _trace -> false
      | Ok filtered ->
          let attested_on_chain =
            Array.fold_left
              (fun acc (_, slots) -> Cache.SlotSet.union acc slots)
              Cache.SlotSet.empty
              (Array.sub chain 1 hl)
          in
          Cache.SlotSet.is_empty
            (Cache.SlotSet.inter filtered attested_on_chain))
    steps

let test_no_duplicate_attestations =
  QCheck2.Test.make
    ~name:"no duplicate attestations across forks"
    gen_scenario
    run_scenario

let () =
  Test.register
    ~__FILE__
    ~title:(Protocol.name ^ ": fork deduplication warm-up")
    ~tags:[Protocol.name; "baker"; "dal"; "attestation_cache"]
    test_fork_deduplication ;
  Qcheck_tezt.register
    ~__FILE__
    ~tags:[Protocol.name; "baker"; "dal"; "attestation_cache"]
    test_no_duplicate_attestations
