(*****************************************************************************)
(*                                                                           *)
(* SPDX-License-Identifier: MIT                                              *)
(* SPDX-FileCopyrightText: 2025 Nomadic Labs <contact@nomadic-labs.com>      *)
(*                                                                           *)
(*****************************************************************************)

(** Testing
    -------
    Component:    Lib_scoru_wasm dual durable storage
    Invocation:   dune exec src/lib_scoru_wasm/test/main.exe -- --file test_dual_durable_storage.ml
    Subject:      Tests for the ds variant type and dual durable storage helpers
*)

open Tezos_scoru_wasm
open Wasm_pvm_state.Internal_state
open Wasm_utils

let make_durable_t kvs =
  let open Lwt_syntax in
  let* storage = make_durable kvs in
  Lwt.return (Durable.of_storage_exn storage)

(* --- ds variant construction and accessors --- *)

let test_unique_primary_durable () =
  let open Lwt_syntax in
  let* durable = make_durable_t [] in
  let ds = Unique durable in
  let extracted = primary_durable ds in
  assert (extracted == durable) ;
  Lwt.return_ok ()

let test_pair_primary_durable () =
  let open Lwt_syntax in
  let* durable = make_durable_t [] in
  let nds = Tezos_webassembly_interpreter.Nds.Empty in
  let ds = Pair {primary = durable; secondary = nds} in
  let extracted = primary_durable ds in
  assert (extracted == durable) ;
  Lwt.return_ok ()

let test_unique_secondary_nds () =
  let open Lwt_syntax in
  let* durable = make_durable_t [] in
  let ds = Unique durable in
  assert (secondary_nds ds = None) ;
  Lwt.return_ok ()

let test_pair_secondary_nds () =
  let open Lwt_syntax in
  let* durable = make_durable_t [] in
  let nds = Tezos_webassembly_interpreter.Nds.Empty in
  let ds = Pair {primary = durable; secondary = nds} in
  (match secondary_nds ds with Some _ -> () | None -> assert false) ;
  Lwt.return_ok ()

let test_update_primary_unique () =
  let open Lwt_syntax in
  let* durable1 = make_durable_t [] in
  let* durable2 = make_durable_t [("/key", "value")] in
  let ds = Unique durable1 in
  let ds' = update_primary durable2 ds in
  (match ds' with Unique d -> assert (d == durable2) | Pair _ -> assert false) ;
  Lwt.return_ok ()

let test_update_primary_pair () =
  let open Lwt_syntax in
  let* durable1 = make_durable_t [] in
  let* durable2 = make_durable_t [("/key", "value")] in
  let nds = Tezos_webassembly_interpreter.Nds.Empty in
  let ds = Pair {primary = durable1; secondary = nds} in
  let ds' = update_primary durable2 ds in
  (match ds' with
  | Pair {primary; secondary = _} -> assert (primary == durable2)
  | Unique _ -> assert false) ;
  Lwt.return_ok ()

let tests =
  Tztest.
    [
      tztest "ds: Unique primary_durable" `Quick test_unique_primary_durable;
      tztest "ds: Pair primary_durable" `Quick test_pair_primary_durable;
      tztest "ds: Unique secondary_nds" `Quick test_unique_secondary_nds;
      tztest "ds: Pair secondary_nds" `Quick test_pair_secondary_nds;
      tztest "ds: update_primary on Unique" `Quick test_update_primary_unique;
      tztest "ds: update_primary on Pair" `Quick test_update_primary_pair;
    ]

let () =
  Alcotest_lwt.run
    ~__FILE__
    "test lib scoru wasm"
    [("Dual durable storage", tests)]
  |> Lwt_main.run
