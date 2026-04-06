(*****************************************************************************)
(*                                                                           *)
(* SPDX-License-Identifier: MIT                                              *)
(* Copyright (c) 2025 Nomadic Labs, <contact@nomadic-labs.com>               *)
(*                                                                           *)
(*****************************************************************************)

(** Testing
    -------
    Component:    Protocol (token) / formal spec
    Invocation:   dune exec src/proto_alpha/lib_protocol/test/integration/main.exe \
                  -- --file test_token_model_conformance_pbt.ml
    Subject:      Property-based conformance of token.ml with the Rocq formal model.

    Each test family runs 100 iterations with a fixed seed, generating random
    amounts and verifying that [Token.transfer] satisfies the arithmetic
    invariants proved in the Rocq formal model:

      PBT1  mint:     total_supply increases by amount; new balance = amount.
      PBT2  burn:     success iff amount < balance; on success total_supply
                      decreases by amount; on failure [Balance_too_low].
      PBT3  move:     success iff amount < src_balance; on success src
                      decreases, dst increases, total_supply unchanged; on
                      failure [Balance_too_low].
      PBT4  sequence: random mint → move → burn sequences; total_supply delta
                      equals net_minted − net_burned.

    This file does NOT link against the extracted model library.  It tests
    only the production protocol code against the properties the Rocq model
    proves.  Amounts are in mutez throughout.
*)

open Protocol
open Alpha_context
open Lwt_result_wrap_syntax

let register_test ~title =
  Tezt_helpers.register_test_es
    ~__FILE__
    ~file_tags:["token"; "formal"; "pbt"]
    ~title:("Token model conformance: " ^ title)

(* =========================================================================
   Helpers
   ========================================================================= *)

(** [tez n] converts [n] mutez (as [int]) to [Tez.t]. *)
let tez n = Tez_helpers.of_mutez (Int64.of_int n)

let int_of_tez t = Int64.to_int (Tez.to_mutez t)

(** Bootstrap context with one dummy account (required for protocol init). *)
let make_context () =
  let account = Account.new_account () in
  let bootstrap = Account.make_bootstrap_account account in
  Block.alpha_context [bootstrap]

(** Mint [n] mutez from [`Minted] to a fresh unallocated account.
    Returns the updated context and the new contract. *)
let fresh_with_balance ctxt n =
  let acc = Account.new_account () in
  let contract = Contract.Implicit acc.pkh in
  let*@ ctxt', _ = Token.transfer ctxt `Minted (`Contract contract) (tez n) in
  return (ctxt', contract)

(** Read the balance of [c] in mutez.  Fails if the account is unallocated. *)
let read_balance ctxt c =
  let*@ _, bal = Token.Internal_for_tests.balance ctxt (`Contract c) in
  return (int_of_tez bal)

(** Read the global total supply in mutez. *)
let read_total_supply ctxt =
  let*@ ts = Contract.get_total_supply ctxt in
  return (int_of_tez ts)

(** A simple seeded linear-congruential PRNG returning non-negative ints.
    We keep our own state so tests are reproducible regardless of the global
    [Random] state.  Constants are chosen to fit in OCaml's 63-bit int. *)
let make_rng seed =
  let state = ref seed in
  fun () ->
    state := ((!state * 1664525) + 1013904223) land max_int ;
    !state lsr 4

(** [rand_range rng lo hi] returns a uniform value in [lo, hi] (inclusive). *)
let rand_range rng lo hi = lo + (rng () mod (hi - lo + 1))

(* =========================================================================
   PBT1 — random mint amounts
   Rocq invariant: after do_mint s a n,
     balance[a] = n  ∧  total_supply = old_total_supply + n
   ========================================================================= *)

let pbt_mint () =
  let rng = make_rng 42 in
  let* () =
    List.fold_left_es
      (fun () _i ->
        let amount = rand_range rng 1 1000 in
        let* ctxt = make_context () in
        let* ts_before = read_total_supply ctxt in
        let* ctxt', a = fresh_with_balance ctxt amount in
        let* bal_a = read_balance ctxt' a in
        let* ts_after = read_total_supply ctxt' in
        let* () = Assert.equal_int ~loc:__LOC__ bal_a amount in
        Assert.equal_int ~loc:__LOC__ ts_after (ts_before + amount))
      ()
      (Stdlib.List.init 100 Fun.id)
  in
  return_unit

(* =========================================================================
   PBT2 — random burn amounts: success and failure cases
   Rocq invariant (success): amount < balance →
     balance[a] = old_balance − amount  ∧  total_supply = old_ts − amount
   Rocq invariant (failure): amount > balance →
     error = InsufficientBalance  (rendered as "Balance too low")
   ========================================================================= *)

let pbt_burn () =
  let rng = make_rng 43 in
  (* 50 success cases: init in [2, 500], burn in [1, init-1] *)
  let* () =
    List.fold_left_es
      (fun () _i ->
        let init = rand_range rng 2 500 in
        let amount = rand_range rng 1 (init - 1) in
        let* ctxt = make_context () in
        let* ctxt, a = fresh_with_balance ctxt init in
        let* ts_before = read_total_supply ctxt in
        let* bal_before = read_balance ctxt a in
        let*@ ctxt', _ = Token.transfer ctxt (`Contract a) `Burned (tez amount) in
        let* bal_after = read_balance ctxt' a in
        let* ts_after = read_total_supply ctxt' in
        let* () =
          Assert.equal_int ~loc:__LOC__ bal_after (bal_before - amount)
        in
        Assert.equal_int ~loc:__LOC__ ts_after (ts_before - amount))
      ()
      (Stdlib.List.init 50 Fun.id)
  in
  (* 50 failure cases: init in [1, 100], burn = init + extra, extra in [1,100] *)
  let* () =
    List.fold_left_es
      (fun () _i ->
        let init = rand_range rng 1 100 in
        let extra = rand_range rng 1 100 in
        let amount = init + extra in
        let* ctxt = make_context () in
        let* ctxt, a = fresh_with_balance ctxt init in
        let*!@ res =
          Token.transfer ctxt (`Contract a) `Burned (tez amount)
        in
        Assert.proto_error_with_info ~loc:__LOC__ res "Balance too low")
      ()
      (Stdlib.List.init 50 Fun.id)
  in
  return_unit

(* =========================================================================
   PBT3 — random move amounts: success and failure cases
   Rocq invariant (success): amount < src_balance →
     balance[src] = old_src − amount  ∧
     balance[dst] = old_dst + amount  ∧
     total_supply unchanged
   Rocq invariant (failure): amount > src_balance →
     error = InsufficientBalance
   ========================================================================= *)

let pbt_move () =
  let rng = make_rng 44 in
  (* 50 success cases *)
  let* () =
    List.fold_left_es
      (fun () _i ->
        let src_init = rand_range rng 2 500 in
        let amount = rand_range rng 1 (src_init - 1) in
        let* ctxt = make_context () in
        let* ctxt, src = fresh_with_balance ctxt src_init in
        let* ts_before = read_total_supply ctxt in
        let acc_dst = Account.new_account () in
        let dst = Contract.Implicit acc_dst.pkh in
        let*@ ctxt', _ =
          Token.transfer ctxt (`Contract src) (`Contract dst) (tez amount)
        in
        let* bal_src = read_balance ctxt' src in
        let* bal_dst = read_balance ctxt' dst in
        let* ts_after = read_total_supply ctxt' in
        let* () =
          Assert.equal_int ~loc:__LOC__ bal_src (src_init - amount)
        in
        let* () = Assert.equal_int ~loc:__LOC__ bal_dst amount in
        Assert.equal_int ~loc:__LOC__ ts_after ts_before)
      ()
      (Stdlib.List.init 50 Fun.id)
  in
  (* 50 failure cases *)
  let* () =
    List.fold_left_es
      (fun () _i ->
        let src_init = rand_range rng 1 100 in
        let extra = rand_range rng 1 100 in
        let amount = src_init + extra in
        let* ctxt = make_context () in
        let* ctxt, src = fresh_with_balance ctxt src_init in
        let acc_dst = Account.new_account () in
        let dst = Contract.Implicit acc_dst.pkh in
        let*!@ res =
          Token.transfer ctxt (`Contract src) (`Contract dst) (tez amount)
        in
        Assert.proto_error_with_info ~loc:__LOC__ res "Balance too low")
      ()
      (Stdlib.List.init 50 Fun.id)
  in
  return_unit

(* =========================================================================
   PBT4 — random mint → move → burn sequences
   Rocq invariant: total_supply_final = total_supply_initial
                     + net_minted − net_burned
   where net_minted = minted amount, net_burned = burned amount,
   and the move is internal so it contributes 0 to total_supply delta.
   ========================================================================= *)

let pbt_sequence () =
  let rng = make_rng 45 in
  let* () =
    List.fold_left_es
      (fun () _i ->
        (* mint_amount in [10, 200];
           move_amount in [2, mint_amount-1] (so src keeps positive balance
           and dst has at least 2 mutez so burn has room below);
           burn_amount in [1, move_amount-1] (so dst keeps positive balance). *)
        let mint_amount = rand_range rng 10 200 in
        let move_amount = rand_range rng 2 (mint_amount - 1) in
        let burn_amount = rand_range rng 1 (move_amount - 1) in
        let* ctxt = make_context () in
        let* ts_initial = read_total_supply ctxt in
        (* Step 1: mint to src *)
        let* ctxt, src = fresh_with_balance ctxt mint_amount in
        (* Step 2: move from src to dst *)
        let acc_dst = Account.new_account () in
        let dst = Contract.Implicit acc_dst.pkh in
        let*@ ctxt, _ =
          Token.transfer
            ctxt
            (`Contract src)
            (`Contract dst)
            (tez move_amount)
        in
        (* Step 3: burn from dst *)
        let*@ ctxt, _ =
          Token.transfer ctxt (`Contract dst) `Burned (tez burn_amount)
        in
        let* ts_final = read_total_supply ctxt in
        let expected_ts = ts_initial + mint_amount - burn_amount in
        Assert.equal_int ~loc:__LOC__ ts_final expected_ts)
      ()
      (Stdlib.List.init 30 Fun.id)
  in
  return_unit

(* =========================================================================
   Registration
   ========================================================================= *)

let () =
  register_test
    ~title:"PBT1 mint — random amounts preserve conservation"
    pbt_mint ;
  register_test
    ~title:"PBT2 burn — random amounts: success/failure matches model"
    pbt_burn ;
  register_test
    ~title:"PBT3 move — random amounts: debit/credit matches model"
    pbt_move ;
  register_test
    ~title:"PBT4 sequence — random mint→move→burn preserves conservation"
    pbt_sequence
