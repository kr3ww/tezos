(*****************************************************************************)
(*                                                                           *)
(* SPDX-License-Identifier: MIT                                              *)
(* SPDX-FileCopyrightText: 2026 Nomadic Labs <contact@nomadic-labs.com>      *)
(*                                                                           *)
(*****************************************************************************)

(* Testing
   -------
   Component:    lib_zodal_node — slot-payload store
   Invocation:   dune exec src/lib_zodal_node/test/main.exe
   Subject:      a decoded slot payload is persisted under [(published_level,
                 slot_index)] and read back equal; durability across reopening;
                 and the level-based GC drops only payloads below the floor. *)

module Cryptobox = Tezos_crypto_zodal.Cryptobox

let params = Cryptobox.Internal_for_tests.parameters ()

let t =
  match Cryptobox.make params with Ok t -> t | Error (`Fail _) -> assert false

(* A genuine slot payload of the right size, so a round-trip through the store
   feeds a real [Cryptobox.slot] (not fabricated bytes). *)
let slot ?(seed = 1) () =
  let state = Random.State.make [|seed|] in
  Cryptobox.Internal_for_tests.generate_slot t ~state

(* Run an [Lwt + result] body against a fresh temporary store directory, then
   clean it up. *)
let with_temp_store f =
  let root_dir = Filename.temp_file "zodal_slot_payload_store" "" in
  Sys.remove root_dir ;
  Fun.protect
    ~finally:(fun () ->
      try Lwt_main.run (Lwt_utils_unix.remove_dir root_dir) with _ -> ())
    (fun () -> Lwt_main.run (f root_dir))

let ok = function
  | Ok x -> x
  | Error err -> Alcotest.failf "%a" Error_monad.pp_print_trace err

(* A saved payload reads back byte-for-byte, and an absent one is [None]. *)
let test_save_find () =
  with_temp_store (fun root_dir ->
      let open Lwt_result_syntax in
      let* store = Slot_payload_store.init ~root_dir in
      let payload = slot () in
      let* () =
        Slot_payload_store.save store ~published_level:42l ~slot_index:3 payload
      in
      let* found =
        Slot_payload_store.find store ~published_level:42l ~slot_index:3
      in
      (match found with
      | Some s ->
          Alcotest.(check bool)
            "payload round-trips"
            true
            (Bytes.equal s payload)
      | None -> Alcotest.fail "expected the saved payload") ;
      let* absent =
        Slot_payload_store.find store ~published_level:99l ~slot_index:0
      in
      Alcotest.(check bool)
        "absent payload is None"
        true
        (Option.is_none absent) ;
      return_unit)
  |> ok

(* A payload survives reopening the store at the same root (it is on disk). *)
let test_durable_across_reopen () =
  with_temp_store (fun root_dir ->
      let open Lwt_result_syntax in
      let* store = Slot_payload_store.init ~root_dir in
      let payload = slot ~seed:7 () in
      let* () =
        Slot_payload_store.save store ~published_level:10l ~slot_index:1 payload
      in
      let* store' = Slot_payload_store.init ~root_dir in
      let* found =
        Slot_payload_store.find store' ~published_level:10l ~slot_index:1
      in
      (match found with
      | Some s ->
          Alcotest.(check bool) "payload persists" true (Bytes.equal s payload)
      | None -> Alcotest.fail "expected the payload after reopen") ;
      return_unit)
  |> ok

(* [gc ~below_level] drops payloads strictly below the floor and keeps the rest. *)
let test_gc_by_level () =
  with_temp_store (fun root_dir ->
      let open Lwt_result_syntax in
      let* store = Slot_payload_store.init ~root_dir in
      let save level =
        Slot_payload_store.save
          store
          ~published_level:level
          ~slot_index:0
          (slot ~seed:(Int32.to_int level) ())
      in
      let* () = save 10l in
      let* () = save 20l in
      let* () = save 30l in
      (* Floor 20: level 10 dropped, 20 and 30 kept. *)
      let* pruned, failures = Slot_payload_store.gc store ~below_level:20l in
      Alcotest.(check int) "one payload pruned" 1 pruned ;
      Alcotest.(check int) "no gc failures" 0 (List.length failures) ;
      let present level =
        let* found =
          Slot_payload_store.find store ~published_level:level ~slot_index:0
        in
        return (Option.is_some found)
      in
      let* p10 = present 10l in
      let* p20 = present 20l in
      let* p30 = present 30l in
      Alcotest.(check bool) "level 10 gone" false p10 ;
      Alcotest.(check bool) "level 20 kept" true p20 ;
      Alcotest.(check bool) "level 30 kept" true p30 ;
      return_unit)
  |> ok

let () =
  Alcotest.run
    ~__FILE__
    "ZODA DAL node slot-payload store"
    [
      ( "slot payload store",
        [
          Alcotest.test_case "save then find round-trips" `Quick test_save_find;
          Alcotest.test_case
            "payload durable across reopen"
            `Quick
            test_durable_across_reopen;
          Alcotest.test_case "gc drops below the floor" `Quick test_gc_by_level;
        ] );
    ]
