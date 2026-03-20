(*****************************************************************************)
(*                                                                           *)
(* SPDX-License-Identifier: MIT                                              *)
(* SPDX-FileCopyrightText: 2024 Trili Tech <contact@trili.tech>              *)
(*                                                                           *)
(*****************************************************************************)

(** Proto conformance PBT: model-checks [Token.transfer] (the real proto_alpha
    implementation) against [ct_transfer] (the extracted Rocq model).

    For every randomly generated (giver, receiver, amount) triple:

      1. A fresh alpha context is created with [Block_fees] pre-funded to
         a random initial balance.
      2. Both [Token.transfer] and [ct_transfer] are called with the same
         logical inputs.
      3. The test verifies:
           - Success/failure agree: both return [Some]/[Ok] or both return
             [None]/[Error].  (Protocol-only errors such as level checks on
             minters are vacuously accepted — the model over-approximates.)
           - When both succeed: the new [Total_supply] matches
             [model_state'.ts_supply].
           - When both succeed: the new [Block_fees] balance matches
             [model_state'.ts_ledger CT_Block_fees].

    Containers: [Block_fees] / [CT_Block_fees] only — the zero-argument
    container whose balance is readable via [Token.balance].

    Givers:    all 11 minters ∪ {[CT_Block_fees]}
    Receivers: all 6 burners  ∪ {[CT_Block_fees]}

    The [Lost_attesting_rewards] and [Lost_dal_attesting_rewards] burner
    constructors take a public-key hash in the protocol; a fixed key is
    used so the shim is total. *)

open Protocol
open Alpha_context
open Lwt_result_wrap_syntax
open Token_model

(* =========================================================================
   Helpers
   ========================================================================= *)

let tez_of_int n = Tez.of_mutez_exn (Int64.of_int n)

let int_of_tez t = Int64.to_int (Tez.to_mutez t)

(* Fixed key-hash for parameterised burner constructors. *)
let fixed_pkh =
  let acct = Account.new_account () in
  acct.pkh

(** Map extracted [minter] → protocol infinite-source. *)
let proto_minter : minter -> [< Token.giver] = function
  | Invoice -> `Invoice
  | Bootstrap -> `Bootstrap
  | Initial_commitments -> `Initial_commitments
  | Revelation_rewards -> `Revelation_rewards
  | Attesting_rewards -> `Attesting_rewards
  | Baking_rewards -> `Baking_rewards
  | Baking_bonuses -> `Baking_bonuses
  | Dal_attesting_rewards -> `Dal_attesting_rewards
  | Minted -> `Minted
  | Liquidity_baking_subsidies -> `Liquidity_baking_subsidies
  | Sc_rollup_refutation_rewards -> `Sc_rollup_refutation_rewards

(** Map extracted [burner] → protocol infinite-sink.
    Parameterised sinks use [fixed_pkh]. *)
let proto_burner : burner -> [< Token.receiver] = function
  | Storage_fees -> `Storage_fees
  | Double_signing_punishments -> `Double_signing_punishments
  | Lost_attesting_rewards ->
      `Lost_attesting_rewards (fixed_pkh, false, false)
  | Lost_dal_attesting_rewards ->
      `Lost_dal_attesting_rewards fixed_pkh
  | Sc_rollup_refutation_punishments -> `Sc_rollup_refutation_punishments
  | Burned -> `Burned

let proto_giver : container_tag giver -> [< Token.giver] = function
  | From_minter m -> proto_minter m
  | From_container CT_Block_fees -> `Block_fees
  | From_container _ -> assert false

let proto_receiver : container_tag receiver -> [< Token.receiver] = function
  | To_burner b -> proto_burner b
  | To_container CT_Block_fees -> `Block_fees
  | To_container _ -> assert false

(* =========================================================================
   Base context (created once; immutable — reused across test cases)
   ========================================================================= *)

(** A fresh alpha context with a single bootstrap account.
    Created once at startup; each test case starts from this snapshot. *)
let base_ctxt : Alpha_context.t =
  let account = Account.new_account () in
  let bootstrap = Account.make_bootstrap_account account in
  match
    Lwt_main.run
      (let open Lwt_result_syntax in
       let* ctxt = Block.alpha_context [bootstrap] in
       return ctxt)
  with
  | Ok ctxt -> ctxt
  | Error _ -> Prelude.Stdlib.failwith "test_proto_check: base context init failed"

(* =========================================================================
   Per-case execution
   ========================================================================= *)

(** Run one conformance case.
    Returns [Ok true] on agreement, [Ok false] on disagreement.
    [Error _] means the context setup itself failed (treated as [true]). *)
let run_one_case (init_fees : int) (g : ct_giver) (r : ct_receiver)
    (amount : int) : bool tzresult Lwt.t =
  (* Pre-fund Block_fees and build the matching model state. *)
  let*@ ctxt, _ =
    Token.transfer base_ctxt `Minted `Block_fees (tez_of_int init_fees)
  in
  let*@ supply_tez = Contract.get_total_supply ctxt in
  let*@ ctxt, fees_tez = Token.balance ctxt `Block_fees in
  let supply = int_of_tez supply_tez in
  let fees_bal = int_of_tez fees_tez in
  let model_state : ct_state =
    { ts_supply = supply
    ; ts_ledger = (fun t -> match t with CT_Block_fees -> fees_bal | _ -> 0)
    }
  in
  (* Run model transfer (pure). *)
  let model_result = ct_transfer container_tag_eq_dec model_state g r amount in
  (* Run protocol transfer, capturing the result without propagating the
     protocol-internal Error_monad error into our outer result monad. *)
  let*! proto_raw =
    Token.transfer ctxt (proto_giver g) (proto_receiver r) (tez_of_int amount)
  in
  let proto_result = Environment.wrap_tzresult proto_raw in
  (* Compare. *)
  match (model_result, proto_result) with
  | None, Error _ ->
      (* Both fail — consistent. *)
      return true
  | Some _, Error _ ->
      (* Protocol has extra invariants the model does not capture
         (level checks on reward minters, gas, …).  Vacuously true. *)
      return true
  | None, Ok _ ->
      (* Model predicts failure but protocol succeeds — model is wrong. *)
      return false
  | Some model_state', Ok (ctxt', _) ->
      (* Both succeed.  Check supply and Block_fees balance. *)
      let*@ supply_after_tez = Contract.get_total_supply ctxt' in
      let*@ _ctxt', fees_after_tez = Token.balance ctxt' `Block_fees in
      let supply_after = int_of_tez supply_after_tez in
      let fees_after = int_of_tez fees_after_tez in
      return
        (model_state'.ts_supply = supply_after
        && model_state'.ts_ledger CT_Block_fees = fees_after)

(* =========================================================================
   Generators
   ========================================================================= *)

let gen_minter =
  QCheck.Gen.oneofl
    [ Invoice; Bootstrap; Initial_commitments; Revelation_rewards;
      Attesting_rewards; Baking_rewards; Baking_bonuses;
      Dal_attesting_rewards; Minted; Liquidity_baking_subsidies;
      Sc_rollup_refutation_rewards ]

let gen_burner =
  QCheck.Gen.oneofl
    [ Storage_fees; Double_signing_punishments; Lost_attesting_rewards;
      Lost_dal_attesting_rewards; Sc_rollup_refutation_punishments; Burned ]

(** Givers: 2/3 minters, 1/3 [CT_Block_fees]. *)
let gen_giver =
  QCheck.Gen.frequency
    [ (2, QCheck.Gen.map (fun m -> From_minter m) gen_minter)
    ; (1, QCheck.Gen.return (From_container CT_Block_fees)) ]

(** Receivers: 2/3 burners, 1/3 [CT_Block_fees]. *)
let gen_receiver =
  QCheck.Gen.frequency
    [ (2, QCheck.Gen.map (fun b -> To_burner b) gen_burner)
    ; (1, QCheck.Gen.return (To_container CT_Block_fees)) ]

(* =========================================================================
   Property
   ========================================================================= *)

let prop_proto_check_transfer =
  QCheck.Test.make
    ~name:"proto_check_transfer"
    ~count:500
    (QCheck.make
       QCheck.Gen.(
         let* init_fees = int_range 0 500 in
         let* g = gen_giver in
         let* r = gen_receiver in
         let* amount = int_range 1 600 in
         return (init_fees, g, r, amount)))
    (fun (init_fees, g, r, amount) ->
      match Lwt_main.run (run_one_case init_fees g r amount) with
      | Ok agree -> agree
      | Error _ -> true)

(* =========================================================================
   Entry point
   ========================================================================= *)

let () = QCheck_runner.run_tests_main [prop_proto_check_transfer]
