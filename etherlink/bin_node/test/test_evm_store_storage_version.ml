(*****************************************************************************)
(*                                                                           *)
(* SPDX-License-Identifier: MIT                                              *)
(* SPDX-FileCopyrightText: 2026 Nomadic Labs <contact@nomadic-labs.com>      *)
(*                                                                           *)
(*****************************************************************************)

(** Testing
    -------
    Component:    Bin_evm_node
    Invocation:   dune exec etherlink/bin_node/test/test_evm_store_storage_version.exe
    Subject:      Tests for the [applied_storage_version] column added to
                  the [kernel_upgrades] table by migration 025, and the
                  [Evm_store.Kernel_upgrades.find_storage_version_at]
                  upper-bound lookup that consumes it.
*)

open Evm_node_lib_dev
open Evm_node_lib_dev_encoding

let register ?(tags = []) =
  Test.register
    ~uses_node:false
    ~uses_client:false
    ~uses_admin_client:false
    ~__FILE__
    ~tags:("evm_store" :: "storage_version" :: tags)

let qty n = Ethereum_types.Qty (Z.of_int n)

let dummy_upgrade ~tag =
  (* A unique upgrade per row: the [hash] is just used to make rows
     distinguishable; the test never inspects it. *)
  Evm_events.Upgrade.
    {
      hash = Ethereum_types.Hash (Hex (Printf.sprintf "%064d" tag));
      timestamp = Time.Protocol.epoch;
    }

let unwrap_or_fail msg = function
  | Ok v -> v
  | Error err -> Test.fail "%s: %a" msg Error_monad.pp_print_trace err

let int_opt_typ = Check.(option int)

(* Run [k] against a freshly-initialised on-disk EVM store under a Tezt
   temporary directory. Surfaces store errors as Tezt failures so that
   individual tests can stay in [Lwt_result_syntax]. *)
let run_in_store k =
  let data_dir = Tezt.Temp.dir "evm_store_storage_version" in
  let* result =
    Evm_store.init
      ~chain_family:L2_types.EVM
      ~data_dir
      ~perm:Evm_store.Read_write
      ()
  in
  let store = unwrap_or_fail "Could not initialise the EVM store" result in
  let* result = Evm_store.use store k in
  let* () = Evm_store.close store in
  let () = unwrap_or_fail "Test body failed" result in
  unit

(* Insert an unapplied row at level [injected_before], then apply it at
   [applied_before], optionally with [applied_storage_version]. *)
let insert_and_apply conn ~tag ~injected_before ~applied_before
    ?applied_storage_version () =
  let open Lwt_result_syntax in
  let upgrade = dummy_upgrade ~tag in
  let* () =
    Evm_store.Kernel_upgrades.store conn (qty injected_before) upgrade
  in
  Evm_store.Kernel_upgrades.record_apply
    conn
    ?applied_storage_version
    (qty applied_before)

let test_record_apply_with_storage_version () =
  register
    ~title:
      "Kernel_upgrades.record_apply with storage_version persists the column"
  @@ fun () ->
  run_in_store @@ fun conn ->
  let open Lwt_result_syntax in
  let* () =
    insert_and_apply
      conn
      ~tag:1
      ~injected_before:5
      ~applied_before:10
      ~applied_storage_version:42
      ()
  in
  let* found =
    Evm_store.Kernel_upgrades.find_storage_version_at conn (qty 10)
  in
  Check.(
    (found = Some 42)
      int_opt_typ
      ~error_msg:"Expected storage_version 42 at L=10, got %L") ;
  return_unit

let test_find_storage_version_empty () =
  register ~title:"find_storage_version_at returns None on empty table"
  @@ fun () ->
  run_in_store @@ fun conn ->
  let open Lwt_result_syntax in
  let* found =
    Evm_store.Kernel_upgrades.find_storage_version_at conn (qty 100)
  in
  Check.(
    (found = None) int_opt_typ ~error_msg:"Expected None on empty table, got %L") ;
  return_unit

let test_find_exact_level_match () =
  register
    ~title:"find_storage_version_at returns the row applied at the exact level"
  @@ fun () ->
  run_in_store @@ fun conn ->
  let open Lwt_result_syntax in
  let* () =
    insert_and_apply
      conn
      ~tag:1
      ~injected_before:5
      ~applied_before:10
      ~applied_storage_version:42
      ()
  in
  let* found =
    Evm_store.Kernel_upgrades.find_storage_version_at conn (qty 10)
  in
  Check.(
    (found = Some 42)
      int_opt_typ
      ~error_msg:"Expected Some 42 at exact L=10, got %L") ;
  return_unit

let test_find_upper_bound () =
  register
    ~title:
      "find_storage_version_at performs an upper-bound search across multiple \
       rows"
  @@ fun () ->
  run_in_store @@ fun conn ->
  let open Lwt_result_syntax in
  let* () =
    insert_and_apply
      conn
      ~tag:1
      ~injected_before:5
      ~applied_before:10
      ~applied_storage_version:42
      ()
  in
  let* () =
    insert_and_apply
      conn
      ~tag:2
      ~injected_before:15
      ~applied_before:20
      ~applied_storage_version:43
      ()
  in
  let* at_15 =
    Evm_store.Kernel_upgrades.find_storage_version_at conn (qty 15)
  in
  Check.(
    (at_15 = Some 42)
      int_opt_typ
      ~error_msg:"Expected Some 42 at L=15 (between rows), got %L") ;
  let* at_25 =
    Evm_store.Kernel_upgrades.find_storage_version_at conn (qty 25)
  in
  Check.(
    (at_25 = Some 43)
      int_opt_typ
      ~error_msg:"Expected Some 43 at L=25 (after both rows), got %L") ;
  let* at_5 = Evm_store.Kernel_upgrades.find_storage_version_at conn (qty 5) in
  Check.(
    (at_5 = None)
      int_opt_typ
      ~error_msg:"Expected None at L=5 (no row matches the upper-bound), got %L") ;
  return_unit

let test_null_skipping () =
  register
    ~title:
      "find_storage_version_at skips rows with NULL applied_storage_version"
  @@ fun () ->
  run_in_store @@ fun conn ->
  let open Lwt_result_syntax in
  (* Earlier row, with a recorded storage_version. *)
  let* () =
    insert_and_apply
      conn
      ~tag:1
      ~injected_before:5
      ~applied_before:10
      ~applied_storage_version:42
      ()
  in
  (* Later row, applied via the legacy code path (no storage_version). *)
  let* () =
    insert_and_apply conn ~tag:2 ~injected_before:12 ~applied_before:15 ()
  in
  let* found =
    Evm_store.Kernel_upgrades.find_storage_version_at conn (qty 15)
  in
  (* The NULL row at L=15 must be skipped, and the next-most-recent
     non-NULL row (L=10, sv=42) must be returned. *)
  Check.(
    (found = Some 42)
      int_opt_typ
      ~error_msg:
        "Expected NULL at L=15 to be skipped, falling back to Some 42, got %L") ;
  return_unit

let test_clear_after () =
  register
    ~title:
      "clear_after nullifies applied_storage_version for rows past the cut-off"
  @@ fun () ->
  run_in_store @@ fun conn ->
  let open Lwt_result_syntax in
  (* Row A: injected=5, applied=10. Both <= cutoff (15), so it survives
     [clear_after]'s DELETE branch and is not touched by the
     [nullify_after] UPDATE branch either. *)
  let* () =
    insert_and_apply
      conn
      ~tag:1
      ~injected_before:5
      ~applied_before:10
      ~applied_storage_version:42
      ()
  in
  (* Row B: injected=8 <= cutoff < 20 = applied. This is the row that
     exercises the SQL change to [nullify_after]: the DELETE branch does
     not match (injected_before <= cutoff), but the UPDATE branch does
     (applied_before > cutoff), so the row stays in the table with
     [applied_before] AND [applied_storage_version] both set to NULL. *)
  let* () =
    insert_and_apply
      conn
      ~tag:2
      ~injected_before:8
      ~applied_before:20
      ~applied_storage_version:43
      ()
  in
  (* Row C: injected=18 > cutoff. Deleted outright by [clear_after]. *)
  let* () =
    insert_and_apply
      conn
      ~tag:3
      ~injected_before:18
      ~applied_before:25
      ~applied_storage_version:44
      ()
  in
  let* () = Evm_store.Kernel_upgrades.clear_after conn (qty 15) in
  (* Row A is unaffected: lookup at its applied level still returns its
     storage_version. *)
  let* still_at_10 =
    Evm_store.Kernel_upgrades.find_storage_version_at conn (qty 10)
  in
  Check.(
    (still_at_10 = Some 42)
      int_opt_typ
      ~error_msg:"Expected Some 42 to survive clear_after, got %L") ;
  (* KEY ASSERTION for [nullify_after]'s sv-clearing: Row B's
     [applied_storage_version] must now be NULL, so a lookup at L=20
     skips it (find_storage_version_at filters NULLs) and falls back to
     Row A's storage_version 42. If [nullify_after] failed to clear the
     column, this assertion would observe Some 43. *)
  let* fallback_at_20 =
    Evm_store.Kernel_upgrades.find_storage_version_at conn (qty 20)
  in
  Check.(
    (fallback_at_20 = Some 42)
      int_opt_typ
      ~error_msg:
        "After clear_after, Row B's applied_storage_version should be NULL and \
         lookup at L=20 should fall back to Some 42, got %L") ;
  (* Row C was deleted; lookup at its applied level also falls back to
     Row A. *)
  let* fallback_at_25 =
    Evm_store.Kernel_upgrades.find_storage_version_at conn (qty 25)
  in
  Check.(
    (fallback_at_25 = Some 42)
      int_opt_typ
      ~error_msg:
        "After clear_after, lookup at L=25 should fall back to Some 42, got %L") ;
  return_unit

let test_idempotent_apply () =
  register
    ~title:
      "record_apply twice with same level and storage_version is a no-op the \
       second time"
  @@ fun () ->
  run_in_store @@ fun conn ->
  let open Lwt_result_syntax in
  let* () =
    insert_and_apply
      conn
      ~tag:1
      ~injected_before:5
      ~applied_before:10
      ~applied_storage_version:42
      ()
  in
  (* Second call: there is no longer a row with [applied_before IS NULL]
     (the WHERE clause in [record_apply]), so this UPDATE matches zero
     rows and is a no-op. The function must therefore succeed without
     duplicating or corrupting state. *)
  let* () =
    Evm_store.Kernel_upgrades.record_apply
      conn
      ~applied_storage_version:42
      (qty 10)
  in
  let* found =
    Evm_store.Kernel_upgrades.find_storage_version_at conn (qty 10)
  in
  Check.(
    (found = Some 42)
      int_opt_typ
      ~error_msg:"Expected Some 42 after idempotent re-apply, got %L") ;
  return_unit

(* {1 [Context_hashes.find_by_hash]}

   The DB-backed [Durable_storage.storage_version] resolver looks up a
   committed [Pvm.Context.hash] via this function to recover the level it
   was inserted at. *)

(* Construct a distinct [Pvm.Context.hash] per [tag] via
   [Smart_rollup_context_hash.hash_string] (Blake2b output keyed by the
   tag). [Pvm.Context.hash] is an alias for [Smart_rollup_context_hash.t]. *)
let dummy_hash ~tag =
  Tezos_layer2_store.Smart_rollup_context_hash.hash_string
    [Printf.sprintf "tag-%d" tag]

let qty_opt_typ =
  Check.option (Check.equalable Ethereum_types.pp_quantity ( = ))

(* Round-trip: store [(level, hash)], find_by_hash returns the level. *)
let test_context_hashes_find_by_hash_round_trip () =
  register
    ~title:"Context_hashes.find_by_hash returns the level for a stored hash"
  @@ fun () ->
  run_in_store @@ fun conn ->
  let open Lwt_result_syntax in
  let hash = dummy_hash ~tag:1 in
  let level = qty 7 in
  let* () = Evm_store.Context_hashes.store conn level hash in
  let* found = Evm_store.Context_hashes.find_by_hash conn hash in
  Check.(
    (found = Some level)
      qty_opt_typ
      ~error_msg:"Expected find_by_hash to return Some L=7, got %L") ;
  return_unit

(* Empty table: find_by_hash returns None. *)
let test_context_hashes_find_by_hash_empty () =
  register ~title:"Context_hashes.find_by_hash returns None on empty table"
  @@ fun () ->
  run_in_store @@ fun conn ->
  let open Lwt_result_syntax in
  let* found = Evm_store.Context_hashes.find_by_hash conn (dummy_hash ~tag:1) in
  Check.(
    (found = None) qty_opt_typ ~error_msg:"Expected None on empty table, got %L") ;
  return_unit

(* Different hash: find_by_hash returns None even with stored rows. *)
let test_context_hashes_find_by_hash_mismatch () =
  register
    ~title:
      "Context_hashes.find_by_hash returns None for a hash absent from the \
       table"
  @@ fun () ->
  run_in_store @@ fun conn ->
  let open Lwt_result_syntax in
  let* () = Evm_store.Context_hashes.store conn (qty 7) (dummy_hash ~tag:1) in
  let* found = Evm_store.Context_hashes.find_by_hash conn (dummy_hash ~tag:2) in
  Check.(
    (found = None)
      qty_opt_typ
      ~error_msg:"Expected None for unrecorded hash, got %L") ;
  return_unit

(* {1 [Durable_storage.storage_version] integration with the SQLite store}

   These tests exercise the full DB-backed lookup chain
   ([attach_db] -> [Context_hashes.find_by_hash] ->
   [Kernel_upgrades.find_storage_version_at]) against an empty
   [Pvm.State.t]. The empty state has no storage-version marker, so the
   durable-probe fallback returns [0]; the DB-backed answer (when a row
   covers the supplied hash) overrides that with the recorded
   [applied_storage_version]. *)

let empty_state () = Pvm.State.empty (module Pvm.Irmin_context) ()

(* [run_with_attached_store ~setup ~check] initialises a store, runs
   [setup conn] inside an [Evm_store.use] to populate rows, releases the
   connection, then calls [Durable_storage.attach_db] and runs [check
   store] OUTSIDE the [use] block. This avoids re-entering the
   [Read_write] pool from within [Durable_storage.storage_version]
   (which would deadlock — pool size = 1). *)
let run_with_attached_store ~setup ~check =
  let data_dir = Tezt.Temp.dir "durable_storage_attached" in
  let* result =
    Evm_store.init
      ~chain_family:L2_types.EVM
      ~data_dir
      ~perm:Evm_store.Read_write
      ()
  in
  let store = unwrap_or_fail "Could not initialise the EVM store" result in
  let* setup_result = Evm_store.use store setup in
  let () = unwrap_or_fail "Setup failed" setup_result in
  Durable_storage.attach_db store ;
  let* check_result = check store in
  let* () = Evm_store.close store in
  let () = unwrap_or_fail "Check failed" check_result in
  unit

(* DB has a [(level, hash)] row and a kernel-upgrade applied at that
   level with [applied_storage_version=42]. [storage_version ~context_hash]
   must return [42] (DB-backed) instead of [0] (durable-probe fallback
   on the empty state). *)
let test_storage_version_db_hit () =
  register
    ~title:
      "Durable_storage.storage_version returns the DB-backed value when the \
       hash and kernel-upgrade rows are present"
  @@ fun () ->
  let hash = dummy_hash ~tag:1 in
  let level = qty 7 in
  run_with_attached_store
    ~setup:(fun conn ->
      let open Lwt_result_syntax in
      let* () = Evm_store.Context_hashes.store conn level hash in
      insert_and_apply
        conn
        ~tag:1
        ~injected_before:5
        ~applied_before:7
        ~applied_storage_version:42
        ())
    ~check:(fun _store ->
      let open Lwt_result_syntax in
      let state = empty_state () in
      let* sv = Durable_storage.storage_version ~context_hash:hash state in
      Check.((sv = 42) int ~error_msg:"Expected DB-backed sv=42, got %L") ;
      return_unit)

(* DB has no row for [hash]: fall back to the durable-storage probe.
   The empty [Pvm.State.t] has no [storage_version] marker, so the
   probe returns [0]. *)
let test_storage_version_unknown_hash_fallback () =
  register
    ~title:
      "Durable_storage.storage_version falls back to the durable probe when \
       the hash is unknown to Context_hashes"
  @@ fun () ->
  run_with_attached_store
    ~setup:(fun _conn -> Lwt_result_syntax.return_unit)
    ~check:(fun _store ->
      let open Lwt_result_syntax in
      let state = empty_state () in
      let* sv =
        Durable_storage.storage_version ~context_hash:(dummy_hash ~tag:99) state
      in
      Check.(
        (sv = 0) int ~error_msg:"Expected fallback sv=0 on empty state, got %L") ;
      return_unit)

(* DB has the [(level, hash)] row but no kernel-upgrade row covering
   that level. [storage_version] must fall back to the durable probe. *)
let test_storage_version_no_upgrade_fallback () =
  register
    ~title:
      "Durable_storage.storage_version falls back to the durable probe when \
       the hash maps to a level uncovered by Kernel_upgrades"
  @@ fun () ->
  let hash = dummy_hash ~tag:1 in
  run_with_attached_store
    ~setup:(fun conn ->
      (* No insert_and_apply: kernel_upgrades is empty. *)
      Evm_store.Context_hashes.store conn (qty 3) hash)
    ~check:(fun _store ->
      let open Lwt_result_syntax in
      let state = empty_state () in
      let* sv = Durable_storage.storage_version ~context_hash:hash state in
      Check.(
        (sv = 0)
          int
          ~error_msg:
            "Expected fallback sv=0 when kernel_upgrades has no row \
             at-or-before L=3, got %L") ;
      return_unit)

let () =
  test_record_apply_with_storage_version () ;
  test_find_storage_version_empty () ;
  test_find_exact_level_match () ;
  test_find_upper_bound () ;
  test_null_skipping () ;
  test_clear_after () ;
  test_idempotent_apply () ;
  test_context_hashes_find_by_hash_round_trip () ;
  test_context_hashes_find_by_hash_empty () ;
  test_context_hashes_find_by_hash_mismatch () ;
  test_storage_version_db_hit () ;
  test_storage_version_unknown_hash_fallback () ;
  test_storage_version_no_upgrade_fallback ()

let () = Test.run ()
