(*****************************************************************************)
(*                                                                           *)
(* Open Source License                                                       *)
(* Copyright (c) 2020-2022 Nomadic Labs <contact@nomadic-labs.com>           *)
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
    Component:  Protocol (Sapling)
    Invocation: dune exec src/proto_alpha/lib_protocol/test/integration/michelson/main.exe \
                  -- --file test_sapling.ml
    Subject:    On the privacy-preserving library Sapling
*)

open Protocol
open Alpha_context

module Raw_context_tests = struct
  open Sapling_helpers.Common

  (* This test adds to the first 100 positions in the commitments tree the
     constant value `uncommitted` for which we know the corresponding root and
     tests that the returned root is as expected. *)
  let commitments_add_uncommitted () =
    let open Lwt_result_wrap_syntax in
    let* b, _contract = Context.init1 () in
    let*@ ctx =
      Raw_context.prepare
        b.context
        ~level:b.header.shell.level
        ~predecessor_timestamp:b.header.shell.timestamp
        ~timestamp:b.header.shell.timestamp
        ~all_bakers_attest_first_level:None
    in
    let module H = Tezos_sapling.Core.Client.Hash in
    let cm = H.uncommitted ~height:0 in
    let expected_root = H.uncommitted ~height:32 in
    let*@ ctx, id =
      Lazy_storage_diff.fresh
        Lazy_storage_kind.Sapling_state
        ~temporary:false
        ctx
    in
    let*@ ctx = Sapling_storage.init ctx id ~memo_size:0 in
    let* (_ctx : Raw_context.t) =
      List.fold_left_es
        (fun ctx pos ->
          let*@ ctx, root = Sapling_storage.Commitments.get_root ctx id in
          assert (root = expected_root) ;
          let*@ ctx, _size =
            Sapling_storage.Commitments.add
              ctx
              id
              [H.to_commitment cm]
              (Int64.of_int pos)
          in
          let+@ ctx, root = Sapling_storage.Commitments.get_root ctx id in
          assert (root = expected_root) ;
          ctx)
        ctx
        (0 -- 99)
    in
    return_unit

  (* Nullifiers don't check for duplicates are it's done by verify_update,
     however committing to disk twice the same nf causes a storage error by
     trying to initialize the same key twice. *)
  let nullifier_double () =
    let open Lwt_result_wrap_syntax in
    let* b, _contract = Context.init1 () in
    let*@ ctx =
      Raw_context.prepare
        b.context
        ~level:b.header.shell.level
        ~predecessor_timestamp:b.header.shell.timestamp
        ~timestamp:b.header.shell.timestamp
        ~all_bakers_attest_first_level:None
    in
    let*@ ctx, id =
      Lazy_storage_diff.fresh
        Lazy_storage_kind.Sapling_state
        ~temporary:false
        ctx
    in
    let*@ ctx = Sapling_storage.init ctx id ~memo_size:0 in
    let nf = gen_nf () in
    let open Sapling_storage in
    let state =
      {id = Some id; diff = Sapling_storage.empty_diff; memo_size = 0}
    in
    let state = nullifiers_add state nf in
    let state = nullifiers_add state nf in
    assert (Compare.List_length_with.(state.diff.nullifiers = 2)) ;
    let*@ disk_size = Sapling_storage.Nullifiers.size ctx id in
    assert (disk_size = 0L) ;
    Sapling_storage.apply_diff ctx id state.diff |> assert_error

  (* In this test we add two lists of nullifiers to the state, one is applied to
     the context (committed to disk) and one is kept in kept in a diff (only in
     memory). We then check that nullifier_mem answers true for those two lists
     and false for a third one. *)
  let nullifier_test () =
    let open Lwt_result_wrap_syntax in
    let* b, _contract = Context.init1 () in
    let*@ ctx =
      Raw_context.prepare
        b.context
        ~level:b.header.shell.level
        ~predecessor_timestamp:b.header.shell.timestamp
        ~timestamp:b.header.shell.timestamp
        ~all_bakers_attest_first_level:None
    in
    let*@ ctx, id =
      Lazy_storage_diff.fresh
        Lazy_storage_kind.Sapling_state
        ~temporary:false
        ctx
    in
    let*@ ctx = Sapling_storage.init ctx id ~memo_size:0 in
    let nf_list_ctx =
      WithExceptions.List.init ~loc:__LOC__ 10 (fun _ -> gen_nf ())
    in
    let state =
      List.fold_left
        (fun state nf -> Sapling_storage.nullifiers_add state nf)
        {id = Some id; diff = Sapling_storage.empty_diff; memo_size = 0}
        nf_list_ctx
    in
    let*@ ctx, _ = Sapling_storage.apply_diff ctx id state.diff in
    let nf_list_diff =
      WithExceptions.List.init ~loc:__LOC__ 10 (fun _ -> gen_nf ())
    in
    let state =
      List.fold_left
        (fun state nf -> Sapling_storage.nullifiers_add state nf)
        state
        nf_list_diff
    in
    let* () =
      List.iter_ep
        (fun nf ->
          let*@ _ctx, bool = Sapling_storage.nullifiers_mem ctx state nf in
          assert bool ;
          return_unit)
        (nf_list_ctx @ nf_list_diff)
    in
    let nf_list_absent =
      WithExceptions.List.init ~loc:__LOC__ 10 (fun _ -> gen_nf ())
    in
    List.iter_ep
      (fun nf ->
        let*@ _ctx, bool = Sapling_storage.nullifiers_mem ctx state nf in
        assert (not bool) ;
        return_unit)
      nf_list_absent

  (* This test applies a diff with tuples of ciphertext, commitment. Then it
     checks the result of get_from with different indexes. *)
  let cm_cipher_test () =
    let open Lwt_result_wrap_syntax in
    Random.self_init () ;
    let memo_size = Random.int 200 in
    let* b, _contract = Context.init1 () in
    let*@ ctx =
      Raw_context.prepare
        b.context
        ~level:b.header.shell.level
        ~predecessor_timestamp:b.header.shell.timestamp
        ~timestamp:b.header.shell.timestamp
        ~all_bakers_attest_first_level:None
    in
    let*@ ctx, id =
      Lazy_storage_diff.fresh
        Lazy_storage_kind.Sapling_state
        ~temporary:false
        ctx
    in
    let*@ ctx = Sapling_storage.init ctx id ~memo_size in
    let*@ diff, ctx = Sapling_storage.state_from_id ctx id in
    let list_added =
      WithExceptions.List.init ~loc:__LOC__ 10 (fun _ ->
          gen_cm_cipher ~memo_size ())
    in
    let state = Sapling_storage.add diff list_added in
    let*@ ctx, (_ : Z.t) = Sapling_storage.apply_diff ctx id state.diff in
    let rec test_from from until expected =
      if from > until then return_unit
      else
        let*@ ctx, result = Sapling_storage.Ciphertexts.get_from ctx id from in
        let expected_cipher = List.map snd expected in
        assert (result = expected_cipher) ;
        let*@ result = Sapling_storage.Commitments.get_from ctx id from in
        let expected_cm = List.map fst expected in
        assert (result = expected_cm) ;
        test_from
          (Int64.succ from)
          until
          (WithExceptions.Option.get ~loc:__LOC__ @@ List.tl expected)
    in
    test_from 0L 9L list_added

  (* This test tests the insertion of a list vs inserting one by one.
     It does so by checking the equality of the roots. *)
  let list_insertion_test () =
    let open Lwt_result_wrap_syntax in
    Random.self_init () ;
    let memo_size = Random.int 200 in
    let* b, _contract = Context.init1 () in
    let*@ ctx =
      Raw_context.prepare
        b.context
        ~level:b.header.shell.level
        ~predecessor_timestamp:b.header.shell.timestamp
        ~timestamp:b.header.shell.timestamp
        ~all_bakers_attest_first_level:None
    in
    let*@ ctx, id_one_by_one =
      Lazy_storage_diff.fresh
        Lazy_storage_kind.Sapling_state
        ~temporary:false
        ctx
    in
    let*@ ctx = Sapling_storage.init ctx id_one_by_one ~memo_size in
    let list_to_add =
      fst @@ List.split
      @@ WithExceptions.List.init ~loc:__LOC__ 33 (fun _ ->
             gen_cm_cipher ~memo_size ())
    in
    let rec test counter ctx =
      if counter >= 32 then return_unit
      else
        (* add a single cm to the existing tree *)
        let*@ ctx, _size =
          Sapling_storage.Commitments.add
            ctx
            id_one_by_one
            [
              WithExceptions.Option.get ~loc:__LOC__
              @@ List.nth list_to_add counter;
            ]
            (Int64.of_int counter)
          (* create a new tree and add a list of cms *)
        in
        let*@ ctx, id_all_at_once =
          Lazy_storage_diff.fresh
            Lazy_storage_kind.Sapling_state
            ~temporary:false
            ctx
        in
        let*@ ctx = Sapling_storage.init ctx id_all_at_once ~memo_size in
        let*@ ctx, _size =
          Sapling_storage.Commitments.add
            ctx
            id_all_at_once
            (WithExceptions.List.init ~loc:__LOC__ (counter + 1) (fun i ->
                 WithExceptions.Option.get ~loc:__LOC__
                 @@ List.nth list_to_add i))
            0L
        in
        let*@ ctx, root_one_by_one =
          Sapling_storage.Commitments.get_root ctx id_one_by_one
        in
        let*@ ctx, root_all_at_once =
          Sapling_storage.Commitments.get_root ctx id_all_at_once
        in
        assert (root_all_at_once = root_one_by_one) ;
        test (counter + 1) ctx
    in
    test 0 ctx

  (* This test adds 10 more roots the maximum capacity, all at different
     levels, and checks that all but the first 10 are stored.
     Then it adds one in the diff and checks it is stored.
     Then it adds 10 at the same level and check that only the last one is
     stored. *)
  let root_test () =
    let open Lwt_result_wrap_syntax in
    let open Tezos_sapling.Core in
    let gen_root () =
      Data_encoding.Binary.of_bytes_exn
        Validator.Hash.encoding
        (Tezos_crypto.Hacl.Rand.gen 32)
    in
    let roots_ctx =
      WithExceptions.List.init
        ~loc:__LOC__
        (Int32.to_int Sapling_storage.Roots.size + 10)
        (fun _ -> gen_root ())
    in
    let* b, _contract = Context.init1 () in
    let*@ ctx =
      Raw_context.prepare
        b.context
        ~level:b.header.shell.level
        ~predecessor_timestamp:b.header.shell.timestamp
        ~timestamp:b.header.shell.timestamp
        ~all_bakers_attest_first_level:None
    in
    let*@ ctx, id =
      Lazy_storage_diff.fresh
        Lazy_storage_kind.Sapling_state
        ~temporary:false
        ctx
    in
    let*@ ctx = Sapling_storage.init ctx id ~memo_size:0 in
    (* Add one root per level to the context *)
    let* ctx, _ =
      List.fold_left_es
        (fun (ctx, cnt) root ->
          let*@ ctx = Sapling_storage.Roots.add ctx id root in
          (* Very low level way to "bake" a block. It would be better to use the
             helpers functions but they complicate the access to the raw_context. *)
          let+@ ctx =
            Raw_context.prepare
              ~level:(Int32.add b.header.shell.level cnt)
              ~predecessor_timestamp:b.header.shell.timestamp
              ~timestamp:b.header.shell.timestamp
              (Raw_context.recover ctx)
              ~all_bakers_attest_first_level:None
          in
          (ctx, Int32.succ cnt))
        (ctx, 0l)
        roots_ctx
    in
    (* Check mem on all the roots in the context. *)
    let state =
      Sapling_storage.
        {id = Some id; diff = Sapling_storage.empty_diff; memo_size = 0}
    in
    let* (_ : int) =
      List.fold_left_es
        (fun i root ->
          let+@ bool = Sapling_storage.root_mem ctx state root in
          assert (if i < 10 then not bool else bool) ;
          i + 1)
        0
        roots_ctx
    in
    (* Add roots w/o increasing the level *)
    let roots_same_level =
      WithExceptions.List.init ~loc:__LOC__ 10 (fun _ -> gen_root ())
    in
    let* ctx =
      List.fold_left_es
        (fun ctx root ->
          let*@ ctxt = Sapling_storage.Roots.add ctx id root in
          return ctxt)
        ctx
        roots_same_level
    in
    let* _, _ =
      List.fold_left_es
        (fun (i, ctx) root ->
          let+@ bool = Sapling_storage.root_mem ctx state root in
          assert (if i < 9 then not bool else bool) ;
          (i + 1, ctx))
        (0, ctx)
        roots_same_level
    in
    return_unit

  let test_get_memo_size () =
    let open Lwt_result_wrap_syntax in
    let* b, _contract = Context.init1 () in
    let*@ ctx =
      Raw_context.prepare
        b.context
        ~level:b.header.shell.level
        ~predecessor_timestamp:b.header.shell.timestamp
        ~timestamp:b.header.shell.timestamp
        ~all_bakers_attest_first_level:None
    in
    let*@ ctx, id =
      Lazy_storage_diff.fresh
        Lazy_storage_kind.Sapling_state
        ~temporary:false
        ctx
    in
    let*@ ctx = Sapling_storage.init ctx id ~memo_size:0 in
    let+@ memo_size = Sapling_storage.get_memo_size ctx id in
    assert (memo_size = 0)
end

module Alpha_context_tests = struct
  open Sapling_helpers.Alpha_context_helpers

  (* Create a transaction with memo_size 1, test that is validates with a newly
     created empty_state with memo_size 1 and does not with memo_size 0. *)
  let test_verify_memo () =
    let open Lwt_result_syntax in
    let* ctx = init () in
    let sk =
      Tezos_sapling.Core.Wallet.Spending_key.of_seed
        (Tezos_crypto.Hacl.Rand.gen 32)
    in
    let vt =
      let ps = Tezos_sapling.Storage.empty ~memo_size:0 in
      (* the dummy output will have memo_size 0 *)
      Tezos_sapling.Forge.forge_transaction
        ~number_dummy_outputs:1
        []
        []
        sk
        "anti-replay"
        ~bound_data:""
        ps
    in
    let* _, _ = verify_update ctx vt ~memo_size:0 |> assert_some in
    verify_update ctx vt ~memo_size:1 |> assert_none

  (* Bench the proving and validation time of shielding and transferring several
     tokens. *)
  let test_bench_phases () =
    let open Lwt_result_syntax in
    let* ctx = init () in
    let rounds = 5 in
    Log.info "\nrounds: %d\n" rounds ;
    let w = wallet_gen () in
    let cs = Tezos_sapling.Storage.empty ~memo_size:8 in
    (* one verify_update to get the id *)
    let vt = transfer w cs [] in
    let* ctx, id = verify_update ctx vt |> assert_some in
    let* cs = client_state_alpha ctx id in
    let start = Unix.gettimeofday () in
    let vts = List.map (fun _ -> transfer w cs []) (1 -- rounds) in
    let ctime_shields = Unix.gettimeofday () -. start in
    Log.info "client_shields %f\n" ctime_shields ;
    let start = Unix.gettimeofday () in
    let* ctx =
      List.fold_left_es
        (fun ctx vt ->
          let+ ctx, _id = verify_update ctx ~id vt |> assert_some in
          ctx)
        ctx
        vts
    in
    let vtime_shields = Unix.gettimeofday () -. start in
    Log.info "valdtr_shields %f\n" vtime_shields ;
    let* cs = client_state_alpha ctx id in
    let start = Unix.gettimeofday () in
    let vts = List.map (fun i -> transfer w cs [i]) (1 -- rounds) in
    let ctime_transfers = Unix.gettimeofday () -. start in
    Log.info "client_txs %f\n" ctime_transfers ;
    let start = Unix.gettimeofday () in
    let+ (_ctx : context) =
      List.fold_left_es
        (fun ctx vt ->
          let+ ctx, _id = verify_update ctx ~id vt |> assert_some in
          ctx)
        ctx
        vts
    in
    let vtime_transfers = Unix.gettimeofday () -. start in
    Log.info "valdtr_txs %f\n" vtime_transfers

  (* Same as before but for the legacy instruction. *)
  let test_bench_phases_legacy () =
    let open Lwt_result_syntax in
    let* ctx = init () in
    let rounds = 5 in
    Log.info "\nrounds: %d\n" rounds ;
    let w = wallet_gen () in
    let cs = Tezos_sapling.Storage.empty ~memo_size:8 in
    (* one verify_update to get the id *)
    let vt = transfer_legacy w cs [] in
    let* ctx, id = verify_update_legacy ctx vt |> assert_some in
    let* cs = client_state_alpha ctx id in
    let start = Unix.gettimeofday () in
    let vts = List.map (fun _ -> transfer_legacy w cs []) (1 -- rounds) in
    let ctime_shields = Unix.gettimeofday () -. start in
    Log.info "client_shields %f\n" ctime_shields ;
    let start = Unix.gettimeofday () in
    let* ctx =
      List.fold_left_es
        (fun ctx vt ->
          let+ ctx, _id = verify_update_legacy ctx ~id vt |> assert_some in
          ctx)
        ctx
        vts
    in
    let vtime_shields = Unix.gettimeofday () -. start in
    Log.info "valdtr_shields %f\n" vtime_shields ;
    let* cs = client_state_alpha ctx id in
    let start = Unix.gettimeofday () in
    let vts = List.map (fun i -> transfer_legacy w cs [i]) (1 -- rounds) in
    let ctime_transfers = Unix.gettimeofday () -. start in
    Log.info "client_txs %f\n" ctime_transfers ;
    let start = Unix.gettimeofday () in
    let+ (_ctx : context) =
      List.fold_left_es
        (fun ctx vt ->
          let+ ctx, _id = verify_update_legacy ctx ~id vt |> assert_some in
          ctx)
        ctx
        vts
    in
    let vtime_transfers = Unix.gettimeofday () -. start in
    Log.info "valdtr_txs %f\n" vtime_transfers

  (* Transfer several times the same token. *)
  let test_bench_fold_over_same_token () =
    let open Lwt_result_syntax in
    let* ctx = init () in
    let rounds = 5 in
    let w = wallet_gen () in
    let cs = Tezos_sapling.Storage.empty ~memo_size:8 in
    (* one verify_update to get the id *)
    let vt = transfer w cs [] in
    let* ctx, id = verify_update ctx vt |> assert_some in
    let rec loop cnt ctx =
      if cnt >= rounds then return_unit
      else
        (* inefficient: re-synch from scratch at each round *)
        let* cs = client_state_alpha ctx id in
        let vt = transfer w cs [cnt] in
        let* ctx, _id = verify_update ctx ~id vt |> assert_some in
        loop (cnt + 1) ctx
    in
    loop 0 ctx

  (*
    The following tests trigger all the branches of
    Sapling_validator.verify_update.
    The function performs several checks and returns None in case of failure.
    During development the function was modified to throw a different exception
    for each of its checks so to be sure that they were reached.
   *)

  (* Test that double spending the same input fails the nf check. *)
  let test_double_spend_same_input () =
    let open Lwt_result_syntax in
    let* ctx = init () in
    let w = wallet_gen () in
    let cs = Tezos_sapling.Storage.empty ~memo_size:8 in
    (* one verify_update to get the id *)
    let vt = transfer w cs [] in
    let* ctx, id = verify_update ctx vt |> assert_some in
    let* cs = client_state_alpha ctx id in
    let vt = transfer w cs [0] in
    let* _ctx, id = verify_update ctx ~id vt |> assert_some in
    let vt = transfer w cs [0; 0] in
    verify_update ctx ~id vt |> assert_none

  let test_verifyupdate_one_transaction () =
    let open Lwt_result_syntax in
    let* ctx = init () in
    let w = wallet_gen () in
    let cs = Tezos_sapling.Storage.empty ~memo_size:8 in
    let vt = transfer w cs [] in
    let* ctx, id = verify_update ctx vt |> assert_some in
    let* cs = client_state_alpha ctx id in
    let vt = transfer w cs [0] in
    (* fails sig check because of wrong balance *)
    let vt_broken =
      Tezos_sapling.Core.Validator.UTXO.
        {vt with balance = Int64.(succ vt.balance)}
    in
    let* () = verify_update ctx ~id vt_broken |> assert_none in
    (* randomize one output to fail check outputs *)
    (* don't randomize the ciphertext as it is not part of the proof *)
    let open Tezos_sapling.Core.Client.UTXO in
    let o = WithExceptions.Option.get ~loc:__LOC__ @@ List.hd vt.outputs in
    let o_wrong_cm =
      {
        o with
        cm = randomized_byte o.cm Tezos_sapling.Core.Client.Commitment.encoding;
      }
    in
    let vt_broken =
      Tezos_sapling.Core.Validator.UTXO.{vt with outputs = [o_wrong_cm]}
    in
    let* () = verify_update ctx ~id vt_broken |> assert_none in
    (* position inside the cv *)
    let pos = Random.int 32 in
    let o_wrong_cv =
      {
        o with
        ciphertext =
          randomized_byte
            ~pos
            o.ciphertext
            Tezos_sapling.Core.Client.Ciphertext.encoding;
      }
    in
    let vt_broken =
      Tezos_sapling.Core.Validator.UTXO.{vt with outputs = [o_wrong_cv]}
    in
    verify_update ctx ~id vt_broken |> assert_none

  let test_verifyupdate_two_transactions () =
    let open Lwt_result_syntax in
    let* ctx = init () in
    let w = wallet_gen () in
    let cs = Tezos_sapling.Storage.empty ~memo_size:8 in
    (* generate the first storage *)
    let vt = transfer w cs [] in
    let* ctx, id1 = verify_update ctx vt |> assert_some in
    let* cs1 = client_state_alpha ctx id1 in
    let vt1 = transfer w cs1 [0] in
    (* generate the second storage *)
    let vt = transfer w cs [] in
    let* ctx, id2 = verify_update ctx vt |> assert_some in
    let* cs2 = client_state_alpha ctx id2 in
    let vt2 = transfer w cs2 [0] in
    (* fail root check *)
    let* () = verify_update ctx ~id:id1 vt2 |> assert_none in
    (* Swap the root so that it passes the root_mem check but fails
       the input check *)
    let vt1_broken =
      Tezos_sapling.Core.Validator.UTXO.{vt2 with root = vt1.root}
    in
    let* () = verify_update ctx ~id:id1 vt1_broken |> assert_none in
    (* fail the sig check *)
    let vt1_broken =
      Tezos_sapling.Core.Validator.UTXO.{vt1 with outputs = vt2.outputs}
    in
    verify_update ctx ~id:id1 vt1_broken |> assert_none
end

module Interpreter_tests = struct
  open Sapling_helpers.Interpreter_helpers

  let parameters_of_list transactions =
    let string = "{ " ^ String.concat " ; " transactions ^ " }" in
    Alpha_context.Script.(lazy_expr (Expr.from_string string))

  (* Receipt order is execution order. Ignore the FA2 fixture's subsequent
     self-calls: these assertions concern the calls emitted by the pool. *)
  let pool_transfer_parameters ~pool ~token metadata =
    let from_internal operations =
      List.filter_map
        (fun (Apply_internal_results.Internal_operation_result (op, _)) ->
          match (op.sender, op.operation) with
          | ( Contract (Originated sender),
              Apply_internal_results.Transaction
                {
                  destination = Contract (Originated destination);
                  entrypoint;
                  parameters;
                  _;
                } )
            when Contract_hash.equal sender pool
                 && Contract_hash.equal destination token
                 && String.equal (Entrypoint.to_string entrypoint) "transfer" ->
              Some parameters
          | _ -> None)
        operations
    in
    let from_result : type a. a Apply_results.contents_result -> _ = function
      | Manager_operation_result {internal_operation_results; _} ->
          from_internal internal_operation_results
      | _ -> []
    in
    let rec from_results : type a. a Apply_results.contents_result_list -> _ =
      function
      | Single_result result -> from_result result
      | Cons_result (result, rest) -> from_result result @ from_results rest
    in
    match metadata with
    | Apply_results.Operation_metadata {contents} -> from_results contents
    | Apply_results.No_operation_metadata -> []

  (* Accommodate both readable comb pairs and optimized binary pair nesting. *)
  let rec comb_pair_elements = function
    | Micheline.Prim (_, Michelson_v1_primitives.D_Pair, [head; tail], _) ->
        head :: comb_pair_elements tail
    | Micheline.Prim (_, Michelson_v1_primitives.D_Pair, elements, _) ->
        elements
    | node -> [node]

  let expect_pool_reject ~pool ~is_payload errors =
    Assert.expect_error ~loc:__LOC__ errors (fun errors ->
        List.exists
          (function
            | Script_interpreter_errors.Runtime_contract_error address ->
                Contract_hash.equal address pool
            | _ -> false)
          errors
        && List.exists
             (function
               | Script_interpreter_errors.Reject (_, payload, _) ->
                   is_payload (Micheline.root payload)
               | _ -> false)
             errors)

  let path = project_root // Filename.dirname __FILE__

  (* A fresh output cannot be spent later in the same ITER, but the pool's
     returned Sapling diff is applied before queued calls execute. An issuer
     can therefore reenter and spend that output before an outer deposit
     operation which was incorrectly scheduled after withdrawals. *)
  let test_fa12_reentrant_deposit_first () =
    let open Lwt_result_wrap_syntax in
    let memo_size = 8 in
    let fee = Tez_helpers.of_int 10 in
    let encode transaction =
      "0x"
      ^ to_hex transaction Tezos_sapling.Core.Client.UTXO.transaction_encoding
    in
    let baseline =
      Expr.toplevel_from_string
        (Contract_helpers.read_file
           (path // "contracts/sapling_contract_fa_1_2.tz"))
    in
    (* Keep the exact source except for exchanging its final operation-list
       accumulators. Both operation-typed list groups still typecheck; their actual
       execution order is the property under test. *)
    let withdrawal_first =
      let open Micheline in
      let open Michelson_v1_primitives in
      match root baseline with
      | Seq (loc, fields) ->
          let fields, counts =
            List.split
              (List.map
                 (function
                   | Prim (loc, K_code, [Seq (body_loc, body)], annotations) ->
                       let count, body =
                         List.fold_right
                           (fun instruction (count, tail) ->
                             match instruction with
                             | Prim (_, I_UNPAIR, [], _) ->
                                 ( count + 1,
                                   instruction
                                   :: Prim (0, I_SWAP, [], [])
                                   :: tail )
                             | _ -> (count, instruction :: tail))
                           body
                           (0, [])
                       in
                       ( Prim (loc, K_code, [Seq (body_loc, body)], annotations),
                         count )
                   | field -> (field, 0))
                 fields)
          in
          assert (List.fold_left ( + ) 0 counts = 1) ;
          strip_locations (Seq (loc, fields))
      | _ -> assert false
    in
    let run ~mutant =
      let* genesis, baker, owner, outer_recipient = init () in
      let nested_recipient = Contract.Implicit baker in
      let apply ?expect_apply_failure ?(source = owner)
          ?(entrypoint = Entrypoint.default) block destination parameters =
        let* operation =
          Op.transaction
            ~gas_limit:Max
            ~fee
            (B block)
            source
            destination
            Tez.zero
            ~parameters
            ~entrypoint
        in
        let* incr =
          Incremental.begin_construction ~policy:Block.(By_account baker) block
        in
        let* incr, metadata =
          Incremental.add_operation_with_metadata
            ?expect_apply_failure
            incr
            operation
        in
        let+ block = Incremental.finalize_block incr in
        (block, metadata)
      in
      let expression string = Script.(lazy_expr (Expr.from_string string)) in
      let* issuer, block =
        Contract_helpers.originate_contract_hash
          (path // "contracts/sapling_fa12_callback.tz")
          (Format.asprintf
             "Pair \"%a\" \"%a\" { Elt \"%a\" 3 } None"
             Contract.pp
             owner
             Contract.pp
             owner
             Contract.pp
             owner)
          owner
          genesis
          baker
      in
      let code = if mutant then withdrawal_first else baseline in
      let script =
        Script.
          {
            code = lazy_expr code;
            storage =
              expression
                (Format.asprintf "Pair { } \"%a\"" Contract_hash.pp issuer);
          }
      in
      let* origination, pool =
        Op.contract_origination_hash (B block) owner ~fee ~script
      in
      let* incr =
        Incremental.begin_construction ~policy:Block.(By_account baker) block
      in
      let* incr = Incremental.add_operation incr origination in
      let* block = Incremental.finalize_block incr in
      let pool_contract = Contract.Originated pool in
      let issuer_contract = Contract.Originated issuer in
      let anti_replay =
        Format.asprintf "%a%a" Contract_hash.pp pool Chain_id.pp Chain_id.zero
      in
      let configure block hook =
        apply
          ~entrypoint:(Entrypoint.of_string_strict_exn "configure")
          block
          issuer_contract
          (expression
             (Format.asprintf "Pair \"%a\" %s" Contract_hash.pp pool hook))
      in
      let* block, _ = configure block "None" in
      let state block =
        let+ diff =
          Plugin.Alpha_services.Contract.single_sapling_get_diff
            Block.rpc_ctxt
            block
            pool
            ~offset_commitment:0L
            ~offset_nullifier:0L
            ()
        in
        client_state_of_diff ~memo_size diff
      in
      let pack_address block recipient =
        let* incr = Incremental.begin_construction block in
        let*@ packed, _ =
          Script_ir_translator.pack_data
            (Incremental.alpha_ctxt incr)
            Script_typed_ir.address_t
            Script_typed_ir.
              {
                destination = Contract recipient;
                entrypoint = Entrypoint.default;
              }
        in
        return packed
      in
      let forge_shield wallet state =
        let address =
          snd
            Tezos_sapling.Core.Wallet.Viewing_key.(
              new_address wallet.vk default_index)
        in
        Tezos_sapling.Forge.forge_transaction
          ~number_dummy_inputs:0
          ~number_dummy_outputs:0
          []
          [Tezos_sapling.Forge.make_output address 1L (Bytes.create memo_size)]
          wallet.sk
          anti_replay
          ~bound_data:""
          state
      in
      let get_input wallet state position =
        match Tezos_sapling.Forge.Input.get state position wallet.vk with
        | Some (_, input) -> input
        | None -> assert false
      in
      let forge_withdraw wallet state input recipient =
        Tezos_sapling.Forge.forge_transaction
          ~number_dummy_inputs:0
          ~number_dummy_outputs:0
          [input]
          []
          wallet.sk
          anti_replay
          ~bound_data:(Bytes.to_string recipient)
          state
      in
      let old_wallet = wallet_gen () in
      let new_wallet = wallet_gen () in
      let initial =
        forge_shield old_wallet (Tezos_sapling.Storage.empty ~memo_size)
      in
      let* block, _ =
        apply block pool_contract (parameters_of_list [encode initial])
      in
      let* initial_state = state block in
      let old_input = get_input old_wallet initial_state 0L in
      let owners = [owner; pool_contract; outer_recipient; nested_recipient] in
      let balances block =
        List.map_es
          (fun account ->
            let* value =
              Plugin.RPC.Scripts.run_script_view
                ~gas:None
                ~other_contracts:None
                ~extra_big_maps:None
                ~contract:issuer
                ~view:"get_balance"
                ~input:
                  (Expr.from_string
                     (Format.asprintf "\"%a\"" Contract.pp account))
                ~unlimited_gas:true
                ~now:None
                ~chain_id:Chain_id.zero
                ~level:None
                ~sender:None
                ~payer:None
                ~unparsing_mode:Script_ir_unparser.Readable
                Block.rpc_ctxt
                block
            in
            match Micheline.root value with
            | Micheline.Int (_, n) -> return n
            | _ ->
                failwith "Callback issuer balance view returned a non-natural")
          owners
      in
      let assert_balances block expected =
        let* actual = balances block in
        let* () =
          Assert.equal_string
            ~loc:__LOC__
            (String.concat "," (List.map Z.to_string actual))
            (String.concat "," (List.map string_of_int expected))
        in
        Assert.equal_z
          ~loc:__LOC__
          (List.fold_left Z.add Z.zero actual)
          (Z.of_int 3)
      in
      let storage block contract =
        Plugin.Alpha_services.Contract.storage Block.rpc_ctxt block contract
      in
      let snapshot block =
        let* diff =
          Plugin.Alpha_services.Contract.single_sapling_get_diff
            Block.rpc_ctxt
            block
            pool
            ~offset_commitment:0L
            ~offset_nullifier:0L
            ()
        in
        let* storages = List.map_es (storage block) [pool; issuer] in
        let+ balances = balances block in
        Data_encoding.Binary.to_string_exn
          Data_encoding.(
            tup4
              (tup2 Sapling.root_encoding Sapling.diff_encoding)
              (list Script.expr_encoding)
              (list z)
              z)
          (diff, storages, balances, List.fold_left Z.add Z.zero balances)
      in
      let issuer_marker message =
        expect_pool_reject ~pool:issuer ~is_payload:(function
          | Micheline.String (_, actual) -> String.equal actual message
          | _ -> false)
      in
      let transfer block ?(source = owner) from_ to_ amount =
        apply
          ~source
          ~entrypoint:(Entrypoint.of_string_strict_exn "transfer")
          block
          issuer_contract
          (expression
             (Format.asprintf
                "Pair \"%a\" \"%a\" %d"
                Contract.pp
                from_
                Contract.pp
                to_
                amount))
      in
      (* Exercise exact self-transfer/zero behavior without minting or changing
         Sapling state, and reject an unauthenticated debit through the real API. *)
      let* block, _ = transfer block owner owner 1 in
      let* block, _ = transfer block owner outer_recipient 0 in
      let* () = assert_balances block [2; 1; 0; 0] in
      let* before_unauthorized = snapshot block in
      let* block, _ =
        apply
          ~source:nested_recipient
          ~entrypoint:(Entrypoint.of_string_strict_exn "transfer")
          ~expect_apply_failure:(issuer_marker "HOOK_FA12_UNAUTHORIZED")
          block
          issuer_contract
          (expression
             (Format.asprintf
                "Pair \"%a\" \"%a\" 1"
                Contract.pp
                owner
                Contract.pp
                outer_recipient))
      in
      let* after_unauthorized = snapshot block in
      let* () =
        Assert.equal_string ~loc:__LOC__ before_unauthorized after_unauthorized
      in
      let* packed_outer = pack_address block outer_recipient in
      let* packed_nested = pack_address block nested_recipient in
      let outer_shield = forge_shield new_wallet initial_state in
      let outer_withdraw =
        forge_withdraw old_wallet initial_state old_input packed_outer
      in
      let outer_parameters =
        parameters_of_list [encode outer_shield; encode outer_withdraw]
      in
      (* Immutable fork: replay EXACT outer bytes with the hook disarmed on the
         same pool/chain. This gives the exact newly committed output and root. *)
      let* shadow, _ = apply block pool_contract outer_parameters in
      let* shadow_state = state shadow in
      let new_input = get_input new_wallet shadow_state 1L in
      let nested_withdraw =
        forge_withdraw new_wallet shadow_state new_input packed_nested
      in
      let* armed, _ =
        configure block ("(Some { " ^ encode nested_withdraw ^ " })")
      in
      let* () = assert_balances armed [2; 1; 0; 0] in
      let* prepared =
        if not mutant then return armed
        else
          let* before = snapshot armed in
          let* failed, _ =
            apply
              ~expect_apply_failure:
                (issuer_marker "HOOK_FA12_INSUFFICIENT_BALANCE")
              armed
              pool_contract
              outer_parameters
          in
          let* after = snapshot failed in
          let* () = Assert.equal_string ~loc:__LOC__ before after in
          let* () = assert_balances failed [2; 1; 0; 0] in
          (* A real public donation supplies the missing liquidity. Retry the
             identical outer/nested proofs, including their signed recipients.
             Success below excludes a bad fresh root or consumed nullifier as
             the cause of the earlier exact issuer-balance failure. *)
          let* donated, _ = transfer failed owner pool_contract 1 in
          let* () = assert_balances donated [1; 2; 0; 0] in
          return donated
      in
      let* final, metadata = apply prepared pool_contract outer_parameters in
      let* () =
        assert_balances final (if mutant then [0; 1; 1; 1] else [1; 0; 1; 1])
      in
      let* final_storage = storage final issuer in
      let* () =
        match comb_pair_elements (Micheline.root final_storage) with
        | [_; _; _; Micheline.Prim (_, Michelson_v1_primitives.D_None, [], _)]
          ->
            return_unit
        | _ -> failwith "Callback issuer did not clear its one-shot hook"
      in
      let* final_state = state final in
      let* _root, final_diff =
        Plugin.Alpha_services.Contract.single_sapling_get_diff
          Block.rpc_ctxt
          final
          pool
          ~offset_commitment:0L
          ~offset_nullifier:0L
          ()
      in
      let* () =
        Assert.equal_bool
          ~loc:__LOC__
          (match
             (final_diff.commitments_and_ciphertexts, final_diff.nullifiers)
           with
          | [_; _], [_; _] -> true
          | _ -> false)
          true
      in
      let* () =
        Assert.equal_bool
          ~loc:__LOC__
          (Tezos_sapling.Forge.Input.is_spent
             old_input
             final_state
             old_wallet.vk
          && Tezos_sapling.Forge.Input.is_spent
               new_input
               final_state
               new_wallet.vk)
          true
      in
      let* packed_owner = pack_address final owner in
      let* packed_pool = pack_address final pool_contract in
      let address_matches account packed = function
        | Micheline.String (_, value) ->
            String.equal value (Format.asprintf "%a" Contract.pp account)
        | Micheline.Bytes (_, value) ->
            Bytes.equal value (Bytes.sub packed 6 (Bytes.length packed - 6))
        | _ -> false
      in
      let matches (from_, packed_from) (to_, packed_to) expression =
        match comb_pair_elements expression with
        | [from_node; to_node; Micheline.Int (_, amount)] ->
            address_matches from_ packed_from from_node
            && address_matches to_ packed_to to_node
            && Z.equal amount Z.one
        | _ -> false
      in
      let* transfers =
        List.map_es
          (fun parameters ->
            let*?@ value = Script_repr.force_decode parameters in
            return (Micheline.root value))
          (pool_transfer_parameters ~pool ~token:issuer metadata)
      in
      let deposit =
        matches (owner, packed_owner) (pool_contract, packed_pool)
      in
      let old_payout =
        matches (pool_contract, packed_pool) (outer_recipient, packed_outer)
      in
      let new_payout =
        matches (pool_contract, packed_pool) (nested_recipient, packed_nested)
      in
      Assert.equal_bool
        ~loc:__LOC__
        (match transfers with
        | [first; second; third] ->
            if mutant then
              old_payout first && new_payout second && deposit third
            else deposit first && old_payout second && new_payout third
        | _ -> false)
        true
    in
    let* () = run ~mutant:false in
    run ~mutant:true

  (* In this test, we use a contract which takes a list of transactions, applies
     all of them, and assert all of them are correct. It also enforces a 1-to-1
     conversion with a fungible token by asking an amount to shield and a
     recipient to unshield.
     We create 2 keys a and b. We originate the contract, then do two lists of
     shield for a, then transfers several outputs to b while unshielding, then
     transfer all of b inputs to a while adding dummy inputs and outputs.
     At last, we fail by making a faulty transaction. *)
  let test_shielded_token ?(contract_recipient = false) init () =
    let open Lwt_result_wrap_syntax in
    let* genesis, baker, src0, src1, token_kind = init () in
    let memo_size = 8 in
    let script, init_storage =
      match token_kind with
      | Mutez -> (path // "contracts/sapling_contract.tz", "{ }")
      | FA_1_2 {contract; admin = _} ->
          ( path // "contracts/sapling_contract_fa_1_2.tz",
            Format.asprintf "Pair { } \"%a\"" Contract_hash.pp contract )
      | FA2 {contract; admin = _} ->
          ( path // "contracts/sapling_contract_fa_2.tz",
            Format.asprintf "Pair { } \"%a\" 0" Contract_hash.pp contract )
    in
    let* dst, b1, anti_replay =
      originate_contract_hash script init_storage src0 genesis baker
    in
    let wa = wallet_gen () in
    let list_transac, total =
      shield ~memo_size wa.sk 2 wa.vk (Format.sprintf "0x%s") anti_replay
    in
    let parameters = parameters_of_list list_transac in
    (* a does a list of shield transaction *)
    let* b2, _state =
      transac_and_sync ~token_kind ~memo_size b1 parameters total src0 dst baker
    in
    (* we shield again on another block, forging with the empty state *)
    let list_transac, total' =
      shield ~memo_size wa.sk 2 wa.vk (Format.sprintf "0x%s") anti_replay
    in
    let parameters = parameters_of_list list_transac in
    (* a does a list of shield transaction *)
    let* b3, state =
      transac_and_sync
        ~token_kind
        ~memo_size
        b2
        parameters
        total'
        src0
        dst
        baker
    in
    let recipient =
      match (contract_recipient, token_kind) with
      | true, (FA_1_2 {contract; _} | FA2 {contract; _}) ->
          Alpha_context.Contract.Originated contract
      | _ -> src1
    in
    let* balance_before_shield = get_balance ~token_kind recipient b3 in
    let wb = wallet_gen () in
    let list_addr = gen_addr 2 wb.vk in
    (* Take the first two inputs *)
    let list_forge_input =
      List.map
        (fun pos_int ->
          let pos = Int64.of_int pos_int in
          let forge_input =
            snd
              (Tezos_sapling.Forge.Input.get state pos wa.vk
              |> WithExceptions.Option.get ~loc:__LOC__)
          in
          forge_input)
        (0 -- 4)
    in
    let list_forge_output =
      List.map
        (fun addr -> Tezos_sapling.Forge.make_output addr 1L (Bytes.create 8))
        list_addr
    in
    let* incr = Incremental.begin_construction b3 in
    let alpha_ctxt = Incremental.alpha_ctxt incr in
    let pack_recipient ?(entrypoint = Entrypoint.default) recipient =
      match token_kind with
      | Mutez ->
          let pkh = Context.Contract.pkh recipient in
          (* FIXME-PA *)
          let pkh = Implicit_account_repr.Forbidden.to_pkh pkh in
          Script_ir_translator.pack_data
            alpha_ctxt
            Script_typed_ir.key_hash_t
            pkh
      | FA_1_2 _ | FA2 _ ->
          Script_ir_translator.pack_data
            alpha_ctxt
            Script_typed_ir.address_t
            Script_typed_ir.{destination = Contract recipient; entrypoint}
    in
    let*@ bound_data, _alpha_ctxt = pack_recipient recipient in
    let*@ changed_bound_data, _alpha_ctxt = pack_recipient src0 in
    let original_transac =
      Tezos_sapling.Forge.forge_transaction
        ~number_dummy_inputs:0
        ~number_dummy_outputs:0
        list_forge_input
        list_forge_output
        wa.sk
        anti_replay
        ~bound_data:(Bytes.to_string bound_data)
        state
    in
    (* Both recipients are valid. Changing the signed recipient must fail
       before this otherwise valid withdrawal consumes its inputs. *)
    let changed_transac =
      Tezos_sapling.Core.Validator.UTXO.
        {original_transac with bound_data = Bytes.to_string changed_bound_data}
    in
    let changed_parameters =
      let string =
        Format.sprintf
          "{0x%s}"
          (to_hex
             changed_transac
             Tezos_sapling.Core.Client.UTXO.transaction_encoding)
      in
      Alpha_context.Script.(lazy_expr (Expr.from_string string))
    in
    let* incr = Incremental.begin_construction b3 in
    let fee = Tez_helpers.of_int 10 in
    let* operation =
      Op.transaction
        ~gas_limit:Max
        ~fee
        (B b3)
        src0
        (Alpha_context.Contract.Originated dst)
        Tez.zero
        ~parameters:changed_parameters
    in
    let* (_incr : Incremental.t) =
      Incremental.add_operation
        ~expect_apply_failure:
          (expect_pool_reject ~pool:dst ~is_payload:(function
            | Micheline.Prim (_, Michelson_v1_primitives.D_Unit, [], _) -> true
            | _ -> false))
        incr
        operation
    in
    (* A named entrypoint is a distinct FA ledger key which its owning
       contract cannot normally use as SENDER. Reject it before payout. *)
    let* () =
      match token_kind with
      | Mutez -> return_unit
      | FA_1_2 {contract; _} | FA2 {contract; _} ->
          let entrypoint = Entrypoint.of_string_strict_exn "receive" in
          let recipient = Alpha_context.Contract.Originated contract in
          let*@ named_bound_data, _alpha_ctxt =
            pack_recipient ~entrypoint recipient
          in
          let named_transac =
            Tezos_sapling.Forge.forge_transaction
              ~number_dummy_inputs:0
              ~number_dummy_outputs:0
              list_forge_input
              list_forge_output
              wa.sk
              anti_replay
              ~bound_data:(Bytes.to_string named_bound_data)
              state
          in
          let named_parameters =
            let string =
              Format.sprintf
                "{0x%s}"
                (to_hex
                   named_transac
                   Tezos_sapling.Core.Client.UTXO.transaction_encoding)
            in
            Alpha_context.Script.(lazy_expr (Expr.from_string string))
          in
          let* operation =
            Op.transaction
              ~gas_limit:Max
              ~fee
              (B b3)
              src0
              (Alpha_context.Contract.Originated dst)
              Tez.zero
              ~parameters:named_parameters
          in
          let* incr = Incremental.begin_construction b3 in
          let* (_incr : Incremental.t) =
            Incremental.add_operation
              ~expect_apply_failure:
                (expect_pool_reject ~pool:dst ~is_payload:(function
                  | Micheline.String (_, message) ->
                      String.equal message "FA_NON_DEFAULT_RECIPIENT"
                  | _ -> false))
              incr
              operation
          in
          return_unit
    in
    let hex_transac =
      to_hex
        original_transac
        Tezos_sapling.Core.Client.UTXO.transaction_encoding
    in
    let string = Format.sprintf "{0x%s}" hex_transac in
    let parameters =
      Alpha_context.Script.(lazy_expr (Expr.from_string string))
    in
    (* For FA pools, include a shielding transaction after the withdrawal in
       the requested batch. Actual token calls must nevertheless deposit first.
       This is an ordering regression, not a deposit-dependent liquidity test:
       all spendable notes already have backing, and Sapling roots created in
       this call are not yet persisted for a later transaction to spend. *)
    let* b4, state =
      match token_kind with
      | Mutez ->
          transac_and_sync ~token_kind ~memo_size b3 parameters 0 src0 dst baker
      | FA_1_2 {contract; _} | FA2 {contract; _} ->
          let shielding = hex_shield ~memo_size wa anti_replay in
          let mixed_parameters =
            parameters_of_list ["0x" ^ hex_transac; shielding]
          in
          let* reserve_before =
            get_balance ~token_kind (Contract.Originated dst) b3
          in
          (* Fund and authorize the deposit through the normal fixture APIs;
             the empty pool call leaves its Sapling state unchanged. *)
          let* prepared, _state =
            transac_and_sync
              ~token_kind
              ~memo_size
              b3
              (parameters_of_list [])
              15
              src0
              dst
              baker
          in
          let* prepared =
            match token_kind with
            | FA_1_2 _ ->
                let approve block amount =
                  let parameters =
                    Alpha_context.Script.(
                      lazy_expr
                        (Expr.from_string
                           (Format.asprintf
                              "Pair \"%a\" %d"
                              Contract_hash.pp
                              dst
                              amount)))
                  in
                  let* operation =
                    Op.transaction
                      ~gas_limit:Max
                      ~fee
                      (B block)
                      src0
                      (Contract.Originated contract)
                      Tez.zero
                      ~parameters
                      ~entrypoint:(Entrypoint.of_string_strict_exn "approve")
                  in
                  next_block block operation
                in
                let snapshot block =
                  let* diff =
                    Plugin.Alpha_services.Contract.single_sapling_get_diff
                      Block.rpc_ctxt
                      block
                      dst
                      ~offset_commitment:0L
                      ~offset_nullifier:0L
                      ()
                  in
                  let* storage =
                    Plugin.Alpha_services.Contract.storage
                      Block.rpc_ctxt
                      block
                      dst
                  in
                  let+ balances =
                    List.map_es
                      (fun owner -> get_balance ~token_kind owner block)
                      [src0; Contract.Originated dst; recipient]
                  in
                  Data_encoding.Binary.to_string_exn
                    Data_encoding.(
                      tup3
                        (tup2 Sapling.root_encoding Sapling.diff_encoding)
                        Script.expr_encoding
                        (list z))
                    (diff, storage, balances)
                in
                let* revoked = approve prepared 0 in
                let* before = snapshot revoked in
                let* operation =
                  Op.transaction
                    ~gas_limit:Max
                    ~fee
                    (B revoked)
                    src0
                    (Contract.Originated dst)
                    Tez.zero
                    ~parameters:mixed_parameters
                in
                let* incr = Incremental.begin_construction revoked in
                let* incr, _metadata =
                  Incremental.add_operation_with_metadata
                    ~expect_apply_failure:
                      (expect_pool_reject ~pool:contract ~is_payload:(function
                        | Micheline.String (_, message) ->
                            String.equal message "NotEnoughAllowance"
                        | _ -> false))
                    incr
                    operation
                in
                (* This failure is included in a finalized block. Manager
                   counters and tez fees may change; Sapling, pool storage and
                   the payer/pool/recipient token balances must roll back. *)
                let* failed_block = Incremental.finalize_block incr in
                let* after = snapshot failed_block in
                let* () = Assert.equal_string ~loc:__LOC__ before after in
                (* The exact same mixed proofs must now succeed, establishing
                   that failure did not consume a nullifier or add an output. *)
                approve failed_block 15
            | FA2 _ -> return prepared
            | Mutez -> assert false
          in
          let* operation =
            Op.transaction
              ~gas_limit:Max
              ~fee
              (B prepared)
              src0
              (Contract.Originated dst)
              Tez.zero
              ~parameters:mixed_parameters
          in
          let* incr = Incremental.begin_construction prepared in
          let* incr, metadata =
            Incremental.add_operation_with_metadata incr operation
          in
          let transfer_parameters =
            pool_transfer_parameters ~pool:dst ~token:contract metadata
          in
          let* decoded =
            List.map_es
              (fun parameters ->
                let*?@ expression = Script_repr.force_decode parameters in
                return (Micheline.root expression))
              transfer_parameters
          in
          let*@ packed_source, _ = pack_recipient src0 in
          let*@ packed_pool, _ = pack_recipient (Contract.Originated dst) in
          let address_matches address packed = function
            | Micheline.String (_, value) ->
                String.equal value (Format.asprintf "%a" Contract.pp address)
            | Micheline.Bytes (_, value) ->
                Bytes.equal value (Bytes.sub packed 6 (Bytes.length packed - 6))
            | _ -> false
          in
          let quantity = Z.of_int (total - 2) in
          let fa12_transfer from_ packed_from to_ packed_to amount node =
            match comb_pair_elements node with
            | [from_node; to_node; Micheline.Int (_, value)] ->
                address_matches from_ packed_from from_node
                && address_matches to_ packed_to to_node
                && Z.equal value amount
            | _ -> false
          in
          let fa2_transfer from_ packed_from to_ packed_to amount node =
            match comb_pair_elements node with
            | [from_node; Micheline.Seq (_, [transaction])] -> (
                address_matches from_ packed_from from_node
                &&
                match comb_pair_elements transaction with
                | [
                 to_node; Micheline.Int (_, token_id); Micheline.Int (_, value);
                ] ->
                    address_matches to_ packed_to to_node
                    && Z.equal token_id Z.zero && Z.equal value amount
                | _ -> false)
            | _ -> false
          in
          let* () =
            let pool = Contract.Originated dst in
            let deposit = Z.of_int 15 in
            match (token_kind, decoded) with
            | FA_1_2 _, [incoming; outgoing]
              when fa12_transfer
                     src0
                     packed_source
                     pool
                     packed_pool
                     deposit
                     incoming
                   && fa12_transfer
                        pool
                        packed_pool
                        recipient
                        bound_data
                        quantity
                        outgoing ->
                return_unit
            | FA2 _, [Micheline.Seq (_, [incoming; outgoing])]
              when fa2_transfer
                     src0
                     packed_source
                     pool
                     packed_pool
                     deposit
                     incoming
                   && fa2_transfer
                        pool
                        packed_pool
                        recipient
                        bound_data
                        quantity
                        outgoing ->
                return_unit
            | _ ->
                failwith
                  "Mixed FA batch did not execute deposits before withdrawals"
          in
          let* block = Incremental.finalize_block incr in
          let* reserve_after =
            get_balance ~token_kind (Contract.Originated dst) block
          in
          let* () =
            Assert.equal_z
              ~loc:__LOC__
              reserve_after
              Z.(sub (add reserve_before (of_int 15)) quantity)
          in
          let+ diff =
            Plugin.Alpha_services.Contract.single_sapling_get_diff
              Block.rpc_ctxt
              block
              dst
              ~offset_commitment:0L
              ~offset_nullifier:0L
              ()
          in
          (block, client_state_of_diff ~memo_size diff)
    in
    let* balance_after_shield = get_balance ~token_kind recipient b4 in
    let diff_due_to_shield = Z.sub balance_after_shield balance_before_shield in
    (* The balance after shield is obtained from the balance before shield by
       the shield specific update. *)
    (* The inputs total [total] mutez and 2 of those are transfered in shielded tez *)
    let* () =
      Assert.equal_z ~loc:__LOC__ diff_due_to_shield (Z.of_int (total - 2))
    in
    let list_forge_input =
      List.map
        (fun i ->
          let pos = Int64.of_int (i + 5 + 5) in
          let forge_input =
            snd
              (Tezos_sapling.Forge.Input.get state pos wb.vk
              |> WithExceptions.Option.get ~loc:__LOC__)
          in
          forge_input)
        (0 -- 1)
    in
    let addr_a =
      snd
      @@ Tezos_sapling.Core.Client.Viewing_key.new_address
           wa.vk
           Tezos_sapling.Core.Client.Viewing_key.default_index
    in
    let output = Tezos_sapling.Forge.make_output addr_a 2L (Bytes.create 8) in
    let hex_transac =
      to_hex
        (Tezos_sapling.Forge.forge_transaction
           ~number_dummy_inputs:1
           ~number_dummy_outputs:1
           list_forge_input
           [output]
           wb.sk
           anti_replay
           ~bound_data:""
           state)
        Tezos_sapling.Core.Client.UTXO.transaction_encoding
    in
    let string = Format.sprintf "{0x%s}" hex_transac in
    let parameters =
      Alpha_context.Script.(lazy_expr (Expr.from_string string))
    in
    (* b transfers to a with dummy inputs and outputs *)
    let* b, _state =
      transac_and_sync ~token_kind ~memo_size b4 parameters 0 src0 dst baker
    in
    (* Here we fail by doing the same transaction again*)
    let* incr = Incremental.begin_construction b in
    let fee = Tez_helpers.of_int 10 in
    let dst = Alpha_context.Contract.Originated dst in
    let* operation =
      Op.transaction ~gas_limit:Max ~fee (B b) src0 dst Tez.zero ~parameters
    in
    let* (_incr : Incremental.t) =
      Incremental.add_operation (* TODO make more precise *)
        ~expect_apply_failure:(fun _ -> return_unit)
        incr
        operation
    in
    return_unit

  let test_shielded_tez () =
    let open Lwt_result_syntax in
    test_shielded_token
      (fun () ->
        let+ genesis, baker, src0, src1 = init () in
        (genesis, baker, src0, src1, Mutez))
      ()

  (* Same but the contract keeps peg with a FA1.2 token instead of
     mutez. *)
  let test_shielded_fa_1_2 ?(contract_recipient = false) () =
    let open Lwt_result_syntax in
    test_shielded_token
      ~contract_recipient
      (fun () ->
        let* genesis, baker, src0, src1 = init () in
        let admin = src1 in
        let+ contract, b0 =
          (* Originate a FA1.2 contract administrated by src1. *)
          Contract_helpers.originate_contract_hash
            (path // "contracts/fa_1_2.tz")
            (Format.asprintf "Pair {} {} \"%a\" 0" Contract.pp admin)
            src0
            genesis
            baker
        in
        (b0, baker, src0, src1, FA_1_2 {contract; admin}))
      ()

  (* Same but the contract keeps peg with a fungible FA2 token. *)
  let test_shielded_fa2 ?(contract_recipient = false) () =
    let open Lwt_result_syntax in
    test_shielded_token
      ~contract_recipient
      (fun () ->
        let* genesis, baker, src0, src1 = init () in
        let admin = src1 in
        let admin_str = Format.asprintf "\"%a\"" Contract.pp admin in
        let+ contract, b0 =
          (* Originate a FA2 contract administrated by src1. *)
          Contract_helpers.originate_contract_hash
            (path // "contracts/fa2_fungible_archetype.tz")
            (Format.asprintf
               "Pair %s %s None False { Elt 0 (Pair 0 { Elt \"\" \
                0x697066733a2f2f516d617635756142437a4d77377871446f55364d444534743473695855484e4737664a68474c746f79774b35694a \
                }) } { Elt %s 123000000000000 } { } { Elt \"\" 0x}"
               admin_str
               admin_str
               admin_str)
            src0
            genesis
            baker
        in
        (b0, baker, src0, src1, FA2 {contract; admin}))
      ()

  (* CLST implements the FA2.1 interface, but its native policy only permits
     implicit-account endpoints. This regression records why that interface
     alone cannot back the KT1 Sapling pool. *)
  let test_clst_native_fa2_rejects_sapling_pool () =
    let open Lwt_result_wrap_syntax in
    let* genesis, baker, src0, src1 = init () in
    let amount = Z.of_int 15 in
    let deposit = Tez.of_mutez_exn 15L in
    let* deposit_operation = Op.clst_deposit (B genesis) src0 deposit in
    let* deposited = Block.bake ~operation:deposit_operation genesis in
    let* alpha_ctxt = Context.get_alpha_ctxt (B deposited) in
    let*@ clst_hash = Contract.get_clst_contract_hash alpha_ctxt in
    let* pool, originated, anti_replay =
      originate_contract_hash
        (path // "contracts/sapling_contract_fa_2.tz")
        (Format.asprintf "Pair { } \"%a\" 0" Contract_hash.pp clst_hash)
        src0
        deposited
        baker
    in
    let token_kind = FA2 {contract = clst_hash; admin = src0} in
    let* add_operator =
      Op.clst_update_operator
        (B originated)
        ~sender:src0
        [(src0, Contract.Originated pool, `Add)]
    in
    let* authorized = Block.bake ~operation:add_operator originated in
    let* source_before = get_balance ~token_kind src0 authorized in
    let* pool_before =
      get_balance ~token_kind (Contract.Originated pool) authorized
    in
    let* recipient_before = get_balance ~token_kind src1 authorized in
    let* () = Assert.equal_z ~loc:__LOC__ source_before amount in
    let* () = Assert.equal_z ~loc:__LOC__ pool_before Z.zero in
    let* () = Assert.equal_z ~loc:__LOC__ recipient_before Z.zero in
    let memo_size = 8 in
    let wallet = wallet_gen () in
    let shielding = hex_shield ~memo_size wallet anti_replay in
    let* shield_operation =
      Op.transaction
        ~gas_limit:Max
        ~fee:(Tez_helpers.of_int 10)
        (B authorized)
        src0
        (Contract.Originated pool)
        Tez.zero
        ~parameters:(parameters_of_list [shielding])
    in
    let snapshot block =
      let* diff =
        Plugin.Alpha_services.Contract.single_sapling_get_diff
          Block.rpc_ctxt
          block
          pool
          ~offset_commitment:0L
          ~offset_nullifier:0L
          ()
      in
      let* storage =
        Plugin.Alpha_services.Contract.storage Block.rpc_ctxt block pool
      in
      let+ balances =
        List.map_es
          (fun owner -> get_balance ~token_kind owner block)
          [src0; Contract.Originated pool; src1]
      in
      Data_encoding.Binary.to_string_exn
        Data_encoding.(
          tup3
            (tup2 Sapling.root_encoding Sapling.diff_encoding)
            Script.expr_encoding
            (list z))
        (diff, storage, balances)
    in
    let* before = snapshot authorized in
    let* incr = Incremental.begin_construction authorized in
    let* incr, _metadata =
      Incremental.add_operation_with_metadata
        ~expect_apply_failure:(fun errors ->
          Assert.expect_error ~loc:__LOC__ errors (function
            | Script_interpreter_errors.Runtime_contract_error _
              :: Script_native.CLST_contract.Non_implicit_contract
                   (Destination.Contract (Originated rejected_pool))
              :: _ ->
                Contract_hash.equal rejected_pool pool
            | _ -> false))
        incr
        shield_operation
    in
    let* failed_block = Incremental.finalize_block incr in
    let* after = snapshot failed_block in
    let* () = Assert.equal_string ~loc:__LOC__ before after in
    let* source_after = get_balance ~token_kind src0 failed_block in
    let* pool_after =
      get_balance ~token_kind (Contract.Originated pool) failed_block
    in
    let* recipient_after = get_balance ~token_kind src1 failed_block in
    let* () = Assert.equal_z ~loc:__LOC__ source_after amount in
    let* () = Assert.equal_z ~loc:__LOC__ pool_after Z.zero in
    Assert.equal_z ~loc:__LOC__ recipient_after Z.zero

  (* Real FA2.1 ticket representation: CLST forbids KT1 ledger holders, but
     permits exported tickets to pass through the reference Sapling pool. *)
  let test_clst_fa21_ticket_adapter_roundtrip () =
    let open Lwt_result_wrap_syntax in
    let* genesis, baker, src, beneficiary = init () in
    let* deposit = Op.clst_deposit (B genesis) src (Tez.of_mutez_exn 30L) in
    let* block = next_block genesis deposit in
    let* alpha_ctxt = Context.get_alpha_ctxt (B block) in
    let*@ issuer = Contract.get_clst_contract_hash alpha_ctxt in
    let token_kind = FA2 {contract = issuer; admin = src} in
    let* pool, block, anti_replay =
      originate_contract_hash
        (path // "contracts/sapling_contract_tickets.tz")
        (Format.asprintf
           "Pair {} None (Pair \"%a\" (Pair 0 None))"
           Contract_hash.pp
           issuer)
        src
        block
        baker
    in
    let wallet = wallet_gen () in
    let memo_size = 8 in
    let shield = hex_shield ~memo_size wallet anti_replay in
    let originate file storage block =
      Contract_helpers.originate_contract_hash
        (path // "contracts" // file)
        storage
        src
        block
        baker
    in
    let ingress_storage id =
      Format.asprintf
        "Pair \"%a\" (Pair \"%a\" (Pair %d None)) %s False"
        Contract_hash.pp
        pool
        Contract_hash.pp
        issuer
        id
        shield
    in
    let* ingress, block =
      originate "sapling_fa21_ingress.tz" (ingress_storage 0) block
    in
    let* wrong_ingress, block =
      originate "sapling_fa21_ingress.tz" (ingress_storage 1) block
    in
    let egress_storage id recipient =
      Format.asprintf
        "Pair \"%a\" (Pair \"%a\" (Pair %d None)) \"%s\""
        Contract_hash.pp
        pool
        Contract_hash.pp
        issuer
        id
        recipient
    in
    let* egress, block =
      originate
        "sapling_fa21_egress.tz"
        (egress_storage 0 (Contract.to_b58check beneficiary))
        block
    in
    let* wrong_egress, block =
      originate
        "sapling_fa21_egress.tz"
        (egress_storage 1 (Contract.to_b58check beneficiary))
        block
    in
    (* The default KT1 address passes the adapter's entrypoint check, but
       CLST import explicitly rejects it as a ledger beneficiary. *)
    let* invalid_policy_egress, block =
      originate
        "sapling_fa21_egress.tz"
        (egress_storage 0 (Contract_hash.to_b58check pool))
        block
    in
    let* named_egress, block =
      originate
        "sapling_fa21_egress.tz"
        (egress_storage 0 (Contract.to_b58check beneficiary ^ "%inaccessible"))
        block
    in
    let forwarder_storage target tez =
      Format.asprintf "Pair \"%a\" %d" Contract_hash.pp target tez
    in
    let* wrong_sender, block =
      originate
        "sapling_fa21_test_forwarder.tz"
        (forwarder_storage ingress 0)
        block
    in
    let* wrong_tez, block =
      originate
        "sapling_fa21_test_forwarder.tz"
        (forwarder_storage ingress 1)
        block
    in
    let* egress_wrong_tez, block =
      originate
        "sapling_fa21_test_forwarder.tz"
        (forwarder_storage egress 1)
        block
    in
    let transaction ?(tez = Tez.zero) ?(entrypoint = Entrypoint.default) block
        destination parameter =
      Op.transaction
        ~gas_limit:Max
        ~fee:(Tez_helpers.of_int 10)
        (B block)
        src
        (Contract.Originated destination)
        tez
        ~entrypoint
        ~parameters:Script.(lazy_expr (Expr.from_string parameter))
    in
    let* fund = transaction ~tez:Tez.one_mutez block wrong_tez "Unit" in
    let* block = next_block block fund in
    let* fund = transaction ~tez:Tez.one_mutez block egress_wrong_tez "Unit" in
    let* block = next_block block fund in
    (* Direct ticket receivers are selected by export_ticket's None mode.
       The test forwarders use a named ticket entrypoint alongside unit funding. *)
    let export ?(receive = false) block destination quantity =
      let destination =
        Contract_hash.to_b58check destination
        ^ if receive then "%receive" else ""
      in
      transaction
        ~entrypoint:(Entrypoint.of_string_strict_exn "export_ticket")
        block
        issuer
        (Format.asprintf
           "{ Pair None { Pair \"%s\" { Pair \"%a\" 0 %Ld } } }"
           destination
           Contract.pp
           src
           quantity)
    in
    let storage block contract =
      Plugin.Alpha_services.Contract.storage Block.rpc_ctxt block contract
    in
    let supply block =
      let* result =
        Plugin.RPC.Scripts.run_script_view
          ~gas:None
          ~other_contracts:None
          ~extra_big_maps:None
          ~contract:issuer
          ~view:"get_total_supply"
          ~input:(Expr.from_string "0")
          ~unlimited_gas:true
          ~now:None
          ~chain_id:Chain_id.zero
          ~level:None
          ~sender:None
          ~payer:None
          ~unparsing_mode:Script_ir_unparser.Readable
          Block.rpc_ctxt
          block
      in
      match Micheline.root result with
      | Micheline.Int (_, n) -> return n
      | _ -> failwith "CLST supply view did not return a natural"
    in
    let contracts =
      [
        pool;
        ingress;
        wrong_ingress;
        egress;
        wrong_egress;
        invalid_policy_egress;
        named_egress;
        wrong_sender;
        wrong_tez;
        egress_wrong_tez;
      ]
    in
    let owners =
      src :: beneficiary
      :: List.map (fun hash -> Contract.Originated hash) contracts
    in
    let snapshot block =
      let* diff =
        Plugin.Alpha_services.Contract.single_sapling_get_diff
          Block.rpc_ctxt
          block
          pool
          ~offset_commitment:0L
          ~offset_nullifier:0L
          ()
      in
      let* storages = List.map_es (storage block) contracts in
      let* balances =
        List.map_es (fun owner -> get_balance ~token_kind owner block) owners
      in
      let* tickets =
        List.map_es
          (Plugin.Contract_services.stez_ticket_balance Block.rpc_ctxt block)
          owners
      in
      let* supply = supply block in
      let* tez =
        List.map_es
          (fun hash ->
            let+ balance =
              Context.Contract.balance (B block) (Contract.Originated hash)
            in
            Tez.to_mutez balance)
          contracts
      in
      return
        (Data_encoding.Binary.to_string_exn
           Data_encoding.(
             tup6
               (tup2 Sapling.root_encoding Sapling.diff_encoding)
               (list Script.expr_encoding)
               (list z)
               (list z)
               z
               (list int64))
           (diff, storages, balances, tickets, supply, tez))
    in
    let marker adapter message errors =
      expect_pool_reject
        ~pool:adapter
        ~is_payload:(function
          | Micheline.String (_, actual) -> String.equal actual message
          | _ -> false)
        errors
    in
    let failure block operation expected =
      let* before = snapshot block in
      let* incr = Incremental.begin_construction block in
      let* incr, _metadata =
        Incremental.add_operation_with_metadata
          ~expect_apply_failure:expected
          incr
          operation
      in
      let* block = Incremental.finalize_block incr in
      let* after = snapshot block in
      let* () = Assert.equal_string ~loc:__LOC__ before after in
      return block
    in
    let ingress_state block =
      let* value = storage block ingress in
      match comb_pair_elements (Micheline.root value) with
      | [pool; asset; proof; Micheline.Prim (_, flag, [], _)] ->
          let config =
            Micheline.strip_locations (Micheline.Seq (0, [pool; asset; proof]))
          in
          let used =
            match flag with
            | Michelson_v1_primitives.D_True -> true
            | Michelson_v1_primitives.D_False -> false
            | _ -> assert false
          in
          return
            ( Data_encoding.Binary.to_string_exn Script.expr_encoding config,
              used )
      | _ -> failwith "Unexpected one-shot ingress storage"
    in
    let* original_ingress, used = ingress_state block in
    let* () =
      if used then failwith "Ingress was already used" else return_unit
    in
    let* original_supply = supply block in
    let* () = Assert.equal_z ~loc:__LOC__ original_supply (Z.of_int 30) in
    let* operation = export ~receive:true block wrong_sender 1L in
    let* block =
      failure block operation (marker ingress "FA21_INGRESS_WRONG_SENDER")
    in
    let* operation = export ~receive:true block wrong_tez 1L in
    let* block =
      failure block operation (marker ingress "FA21_INGRESS_NONZERO_TEZ")
    in
    let* operation = export block wrong_ingress 1L in
    let* block =
      failure block operation (marker wrong_ingress "FA21_INGRESS_WRONG_ASSET")
    in
    let* operation = export block egress 1L in
    let* block =
      failure block operation (marker egress "FA21_EGRESS_WRONG_SENDER")
    in
    let* operation = export ~receive:true block egress_wrong_tez 1L in
    let* block =
      failure block operation (marker egress "FA21_EGRESS_NONZERO_TEZ")
    in
    (* Real export reaches the pool but cannot pay the stored 15-unit proof.
       Finalize that failed operation and retry the IDENTICAL stored proof
       with sufficient real tickets; the one-shot flag must have rolled back. *)
    let* operation = export block ingress 1L in
    let* block =
      failure
        block
        operation
        (expect_pool_reject ~pool ~is_payload:(function
          | Micheline.Prim (_, Michelson_v1_primitives.D_Unit, [], _) -> true
          | _ -> false))
    in
    let* config, used = ingress_state block in
    let* () = Assert.equal_string ~loc:__LOC__ original_ingress config in
    let* () =
      if used then failwith "Failed forwarding consumed ingress"
      else return_unit
    in
    let* operation = export block ingress 15L in
    let* block = next_block block operation in
    let* config, used = ingress_state block in
    let* () = Assert.equal_string ~loc:__LOC__ original_ingress config in
    let* () =
      if used then return_unit
      else failwith "Successful ingress was not consumed"
    in
    let* owner_balance = get_balance ~token_kind src block in
    let* pool_tickets =
      Plugin.Contract_services.stez_ticket_balance
        Block.rpc_ctxt
        block
        (Contract.Originated pool)
    in
    let* () = Assert.equal_z ~loc:__LOC__ owner_balance (Z.of_int 15) in
    let* () = Assert.equal_z ~loc:__LOC__ pool_tickets (Z.of_int 15) in
    let* operation = export block ingress 15L in
    let* block = failure block operation (marker ingress "FA21_INGRESS_USED") in
    let* diff =
      Plugin.Alpha_services.Contract.single_sapling_get_diff
        Block.rpc_ctxt
        block
        pool
        ~offset_commitment:0L
        ~offset_nullifier:0L
        ()
    in
    let state = client_state_of_diff ~memo_size diff in
    let input =
      snd
        (Tezos_sapling.Forge.Input.get state 0L wallet.vk
        |> WithExceptions.Option.get ~loc:__LOC__)
    in
    let withdrawal block receiver =
      let* incr = Incremental.begin_construction block in
      let*@ bound_data, _ =
        Script_ir_translator.pack_data
          (Incremental.alpha_ctxt incr)
          Script_typed_ir.address_t
          Script_typed_ir.
            {
              destination = Contract (Contract.Originated receiver);
              entrypoint = Entrypoint.default;
            }
      in
      let proof =
        Tezos_sapling.Forge.forge_transaction
          ~number_dummy_inputs:0
          ~number_dummy_outputs:0
          [input]
          []
          wallet.sk
          anti_replay
          ~bound_data:(Bytes.to_string bound_data)
          state
      in
      transaction
        block
        pool
        (Format.asprintf
           "Pair None { 0x%s }"
           (to_hex proof Tezos_sapling.Core.Client.UTXO.transaction_encoding))
    in
    let* operation = withdrawal block wrong_egress in
    let* block =
      failure block operation (marker wrong_egress "FA21_EGRESS_WRONG_ASSET")
    in
    let* operation = withdrawal block named_egress in
    let* block =
      failure
        block
        operation
        (marker named_egress "FA21_EGRESS_NON_DEFAULT_BENEFICIARY")
    in
    let* operation = withdrawal block invalid_policy_egress in
    let* block =
      failure block operation (fun errors ->
          Assert.expect_error ~loc:__LOC__ errors (fun errors ->
              List.exists
                (function
                  | Script_interpreter_errors.Runtime_contract_error hash ->
                      Contract_hash.equal hash issuer
                  | _ -> false)
                errors
              && List.exists
                   (function
                     | Script_native.CLST_contract.Non_implicit_contract
                         (Destination.Contract (Originated hash)) ->
                         Contract_hash.equal hash pool
                     | _ -> false)
                   errors))
    in
    (* A permanently invalid immutable route needs a newly signed recipient.
       This positive control spends the same still-unspent note through the
       correctly configured immutable receiver; it does not retarget a proof. *)
    let* egress_before = storage block egress in
    let* operation = withdrawal block egress in
    let* block = next_block block operation in
    let* egress_after = storage block egress in
    let* () =
      Assert.equal_string
        ~loc:__LOC__
        (Data_encoding.Binary.to_string_exn Script.expr_encoding egress_before)
        (Data_encoding.Binary.to_string_exn Script.expr_encoding egress_after)
    in
    let* balances =
      List.map_es
        (fun owner -> get_balance ~token_kind owner block)
        [src; beneficiary]
    in
    let* () =
      match balances with
      | [owner; recipient] ->
          let* () = Assert.equal_z ~loc:__LOC__ owner (Z.of_int 15) in
          Assert.equal_z ~loc:__LOC__ recipient (Z.of_int 15)
      | _ -> assert false
    in
    let* tickets =
      List.map_es
        (Plugin.Contract_services.stez_ticket_balance Block.rpc_ctxt block)
        owners
    in
    let* () =
      List.iter_es
        (fun balance -> Assert.equal_z ~loc:__LOC__ balance Z.zero)
        tickets
    in
    let* final_supply = supply block in
    let* () = Assert.equal_z ~loc:__LOC__ original_supply final_supply in
    let* pool_storage = storage block pool in
    match Micheline.root pool_storage with
    | Micheline.Prim
        ( _,
          Michelson_v1_primitives.D_Pair,
          [
            _;
            Micheline.Prim (_, Michelson_v1_primitives.D_None, [], _);
            Micheline.String (_, ticketer);
            Micheline.Int (_, token_id);
            Micheline.Prim (_, Michelson_v1_primitives.D_None, [], _);
          ],
          _ )
      when String.equal ticketer (Contract_hash.to_b58check issuer)
           && Z.equal token_id Z.zero ->
        return_unit
    | _ ->
        failwith
          "FA2.1 ticket roundtrip did not empty the pool and retain its \
           identity"

  (* A ticket pool keeps its configured asset identity when emptied. *)
  let test_shielded_tickets () =
    let open Lwt_result_wrap_syntax in
    let* genesis, baker, src, _ = init () in
    let* minter, block =
      Contract_helpers.originate_contract_hash
        (path // "contracts/sapling_ticket_minter.tz")
        "Unit"
        src
        genesis
        baker
    in
    let* other_minter, block =
      Contract_helpers.originate_contract_hash
        (path // "contracts/sapling_ticket_minter.tz")
        "Unit"
        src
        block
        baker
    in
    let* receiver, block =
      Contract_helpers.originate_contract_hash
        (path // "contracts/sapling_ticket_receiver.tz")
        "None"
        src
        block
        baker
    in
    let* pool, block, anti_replay =
      originate_contract_hash
        (path // "contracts/sapling_contract_tickets.tz")
        (Format.asprintf
           "Pair {} None (Pair \"%a\" (Pair 0 None))"
           Contract_hash.pp
           minter)
        src
        block
        baker
    in
    let memo_size = 8 in
    let wallet = wallet_gen () in
    let shield = hex_shield ~memo_size wallet anti_replay in
    let mint_parameters =
      Alpha_context.Script.(
        lazy_expr
          (Expr.from_string
             (Format.asprintf
                "Pair \"%a\" { %s } 15"
                Contract_hash.pp
                pool
                shield)))
    in
    let transaction block destination parameters =
      Op.transaction
        ~gas_limit:Max
        ~fee:(Tez_helpers.of_int 10)
        (B block)
        src
        (Alpha_context.Contract.Originated destination)
        Tez.zero
        ~parameters
    in
    let* operation = transaction block minter mint_parameters in
    let* block = next_block block operation in
    let* diff =
      Plugin.Alpha_services.Contract.single_sapling_get_diff
        Block.rpc_ctxt
        block
        pool
        ~offset_commitment:0L
        ~offset_nullifier:0L
        ()
    in
    let state = client_state_of_diff ~memo_size diff in
    let input =
      snd
        (Tezos_sapling.Forge.Input.get state 0L wallet.vk
        |> WithExceptions.Option.get ~loc:__LOC__)
    in
    let* incr = Incremental.begin_construction block in
    let alpha_ctxt = Incremental.alpha_ctxt incr in
    let*@ bound_data, _alpha_ctxt =
      Script_ir_translator.pack_data
        alpha_ctxt
        Script_typed_ir.address_t
        Script_typed_ir.
          {
            destination = Contract (Alpha_context.Contract.Originated receiver);
            entrypoint = Entrypoint.of_string_strict_exn "receive";
          }
    in
    let withdrawal =
      Tezos_sapling.Forge.forge_transaction
        ~number_dummy_inputs:0
        ~number_dummy_outputs:0
        [input]
        []
        wallet.sk
        anti_replay
        ~bound_data:(Bytes.to_string bound_data)
        state
    in
    let withdrawal_hex =
      to_hex withdrawal Tezos_sapling.Core.Client.UTXO.transaction_encoding
    in
    let withdrawal_parameters =
      Alpha_context.Script.(
        lazy_expr
          (Expr.from_string
             (Format.asprintf "Pair None { 0x%s }" withdrawal_hex)))
    in
    let* operation = transaction block pool withdrawal_parameters in
    let* block = next_block block operation in
    let* receiver_storage =
      Plugin.Alpha_services.Contract.storage Block.rpc_ctxt block receiver
    in
    let expected_ticketer = Format.asprintf "%a" Contract_hash.pp minter in
    let is_expected_ticket = function
      | Micheline.Prim
          ( _,
            Michelson_v1_primitives.D_Pair,
            [
              Micheline.String (_, ticketer);
              Micheline.Prim
                ( _,
                  Michelson_v1_primitives.D_Pair,
                  [
                    Micheline.Int (_, token_id);
                    Micheline.Prim (_, Michelson_v1_primitives.D_None, [], _);
                  ],
                  _ );
              Micheline.Int (_, amount);
            ],
            _ ) ->
          String.equal ticketer expected_ticketer
          && Z.equal token_id Z.zero
          && Z.equal amount (Z.of_int 15)
      | _ -> false
    in
    let* () =
      match Micheline.root receiver_storage with
      | Micheline.Prim (_, Michelson_v1_primitives.D_Some, [ticket], _)
        when is_expected_ticket ticket ->
          return_unit
      | _ -> failwith "Ticket recipient did not receive the expected ticket"
    in
    let* pool_storage =
      Plugin.Alpha_services.Contract.storage Block.rpc_ctxt block pool
    in
    let* () =
      match Micheline.root pool_storage with
      | Micheline.Prim
          ( _,
            Michelson_v1_primitives.D_Pair,
            [
              _;
              Micheline.Prim (_, Michelson_v1_primitives.D_None, [], _);
              Micheline.String (_, ticketer);
              Micheline.Int (_, token_id);
              Micheline.Prim (_, Michelson_v1_primitives.D_None, [], _);
            ],
            _ )
        when String.equal ticketer expected_ticketer && Z.equal token_id Z.zero
        ->
          return_unit
      | _ -> failwith "Empty ticket pool did not retain its configured identity"
    in
    (* The old pool is empty, but a different ticketer must still fail. *)
    let* operation = transaction block other_minter mint_parameters in
    let* incr = Incremental.begin_construction block in
    let* (_incr : Incremental.t) =
      Incremental.add_operation
        ~expect_apply_failure:(fun _ -> return_unit)
        incr
        operation
    in
    (* This no-input shield may be replayed because the minter pays another
       ticket. A spent withdrawal, in contrast, consumes a nullifier. *)
    let* operation = transaction block minter mint_parameters in
    let* block = next_block block operation in
    let* pool_storage =
      Plugin.Alpha_services.Contract.storage Block.rpc_ctxt block pool
    in
    match Micheline.root pool_storage with
    | Micheline.Prim
        ( _,
          Michelson_v1_primitives.D_Pair,
          [
            _;
            Micheline.Prim (_, Michelson_v1_primitives.D_Some, [ticket], _);
            Micheline.String (_, ticketer);
            Micheline.Int (_, token_id);
            Micheline.Prim (_, Michelson_v1_primitives.D_None, [], _);
          ],
          _ )
      when is_expected_ticket ticket
           && String.equal ticketer expected_ticketer
           && Z.equal token_id Z.zero ->
        return_unit
    | _ -> failwith "Ticket pool did not retain the redeposited asset"

  let test_push_sapling_state_should_be_forbidden () =
    let open Lwt_result_syntax in
    let* block, baker, src, _ =
      init ()
      (* Originating a contract to get a sapling_state with ID 0, used in the next contract *)
    in
    let* _, _, _ =
      originate_contract_hash
        (path // "contracts/sapling_contract.tz")
        "{ }"
        src
        block
        baker
    in
    (* Originating the next contract should fail *)
    let*! result =
      originate_contract_hash
        (path // "contracts/sapling_push_sapling_state.tz")
        "{ }"
        src
        block
        baker
    in
    match result with
    | Error
        [
          Environment.Ecoproto_error (Script_tc_errors.Ill_typed_contract _);
          Environment.Ecoproto_error
            (Script_tc_errors.Unexpected_lazy_storage _);
        ] ->
        return_unit
    | _ -> assert false

  let test_use_state_from_other_contract_and_transact () =
    let open Lwt_result_syntax in
    (*
     Attempt to use a sapling state of a contract A in a contract B
     *)
    let* block, baker, src, _ = init () (* Originating the contracts *) in
    let memo_size = 8 in
    (* let* _shielded_pool_contract_address, block, _anti_replay_shielded_pool =
       originate_contract "contracts/sapling_contract.tz" "{ }" src block baker in
    *)
    let* existing_state_contract_address, block, anti_replay_2 =
      originate_contract_hash
        (path // "contracts/sapling_use_existing_state.tz")
        "{ }"
        src
        block
        baker
    in
    (* we create one shielding transaction and transform it in Micheline to use
       it as a parameter
    *)
    let wa = wallet_gen () in
    let transactions, _total =
      shield
        ~memo_size
        wa.sk
        1
        wa.vk
        (Format.sprintf "(Pair 0x%s 0)")
        anti_replay_2
    in
    let transaction =
      WithExceptions.Option.get ~loc:__LOC__ @@ List.hd transactions
    in
    let parameters =
      Alpha_context.Script.(lazy_expr (Expr.from_string transaction))
    in
    let*! result =
      transac_and_sync
        ~token_kind:Mutez
        ~memo_size
        block
        parameters
        0
        src
        existing_state_contract_address
        baker
    in
    match result with
    | Ok _ -> Alcotest.failf "Unexpected operations success"
    | Error errs ->
        assert (
          List.exists
            (function
              | Environment.Ecoproto_error
                  (Tezos_protocol_alpha.Protocol.Script_tc_errors
                   .Unexpected_forged_value
                     _) ->
                  true
              | _ -> false)
            errs) ;
        return_unit

  (* In this test we do two transactions in one block and same two in two block.
     We check that the sate is the same expect for roots.
     The second transaction is possible only if the first one is done. *)
  let test_transac_and_block () =
    let open Lwt_result_wrap_syntax in
    let* b, baker, src, _ = init () in
    let memo_size = 8 in
    let* dst, block_start, anti_replay =
      originate_contract_hash
        (path // "contracts/sapling_contract.tz")
        "{ }"
        src
        b
        baker
    in
    let {sk; vk} = wallet_gen () in
    let hex_transac_1 = hex_shield ~memo_size {sk; vk} anti_replay in
    let string_1 = Format.sprintf "{%s}" hex_transac_1 in
    let parameters_1 =
      Alpha_context.Script.(lazy_expr (Expr.from_string string_1))
    in
    let* block_1, state =
      transac_and_sync
        ~token_kind:Mutez
        ~memo_size
        block_start
        parameters_1
        15
        src
        dst
        baker
    in
    let intermediary_root = Tezos_sapling.Storage.get_root state in
    let addr =
      snd
      @@ Tezos_sapling.Core.Wallet.Viewing_key.(new_address vk default_index)
    in
    let output = Tezos_sapling.Forge.make_output addr 15L (Bytes.create 8) in
    let hex_transac_2 =
      "0x"
      ^ to_hex
          (Tezos_sapling.Forge.forge_transaction
             [
               snd
                 (Tezos_sapling.Forge.Input.get state 0L vk
                 |> WithExceptions.Option.get ~loc:__LOC__);
             ]
             [output]
             sk
             anti_replay
             ~bound_data:""
             state)
          Tezos_sapling.Core.Client.UTXO.transaction_encoding
    in
    let string_2 = Format.sprintf "{%s}" hex_transac_2 in
    let parameters_2 =
      Alpha_context.Script.(lazy_expr (Expr.from_string string_2))
    in
    let* block_1, state_1 =
      transac_and_sync
        ~token_kind:Mutez
        ~memo_size
        block_1
        parameters_2
        0
        src
        dst
        baker
    in
    let final_root = Tezos_sapling.Storage.get_root state_1 in
    let* _root, diff_1 =
      Plugin.Alpha_services.Contract.single_sapling_get_diff
        Block.rpc_ctxt
        block_1
        dst
        ~offset_commitment:0L
        ~offset_nullifier:0L
        ()
    in
    let fee = Tez_helpers.of_int 10 in
    let*? amount_tez = Tez_helpers.(one_mutez *? Int64.of_int 15) in
    let* operation1 =
      Op.transaction
        ~gas_limit:High
        ~fee
        (B block_start)
        src
        (Contract.Originated dst)
        amount_tez
        ~parameters:parameters_1
    in
    let* incr = Incremental.begin_construction block_start in
    (* We need to manually get the counter here *)
    let ctx = Incremental.alpha_ctxt incr in
    let pkh = Context.Contract.pkh src in
    let*@ counter = Alpha_context.Contract.get_counter ctx pkh in
    let* operation2 =
      Op.transaction
        ~gas_limit:High
        ~counter
        ~fee
        (B block_start)
        src
        (Contract.Originated dst)
        Tez.zero
        ~parameters:parameters_2
    in
    let* operation =
      Op.batch_operations
        ~recompute_counters:true
        ~source:src
        (I incr)
        [operation1; operation2]
    in
    let* incr = Incremental.add_operation incr operation in
    let* block_2 = Incremental.finalize_block incr in
    let* _root, diff_2 =
      Plugin.Alpha_services.Contract.single_sapling_get_diff
        Block.rpc_ctxt
        block_2
        dst
        ~offset_commitment:0L
        ~offset_nullifier:0L
        ()
    in
    (* We check that the same transactions have passed *)
    assert (diff_1 = diff_2) ;
    let is_root_in block dst root =
      let* incr = Incremental.begin_construction block in
      let ctx_2 = Incremental.alpha_ctxt incr in
      let* script =
        Plugin.Alpha_services.Contract.script Block.rpc_ctxt block dst
      in
      let ctx_without_gas_2 = Alpha_context.Gas.set_unlimited ctx_2 in
      let*@ Ex_script (Script script), ctxt =
        Script_ir_translator.parse_script
          ctx_without_gas_2
          ~elab_conf:(Script_ir_translator_config.make ~legacy:true ())
          ~allow_forged_tickets_in_storage:true
          ~allow_forged_lazy_storage_id_in_storage:true
          (Script script)
      in
      let*?@ id, _ctx_2 =
        Script_ir_translator.get_single_sapling_state
          ctxt
          script.storage_type
          script.storage
      in
      let single_id = WithExceptions.Option.get ~loc:__LOC__ id in
      let id =
        Lazy_storage_kind.Sapling_state.Id.parse_z
        @@ Alpha_context.Sapling.Id.unparse_to_z single_id
      in
      let*@ raw_ctx =
        Raw_context.prepare
          block.context
          ~level:block.header.shell.level
          ~predecessor_timestamp:block.header.shell.timestamp
          ~timestamp:block.header.shell.timestamp
          ~all_bakers_attest_first_level:None
      in
      let*@ result = Sapling_storage.Roots.mem raw_ctx id root in
      return result
    in
    (* We check that the second state did not store the root in between
         transactions. *)
    let* () = is_root_in block_2 dst intermediary_root |> assert_false in
    (* We check that the second state did store the final root. *)
    let* () = is_root_in block_2 dst final_root |> assert_true in
    (* We check that the first state did store the final root. *)
    let* () = is_root_in block_1 dst final_root |> assert_true in
    (* We check that the first state did store the root in between transactions. *)
    is_root_in block_1 dst intermediary_root |> assert_true

  (* In this test we try a contract which creates an empty sapling state on the
     fly. It then applies a list of transactions, checks they are correct and
     drops the result. We make several shields in the same list (since the state
     is drop). *)
  let test_drop () =
    let open Lwt_result_syntax in
    let* b, baker, src, _ = init () in
    let* dst, b, anti_replay =
      originate_contract_hash
        (path // "contracts/sapling_contract_drop.tz")
        "Unit"
        src
        b
        baker
    in
    let {sk; vk} = wallet_gen () in
    let list_transac, _total =
      shield ~memo_size:8 sk 4 vk (Format.sprintf "0x%s") anti_replay
    in
    let parameters = parameters_of_list list_transac in
    let dst = Contract.Originated dst in
    let* operation =
      Op.transaction
        ~gas_limit:Max
        ~fee:(Tez_helpers.of_int 10)
        (B b)
        src
        dst
        Tez.zero
        ~parameters
    in
    let* (_b : Block.t) = next_block b operation in
    return_unit

  (* We use a contrac with two states. Its parameter is two transactions and a
     bool. The two transactions are tested valid against the two states, but
     only one state according to the bool is updated.
     We do two transactions shielding to different keys in the two states.
     At each transactions both are applied but only state is updated.
     We then check that the first state is updated in the correct way. *)
  let test_double () =
    let open Lwt_result_wrap_syntax in
    let* b, baker, src, _ = init () in
    let memo_size = 8 in
    let* dst, b, anti_replay =
      originate_contract_hash
        (path // "contracts/sapling_contract_double.tz")
        "(Pair { } { })"
        src
        b
        baker
    in
    let wa = wallet_gen () in
    let hex_transac_1 = hex_shield ~memo_size wa anti_replay in
    let wb = wallet_gen () in
    let hex_transac_2 = hex_shield ~memo_size wb anti_replay in
    let str_1 =
      "(Pair True (Pair " ^ hex_transac_1 ^ " " ^ hex_transac_2 ^ "))"
    in
    let str_2 =
      "(Pair False (Pair " ^ hex_transac_2 ^ " " ^ hex_transac_1 ^ "))"
    in
    (* transac 1 is applied to state_1*)
    let parameters_1 =
      Alpha_context.Script.(lazy_expr (Expr.from_string str_1))
    in
    (* tranasc_2 is applied to state_2*)
    let parameters_2 =
      Alpha_context.Script.(lazy_expr (Expr.from_string str_2))
    in
    let fee = Tez_helpers.of_int 10 in
    let cdst = Contract.Originated dst in
    let* operation =
      Op.transaction
        ~gas_limit:Max
        ~fee
        (B b)
        src
        cdst
        Tez.zero
        ~parameters:parameters_1
    in
    let* b = next_block b operation in
    let* operation =
      Op.transaction
        ~gas_limit:Max
        ~fee
        (B b)
        src
        cdst
        Tez.zero
        ~parameters:parameters_2
    in
    let* b = next_block b operation in
    let* incr = Incremental.begin_construction b in
    let ctx = Incremental.alpha_ctxt incr in
    let ctx_without_gas = Alpha_context.Gas.set_unlimited ctx in
    let* storage =
      Plugin.Alpha_services.Contract.storage Block.rpc_ctxt b dst
    in
    let storage_lazy_expr = Alpha_context.Script.lazy_expr storage in
    let*?@ (Ty_ex_c tytype) =
      let memo_size = memo_size_of_int memo_size in
      let open Script_typed_ir in
      let state_ty = sapling_state_t ~memo_size in
      pair_t (-1) state_ty state_ty
    in
    let*@ (state_1, state_2), _ctx =
      Script_ir_translator.parse_storage
        ctx_without_gas
        ~elab_conf:(Script_ir_translator_config.make ~legacy:true ())
        ~allow_forged_tickets:true
        ~allow_forged_lazy_storage_id:true
        tytype
        ~storage:storage_lazy_expr
    in
    (*Only works when diff is empty*)
    let local_state_from_disk disk_state ctx =
      let id =
        Alpha_context.Sapling.(disk_state.id)
        |> WithExceptions.Option.get ~loc:__LOC__
      in
      let+@ diff =
        Alpha_context.Sapling.get_diff
          ctx
          id
          ~offset_commitment:0L
          ~offset_nullifier:0L
          ()
      in
      client_state_of_diff ~memo_size diff
    in
    let* state_1 = local_state_from_disk state_1 ctx in
    let+ state_2 = local_state_from_disk state_2 ctx in
    (* we check that first state contains 15 to addr_1 but not 15 to addr_2*)
    assert (Option.is_some @@ Tezos_sapling.Forge.Input.get state_1 0L wa.vk) ;
    assert (Option.is_some @@ Tezos_sapling.Forge.Input.get state_2 0L wa.vk) ;
    assert (Option.is_none @@ Tezos_sapling.Forge.Input.get state_1 0L wb.vk) ;
    assert (Option.is_none @@ Tezos_sapling.Forge.Input.get state_2 0L wb.vk)

  let test_state_as_arg () =
    let open Lwt_result_syntax in
    let* b, baker, src, _ = init () in
    let* dst, b, anti_replay =
      originate_contract_hash
        (path // "contracts/sapling_contract_state_as_arg.tz")
        "None"
        src
        b
        baker
    in
    let* dst_2, b, anti_replay_2 =
      originate_contract_hash
        (path // "contracts/sapling_contract_send.tz")
        "Unit"
        src
        b
        baker
    in
    let w = wallet_gen () in
    let hex_transac_1 = hex_shield ~memo_size:8 w anti_replay in
    let string = "Left " ^ hex_transac_1 in
    let parameters =
      Alpha_context.Script.(lazy_expr (Expr.from_string string))
    in
    let fee = Tez_helpers.of_int 10 in
    let dst = Contract.Originated dst in
    let* operation =
      Op.transaction ~gas_limit:Max ~fee (B b) src dst Tez.zero ~parameters
    in
    let* b = next_block b operation in
    let contract = "0x" ^ to_hex dst Alpha_context.Contract.encoding in
    let hex_transac_2 = hex_shield ~memo_size:8 w anti_replay_2 in
    let string = "(Pair " ^ contract ^ " " ^ hex_transac_2 ^ ")" in
    let parameters =
      Alpha_context.Script.(lazy_expr (Expr.from_string string))
    in
    let dst_2 = Contract.Originated dst_2 in
    let* operation =
      Op.transaction ~gas_limit:Max ~fee (B b) src dst_2 Tez.zero ~parameters
    in
    let* (_b : Block.t) = next_block b operation in
    return_unit
end

let tests =
  [
    Tztest.tztest
      "commitments_add_uncommitted"
      `Quick
      Raw_context_tests.commitments_add_uncommitted;
    Tztest.tztest "nullifier_double" `Quick Raw_context_tests.nullifier_double;
    Tztest.tztest "nullifier_test" `Quick Raw_context_tests.nullifier_test;
    Tztest.tztest "cm_cipher_test" `Quick Raw_context_tests.cm_cipher_test;
    Tztest.tztest
      "list_insertion_test"
      `Quick
      Raw_context_tests.list_insertion_test;
    Tztest.tztest "root" `Quick Raw_context_tests.root_test;
    Tztest.tztest "get_memo_size" `Quick Raw_context_tests.test_get_memo_size;
    Tztest.tztest "verify_memo" `Quick Alpha_context_tests.test_verify_memo;
    Tztest.tztest "bench_phases" `Slow Alpha_context_tests.test_bench_phases;
    Tztest.tztest
      "bench_phases_legacy"
      `Slow
      Alpha_context_tests.test_bench_phases_legacy;
    Tztest.tztest
      "bench_fold_over_same_token"
      `Slow
      Alpha_context_tests.test_bench_fold_over_same_token;
    Tztest.tztest
      "double_spend_same_input"
      `Quick
      Alpha_context_tests.test_double_spend_same_input;
    Tztest.tztest
      "verifyupdate_one_transaction"
      `Quick
      Alpha_context_tests.test_verifyupdate_one_transaction;
    Tztest.tztest
      "verifyupdate_two_transactions"
      `Quick
      Alpha_context_tests.test_verifyupdate_two_transactions;
    Tztest.tztest
      "fa12_reentrant_deposit_first"
      `Quick
      Interpreter_tests.test_fa12_reentrant_deposit_first;
    Tztest.tztest "shielded_tez" `Quick Interpreter_tests.test_shielded_tez;
    Tztest.tztest "shielded_fa1.2" `Quick (fun () ->
        Interpreter_tests.test_shielded_fa_1_2 ());
    Tztest.tztest "shielded_fa1.2_contract_recipient" `Quick (fun () ->
        Interpreter_tests.test_shielded_fa_1_2 ~contract_recipient:true ());
    Tztest.tztest "test_shielded_fa2" `Quick (fun () ->
        Interpreter_tests.test_shielded_fa2 ());
    Tztest.tztest "shielded_fa2_contract_recipient" `Quick (fun () ->
        Interpreter_tests.test_shielded_fa2 ~contract_recipient:true ());
    Tztest.tztest
      "clst_native_fa2_rejects_sapling_pool"
      `Quick
      Interpreter_tests.test_clst_native_fa2_rejects_sapling_pool;
    Tztest.tztest
      "shielded_tickets"
      `Quick
      Interpreter_tests.test_shielded_tickets;
    Tztest.tztest
      "clst_fa21_ticket_adapter_roundtrip"
      `Quick
      Interpreter_tests.test_clst_fa21_ticket_adapter_roundtrip;
    Tztest.tztest
      "use state from other contract and transact"
      `Quick
      Interpreter_tests.test_use_state_from_other_contract_and_transact;
    Tztest.tztest
      "Instruction PUSH sapling_state 0 should be forbidden"
      `Quick
      Interpreter_tests.test_push_sapling_state_should_be_forbidden;
    Tztest.tztest
      "transac_and_block"
      `Quick
      Interpreter_tests.test_transac_and_block;
    Tztest.tztest "drop" `Quick Interpreter_tests.test_drop;
    Tztest.tztest "double" `Quick Interpreter_tests.test_double;
    Tztest.tztest "state_as_arg" `Quick Interpreter_tests.test_state_as_arg;
  ]

let () =
  Alcotest_lwt.run ~__FILE__ Protocol.name [("sapling", tests)] |> Lwt_main.run
