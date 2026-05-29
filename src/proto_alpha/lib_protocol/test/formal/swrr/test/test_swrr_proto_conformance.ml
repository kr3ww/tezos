(******************************************************************************)
(*                                                                            *)
(* SPDX-License-Identifier: MIT                                               *)
(* SPDX-FileCopyrightText: 2026 Nomadic Labs <contact@nomadic-labs.com>       *)
(*                                                                            *)
(******************************************************************************)

(** Protocol conformance: extracted SwrrModel vs proto_alpha [Swrr_sampler].

    Component:   Protocol (SWRR) / formal spec
    Invocation:
      dune exec \
        src/proto_alpha/lib_protocol/test/formal/swrr/test/\
test_swrr_proto_conformance.exe
    Subject:
      Phase-6.1 first live round-trip scaffold.

      TC_S1 — extracted [SwrrModel.precompute_cycle] runs without throwing on
              the trivial single-delegate input.  Asserts conservation (P4):
              every position in the Selected sequence is the same delegate.
              Pure model smoke test.

      TC_C1 — three-delegate live-chain SWRR exercise.  Builds a test block
              with [swrr_new_baker_lottery_enable = true], bakes through
              [consensus_rights_delay + 1] cycle ends so the proto-side
              [Swrr_sampler.select_bakers_at_cycle_end] fires, then reads
              [Storage.Stake.Selected_bakers] for the latest precomputed
              cycle and asserts the shape invariants:
                (i)  the FallbackArray exists in storage,
                (ii) its length equals [blocks_per_cycle], and
                (iii) every entry references a delegate that is known to
                     [Storage.Delegates].
              (Equal bootstrap balances — exercises the proto's stateful
              tie-break path; intentionally a shape-only check.)

      TC_C1 v1 — full extracted-model round-trip diff.  Uses three
              bootstrap delegates with DISTINCT balances (1M / 2M / 4M
              tez) so the staking-weight distribution is non-flat, then
              reads from the GENESIS context (no baking) at
              [target_cycle = Cycle_repr.root]:
                - [Storage.Stake.Selected_distribution_for_cycle 0] —
                  the active (pkh, stake) pairs, stored sorted
                  DESCENDING BY STAKE.
                - [Storage.Stake.Selected_bakers 0] — the proto's
                  precomputed baker sequence.
              Cycle 0 is the unique SWRR fire with PROVABLY ZERO priors
              (it's the first call inside [init_first_cycles], before
              any [SWRR_credit] storage has been populated), so no
              [SWRR_credit] read is needed — the model state is built
              with [d_credit = 0] for all delegates.
              The (pkh, stake) pairs are RESORTED descending by pkh to
              recover the proto's [init_credit_list] iteration order
              (= [get_stakes]' fold of
              [Active_delegates_with_minimal_stake] sorted ascending by
              pkh, then cons-accumulated to DESC by pkh, then
              reverse-reversed through the two intermediate folds).
              The extracted [SwrrModel.precompute_cycle] is then run on
              the same state and diffed position-by-position against
              [Selected_bakers].
              Known limitation: the model's tie-break uses
              [default_int_order = (<)] on the static id; the proto's
              tie-break is stateful "first in the current credit_list"
              order.  If a tick has equal max credits across multiple
              delegates the two tie-break orders may disagree.  Under
              distinct stakes and R = 12 (the [constants_test] default),
              ties are empirically absent; the first divergence
              position is reported so a tie-break mismatch is locally
              diagnosable when it surfaces in larger configurations. *)

open Protocol
module FA = Environment.FallbackArray

(** Bridge a single [Environment.Error_monad.tzresult Lwt.t] storage call
    into a top-level [tzresult Lwt.t] so it composes inside
    [Lwt_result_syntax] alongside [Context]/[Block] test-helpers. *)
let lift_proto (x : 'a Environment.Error_monad.tzresult Lwt.t) :
    'a tzresult Lwt.t =
  let open Lwt_result_syntax in
  let*! r = x in
  Lwt.return (Environment.wrap_tzresult r)

(* The [lib_protocol] symbol requirement is satisfied by the type-only
   reference below: the compiler resolves [Swrr_sampler.get_baker] when
   typing this module, anchoring this test file to the conformance
   target. *)
let _swrr_sampler_anchor :
    Raw_context.t ->
    Level_repr.t ->
    Round_repr.round ->
    (Raw_context.t * Raw_context.consensus_pk option)
    Environment.Error_monad.tzresult
    Lwt.t =
 fun ctxt level round -> Swrr_sampler.get_baker ctxt level round

(* =========================================================================
   TC_S1 — pure model smoke
   ========================================================================= *)

let tc_s1_single_delegate_precompute () =
  let r = Z.of_int 10 in
  let cfg = SwrrModel.make_config ~r () in
  let state =
    [SwrrModel.mk_delegate_state ~id:0 ~stake:(Z.of_int 100) ~credit:Z.zero]
  in
  let selected, _final = SwrrModel.precompute_cycle cfg state in
  Alcotest.(check int) "selected length" 10 (List.length selected) ;
  List.iter
    (fun d -> Alcotest.(check int) "delegate id" 0 d)
    selected

(* =========================================================================
   TC_C1 — three-delegate live-chain SWRR shape check
   ========================================================================= *)

(** Build a [Constants.Parametric.t] with SWRR enabled and consensus quorum
    disabled (so test baking does not need attestation quorum).  We keep
    [blocks_per_cycle] at the [constants_test] default to stay close to
    upstream defaults; if test runtime becomes a concern this can be
    shrunk. *)
let swrr_test_constants () =
  let c =
    Tezos_protocol_alpha_parameters.Default_parameters.constants_test
  in
  {c with swrr_new_baker_lottery_enable = true; consensus_threshold_size = 0}

(** Run TC_C1 end-to-end and convert the [tzresult Lwt.t] return into an
    Alcotest synchronous failure on error. *)
let tc_c1_three_delegate_swrr_shape () =
  let run () =
    let open Lwt_result_syntax in
    let constants = swrr_test_constants () in
    (* Init a chain with 3 bootstrap delegates and SWRR enabled. *)
    let* block, _contracts =
      Tezos_alpha_test_helpers.Context.init_with_constants_n constants 3
    in
    let constants = block.constants in
    (* Bake far enough that SWRR has fired for at least one cycle: the
       cycle entered at [select_bakers_at_cycle_end] is precomputed and
       stored against its [target_cycle]. *)
    let* block =
      Tezos_alpha_test_helpers.Block.bake_until_n_cycle_end
        (constants.consensus_rights_delay + 1)
        block
    in
    let target_cycle =
      Tezos_alpha_test_helpers.Block.current_cycle block
      |> Alpha_context.Cycle.to_int32 |> Cycle_repr.of_int32_exn
    in
    (* Lower into the raw context to access Storage. *)
    let* alpha_ctxt =
      Tezos_alpha_test_helpers.Block.get_alpha_ctxt block
    in
    let raw_ctxt = Alpha_context.Internal_for_tests.to_raw alpha_ctxt in
    (* (i) Selected_bakers exists for [target_cycle].  Wrap protocol-env
       tzresult into the top-level tzresult so it composes with
       [Context]/[Block] helpers above. *)
    let*! find_res =
      Storage.Stake.Selected_bakers.find raw_ctxt target_cycle
    in
    let*? selected_bakers_opt = Environment.wrap_tzresult find_res in
    let selected_bakers =
      match selected_bakers_opt with
      | Some fa -> fa
      | None ->
          Alcotest.failf
            "TC_C1: Storage.Stake.Selected_bakers missing for cycle %a"
            Cycle_repr.pp target_cycle
    in
    (* (ii) Length equals [blocks_per_cycle]. *)
    let expected_len = Int32.to_int constants.blocks_per_cycle in
    Alcotest.(check int)
      "TC_C1: Selected_bakers length = blocks_per_cycle"
      expected_len
      (FA.length selected_bakers) ;
    (* (iii) Every entry is a known delegate.  Walk Storage.Delegates and
       check membership by pkh. *)
    let*! known_pkhs =
      Storage.Delegates.fold
        raw_ctxt
        ~order:`Undefined
        ~init:[]
        ~f:(fun pkh acc -> Lwt.return (pkh :: acc))
    in
    let known_set =
      List.fold_left
        (fun acc pkh -> Signature.Public_key_hash.Set.add pkh acc)
        Signature.Public_key_hash.Set.empty
        known_pkhs
    in
    let bad_ref = ref None in
    FA.iter
      (fun (consensus_pk : Raw_context.consensus_pk) ->
        if
          (not (Signature.Public_key_hash.Set.mem consensus_pk.delegate known_set))
          && !bad_ref = None
        then bad_ref := Some consensus_pk.delegate)
      selected_bakers ;
    (match !bad_ref with
    | None -> ()
    | Some pkh ->
        Alcotest.failf
          "TC_C1: Selected_bakers references unknown delegate %a"
          Signature.Public_key_hash.pp pkh) ;
    return_unit
  in
  match Lwt_main.run (run ()) with
  | Ok () -> ()
  | Error trace ->
      Alcotest.failf "TC_C1: unexpected error: %a"
        Error_monad.pp_print_trace trace

(* =========================================================================
   TC_C1 v1 — full extracted-model round-trip diff
   ========================================================================= *)

(** Distinct bootstrap balances (mutez) for the three TC_C1 v1 delegates.
    Geometric ratio 1:2:4 makes the staking-weight distribution non-flat;
    the absolute scale (~1M tez each) keeps all delegates well above the
    minimal-stake threshold so the active delegate set stays at 3. *)
let tc_c1_v1_bootstrap_balances : int64 list =
  [1_000_000_000_000L; 2_000_000_000_000L; 4_000_000_000_000L]

let tc_c1_v1_full_round_trip () =
  let run () =
    let open Lwt_result_syntax in
    let constants = swrr_test_constants () in
    (* Genesis: 3 bootstrap delegates with the explicit balance vector.
       Replicates the [Context.init_with_constants_n] internals so we can
       inject the [?bootstrap_balances] knob that the cycle-aware
       [init_with_constants_*] overloads don't expose. *)
    let*? accounts =
      Tezos_alpha_test_helpers.Account.generate_accounts
        (List.length tc_c1_v1_bootstrap_balances)
    in
    let bootstrap_accounts =
      Tezos_alpha_test_helpers.Account.make_bootstrap_accounts
        ~bootstrap_balances:tc_c1_v1_bootstrap_balances
        accounts
    in
    let parameters =
      Default_parameters.parameters_of_constants ~bootstrap_accounts constants
    in
    let* block =
      Tezos_alpha_test_helpers.Block.genesis_with_parameters parameters
    in
    let constants = block.constants in
    (* Read the genesis [target_cycle = 0] precomputation: [init_first_cycles]
       fires SWRR sequentially for cycles 0 .. consensus_rights_delay at
       init, and cycle 0's fire is the unique one with empty
       [SWRR_credit] storage — i.e., all priors are PROVABLY zero, with
       no need to read [SWRR_credit] (which would otherwise show the
       post-init state, contaminated by cycles 1..crd's later fires). *)
    let target_cycle = Cycle_repr.root in
    let* alpha_ctxt =
      Tezos_alpha_test_helpers.Block.get_alpha_ctxt block
    in
    let raw_ctxt = Alpha_context.Internal_for_tests.to_raw alpha_ctxt in
    (* Read [Selected_distribution_for_cycle]: the (pkh, stake) pairs
       active for [target_cycle].  NOTE: this list is stored sorted
       DESCENDING BY STAKE (see [selected_distribution_storage.ml:70]),
       NOT in the proto's [init_credit_list] iteration order — the
       resort happens below. *)
    let* dist_opt =
      lift_proto
        (Storage.Stake.Selected_distribution_for_cycle.find
           raw_ctxt target_cycle)
    in
    let distribution =
      match dist_opt with
      | Some d -> d
      | None ->
          Alcotest.failf
            "TC_C1 v1: Selected_distribution_for_cycle missing for cycle %a"
            Cycle_repr.pp target_cycle
    in
    let n_delegates = List.length distribution in
    Alcotest.(check int)
      "TC_C1 v1: 3 active delegates in stake distribution"
      3 n_delegates ;
    (* Reconstruct the proto's [init_credit_list] iteration order.
       Walking [selected_distribution_storage.ml]:
         - [get_stakes] folds over [Active_delegates_with_minimal_stake]
           sorted ascending by pkh and cons-accumulates → returns
           [stakes] sorted DESCENDING by pkh.
         - [delegate_sampler.ml] then reverse-folds into [stakes_pk]
           (sorted ASC by pkh).
         - [swrr_sampler.ml]'s [init_credit_list] is another reverse →
           sorted DESC by pkh, i.e. equal to [stakes].
       [Selected_distribution_for_cycle] STORES the same elements but
       re-sorted descending by stake (see
       [selected_distribution_storage.ml:70]), so we resort by pkh
       here to recover the algorithmic ordering. *)
    let init_credit_list_order =
      List.sort
        (fun (a, _) (b, _) ->
          Signature.Public_key_hash.compare b a)
        distribution
    in
    (* Build the model state in init_credit_list order.  Priors are
       provably zero for [target_cycle = root] (see [target_cycle]
       comment above). *)
    let state, id_to_pkh =
      let state_rev, pkh_rev, _ =
        List.fold_left
          (fun (state_acc, pkh_acc, i) (pkh, stake) ->
            let st_entry =
              SwrrModel.mk_delegate_state
                ~id:i
                ~stake:(Z.of_int64 (Stake_repr.staking_weight stake))
                ~credit:Z.zero
            in
            (st_entry :: state_acc, pkh :: pkh_acc, i + 1))
          ([], [], 0)
          init_credit_list_order
      in
      (List.rev state_rev, Array.of_list (List.rev pkh_rev))
    in
    (* Run the extracted [SwrrModel.precompute_cycle] on the snapshot.
       The [order] oracle defaults to [(<)] on int ids — see the file
       header for the tie-break limitation note. *)
    let r = Z.of_int32 constants.blocks_per_cycle in
    let cfg = SwrrModel.make_config ~r () in
    let model_selected, _final_state =
      SwrrModel.precompute_cycle cfg state
    in
    (* Read the proto's precomputed [Selected_bakers]. *)
    let* sb_opt =
      lift_proto
        (Storage.Stake.Selected_bakers.find raw_ctxt target_cycle)
    in
    let selected_bakers =
      match sb_opt with
      | Some fa -> fa
      | None ->
          Alcotest.failf
            "TC_C1 v1: Selected_bakers missing for cycle %a"
            Cycle_repr.pp target_cycle
    in
    let r_int = Int32.to_int constants.blocks_per_cycle in
    Alcotest.(check int)
      "TC_C1 v1: model selected length"
      r_int
      (List.length model_selected) ;
    Alcotest.(check int)
      "TC_C1 v1: proto Selected_bakers length"
      r_int
      (FA.length selected_bakers) ;
    (* Position-by-position diff.  Report the first divergence with
       enough detail to triage tie-break vs other causes. *)
    let model_arr = Array.of_list model_selected in
    let mismatch = ref None in
    let i = ref 0 in
    while !mismatch = None && !i < r_int do
      let proto_pkh =
        (FA.get selected_bakers !i : Raw_context.consensus_pk).delegate
      in
      let model_id = model_arr.(!i) in
      let model_pkh = id_to_pkh.(model_id) in
      if not (Signature.Public_key_hash.equal proto_pkh model_pkh) then
        mismatch := Some (!i, proto_pkh, model_id, model_pkh) ;
      incr i
    done ;
    (match !mismatch with
    | None -> ()
    | Some (pos, proto_pkh, model_id, model_pkh) ->
        Alcotest.failf
          "TC_C1 v1: divergence at position %d/%d:@\n\
          \  proto Selected_bakers[%d].delegate = %a@\n\
          \  extracted SwrrModel selected[%d] = id %d @<-> %a@\n\
          \  (id <-> pkh map = Selected_distribution_for_cycle order;@\n\
          \   model tie-break = default_int_order; suspect tie if proto@\n\
          \   credits are equal at this tick)"
          pos r_int
          pos Signature.Public_key_hash.pp proto_pkh
          pos model_id Signature.Public_key_hash.pp model_pkh) ;
    return_unit
  in
  match Lwt_main.run (run ()) with
  | Ok () -> ()
  | Error trace ->
      Alcotest.failf
        "TC_C1 v1: unexpected error: %a"
        Error_monad.pp_print_trace trace

(* =========================================================================
   TC_C1 v2 — multi-cycle round-trip via [init_first_cycles]
   ========================================================================= *)

(** TC_C1 v2 lifts v1's single-cycle round-trip across cycles {0..crd} at
    genesis.  [init_first_cycles] fires SWRR sequentially for each of
    these cycles BEFORE any block is baked, so all three [Selected_*]
    storage entries are readable from the genesis context.

    The model state is chained DETERMINISTICALLY: cycle 0's priors are
    zero; cycle [c]'s priors (per delegate, indexed by canonical id)
    come from the [final_state.d_credit] returned by cycle [c-1]'s
    [precompute_cycle].  No proto-side [SWRR_credit] read is needed.
    Inductively, if cycle [c]'s [model_selected = proto Selected_bakers
    c] (which is the assertion we check), then by determinism cycle
    [c]'s model [final_state.d_credit] equals proto's post-cycle-[c]
    [SWRR_credit], so cycle [c+1]'s self-replayed priors match proto's
    priors at the moment cycle [c+1] fired — closing the chain.

    The canonical [id <-> pkh] map is fixed at cycle 0 (desc-by-pkh
    order of [Selected_distribution_for_cycle 0]).  We assert per-cycle
    that the active-delegate pkh set is unchanged so the map remains
    valid for cycles 1..crd.  In the bootstrap-only test this holds:
    no deactivation / activation events occur during [init_first_cycles].

    Per-cycle stake values are read from [Selected_distribution_for_cycle
    c] (which proto threads into [select_bakers_at_cycle_end] as
    [stakes_pk] when firing for cycle [c]); they may differ from cycle
    0's stakes if any cycle-end rewards have been applied prior to the
    fire moment.

    Same tie-break caveat as v1: model uses [default_int_order = (<)];
    proto uses stateful "first in current credit_list".  With [1M; 2M;
    4M] tez balances + R = 12, ticks are empirically tie-free at every
    cycle in {0, 1, 2}; the first divergence (if any) is reported with
    cycle + position so a tie surfacing in larger configurations is
    locally diagnosable. *)
let tc_c1_v2_multi_cycle_round_trip () =
  let run () =
    let open Lwt_result_syntax in
    let constants = swrr_test_constants () in
    let*? accounts =
      Tezos_alpha_test_helpers.Account.generate_accounts
        (List.length tc_c1_v1_bootstrap_balances)
    in
    let bootstrap_accounts =
      Tezos_alpha_test_helpers.Account.make_bootstrap_accounts
        ~bootstrap_balances:tc_c1_v1_bootstrap_balances
        accounts
    in
    let parameters =
      Default_parameters.parameters_of_constants ~bootstrap_accounts constants
    in
    let* block =
      Tezos_alpha_test_helpers.Block.genesis_with_parameters parameters
    in
    let constants = block.constants in
    let* alpha_ctxt =
      Tezos_alpha_test_helpers.Block.get_alpha_ctxt block
    in
    let raw_ctxt = Alpha_context.Internal_for_tests.to_raw alpha_ctxt in
    let r = Z.of_int32 constants.blocks_per_cycle in
    let r_int = Int32.to_int constants.blocks_per_cycle in
    let cfg = SwrrModel.make_config ~r () in
    let crd = constants.consensus_rights_delay in
    (* Assert the test actually exercises >= 2 cycles; if crd ever drops
       to 0 we'd lose the multi-cycle dimension and would need to bake
       additional cycle-ends to recover it. *)
    if crd < 1 then
      Alcotest.failf
        "TC_C1 v2: consensus_rights_delay = %d, test requires >= 1 \
         for genuine multi-cycle coverage" crd ;
    (* Read (distribution, selected_bakers) for a single cycle.
       Sorts the distribution desc-by-pkh to recover proto's
       [init_credit_list] iteration order (see v1 commentary). *)
    let read_cycle_payload (target_cycle : Cycle_repr.t) =
      let* dist_opt =
        lift_proto
          (Storage.Stake.Selected_distribution_for_cycle.find
             raw_ctxt target_cycle)
      in
      let distribution =
        match dist_opt with
        | Some d -> d
        | None ->
            Alcotest.failf
              "TC_C1 v2: Selected_distribution_for_cycle missing for \
               cycle %a"
              Cycle_repr.pp target_cycle
      in
      let init_credit_list_order =
        List.sort
          (fun (a, _) (b, _) ->
            Signature.Public_key_hash.compare b a)
          distribution
      in
      let* sb_opt =
        lift_proto
          (Storage.Stake.Selected_bakers.find raw_ctxt target_cycle)
      in
      let selected_bakers =
        match sb_opt with
        | Some fa -> fa
        | None ->
            Alcotest.failf
              "TC_C1 v2: Selected_bakers missing for cycle %a"
              Cycle_repr.pp target_cycle
      in
      return (init_credit_list_order, selected_bakers)
    in
    let id_to_pkh_ref = ref [||] in
    let cycle_priors_ref = ref [||] in
    let mismatch = ref None in
    let rec loop_cycles c =
      if c > crd || !mismatch <> None then return_unit
      else
        let target_cycle = Cycle_repr.of_int32_exn (Int32.of_int c) in
        let* init_credit_list_order, selected_bakers =
          read_cycle_payload target_cycle
        in
        let n_delegates = List.length init_credit_list_order in
        if c = 0 then (
          Alcotest.(check int)
            "TC_C1 v2: 3 active delegates at cycle 0"
            3 n_delegates ;
          id_to_pkh_ref :=
            Array.of_list (List.map fst init_credit_list_order) ;
          cycle_priors_ref := Array.make n_delegates Z.zero)
        else (
          Alcotest.(check int)
            (Printf.sprintf
               "TC_C1 v2: delegate count stable at cycle %d" c)
            (Array.length !id_to_pkh_ref) n_delegates ;
          let pkh_set =
            List.fold_left
              (fun acc (pkh, _) ->
                Signature.Public_key_hash.Set.add pkh acc)
              Signature.Public_key_hash.Set.empty
              init_credit_list_order
          in
          Array.iter
            (fun pkh ->
              if not (Signature.Public_key_hash.Set.mem pkh pkh_set)
              then
                Alcotest.failf
                  "TC_C1 v2: cycle-0 pkh %a missing from cycle-%d \
                   distribution"
                  Signature.Public_key_hash.pp pkh c)
            !id_to_pkh_ref) ;
        let id_to_pkh = !id_to_pkh_ref in
        let cycle_priors = !cycle_priors_ref in
        (* 3 delegates → linear assoc lookup is fine.  Avoids
           dependence on the [Hashtbl] alias (shadowed by TzPervasives). *)
        let find_stake pkh =
          match
            List.find_opt
              (fun (p, _) -> Signature.Public_key_hash.equal p pkh)
              init_credit_list_order
          with
          | Some (_, s) -> s
          | None ->
              Alcotest.failf
                "TC_C1 v2: stake lookup failed for pkh %a at cycle %d"
                Signature.Public_key_hash.pp pkh c
        in
        let state =
          let l = ref [] in
          for i = Array.length id_to_pkh - 1 downto 0 do
            let pkh = id_to_pkh.(i) in
            let stake = find_stake pkh in
            let st_entry =
              SwrrModel.mk_delegate_state
                ~id:i
                ~stake:(Z.of_int64 (Stake_repr.staking_weight stake))
                ~credit:cycle_priors.(i)
            in
            l := st_entry :: !l
          done ;
          !l
        in
        let model_selected, final_state =
          SwrrModel.precompute_cycle cfg state
        in
        Alcotest.(check int)
          (Printf.sprintf
             "TC_C1 v2: model selected length at cycle %d" c)
          r_int (List.length model_selected) ;
        Alcotest.(check int)
          (Printf.sprintf
             "TC_C1 v2: proto Selected_bakers length at cycle %d" c)
          r_int (FA.length selected_bakers) ;
        let model_arr = Array.of_list model_selected in
        let i = ref 0 in
        while !mismatch = None && !i < r_int do
          let proto_pkh =
            (FA.get selected_bakers !i : Raw_context.consensus_pk)
              .delegate
          in
          let model_id = model_arr.(!i) in
          let model_pkh = id_to_pkh.(model_id) in
          if
            not
              (Signature.Public_key_hash.equal proto_pkh model_pkh)
          then mismatch := Some (c, !i, proto_pkh, model_id, model_pkh) ;
          incr i
        done ;
        List.iter
          (fun (st : SwrrModel.delegate_state) ->
            cycle_priors.(st.d_id) <- st.d_credit)
          final_state ;
        loop_cycles (c + 1)
    in
    let* () = loop_cycles 0 in
    (match !mismatch with
    | None -> ()
    | Some (cyc, pos, proto_pkh, model_id, model_pkh) ->
        Alcotest.failf
          "TC_C1 v2: divergence at cycle %d, position %d/%d:@\n\
          \  proto Selected_bakers[cycle=%d][%d].delegate = %a@\n\
          \  extracted SwrrModel selected[%d] = id %d @<-> %a@\n\
          \  (id <-> pkh map fixed at cycle 0 desc-by-pkh order;@\n\
          \   model tie-break = default_int_order; cycle priors chained@\n\
          \   from cycle %d's final_state.d_credit)"
          cyc pos r_int
          cyc pos Signature.Public_key_hash.pp proto_pkh
          pos model_id Signature.Public_key_hash.pp model_pkh
          (cyc - 1)) ;
    return_unit
  in
  match Lwt_main.run (run ()) with
  | Ok () -> ()
  | Error trace ->
      Alcotest.failf
        "TC_C1 v2: unexpected error: %a"
        Error_monad.pp_print_trace trace

(* =========================================================================
   TC_C1 v3 — production-path carry across cycle boundary (Tier 2 partial)
   ========================================================================= *)

(** TC_C1 v3 extends v2 past the [init_first_cycles] horizon.  Genesis
    fires SWRR sequentially for cycles 0..[consensus_rights_delay] at
    chain init; baking the end of cycle [c] triggers
    [Delegate_cycles.cycle_end] which (via
    [Stake_storage.snapshot_stake_distribution_and_compute_baking_rights])
    invokes [Swrr_sampler.select_bakers_at_cycle_end] with
    [target_cycle = c + consensus_rights_delay + 1] — i.e. SWRR fires
    through the PRODUCTION PATH for cycle [c + crd + 1], populating
    [Storage.Stake.Selected_bakers] one cycle further forward.

    The test bakes [n_extra_cycles = 2] cycle-ends after genesis so the
    production-path fire path is exercised TWICE (for cycles
    [crd + 1] and [crd + 2]) and iterates the same inductive
    chained-priors round-trip from v2 across cycles
    {0, 1, ..., crd + n_extra_cycles}.  This closes the CARRY half of
    the Tier-2 "cycle transition mixing carry / drop / new-delegate"
    row from [findings/UNCOVERED_EDGE_CASES.md]: credits carry
    deterministically across the cycle boundary, and the model side's
    `final_state.d_credit` matches what proto reads from
    [Storage.Contract.SWRR_credit] at the moment cycle [c + 1] fires
    (by determinism, since cycle [c]'s model selection = proto's
    `Selected_bakers c`).

    The DROP / NEW-DELEGATE halves of the Tier-2 row are deferred to
    a separate test (TC_C10) that perturbs the delegate set across
    cycles via [register_as_delegate] or forced deactivation.  v3
    therefore PARTIALLY covers the Tier-2 row; the row is not yet
    marked closed.

    Same tie-break caveat as v1 / v2: distinct stakes (1M/2M/4M tez)
    + R = 12 keep ticks empirically tie-free; the first divergence
    (if any) is reported with cycle + position + pkhs. *)

let tc_c1_v3_n_extra_cycles : int = 2

let tc_c1_v3_production_path_carry () =
  let run () =
    let open Lwt_result_syntax in
    let constants = swrr_test_constants () in
    let*? accounts =
      Tezos_alpha_test_helpers.Account.generate_accounts
        (List.length tc_c1_v1_bootstrap_balances)
    in
    let bootstrap_accounts =
      Tezos_alpha_test_helpers.Account.make_bootstrap_accounts
        ~bootstrap_balances:tc_c1_v1_bootstrap_balances
        accounts
    in
    let parameters =
      Default_parameters.parameters_of_constants ~bootstrap_accounts constants
    in
    let* block =
      Tezos_alpha_test_helpers.Block.genesis_with_parameters parameters
    in
    let constants = block.constants in
    let crd = constants.consensus_rights_delay in
    let max_cycle = crd + tc_c1_v3_n_extra_cycles in
    if tc_c1_v3_n_extra_cycles < 1 then
      Alcotest.failf
        "TC_C1 v3: n_extra_cycles = %d, test requires >= 1 to \
         exercise the production-path fire"
        tc_c1_v3_n_extra_cycles ;
    let r = Z.of_int32 constants.blocks_per_cycle in
    let r_int = Int32.to_int constants.blocks_per_cycle in
    let cfg = SwrrModel.make_config ~r () in
    (* Reader: given a raw_ctxt, fetches the (init_credit_list_order,
       selected_bakers) pair for [target_cycle], failing if either
       storage entry is missing.  Used twice: once against the
       genesis ctxt (cycles 0..crd, populated by [init_first_cycles])
       and once against the post-bake ctxt (cycles
       crd+1..crd+n_extra_cycles, populated by the production-path
       fire).  This two-phase capture is necessary because
       [Selected_distribution_for_cycle] storage gets cleaned up
       outside the [blocks_preservation_cycles] retention window
       (cycles 0..crd are stale once the chain has progressed past
       cycle [blocks_preservation_cycles]). *)
    let read_cycle_payload raw_ctxt (target_cycle : Cycle_repr.t) =
      let* dist_opt =
        lift_proto
          (Storage.Stake.Selected_distribution_for_cycle.find
             raw_ctxt target_cycle)
      in
      let distribution =
        match dist_opt with
        | Some d -> d
        | None ->
            Alcotest.failf
              "TC_C1 v3: Selected_distribution_for_cycle missing for \
               cycle %a"
              Cycle_repr.pp target_cycle
      in
      let init_credit_list_order =
        List.sort
          (fun (a, _) (b, _) ->
            Signature.Public_key_hash.compare b a)
          distribution
      in
      let* sb_opt =
        lift_proto
          (Storage.Stake.Selected_bakers.find raw_ctxt target_cycle)
      in
      let selected_bakers =
        match sb_opt with
        | Some fa -> fa
        | None ->
            Alcotest.failf
              "TC_C1 v3: Selected_bakers missing for cycle %a"
              Cycle_repr.pp target_cycle
      in
      return (init_credit_list_order, selected_bakers)
    in
    (* Phase 1: capture cycles 0..crd from the genesis ctxt. *)
    let* alpha_ctxt_genesis =
      Tezos_alpha_test_helpers.Block.get_alpha_ctxt block
    in
    let raw_ctxt_genesis =
      Alpha_context.Internal_for_tests.to_raw alpha_ctxt_genesis
    in
    let payloads_pre = Array.make (max_cycle + 1) None in
    let rec capture_pre c =
      if c > crd then return_unit
      else
        let target_cycle = Cycle_repr.of_int32_exn (Int32.of_int c) in
        let* p = read_cycle_payload raw_ctxt_genesis target_cycle in
        payloads_pre.(c) <- Some p ;
        capture_pre (c + 1)
    in
    let* () = capture_pre 0 in
    (* Phase 2: bake [n_extra_cycles] cycle-ends so SWRR fires through
       the production path for cycles
       [crd + 1, ..., crd + n_extra_cycles], then capture those
       payloads from the post-bake ctxt. *)
    let* block =
      Tezos_alpha_test_helpers.Block.bake_until_n_cycle_end
        tc_c1_v3_n_extra_cycles
        block
    in
    let* alpha_ctxt_post =
      Tezos_alpha_test_helpers.Block.get_alpha_ctxt block
    in
    let raw_ctxt_post =
      Alpha_context.Internal_for_tests.to_raw alpha_ctxt_post
    in
    let rec capture_post c =
      if c > max_cycle then return_unit
      else
        let target_cycle = Cycle_repr.of_int32_exn (Int32.of_int c) in
        let* p = read_cycle_payload raw_ctxt_post target_cycle in
        payloads_pre.(c) <- Some p ;
        capture_post (c + 1)
    in
    let* () = capture_post (crd + 1) in
    let id_to_pkh_ref = ref [||] in
    let cycle_priors_ref = ref [||] in
    let mismatch = ref None in
    let rec loop_cycles c =
      if c > max_cycle || !mismatch <> None then return_unit
      else
        let init_credit_list_order, selected_bakers =
          match payloads_pre.(c) with
          | Some p -> p
          | None ->
              Alcotest.failf
                "TC_C1 v3: payload missing for cycle %d (capture-phase \
                 bug)" c
        in
        let n_delegates = List.length init_credit_list_order in
        if c = 0 then (
          Alcotest.(check int)
            "TC_C1 v3: 3 active delegates at cycle 0"
            3 n_delegates ;
          id_to_pkh_ref :=
            Array.of_list (List.map fst init_credit_list_order) ;
          cycle_priors_ref := Array.make n_delegates Z.zero)
        else (
          Alcotest.(check int)
            (Printf.sprintf
               "TC_C1 v3: delegate count stable at cycle %d" c)
            (Array.length !id_to_pkh_ref) n_delegates ;
          let pkh_set =
            List.fold_left
              (fun acc (pkh, _) ->
                Signature.Public_key_hash.Set.add pkh acc)
              Signature.Public_key_hash.Set.empty
              init_credit_list_order
          in
          Array.iter
            (fun pkh ->
              if not (Signature.Public_key_hash.Set.mem pkh pkh_set)
              then
                Alcotest.failf
                  "TC_C1 v3: cycle-0 pkh %a missing from cycle-%d \
                   distribution"
                  Signature.Public_key_hash.pp pkh c)
            !id_to_pkh_ref) ;
        let id_to_pkh = !id_to_pkh_ref in
        let cycle_priors = !cycle_priors_ref in
        let find_stake pkh =
          match
            List.find_opt
              (fun (p, _) -> Signature.Public_key_hash.equal p pkh)
              init_credit_list_order
          with
          | Some (_, s) -> s
          | None ->
              Alcotest.failf
                "TC_C1 v3: stake lookup failed for pkh %a at cycle %d"
                Signature.Public_key_hash.pp pkh c
        in
        let state =
          let l = ref [] in
          for i = Array.length id_to_pkh - 1 downto 0 do
            let pkh = id_to_pkh.(i) in
            let stake = find_stake pkh in
            let st_entry =
              SwrrModel.mk_delegate_state
                ~id:i
                ~stake:(Z.of_int64 (Stake_repr.staking_weight stake))
                ~credit:cycle_priors.(i)
            in
            l := st_entry :: !l
          done ;
          !l
        in
        let model_selected, final_state =
          SwrrModel.precompute_cycle cfg state
        in
        Alcotest.(check int)
          (Printf.sprintf
             "TC_C1 v3: model selected length at cycle %d" c)
          r_int (List.length model_selected) ;
        Alcotest.(check int)
          (Printf.sprintf
             "TC_C1 v3: proto Selected_bakers length at cycle %d" c)
          r_int (FA.length selected_bakers) ;
        let model_arr = Array.of_list model_selected in
        let i = ref 0 in
        while !mismatch = None && !i < r_int do
          let proto_pkh =
            (FA.get selected_bakers !i : Raw_context.consensus_pk)
              .delegate
          in
          let model_id = model_arr.(!i) in
          let model_pkh = id_to_pkh.(model_id) in
          if
            not
              (Signature.Public_key_hash.equal proto_pkh model_pkh)
          then mismatch := Some (c, !i, proto_pkh, model_id, model_pkh) ;
          incr i
        done ;
        List.iter
          (fun (st : SwrrModel.delegate_state) ->
            cycle_priors.(st.d_id) <- st.d_credit)
          final_state ;
        loop_cycles (c + 1)
    in
    let* () = loop_cycles 0 in
    (match !mismatch with
    | None -> ()
    | Some (cyc, pos, proto_pkh, model_id, model_pkh) ->
        Alcotest.failf
          "TC_C1 v3: divergence at cycle %d, position %d/%d:@\n\
          \  proto Selected_bakers[cycle=%d][%d].delegate = %a@\n\
          \  extracted SwrrModel selected[%d] = id %d @<-> %a@\n\
          \  (max_cycle = %d = crd (%d) + n_extra_cycles (%d);@\n\
          \   id <-> pkh map fixed at cycle 0 desc-by-pkh order;@\n\
          \   model tie-break = default_int_order; cycle priors chained@\n\
          \   from cycle %d's final_state.d_credit)"
          cyc pos r_int
          cyc pos Signature.Public_key_hash.pp proto_pkh
          pos model_id Signature.Public_key_hash.pp model_pkh
          max_cycle crd tc_c1_v3_n_extra_cycles
          (cyc - 1)) ;
    return_unit
  in
  match Lwt_main.run (run ()) with
  | Ok () -> ()
  | Error trace ->
      Alcotest.failf
        "TC_C1 v3: unexpected error: %a"
        Error_monad.pp_print_trace trace

(* =========================================================================
   TC_C3 — singleton-delegate live round-trip (Tier 1)
   ========================================================================= *)

(** Tier-1 trust-root scenario from [findings/UNCOVERED_EDGE_CASES.md]:
    a chain with one active delegate.  The SWRR tick reduces to identity
    on the delegate's credit (post-increment - S0 = stake_0 + credit_0 -
    stake_0 = credit_0), so the same delegate is selected at every
    position.  P4 conservation degenerates to "all R positions belong to
    the unique delegate".

    Exercises:
      (i)   the proto's [assert (total_stake > 0)] at
            [swrr_sampler.ml:159] is satisfied,
      (ii)  the model's argmax-over-a-singleton tie-break path,
      (iii) a full live-chain round-trip diff in the degenerate-stakes
            configuration (no ties possible — only one candidate per
            tick).

    Genesis uses 4M tez for the lone delegate (same magnitude as
    TC_C1 v1's top balance) so the minimal-stake threshold is well
    cleared. *)
let tc_c3_singleton_delegate_balance : int64 = 4_000_000_000_000L

let tc_c3_singleton_delegate () =
  let run () =
    let open Lwt_result_syntax in
    let constants = swrr_test_constants () in
    let*? accounts = Tezos_alpha_test_helpers.Account.generate_accounts 1 in
    let bootstrap_accounts =
      Tezos_alpha_test_helpers.Account.make_bootstrap_accounts
        ~bootstrap_balances:[tc_c3_singleton_delegate_balance]
        accounts
    in
    let parameters =
      Default_parameters.parameters_of_constants ~bootstrap_accounts constants
    in
    let* block =
      Tezos_alpha_test_helpers.Block.genesis_with_parameters parameters
    in
    let constants = block.constants in
    let* alpha_ctxt =
      Tezos_alpha_test_helpers.Block.get_alpha_ctxt block
    in
    let raw_ctxt = Alpha_context.Internal_for_tests.to_raw alpha_ctxt in
    let target_cycle = Cycle_repr.root in
    let* dist_opt =
      lift_proto
        (Storage.Stake.Selected_distribution_for_cycle.find
           raw_ctxt target_cycle)
    in
    let distribution =
      match dist_opt with
      | Some d -> d
      | None ->
          Alcotest.failf
            "TC_C3: Selected_distribution_for_cycle missing for cycle %a"
            Cycle_repr.pp target_cycle
    in
    Alcotest.(check int)
      "TC_C3: exactly 1 active delegate"
      1 (List.length distribution) ;
    let unique_pkh, unique_stake =
      match distribution with
      | [(pkh, stake)] -> (pkh, stake)
      | _ -> assert false
    in
    let* sb_opt =
      lift_proto
        (Storage.Stake.Selected_bakers.find raw_ctxt target_cycle)
    in
    let selected_bakers =
      match sb_opt with
      | Some fa -> fa
      | None ->
          Alcotest.failf
            "TC_C3: Selected_bakers missing for cycle %a"
            Cycle_repr.pp target_cycle
    in
    let r_int = Int32.to_int constants.blocks_per_cycle in
    Alcotest.(check int)
      "TC_C3: Selected_bakers length = blocks_per_cycle"
      r_int (FA.length selected_bakers) ;
    (* P4 degenerate: every position belongs to the unique delegate. *)
    let proto_bad = ref None in
    for i = 0 to r_int - 1 do
      if !proto_bad = None then
        let pkh =
          (FA.get selected_bakers i : Raw_context.consensus_pk).delegate
        in
        if not (Signature.Public_key_hash.equal pkh unique_pkh) then
          proto_bad := Some (i, pkh)
    done ;
    (match !proto_bad with
    | None -> ()
    | Some (pos, pkh) ->
        Alcotest.failf
          "TC_C3: proto Selected_bakers[%d].delegate = %a, expected %a"
          pos
          Signature.Public_key_hash.pp pkh
          Signature.Public_key_hash.pp unique_pkh) ;
    (* Round-trip the extracted model.  With one delegate the priors
       are trivially zero and the selection is determined. *)
    let r = Z.of_int32 constants.blocks_per_cycle in
    let cfg = SwrrModel.make_config ~r () in
    let state =
      [
        SwrrModel.mk_delegate_state
          ~id:0
          ~stake:(Z.of_int64 (Stake_repr.staking_weight unique_stake))
          ~credit:Z.zero;
      ]
    in
    let model_selected, _final = SwrrModel.precompute_cycle cfg state in
    Alcotest.(check int)
      "TC_C3: model selected length = R"
      r_int (List.length model_selected) ;
    List.iteri
      (fun i d ->
        Alcotest.(check int)
          (Printf.sprintf "TC_C3: model selected[%d] = 0" i)
          0 d)
      model_selected ;
    return_unit
  in
  match Lwt_main.run (run ()) with
  | Ok () -> ()
  | Error trace ->
      Alcotest.failf
        "TC_C3: unexpected error: %a"
        Error_monad.pp_print_trace trace

(* =========================================================================
   TC_C4 — feature flag = false guard (Tier 1)
   ========================================================================= *)

(** Tier-1 trust-root scenario from [findings/UNCOVERED_EDGE_CASES.md]:
    when [swrr_new_baker_lottery_enable = false], the proto routes
    cycle-end baker selection through [Delegate_sampler_state]
    (Alias / Sampler path; see [delegate_sampler.ml:413-418]),
    NOT through [Swrr_sampler.select_bakers_at_cycle_end].  In that
    case [Storage.Stake.Selected_bakers] is never written and its
    [find] must return [None] for every cycle.

    The model side of the harness is irrelevant here (extracted
    [SwrrModel] should not run when the flag is off; the conformance
    contract reduces to "proto storage absent → harness refuses to
    run the round-trip path").  This test exercises the negative
    branch: same genesis path as TC_C1 v0, but with the flag flipped
    off, then asserts [Selected_bakers.find] returns [None] at
    [Cycle_repr.root] (the same cycle TC_C1 v1 / v2 / TC_C3 read
    from the genesis context). *)
let swrr_test_constants_disabled () =
  let c =
    Tezos_protocol_alpha_parameters.Default_parameters.constants_test
  in
  {c with
    swrr_new_baker_lottery_enable = false;
    consensus_threshold_size = 0}

let tc_c4_feature_flag_disabled () =
  let run () =
    let open Lwt_result_syntax in
    let constants = swrr_test_constants_disabled () in
    let*? accounts = Tezos_alpha_test_helpers.Account.generate_accounts 3 in
    let bootstrap_accounts =
      Tezos_alpha_test_helpers.Account.make_bootstrap_accounts accounts
    in
    let parameters =
      Default_parameters.parameters_of_constants ~bootstrap_accounts constants
    in
    let* block =
      Tezos_alpha_test_helpers.Block.genesis_with_parameters parameters
    in
    let* alpha_ctxt =
      Tezos_alpha_test_helpers.Block.get_alpha_ctxt block
    in
    let raw_ctxt = Alpha_context.Internal_for_tests.to_raw alpha_ctxt in
    let target_cycle = Cycle_repr.root in
    let* sb_opt =
      lift_proto
        (Storage.Stake.Selected_bakers.find raw_ctxt target_cycle)
    in
    (match sb_opt with
    | None -> ()
    | Some fa ->
        Alcotest.failf
          "TC_C4: Selected_bakers UNEXPECTEDLY present at cycle %a \
           (length %d) with swrr_new_baker_lottery_enable = false"
          Cycle_repr.pp target_cycle
          (FA.length fa)) ;
    return_unit
  in
  match Lwt_main.run (run ()) with
  | Ok () -> ()
  | Error trace ->
      Alcotest.failf
        "TC_C4: unexpected error: %a"
        Error_monad.pp_print_trace trace

(* =========================================================================
   TC_C5 — newcomer zero-credit semantics (Tier 1)
   ========================================================================= *)

(** Tier-1 trust-root scenario from [findings/UNCOVERED_EDGE_CASES.md]:
    when a delegate enters [stakes_pk] without a prior [SWRR_credit]
    storage entry — the "newcomer" case — the proto initialises its
    credit to zero via [Option.value ~default:Z.zero credit_opt] at
    [swrr_sampler.ml:141-145].  This test exercises the storage-level
    semantics behind that property.

    Two-part assertion:

      (a) Bootstrap-delegate population.  After [init_first_cycles]
          fires SWRR for cycles 0..[consensus_rights_delay] at
          genesis, every bootstrap delegate appears in
          [Storage.Contract.SWRR_credit] (per [swrr_sampler.ml:236-244]
          which adds an entry for each delegate in [stakes_pk] at the
          end of each cycle fire).  We check [find = Some _] for each
          bootstrap pkh AND assert at least one entry is non-zero
          (rules out the trivial "all zeros" failure mode of the
          storage layer).

      (b) Non-registered-pkh absence.  A fresh
          [Account.new_account ()] that has NOT been added to the
          bootstrap set returns [None] from
          [Storage.Contract.SWRR_credit.find].  This [None] is exactly
          the case that [swrr_sampler.ml:145] defaults to [Z.zero] —
          so this account, were it ever to enter [stakes_pk] at any
          future cycle, would do so at zero credit.

    Equivalent specification target: the model's [cycle_transition]
    initialises new delegates' credits to zero ([SwrrSpec.v]).  This
    test provides the storage-level grounding for that model
    behaviour without requiring a mid-chain delegate registration
    (which would need [register_as_delegate] op encoding + a
    deeper baking harness; deferred for a richer TC_C5 extension). *)
let tc_c5_newcomer_zero_credit_semantics () =
  let run () =
    let open Lwt_result_syntax in
    let constants = swrr_test_constants () in
    (* Same distinct-balance genesis as TC_C1 v1 so init_first_cycles
       fires SWRR non-trivially across cycles 0..crd. *)
    let*? accounts =
      Tezos_alpha_test_helpers.Account.generate_accounts
        (List.length tc_c1_v1_bootstrap_balances)
    in
    let bootstrap_accounts =
      Tezos_alpha_test_helpers.Account.make_bootstrap_accounts
        ~bootstrap_balances:tc_c1_v1_bootstrap_balances
        accounts
    in
    let parameters =
      Default_parameters.parameters_of_constants ~bootstrap_accounts constants
    in
    let* block =
      Tezos_alpha_test_helpers.Block.genesis_with_parameters parameters
    in
    let* alpha_ctxt =
      Tezos_alpha_test_helpers.Block.get_alpha_ctxt block
    in
    let raw_ctxt = Alpha_context.Internal_for_tests.to_raw alpha_ctxt in
    let bootstrap_pkhs =
      List.map
        (fun (acc : Tezos_alpha_test_helpers.Account.t) -> acc.pkh)
        accounts
    in
    (* (a) Bootstrap delegates have SWRR_credit entries after
       init_first_cycles.  Read each pkh sequentially via a small
       recursive helper (avoids relying on a particular Lwt
       list-iter variant from the protocol env). *)
    let rec scan_bootstraps pkhs acc =
      match pkhs with
      | [] -> return (List.rev acc)
      | pkh :: rest ->
          let* credit_opt =
            lift_proto
              (Storage.Contract.SWRR_credit.find
                 raw_ctxt
                 (Contract_repr.Implicit pkh))
          in
          scan_bootstraps rest ((pkh, credit_opt) :: acc)
    in
    let* bootstrap_credits = scan_bootstraps bootstrap_pkhs [] in
    List.iter
      (fun (pkh, opt) ->
        match opt with
        | Some _ -> ()
        | None ->
            Alcotest.failf
              "TC_C5: bootstrap pkh %a UNEXPECTEDLY absent from \
               SWRR_credit storage (expected Some _ after \
               init_first_cycles)"
              Signature.Public_key_hash.pp pkh)
      bootstrap_credits ;
    let any_nonzero =
      List.exists
        (fun (_, opt) ->
          match opt with
          | Some z -> not (Z.equal z Z.zero)
          | None -> false)
        bootstrap_credits
    in
    Alcotest.(check bool)
      "TC_C5: at least one bootstrap delegate has non-zero credit \
       after init_first_cycles (rules out trivial all-zeros storage)"
      true any_nonzero ;
    (* (b) Fresh non-registered pkh returns None from SWRR_credit
       storage, i.e. the newcomer entry-point at zero credit per
       [swrr_sampler.ml:141-145]'s [Option.value ~default:Z.zero]. *)
    let fresh_account = Tezos_alpha_test_helpers.Account.new_account () in
    let bootstrap_set =
      List.fold_left
        (fun acc pkh -> Signature.Public_key_hash.Set.add pkh acc)
        Signature.Public_key_hash.Set.empty
        bootstrap_pkhs
    in
    Alcotest.(check bool)
      "TC_C5: fresh account pkh is distinct from the bootstrap set"
      false
      (Signature.Public_key_hash.Set.mem fresh_account.pkh bootstrap_set) ;
    let* fresh_credit_opt =
      lift_proto
        (Storage.Contract.SWRR_credit.find
           raw_ctxt
           (Contract_repr.Implicit fresh_account.pkh))
    in
    (match fresh_credit_opt with
    | None -> ()
    | Some z ->
        Alcotest.failf
          "TC_C5: fresh pkh %a UNEXPECTEDLY present in SWRR_credit \
           storage with credit %s (expected None for a non-delegate \
           pkh; would break the [Option.value ~default:Z.zero] \
           newcomer semantics at swrr_sampler.ml:145)"
          Signature.Public_key_hash.pp fresh_account.pkh
          (Z.to_string z)) ;
    return_unit
  in
  match Lwt_main.run (run ()) with
  | Ok () -> ()
  | Error trace ->
      Alcotest.failf
        "TC_C5: unexpected error: %a"
        Error_monad.pp_print_trace trace

(* =========================================================================
   TC_C6 — deactivation credit reset (Tier 1)
   ========================================================================= *)

(** Tier-1 trust-root scenario from [findings/UNCOVERED_EDGE_CASES.md]:
    "Deactivation reset clears negative credit".  Per
    [swrr_sampler.ml:272-297]
    ([reset_credit_for_deactivated_delegates]), when a delegate is
    deactivated at cycle-end, its [SWRR_credit] entry is overwritten
    to [Z.zero] via [Storage.Contract.SWRR_credit.add ctxt (Implicit
    pkh) Z.zero].  This prevents large negative credits accumulated
    during deactivation periods from disadvantaging a reactivated
    delegate (rationale documented at [swrr_sampler.ml:274-278]).

    The test drives the reset function directly (rather than baking
    through enough cycles to trigger natural deactivation) so the
    contract under test is the reset itself, not the inactivity
    detection that produces the deactivated-delegates list.  Two
    assertions:

      (a) Target delegate's credit is reset to exactly [Z.zero] —
          even when the pre-reset value is NEGATIVE (the case the
          Tier-1 row specifically calls out).  We seed a guaranteed
          negative value via direct [SWRR_credit.add] so the reset
          has something to clear, then drive the reset and confirm
          the post-reset value is [Some Z.zero] (the storage uses
          [.add] which creates-or-overwrites, hence [Some] not
          [None]).

      (b) Bystander delegate's credit is unchanged.  Confirms the
          reset is scoped strictly to the input pkh list and does
          not perturb other delegates' state.

    Open extension (deferred): full baking-driven scenario that
    exercises [Delegate_cycles.update_activity] → integration with
    [reset_credit_for_deactivated_delegates] across a real
    [tolerated_inactivity_period] gap.  Tracked in
    `findings/UNCOVERED_EDGE_CASES.md §Settled`. *)
let tc_c6_deactivation_credit_reset () =
  let run () =
    let open Lwt_result_syntax in
    let constants = swrr_test_constants () in
    let*? accounts =
      Tezos_alpha_test_helpers.Account.generate_accounts
        (List.length tc_c1_v1_bootstrap_balances)
    in
    let bootstrap_accounts =
      Tezos_alpha_test_helpers.Account.make_bootstrap_accounts
        ~bootstrap_balances:tc_c1_v1_bootstrap_balances
        accounts
    in
    let parameters =
      Default_parameters.parameters_of_constants ~bootstrap_accounts constants
    in
    let* block =
      Tezos_alpha_test_helpers.Block.genesis_with_parameters parameters
    in
    let* alpha_ctxt =
      Tezos_alpha_test_helpers.Block.get_alpha_ctxt block
    in
    let raw_ctxt0 = Alpha_context.Internal_for_tests.to_raw alpha_ctxt in
    let bootstrap_pkhs =
      List.map
        (fun (acc : Tezos_alpha_test_helpers.Account.t) -> acc.pkh)
        accounts
    in
    let target_pkh, bystander_pkh =
      match bootstrap_pkhs with
      | a :: b :: _ -> (a, b)
      | _ -> assert false
    in
    (* Seed the target delegate's SWRR_credit to a guaranteed
       negative value, overwriting whatever init_first_cycles
       wrote.  -100_000 is sufficiently large in absolute value
       to be unambiguously distinct from any naturally-occurring
       post-init credit (which is on the order of ±(R - 1) * S0
       scaled by the smallest stake; for stakes 1M/2M/4M tez and
       R = 12 across crd+1 cycles, magnitudes stay below 1e9). *)
    let target_seed = Z.of_int (-100_000) in
    let*! seed_res =
      Storage.Contract.SWRR_credit.add
        raw_ctxt0
        (Contract_repr.Implicit target_pkh)
        target_seed
    in
    let*? raw_ctxt1 = Environment.wrap_tzresult (Ok seed_res) in
    (* Snapshot the bystander credit BEFORE the reset call so we
       can assert it's unchanged after. *)
    let* bystander_before =
      lift_proto
        (Storage.Contract.SWRR_credit.find
           raw_ctxt1
           (Contract_repr.Implicit bystander_pkh))
    in
    let bystander_before_credit =
      match bystander_before with
      | Some z -> z
      | None ->
          Alcotest.failf
            "TC_C6: bystander pkh %a missing from SWRR_credit \
             pre-reset (expected Some _ after init_first_cycles)"
            Signature.Public_key_hash.pp bystander_pkh
    in
    (* Drive the function under test. *)
    let* raw_ctxt2 =
      lift_proto
        (Swrr_sampler.reset_credit_for_deactivated_delegates
           raw_ctxt1
           [target_pkh])
    in
    (* (a) Target's credit is now exactly Z.zero. *)
    let* target_after =
      lift_proto
        (Storage.Contract.SWRR_credit.find
           raw_ctxt2
           (Contract_repr.Implicit target_pkh))
    in
    (match target_after with
    | Some z when Z.equal z Z.zero -> ()
    | Some z ->
        Alcotest.failf
          "TC_C6: target pkh %a SWRR_credit post-reset = %s \
           (pre-reset seed = %s); expected 0"
          Signature.Public_key_hash.pp target_pkh
          (Z.to_string z)
          (Z.to_string target_seed)
    | None ->
        Alcotest.failf
          "TC_C6: target pkh %a SWRR_credit post-reset is None; \
           expected Some 0 (reset uses [.add] which creates or \
           overwrites)"
          Signature.Public_key_hash.pp target_pkh) ;
    (* (b) Bystander's credit unchanged. *)
    let* bystander_after =
      lift_proto
        (Storage.Contract.SWRR_credit.find
           raw_ctxt2
           (Contract_repr.Implicit bystander_pkh))
    in
    (match bystander_after with
    | Some z when Z.equal z bystander_before_credit -> ()
    | Some z ->
        Alcotest.failf
          "TC_C6: bystander pkh %a SWRR_credit changed by reset \
           call: before = %s, after = %s (expected unchanged)"
          Signature.Public_key_hash.pp bystander_pkh
          (Z.to_string bystander_before_credit)
          (Z.to_string z)
    | None ->
        Alcotest.failf
          "TC_C6: bystander pkh %a SWRR_credit disappeared after \
           reset call (expected unchanged)"
          Signature.Public_key_hash.pp bystander_pkh) ;
    return_unit
  in
  match Lwt_main.run (run ()) with
  | Ok () -> ()
  | Error trace ->
      Alcotest.failf
        "TC_C6: unexpected error: %a"
        Error_monad.pp_print_trace trace

(* =========================================================================
   TC_C7 — round mod-wrap + level boundary (Tier 3)
   ========================================================================= *)

(** Tier-3 boundary-value scenarios from
    [findings/UNCOVERED_EDGE_CASES.md]:

      - Level = 0 (cycle_position = 0) lookup, round 0 (Def 3.4).
      - Level = R - 1 lookup, round 0.
      - Round mod-wrap boundary: round 0, 1, R - 1, R, 2 R + 1.

    These are unified into a single test exercising
    [Swrr_sampler.get_baker]'s idx formula
      [idx = (cycle_position + 3 * round) mod R]
    ([swrr_sampler.ml:265]) directly.  For each (cycle_position p,
    round r) test point in cycle 0, we (1) construct the
    [Level_repr.t] via [Level_storage.first_level_in_cycle] +
    [Level_storage.add p], (2) construct the [Round_repr.t] via
    [Round_repr.of_int r], (3) call [Swrr_sampler.get_baker
    raw_ctxt level round], and (4) assert the returned
    [consensus_pk.delegate] equals [Selected_bakers[(p + 3*r) mod
    R].delegate] — using the proto's own [Selected_bakers] storage
    as the oracle.

    This verifies Def 3.4 against the proto's implementation across
    7 boundary points:
      (0, 0)           — first slot, round 0.
      (R - 1, 0)       — last slot, round 0.
      (0, 1)           — round-1 idx step (+3 mod R).
      (0, R - 1)       — large round within first wrap.
      (0, R)           — exact mod-wrap (3 R mod R = 0; same as r=0).
      (1, 2 R + 1)     — double wrap; idx = (1 + 6 R + 3) mod R = 4.
      (R - 1, R - 1)   — both arguments near the boundary
                         simultaneously. *)
let tc_c7_round_modwrap_boundary () =
  let run () =
    let open Lwt_result_syntax in
    let constants = swrr_test_constants () in
    let*? accounts =
      Tezos_alpha_test_helpers.Account.generate_accounts
        (List.length tc_c1_v1_bootstrap_balances)
    in
    let bootstrap_accounts =
      Tezos_alpha_test_helpers.Account.make_bootstrap_accounts
        ~bootstrap_balances:tc_c1_v1_bootstrap_balances
        accounts
    in
    let parameters =
      Default_parameters.parameters_of_constants ~bootstrap_accounts constants
    in
    let* block =
      Tezos_alpha_test_helpers.Block.genesis_with_parameters parameters
    in
    let constants = block.constants in
    let r_int = Int32.to_int constants.blocks_per_cycle in
    let* alpha_ctxt =
      Tezos_alpha_test_helpers.Block.get_alpha_ctxt block
    in
    let raw_ctxt = Alpha_context.Internal_for_tests.to_raw alpha_ctxt in
    let target_cycle = Cycle_repr.root in
    let* sb_opt =
      lift_proto
        (Storage.Stake.Selected_bakers.find raw_ctxt target_cycle)
    in
    let selected_bakers =
      match sb_opt with
      | Some fa -> fa
      | None ->
          Alcotest.failf
            "TC_C7: Selected_bakers missing for cycle %a"
            Cycle_repr.pp target_cycle
    in
    Alcotest.(check int)
      "TC_C7: Selected_bakers length = blocks_per_cycle"
      r_int (FA.length selected_bakers) ;
    let first_level =
      Level_storage.first_level_in_cycle raw_ctxt target_cycle
    in
    let check_point p r =
      let level = Level_storage.add raw_ctxt first_level p in
      let*? round_repr =
        Environment.wrap_tzresult (Round_repr.of_int r)
      in
      let* _ctxt, baker_opt =
        lift_proto (Swrr_sampler.get_baker raw_ctxt level round_repr)
      in
      let proto_pkh =
        match baker_opt with
        | Some (pk : Raw_context.consensus_pk) -> pk.delegate
        | None ->
            Alcotest.failf
              "TC_C7: get_baker returned None at (cycle_position %d, \
               round %d) — expected Some _"
              p r
      in
      let expected_idx = (p + (3 * r)) mod r_int in
      let expected_pkh =
        (FA.get selected_bakers expected_idx : Raw_context.consensus_pk)
          .delegate
      in
      Alcotest.(check bool)
        (Printf.sprintf
           "TC_C7: get_baker(cycle_position=%d, round=%d) = \
            Selected_bakers[%d] (Def 3.4 idx formula)"
           p r expected_idx)
        true
        (Signature.Public_key_hash.equal proto_pkh expected_pkh) ;
      return_unit
    in
    let* () = check_point 0 0 in
    let* () = check_point (r_int - 1) 0 in
    let* () = check_point 0 1 in
    let* () = check_point 0 (r_int - 1) in
    let* () = check_point 0 r_int in
    let* () = check_point 1 ((2 * r_int) + 1) in
    let* () = check_point (r_int - 1) (r_int - 1) in
    return_unit
  in
  match Lwt_main.run (run ()) with
  | Ok () -> ()
  | Error trace ->
      Alcotest.failf
        "TC_C7: unexpected error: %a"
        Error_monad.pp_print_trace trace

(* =========================================================================
   TC_C8 — credit boundary pure-model coverage (Tier 3)
   ========================================================================= *)

(** Tier-3 boundary-value scenarios from
    [findings/UNCOVERED_EDGE_CASES.md]:

      - Credit = -(S - 1) (just inside lower bound) — Lemma 3.1.
      - Credit = S - 1 (just inside upper bound) — Lemma 3.1.

    Exercises the extracted [SwrrModel.precompute_cycle] on
    three-delegate states with initial credits at the boundary of
    the [credit_bound] Lemma 3.1 territory (|c| <= S during cycle
    execution).  Three sub-scenarios:

      - Upper boundary: priors `(S-1, 0, 0)` — delegate 0 enters
        the cycle with maximally-positive credit.
      - Lower boundary: priors `(-(S-1), 0, 0)` — delegate 0 enters
        with maximally-negative credit (the case
        `reset_credit_for_deactivated_delegates` exists to clean
        up; see TC_C6).
      - Mixed: priors `(S-1, 0, -(S-1))` — both boundaries
        present simultaneously, sum = 0 (cleanest conservation
        check).

    For each scenario assert (i) [precompute_cycle] returns
    exactly [R] selections, (ii) every selected id is a valid
    delegate id, (iii) the conservation identity
    [sum(final_credits) = sum(initial_credits)] holds (P4 at the
    one-cycle level — since [sum_stake = S0] cancels with the
    per-tick winner deduction, the cumulative drift is zero).

    This is a pure-model coverage test (no proto interaction), in
    the same family as TC_S1.  A full conformance round-trip with
    seeded priors and a real cycle-end fire would require
    [Alpha_context.Internal_for_tests.from_raw] (currently not
    exposed) or direct invocation of
    [Swrr_sampler.select_bakers_at_cycle_end] with synthetic
    [stakes_pk] (consensus_pk construction is non-trivial in a
    test).  Both deferred. *)
let tc_c8_credit_boundary_pure_model () =
  let r_int = 12 in
  let r = Z.of_int r_int in
  let cfg = SwrrModel.make_config ~r () in
  let stake_0 = Z.of_int 3 in
  let stake_1 = Z.of_int 2 in
  let stake_2 = Z.of_int 4 in
  let total_stake = Z.of_int 9 in
  let upper = Z.sub total_stake Z.one in
  let lower = Z.neg upper in
  let check name (c0, c1, c2) =
    let initial_sum = Z.add c0 (Z.add c1 c2) in
    let state =
      [
        SwrrModel.mk_delegate_state ~id:0 ~stake:stake_0 ~credit:c0;
        SwrrModel.mk_delegate_state ~id:1 ~stake:stake_1 ~credit:c1;
        SwrrModel.mk_delegate_state ~id:2 ~stake:stake_2 ~credit:c2;
      ]
    in
    let selected, final = SwrrModel.precompute_cycle cfg state in
    Alcotest.(check int)
      (Printf.sprintf "TC_C8 %s: selected length = R" name)
      r_int (List.length selected) ;
    List.iter
      (fun id ->
        if not (id = 0 || id = 1 || id = 2) then
          Alcotest.failf
            "TC_C8 %s: selected id %d out of valid delegate range \
             {0,1,2}"
            name id)
      selected ;
    let final_sum =
      List.fold_left
        (fun acc (st : SwrrModel.delegate_state) -> Z.add acc st.d_credit)
        Z.zero
        final
    in
    if not (Z.equal final_sum initial_sum) then
      Alcotest.failf
        "TC_C8 %s: conservation broken — sum(final_credits) = %s, \
         sum(initial_credits) = %s (P4: sum_stake = S0, so per-tick \
         drift = sum_stake - S0 = 0; cumulative drift over R ticks \
         must be 0)"
        name
        (Z.to_string final_sum)
        (Z.to_string initial_sum)
  in
  check "upper boundary" (upper, Z.zero, Z.zero) ;
  check "lower boundary" (lower, Z.zero, Z.zero) ;
  check "mixed boundaries" (upper, Z.zero, lower)

(* =========================================================================
   TC_C9 — equal-stakes tie-break (Tier 3)
   ========================================================================= *)

(** Tier-3 boundary scenario from [findings/UNCOVERED_EDGE_CASES.md]:
    three delegates with EQUAL bootstrap balances force the SWRR loop
    into the tie path on every tick (post-credit-increment all credits
    coincide at the max, since stakes and priors all match).  This is
    the only configuration that exercises the
    [argmax] tie-break decision in the precompute loop.

    Per [STATUS.md §Trust root], the tie-break order [≺_𝒟] is declared
    abstract in the spec; the proto's realisation is the stateful
    "first in the current [credit_list]" order (see
    [swrr_sampler.ml:178-198]: strict [>] comparison on credits, so
    ties resolve to the earlier element in the list), and the model's
    extracted realisation uses [default_int_order = (<)] on the
    canonical static id (lowest id wins).  These two orders DISAGREE
    by design — for example, with three equal-stake delegates at zero
    priors, the model selects [id 0; id 1; id 2; id 0; ...] cycling,
    while the proto selects [first; third; second; second; ...] (the
    rotation depends on how the winner re-enters credit_list).

    The conformance claim therefore lives at the TIE-BREAK-INVARIANT
    layer: P1 (proportionality at the cycle level) holds for ANY
    tie-break choice consistent with the spec.  Concretely, with
    equal stakes and [R = blocks_per_cycle] a multiple of [D]
    (12 / 3 = 4 here), each delegate is selected exactly [R/D] times
    in a single cycle.  This test verifies P1 on BOTH sides:

      (a) Proto [Selected_bakers 0]: each of the 3 bootstrap pkhs
          appears exactly 4 times.
      (b) Model [precompute_cycle] output: each of the 3 ids
          {0, 1, 2} appears exactly 4 times.

    Position-by-position equality is NOT asserted; the test
    additionally tracks the divergence count for visibility (printed
    via [Alcotest] log channels on failure of the aggregate
    assertion), but a non-zero divergence count is the expected
    outcome of this scenario and not a failure on its own.

    Stake choice: 4M tez balance per delegate matches TC_C3's
    singleton-delegate stake and keeps all three above any minimal-
    stake threshold.  R = 12 from [constants_test] divides D = 3
    cleanly, giving the integer R/D = 4 used in the aggregate
    assertions.  Closure of this Tier-3 row brings the row count to
    6 of 6, satisfying the pre-lock coverage requirement. *)

let tc_c9_equal_stakes_bootstrap_balance : int64 = 4_000_000_000_000L

let tc_c9_equal_stakes_tiebreak () =
  let run () =
    let open Lwt_result_syntax in
    let constants = swrr_test_constants () in
    (* Three bootstrap delegates at the SAME balance: all stakes
       coincide, all priors are zero at cycle 0, so every tick's
       post-credit-increment max is tied across all three. *)
    let n_delegates = 3 in
    let*? accounts =
      Tezos_alpha_test_helpers.Account.generate_accounts n_delegates
    in
    let bootstrap_balances =
      [
        tc_c9_equal_stakes_bootstrap_balance;
        tc_c9_equal_stakes_bootstrap_balance;
        tc_c9_equal_stakes_bootstrap_balance;
      ]
    in
    let bootstrap_accounts =
      Tezos_alpha_test_helpers.Account.make_bootstrap_accounts
        ~bootstrap_balances accounts
    in
    let parameters =
      Default_parameters.parameters_of_constants ~bootstrap_accounts constants
    in
    let* block =
      Tezos_alpha_test_helpers.Block.genesis_with_parameters parameters
    in
    let constants = block.constants in
    let target_cycle = Cycle_repr.root in
    let* alpha_ctxt =
      Tezos_alpha_test_helpers.Block.get_alpha_ctxt block
    in
    let raw_ctxt = Alpha_context.Internal_for_tests.to_raw alpha_ctxt in
    let* dist_opt =
      lift_proto
        (Storage.Stake.Selected_distribution_for_cycle.find
           raw_ctxt target_cycle)
    in
    let distribution =
      match dist_opt with
      | Some d -> d
      | None ->
          Alcotest.failf
            "TC_C9: Selected_distribution_for_cycle missing for cycle %a"
            Cycle_repr.pp target_cycle
    in
    Alcotest.(check int)
      "TC_C9: 3 active delegates"
      n_delegates (List.length distribution) ;
    (* Sanity: all three staking_weights coincide (otherwise the
       genesis path silently re-balanced, invalidating the tie
       scenario). *)
    let staking_weights =
      List.map (fun (_, s) -> Stake_repr.staking_weight s) distribution
    in
    (match staking_weights with
    | [w0; w1; w2] when Int64.equal w0 w1 && Int64.equal w1 w2 -> ()
    | _ ->
        Alcotest.failf
          "TC_C9: staking weights diverged across delegates: %s \
           (expected all equal for the tie-break scenario)"
          (String.concat "; "
             (List.map Int64.to_string staking_weights))) ;
    (* Init_credit_list order = descending by pkh, matching the
       reconstruction in TC_C1 v1 (see that test's comment block). *)
    let init_credit_list_order =
      List.sort
        (fun (a, _) (b, _) ->
          Signature.Public_key_hash.compare b a)
        distribution
    in
    let state, id_to_pkh =
      let state_rev, pkh_rev, _ =
        List.fold_left
          (fun (state_acc, pkh_acc, i) (pkh, stake) ->
            let st_entry =
              SwrrModel.mk_delegate_state
                ~id:i
                ~stake:(Z.of_int64 (Stake_repr.staking_weight stake))
                ~credit:Z.zero
            in
            (st_entry :: state_acc, pkh :: pkh_acc, i + 1))
          ([], [], 0)
          init_credit_list_order
      in
      (List.rev state_rev, Array.of_list (List.rev pkh_rev))
    in
    let r = Z.of_int32 constants.blocks_per_cycle in
    let cfg = SwrrModel.make_config ~r () in
    let model_selected, _final_state =
      SwrrModel.precompute_cycle cfg state
    in
    let* sb_opt =
      lift_proto
        (Storage.Stake.Selected_bakers.find raw_ctxt target_cycle)
    in
    let selected_bakers =
      match sb_opt with
      | Some fa -> fa
      | None ->
          Alcotest.failf
            "TC_C9: Selected_bakers missing for cycle %a"
            Cycle_repr.pp target_cycle
    in
    let r_int = Int32.to_int constants.blocks_per_cycle in
    Alcotest.(check int)
      "TC_C9: proto Selected_bakers length = R"
      r_int (FA.length selected_bakers) ;
    Alcotest.(check int)
      "TC_C9: model selected length = R"
      r_int (List.length model_selected) ;
    (* R must divide D evenly for the per-delegate count to be an
       integer; assert that precondition so a future bump of
       [blocks_per_cycle] surfaces a clear failure instead of a
       silently-broken assertion. *)
    if not (r_int mod n_delegates = 0) then
      Alcotest.failf
        "TC_C9: R = %d not divisible by D = %d; per-delegate count \
         R/D not integer (this test's tie-break-invariant aggregate \
         assertion requires the clean cut)"
        r_int n_delegates ;
    let per_delegate = r_int / n_delegates in
    (* (a) Proto P1: each bootstrap pkh appears exactly R/D times in
       Selected_bakers 0.  Use a small association list keyed by pkh
       (D = 3 here, perf irrelevant).  [proto_counts] tallies hits;
       [count_pkh pkh] reads the current count. *)
    let proto_counts = ref [] in
    let bump_pkh pkh =
      let rec loop = function
        | [] -> [(pkh, 1)]
        | (p, n) :: rest when Signature.Public_key_hash.equal p pkh ->
            (p, n + 1) :: rest
        | x :: rest -> x :: loop rest
      in
      proto_counts := loop !proto_counts
    in
    FA.iter
      (fun (consensus_pk : Raw_context.consensus_pk) ->
        bump_pkh consensus_pk.delegate)
      selected_bakers ;
    let count_pkh pkh =
      match
        List.find_opt
          (fun (p, _) -> Signature.Public_key_hash.equal p pkh)
          !proto_counts
      with
      | Some (_, n) -> n
      | None -> 0
    in
    Array.iter
      (fun pkh ->
        let got = count_pkh pkh in
        if got <> per_delegate then
          Alcotest.failf
            "TC_C9: proto P1 violation — delegate %a selected %d / R \
             times, expected R/D = %d (equal stakes; P1 \
             tie-break-invariant)"
            Signature.Public_key_hash.pp pkh got per_delegate)
      id_to_pkh ;
    (* (b) Model P1: each id 0..D-1 appears exactly R/D times. *)
    let model_arr = Array.of_list model_selected in
    let model_counts = Array.make n_delegates 0 in
    Array.iter
      (fun id ->
        if id < 0 || id >= n_delegates then
          Alcotest.failf
            "TC_C9: model selected an id %d outside {0..%d}"
            id (n_delegates - 1) ;
        model_counts.(id) <- model_counts.(id) + 1)
      model_arr ;
    Array.iteri
      (fun id got ->
        if got <> per_delegate then
          Alcotest.failf
            "TC_C9: model P1 violation — id %d selected %d / R times, \
             expected R/D = %d (equal stakes; P1 tie-break-invariant)"
            id got per_delegate)
      model_counts ;
    return_unit
  in
  match Lwt_main.run (run ()) with
  | Ok () -> ()
  | Error trace ->
      Alcotest.failf
        "TC_C9: unexpected error: %a"
        Error_monad.pp_print_trace trace

(* =========================================================================
   TC_C12 — mid-cycle stake snapshot drift (Tier 2 negative test)
   ========================================================================= *)

(** Tier-2 negative-path scenario from
    [findings/UNCOVERED_EDGE_CASES.md]: SWRR's spec input assumption
    is that for each target cycle [c], the stake snapshot used by
    [select_bakers_at_cycle_end c] is FROZEN at the moment SWRR fires
    for [c], and does NOT drift as ordinary operations execute during
    cycle [c]'s lifetime.  Concretely:

      (a) [Storage.Stake.Selected_distribution_for_cycle c] is the
          (pkh, stake) snapshot SWRR consumed.
      (b) [Storage.Stake.Selected_bakers c] is the FA SWRR produced.

    Both should be IMMUTABLE for the duration of cycle [c]: no
    transfer / op / cycle-end aside from the fire-for-cycle-[c]
    moment may modify them.  This is the composition boundary
    between SWRR (deterministic per-cycle precompute) and the
    staking subsystem (per-cycle snapshot provider) — if it failed,
    block production for cycle [c] could see a different baker at
    the same `(cycle_position, round)` mid-cycle.

    The test exercises the negative path: a transfer that DOES
    change a delegate's spendable / active balance mid-cycle must
    NOT touch the cycle's SWRR storage.

    Approach:
      1. 3-delegate genesis with distinct balances (1M/2M/4M tez)
         + [swrr_new_baker_lottery_enable = true].
      2. From the genesis ctxt, read [Selected_distribution_for_cycle
         0] (call it [dist_pre]) and [Selected_bakers 0]
         ([bakers_pre]).  Cycle 0 is populated by
         [init_first_cycles] at chain init.
      3. Build a transfer op [Op.transaction] from bootstrap
         delegate 0 to bootstrap delegate 1, [amount = 100 tez].
         This moves spendable tez between two delegates,
         potentially changing their active balances.
      4. Bake one block including the transfer.  Stay within cycle
         0 (don't bake more than [blocks_per_cycle - 1] blocks
         total from genesis).
      5. Re-read [Selected_distribution_for_cycle 0] ([dist_post])
         and [Selected_bakers 0] ([bakers_post]) from the
         post-bake ctxt.
      6. Assert [bakers_pre = bakers_post] pkh-for-pkh on all R
         positions (the load-bearing immutability check), and
         [dist_pre = dist_post] on (pkh, staking_weight) pairs.

    The transfer-included path is the load-bearing form: even if
    nothing else changes during the cycle, the transfer-induced
    balance change is the natural perturbation that would surface
    a re-snapshot bug.  A trivial variant (bake a block with NO
    transactions) tests only storage immutability under cycle-end-
    free baking, which is a weaker assertion. *)

let tc_c12_transfer_amount_mutez : int64 = 100_000_000L (* 100 tez *)

let tc_c12_mid_cycle_stake_snapshot_drift () =
  let run () =
    let open Lwt_result_syntax in
    let constants = swrr_test_constants () in
    let*? accounts =
      Tezos_alpha_test_helpers.Account.generate_accounts
        (List.length tc_c1_v1_bootstrap_balances)
    in
    let bootstrap_accounts =
      Tezos_alpha_test_helpers.Account.make_bootstrap_accounts
        ~bootstrap_balances:tc_c1_v1_bootstrap_balances
        accounts
    in
    let parameters =
      Default_parameters.parameters_of_constants ~bootstrap_accounts constants
    in
    let* block =
      Tezos_alpha_test_helpers.Block.genesis_with_parameters parameters
    in
    let constants = block.constants in
    let target_cycle = Cycle_repr.root in
    (* Phase 1: capture pre-transfer snapshots from the genesis ctxt. *)
    let* alpha_ctxt_pre =
      Tezos_alpha_test_helpers.Block.get_alpha_ctxt block
    in
    let raw_ctxt_pre = Alpha_context.Internal_for_tests.to_raw alpha_ctxt_pre in
    let* dist_pre_opt =
      lift_proto
        (Storage.Stake.Selected_distribution_for_cycle.find
           raw_ctxt_pre target_cycle)
    in
    let dist_pre =
      match dist_pre_opt with
      | Some d -> d
      | None ->
          Alcotest.failf
            "TC_C12: Selected_distribution_for_cycle missing for cycle %a \
             at pre-transfer (genesis ctxt)"
            Cycle_repr.pp target_cycle
    in
    let* bakers_pre_opt =
      lift_proto
        (Storage.Stake.Selected_bakers.find raw_ctxt_pre target_cycle)
    in
    let bakers_pre =
      match bakers_pre_opt with
      | Some fa -> fa
      | None ->
          Alcotest.failf
            "TC_C12: Selected_bakers missing for cycle %a at pre-transfer \
             (genesis ctxt)"
            Cycle_repr.pp target_cycle
    in
    (* Capture pre-transfer pkh sequence (one pkh per position) for
       later element-by-element comparison.  Materialise the FA into
       an array so it is not aliased to the post-transfer FA. *)
    let r_int = Int32.to_int constants.blocks_per_cycle in
    let bakers_pre_pkhs =
      Array.init r_int (fun i ->
          (FA.get bakers_pre i : Raw_context.consensus_pk).delegate)
    in
    (* Phase 2: build a transfer op between two bootstrap delegates
       and bake one block including it.  100 tez is small enough that
       both source and destination remain well above the minimal-
       stake threshold; the transfer reduces source's spendable
       balance and increases destination's, potentially shifting
       their active stakes. *)
    let source_acc, dest_acc =
      match accounts with
      | a :: b :: _ -> (a, b)
      | _ ->
          Alcotest.failf
            "TC_C12: need at least 2 bootstrap accounts, got %d"
            (List.length accounts)
    in
    let source_contract =
      Alpha_context.Contract.Implicit source_acc.pkh
    in
    let dest_contract =
      Alpha_context.Contract.Implicit dest_acc.pkh
    in
    let amount =
      match
        Alpha_context.Tez.of_mutez tc_c12_transfer_amount_mutez
      with
      | Some t -> t
      | None ->
          Alcotest.failf
            "TC_C12: invalid transfer amount %Ld"
            tc_c12_transfer_amount_mutez
    in
    let* op =
      Tezos_alpha_test_helpers.Op.transaction
        ~fee:Alpha_context.Tez.zero
        (B block)
        source_contract
        dest_contract
        amount
    in
    let* block = Tezos_alpha_test_helpers.Block.bake ~operation:op block in
    (* Sanity: we must still be in cycle 0 (the transfer + bake should
       consume only 1 block out of blocks_per_cycle = 12; cycle
       boundary is at the cycle-end block).  Without this check a
       future bump of [blocks_per_cycle] to 1 would silently turn
       the test into a cycle-crossing scenario, invalidating the
       mid-cycle assertion. *)
    let current_cycle_post =
      Tezos_alpha_test_helpers.Block.current_cycle block
      |> Alpha_context.Cycle.to_int32 |> Cycle_repr.of_int32_exn
    in
    if not (Cycle_repr.equal current_cycle_post target_cycle) then
      Alcotest.failf
        "TC_C12: bake crossed the cycle boundary (current = %a, \
         target = %a); test invalidates its own mid-cycle assumption.  \
         Reduce the bake step or increase [blocks_per_cycle]."
        Cycle_repr.pp current_cycle_post
        Cycle_repr.pp target_cycle ;
    (* Phase 3: capture post-transfer snapshots from the post-bake
       ctxt. *)
    let* alpha_ctxt_post =
      Tezos_alpha_test_helpers.Block.get_alpha_ctxt block
    in
    let raw_ctxt_post =
      Alpha_context.Internal_for_tests.to_raw alpha_ctxt_post
    in
    let* dist_post_opt =
      lift_proto
        (Storage.Stake.Selected_distribution_for_cycle.find
           raw_ctxt_post target_cycle)
    in
    let dist_post =
      match dist_post_opt with
      | Some d -> d
      | None ->
          Alcotest.failf
            "TC_C12: Selected_distribution_for_cycle missing for cycle %a \
             at post-transfer ctxt — storage drift detected, the test's \
             premise is violated"
            Cycle_repr.pp target_cycle
    in
    let* bakers_post_opt =
      lift_proto
        (Storage.Stake.Selected_bakers.find raw_ctxt_post target_cycle)
    in
    let bakers_post =
      match bakers_post_opt with
      | Some fa -> fa
      | None ->
          Alcotest.failf
            "TC_C12: Selected_bakers missing for cycle %a at post-transfer \
             ctxt — storage drift detected"
            Cycle_repr.pp target_cycle
    in
    (* Assertion (a): Selected_bakers pkh-for-pkh identical. *)
    Alcotest.(check int)
      "TC_C12: Selected_bakers length stable across transfer"
      r_int (FA.length bakers_post) ;
    for i = 0 to r_int - 1 do
      let pkh_post =
        (FA.get bakers_post i : Raw_context.consensus_pk).delegate
      in
      if not (Signature.Public_key_hash.equal bakers_pre_pkhs.(i) pkh_post)
      then
        Alcotest.failf
          "TC_C12: Selected_bakers[%d].delegate changed across \
           transfer: pre = %a, post = %a (mid-cycle re-snapshot \
           bug — SWRR composition-boundary spec input assumption \
           violated)"
          i
          Signature.Public_key_hash.pp bakers_pre_pkhs.(i)
          Signature.Public_key_hash.pp pkh_post
    done ;
    (* Assertion (b): Selected_distribution_for_cycle (pkh, stake)
       pair-by-pair identical.  Uses [Stake_repr.staking_weight] for
       the stake comparison since that's the integer the SWRR loop
       reads — sufficient to detect any drift relevant to SWRR's
       output. *)
    Alcotest.(check int)
      "TC_C12: distribution length stable across transfer"
      (List.length dist_pre) (List.length dist_post) ;
    (* Pair-by-pair walk, hand-rolled because [List.iter2] in the
       protocol test scope is shadowed by TzPervasives and returns a
       result requiring [~when_different_lengths]. *)
    let rec walk_pairs xs ys =
      match xs, ys with
      | [], [] -> ()
      | (pkh_pre, st_pre) :: xs', (pkh_post, st_post) :: ys' ->
          if not (Signature.Public_key_hash.equal pkh_pre pkh_post) then
            Alcotest.failf
              "TC_C12: distribution pkh order changed: pre = %a, post = %a"
              Signature.Public_key_hash.pp pkh_pre
              Signature.Public_key_hash.pp pkh_post ;
          let w_pre = Stake_repr.staking_weight st_pre in
          let w_post = Stake_repr.staking_weight st_post in
          if not (Int64.equal w_pre w_post) then
            Alcotest.failf
              "TC_C12: distribution[%a].staking_weight drifted across \
               transfer: pre = %Ld, post = %Ld (composition-boundary \
               violation — SWRR's cycle-0 stake snapshot was mutated \
               by a transfer op within cycle 0)"
              Signature.Public_key_hash.pp pkh_pre w_pre w_post ;
          walk_pairs xs' ys'
      | _ ->
          (* Different lengths — handled above by the length check;
             this is defensive. *)
          Alcotest.failf
            "TC_C12: distribution list lengths diverged mid-walk"
    in
    walk_pairs dist_pre dist_post ;
    return_unit
  in
  match Lwt_main.run (run ()) with
  | Ok () -> ()
  | Error trace ->
      Alcotest.failf
        "TC_C12: unexpected error: %a"
        Error_monad.pp_print_trace trace

(* =========================================================================
   TC_C11 — high-credit-winner deactivation, baking-driven (Tier-2 row 2)
   ========================================================================= *)

(** Closes Tier-2 row "Deactivation of cycle m's high-credit winner
    before cycle m+1" from [findings/UNCOVERED_EDGE_CASES.md] at the
    natural-inactivity baking-driven layer (cf. TC_C6's reset-function-
    in-isolation closure of the corresponding Tier-1 row).

    Approach: a bootstrap delegate is removed from the active baker
    rotation via [Block.bake_until_n_cycle_end ~policy:(Excluding ...)],
    so over enough consecutive cycles the proto's natural
    [Delegate_cycles.update_activity] sees the target's
    [last_cycle_before_deactivation] elapse and calls
    [Stake_storage.set_inactive] on it.  That same [cycle_end] then
    feeds the freshly-deactivated pkh into
    [Swrr_sampler.reset_credit_for_deactivated_delegates] (Def 3.6 — a
    natural exercise of the production path that TC_C6 only covered in
    isolation) and proceeds to
    [Delegate_sampler.select_new_distribution_at_cycle_end], which
    excludes the target from the [stakes_pk] feed and therefore from
    that fire's [Selected_distribution_for_cycle] and
    [Selected_bakers] (P1 well-definedness over the remaining D-1
    delegates).

    Target choice: SMALLEST-stake delegate (1M tez of the
    [1M;2M;4M] tez bootstrap balance vector).  At D=3 with stakes
    [1;2;4], the largest-stake delegate would occupy ~7 of R=12
    round-0 positions; the [Excluding] policy walks round 0, 1, 2,
    3 = (cycle_position + 3·r) mod R = 4 distinct positions per mod-3
    class, and in the worst case all 4 of a class could be the
    target, leaving no non-target baker at any round and stalling
    the bake.  Targeting the smallest-stake delegate (~1-2 of 12
    positions) makes this all-rounds-blocked scenario impossible.
    The Tier-2 row's claim (Def 3.6 + P1 cycle m+1) is independent
    of which delegate is deactivated, so the "high-credit winner"
    framing weakens to "an active baker with natural credit
    drift" without affecting the closure.

    Cycle arithmetic (with [constants_test] defaults [crd=2, tip=2,
    blocks_per_cycle=R=12]): a bootstrap delegate's
    [last_cycle_before_deactivation] is bumped forward whenever they
    bake/attest, but with the [Excluding] policy they never do, so it
    stays at the post-init value.  Per [delegate_cycles.ml::update_activity],
    deactivation triggers at [cycle_end ctxt last_cycle] when
    [last_cycle_before_deactivation <= last_cycle], so after enough
    cycles the trigger fires.  We bake
    [n_deact_cycles = crd + tip + 2 = 6] cycle-ends to give a margin
    of >= 2 SWRR fires past the deactivation trigger; the latest
    populated cycle in storage post-bake is [n_deact_cycles + crd = 8]
    (each [cycle_end] for [last_cycle = c] fires SWRR for [c+1+crd]),
    which is comfortably past the deactivation point.

    Assertions:
    (a) [Delegate_activation_storage.is_inactive raw_ctxt target_pkh]
        = true (the natural [update_activity] trigger fired).
    (b) [Storage.Contract.SWRR_credit.find raw_ctxt target_pkh]
        = [Some Z.zero] (Def 3.6 — the natural cycle_end flow's
        [reset_credit_for_deactivated_delegates] zeroed the credit).
    (c) For the probe cycle (latest SWRR fire visible in storage),
        [Selected_distribution_for_cycle] does NOT contain
        [target_pkh] (target dropped from active set, never reached
        [stakes_pk] for that fire).
    (d) For the same cycle, no entry of [Selected_bakers] has its
        [consensus_pk.delegate] equal to [target_pkh] (P1's selection-
        layer exclusion).
    (e) [Selected_bakers] length = R for that cycle (algorithm still
        produces a full R-length selection over the remaining D-1
        active delegates — no degenerate empty/short output).

    Open extension: full extracted-model round-trip for the post-
    deactivation cycle with [target] dropped from the model state
    (overlaps with TC_C10's drop-delegate half of the Tier-2 cycle-
    transition row; left for TC_C10 to avoid duplicate scope). *)

let tc_c11_n_deact_cycles_buffer : int = 2
(** Margin (in cycles) added on top of [crd + tip] before probing.
    Guarantees >= [tc_c11_n_deact_cycles_buffer] SWRR fires happen
    after the deactivation trigger; the probed cycle is the LATEST
    fire, so this is the smallest buffer that yields a post-trigger
    fire visible in storage. *)

let tc_c11_high_credit_winner_deactivation () =
  let run () =
    let open Lwt_result_syntax in
    let constants = swrr_test_constants () in
    let*? accounts =
      Tezos_alpha_test_helpers.Account.generate_accounts
        (List.length tc_c1_v1_bootstrap_balances)
    in
    let bootstrap_accounts =
      Tezos_alpha_test_helpers.Account.make_bootstrap_accounts
        ~bootstrap_balances:tc_c1_v1_bootstrap_balances
        accounts
    in
    let parameters =
      Default_parameters.parameters_of_constants ~bootstrap_accounts constants
    in
    let* block =
      Tezos_alpha_test_helpers.Block.genesis_with_parameters parameters
    in
    let constants_blk = block.constants in
    let crd = constants_blk.consensus_rights_delay in
    let tip = constants_blk.tolerated_inactivity_period in
    let r_int = Int32.to_int constants_blk.blocks_per_cycle in
    (* Target = SMALLEST-stake bootstrap delegate (1M tez of [1M;2M;4M]).
       [Account.generate_accounts] returns accounts in order, and
       [make_bootstrap_accounts ~bootstrap_balances] maps balance[i] to
       accounts[i], so the first pkh corresponds to the 1M-tez balance. *)
    let target_pkh =
      match accounts with
      | (a : Tezos_alpha_test_helpers.Account.t) :: _ -> a.pkh
      | [] -> assert false
    in
    let* alpha_ctxt_pre =
      Tezos_alpha_test_helpers.Block.get_alpha_ctxt block
    in
    let raw_ctxt_pre =
      Alpha_context.Internal_for_tests.to_raw alpha_ctxt_pre
    in
    (* Pre-bake sanity: target is initially active.  [init_first_cycles]
       puts every bootstrap delegate in [Active_delegates_with_minimal_stake];
       a regression in init would surface here. *)
    let* initially_inactive =
      lift_proto
        (Delegate_activation_storage.is_inactive raw_ctxt_pre target_pkh)
    in
    if initially_inactive then
      Alcotest.failf
        "TC_C11: target pkh %a is initially inactive (expected active \
         post-init)"
        Signature.Public_key_hash.pp target_pkh ;
    (* Bake [n_deact_cycles] cycles excluding [target_pkh] from the
       baker rotation.  With each block baked by one of the OTHER
       bootstrap delegates, target's [last_cycle_before_deactivation]
       is never bumped forward; once [last_cycle] crosses that value,
       [update_activity] flips target to inactive in the cycle-end
       step. *)
    let n_deact_cycles = crd + tip + tc_c11_n_deact_cycles_buffer in
    let* block =
      Tezos_alpha_test_helpers.Block.bake_until_n_cycle_end
        ~policy:(Tezos_alpha_test_helpers.Block.Excluding [target_pkh])
        n_deact_cycles
        block
    in
    let* alpha_ctxt =
      Tezos_alpha_test_helpers.Block.get_alpha_ctxt block
    in
    let raw_ctxt = Alpha_context.Internal_for_tests.to_raw alpha_ctxt in
    (* (a) Target now inactive.  If this fails the test's premise is
       broken — the bake didn't elapse enough cycles for natural
       deactivation, so bump [tc_c11_n_deact_cycles_buffer] or
       reconsider the constants. *)
    let* inactive_after =
      lift_proto
        (Delegate_activation_storage.is_inactive raw_ctxt target_pkh)
    in
    if not inactive_after then
      Alcotest.failf
        "TC_C11: target pkh %a still active after %d excluded cycles \
         (expected inactive; crd=%d, tip=%d, buffer=%d)"
        Signature.Public_key_hash.pp target_pkh
        n_deact_cycles crd tip tc_c11_n_deact_cycles_buffer ;
    (* (b) Target's SWRR_credit reset to Z.zero.  The natural cycle_end
       flow calls [reset_credit_for_deactivated_delegates] on the
       freshly-deactivated pkh, exercising Def 3.6 end-to-end in a
       way TC_C6 doesn't (TC_C6 calls the reset function in isolation;
       this exercises the [update_activity -> reset] chain). *)
    let* credit_opt =
      lift_proto
        (Storage.Contract.SWRR_credit.find
           raw_ctxt
           (Contract_repr.Implicit target_pkh))
    in
    (match credit_opt with
    | Some z when Z.equal z Z.zero -> ()
    | Some z ->
        Alcotest.failf
          "TC_C11: target SWRR_credit = %s after deactivation \
           (expected 0 — Def 3.6 via natural cycle_end reset)"
          (Z.to_string z)
    | None ->
        Alcotest.failf
          "TC_C11: target SWRR_credit = None after deactivation \
           (expected Some 0; reset uses [.add] which creates-or-overwrites)") ;
    (* Probe cycle: the LATEST SWRR fire visible in storage.  Each
       [cycle_end] for [last_cycle = c] fires SWRR for cycle [c+1+crd]
       via [Delegate_sampler.select_new_distribution_at_cycle_end];
       after [n_deact_cycles] cycle-ends, the chain is at cycle
       [n_deact_cycles] and the latest written cycle is
       [(n_deact_cycles - 1) + 1 + crd = n_deact_cycles + crd].  Storage
       retains this cycle (it's future-cycle data, not yet pruned by
       [Stake_storage.clear_at_cycle_end]'s [blocks_preservation_cycles]
       window). *)
    let probe_cycle =
      Cycle_repr.of_int32_exn (Int32.of_int (n_deact_cycles + crd))
    in
    let* dist_opt =
      lift_proto
        (Storage.Stake.Selected_distribution_for_cycle.find
           raw_ctxt probe_cycle)
    in
    let distribution =
      match dist_opt with
      | Some d -> d
      | None ->
          Alcotest.failf
            "TC_C11: Selected_distribution_for_cycle missing for probe \
             cycle %a (n_deact_cycles=%d, crd=%d) — bake horizon may not \
             extend far enough; expected cycle_end SWRR fires through \
             [%d+%d=%d]"
            Cycle_repr.pp probe_cycle n_deact_cycles crd
            n_deact_cycles crd (n_deact_cycles + crd)
    in
    (* (c) Target NOT in distribution. *)
    let target_in_dist =
      List.exists
        (fun (pkh, _) -> Signature.Public_key_hash.equal pkh target_pkh)
        distribution
    in
    if target_in_dist then
      Alcotest.failf
        "TC_C11: deactivated target %a present in \
         Selected_distribution_for_cycle %a (expected absent — \
         [update_activity] should have removed target from active set \
         before [select_new_distribution_at_cycle_end] fired for this \
         cycle)"
        Signature.Public_key_hash.pp target_pkh
        Cycle_repr.pp probe_cycle ;
    (* (d) Target NOT in Selected_bakers (selection-layer exclusion). *)
    let* sb_opt =
      lift_proto
        (Storage.Stake.Selected_bakers.find raw_ctxt probe_cycle)
    in
    let selected_bakers =
      match sb_opt with
      | Some fa -> fa
      | None ->
          Alcotest.failf
            "TC_C11: Selected_bakers missing for probe cycle %a"
            Cycle_repr.pp probe_cycle
    in
    let bad_pos = ref None in
    let pos_counter = ref 0 in
    FA.iter
      (fun (consensus_pk : Raw_context.consensus_pk) ->
        (if
           Signature.Public_key_hash.equal
             consensus_pk.delegate target_pkh
           && !bad_pos = None
         then bad_pos := Some !pos_counter) ;
        incr pos_counter)
      selected_bakers ;
    (match !bad_pos with
    | None -> ()
    | Some i ->
        Alcotest.failf
          "TC_C11: deactivated target %a appears at position %d in \
           Selected_bakers for cycle %a"
          Signature.Public_key_hash.pp target_pkh i
          Cycle_repr.pp probe_cycle) ;
    (* (e) Selected_bakers length = R (algorithm still produces a full
       R-length selection over the remaining D-1 delegates). *)
    Alcotest.(check int)
      "TC_C11: Selected_bakers length = blocks_per_cycle for probe cycle"
      r_int
      (FA.length selected_bakers) ;
    return_unit
  in
  match Lwt_main.run (run ()) with
  | Ok () -> ()
  | Error trace ->
      Alcotest.failf
        "TC_C11: unexpected error: %a"
        Error_monad.pp_print_trace trace

(* =========================================================================
   TC_C10a — drop half of the Tier-2 cycle-transition row
   ========================================================================= *)

(** Closes the DROP half of Tier-2 row "Cycle transition mixing carry /
    drop / new-delegate" from [findings/UNCOVERED_EDGE_CASES.md].  The
    carry half is closed by TC_C1 v3 (stable delegate set across the
    boundary, chained priors); this test closes the drop half by
    asserting the extracted [SwrrModel.precompute_cycle] correctly
    predicts the post-deactivation cycle's [Selected_bakers]
    position-by-position when a delegate has been dropped from the
    active set across the cycle transition.  The new-delegate half is
    deferred to TC_C10b (heavier — needs the [Register_as_delegate]
    op + reveal + funding flow).

    Builds on TC_C11's natural-inactivity baking-driven deactivation
    pattern: a small-stake bootstrap delegate is excluded from the
    baker rotation via [Block.bake_until_n_cycle_end ~policy:Excluding]
    until [Delegate_cycles.update_activity] flips them to inactive at
    the cycle-(crd+tip)=4 cycle-end, removing them from the active set
    and excluding them from the post-deactivation SWRR fire.  Where
    TC_C11 stops at the exclusion-and-Def-3.6 assertions, TC_C10a goes
    one step further: it builds the model state for the
    POST-DEACTIVATION cycle (cycle [n_pre_deact + 1 + crd = 7]) with
    target dropped (D' = 2 instead of 3), runs
    [SwrrModel.precompute_cycle], and diffs position-by-position against
    proto's [Selected_bakers 7].  This is the strongest closure of the
    drop half: the model and the proto agree not only on EXCLUSION
    (target absent) but on the full SELECTION (the remaining D-1
    delegates' positions match exactly).

    Two-phase bake design (necessary because of where credits are
    written): the post-deactivation cycle (7) fires at cycle 4's
    [cycle_end].  Cycle 7's INITIAL credits are the SWRR_credit values
    AT THE MOMENT cycle 4's [cycle_end] begins, which equal cycle 6's
    FINAL credits (i.e., the priors for cycle 7's fire).  These priors
    are NOT readable after cycle 7 has fired — the fire overwrites
    SWRR_credit with cycle 7's final credits (= cycle 8's initial).
    So the test bakes in two phases:
      Phase 1: bake [n_pre_deact = crd + tip = 4] cycle-ends (target
        not yet deactivated; SWRR has fired for cycles 3, 4, 5, 6).
        Read SWRR_credit at this point for the two non-target
        delegates — these are exactly cycle 7's priors at fire moment.
      Phase 2: bake 1 more cycle-end (cycle 4 ends; target deactivated;
        cycle 7 fires WITHOUT target).  Read
        [Selected_distribution_for_cycle 7] (for stakes_pk) and
        [Selected_bakers 7] (the oracle to diff against).
    The priors captured in Phase 1 remain valid for cycle 7's fire
    because between cycle 6's fire-end and cycle 4's cycle_end, no
    non-target credits are modified (only target's, via reset_credit;
    irrelevant since target is excluded from the cycle-7 fire's
    stakes_pk).  Target's credit IS reset to zero before the cycle-7
    fire, but since target isn't in cycle 7's stakes_pk the reset
    value never enters the algorithm; we drop target from the model
    state entirely, parallel to how the proto drops them from
    [stakes_pk].

    [init_credit_list] iteration order: identical convention to TC_C1
    v1 — resort [Selected_distribution_for_cycle] DESCENDING by pkh to
    recover the proto's iteration order over the stake-distribution
    fold (see TC_C1 v1's commentary for the
    [selected_distribution_storage]/[delegate_sampler]/[swrr_sampler]
    fold-reversal chain).

    Tie-break caveat carries from TC_C1 v1: under distinct stakes
    [2M; 4M] (the two non-target delegates), ticks are empirically
    tie-free, so the model's [default_int_order = (<)] tie-break
    can't disagree with the proto's stateful "first in credit_list"
    on any tick. *)

let tc_c10a_n_pre_deact_cycle_ends : int = 4
(** = [crd + tip] for default constants.  At this point in the bake,
    target's [last_cycle_before_deactivation] (= [crd + tip = 4]) has
    not yet been triggered (it triggers at cycle [last_cycle = 4]'s
    cycle_end, which is the 5th cycle_end overall).  SWRR has fired
    for cycles [crd+1..crd+n_pre_deact = 3..6]; SWRR_credit holds
    cycle 6's final = cycle 7's initial priors. *)

let tc_c10a_drop_with_model_roundtrip () =
  let run () =
    let open Lwt_result_syntax in
    let constants = swrr_test_constants () in
    let*? accounts =
      Tezos_alpha_test_helpers.Account.generate_accounts
        (List.length tc_c1_v1_bootstrap_balances)
    in
    let bootstrap_accounts =
      Tezos_alpha_test_helpers.Account.make_bootstrap_accounts
        ~bootstrap_balances:tc_c1_v1_bootstrap_balances
        accounts
    in
    let parameters =
      Default_parameters.parameters_of_constants ~bootstrap_accounts constants
    in
    let* block =
      Tezos_alpha_test_helpers.Block.genesis_with_parameters parameters
    in
    let constants_blk = block.constants in
    let crd = constants_blk.consensus_rights_delay in
    let tip = constants_blk.tolerated_inactivity_period in
    let r_int = Int32.to_int constants_blk.blocks_per_cycle in
    let r = Z.of_int32 constants_blk.blocks_per_cycle in
    (* Target = SMALLEST-stake delegate (1M tez), same rationale as
       TC_C11: avoids the all-rounds-blocked risk that targeting the
       4M-tez delegate would create under the [Excluding] policy. *)
    let target_pkh, non_target_pkhs =
      match accounts with
      | (a : Tezos_alpha_test_helpers.Account.t) :: rest ->
          ( a.pkh,
            List.map
              (fun (acc : Tezos_alpha_test_helpers.Account.t) -> acc.pkh)
              rest )
      | [] -> assert false
    in
    (* Sanity: n_pre_deact must be < crd + tip + 1 (the minimum trigger
       point) but >= 0 (so SWRR has fired enough cycles to populate
       SWRR_credit non-trivially). *)
    if
      tc_c10a_n_pre_deact_cycle_ends <> crd + tip
      || tc_c10a_n_pre_deact_cycle_ends < 1
    then
      Alcotest.failf
        "TC_C10a: n_pre_deact = %d but crd + tip = %d; the test assumes \
         these are equal (target's [last_cycle_before_deactivation = \
         crd + tip], so the cycle-end immediately AFTER \
         n_pre_deact = crd + tip cycle-ends is the one that triggers \
         deactivation)"
        tc_c10a_n_pre_deact_cycle_ends (crd + tip) ;
    (* Phase 1: bake [n_pre_deact] cycle-ends, target still active.
       After this, SWRR has fired for cycles
       [crd+1..n_pre_deact+crd] = [3..6] and SWRR_credit holds the
       cycle-6 final credits (= cycle-7 initial priors). *)
    let* block =
      Tezos_alpha_test_helpers.Block.bake_until_n_cycle_end
        ~policy:(Tezos_alpha_test_helpers.Block.Excluding [target_pkh])
        tc_c10a_n_pre_deact_cycle_ends
        block
    in
    let* alpha_ctxt_mid =
      Tezos_alpha_test_helpers.Block.get_alpha_ctxt block
    in
    let raw_ctxt_mid =
      Alpha_context.Internal_for_tests.to_raw alpha_ctxt_mid
    in
    (* Sanity: target still active at this point. *)
    let* still_active =
      lift_proto
        (Delegate_activation_storage.is_inactive raw_ctxt_mid target_pkh)
    in
    if still_active then
      Alcotest.failf
        "TC_C10a: target pkh %a is already inactive after only %d \
         cycle-ends (expected active until cycle-end %d; crd=%d, tip=%d)"
        Signature.Public_key_hash.pp target_pkh
        tc_c10a_n_pre_deact_cycle_ends
        (tc_c10a_n_pre_deact_cycle_ends + 1)
        crd tip ;
    (* Read SWRR_credit for each non-target pkh.  Default to Z.zero on
       [None] (matches the proto's [Option.value ~default:Z.zero] at
       [swrr_sampler.ml:141-145]).  Used as cycle-7 initial priors in
       the model state. *)
    let rec collect_priors acc pkhs =
      match pkhs with
      | [] -> return (List.rev acc)
      | pkh :: rest ->
          let* credit_opt =
            lift_proto
              (Storage.Contract.SWRR_credit.find
                 raw_ctxt_mid
                 (Contract_repr.Implicit pkh))
          in
          let credit =
            match credit_opt with Some z -> z | None -> Z.zero
          in
          collect_priors ((pkh, credit) :: acc) rest
    in
    let* non_target_priors = collect_priors [] non_target_pkhs in
    (* Phase 2: bake 1 more cycle-end.  Cycle 4 ends → update_activity
       sees target's last_cycle_before_deactivation (=4) <= last_cycle
       (=4), so target is set_inactive.  reset_credit clears target's
       SWRR_credit.  Then select_new_distribution_at_cycle_end runs
       with target excluded from the active set, firing SWRR for cycle
       new_cycle+crd = 5+2 = 7 and writing Selected_*for cycle 7. *)
    let* block =
      Tezos_alpha_test_helpers.Block.bake_until_n_cycle_end
        ~policy:(Tezos_alpha_test_helpers.Block.Excluding [target_pkh])
        1 block
    in
    let* alpha_ctxt_post =
      Tezos_alpha_test_helpers.Block.get_alpha_ctxt block
    in
    let raw_ctxt_post =
      Alpha_context.Internal_for_tests.to_raw alpha_ctxt_post
    in
    (* Sanity: target now inactive. *)
    let* inactive_after =
      lift_proto
        (Delegate_activation_storage.is_inactive raw_ctxt_post target_pkh)
    in
    if not inactive_after then
      Alcotest.failf
        "TC_C10a: target pkh %a still active after %d+1 cycle-ends \
         (expected inactive; crd=%d, tip=%d)"
        Signature.Public_key_hash.pp target_pkh
        tc_c10a_n_pre_deact_cycle_ends crd tip ;
    let probe_cycle =
      Cycle_repr.of_int32_exn
        (Int32.of_int (tc_c10a_n_pre_deact_cycle_ends + 1 + crd))
    in
    (* Read Selected_distribution_for_cycle 7.  Must contain exactly
       the 2 non-target delegates. *)
    let* dist_opt =
      lift_proto
        (Storage.Stake.Selected_distribution_for_cycle.find
           raw_ctxt_post probe_cycle)
    in
    let distribution =
      match dist_opt with
      | Some d -> d
      | None ->
          Alcotest.failf
            "TC_C10a: Selected_distribution_for_cycle missing for \
             probe cycle %a"
            Cycle_repr.pp probe_cycle
    in
    let n_active = List.length distribution in
    if n_active <> 2 then
      Alcotest.failf
        "TC_C10a: post-deactivation Selected_distribution_for_cycle %a \
         has %d delegates (expected 2 — D-1 after target dropped)"
        Cycle_repr.pp probe_cycle n_active ;
    (* Verify target NOT in distribution (sanity overlap with TC_C11). *)
    if
      List.exists
        (fun (pkh, _) -> Signature.Public_key_hash.equal pkh target_pkh)
        distribution
    then
      Alcotest.failf
        "TC_C10a: deactivated target %a still in \
         Selected_distribution_for_cycle %a"
        Signature.Public_key_hash.pp target_pkh
        Cycle_repr.pp probe_cycle ;
    (* Reconstruct [init_credit_list] iteration order — DESC by pkh.
       Same convention as TC_C1 v1. *)
    let init_credit_list_order =
      List.sort
        (fun (a, _) (b, _) -> Signature.Public_key_hash.compare b a)
        distribution
    in
    (* Build the model state in init_credit_list order.  Each (pkh,
       stake) pair gets a fresh id (0, 1) and its prior from the
       non_target_priors map captured in Phase 1. *)
    let state, id_to_pkh =
      let state_rev, pkh_rev, _ =
        List.fold_left
          (fun (state_acc, pkh_acc, i) (pkh, stake) ->
            let credit =
              match
                List.find_opt
                  (fun (p, _) -> Signature.Public_key_hash.equal p pkh)
                  non_target_priors
              with
              | Some (_, c) -> c
              | None ->
                  Alcotest.failf
                    "TC_C10a: prior missing for pkh %a (not in \
                     non_target_priors captured at Phase 1 — \
                     non_target pkh set has drifted between phases?)"
                    Signature.Public_key_hash.pp pkh
            in
            let st_entry =
              SwrrModel.mk_delegate_state
                ~id:i
                ~stake:(Z.of_int64 (Stake_repr.staking_weight stake))
                ~credit
            in
            (st_entry :: state_acc, pkh :: pkh_acc, i + 1))
          ([], [], 0)
          init_credit_list_order
      in
      (List.rev state_rev, Array.of_list (List.rev pkh_rev))
    in
    let cfg = SwrrModel.make_config ~r () in
    let model_selected, _final_state =
      SwrrModel.precompute_cycle cfg state
    in
    (* Read proto's Selected_bakers for cycle 7. *)
    let* sb_opt =
      lift_proto
        (Storage.Stake.Selected_bakers.find raw_ctxt_post probe_cycle)
    in
    let selected_bakers =
      match sb_opt with
      | Some fa -> fa
      | None ->
          Alcotest.failf
            "TC_C10a: Selected_bakers missing for probe cycle %a"
            Cycle_repr.pp probe_cycle
    in
    Alcotest.(check int)
      "TC_C10a: model selected length = R"
      r_int
      (List.length model_selected) ;
    Alcotest.(check int)
      "TC_C10a: proto Selected_bakers length = R"
      r_int
      (FA.length selected_bakers) ;
    (* Position-by-position diff. *)
    let pos = ref 0 in
    let mismatch = ref None in
    List.iter
      (fun id ->
        if !mismatch = None then (
          let proto_pkh =
            (FA.get selected_bakers !pos : Raw_context.consensus_pk)
              .delegate
          in
          let model_pkh = id_to_pkh.(id) in
          if not (Signature.Public_key_hash.equal proto_pkh model_pkh)
          then mismatch := Some (!pos, proto_pkh, id, model_pkh)) ;
        incr pos)
      model_selected ;
    (match !mismatch with
    | None -> ()
    | Some (p, proto_pkh, id, model_pkh) ->
        Alcotest.failf
          "TC_C10a: divergence at position %d in cycle %a: proto=%a, \
           model id=%d pkh=%a"
          p Cycle_repr.pp probe_cycle
          Signature.Public_key_hash.pp proto_pkh id
          Signature.Public_key_hash.pp model_pkh) ;
    return_unit
  in
  match Lwt_main.run (run ()) with
  | Ok () -> ()
  | Error trace ->
      Alcotest.failf
        "TC_C10a: unexpected error: %a"
        Error_monad.pp_print_trace trace

(* =========================================================================
   TC_C10b — new-delegate half of the Tier-2 cycle-transition row
   ========================================================================= *)

(** Closes the NEW-DELEGATE half of Tier-2 row "Cycle transition mixing
    carry / drop / new-delegate" from [findings/UNCOVERED_EDGE_CASES.md],
    completing the row's MUST-cover lock requirement when paired with
    TC_C1 v3 (carry) and TC_C10a (drop).

    Approach: mid-chain registration of a fresh delegate via the
    natural production path [Op.transaction (funding) →
    Op.delegation ~force_reveal:true (self-delegate, registers as
    delegate) → Op.transaction ~entrypoint:Entrypoint.stake (freezes
    own_frozen ≥ minimal_frozen_stake)].  After registration, cycle 0's
    [cycle_end] runs [Delegate_sampler.select_new_distribution_at_cycle_end
    ~new_cycle:1, for_cycle:3], which iterates the current
    [Active_delegates_with_minimal_stake] (now includes the new
    delegate) and computes [Selected_distribution_for_cycle 3] over all
    D' = D + 1 = 4 delegates.  The new delegate enters
    [Swrr_sampler.select_bakers_at_cycle_end]'s [init_credit_list] with
    [SWRR_credit.find _ new_pkh = None], defaulting to [Z.zero] per
    [swrr_sampler.ml:141-145] — the spec's zero-credit-newcomer
    semantics (tested in isolation by TC_C5 at the storage-default
    layer).

    The test then runs [SwrrModel.precompute_cycle] on the 4-delegate
    cycle-3 state and diffs position-by-position against proto's
    [Selected_bakers 3].  Position-level match across all R = 12
    positions confirms Def 3.5 (cycle transition with delegate-set
    growth) + P1 (proportionality over the new D = 4) at the
    boundary.

    Pre-cycle-0-end priors capture: [SwrrSpec.precompute_cycle]'s
    initial credits for cycle 3 are the [SWRR_credit] values AT THE
    MOMENT cycle 0's [cycle_end] runs.  Since [init_first_cycles]
    fires SWRR for cycles 0..crd = 0..2 at genesis (each fire updates
    SWRR_credit), the post-init state has SWRR_credit = cycle 2's
    final = cycle 3's initial priors for the 3 bootstrap delegates.
    Manager ops (transfer / delegation / stake) do NOT modify
    SWRR_credit — only [cycle_end]'s [select_bakers_at_cycle_end] +
    [reset_credit_for_deactivated_delegates] do.  So the priors are
    safely readable from the genesis ctxt before injecting any ops.
    For the new delegate, no SWRR_credit entry exists at cycle 3's
    fire, so the model's initial credit for them is Z.zero (matching
    the proto's [Option.value ~default:Z.zero] default).

    Funding/staking amounts: 10_000 tez transfer + 1_000 tez stake
    are chosen to easily clear both [minimal_stake = 6_000 tez] (for
    [Active_delegates_with_minimal_stake] inclusion via [set_active])
    and [minimal_frozen_stake = 600 tez] (for [get_stakes]'s
    [has_minimal_frozen_stake] check).  10_000 tez out of the funding
    bootstrap's 4M tez is a 0.25% perturbation — small enough to leave
    that bootstrap's stake distribution roughly intact, but the
    [Selected_distribution_for_cycle 3] reads the current
    staking_balance fresh (no snapshot) so the test uses whatever the
    proto computes, not the pre-funding stake.

    Tie-break caveat (same as TC_C1 v1 / TC_C10a): the model's
    [default_int_order = (<)] tie-break can disagree with the proto's
    stateful "first in credit_list" order when ticks tie at the max.
    With 4 delegates of distinct stakes (1M / 2M / 4M-funding-loss /
    new-delegate's ~10_000 tez), ticks are empirically tie-free; the
    first divergence position is reported so a tie-break mismatch is
    locally diagnosable when it surfaces in denser-tie
    configurations. *)

let tc_c10b_funding_amount_mutez : int64 = 100_000_000_000L
(** 100 000 tez transferred from the funding bootstrap to the new
    delegate.  Must clear the COMBINED [get_stakes] inclusion check
    [own_frozen + weighted_delegated >= minimal_stake (= 6_000 tez)]
    where [weighted_delegated = delegated /
    adaptive_issuance_edge_of_staking_over_delegation (= 3)].  With
    own_frozen = [tc_c10b_stake_amount_mutez], delegated =
    [funding − stake], and edge = 3, total = stake + (funding − stake)/3
    must be ≥ 6_000 tez.  At funding=100_000 / stake=50_000 we get
    total ≈ 50_000 + 16_666 = 66_666 tez, well above the threshold. *)

let tc_c10b_stake_amount_mutez : int64 = 50_000_000_000L
(** 50 000 tez frozen via [Op.transaction ~entrypoint:Entrypoint.stake].
    Comfortably exceeds [minimal_frozen_stake = 600 tez] AND drives
    the [own_frozen + weighted_delegated] sum above the
    [has_minimal_stake_to_participate] threshold even after the
    [min_delegated_in_cycle] discount applied by [Stake_context.apply_limits]
    in [delegate_sampler.ml:335].  Without this margin a mid-cycle-
    registered delegate is silently excluded from
    [Selected_distribution_for_cycle] despite being in
    [Active_delegates_with_minimal_stake]. *)

let tc_c10b_new_delegate_registration () =
  let run () =
    let open Lwt_result_syntax in
    let constants = swrr_test_constants () in
    let*? accounts =
      Tezos_alpha_test_helpers.Account.generate_accounts
        (List.length tc_c1_v1_bootstrap_balances)
    in
    let bootstrap_accounts =
      Tezos_alpha_test_helpers.Account.make_bootstrap_accounts
        ~bootstrap_balances:tc_c1_v1_bootstrap_balances
        accounts
    in
    let parameters =
      Default_parameters.parameters_of_constants ~bootstrap_accounts constants
    in
    let* block =
      Tezos_alpha_test_helpers.Block.genesis_with_parameters parameters
    in
    let constants_blk = block.constants in
    let crd = constants_blk.consensus_rights_delay in
    let r_int = Int32.to_int constants_blk.blocks_per_cycle in
    let r = Z.of_int32 constants_blk.blocks_per_cycle in
    (* Bootstrap_pkhs: from accounts list, in [Account.generate_accounts]
       order.  Funding bootstrap = the 4M-tez delegate (last in the
       balance vector); using the smallest would leave it below
       [minimal_stake] post-funding.  This becomes [funding_pkh]. *)
    let bootstrap_pkhs =
      List.map
        (fun (a : Tezos_alpha_test_helpers.Account.t) -> a.pkh)
        accounts
    in
    let funding_account =
      match List.rev accounts with
      | last :: _ -> last
      | [] -> assert false
    in
    let funding_pkh = funding_account.pkh in
    let funding_contract = Alpha_context.Contract.Implicit funding_pkh in
    (* Phase 1: read post-init SWRR_credit for the 3 bootstrap
       delegates.  These are the priors for cycle 3's fire (which
       happens at cycle 0's cycle_end).  Manager ops do NOT modify
       SWRR_credit, so reading at genesis is equivalent to reading
       just before cycle 0's cycle_end. *)
    let* alpha_ctxt_genesis =
      Tezos_alpha_test_helpers.Block.get_alpha_ctxt block
    in
    let raw_ctxt_genesis =
      Alpha_context.Internal_for_tests.to_raw alpha_ctxt_genesis
    in
    let rec collect_bootstrap_priors acc pkhs =
      match pkhs with
      | [] -> return (List.rev acc)
      | pkh :: rest ->
          let* credit_opt =
            lift_proto
              (Storage.Contract.SWRR_credit.find
                 raw_ctxt_genesis
                 (Contract_repr.Implicit pkh))
          in
          let credit =
            match credit_opt with Some z -> z | None -> Z.zero
          in
          collect_bootstrap_priors ((pkh, credit) :: acc) rest
    in
    let* bootstrap_priors = collect_bootstrap_priors [] bootstrap_pkhs in
    (* Create the fresh delegate account.  [Account.new_account ()]
       returns an [Account.t] with a fresh pk/pkh/sk triple; the test
       helper registers the keys in its global map so subsequent
       [Op.*] helpers can sign with the secret key. *)
    let new_account = Tezos_alpha_test_helpers.Account.new_account () in
    let new_pkh = new_account.pkh in
    let new_contract = Alpha_context.Contract.Implicit new_pkh in
    (* Phase 2: inject the 3 registration-chain ops.  Each in its own
       block so [force_reveal] can chain correctly across the
       reveal/delegate boundary (the reveal-of-source must precede
       the delegate op; [force_reveal=true] handles this in one
       packed op, but separating per-op blocks makes the sequence
       easier to debug if it fails). *)
    (* Op 1: transfer funding from bootstrap to new account. *)
    let* op_transfer =
      Tezos_alpha_test_helpers.Op.transaction
        ~fee:Alpha_context.Tez.zero
        (B block)
        funding_contract
        new_contract
        (Alpha_context.Tez.of_mutez_exn tc_c10b_funding_amount_mutez)
    in
    let* block =
      Tezos_alpha_test_helpers.Block.bake ~operation:op_transfer block
    in
    (* Op 2: self-delegation = registration as delegate.  Uses
       [force_reveal=true] to chain a Reveal op for the new account's
       public key, since the account has just been funded but never
       sent an op (so the pkh -> pk mapping isn't yet revealed on-
       chain).  After this op, [Stake_storage.set_active] is called
       internally, adding the new pkh to
       [Active_delegates_with_minimal_stake] (the funding amount
       exceeds [minimal_stake = 6_000 tez], so the check passes). *)
    let* op_delegate =
      Tezos_alpha_test_helpers.Op.delegation
        ~force_reveal:true
        ~fee:Alpha_context.Tez.zero
        (B block)
        new_contract
        (Some new_pkh)
    in
    let* block =
      Tezos_alpha_test_helpers.Block.bake ~operation:op_delegate block
    in
    (* Op 3: stake some tez to satisfy [get_stakes]'s
       [has_minimal_frozen_stake] check.  Without this, the new
       delegate is in [Active_delegates_with_minimal_stake] but
       gets filtered out of [Selected_distribution_for_cycle].  The
       stake op is [Op.transaction] with the [Entrypoint.stake]
       pseudo-entrypoint, source = dest = the staker's own contract;
       see [adaptive_issuance_helpers.ml:54-61]. *)
    let* op_stake =
      Tezos_alpha_test_helpers.Op.transaction
        ~entrypoint:Alpha_context.Entrypoint.stake
        ~fee:Alpha_context.Tez.zero
        (B block)
        new_contract
        new_contract
        (Alpha_context.Tez.of_mutez_exn tc_c10b_stake_amount_mutez)
    in
    let* block =
      Tezos_alpha_test_helpers.Block.bake ~operation:op_stake block
    in
    (* Phase 3: bake until cycle 0 ends.  This triggers
       [Delegate_cycles.cycle_end ctxt last_cycle:0], which runs
       [Delegate_sampler.select_new_distribution_at_cycle_end
       ~new_cycle:1, for_cycle:3].  [get_stakes] iterates the
       current [Active_delegates_with_minimal_stake] (4 entries:
       3 bootstraps + new delegate) and filters by
       [has_minimal_frozen_stake] (new delegate's 1_000 tez frozen
       >= 600 tez, passes).  Result: [Selected_distribution_for_cycle
       3] has 4 (pkh, stake) entries.  [select_bakers_at_cycle_end]
       runs the SWRR algorithm on the 4-delegate state with the new
       delegate's prior defaulting to [Z.zero] (no SWRR_credit
       entry yet). *)
    let* block =
      Tezos_alpha_test_helpers.Block.bake_until_n_cycle_end 1 block
    in
    let* alpha_ctxt_post =
      Tezos_alpha_test_helpers.Block.get_alpha_ctxt block
    in
    let raw_ctxt_post =
      Alpha_context.Internal_for_tests.to_raw alpha_ctxt_post
    in
    (* Probe cycle 3 = the first cycle whose fire happened AFTER the
       new delegate was added to the active set. *)
    let probe_cycle =
      Cycle_repr.of_int32_exn (Int32.of_int (1 + crd))
    in
    let* dist_opt =
      lift_proto
        (Storage.Stake.Selected_distribution_for_cycle.find
           raw_ctxt_post probe_cycle)
    in
    let distribution =
      match dist_opt with
      | Some d -> d
      | None ->
          Alcotest.failf
            "TC_C10b: Selected_distribution_for_cycle missing for \
             probe cycle %a"
            Cycle_repr.pp probe_cycle
    in
    let n_active = List.length distribution in
    if n_active <> 4 then
      Alcotest.failf
        "TC_C10b: Selected_distribution_for_cycle %a has %d delegates \
         (expected 4 — 3 bootstrap + 1 new); registration / staking \
         flow may have failed silently"
        Cycle_repr.pp probe_cycle n_active ;
    (* Verify new delegate IS in the distribution. *)
    let new_in_dist =
      List.exists
        (fun (pkh, _) -> Signature.Public_key_hash.equal pkh new_pkh)
        distribution
    in
    if not new_in_dist then
      Alcotest.failf
        "TC_C10b: new delegate %a NOT in Selected_distribution_for_cycle \
         %a despite 4-entry size (impossible? logic bug in this test)"
        Signature.Public_key_hash.pp new_pkh Cycle_repr.pp probe_cycle ;
    (* Reconstruct [init_credit_list] iteration order — DESC by pkh,
       same convention as TC_C1 v1.  This produces a 4-element list. *)
    let init_credit_list_order =
      List.sort
        (fun (a, _) (b, _) -> Signature.Public_key_hash.compare b a)
        distribution
    in
    (* Build the 4-delegate model state.  For each pkh:
       - If a bootstrap, prior = bootstrap_priors[pkh] (read at Phase 1).
       - If the new delegate, prior = Z.zero (newcomer default). *)
    let state, id_to_pkh =
      let state_rev, pkh_rev, _ =
        List.fold_left
          (fun (state_acc, pkh_acc, i) (pkh, stake) ->
            let credit =
              if Signature.Public_key_hash.equal pkh new_pkh then Z.zero
              else
                match
                  List.find_opt
                    (fun (p, _) ->
                      Signature.Public_key_hash.equal p pkh)
                    bootstrap_priors
                with
                | Some (_, c) -> c
                | None ->
                    Alcotest.failf
                      "TC_C10b: pkh %a in Selected_distribution_for_cycle \
                       %a is neither the new delegate nor a known \
                       bootstrap (active-set drift?)"
                      Signature.Public_key_hash.pp pkh
                      Cycle_repr.pp probe_cycle
            in
            let st_entry =
              SwrrModel.mk_delegate_state
                ~id:i
                ~stake:(Z.of_int64 (Stake_repr.staking_weight stake))
                ~credit
            in
            (st_entry :: state_acc, pkh :: pkh_acc, i + 1))
          ([], [], 0)
          init_credit_list_order
      in
      (List.rev state_rev, Array.of_list (List.rev pkh_rev))
    in
    let cfg = SwrrModel.make_config ~r () in
    let model_selected, _final_state =
      SwrrModel.precompute_cycle cfg state
    in
    let* sb_opt =
      lift_proto
        (Storage.Stake.Selected_bakers.find raw_ctxt_post probe_cycle)
    in
    let selected_bakers =
      match sb_opt with
      | Some fa -> fa
      | None ->
          Alcotest.failf
            "TC_C10b: Selected_bakers missing for probe cycle %a"
            Cycle_repr.pp probe_cycle
    in
    Alcotest.(check int)
      "TC_C10b: model selected length = R"
      r_int
      (List.length model_selected) ;
    Alcotest.(check int)
      "TC_C10b: proto Selected_bakers length = R"
      r_int
      (FA.length selected_bakers) ;
    (* Position-by-position diff. *)
    let pos = ref 0 in
    let mismatch = ref None in
    List.iter
      (fun id ->
        if !mismatch = None then (
          let proto_pkh =
            (FA.get selected_bakers !pos : Raw_context.consensus_pk)
              .delegate
          in
          let model_pkh = id_to_pkh.(id) in
          if not (Signature.Public_key_hash.equal proto_pkh model_pkh)
          then mismatch := Some (!pos, proto_pkh, id, model_pkh)) ;
        incr pos)
      model_selected ;
    (match !mismatch with
    | None -> ()
    | Some (p, proto_pkh, id, model_pkh) ->
        Alcotest.failf
          "TC_C10b: divergence at position %d in cycle %a: proto=%a, \
           model id=%d pkh=%a%s"
          p Cycle_repr.pp probe_cycle
          Signature.Public_key_hash.pp proto_pkh id
          Signature.Public_key_hash.pp model_pkh
          (if Signature.Public_key_hash.equal proto_pkh new_pkh
              || Signature.Public_key_hash.equal model_pkh new_pkh
           then " [new delegate involved]"
           else "")) ;
    return_unit
  in
  match Lwt_main.run (run ()) with
  | Ok () -> ()
  | Error trace ->
      Alcotest.failf
        "TC_C10b: unexpected error: %a"
        Error_monad.pp_print_trace trace

(* =========================================================================
   TC_F02 — proto-side cycle-boundary F-02 empirical check
   ========================================================================= *)

(** Proto-side empirical validation of F-02 ([credit_bound]) — Lemma 3.1
    from [SWRRSpec.tex] / [SwrrSpec.v]:

      [credit_bound_inv st = Forall (fun d =>
         -S0 < d_credit d /\ d_credit d < S0)]

    where [S0 = total_stake st].  F-02 is currently a Section
    [Hypothesis] in [SwrrSpec.v] (research-grade reachability claim),
    discharged closed-form by [DeltaInv.credit_bound_discharged] modulo
    a single Prop precondition.  Empirical validation to date has been
    at the MODEL layer ([credit_neg_s0_screen.ml] 0 CEs / 11.6M
    scenarios; mainnet sweep 0 A2 / 10800 ticks).  TC_F02 adds direct
    PROTO-LAYER empirical validation: bake [N] cycle-ends and at each
    boundary read the live proto's [Selected_distribution_for_cycle]
    and [Storage.Contract.SWRR_credit], assert F-02 strictly.

    Why this matters: the chain "TC_C1 v1/v2/v3 + TC_C10a/b establish
    proto↔model position-by-position conformance + model-side F-02
    empirical validation ⟹ proto-side F-02 empirical validation"
    transfers F-02 indirectly.  TC_F02 closes the inferential gap by
    checking F-02 directly at the proto layer, no intermediate model.
    Intra-cycle (tick-level) states aren't directly observable from
    the proto (SWRR fires atomically per [cycle_end]); the
    cycle-boundary form is what F-02 ([reachable_in_cycle]) covers
    visibly without instrumentation.  A complementary intra-cycle
    pure-model check (a future TC_F02b) would transfer via
    conformance.

    Design: bake one cycle-end at a time, between bakes read the
    LATEST fired cycle's storage and the current SWRR_credit (which
    equals that cycle's post-fire state).  S0 is computed from
    [Selected_distribution_for_cycle (crd + k)]'s total
    [staking_weight].  For each delegate in that distribution,
    SWRR_credit is read with [None → Z.zero] default (the proto's
    [Option.value ~default:Z.zero] at [swrr_sampler.ml:141-145]).
    Assertion: [-S0 < credit < S0] strictly.

    Cycle coverage:
      - k = 0 (post-init): latest fire = cycle [crd].  Verifies
        [init_first_cycles]'s sequential fires of cycles 0..crd
        produced an F-02-respecting post-state.
      - k = 1..N: latest fire = cycle [crd + k].  Each is a
        production-path fire via [Delegate_cycles.cycle_end →
        select_new_distribution_at_cycle_end].

    Total cycles checked: [N + 1] boundary points across [N + 1]
    distinct firings of [select_bakers_at_cycle_end].  At D = 3 with
    [1M;2M;4M] tez (same genesis as TC_C1 v1/v2/v3), credits oscillate
    within a tight band (P1 dictates each delegate's credit returns
    close to zero each cycle since stakes give exact integer slot
    counts at R = 12: 12·1/7 ≈ 1.7, 12·2/7 ≈ 3.4, 12·4/7 ≈ 6.9 — no
    delegate gets exactly its proportional share, so credit drifts
    but stays well below S0 = 7M tez).  [N = 10] cycles is enough
    margin to exercise the algorithm across many fires while keeping
    the test sub-second.

    Static delegate set (no register / deactivate / unstake ops) —
    the dynamic-perturbation form of F-02 validation is deferred to
    a future TC_F02_dyn (or a Monolith-driven fuzzer feeding random
    op sequences). *)

let tc_f02_n_extra_cycles : int = 10
(** Number of additional production-path cycle-ends baked past
    genesis.  Combined with [init_first_cycles]'s [crd + 1 = 3]
    pre-baked cycles, gives [crd + N + 1 = 13] cycle fires checked
    in total (cycles 0..2 implicit via post-init state +
    cycle 3..12 = [crd + 1..crd + N] via production-path bakes). *)

let tc_f02_credit_bound_check () =
  let run () =
    let open Lwt_result_syntax in
    let constants = swrr_test_constants () in
    let*? accounts =
      Tezos_alpha_test_helpers.Account.generate_accounts
        (List.length tc_c1_v1_bootstrap_balances)
    in
    let bootstrap_accounts =
      Tezos_alpha_test_helpers.Account.make_bootstrap_accounts
        ~bootstrap_balances:tc_c1_v1_bootstrap_balances
        accounts
    in
    let parameters =
      Default_parameters.parameters_of_constants ~bootstrap_accounts constants
    in
    let* block =
      Tezos_alpha_test_helpers.Block.genesis_with_parameters parameters
    in
    let constants_blk = block.constants in
    let crd = constants_blk.consensus_rights_delay in
    (* Step k: latest-fired cycle = crd + k.  At step 0 (post-init, no
       extra bakes), it's the crd cycle written by [init_first_cycles].
       At step k ≥ 1, it's the cycle most recently fired by the
       production path. *)
    let check_one_step block step =
      let latest_fired = crd + step in
      let target_cycle =
        Cycle_repr.of_int32_exn (Int32.of_int latest_fired)
      in
      let* alpha_ctxt =
        Tezos_alpha_test_helpers.Block.get_alpha_ctxt block
      in
      let raw_ctxt = Alpha_context.Internal_for_tests.to_raw alpha_ctxt in
      let* dist_opt =
        lift_proto
          (Storage.Stake.Selected_distribution_for_cycle.find
             raw_ctxt target_cycle)
      in
      let distribution =
        match dist_opt with
        | Some d -> d
        | None ->
            Alcotest.failf
              "TC_F02: Selected_distribution_for_cycle missing for \
               step %d (cycle %a); storage retention may be tighter \
               than expected for the test horizon"
              step Cycle_repr.pp target_cycle
      in
      (* S0 = total staking weight at cycle [target_cycle] = sum over
         the distribution.  Z.t to match SWRR_credit's domain. *)
      let s0 =
        List.fold_left
          (fun acc (_, stake) ->
            Z.add acc (Z.of_int64 (Stake_repr.staking_weight stake)))
          Z.zero distribution
      in
      if Z.leq s0 Z.zero then
        Alcotest.failf
          "TC_F02: S0 = %s ≤ 0 at step %d (cycle %a); SWRR algorithm \
           is undefined for an unstaked active set"
          (Z.to_string s0) step Cycle_repr.pp target_cycle ;
      let rec check_delegates = function
        | [] -> return_unit
        | (pkh, _) :: rest ->
            let* credit_opt =
              lift_proto
                (Storage.Contract.SWRR_credit.find
                   raw_ctxt
                   (Contract_repr.Implicit pkh))
            in
            let credit =
              match credit_opt with Some z -> z | None -> Z.zero
            in
            (* F-02 strict: -S0 < credit < S0.  Equivalent to
               Z.abs credit < S0 (since S0 > 0). *)
            if Z.geq (Z.abs credit) s0 then
              Alcotest.failf
                "TC_F02: F-02 violation at step %d (cycle %a, latest \
                 fired by [init_first_cycles] or \
                 [select_new_distribution_at_cycle_end]): \
                 pkh %a SWRR_credit = %s, |credit| = %s, S0 = %s; \
                 F-02 requires -S0 < credit < S0 strictly (Lemma 3.1)"
                step Cycle_repr.pp target_cycle
                Signature.Public_key_hash.pp pkh
                (Z.to_string credit)
                (Z.to_string (Z.abs credit))
                (Z.to_string s0)
            else check_delegates rest
      in
      check_delegates distribution
    in
    let rec loop step block =
      let* () = check_one_step block step in
      if step >= tc_f02_n_extra_cycles then return_unit
      else
        let* block' =
          Tezos_alpha_test_helpers.Block.bake_until_n_cycle_end 1 block
        in
        loop (step + 1) block'
    in
    loop 0 block
  in
  match Lwt_main.run (run ()) with
  | Ok () -> ()
  | Error trace ->
      Alcotest.failf
        "TC_F02: unexpected error: %a"
        Error_monad.pp_print_trace trace

(* =========================================================================
   TC_C13 — alternating deactivate/reactivate (Tier-4 row 3)
   ========================================================================= *)

(** Closes Tier-4 row 3 ("Alternating deactivate/reactivate every cycle
    for 5 cycles") against the [credit_bound] invariant (F-02 / Lemma
    3.1) — cont. 62, 2026-05-26.

    The UNCOVERED_EDGE_CASES entry asks for cycle-pace alternation, but
    proto deactivation requires `consensus_rights_delay +
    tolerated_inactivity_period + 1` cycles of inactivity to trigger
    (per [Delegate_cycles.update_activity]); a 1-cycle flip is
    physically impossible.  The structural perturbation the row tests
    is captured by ONE round of [active → deactivate → reactivate →
    deactivate → reactivate], threaded with F-02 + ratio checks at
    every cycle boundary touched.  Two perturbations under one
    integration test is sufficient: the algorithm has to re-establish
    credit balance from a perturbed (zeroed) starting point TWICE —
    once would be a single point check, twice exercises the
    perturbation's idempotency.

    Choice of target: SMALLEST-stake bootstrap delegate (1M tez of
    [1M;2M;4M]), same as TC_C11.  Equal-stakes D=k would exercise the
    cont. 61 `(D−1)/D` ratio ceiling under perturbations (the
    motivation for picking Tier-4 row 3 in the cont. 60→61 ordering),
    but with R=12 + equal stakes, EXCLUDING any delegate stalls the
    bake at all positions of some `(cycle_pos mod 3)` class — see
    TC_C11's analysis at line 2170-2177.  Asymmetric [1;2;4] avoids
    the stall while still exercising the perturbation pattern; the
    ratio observation it gives is asymmetric-stakes-specific, not
    equal-stakes.  An equal-stakes variant with D=4 ([1M;1M;1M;1M],
    where each delegate occupies positions of different mod-3
    classes per the cont. 61 trace) is a discretionary follow-up.

    Cycle arithmetic (with [constants_test] defaults [crd=2, tip=2,
    blocks_per_cycle=R=12]):
      - Phase A (post-init): chain at start of cycle 3.  Cycles 0..2
        fired by [init_first_cycles].  Probe at cycle 2 = crd.
      - Phase B: [bake_until_n_cycle_end (crd + tip + 1) = 5
        ~policy:Excluding[target]] → chain at start of cycle 8.
        Cycle-end[last_cycle=c] fires for c+1+crd; latest fire =
        4+1+crd = 7.  Target deactivates somewhere mid-stream;
        SWRR_credit gets reset by [reset_credit_for_deactivated_
        delegates].  Probe at cycle 7.
      - Phase C: 1 block with [Op.delegation] from target (self-
        delegate) → [set_self_delegate] sees `registered = true`,
        `is_inactive = true`, calls [Stake_storage.set_active].
        No cycle-end yet, no new SWRR fire.  Probe target's
        is_inactive + credit (still 0 immediately post-op).
      - Phase D: [bake_until_n_cycle_end 1] → chain at start of
        cycle 9.  Cycle-end[last_cycle=8] fires for 9.  Target now
        in [Active_delegates_with_minimal_stake], so it's in
        cycle 9's Selected_distribution_for_cycle.  Probe at cycle 9.
      - Phase E: 2nd deactivation period.  Same bake-arithmetic as
        Phase B but starting from cycle 9.  Latest fire = 9 + 5 = 14.
        Probe at cycle 14.
      - Phase F: 2nd [Op.delegation] reactivation.  No new fire.
      - Phase G: bake 1 cycle-end → latest fire = cycle 14 + 1 = 15.
        Target re-included.  Probe at cycle 15.

    Assertions per phase:
      - Phase A: target active, F-02 + ratio at cycle 2.  D = 3.
      - Phase B: target inactive, target SWRR_credit = 0,
        F-02 + ratio at cycle 7 (target absent from dist, so checks
        are on D − 1 = 2 remaining delegates).
      - Phase C: target active (post-op), target SWRR_credit
        still 0 (no double reset, [set_self_delegate]
        reactivation path is a pure
        [Stake_storage.set_active] call).
      - Phase D: target active, F-02 + ratio at cycle 9 (target
        back, D = 3).
      - Phase E: target inactive again, credit reset again,
        F-02 + ratio at cycle 14 (D = 2).
      - Phase G: target active again, F-02 + ratio at cycle 15
        (D = 3).

    F-02 ratio threading: at every probe cycle, for every delegate
    in [Selected_distribution_for_cycle], read [SWRR_credit] (Z.t,
    default None → 0) and assert strict `-S0 < c < S0`.  Track
    `max(|c|)/S0` per probe + globally.  Per cont. 60-61 directive
    [[feedback-exhaust-f02-during-coverage]], every new coverage
    test threads F-02 — TC_C13 adds 5 probe cycles × 2-3 delegates
    each = 10-15 cycle-boundary F-02 checks at the proto layer
    under operation-driven perturbation, complementing TC_F02's
    33 cycle-boundary checks under static delegate set. *)

let tc_c13_n_deact_cycles_buffer : int = 1
(** Buffer added on top of [crd + tip] to guarantee deactivation
    fires inside the Excluding window.  TC_C11 uses 2 for >= 2 SWRR
    fires past trigger; TC_C13 uses 1 since we only need the
    deactivation to be visible by the probe-cycle, not multiple
    fires of margin. *)

let tc_c13_alt_deact_reactivate () =
  let run () =
    let open Lwt_result_syntax in
    let constants = swrr_test_constants () in
    let*? accounts =
      Tezos_alpha_test_helpers.Account.generate_accounts
        (List.length tc_c1_v1_bootstrap_balances)
    in
    let bootstrap_accounts =
      Tezos_alpha_test_helpers.Account.make_bootstrap_accounts
        ~bootstrap_balances:tc_c1_v1_bootstrap_balances
        accounts
    in
    let parameters =
      Default_parameters.parameters_of_constants ~bootstrap_accounts constants
    in
    let* block =
      Tezos_alpha_test_helpers.Block.genesis_with_parameters parameters
    in
    let constants_blk = block.constants in
    let crd = constants_blk.consensus_rights_delay in
    let tip = constants_blk.tolerated_inactivity_period in
    let target_pkh =
      match accounts with
      | (a : Tezos_alpha_test_helpers.Account.t) :: _ -> a.pkh
      | [] -> assert false
    in
    let target_contract = Alpha_context.Contract.Implicit target_pkh in
    (* Ratio aggregation across all probes. *)
    let global_max_num = ref Z.zero in
    let global_max_denom = ref Z.one in
    let global_max_where = ref "" in
    let summary = Buffer.create 1024 in
    (* F-02 + ratio check at a given (block, cycle) probe point. *)
    let assert_f02_ratio block ~label ~target_cycle =
      let* alpha_ctxt =
        Tezos_alpha_test_helpers.Block.get_alpha_ctxt block
      in
      let raw_ctxt = Alpha_context.Internal_for_tests.to_raw alpha_ctxt in
      let* dist_opt =
        lift_proto
          (Storage.Stake.Selected_distribution_for_cycle.find
             raw_ctxt target_cycle)
      in
      match dist_opt with
      | None ->
          Alcotest.failf
            "TC_C13 [%s]: Selected_distribution_for_cycle missing for \
             %a (storage retention may be tighter than expected)"
            label Cycle_repr.pp target_cycle
      | Some distribution ->
          let s0 =
            List.fold_left
              (fun acc (_, stake) ->
                Z.add acc (Z.of_int64 (Stake_repr.staking_weight stake)))
              Z.zero distribution
          in
          if Z.leq s0 Z.zero then
            Alcotest.failf
              "TC_C13 [%s]: S0 = %s ≤ 0 at cycle %a (D = %d active)"
              label (Z.to_string s0) Cycle_repr.pp target_cycle
              (List.length distribution) ;
          let local_max = ref Z.zero in
          let local_where = ref "" in
          let rec walk = function
            | [] -> return_unit
            | (pkh, _) :: rest ->
                let* credit_opt =
                  lift_proto
                    (Storage.Contract.SWRR_credit.find
                       raw_ctxt
                       (Contract_repr.Implicit pkh))
                in
                let credit =
                  match credit_opt with Some z -> z | None -> Z.zero
                in
                let abs_c = Z.abs credit in
                if Z.geq abs_c s0 then
                  Alcotest.failf
                    "TC_C13 [%s]: F-02 violation at cycle %a, pkh %a: \
                     credit = %s, |credit| = %s, S0 = %s, ratio ≥ 1; \
                     F-02 requires strict -S0 < c < S0 (Lemma 3.1)"
                    label Cycle_repr.pp target_cycle
                    Signature.Public_key_hash.pp pkh
                    (Z.to_string credit) (Z.to_string abs_c)
                    (Z.to_string s0) ;
                if Z.gt abs_c !local_max then begin
                  local_max := abs_c ;
                  local_where :=
                    Format.asprintf "pkh=%a credit=%s"
                      Signature.Public_key_hash.pp pkh
                      (Z.to_string credit)
                end ;
                walk rest
          in
          let* () = walk distribution in
          let ratio_pct_1000 =
            Z.to_string (Z.div (Z.mul !local_max (Z.of_int 1000)) s0)
          in
          Buffer.add_string summary
            (Format.asprintf
               "  [%-21s] cycle=%a  D=%d  S0=%s  ratio_max=%s/1000  hit_at[%s]\n"
               label Cycle_repr.pp target_cycle
               (List.length distribution) (Z.to_string s0)
               ratio_pct_1000 !local_where) ;
          if
            Z.gt (Z.mul !local_max !global_max_denom)
              (Z.mul !global_max_num s0)
          then begin
            global_max_num := !local_max ;
            global_max_denom := s0 ;
            global_max_where :=
              Format.asprintf "%s cycle=%a %s" label
                Cycle_repr.pp target_cycle !local_where
          end ;
          return_unit
    in
    (* Target activity-state assertion (boolean expected). *)
    let assert_target_active block ~label ~expected_active =
      let* alpha_ctxt =
        Tezos_alpha_test_helpers.Block.get_alpha_ctxt block
      in
      let raw_ctxt = Alpha_context.Internal_for_tests.to_raw alpha_ctxt in
      let* is_inactive =
        lift_proto
          (Delegate_activation_storage.is_inactive raw_ctxt target_pkh)
      in
      let active = not is_inactive in
      if Bool.equal active expected_active then return_unit
      else
        Alcotest.failf
          "TC_C13 [%s]: target activity mismatch — expected active=%b, \
           got active=%b (is_inactive=%b)"
          label expected_active active is_inactive
    in
    (* Target SWRR_credit assertion. *)
    let assert_target_credit block ~label ~expected =
      let* alpha_ctxt =
        Tezos_alpha_test_helpers.Block.get_alpha_ctxt block
      in
      let raw_ctxt = Alpha_context.Internal_for_tests.to_raw alpha_ctxt in
      let* credit_opt =
        lift_proto
          (Storage.Contract.SWRR_credit.find
             raw_ctxt
             (Contract_repr.Implicit target_pkh))
      in
      let credit =
        match credit_opt with Some z -> z | None -> Z.zero
      in
      if Z.equal credit expected then return_unit
      else
        Alcotest.failf
          "TC_C13 [%s]: target SWRR_credit = %s, expected %s"
          label (Z.to_string credit) (Z.to_string expected)
    in
    (* === Phase A: post-init.  Target active.  Probe at cycle crd. *)
    let* () =
      assert_target_active block ~label:"A_post_init"
        ~expected_active:true
    in
    let* () =
      assert_f02_ratio block ~label:"A_post_init"
        ~target_cycle:(Cycle_repr.of_int32_exn (Int32.of_int crd))
    in
    (* === Phase B: first deactivation period. *)
    let n_deact = crd + tip + tc_c13_n_deact_cycles_buffer in
    let* block =
      Tezos_alpha_test_helpers.Block.bake_until_n_cycle_end
        ~policy:(Tezos_alpha_test_helpers.Block.Excluding [target_pkh])
        n_deact
        block
    in
    let* () =
      assert_target_active block ~label:"B_post_deact_1"
        ~expected_active:false
    in
    let* () =
      assert_target_credit block ~label:"B_post_deact_1" ~expected:Z.zero
    in
    let probe_b = n_deact + crd in
    let* () =
      assert_f02_ratio block ~label:"B_post_deact_1"
        ~target_cycle:(Cycle_repr.of_int32_exn (Int32.of_int probe_b))
    in
    (* === Phase C: first reactivation op.  Self-delegate from the
       now-inactive target.  Bootstrap pks are pre-revealed at
       genesis, so no [force_reveal] needed. *)
    let* op_react_1 =
      Tezos_alpha_test_helpers.Op.delegation
        ~fee:Alpha_context.Tez.zero
        (B block)
        target_contract
        (Some target_pkh)
    in
    let* block =
      Tezos_alpha_test_helpers.Block.bake ~operation:op_react_1 block
    in
    let* () =
      assert_target_active block ~label:"C_post_react_1_op"
        ~expected_active:true
    in
    let* () =
      assert_target_credit block ~label:"C_post_react_1_op"
        ~expected:Z.zero
    in
    (* === Phase D: one cycle-end → SWRR fires with target re-included. *)
    let* block =
      Tezos_alpha_test_helpers.Block.bake_until_n_cycle_end 1 block
    in
    let* () =
      assert_target_active block ~label:"D_post_react_1_fire"
        ~expected_active:true
    in
    let probe_d = probe_b + 1 in
    let* () =
      assert_f02_ratio block ~label:"D_post_react_1_fire"
        ~target_cycle:(Cycle_repr.of_int32_exn (Int32.of_int probe_d))
    in
    (* === Phase E: second deactivation period. *)
    let* block =
      Tezos_alpha_test_helpers.Block.bake_until_n_cycle_end
        ~policy:(Tezos_alpha_test_helpers.Block.Excluding [target_pkh])
        n_deact
        block
    in
    let* () =
      assert_target_active block ~label:"E_post_deact_2"
        ~expected_active:false
    in
    let* () =
      assert_target_credit block ~label:"E_post_deact_2" ~expected:Z.zero
    in
    let probe_e = probe_d + n_deact in
    let* () =
      assert_f02_ratio block ~label:"E_post_deact_2"
        ~target_cycle:(Cycle_repr.of_int32_exn (Int32.of_int probe_e))
    in
    (* === Phase F: second reactivation op. *)
    let* op_react_2 =
      Tezos_alpha_test_helpers.Op.delegation
        ~fee:Alpha_context.Tez.zero
        (B block)
        target_contract
        (Some target_pkh)
    in
    let* block =
      Tezos_alpha_test_helpers.Block.bake ~operation:op_react_2 block
    in
    let* () =
      assert_target_active block ~label:"F_post_react_2_op"
        ~expected_active:true
    in
    (* === Phase G: one cycle-end → SWRR re-fires with target. *)
    let* block =
      Tezos_alpha_test_helpers.Block.bake_until_n_cycle_end 1 block
    in
    let* () =
      assert_target_active block ~label:"G_post_react_2_fire"
        ~expected_active:true
    in
    let probe_g = probe_e + 1 in
    let* () =
      assert_f02_ratio block ~label:"G_post_react_2_fire"
        ~target_cycle:(Cycle_repr.of_int32_exn (Int32.of_int probe_g))
    in
    let global_pct_1000 =
      if Z.equal !global_max_denom Z.zero then "n/a"
      else
        Z.to_string
          (Z.div (Z.mul !global_max_num (Z.of_int 1000)) !global_max_denom)
    in
    Printf.eprintf
      "\n[TC_C13] Tier-4 row 3 alt-deact-reactivate F-02 + ratio \
       (cont. 62, 5 probes across [active → deact₁ → react₁ → \
       deact₂ → react₂] with crd=%d tip=%d):\n%s\
       \  GLOBAL_MAX  ratio=%s/1000  at[%s]\n\n"
      crd tip (Buffer.contents summary)
      global_pct_1000 !global_max_where ;
    return_unit
  in
  match Lwt_main.run (run ()) with
  | Ok () -> ()
  | Error trace ->
      Alcotest.failf
        "TC_C13: unexpected error: %a"
        Error_monad.pp_print_trace trace

(* =========================================================================
   TC_F02b — intra-cycle F-02 pure-model check + ratio instrumentation
   ========================================================================= *)

(** Pure-model intra-cycle complement to TC_F02 (cont. 61, 2026-05-26).

    TC_F02 checks F-02 only at CYCLE BOUNDARIES on the proto layer (the
    only points where SWRR_credit is observable from outside, since
    [Swrr_sampler.select_bakers_at_cycle_end] fires atomically per
    [cycle_end]).  Lemma 3.1's [reachable_in_cycle] quantifies over
    EVERY intermediate post-tick state inside a cycle — those are
    invisible to the proto but directly exercisable via the extracted
    [SwrrModel.tick] facade.

    For each scenario this test simulates [n_cycles] cycles tick-by-
    tick: at every post-tick state [st'] (between credit_increment and
    the next credit_increment) it asserts strict F-02
    [forall d, |d_credit d| < S0] (= ratio < 1.0).  Total per-tick
    checks per scenario: [n_cycles * R].  This closes the inferential
    gap that TC_F02 left open ("intra-cycle states aren't directly
    observable from the proto"), now observable on the model under
    proto↔model conformance established by TC_C1 v1/v2/v3 + TC_C10a/b.

    Ratio instrumentation: per-tick we record
    [max_d (|d_credit d|) / S0] (kept as a fraction [Z.t/Z.t] so no
    float drift) along with the (cycle, tick, delegate_id) where the
    max is hit.  At test end the per-scenario ratio + global max is
    printed to stderr — the goal is to detect structural ceilings
    well below 1.0 (e.g., [(D-1)/D], [1 - min_stake/S0]) that could
    serve as candidate strengthenings for the inductive hypothesis on
    F-02's closed-form discharge.  This is the "watch for tighter
    bounds than [|c| < S0]" observation channel per the cont. 60-61
    research-loop framing.

    Scenarios (5, all from clean genesis = all credits 0):
      1. TC_C1 v1 shape [1M; 2M; 4M] tez — moderate asymmetry,
         narrative continuity with the primary conformance scenario.
      2. Power-law D=4 [1M; 2M; 4M; 8M] tez — wider stake span,
         higher expected drift.
      3. Equal stakes D=3 [1M; 1M; 1M] tez (TC_C9 shape) — tied
         paths every tick, low drift expected.
      4. Equal stakes D=4 [1M; 1M; 1M; 1M] tez — R % D = 0 boundary
         (R=12, D=4 → exactly 3 selections per delegate at steady
         state, minimum-drift trajectory).
      5. Max-stake-third D=4 [3M; 1M; 1M; 1M] tez — top delegate at
         stake / S0 = 1/2 (adversarial: pushes top toward the
         [stake_multiplicity_bound] boundary, the structural
         precondition F-02's closed-form discharge currently uses).

    [n_cycles = 10] (matches TC_F02's horizon).  R = 12 (default
    [blocks_per_cycle] for tests; not tied to proto constants here —
    the model is parameter-independent).

    Pure-model: no [Block.genesis_with_parameters], no proto storage
    reads, no Lwt.  Runtime well under 100ms (it's just Z arithmetic
    on 5 × 10 × 12 = 600 ticks). *)

let tc_f02b_n_cycles : int = 10

let tc_f02b_r_int : int = 12

let tc_f02b_intra_cycle_credit_bound () =
  let r = Z.of_int tc_f02b_r_int in
  let cfg = SwrrModel.make_config ~r () in
  let mk_state stakes =
    List.mapi
      (fun i s ->
        SwrrModel.mk_delegate_state ~id:i ~stake:(Z.of_int s) ~credit:Z.zero)
      stakes
  in
  let scenarios =
    [
      ("1_tc_c1_shape_1M_2M_4M",     [1_000_000; 2_000_000; 4_000_000]);
      ("2_power_law_D4_1_2_4_8M",    [1_000_000; 2_000_000; 4_000_000; 8_000_000]);
      ("3_equal_D3_1M_1M_1M",        [1_000_000; 1_000_000; 1_000_000]);
      ("4_equal_D4_R_div_D_clean",   [1_000_000; 1_000_000; 1_000_000; 1_000_000]);
      ("5_max_stake_third_D4",       [3_000_000; 1_000_000; 1_000_000; 1_000_000]);
    ]
  in
  let global_max_num = ref Z.zero in
  let global_max_denom = ref Z.one in
  let global_max_where = ref "" in
  let global_max_scenario = ref "" in
  let summary_lines = Buffer.create 1024 in
  let run_scenario (name, stakes) =
    let st0 = mk_state stakes in
    let s0 = SwrrModel.total_stake st0 in
    if Z.leq s0 Z.zero then
      Alcotest.failf
        "TC_F02b %s: total_stake S0 = %s ≤ 0; SWRR is undefined for an \
         unstaked active set"
        name (Z.to_string s0) ;
    let max_num = ref Z.zero in
    let max_where = ref "" in
    let total_ticks = ref 0 in
    let state = ref st0 in
    for cycle = 0 to tc_f02b_n_cycles - 1 do
      for tk = 0 to tc_f02b_r_int - 1 do
        match SwrrModel.tick cfg !state with
        | None ->
            Alcotest.failf
              "TC_F02b %s: tick returned None at cycle %d, tick %d \
               (empty state — should not happen with non-empty \
               genesis)"
              name cycle tk
        | Some (_winner, st') ->
            (* Per-delegate F-02 check on post-tick state st' (the
               state that enters the next tick / next cycle).  Equivalent
               to "ratio < 1.0 strict" per cont. 61 user-locked
               instrumentation. *)
            List.iter
              (fun (d : SwrrModel.delegate_state) ->
                let abs_c = Z.abs d.d_credit in
                if Z.geq abs_c s0 then
                  Alcotest.failf
                    "TC_F02b %s: F-02 violation at cycle %d, tick %d, \
                     delegate id %d: credit = %s, |credit| = %s, S0 \
                     = %s, ratio = %s/%s ≥ 1; F-02 requires \
                     -S0 < credit < S0 strictly (Lemma 3.1, \
                     [credit_bound_inv]).  Stakes = [%s]."
                    name cycle tk d.d_id
                    (Z.to_string d.d_credit)
                    (Z.to_string abs_c)
                    (Z.to_string s0)
                    (Z.to_string abs_c)
                    (Z.to_string s0)
                    (String.concat "; " (List.map string_of_int stakes)) ;
                (* Ratio = abs_c / S0; track maximum across all
                   delegates and ticks.  Compare (abs_c / S0) >
                   (max_num / S0) ⟺ abs_c > max_num (denominator
                   constant within a scenario). *)
                if Z.gt abs_c !max_num then begin
                  max_num := abs_c ;
                  max_where :=
                    Printf.sprintf
                      "cycle=%d tick=%d delegate=%d credit=%s"
                      cycle tk d.d_id (Z.to_string d.d_credit)
                end)
              st' ;
            incr total_ticks ;
            state := st'
      done
    done ;
    let max_ratio_pct_1000 =
      (* Print ratio scaled by 1000 for readability (e.g., 0.857 →
         "857/1000").  Avoids float drift while keeping the output
         human-scannable. *)
      Z.to_string (Z.div (Z.mul !max_num (Z.of_int 1000)) s0)
    in
    Buffer.add_string summary_lines
      (Printf.sprintf
         "  %-32s ratio_max=%s/1000  S0=%s  hit_at[%s]\n"
         name max_ratio_pct_1000 (Z.to_string s0) !max_where) ;
    (* Compare !max_num / s0 vs !global_max_num / !global_max_denom
       via cross-multiplication, since denominators differ across
       scenarios. *)
    if
      Z.gt (Z.mul !max_num !global_max_denom)
        (Z.mul !global_max_num s0)
    then begin
      global_max_num := !max_num ;
      global_max_denom := s0 ;
      global_max_scenario := name ;
      global_max_where := !max_where
    end ;
    (* Sanity: every tick produced a check; otherwise the loop
       structure has a defect. *)
    Alcotest.(check int)
      (Printf.sprintf "TC_F02b %s: total ticks driven" name)
      (tc_f02b_n_cycles * tc_f02b_r_int)
      !total_ticks
  in
  List.iter run_scenario scenarios ;
  let global_pct_1000 =
    if Z.equal !global_max_denom Z.zero then "n/a"
    else
      Z.to_string
        (Z.div (Z.mul !global_max_num (Z.of_int 1000)) !global_max_denom)
  in
  Printf.eprintf
    "\n[TC_F02b] intra-cycle F-02 ratio instrumentation (cont. 61, %d \
     scenarios × %d cycles × %d ticks = %d per-tick post-states):\n%s\
     \  GLOBAL_MAX  ratio=%s/1000  scenario=%s  hit_at[%s]\n\n"
    (List.length scenarios)
    tc_f02b_n_cycles tc_f02b_r_int
    (List.length scenarios * tc_f02b_n_cycles * tc_f02b_r_int)
    (Buffer.contents summary_lines)
    global_pct_1000 !global_max_scenario !global_max_where

(* =========================================================================
   TC_F02d — adversarial D-uniform proto-code credit-bound sweep (cont. 69)
   ========================================================================= *)

(** Sweep the REAL proto SWRR selection (production cycle-end path →
    [Swrr_sampler.select_bakers_at_cycle_end]) across a range of D under an
    adversarial "one-near-cap + small" stake distribution, and verify the
    PROTO-ORDER credit bound |c| < S0 (Lemma 3.1 — strictly tighter than the
    abstract-order 2*S0 ceiling) holds and stays uniform as D grows.

    This is the proto-order, PRODUCTION-CODE companion to the model-side
    screens (cont. 69): it exercises the real [Swrr_sampler], not a
    reimplementation, reading [Storage.Stake.Selected_distribution_for_cycle]
    and [Storage.Contract.SWRR_credit] after baking past the
    [consensus_rights_delay] so the production-path fire has run.

    Distribution per D (max-stake-third-respecting): one delegate holds
    [floor((D-1)/2)] units, the rest one unit each, so
    [3*max = 3*floor((D-1)/2) <= S0 = floor((D-1)/2) + (D-1)].  For small D
    (3, 4) this degenerates to the uniform round-robin; the spread (and thus
    the adversarial pressure) grows with D. *)

let tc_f02d_unit : int64 = 500_000_000_000L (* 500k tez per stake unit *)

let tc_f02d_d_values = [3; 4; 6; 8; 12]

let tc_f02d_weights d =
  let big = max 1 ((d - 1) / 2) in
  big :: Stdlib.List.init (d - 1) (fun _ -> 1)

let tc_f02d_proto_adversarial () =
  let run () =
    let open Lwt_result_syntax in
    let global_worst = ref 0 in
    let summary = Buffer.create 512 in
    let run_one_d d =
      let constants = swrr_test_constants () in
      let weights = tc_f02d_weights d in
      let balances =
        List.map (fun w -> Int64.mul (Int64.of_int w) tc_f02d_unit) weights
      in
      let*? accounts =
        Tezos_alpha_test_helpers.Account.generate_accounts d
      in
      let bootstrap_accounts =
        Tezos_alpha_test_helpers.Account.make_bootstrap_accounts
          ~bootstrap_balances:balances accounts
      in
      let parameters =
        Tezos_protocol_alpha_parameters.Default_parameters
        .parameters_of_constants ~bootstrap_accounts constants
      in
      let* block =
        Tezos_alpha_test_helpers.Block.genesis_with_parameters parameters
      in
      let crd = block.constants.consensus_rights_delay in
      let* block =
        Tezos_alpha_test_helpers.Block.bake_until_n_cycle_end (crd + 1) block
      in
      let target_cycle =
        Tezos_alpha_test_helpers.Block.current_cycle block
        |> Alpha_context.Cycle.to_int32 |> Cycle_repr.of_int32_exn
      in
      let* alpha_ctxt =
        Tezos_alpha_test_helpers.Block.get_alpha_ctxt block
      in
      let raw_ctxt = Alpha_context.Internal_for_tests.to_raw alpha_ctxt in
      let* dist_opt =
        lift_proto
          (Storage.Stake.Selected_distribution_for_cycle.find
             raw_ctxt target_cycle)
      in
      match dist_opt with
      | None ->
          Alcotest.failf
            "TC_F02d: Selected_distribution_for_cycle missing for D=%d \
             cycle %a"
            d Cycle_repr.pp target_cycle
      | Some distribution ->
          let s0 =
            List.fold_left
              (fun acc (_, stake) ->
                Z.add acc (Z.of_int64 (Stake_repr.staking_weight stake)))
              Z.zero distribution
          in
          if Z.leq s0 Z.zero then
            Alcotest.failf "TC_F02d: S0 = %s <= 0 for D=%d" (Z.to_string s0) d ;
          let local_max = ref Z.zero in
          let rec walk = function
            | [] -> return_unit
            | (pkh, _) :: rest ->
                let* credit_opt =
                  lift_proto
                    (Storage.Contract.SWRR_credit.find
                       raw_ctxt
                       (Contract_repr.Implicit pkh))
                in
                let credit =
                  match credit_opt with Some z -> z | None -> Z.zero
                in
                let abs_c = Z.abs credit in
                if Z.geq abs_c s0 then
                  Alcotest.failf
                    "TC_F02d: proto-order F-02 VIOLATION D=%d cycle %a pkh \
                     %a: |c| = %s >= S0 = %s (Lemma 3.1 expects |c| < S0)"
                    d Cycle_repr.pp target_cycle
                    Signature.Public_key_hash.pp pkh (Z.to_string abs_c)
                    (Z.to_string s0) ;
                if Z.gt abs_c !local_max then local_max := abs_c ;
                walk rest
          in
          let* () = walk distribution in
          let permille =
            Z.to_int (Z.div (Z.mul !local_max (Z.of_int 1000)) s0)
          in
          if permille > !global_worst then global_worst := permille ;
          Buffer.add_string summary
            (Printf.sprintf
               "  D=%-3d  S0=%-16s  max|c|/S0 = %d/1000\n" d
               (Z.to_string s0) permille) ;
          return_unit
    in
    let rec sweep = function
      | [] -> return_unit
      | d :: rest ->
          let* () = run_one_d d in
          sweep rest
    in
    let* () = sweep tc_f02d_d_values in
    Printf.eprintf
      "\n[TC_F02d] adversarial D-uniform proto-code credit-bound sweep \
       (cont. 69, proto order, real Swrr_sampler):\n%s\
       \  GLOBAL max|c|/S0 = %d/1000  (proto-order bound < 1000; the \
       abstract-order ceiling is < 2000)\n\n"
      (Buffer.contents summary) !global_worst ;
    return_unit
  in
  match Lwt_main.run (run ()) with
  | Ok () -> ()
  | Error trace ->
      Alcotest.failf "TC_F02d: unexpected error: %a"
        Error_monad.pp_print_trace trace

(* =========================================================================
   Suite
   ========================================================================= *)

let tests =
  [
    Alcotest.test_case "TC_S1: single-delegate precompute" `Quick
      tc_s1_single_delegate_precompute;
    Alcotest.test_case "TC_C1: 3-delegate live SWRR shape" `Slow
      tc_c1_three_delegate_swrr_shape;
    Alcotest.test_case
      "TC_C1 v1: 3-delegate extracted-model round-trip diff"
      `Slow
      tc_c1_v1_full_round_trip;
    Alcotest.test_case
      "TC_C1 v2: 3-delegate multi-cycle round-trip diff"
      `Slow
      tc_c1_v2_multi_cycle_round_trip;
    Alcotest.test_case
      "TC_C1 v3: production-path carry across cycle boundary"
      `Slow
      tc_c1_v3_production_path_carry;
    Alcotest.test_case
      "TC_C3: singleton-delegate degenerate round-trip"
      `Slow
      tc_c3_singleton_delegate;
    Alcotest.test_case
      "TC_C4: feature flag = false guard (Selected_bakers absent)"
      `Slow
      tc_c4_feature_flag_disabled;
    Alcotest.test_case
      "TC_C5: newcomer zero-credit semantics (SWRR_credit defaults)"
      `Slow
      tc_c5_newcomer_zero_credit_semantics;
    Alcotest.test_case
      "TC_C6: deactivation credit reset (negative -> zero)"
      `Slow
      tc_c6_deactivation_credit_reset;
    Alcotest.test_case
      "TC_C7: get_baker round mod-wrap + level boundary"
      `Slow
      tc_c7_round_modwrap_boundary;
    Alcotest.test_case
      "TC_C8: credit boundary pure-model coverage"
      `Quick
      tc_c8_credit_boundary_pure_model;
    Alcotest.test_case
      "TC_C9: equal-stakes tie-break (P1 tie-break-invariant)"
      `Slow
      tc_c9_equal_stakes_tiebreak;
    Alcotest.test_case
      "TC_C10a: drop half of cycle-transition row (model round-trip)"
      `Slow
      tc_c10a_drop_with_model_roundtrip;
    Alcotest.test_case
      "TC_C10b: new-delegate half of cycle-transition row (registration + model round-trip)"
      `Slow
      tc_c10b_new_delegate_registration;
    Alcotest.test_case
      "TC_C11: high-credit-winner deactivation (Def 3.6 + P1 cycle m+1)"
      `Slow
      tc_c11_high_credit_winner_deactivation;
    Alcotest.test_case
      "TC_C12: mid-cycle stake snapshot drift (composition boundary)"
      `Slow
      tc_c12_mid_cycle_stake_snapshot_drift;
    Alcotest.test_case
      "TC_C13: alternating deactivate/reactivate (Tier-4 row 3, F-02 + ratio)"
      `Slow
      tc_c13_alt_deact_reactivate;
    Alcotest.test_case
      "TC_F02b: intra-cycle F-02 pure-model check + ratio instrumentation"
      `Quick
      tc_f02b_intra_cycle_credit_bound;
    Alcotest.test_case
      "TC_F02d: adversarial D-uniform proto-code credit-bound sweep (proto \
       order, Lemma 3.1)"
      `Slow tc_f02d_proto_adversarial;
    Alcotest.test_case
      "TC_F02: proto-side F-02 credit-bound empirical check (Lemma 3.1)"
      `Slow
      tc_f02_credit_bound_check;
  ]

let () =
  Alcotest.run "swrr proto conformance" [("conformance", tests)]
