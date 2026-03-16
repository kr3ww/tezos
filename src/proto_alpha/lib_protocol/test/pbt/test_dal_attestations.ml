(*****************************************************************************)
(*                                                                           *)
(* Open Source License                                                       *)
(* Copyright (c) 2026 Nomadic Labs, <contact@nomadic-labs.com>               *)
(*                                                                           *)
(* Permission is hereby granted, free of charge, to any person obtaining a   *)
(* copy of this software and associated documentation files (the "Software"),*)
(* to deal in the Software without restriction, including without limitation *)
(* the rights to use, copy, modify, merge, publish, distribute, sublicense,  *)
(* and/or sell copies of the Software, and to permit persons to whom the     *)
(* Software is furnished to do so, subject to the following conditions:      *)
(*                                                                           *)
(* The above copyright notice and this permission notice shall be included   *)
(* in all copies or substantial portions of the Software.                    *)
(*                                                                           *)
(* THE SOFTWARE IS PROVIDED "AS IS", WITHOUT WARRANTY OF ANY KIND, EXPRESS OR*)
(* IMPLIED, INCLUDING BUT NOT LIMITED TO THE WARRANTIES OF MERCHANTABILITY,  *)
(* FITNESS FOR A PARTICULAR PURPOSE AND NONINFRINGEMENT. IN NO EVENT SHALL   *)
(* THE AUTHORS OR COPYRIGHT HOLDERS BE LIABLE FOR ANY CLAIM, DAMAGES OR OTHER*)
(* LIABILITY, WHETHER IN AN ACTION OF CONTRACT, TORT OR OTHERWISE, ARISING   *)
(* FROM, OUT OF OR IN CONNECTION WITH THE SOFTWARE OR THE USE OR OTHER       *)
(* DEALINGS IN THE SOFTWARE.                                                 *)
(*                                                                           *)
(*****************************************************************************)

(** Testing
    -------
    Component:    PBT for DAL attestation with multiple lags and multiple slots
    Invocation:   dune exec src/proto_alpha/lib_protocol/test/pbt/main.exe \
                  -- --file test_dal_attestations.ml
    Subject:      Property-based testing of DAL slot attestation correctness
                  with multiple attestation lags and multiple published slots.

                  Four slots: two published at level L, two at level L+1.
                  Bakers can attest multiple slots across 5 attestation blocks.
                  Verifies is_attested per slot per lag against a per-slot
                  reference model; deduplication and gap levels as before.

                  Configuration: 4 bakers, [attestation_lags = [1; 2; 4]],
                  attestation_lag = 4, 4 slots (2 at L, 2 at L+1), 5 attestation
                  blocks.

                  Key properties verified:
                  - is_attested matches a reference model that tracks unique
                    attesters and accumulated shards against the threshold
                  - is_attested is false for lag indices that don't correspond
                    to the published slot's level (including "gap" levels)
                  - A baker attesting at multiple lags/levels has their shards
                    counted only once (deduplication)
                  - DAL participation at end of cycle (as in test_dal_rewards):
                    [delegate_attestable_dal_slots], [sufficient_dal_participation],
                    and [delegate_attested_dal_slots] match the reference model.
*)

open Protocol
open Alpha_context
open Qcheck2_helpers

(** {2 Test Configuration}

    We use custom attestation lags [1; 2; 4] (with attestation_lag = 4) to
    create a mix of consecutive and non-consecutive lags. The "gap" at lag=3
    verifies that levels where no lag matches the published slot correctly
    report is_attested = false. *)

let test_attestation_lags = [1; 2; 4]

let test_attestation_lag = 4

let test_num_bakers = 4

(** Four slots: indices 0 and 1 published at level L, 2 and 3 at L+1. *)
let test_num_slots = 4

(** Five attestation blocks (levels L+1 .. L+5) cover both publish levels. *)
let num_attestation_blocks = 5

(** {2 Types and Printing} *)

(** For each of [num_attestation_blocks] blocks, a matrix [bakers × slots]:
    [attestation_patterns.(block_idx).(baker_idx).(slot_idx)] is true if that
    baker attests that slot at that block. Only (slot, lag) active at the
    block's level are applied. *)
type scenario = {attestation_patterns : bool list list list}

let print_scenario {attestation_patterns} =
  let pp_row row =
    String.concat ";" (List.map (fun b -> if b then "T" else "F") row)
  in
  let pp_block (block_idx, rows) =
    Printf.sprintf
      "L+%d:[%s]"
      (block_idx + 1)
      (String.concat
         "|"
         (List.mapi (fun i r -> Printf.sprintf "B%d:%s" i (pp_row r)) rows))
  in
  Printf.sprintf
    "[%s]"
    (String.concat
       "; "
       (List.mapi (fun i rows -> pp_block (i, rows)) attestation_patterns))

(** {2 Generator} *)

let gen_scenario =
  let open QCheck2.Gen in
  let* attestation_patterns =
    list_size
      (return num_attestation_blocks)
      (list_size
         (return test_num_bakers)
         (list_size (return test_num_slots) bool))
  in
  return {attestation_patterns}

(** {2 Reference Model}

    The model tracks the set of unique baker indices that have attested for
    the single published slot across all levels/lags. Each new unique
    attester adds [shards_per_baker] to the total. The slot becomes "proto
    attested" when [attested_shards >= attestation_threshold *
    number_of_shards / 100]. The metadata reports a slot as attested only at
    the first block where the threshold is crossed ("newly attested"). *)

(** Returns [Some lag_index] if [offset] equals some lag in
    [test_attestation_lags], [None] for "gap" levels. *)
let active_lag_index_for_offset offset =
  let rec aux i = function
    | [] -> None
    | lag :: rest -> if lag = offset then Some i else aux (i + 1) rest
  in
  aux 0 test_attestation_lags

(** Published level for each slot: slots 0,1 at [level_first], slots 2,3 at [level_second]. *)
let published_level_for_slot slot_idx ~level_first ~level_second =
  if slot_idx < 2 then level_first else level_second

(** Active (slot_index, lag_index) at a given block. Block_index 0..4 corresponds to
    levels [level_first+1; ...; level_second+4]. Slots 0,1 only when offset <=
    attestation_lag; slots 2,3 only when level > level_second. *)
let active_slots_and_lags_at_block block_idx ~level_first ~level_second =
  let level = level_first + 1 + block_idx in
  let acc = ref [] in
  (* Slots 0,1 published at level_first; window ends at level_first+attestation_lag *)
  (if block_idx < test_attestation_lag then
     let offset_01 = 1 + block_idx in
     match active_lag_index_for_offset offset_01 with
     | Some lag_idx -> acc := (0, lag_idx) :: (1, lag_idx) :: !acc
     | None -> ()) ;
  (* Slots 2,3 published at level_second; active when level > level_second *)
  (if level > level_second then
     let offset_23 = level - level_second in
     match active_lag_index_for_offset offset_23 with
     | Some lag_idx -> acc := (2, lag_idx) :: (3, lag_idx) :: !acc
     | None -> ()) ;
  List.rev !acc

type model_state = {
  unique_attester_indices : int list;
  attested_shards : int;
  was_proto_attested : bool;
}

let initial_model_state =
  {
    unique_attester_indices = [];
    attested_shards = 0;
    was_proto_attested = false;
  }

(** Update the model for one block. Returns the updated state and whether the
    slot became newly attested at this block. *)
let model_step state ~active_lag baker_bools ~shards_per_baker
    ~min_attested_shards =
  match active_lag with
  | None -> (state, false)
  | Some _lag_idx ->
      let state =
        List.fold_left
          (fun (st, idx) attests ->
            let st =
              if
                attests
                && not
                     (List.mem ~equal:Int.equal idx st.unique_attester_indices)
              then
                {
                  st with
                  unique_attester_indices = idx :: st.unique_attester_indices;
                  attested_shards = st.attested_shards + shards_per_baker;
                }
              else st
            in
            (st, idx + 1))
          (state, 0)
          baker_bools
        |> fst
      in
      let threshold_reached =
        Compare.Int.(state.attested_shards >= min_attested_shards)
      in
      let newly_attested = threshold_reached && not state.was_proto_attested in
      ( {
          state with
          was_proto_attested = state.was_proto_attested || threshold_reached;
        },
        newly_attested )

(** {2 Helpers} *)

let get_nth ~loc list n = WithExceptions.Option.get ~loc (List.nth_opt list n)

(** {2 Main Test} *)

let test_dal_attestation_correctness scenario =
  let open Lwt_result_syntax in
  let dal =
    let base =
      Tezos_protocol_alpha_parameters.Default_parameters.constants_test.dal
    in
    {
      base with
      attestation_lags = test_attestation_lags;
      attestation_lag = test_attestation_lag;
      number_of_slots = Stdlib.max base.number_of_slots test_num_slots;
    }
  in
  let* genesis, contracts =
    Context.init_n
      ~dal_enable:true
      ~dal
      ~consensus_threshold_size:0
      test_num_bakers
      ()
  in
  let contract = Stdlib.List.hd contracts in
  let* {parametric = {dal = dal_params; _}; _} =
    Context.get_constants (B genesis)
  in
  let number_of_slots = dal_params.number_of_slots in
  let number_of_lags = List.length dal_params.attestation_lags in
  let number_of_shards = dal_params.cryptobox_parameters.number_of_shards in
  let attestation_threshold = dal_params.attestation_threshold in
  let min_attested_shards = attestation_threshold * number_of_shards / 100 in
  let shards_per_baker = number_of_shards / test_num_bakers in
  let commitment = Dal.Slot.Commitment.zero in
  let commitment_proof = Dal.Slot.Commitment_proof.zero in
  let* block = Block.bake_n 3 genesis in
  (* Publish slots 0,1 at level L *)
  let* block =
    List.fold_left_es
      (fun block slot_idx ->
        let slot_index =
          WithExceptions.Option.get
            ~loc:__LOC__
            (Dal.Slot_index.of_int_opt ~number_of_slots slot_idx)
        in
        let slot_header =
          Dal.Operations.Publish_commitment.
            {slot_index; commitment; commitment_proof}
        in
        let* op = Op.dal_publish_commitment (B block) contract slot_header in
        Block.bake block ~operation:op)
      block
      [0; 1]
  in
  let level_first = Int32.to_int block.header.shell.level in
  (* level_second = level_first + 1; we will publish slots 2,3 in the first attestation block *)
  let level_second = level_first + 1 in
  let get_contract i = get_nth ~loc:__LOC__ contracts i in
  let slot_indices =
    Stdlib.List.init test_num_slots (fun i ->
        WithExceptions.Option.get
          ~loc:__LOC__
          (Dal.Slot_index.of_int_opt ~number_of_slots i))
  in
  let* block, model_states =
    List.fold_left_es
      (fun (block, model_states) (block_idx, block_patterns) ->
        (* Block we are building has level level_first + 1 + block_idx *)
        let active =
          active_slots_and_lags_at_block block_idx ~level_first ~level_second
        in
        (* First block (index 0): also include publish of slots 2,3 (use two contracts to avoid duplicate manager op) *)
        let* publish_ops =
          if block_idx = 0 then
            let* op2 =
              let slot_index = get_nth ~loc:__LOC__ slot_indices 2 in
              let slot_header =
                Dal.Operations.Publish_commitment.
                  {slot_index; commitment; commitment_proof}
              in
              Op.dal_publish_commitment (B block) contract slot_header
            in
            let* op3 =
              let slot_index = get_nth ~loc:__LOC__ slot_indices 3 in
              let slot_header =
                Dal.Operations.Publish_commitment.
                  {slot_index; commitment; commitment_proof}
              in
              Op.dal_publish_commitment (B block) (get_contract 1) slot_header
            in
            return [op2; op3]
          else return []
        in
        (* Per-baker attestation: fold commit for each (slot, lag) this baker attests *)
        let* operations =
          List.mapi_es
            (fun baker_idx baker_row ->
              let baker_contract = get_contract baker_idx in
              let baker_pkh = Context.Contract.pkh baker_contract in
              let attestations =
                List.fold_left
                  (fun acc (slot_idx, lag_idx) ->
                    let should_attest =
                      get_nth ~loc:__LOC__ baker_row slot_idx
                    in
                    if should_attest then
                      Dal.Attestations.commit
                        acc
                        ~number_of_slots
                        ~number_of_lags
                        ~lag_index:lag_idx
                        (get_nth ~loc:__LOC__ slot_indices slot_idx)
                    else acc)
                  Dal.Attestations.empty
                  active
              in
              let dal_content = {attestations} in
              Op.attestation block ~manager_pkh:baker_pkh ~dal_content)
            block_patterns
        in
        let* block, (metadata, _ops) =
          Block.bake_with_metadata ~operations:(operations @ publish_ops) block
        in
        (* Update per-slot model for each active (slot, lag); collect newly_attested per (slot, lag) *)
        let model_states', newly_per_slot_lag =
          List.fold_left
            (fun (states, newly_acc) (slot_idx, lag_idx) ->
              let baker_bools =
                List.map
                  (fun row -> get_nth ~loc:__LOC__ row slot_idx)
                  block_patterns
              in
              let active_lag = Some lag_idx in
              let st = get_nth ~loc:__LOC__ states slot_idx in
              let st', newly =
                model_step
                  st
                  ~active_lag
                  baker_bools
                  ~shards_per_baker
                  ~min_attested_shards
              in
              let states' =
                List.mapi (fun i s -> if i = slot_idx then st' else s) states
              in
              (states', ((slot_idx, lag_idx), newly) :: newly_acc))
            (model_states, [])
            active
        in
        (* Verify is_attested: only (slot, lag) active at this block can be true; value = newly_attested *)
        let* () =
          List.iteri_es
            (fun slot_idx _ ->
              let slot_index = get_nth ~loc:__LOC__ slot_indices slot_idx in
              List.iteri_es
                (fun lag_idx _lag ->
                  let expected =
                    Option.value
                      (Stdlib.List.assoc_opt
                         (slot_idx, lag_idx)
                         newly_per_slot_lag)
                      ~default:false
                  in
                  let actual =
                    Dal.Slot_availability.is_attested
                      metadata.Apply_results.dal_slot_availability
                      ~number_of_slots
                      ~number_of_lags
                      ~lag_index:lag_idx
                      slot_index
                  in
                  if actual <> expected then
                    failwith
                      "Block %d (level %ld) slot %d lag %d: is_attested=%s \
                       expected %s"
                      block_idx
                      block.header.shell.level
                      slot_idx
                      lag_idx
                      (string_of_bool actual)
                      (string_of_bool expected)
                  else return_unit)
                dal_params.attestation_lags)
            (Stdlib.List.init test_num_slots (fun i -> i))
        in
        return (block, model_states'))
      (block, Stdlib.List.init test_num_slots (fun _ -> initial_model_state))
      (List.mapi (fun i x -> (i, x)) scenario.attestation_patterns)
  in
  (* Bake to the last block of the current cycle so DAL participation is
     finalized (as in {!test_dal_rewards}). *)
  let* block_at_end_of_cycle =
    Block.bake_while (fun b -> not (Block.last_block_of_cycle b)) block
  in
  (* Check DAL participation for each baker against the per-slot reference model. *)
  let expected_attestable_slots =
    List.length
      (List.filter
         (fun (st : model_state) -> st.was_proto_attested)
         model_states)
  in
  let* () =
    List.iteri_es
      (fun baker_idx _ ->
        let baker_pkh = Context.Contract.pkh (get_contract baker_idx) in
        let* dal_info =
          Context.Delegate.dal_participation (B block_at_end_of_cycle) baker_pkh
        in
        let expected_attested =
          List.length
            (List.filter
               (fun (st : model_state) ->
                 st.was_proto_attested
                 && List.mem
                      ~equal:Int.equal
                      baker_idx
                      st.unique_attester_indices)
               model_states)
        in
        (* Sufficient = (attestable = 0) or (attested/attestable >= minimal_participation_ratio), as in delegate_missed_attestations_storage. *)
        let expected_sufficient =
          expected_attestable_slots = 0
          || Q.leq
               dal_params.minimal_participation_ratio
               (Q.div
                  (Q.of_int expected_attested)
                  (Q.of_int expected_attestable_slots))
        in
        if
          dal_info.Delegate.For_RPC.delegate_attestable_dal_slots
          <> expected_attestable_slots
        then
          failwith
            "Baker %d: expected %d attestable DAL slot(s), got %d"
            baker_idx
            expected_attestable_slots
            dal_info.Delegate.For_RPC.delegate_attestable_dal_slots
        else
          let* () =
            (* When there were attested slots, check participation
               (when no slot was attested, the protocol may set sufficient=true
               for everyone). *)
            if expected_attestable_slots > 0 then
              let* () =
                if
                  dal_info.Delegate.For_RPC.sufficient_dal_participation
                  <> expected_sufficient
                then
                  failwith
                    "Baker %d: expected sufficient_dal_participation=%s, got %s"
                    baker_idx
                    (string_of_bool expected_sufficient)
                    (string_of_bool
                       dal_info.Delegate.For_RPC.sufficient_dal_participation)
                else return_unit
              in
              if dal_info.delegate_attested_dal_slots <> expected_attested then
                failwith
                  "Baker %d: expected delegate_attested_dal_slots=%d, got %d"
                  baker_idx
                  expected_attested
                  dal_info.delegate_attested_dal_slots
              else return_unit
            else return_unit
          in
          return_unit)
      (Stdlib.List.init test_num_bakers (fun i -> i))
  in
  return_true

let test_dal_attestation_correctness_wrapped scenario =
  match Lwt_main.run (test_dal_attestation_correctness scenario) with
  | Ok result -> result
  | Error trace ->
      QCheck2.Test.fail_reportf
        "Test failed with error: %a\nScenario: %s"
        Error_monad.pp_print_trace
        trace
        (print_scenario scenario)

(** {2 Test Suite} *)

let qcheck_wrap = qcheck_wrap ~rand:(Random.State.make_self_init ())

let tests =
  [
    QCheck2.Test.make
      ~count:1000
      ~name:"DAL attestation correctness with multiple lags"
      ~print:print_scenario
      gen_scenario
      test_dal_attestation_correctness_wrapped;
  ]

let () =
  Alcotest.run
    ~__FILE__
    (Protocol.name ^ ": DAL attestation PBT")
    [("dal_attestation_pbt", qcheck_wrap tests)]
