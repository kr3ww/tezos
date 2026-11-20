(*****************************************************************************)
(*                                                                           *)
(* MIT License                                                               *)
(* Copyright (c) 2022 Nomadic Labs <contact@nomadic-labs.com>                *)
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

open Epoxy_tx.Tx_rollup
open Plompiler
open Plonk_test.Helpers
module Schnorr = Epoxy_tx.Tx_rollup.Schnorr
module Merkle = Epoxy_tx.Tx_rollup.Merkle

(** Generate one fixture after seeding and share it between interpreters. *)
let test_random_tx ?plonk () =
  let module Fixture = struct
    let sks : Schnorr.sk array =
      Array.init Constants.max_nb_accounts (fun _ ->
          Mec.Curve.Jubjub.AffineEdwards.Scalar.random ())

    let init_state = P.random_state sks ()

    let r, state = P.generate_transaction ~sks init_state

    let () = assert (P.get_validity (Some r.tx_s))
  end in
  let module RandomTx (L : LIB) = struct
    open Plonk_test.Helpers.Utils (L)

    open Helpers.V (L)

    open V (L)

    let tests =
      [
        test
          ~valid:true
          ~name:"RandomTx.make_rollup"
          (circuit_op Fixture.r Fixture.init_state Fixture.state);
      ]
  end in
  to_test ?plonk (module RandomTx : Test) ()

(** Generated states contain usable accounts and preserve the reserved slot. *)
let test_random_state_invariants () =
  let global_state = Random.get_state () in
  Fun.protect
    ~finally:(fun () -> Random.set_state global_state)
    (fun () ->
      let module TP = Types.P in
      let module Curve = Mec.Curve.Jubjub.AffineEdwards in
      let sks =
        Array.init Constants.max_nb_accounts (fun i ->
            Curve.Scalar.of_z (Z.of_int (i + 1)))
      in
      for seed = 0 to 63 do
        Random.init seed ;
        let state = P.random_state sks () in
        assert (not (TP.IMap.is_empty state.accounts)) ;
        assert (state.next_position mod Constants.max_nb_tickets = 0) ;
        let next_index = state.next_position / Constants.max_nb_tickets in
        assert (0 <= next_index && next_index < Constants.max_nb_accounts) ;
        assert (not (TP.IMap.mem next_index state.accounts)) ;
        TP.IMap.iter
          (fun index ((account : TP.account), _, _) ->
            assert (0 <= index && index < Constants.max_nb_accounts) ;
            assert (Curve.eq account.TP.pk (Schnorr.neuterize sks.(index))) ;
            assert (TP.Bounded.check (TP.Bounded.succ account.TP.cnt)))
          state.accounts ;
        Array.iteri
          (fun index scalar ->
            let account, _, _ = P.get_account index state.accounts in
            assert (S.(scalar = P.scalar_of_account account)))
          (Merkle.get_leaves state.accounts_tree)
      done ;
      (* With the old full counter range, the first draw is max_counter - 1. *)
      Random.init 85803 ;
      let account, _, _ = P.random_account sks 0 in
      assert (TP.Bounded.check (TP.Bounded.succ account.TP.cnt)))

let tests =
  [
    Alcotest.test_case "RandomTx" `Quick (fun () -> test_random_tx ());
    Alcotest.test_case
      "RandomTx plonk"
      `Slow
      (test_random_tx ~plonk:(module Plonk.Main_protocol));
    Alcotest.test_case
      "Random state invariants"
      `Quick
      test_random_state_invariants;
  ]
