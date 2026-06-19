(*****************************************************************************)
(*                                                                           *)
(* Open Source License                                                       *)
(* Copyright (c) 2022-2024 TriliTech <contact@trili.tech>                    *)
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

open Protocol
open Alpha_context

module type TreeS =
  Tezos_context_sigs.Context.TREE
    with type key = string list
     and type value = bytes
     and type t := unit

module Make_wrapped_tree (Tree : TreeS) :
  Tezos_tree_encoding.TREE with type tree = Tree.tree = struct
  type Tezos_tree_encoding.tree_instance += PVM_tree of Tree.tree

  include Tree

  let select = function
    | PVM_tree t -> t
    | _ -> raise Tezos_tree_encoding.Incorrect_tree_type

  let wrap t = PVM_tree t
end

(** This module manifests the proof format used by the Wasm PVM as defined by
    the Layer 1 implementation for it.

    It is imperative that this is aligned with the protocol's implementation.
*)
module Wasm_2_0_0_proof_format = struct
  include
    Irmin_context.Proof
      (struct
        include Sc_rollup.State_hash

        let of_context_hash = Sc_rollup.State_hash.context_hash_to_state_hash
      end)
      (struct
        let proof_encoding =
          Tezos_context_merkle_proof_encoding.Merkle_proof_encoding.V2.Tree2
          .tree_proof_encoding
      end)

  type context = Irmin_context.rw_index

  let proof_start_state = proof_before

  let proof_stop_state = proof_after

  module Wrapped_tree = Make_wrapped_tree (Irmin_context.Tree)
  include Tezos_scoru_wasm.Tree_state.Make (Wrapped_tree)

  let empty_state () = Irmin_context.Tree.empty ()

  let state_hash tree = hash_tree tree |> Lwt.return
end

(** Durable part of the storage of this PVM. *)
module type Durable_state = sig
  type state

  (** [value_length state key] returns the length of data stored
        for the [key] in the durable storage of the PVM state [state], if any. *)
  val value_length : state -> string -> int64 option Lwt.t

  (** [lookup state key] returns the data stored
        for the [key] in the durable storage of the PVM state [state], if any. *)
  val lookup : state -> string -> bytes option Lwt.t

  (** [subtrees state key] returns subtrees
        for the [key] in the durable storage of the PVM state [state].
        Empty list in case if path doesn't exist. *)
  val list : state -> string -> string list Lwt.t

  module Tree_encoding_runner :
    Tezos_tree_encoding.Runner.S with type tree = state
end

module Make_durable_state
    (T : Tezos_tree_encoding.TREE with type tree = Irmin_context.tree) :
  Durable_state with type state = T.tree = struct
  module State = Tezos_scoru_wasm.Tree_state.Make (T)
  module Tree_encoding_runner = Tezos_tree_encoding.Runner.Make (T)

  type state = T.tree

  let decode_durable tree = State.Encoding_runner.decode_durable_storage tree

  let value_length tree key_str =
    let open Lwt_syntax in
    let key = Tezos_scoru_wasm.Durable.key_of_string_exn key_str in
    let* durable = decode_durable tree in
    let+ res_opt = Tezos_scoru_wasm.Durable.find_value durable key in
    Option.map Tezos_lazy_containers.Chunked_byte_vector.length res_opt

  let lookup tree key_str =
    let open Lwt_syntax in
    let key = Tezos_scoru_wasm.Durable.key_of_string_exn key_str in
    let* durable = decode_durable tree in
    let* res_opt = Tezos_scoru_wasm.Durable.find_value durable key in
    match res_opt with
    | None -> return_none
    | Some v ->
        let+ bts = Tezos_lazy_containers.Chunked_byte_vector.to_bytes v in
        Some bts

  let list tree key_str =
    let open Lwt_syntax in
    let key = Tezos_scoru_wasm.Durable.key_of_string_exn key_str in
    let* durable = decode_durable tree in
    Tezos_scoru_wasm.Durable.list durable key
end

module Durable_state = Make_durable_state (Wasm_2_0_0_proof_format.Wrapped_tree)

type unsafe_patch =
  | Increase_max_nb_ticks of int64
  | Patch_durable_storage of {key : string; value : string}
  | Patch_PVM_version of {version : Tezos_scoru_wasm.Wasm_pvm_state.version}

(* FIXME: https://linear.app/tezos/issue/L2-1427
   Inert placeholder keeping this protocol single-storage: the empty
   config leaves the [Nds_host_functions] gate closed, so NDS never
   activates. *)
module Fast_pvm_params = Tezos_scoru_wasm_fast.Pvm.Default_params

module Wasm_fast_pvm_machine :
  Tezos_scoru_wasm.Wasm_pvm_sig.S
    with type context = Wasm_2_0_0_proof_format.context
     and type state = Wasm_2_0_0_proof_format.state
     and type proof = Wasm_2_0_0_proof_format.proof =
  Tezos_scoru_wasm_fast.Pvm.Make_pvm (Fast_pvm_params) (Wasm_2_0_0_proof_format)

module Wasm_pvm_on_disk :
  Sc_rollup.Wasm_2_0_0PVM.S
    with type context = Wasm_2_0_0_proof_format.context
     and type state = Wasm_2_0_0_proof_format.state
     and type proof = Wasm_2_0_0_proof_format.proof =
Sc_rollup.Wasm_2_0_0PVM.Make_pvm (struct
  include Wasm_fast_pvm_machine

  let compute_step =
    compute_step ~wasm_entrypoint:Tezos_scoru_wasm.Constants.wasm_entrypoint
end)

module Impl : Pvm_sig.S with type Unsafe_patches.t = unsafe_patch = struct
  include Wasm_pvm_on_disk

  type repo = Irmin_context.repo

  module Ctxt_wrapper = Context_wrapper.Irmin

  let kind = Sc_rollup.Kind.Wasm_2_0_0

  let new_dissection = Game_helpers.Wasm.new_dissection

  module Inspect_durable_state = struct
    let lookup state keys =
      let key = "/" ^ String.concat "/" keys in
      Durable_state.lookup state key
  end

  let string_of_status : status -> string = function
    | Waiting_for_input_message -> "Waiting for input message"
    | Waiting_for_reveal (Sc_rollup.Reveal_raw_data hash) ->
        Format.asprintf
          "Waiting for preimage reveal %a"
          Sc_rollup_reveal_hash.pp
          hash
    | Waiting_for_reveal Sc_rollup.Reveal_metadata -> "Waiting for metadata"
    | Waiting_for_reveal (Sc_rollup.Request_dal_page page_id) ->
        Format.asprintf "Waiting for page data %a" Dal.Page.pp page_id
    | Waiting_for_reveal Sc_rollup.Reveal_dal_parameters ->
        "Waiting for DAL parameters"
    | Computing -> "Computing"
    | Waiting_for_reveal (Request_adal_page _) ->
        (* ADAL/FIXME: https://gitlab.com/tezos/tezos/-/milestones/410

           To be implemented. *)
        assert false

  let eval_many ?(check_invalid_kernel = true) ?(fallback_to_slow_vm = true)
      ~reveal_builtins ~write_debug ~is_reveal_enabled:_ =
    Wasm_fast_pvm_machine.compute_step_many
      ~wasm_entrypoint:Tezos_scoru_wasm.Constants.wasm_entrypoint
      ~reveal_builtins
      ~write_debug
      ~hooks:
        (Wasm_2_0_0_utilities.hooks ~check_invalid_kernel ~fallback_to_slow_vm)

  (** WASM PVM Mutable API works by holding a reference to an immutable state
      and wrapping all immutable functionality around the reference *)
  module Mutable_state :
    Pvm_sig.MUTABLE_STATE_S
      with type hash = hash
       and type repo = repo
       and type status = status
       and type t = Ctxt_wrapper.mut_state = struct
    include Irmin_context.PVMState

    type t = state ref

    type hash = Sc_rollup.State_hash.t

    type repo = Irmin_context.repo

    type nonrec status = status

    let get_tick state = get_tick !state

    let state_hash state = state_hash !state

    let get_current_level state =
      let open Lwt_syntax in
      let+ level = get_current_level !state in
      Option.map Raw_level.to_int32 level

    let get_outbox level state =
      get_outbox (Raw_level.of_int32_exn level) !state

    let get_status ~is_reveal_enabled state =
      get_status ~is_reveal_enabled !state

    let set_initial_state ~empty =
      let open Lwt_syntax in
      let+ state = initial_state ~empty:!empty in
      empty := state

    let install_boot_sector state boot_sector =
      let open Lwt_syntax in
      let+ new_state = install_boot_sector !state boot_sector in
      state := new_state

    let is_input_state ~is_reveal_enabled state =
      is_input_state ~is_reveal_enabled !state

    let set_input input state =
      let open Lwt_syntax in
      let* imm_state = set_input input !state in
      state := imm_state ;
      return_unit

    let eval_many ?check_invalid_kernel ?fallback_to_slow_vm ~reveal_builtins
        ~write_debug ~is_reveal_enabled ?stop_at_snapshot ~max_steps mut_state =
      let open Lwt_syntax in
      let* imm_state, steps =
        eval_many
          ?check_invalid_kernel
          ?fallback_to_slow_vm
          ~reveal_builtins
          ~write_debug
          ~is_reveal_enabled
          ?stop_at_snapshot
          ~max_steps
          !mut_state
      in
      mut_state := imm_state ;
      return steps

    module Inspect_durable_state = struct
      let lookup state keys = Inspect_durable_state.lookup !state keys
    end

    module Internal_for_tests = struct
      let insert_failure state =
        let open Lwt_syntax in
        let* imm_state = Internal_for_tests.insert_failure !state in
        state := imm_state ;
        return_unit
    end
  end

  module Unsafe_patches = struct
    type t = unsafe_patch

    let of_patch (p : Pvm_patches.unsafe_patch) =
      match p with
      | Increase_max_nb_ticks max_nb_ticks ->
          Ok (Increase_max_nb_ticks max_nb_ticks)
      | Patch_durable_storage {key; value} ->
          Ok (Patch_durable_storage {key; value})
      | Patch_PVM_version {version} -> (
          let version_opt =
            Tezos_scoru_wasm.Wasm_pvm_state.version_of_string version
          in
          match version_opt with
          | Some version -> Ok (Patch_PVM_version {version})
          | None ->
              invalid_arg
                (Format.sprintf
                   "Unsafe patch: unknown WASM PVM version %s"
                   version))

    let apply state unsafe_patch =
      let open Lwt_syntax in
      match unsafe_patch with
      | Increase_max_nb_ticks max_nb_ticks ->
          let* registered_max_nb_ticks =
            Wasm_fast_pvm_machine.Unsafe.get_max_nb_ticks state
          in
          let max_nb_ticks = Z.of_int64 max_nb_ticks in
          if Z.Compare.(max_nb_ticks < registered_max_nb_ticks) then
            Format.ksprintf
              invalid_arg
              "Decreasing tick limit of WASM PVM from %s to %s is not allowed"
              (Z.to_string registered_max_nb_ticks)
              (Z.to_string max_nb_ticks) ;
          Wasm_fast_pvm_machine.Unsafe.set_max_nb_ticks max_nb_ticks state
      | Patch_durable_storage {key; value} ->
          Wasm_fast_pvm_machine.Unsafe.durable_set ~key ~value state
      | Patch_PVM_version {version} ->
          Wasm_fast_pvm_machine.Unsafe.set_pvm_version ~version state

    let apply_mutable state patch =
      let open Lwt_syntax in
      let+ patched_state = apply !state patch in
      state := patched_state
  end
end

include Impl

(* FIXME: https://linear.app/tezos/issue/L2-1427
   Currently unused: nothing instantiates this PVM yet.  It reuses
   {!Fast_pvm_params} (empty config, no activation factory), so the
   [Nds_host_functions] gate stays closed and NDS never activates;
   wiring the node to open the dual context backend and pass a live
   activation factory is the remaining work. *)

(** Dual-storage instantiation of the WASM PVM: the existing protocol
    Irmin durable {!Wasm_2_0_0_proof_format} paired with the on-disk NDS
    backend, through the generic dual-state functor.  Reusing
    {!Wasm_2_0_0_proof_format} as the Irmin half means there is no second
    Irmin backend to keep aligned with the protocol's proof format.

    The node-facing [state] is the dual pair
    [Irmin_context.tree * Dual_state.nds_state]; the context backend
    {!Impl_two_state.Dual_context} wraps {!Irmin_context} (which does all
    the storage work) and reconstructs the NDS half from the
    [/pvm/nds_hash] marker on checkout.  The rocksdb repository holding
    the [Normal]-mode registries is part of the context backend's [repo]
    handle, opened by [Dual_context.load] alongside the Irmin index. *)
module Impl_two_state : Pvm_sig.S with type Unsafe_patches.t = unsafe_patch =
struct
  (** The protocol's Irmin durable, extended with the [/pvm/nds_hash]
      marker accessors the dual-state functor needs. *)
  module Irmin = struct
    include Wasm_2_0_0_proof_format

    let find_value = Irmin_context.Tree.find

    let set_value = Irmin_context.Tree.add
  end

  module Dual =
    Tezos_smart_rollup_wasm_dual_state.Make
      (Irmin)
      (Tezos_smart_rollup_nds_on_disk.Backend)
  module Dual_state = Dual.Dual_state

  type repo = {
    irmin : Irmin_context.repo;
    nds : Tezos_smart_rollup_nds_on_disk.repo;
  }

  (** Context backend over [Irmin + NDS].  Delegates all storage work to
      {!Irmin_context} on the Irmin half of the state — the state hash,
      commits and checkouts are exactly the Irmin ones, since the
      [/pvm/nds_hash] marker (stamped by the dual-state encoder, which
      also commits the registry to the rocksdb repo) makes the Irmin
      tree commit to the NDS half.  The NDS handle is reconstructed from
      that marker on every checkout. *)
  module Dual_context :
    Context_sigs.S
      with type repo = repo
       and type state = Dual_state.state
       and type mut_state = Dual_state.state ref
       and type hash = Irmin_context.hash = struct
    type nonrec repo = repo

    type state = Dual_state.state

    type mut_state = state ref

    type hash = Irmin_context.hash

    type nonrec 'a index = ('a, repo) Context_sigs.index

    type nonrec 'a t = ('a, repo, mut_state) Context_sigs.t

    let impl_name = "Irmin+NDS"

    let equality_witness :
        (repo, state, mut_state) Context_sigs.equality_witness =
      ( Context_sigs.Equality_witness.make (),
        Context_sigs.Equality_witness.make (),
        Context_sigs.Equality_witness.make () )

    let to_imm = ( ! )

    let from_imm = ref

    (** Project the Irmin half of an index, preserving the access mode. *)
    let irmin_index (i : 'a index) : ('a, Irmin_context.repo) Context_sigs.index
        =
      {Context_sigs.path = i.path; repo = i.repo.irmin}

    (* The path the rollup node's context stores the PVM state under —
       same as [Irmin_context.PVMState.key]. *)
    let pvm_state_key = ["pvm_state"]

    (** Reconstruct the {!Dual_state.nds_state} half from the
        [/pvm/nds_hash] marker found under [prefix] in [tree]: absent
        marker is a pre-activation state; a present marker is the
        rocksdb commit id the dual-state encoder committed, checked out
        from [nds_repo]. *)
    let restore_nds ?(prefix = []) nds_repo tree =
      let open Lwt.Syntax in
      let+ marker =
        Irmin_context.Tree.find tree (prefix @ Dual_state.nds_hash_path)
      in
      match marker with
      | None -> Dual_state.Inactive
      | Some commit_id ->
          Dual_state.Active
            (Tezos_smart_rollup_nds_on_disk.checkout_nds nds_repo commit_id)

    let load ~cache_size mode path =
      let open Lwt_result_syntax in
      let+ irmin_index = Irmin_context.load ~cache_size mode path in
      let nds =
        Tezos_smart_rollup_nds_on_disk.create_repo (Filename.concat path "nds")
      in
      {Context_sigs.path; repo = {irmin = irmin_index.repo; nds}}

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
          let+ nds =
            restore_nds ~prefix:pvm_state_key i.repo.nds context_tree
          in
          Some {Context_sigs.index = i; state = ref (context_tree, nds)}

    let empty (i : 'a index) : 'a t =
      let irmin_ctxt = Irmin_context.empty (irmin_index i) in
      let context_tree = Irmin_context.to_imm irmin_ctxt.state in
      {Context_sigs.index = i; state = ref (context_tree, Dual_state.Inactive)}

    (** Commit the Irmin half: the dual-state encoder already persisted
        the registry to the rocksdb repo and stamped its commit id into
        the tree when the state was encoded, so the Irmin commit is the
        only outstanding write. *)
    let commit ?message (ctxt : [> `Write] t) =
      let context_tree, _nds = !(ctxt.state) in
      Irmin_context.commit
        ?message
        {
          Context_sigs.index = irmin_index ctxt.index;
          state = Irmin_context.from_imm context_tree;
        }

    (* TODO: https://linear.app/tezos/issue/L2-1427
       GC, split and snapshot export only cover the Irmin half; the
       rocksdb NDS repo grows unboundedly until it gets its own GC.
    *)
    let is_gc_finished i = Irmin_context.is_gc_finished (irmin_index i)

    let cancel_gc i = Irmin_context.cancel_gc (irmin_index i)

    let split i = Irmin_context.split (irmin_index i)

    let gc i ?callback hash = Irmin_context.gc (irmin_index i) ?callback hash

    let wait_gc_completion i = Irmin_context.wait_gc_completion (irmin_index i)

    let export_snapshot i hash ~path =
      Irmin_context.export_snapshot (irmin_index i) hash ~path

    let context_hash_of_hash = Irmin_context.context_hash_of_hash

    let hash_of_context_hash = Irmin_context.hash_of_context_hash

    module PVMState = struct
      type value = mut_state

      let empty () =
        ref
          ( Irmin_context.to_imm (Irmin_context.PVMState.empty ()),
            Dual_state.Inactive )

      let find (ctxt : _ t) =
        let open Lwt.Syntax in
        let context_tree, _nds = !(ctxt.state) in
        let* pvm_tree =
          Irmin_context.Tree.find_tree context_tree pvm_state_key
        in
        match pvm_tree with
        | None -> Lwt.return_none
        | Some pvm_tree ->
            let+ nds = restore_nds ctxt.index.repo.nds pvm_tree in
            Some (ref (pvm_tree, nds))

      let lookup (state : value) path =
        let pvm_tree, _nds = !state in
        Irmin_context.Tree.find pvm_tree path

      let set (ctxt : _ t) (state : value) =
        let open Lwt.Syntax in
        let context_tree, _nds = !(ctxt.state) in
        let pvm_tree, nds = !state in
        let+ context_tree =
          Irmin_context.Tree.add_tree context_tree pvm_state_key pvm_tree
        in
        ctxt.state := (context_tree, nds)

      let cache_preference = Context_sigs.In_memory

      let commit (i : [> `Write] index) (state : value) =
        let pvm_tree, _nds = !state in
        Irmin_context.PVMState.commit
          (irmin_index i)
          (Irmin_context.from_imm pvm_tree)

      let checkout (i : _ index) hash =
        let open Lwt.Syntax in
        let* pvm_tree = Irmin_context.PVMState.checkout (irmin_index i) hash in
        match pvm_tree with
        | None -> Lwt.return_none
        | Some pvm_tree ->
            let pvm_tree = Irmin_context.to_imm pvm_tree in
            let+ nds = restore_nds i.repo.nds pvm_tree in
            Some (ref (pvm_tree, nds))
    end

    module Internal_for_tests = struct
      let get_a_tree key =
        let open Lwt.Syntax in
        let+ tree = Irmin_context.Internal_for_tests.get_a_tree key in
        (tree, Dual_state.Inactive)
    end
  end

  module Ctxt_wrapper = Context.Wrapper.Make (Dual_context)

  module Wasm_fast_dual_machine :
    Tezos_scoru_wasm.Wasm_pvm_sig.S
      with type context = Wasm_2_0_0_proof_format.context
       and type state = Dual_state.state
       and type proof = Dual_state.proof =
    Tezos_scoru_wasm_fast.Pvm.Make_pvm (Fast_pvm_params) (Dual_state)

  module Wasm_dual_pvm :
    Sc_rollup.Wasm_2_0_0PVM.S
      with type context = ([`Read | `Write], repo) Context_sigs.raw_index
       and type state = Dual_state.state
       and type proof = Dual_state.proof =
  Sc_rollup.Wasm_2_0_0PVM.Make_pvm (struct
    include (
      Wasm_fast_dual_machine :
        Tezos_scoru_wasm.Wasm_pvm_sig.S
          with type state = Dual_state.state
           and type proof = Dual_state.proof
           and type context := Wasm_2_0_0_proof_format.context)

    (** The machine's proof context is the Irmin half of the dual
        context backend's [repo] handle: the NDS prove session needs no
        repository (it operates on the live handle carried by the
        state). *)
    type context = ([`Read | `Write], repo) Context_sigs.raw_index

    let produce_proof (ctxt : context) state step =
      Wasm_fast_dual_machine.produce_proof
        {Context_sigs.path = ctxt.path; repo = ctxt.repo.irmin}
        state
        step

    let compute_step =
      compute_step ~wasm_entrypoint:Tezos_scoru_wasm.Constants.wasm_entrypoint
  end)

  include Wasm_dual_pvm

  let kind = Sc_rollup.Kind.Wasm_2_0_0

  let new_dissection = Game_helpers.Wasm.new_dissection

  module Inspect_durable_state = struct
    let lookup (state : Dual_state.state) keys =
      let key = "/" ^ String.concat "/" keys in
      Durable_state.lookup (fst state) key
  end

  let string_of_status : status -> string = function
    | Waiting_for_input_message -> "Waiting for input message"
    | Waiting_for_reveal (Sc_rollup.Reveal_raw_data hash) ->
        Format.asprintf
          "Waiting for preimage reveal %a"
          Sc_rollup_reveal_hash.pp
          hash
    | Waiting_for_reveal Sc_rollup.Reveal_metadata -> "Waiting for metadata"
    | Waiting_for_reveal (Sc_rollup.Request_dal_page page_id) ->
        Format.asprintf "Waiting for page data %a" Dal.Page.pp page_id
    | Waiting_for_reveal Sc_rollup.Reveal_dal_parameters ->
        "Waiting for DAL parameters"
    | Computing -> "Computing"
    | Waiting_for_reveal (Request_adal_page _) ->
        (* ADAL/FIXME: https://gitlab.com/tezos/tezos/-/milestones/410

           To be implemented. *)
        assert false

  let eval_many ?(check_invalid_kernel = true) ?(fallback_to_slow_vm = true)
      ~reveal_builtins ~write_debug ~is_reveal_enabled:_ =
    Wasm_fast_dual_machine.compute_step_many
      ~wasm_entrypoint:Tezos_scoru_wasm.Constants.wasm_entrypoint
      ~reveal_builtins
      ~write_debug
      ~hooks:
        (Wasm_2_0_0_utilities.hooks ~check_invalid_kernel ~fallback_to_slow_vm)

  (** Mirror of {!Impl.Mutable_state} over the dual state: a reference
      to an immutable dual state, with all immutable functionality
      wrapped around the reference. *)
  module Mutable_state :
    Pvm_sig.MUTABLE_STATE_S
      with type hash = hash
       and type repo = repo
       and type status = status
       and type t = Ctxt_wrapper.mut_state = struct
    include Dual_context.PVMState

    type t = Dual_context.mut_state

    type hash = Sc_rollup.State_hash.t

    type nonrec repo = repo

    type nonrec status = status

    let get_tick state = get_tick !state

    let state_hash state = state_hash !state

    let get_current_level state =
      let open Lwt_syntax in
      let+ level = get_current_level !state in
      Option.map Raw_level.to_int32 level

    let get_outbox level state =
      get_outbox (Raw_level.of_int32_exn level) !state

    let get_status ~is_reveal_enabled state =
      get_status ~is_reveal_enabled !state

    let set_initial_state ~empty =
      let open Lwt_syntax in
      let+ state = initial_state ~empty:!empty in
      empty := state

    let install_boot_sector state boot_sector =
      let open Lwt_syntax in
      let+ new_state = install_boot_sector !state boot_sector in
      state := new_state

    let is_input_state ~is_reveal_enabled state =
      is_input_state ~is_reveal_enabled !state

    let set_input input state =
      let open Lwt_syntax in
      let* imm_state = set_input input !state in
      state := imm_state ;
      return_unit

    let eval_many ?check_invalid_kernel ?fallback_to_slow_vm ~reveal_builtins
        ~write_debug ~is_reveal_enabled ?stop_at_snapshot ~max_steps mut_state =
      let open Lwt_syntax in
      let* imm_state, steps =
        eval_many
          ?check_invalid_kernel
          ?fallback_to_slow_vm
          ~reveal_builtins
          ~write_debug
          ~is_reveal_enabled
          ?stop_at_snapshot
          ~max_steps
          !mut_state
      in
      mut_state := imm_state ;
      return steps

    module Inspect_durable_state = struct
      let lookup state keys = Inspect_durable_state.lookup !state keys
    end

    module Internal_for_tests = struct
      let insert_failure state =
        let open Lwt_syntax in
        let* imm_state = Internal_for_tests.insert_failure !state in
        state := imm_state ;
        return_unit
    end
  end

  module Unsafe_patches = struct
    type t = unsafe_patch

    let of_patch (p : Pvm_patches.unsafe_patch) =
      match p with
      | Increase_max_nb_ticks max_nb_ticks ->
          Ok (Increase_max_nb_ticks max_nb_ticks)
      | Patch_durable_storage {key; value} ->
          Ok (Patch_durable_storage {key; value})
      | Patch_PVM_version {version} -> (
          let version_opt =
            Tezos_scoru_wasm.Wasm_pvm_state.version_of_string version
          in
          match version_opt with
          | Some version -> Ok (Patch_PVM_version {version})
          | None ->
              invalid_arg
                (Format.sprintf
                   "Unsafe patch: unknown WASM PVM version %s"
                   version))

    let apply state unsafe_patch =
      let open Lwt_syntax in
      match unsafe_patch with
      | Increase_max_nb_ticks max_nb_ticks ->
          let* registered_max_nb_ticks =
            Wasm_fast_dual_machine.Unsafe.get_max_nb_ticks state
          in
          let max_nb_ticks = Z.of_int64 max_nb_ticks in
          if Z.Compare.(max_nb_ticks < registered_max_nb_ticks) then
            Format.ksprintf
              invalid_arg
              "Decreasing tick limit of WASM PVM from %s to %s is not allowed"
              (Z.to_string registered_max_nb_ticks)
              (Z.to_string max_nb_ticks) ;
          Wasm_fast_dual_machine.Unsafe.set_max_nb_ticks max_nb_ticks state
      | Patch_durable_storage {key; value} ->
          Wasm_fast_dual_machine.Unsafe.durable_set ~key ~value state
      | Patch_PVM_version {version} ->
          Wasm_fast_dual_machine.Unsafe.set_pvm_version ~version state

    let apply_mutable state patch =
      let open Lwt_syntax in
      let+ patched_state = apply !state patch in
      state := patched_state
  end
end
