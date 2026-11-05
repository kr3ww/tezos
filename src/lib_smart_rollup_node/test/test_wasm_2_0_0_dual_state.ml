(*****************************************************************************)
(*                                                                           *)
(* SPDX-License-Identifier: MIT                                              *)
(* SPDX-FileCopyrightText: 2026 Nomadic Labs <contact@nomadic-labs.com>      *)
(* SPDX-FileCopyrightText: 2026 Functori <contact@functori.com>              *)
(*                                                                           *)
(*****************************************************************************)

(** Testing
    -------
    Component:    Smart rollup node, dual-storage WASM PVM context backend
    Invocation:   dune exec src/lib_smart_rollup_node/test/main.exe \
                  -- --file test_wasm_2_0_0_dual_state.ml
    Subject:      Safety properties of {!Wasm_2_0_0_dual_state.Dual_context}
                  (Irmin + rocksdb NDS): Active-state commit/checkout
                  roundtrips, the persist-before-commit ordering (including
                  across a restart), snapshot independence at the context
                  boundary, the ownership of the NDS handle, and the
                  Inactive lifecycle. *)

module D = Wasm_2_0_0_dual_state.Dual_state
module DC = Wasm_2_0_0_dual_state.Dual_context
module Nds = Octez_riscv_nds_common.Nds

let load_ctxt dir =
  DC.load
    ~cache_size:Configuration.default_irmin_cache_size
    Read_write
    (Configuration.default_context_dir dir)

let ro_hash_exn ~__LOC__:loc (s : D.state) =
  match s with
  | {nds = D.Active s; _} -> Nds.Snapshot.registry_hash s
  | {nds = D.Inactive | D.In_step _; _} ->
      Stdlib.failwith (loc ^ ": expected an Active dual state")

let live_hash ~__LOC__:loc m =
  match D.Internal_for_tests.registry_hash m with
  | Some hash -> hash
  | None -> Stdlib.failwith (loc ^ ": expected an active mutable state")

let resize_exn nds n =
  match Nds.resize nds n with
  | Ok () -> ()
  | Error _ -> Stdlib.failwith "failed to resize the NDS registry"

(** A step that resizes the registry of [m] to [n] and stamps the marker. *)
let resize_step m n =
  D.run_step m (fun s ->
      let open Lwt_syntax in
      let* storage = D.Encoding_runner.decode_storage s in
      (match storage with
      | Tezos_scoru_wasm.Wasm_pvm_state.Internal_state.Dual {nds; _} ->
          resize_exn nds n
      | Durable_only _ -> Stdlib.failwith "the NDS is not active") ;
      let+ s = D.Encoding_runner.encode_storage storage s in
      (s, ()))

let raises_misuse f =
  match f () with
  | exception Tezos_smart_rollup_wasm_dual_state.Invalid_nds_access _ -> true
  | _ -> false

let check_hash ~__LOC__:loc msg expected actual =
  if not (Bytes.equal expected actual) then
    Format.kasprintf
      Stdlib.failwith
      "%s: %s: expected %a, got %a"
      loc
      msg
      Hex.pp
      (Hex.of_bytes expected)
      Hex.pp
      (Hex.of_bytes actual)

(** A mutable PVM state whose tree carries the marker of a fresh empty handle
    of the rocksdb repository of [index], as right after NDS activation. *)
let make_active_pvm_state index =
  let open Lwt_syntax in
  let nds = Wasm_2_0_0_dual_state.make_empty_nds index () in
  let h0 = Nds.registry_hash nds in
  let+ tree =
    Irmin_context.Tree.add (D.irmin (DC.PVMState.empty ())) D.nds_hash_path h0
  in
  (D.create ~irmin:tree (Some nds), h0)

let find_exn ctxt =
  let open Lwt_syntax in
  let+ found = DC.PVMState.find ctxt in
  match found with
  | Some m -> m
  | None -> Stdlib.failwith "PVMState.find returned None"

(** Active-state lifecycle: [PVMState.set] then [commit] persists both
    halves; [checkout] restores the registry of the marker, also after a
    restart, and after a step wrote the restored handle. *)
let test_active_roundtrip_and_restart data_dir =
  let open Lwt_result_syntax in
  let* index = load_ctxt data_dir in
  let ctxt = DC.empty index in
  let*! m, h0 = make_active_pvm_state index in
  let*! () = DC.PVMState.set ctxt m in
  let*! hash = DC.commit ctxt in
  let*! ctxt' = DC.checkout index hash in
  let ctxt' =
    match ctxt' with
    | Some c -> c
    | None -> Stdlib.failwith "checkout of the committed hash failed"
  in
  check_hash
    ~__LOC__
    "restored handle disagrees with the committed registry"
    h0
    (live_hash ~__LOC__ ctxt'.Context_sigs.state) ;
  let*! m' = find_exn ctxt' in
  let*! () = resize_step m' 1L in
  let*! () = DC.close index in
  let* index2 = load_ctxt data_dir in
  let*! ctxt2 = DC.checkout index2 hash in
  let ctxt2 =
    match ctxt2 with
    | Some c -> c
    | None -> Stdlib.failwith "checkout after restart failed"
  in
  check_hash
    ~__LOC__
    "registry restored after restart disagrees with the marker"
    h0
    (live_hash ~__LOC__ ctxt2.Context_sigs.state) ;
  let*! () = DC.close index2 in
  return_unit

(** Inactive lifecycle: an empty context stays pre-activation through
    commit and checkout. *)
let test_inactive_lifecycle data_dir =
  let open Lwt_result_syntax in
  let* index = load_ctxt data_dir in
  let ctxt = DC.empty index in
  (* irmin-pack refuses to persist a completely empty tree. *)
  let*! tree =
    Irmin_context.Tree.add
      (D.irmin (DC.PVMState.empty ()))
      ["seed"]
      (Bytes.of_string "1")
  in
  let*! () = DC.PVMState.set ctxt (D.create ~irmin:tree None) in
  let*! hash = DC.commit ctxt in
  let*! ctxt' = DC.checkout index hash in
  let ctxt' =
    match ctxt' with
    | Some c -> c
    | None -> Stdlib.failwith "checkout of the empty commit failed"
  in
  if D.is_active ctxt'.Context_sigs.state then
    Stdlib.failwith "pre-activation context restored an Active NDS handle" ;
  let*! m' = find_exn ctxt' in
  if D.is_active m' then
    Stdlib.failwith "pre-activation PVM state carries an Active handle" ;
  let*! () = DC.close index in
  return_unit

(** [Dual_context.to_imm], the conversion of the dissection cache, is a
    snapshot: a later step on the live state leaves it unchanged. *)
let test_to_imm_severs_at_context_boundary data_dir =
  let open Lwt_result_syntax in
  let* index = load_ctxt data_dir in
  let*! m, h0 = make_active_pvm_state index in
  let snapshot = DC.to_imm m in
  let*! () = resize_step m 1L in
  check_hash
    ~__LOC__
    "a step on the live state changed the to_imm snapshot"
    h0
    (ro_hash_exn ~__LOC__ snapshot) ;
  if Bytes.equal (live_hash ~__LOC__ m) h0 then
    Stdlib.failwith "sanity: the step should have changed the live hash" ;
  let*! () = DC.close index in
  return_unit

(** [PVMState.find] shares the NDS handle of the context: a step on the
    found state makes the context stale until [PVMState.set], and a checkout
    of the committed hash restores the committed registry. *)
let test_find_shares_the_context_handle data_dir =
  let open Lwt_result_syntax in
  let* index = load_ctxt data_dir in
  let ctxt = DC.empty index in
  let*! m, h0 = make_active_pvm_state index in
  let*! () = DC.PVMState.set ctxt m in
  let*! hash = DC.commit ctxt in
  let*! m1 = find_exn ctxt in
  let*! () = resize_step m1 1L in
  let h1 = live_hash ~__LOC__ m1 in
  if
    not
      (raises_misuse (fun () ->
           D.Internal_for_tests.registry_hash ctxt.Context_sigs.state)
      && raises_misuse (fun () -> D.Internal_for_tests.registry_hash m))
  then Stdlib.failwith "a stale state read the NDS handle" ;
  let*! () = DC.PVMState.set ctxt m1 in
  check_hash
    ~__LOC__
    "the context did not adopt the step of the found state"
    h1
    (live_hash ~__LOC__ ctxt.Context_sigs.state) ;
  let*! m2 = find_exn ctxt in
  check_hash ~__LOC__ "a second find missed the step" h1 (live_hash ~__LOC__ m2) ;
  let*! ctxt' = DC.checkout index hash in
  let ctxt' =
    match ctxt' with
    | Some c -> c
    | None -> Stdlib.failwith "checkout of the committed hash failed"
  in
  check_hash
    ~__LOC__
    "a checkout of the commit did not restore the committed registry"
    h0
    (live_hash ~__LOC__ ctxt'.Context_sigs.state) ;
  let*! () = DC.close index in
  return_unit

(** Full evaluation cycle: a step writes the handle and stamps the marker,
    then [set], [commit] and [checkout] restore the result.  The earlier
    commit still restores the registry before the step. *)
let test_eval_cycle_roundtrip data_dir =
  let open Lwt_result_syntax in
  let* index = load_ctxt data_dir in
  let ctxt = DC.empty index in
  let*! m, h0 = make_active_pvm_state index in
  let*! () = DC.PVMState.set ctxt m in
  let*! hash1 = DC.commit ctxt in
  let*! () = resize_step m 1L in
  let h1 = live_hash ~__LOC__ m in
  if Bytes.equal h1 h0 then
    Stdlib.failwith "sanity: the evaluation should have changed the registry" ;
  let*! () = DC.PVMState.set ctxt m in
  let*! hash2 = DC.commit ctxt in
  let checkout_registry_hash hash =
    let open Lwt_syntax in
    let+ ctxt = DC.checkout index hash in
    match ctxt with
    | Some c -> live_hash ~__LOC__ c.Context_sigs.state
    | None -> Stdlib.failwith "checkout failed"
  in
  let*! restored2 = checkout_registry_hash hash2 in
  check_hash
    ~__LOC__
    "the post-evaluation commit does not restore the mutated registry"
    h1
    restored2 ;
  let*! restored1 = checkout_registry_hash hash1 in
  check_hash
    ~__LOC__
    "the pre-evaluation commit no longer restores the original registry"
    h0
    restored1 ;
  let*! () = DC.close index in
  return_unit

(* Adapted from test_context_gc.ml. *)
let wrap n f =
  Alcotest_lwt.test_case n `Quick (fun _ () ->
      Lwt_utils_unix.with_tempdir "dual_context_test_" (fun dir ->
          let open Lwt_syntax in
          let* r = f dir in
          match r with
          | Ok () -> Lwt.return_unit
          | Error error ->
              Format.kasprintf Stdlib.failwith "%a" pp_print_trace error))

let tests =
  [
    wrap
      "Active state commit/checkout roundtrip + restart"
      test_active_roundtrip_and_restart;
    wrap "Inactive lifecycle stays pre-activation" test_inactive_lifecycle;
    wrap
      "to_imm severs the NDS handle at the context boundary"
      test_to_imm_severs_at_context_boundary;
    wrap
      "PVMState.find shares the NDS handle of the context"
      test_find_shares_the_context_handle;
    wrap
      "evaluation cycle roundtrip preserves both commits"
      test_eval_cycle_roundtrip;
  ]

let () =
  Alcotest_lwt.run ~__FILE__ "lib_smart_rollup_node" [("Dual_context", tests)]
  |> Lwt_main.run
