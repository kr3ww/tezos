(*****************************************************************************)
(*                                                                           *)
(* SPDX-License-Identifier: MIT                                              *)
(* SPDX-FileCopyrightText: 2022-2024 TriliTech <contact@trili.tech>          *)
(* SPDX-FileCopyrightText: 2026 Nomadic Labs <contact@nomadic-labs.com>      *)
(* SPDX-FileCopyrightText: 2026 Functori, <contact@functori.com>             *)
(*                                                                           *)
(*****************************************************************************)

(** The WASM PVM over {!Wasm_2_0_0_irmin_state} and the on-disk NDS backend. *)

(** The dual PVM state and its composite proof. *)
module Dual_state : sig
  (** The NDS handle that a running step uses. *)
  type step_handle

  (** [Inactive] before activation, [Active] after it; a step sees [In_step]. *)
  type nds_state =
    | Inactive
    | Active of Octez_riscv_nds_common.Nds.Snapshot.t
    | In_step of step_handle

  (** Durable path of the NDS marker, relative to the PVM state root. *)
  val nds_hash_path : string list

  (** The Irmin durable tree paired with the NDS activation tag. *)
  type state = {irmin : Wasm_2_0_0_irmin_state.state; nds : nds_state}

  (** The only holder of a writeable NDS handle, shared by its aliases. *)
  type mut_state

  (** [create ~irmin nds] takes ownership of [nds]: no other value holds it. *)
  val create :
    irmin:Wasm_2_0_0_irmin_state.state ->
    Octez_riscv_nds_common.Nds.t option ->
    mut_state

  (** The Irmin half of a mutable state. *)
  val irmin : mut_state -> Wasm_2_0_0_irmin_state.state

  (** [true] when the NDS of the mutable state is activated. *)
  val is_active : mut_state -> bool

  (** [share m ~irmin] shares the NDS handle of [m] with the tree [irmin]. *)
  val share : mut_state -> irmin:Wasm_2_0_0_irmin_state.state -> mut_state

  (** An alias that {!run_step} refuses. *)
  val readonly : mut_state -> mut_state

  (** [replace m ~by ~irmin] makes [m] an alias of [by] with tree [irmin]. *)
  val replace :
    mut_state -> by:mut_state -> irmin:Wasm_2_0_0_irmin_state.state -> unit

  (** [persist m] makes the registry of [m] durable. *)
  val persist : mut_state -> unit

  (** [run_step m step] runs [step] on the handle of [m], then installs it. *)
  val run_step : mut_state -> (state -> (state * 'a) Lwt.t) -> 'a Lwt.t

  (** [to_imm m] is a snapshot of [m]. *)
  val to_imm : mut_state -> state

  (** [from_imm s] is a new mutable state that owns a copy of [s]. *)
  val from_imm : state -> mut_state

  (** The storage half of the dual-state encoder. *)
  module Encoding_runner : sig
    val decode_storage :
      state -> Tezos_scoru_wasm.Wasm_pvm_state.Internal_state.pvm_storage Lwt.t

    val encode_storage :
      Tezos_scoru_wasm.Wasm_pvm_state.Internal_state.pvm_storage ->
      state ->
      state Lwt.t
  end

  module Internal_for_tests : sig
    (** The registry hash of a mutable state, [None] before activation. *)
    val registry_hash : mut_state -> bytes option
  end

  (** Per-step composite proof: an Irmin proof of the durable transition plus,
      post-activation, an NDS proof of the step's host-function operations. *)
  type proof
end

(** Opaque handle to the dual context backend's storage: the Irmin repository
    plus the rocksdb NDS repository, opened side by side by
    {!Dual_context.load}. *)
type repo

(** Context backend over [Irmin + NDS]. Delegates all storage work and hashing
    to {!Irmin_context} on the Irmin half — the [/pvm/nds_hash] marker stamped
    by the dual-state encoder makes the Irmin tree commit to the NDS half, so
    hashes, commits and GC are exactly the Irmin ones — and reconstructs the
    NDS handle from that marker on every checkout. *)
module Dual_context :
  Context_sigs.S
    with type repo = repo
     and type state = Dual_state.state
     and type mut_state = Dual_state.mut_state
     and type hash = Irmin_context.hash

(** The node-context wrapper of {!Dual_context}. *)
module Wrapper :
  Context.Wrapper.S
    with type repo = repo
     and type state = Dual_state.state
     and type mut_state = Dual_state.mut_state

(** A fresh empty [Normal] handle on the rocksdb repository of [index]. *)
val make_empty_nds :
  _ Dual_context.index -> unit -> Octez_riscv_nds_common.Nds.t

val irmin_context :
  ([`Read | `Write], repo) Context_sigs.raw_index ->
  Wasm_2_0_0_irmin_state.context

(** The fast dual-state machine. Proofs are [Irmin_only] until NDS starts. *)
module Make_machine (P : Tezos_scoru_wasm_fast.Pvm.Params) :
  Tezos_scoru_wasm.Wasm_pvm_sig.S
    with type state = Dual_state.state
     and type proof = Dual_state.proof
     and type context = ([`Read | `Write], repo) Context_sigs.raw_index
