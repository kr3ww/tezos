(*****************************************************************************)
(*                                                                           *)
(* SPDX-License-Identifier: MIT                                              *)
(* Copyright (c) 2023 Functori <contact@functori.com>                        *)
(*                                                                           *)
(*****************************************************************************)

(** Testing
    -------
    Component:  Smart rollup node library
    Invocation: dune exec src/lib_smart_rollup_node/test/main.exe \
                -- -f src/lib_smart_rollup_node/test/test_store.ml
    Subject:    Unit tests for rollup node store
*)

let build_chain node_ctxt ~genesis ~length =
  let open Lwt_result_syntax in
  let* blocks = Helpers.append_dummy_l2_chain node_ctxt ~length in
  return (genesis :: blocks)

let check_raw_read name store ~gc_level (block : Sc_rollup_block.t)
    ?(should_exist = block.header.level >= gc_level) read key =
  let open Lwt_result_syntax in
  let+ res = read store key in
  match res with
  | None when should_exist ->
      Assert.fail_msg
        "%s has no binding for level %ld but should have been kept by the GC"
        name
        block.header.level
  | Some _ when not should_exist ->
      Assert.fail_msg
        "%s has a binding for level %ld but should have been removed by the GC"
        name
        block.header.level
  | _ -> ()

(** This function ensures that blocks in the [chain] that are after [gc_level]
    are fully available and that information for blocks before [gc_level] has
    indeed been collected. It is meant to be called after a GC finishes. *)
let check_chain_ok ~gc_level node_ctxt store chain =
  let open Lwt_result_syntax in
  List.iter_es
    (fun (block : Sc_rollup_block.t) ->
      (* Checking low-level accesses through raw store *)
      let* () =
        check_raw_read
          "l2_blocks"
          store
          ~gc_level
          block
          Store.L2_blocks.find
          block.header.block_hash
      in
      let* () =
        check_raw_read
          "messages"
          store
          ~gc_level
          block
          Store.Messages.find
          block.header.inbox_witness
      in
      let* () =
        check_raw_read
          "inboxes"
          store
          ~gc_level
          block
          Store.Inboxes.find
          block.header.inbox_hash
      in
      let* () =
        match block.header.commitment_hash with
        | None -> return_unit
        | Some commitment_hash ->
            check_raw_read
              "commitments"
              store
              ~gc_level
              block
              Store.Commitments.find
              commitment_hash
      in
      let* () =
        check_raw_read
          "levels"
          store
          ~gc_level
          block
          Store.L2_levels.find
          block.header.level
      in
      (* Checking access through Node_context *)
      let* stored_block_by_hash =
        Node_context.find_l2_block node_ctxt block.header.block_hash
      in
      let* stored_block_by_level =
        Node_context.find_l2_block_by_level node_ctxt block.header.level
      in
      (match (stored_block_by_hash, stored_block_by_level) with
      | None, None when block.header.level < gc_level -> ()
      | (Some _, _ | _, Some _) when block.header.level < gc_level ->
          Assert.fail_msg
            "Block %ld is available but should have been removed by the GC"
            block.header.level
      | _, None | None, _ -> assert false
      | Some stored_block_by_hash, Some stored_block_by_level ->
          Helpers.Assert.L2_block.equal
            ~loc:__LOC__
            ~msg:"stored_block_by_hash_ok"
            stored_block_by_hash
            block ;
          Helpers.Assert.L2_block.equal
            ~loc:__LOC__
            ~msg:"stored_block_by_level_ok"
            stored_block_by_level
            block) ;
      return_unit)
    chain

(* Test that garbage collection on store performs as expected. *)
let gc_test node_ctxt ~genesis =
  let open Lwt_result_syntax in
  let length = 100 in
  let gc_level = 50l in
  let* chain = build_chain node_ctxt ~genesis ~length in
  (* Garbage collecting everything below level 50 *)
  let store = Node_context.Internal_for_tests.unsafe_get_store node_ctxt in
  let gc = Store.gc store ~level:gc_level in
  let* last_block = Helpers.append_l2_block node_ctxt ["\001I'm new"] in
  let* () = gc in
  (* Checking result of GC *)
  let* () = check_chain_ok ~gc_level node_ctxt store (chain @ [last_block]) in
  return_unit

(* Test that garbage collection on store works correctly in the presence of
   reorganizations which happen during GC. In particular this test ensures that
   no useful data is removed by the GC in this case.

   This test creates a chain with a fork:

   --- A --- B
        `--- B' (head)

   The GC is started and a reorganization is triggered while it is running.

   --- A --- B --- C (head)
        `--- B'
*)
let gc_test_reorg node_ctxt ~genesis =
  let open Lwt_result_syntax in
  let length = 100 in
  let gc_level = 50l in
  let* chain = build_chain node_ctxt ~genesis ~length in
  let head, pred, rest =
    match List.rev chain with
    | [] | [_] -> assert false
    | head :: pred :: r -> (head, pred, List.rev r)
  in
  (* Create a fork at the same level as head *)
  let* head' =
    Helpers.add_l2_block node_ctxt ["\001Forked"] ~predecessor_l2_block:pred
  in
  (* Garbage collecting everything below level 50 *)
  let store = Node_context.Internal_for_tests.unsafe_get_store node_ctxt in
  let gc = Store.gc store ~level:gc_level in
  (* Trigger a reorganization by adding a new block on top of the alternative
     head. *)
  let* last_block =
    Helpers.add_l2_block node_ctxt ["\001Reorged"] ~predecessor_l2_block:head
  in
  let* () = gc in
  (* Ensure both forked blocks are available *)
  let* reorged_block_by_hash =
    Node_context.find_l2_block node_ctxt head.header.block_hash
  in
  if reorged_block_by_hash = None then
    Assert.fail_msg "Reorged block is unavailable after GC" ;
  let* alternative_block_by_hash =
    Node_context.find_l2_block node_ctxt head'.header.block_hash
  in
  if alternative_block_by_hash = None then
    Assert.fail_msg "Alternative block after reorg is unavailable after GC" ;
  (* Checking result of GC *)
  let* () =
    check_chain_ok ~gc_level node_ctxt store (rest @ [pred; head; last_block])
  in
  return_unit

(* Offsets count from genesis: a signal below genesis has a negative one. *)
let nds_genesis_level = 10l

let at n = Int32.add nds_genesis_level (Int32.of_int n)

let nds_block ~chain n = Block_hash.hash_string [chain; string_of_int n]

(* Make the blocks of [chain] from [first] to [last] the chain of the node. *)
let save_nds_chain store ~chain ~first ~last =
  List.iter_es
    (fun n -> Store.L2_levels.store store (at n) (nds_block ~chain n))
    (range first last)

(* The row of a decoded execution has the level of its block as signal. *)
let add_nds_row store ~chain n =
  Store.Nds_signals.store
    store
    ~block_hash:(nds_block ~chain n)
    ~block_level:(at n)
    ~signal_level:(at n)

(* The row of a genesis block has a signal at or below genesis. *)
let add_genesis_nds_row store ~chain ~signal =
  Store.Nds_signals.store
    store
    ~block_hash:(nds_block ~chain 0)
    ~block_level:(at 0)
    ~signal_level:(at signal)

let check_canonical_nds_signal ~loc store ~level expected =
  let open Lwt_result_syntax in
  let+ signal = Store.Nds_signals.canonical store ~level:(at level) in
  let got =
    Option.map
      (fun (_, signal_level) ->
        Int32.to_int (Int32.sub signal_level nds_genesis_level))
      signal
  in
  let pp_signal =
    Format.pp_print_option
      ~none:(fun ppf () -> Format.pp_print_string ppf "none")
      (fun ppf -> Format.fprintf ppf "genesis%+d")
  in
  if not (Option.equal Int.equal got expected) then
    Assert.fail_msg
      "%s: canonical signal at genesis%+d is %a, expected %a"
      loc
      level
      pp_signal
      got
      pp_signal
      expected

(* The NDS signal is the lowest one among the stored blocks on the chain. *)
let canonical_nds_signal_test store =
  let open Lwt_result_syntax in
  let check = check_canonical_nds_signal store in
  let* () = save_nds_chain store ~chain:"main" ~first:0 ~last:10 in
  let* () = add_nds_row store ~chain:"main" 4 in
  let* () = check ~loc:__LOC__ ~level:3 None in
  let* () = check ~loc:__LOC__ ~level:4 (Some 4) in
  (* A block off the chain does not count, even with a lower level. *)
  let* () = add_nds_row store ~chain:"fork" 3 in
  let* () = check ~loc:__LOC__ ~level:10 (Some 4) in
  let* () = add_nds_row store ~chain:"main" 6 in
  let* () = check ~loc:__LOC__ ~level:6 (Some 4) in
  (* The answer is the same after any number of GCs: GC keeps the level
     entries of the recorded blocks, and a fork row never counts. *)
  let after_gc ~loc =
    let* () = check ~loc ~level:3 None in
    let* () = check ~loc ~level:5 (Some 4) in
    check ~loc ~level:10 (Some 4)
  in
  let* () = Store.gc store ~level:(at 5) in
  let* () = after_gc ~loc:__LOC__ in
  let* () = Store.gc store ~level:(at 8) in
  let* () = after_gc ~loc:__LOC__ in
  let* () = Store.gc store ~level:(at 11) in
  after_gc ~loc:__LOC__

(* A block stored twice keeps the lower signal level, in either order. *)
let lowest_nds_signal_test ~first ~second store =
  let open Lwt_result_syntax in
  let* () = save_nds_chain store ~chain:"main" ~first:0 ~last:0 in
  let* () = add_genesis_nds_row store ~chain:"main" ~signal:first in
  let* () = add_genesis_nds_row store ~chain:"main" ~signal:second in
  check_canonical_nds_signal
    ~loc:__LOC__
    store
    ~level:0
    (Some (min first second))

(* A new genesis block brings its own row, and the old one no longer joins. *)
let genesis_nds_signal_reorg_test store =
  let open Lwt_result_syntax in
  let check = check_canonical_nds_signal store in
  let* () = save_nds_chain store ~chain:"main" ~first:0 ~last:10 in
  let* () = add_genesis_nds_row store ~chain:"main" ~signal:(-3) in
  let* () = check ~loc:__LOC__ ~level:0 (Some (-3)) in
  let* () = check ~loc:__LOC__ ~level:10 (Some (-3)) in
  let* () = save_nds_chain store ~chain:"reorg" ~first:0 ~last:10 in
  let* () = add_genesis_nds_row store ~chain:"reorg" ~signal:(-1) in
  let* () = check ~loc:__LOC__ ~level:0 (Some (-1)) in
  check ~loc:__LOC__ ~level:10 (Some (-1))

(* GC keeps the level entry of the genesis block that holds a row. *)
let genesis_nds_signal_gc_test store =
  let open Lwt_result_syntax in
  let check = check_canonical_nds_signal store in
  let* () = save_nds_chain store ~chain:"main" ~first:0 ~last:10 in
  let* () = add_genesis_nds_row store ~chain:"main" ~signal:(-3) in
  let* () = Store.gc store ~level:(at 5) in
  let* () = check ~loc:__LOC__ ~level:5 (Some (-3)) in
  let* () = check ~loc:__LOC__ ~level:10 (Some (-3)) in
  let* () = Store.gc store ~level:(at 11) in
  check ~loc:__LOC__ ~level:10 (Some (-3))

(* The NDS store tests use a bare store, with no protocol. *)
let nds_store_test name f =
  Alcotest_lwt.test_case name `Quick @@ fun _ () ->
  Lwt_utils_unix.with_tempdir "nds_store_test_" @@ fun data_dir ->
  let open Lwt_syntax in
  let* result =
    let open Lwt_result_syntax in
    let* store = Store.init Read_write ~data_dir in
    Lwt.finalize (fun () -> f store) (fun () -> Store.close store)
  in
  match result with
  | Ok () -> return_unit
  | Error trace -> Format.kasprintf Stdlib.failwith "%a" pp_print_trace trace

let mk_tests t =
  List.map
    (fun proto -> Helpers.alcotest `Quick Wasm_2_0_0 proto t)
    (Protocol_plugins.registered_protocols ())

let () =
  Alcotest_lwt.run
    ~__FILE__
    "lib_smart_rollup_node"
    [
      ("store_gc", mk_tests gc_test);
      ("store_gc_reorg", mk_tests gc_test_reorg);
      ( "store_nds_signals",
        [
          nds_store_test
            "the lowest signal on the chain is canonical"
            canonical_nds_signal_test;
          nds_store_test
            "a genesis row then a block row keep the lower signal"
            (lowest_nds_signal_test ~first:(-3) ~second:0);
          nds_store_test
            "a block row then a genesis row keep the lower signal"
            (lowest_nds_signal_test ~first:0 ~second:(-3));
          nds_store_test
            "a new genesis block replaces the genesis row"
            genesis_nds_signal_reorg_test;
          nds_store_test
            "a genesis row stays canonical after a GC"
            genesis_nds_signal_gc_test;
        ] );
    ]
  |> Lwt_main.run
