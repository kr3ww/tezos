(*****************************************************************************)
(*                                                                           *)
(* SPDX-License-Identifier: MIT                                              *)
(* SPDX-FileCopyrightText: 2022-2024 TriliTech <contact@trili.tech>          *)
(* SPDX-FileCopyrightText: 2026 Nomadic Labs <contact@nomadic-labs.com>      *)
(* SPDX-FileCopyrightText: 2026 Functori, <contact@functori.com>             *)
(*                                                                           *)
(*****************************************************************************)

(** Dual-storage instantiation of the WASM PVM: the shared Irmin durable
    {!Wasm_2_0_0_irmin_state} paired with the on-disk NDS backend, through the
    generic dual-state functor.  Reusing {!Wasm_2_0_0_irmin_state} as the Irmin
    half means there is no second Irmin backend to keep aligned with the
    protocol's proof format.

    The node-facing [state] is the dual record
    [{irmin : Irmin_context.tree; nds : Dual_state.nds_state}]; the context backend
    {!Dual_context} wraps {!Irmin_context} (which does all the storage work) and
    reconstructs the NDS half from the [/pvm/nds_hash] marker on checkout.  The
    rocksdb repository holding the [Normal]-mode registries is part of the
    context backend's [repo] handle, opened by [Dual_context.load] alongside the
    Irmin index.

    This module is protocol-agnostic; the protocol plugin packages {!Machine}
    into a [Pvm_sig.S] through [Sc_rollup.Wasm_2_0_0PVM.Make_pvm]. *)

let () =
  let module Stats = Octez_riscv_nds_common.Stats in
  Metrics.Nds.register
    ~live:(fun () ->
      List.map
        (fun kind -> (Stats.kind_label kind, Stats.live_count kind))
        Stats.all_kinds)
    ~copies:Octez_riscv_nds_disk.registry_copy_count

(** The shared Irmin durable, extended with the [/pvm/nds_hash] marker
    accessors the dual-state functor needs. *)
module Irmin = struct
  include Wasm_2_0_0_irmin_state

  let find_value = Irmin_context.Tree.find

  let set_value = Irmin_context.Tree.add
end

include
  Tezos_smart_rollup_wasm_dual_state.Make
    (Irmin)
    (Tezos_smart_rollup_nds_on_disk)

(* Repo lifecycle and [Normal]-handle recovery for the on-disk NDS half.
   Kept here rather than in [Tezos_smart_rollup_nds_on_disk] — which stays a
   pure {!Tezos_smart_rollup_wasm_dual_state.NDS_BACKEND} — because opening the
   rocksdb repository and recovering a live handle from a marker are node
   concerns: the backend the dual-state functor consumes never sees a repo. *)
type nds_repo = Octez_riscv_nds_disk.Repo.t

let create_nds_repo path = Octez_riscv_nds_disk.Repo.create path

(* Name the marker: a raw rocksdb exception is opaque to operators. *)
let checkout_nds nds_repo commit_id =
  match
    Octez_riscv_nds_disk.Normal.Registry.checkout nds_repo commit_id
    (* Not [Lwt.catch]: [Normal.Registry.checkout] is synchronous. *)
  with
  | registry ->
      Octez_riscv_nds_common.Nds.wrap
        Octez_riscv_nds_disk.Normal_tag
        (module Octez_riscv_nds_disk.Normal)
        registry
  | exception exn ->
      (* [Stdlib.failwith] rather than the [Tezos_base.TzPervasives.failwith]
         in scope, which returns [_ tzresult Lwt.t]; this function is
         synchronous and must raise. *)
      Format.kasprintf
        Stdlib.failwith
        "Wasm_2_0_0_dual_state.checkout_nds: rocksdb registry checkout failed \
         for commit id %s (marker read from /pvm/nds_hash): %s.  The Irmin \
         marker and the rocksdb registry stores have drifted apart."
        (Hex.show (Hex.of_bytes commit_id))
        (Printexc.to_string exn)

(* Run before the Irmin commit: the marker must not point at a lost registry. *)
let persist_nds = Dual_state.persist

type repo = {irmin : Irmin_context.repo; nds : nds_repo}

(** Context backend over [Irmin + NDS].  Delegates all storage work to
      {!Irmin_context} on the Irmin half of the state — the state hash and
      checkouts are exactly the Irmin ones, since the [/pvm/nds_hash] marker
      (the registry's content hash, stamped by the dual-state encoder) makes
      the Irmin tree commit to the NDS half.  Commit additionally persists the
      [Normal]-mode registry to the rocksdb repo (see {!persist_nds}), so the
      marker doubles as the key from which the NDS handle is reconstructed on
      every checkout. *)
module Dual_context :
  Context_sigs.S
    with type repo = repo
     and type state = Dual_state.state
     and type mut_state = Dual_state.mut_state
     and type hash = Irmin_context.hash = struct
  type nonrec repo = repo

  type state = Dual_state.state

  type mut_state = Dual_state.mut_state

  type hash = Irmin_context.hash

  type nonrec 'a index = ('a, repo) Context_sigs.index

  type nonrec 'a t = ('a, repo, mut_state) Context_sigs.t

  let impl_name = "Irmin+NDS"

  let equality_witness : (repo, state, mut_state) Context_sigs.equality_witness
      =
    ( Context_sigs.Equality_witness.make (),
      Context_sigs.Equality_witness.make (),
      Context_sigs.Equality_witness.make () )

  let to_imm = Dual_state.to_imm

  let from_imm = Dual_state.from_imm

  let readonly_state = Dual_state.readonly

  (** Project the Irmin half of an index, preserving the access mode. *)
  let irmin_index (i : 'a index) : ('a, Irmin_context.repo) Context_sigs.index =
    {Context_sigs.path = i.path; repo = i.repo.irmin}

  (* The path the rollup node's context stores the PVM state under —
       same as [Irmin_context.PVMState.key]. *)
  let pvm_state_key = ["pvm_state"]

  (** The NDS handle of the [/pvm/nds_hash] marker under [prefix] in [tree]. *)
  let restore_nds ?(prefix = []) nds_repo tree =
    let open Lwt.Syntax in
    let+ marker =
      Irmin_context.Tree.find tree (prefix @ Dual_state.nds_hash_path)
    in
    Option.map (checkout_nds nds_repo) marker

  (* TODO: https://linear.app/tezos/issue/L2-1990
     [create_nds_repo] ignores [mode]: the disk API has no read-only entry. *)
  let load ~cache_size mode path =
    let open Lwt_result_syntax in
    let* irmin_index = Irmin_context.load ~cache_size mode path in
    Lwt.catch
      (fun () ->
        let nds_path = Filename.concat path "nds" in
        (* [Repo.create] does not create the directory (the underlying
           rocksdb [DirectoryManager] opens an existing one), so a fresh
           data dir needs it created here first. *)
        let*! () = Lwt_utils_unix.create_dir nds_path in
        let nds = create_nds_repo nds_path in
        return {Context_sigs.path; repo = {irmin = irmin_index.repo; nds}})
      (fun exn ->
        let*! () = Irmin_context.close irmin_index in
        Lwt.reraise exn)

  let index (ctxt : 'a t) = ctxt.index

  (* The NDS repo exposes no close; closing the Irmin index is the
       only teardown there is. *)
  let close i = Irmin_context.close (irmin_index i)

  let readonly (i : [> `Read] index) = (i :> [`Read] index)

  let checkout (i : 'a index) hash =
    let open Lwt.Syntax in
    let* irmin_ctxt = Irmin_context.checkout (irmin_index i) hash in
    match irmin_ctxt with
    | None -> Lwt.return_none
    | Some irmin_ctxt ->
        let context_tree = Irmin_context.to_imm irmin_ctxt.state in
        let+ nds = restore_nds ~prefix:pvm_state_key i.repo.nds context_tree in
        Some
          {
            Context_sigs.index = i;
            state = Dual_state.create ~irmin:context_tree nds;
          }

  let empty (i : 'a index) : 'a t =
    let irmin_ctxt = Irmin_context.empty (irmin_index i) in
    let context_tree = Irmin_context.to_imm irmin_ctxt.state in
    {Context_sigs.index = i; state = Dual_state.create ~irmin:context_tree None}

  (** Persist the NDS half, then commit the Irmin half. *)
  let commit ?message (ctxt : [> `Write] t) =
    persist_nds ctxt.state ;
    Irmin_context.commit
      ?message
      {
        Context_sigs.index = irmin_index ctxt.index;
        state = Irmin_context.from_imm (Dual_state.irmin ctxt.state);
      }

  (* GC and split delegate to Irmin: pruning also removes the NDS markers. *)
  let is_gc_finished i = Irmin_context.is_gc_finished (irmin_index i)

  let cancel_gc i = Irmin_context.cancel_gc (irmin_index i)

  let split i = Irmin_context.split (irmin_index i)

  (* TODO: https://linear.app/tezos/issue/L2-1990
     Rocksdb does not reclaim the registry of a pruned commit. *)
  (* TODO: https://linear.app/tezos/issue/TZX-191
     The Irmin GC forks, and the child hangs when it drops a dead NDS state. *)
  let gc i ?callback hash = Irmin_context.gc (irmin_index i) ?callback hash

  let wait_gc_completion i = Irmin_context.wait_gc_completion (irmin_index i)

  let export_snapshot i hash ~path =
    Irmin_context.export_snapshot (irmin_index i) hash ~path

  let context_hash_of_hash = Irmin_context.context_hash_of_hash

  let hash_of_context_hash = Irmin_context.hash_of_context_hash

  module PVMState = struct
    type value = mut_state

    let empty () : value =
      Dual_state.create
        ~irmin:(Irmin_context.to_imm (Irmin_context.PVMState.empty ()))
        None

    (* The PVM state owns a copy of the NDS handle of the context. *)
    let find (ctxt : _ t) =
      let open Lwt.Syntax in
      let* pvm_tree =
        Irmin_context.Tree.find_tree (Dual_state.irmin ctxt.state) pvm_state_key
      in
      match pvm_tree with
      | None -> Lwt.return_none
      | Some pvm_tree ->
          if Dual_state.is_active ctxt.state then
            let s = Dual_state.to_imm ctxt.state in
            Lwt.return_some
              (Dual_state.from_imm {s with Dual_state.irmin = pvm_tree})
          else
            let+ nds = restore_nds ctxt.index.repo.nds pvm_tree in
            Some (Dual_state.create ~irmin:pvm_tree nds)

    let lookup (state : value) path =
      Irmin_context.Tree.find (Dual_state.irmin state) path

    (* The context adopts the NDS handle of [state] and its activation. *)
    let set (ctxt : _ t) (state : value) =
      let open Lwt.Syntax in
      let+ context_tree =
        Irmin_context.Tree.add_tree
          (Dual_state.irmin ctxt.state)
          pvm_state_key
          (Dual_state.irmin state)
      in
      Dual_state.replace ctxt.state ~by:state ~irmin:context_tree

    let cache_preference = Context_sigs.In_memory

    (* Persist the NDS half before committing the PVM-state tree, for the same
       ordering reason as {!Dual_context.commit}. *)
    let commit (i : [> `Write] index) (state : value) =
      persist_nds state ;
      Irmin_context.PVMState.commit
        (irmin_index i)
        (Irmin_context.from_imm (Dual_state.irmin state))

    let checkout (i : _ index) hash =
      let open Lwt.Syntax in
      let* pvm_tree = Irmin_context.PVMState.checkout (irmin_index i) hash in
      match pvm_tree with
      | None -> Lwt.return_none
      | Some pvm_tree ->
          let pvm_tree = Irmin_context.to_imm pvm_tree in
          let+ nds = restore_nds i.repo.nds pvm_tree in
          Some (Dual_state.create ~irmin:pvm_tree nds)
  end

  module Internal_for_tests = struct
    let get_a_tree key : state Lwt.t =
      let open Lwt.Syntax in
      let+ tree = Irmin_context.Internal_for_tests.get_a_tree key in
      ({irmin = tree; nds = Dual_state.Inactive} : Dual_state.state)
  end
end

module Wrapper = Context.Wrapper.Make (Dual_context)

let make_empty_nds (i : _ Dual_context.index) () =
  Octez_riscv_nds_common.Nds.wrap
    Octez_riscv_nds_disk.Normal_tag
    (module Octez_riscv_nds_disk.Normal)
    (Octez_riscv_nds_disk.Normal.Registry.create i.repo.nds)

let irmin_context (ctxt : ([`Read | `Write], repo) Context_sigs.raw_index) :
    Wasm_2_0_0_irmin_state.context =
  {Context_sigs.path = ctxt.path; repo = ctxt.repo.irmin}

module Make_machine (P : Tezos_scoru_wasm_fast.Pvm.Params) :
  Tezos_scoru_wasm.Wasm_pvm_sig.S
    with type state = Dual_state.state
     and type proof = Dual_state.proof
     and type context = ([`Read | `Write], repo) Context_sigs.raw_index = struct
  module Fast = Tezos_scoru_wasm_fast.Pvm.Make_pvm (P) (Dual_state)

  include (
    Fast :
      Tezos_scoru_wasm.Wasm_pvm_sig.S
        with type state = Dual_state.state
         and type proof = Dual_state.proof
         and type context := Wasm_2_0_0_irmin_state.context)

  type context = ([`Read | `Write], repo) Context_sigs.raw_index

  (* The NDS session uses the live handle, so the Irmin half suffices. *)
  let produce_proof (ctxt : context) state step =
    Fast.produce_proof (irmin_context ctxt) state step
end
