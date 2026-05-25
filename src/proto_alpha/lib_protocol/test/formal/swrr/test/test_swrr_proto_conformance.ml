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
  ]

let () =
  Alcotest.run "swrr proto conformance" [("conformance", tests)]
