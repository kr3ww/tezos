(*****************************************************************************)
(*                                                                           *)
(* SPDX-License-Identifier: MIT                                              *)
(* SPDX-FileCopyrightText: 2025-2026 Nomadic Labs <contact@nomadic-labs.com> *)
(*                                                                           *)
(*****************************************************************************)

(** In-memory instantiation of {!Tezos_smart_rollup_wasm_dual_state}:
    applies the functor to the in-memory Irmin durable
    ({!Tezos_smart_rollup_wasm_in_memory.State_in_memory}) and an NDS
    backend over {!Octez_riscv_nds_memory}.

    See {!Tezos_smart_rollup_wasm_dual_state} for the proof model and
    soundness. This module supplies the backend and exports the
    specialised {!Dual_state} and {!wasm_pvm_machine}. *)

module In_memory_backend :
  Tezos_smart_rollup_wasm_dual_state.NDS_BACKEND
    with module Proof = Octez_riscv_nds_memory.Proof

module Irmin : sig
  include module type of Tezos_smart_rollup_wasm_in_memory.State_in_memory

  val find_value : state -> string list -> bytes option Lwt.t

  val set_value : state -> string list -> bytes -> state Lwt.t
end

module Dual_state : module type of struct
  open Tezos_smart_rollup_wasm_dual_state.Make (Irmin) (In_memory_backend)

  include Dual_state
end

(** [Tezos_smart_rollup_wasm_dual_state.Make.wasm_pvm_machine_dual] with
    the in-memory activation factory
    ({!Octez_riscv_nds_memory.make_empty_normal_nds}). The NDS backend of
    this instantiation is the in-memory one, so it can use only this
    factory.

    It replaces {!Tezos_smart_rollup_wasm_in_memory.wasm_pvm_machine}
    directly: same signature, dual state. That machine has
    [make_empty_nds = None], so it fails with [failwith] when the kernel
    originates the NDS. This machine accepts the origination: the storage
    becomes [Dual], and the state becomes [Active]. *)
val wasm_pvm_machine :
  config:Tezos_scoru_wasm.Wasm_pvm_config.t ->
  (module Tezos_scoru_wasm.Wasm_pvm_sig.S
     with type context = Dual_state.context
      and type state = Dual_state.state
      and type proof = Dual_state.proof)
