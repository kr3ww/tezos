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
              The full round-trip diff against the extracted SwrrModel is
              deferred to TC_C1 v1 (Phase 6.2 — requires reading the stake
              snapshot proto fed into SWRR and mapping pkh ↔ model id). *)

open Protocol
module FA = Environment.FallbackArray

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
   Suite
   ========================================================================= *)

let tests =
  [
    Alcotest.test_case "TC_S1: single-delegate precompute" `Quick
      tc_s1_single_delegate_precompute;
    Alcotest.test_case "TC_C1: 3-delegate live SWRR shape" `Slow
      tc_c1_three_delegate_swrr_shape;
  ]

let () =
  Alcotest.run "swrr proto conformance" [("conformance", tests)]
