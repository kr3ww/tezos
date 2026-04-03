(*****************************************************************************)
(*                                                                           *)
(* SPDX-License-Identifier: MIT                                              *)
(* SPDX-FileCopyrightText: 2022-2023 TriliTech <contact@trili.tech>          *)
(* SPDX-FileCopyrightText: 2022 Marigold <contact@marigold.dev>              *)
(* SPDX-FileCopyrightText: 2025 Nomadic Labs <contact@nomadic-labs.com>      *)
(*                                                                           *)
(*****************************************************************************)

(** In-memory state backend for the WASM PVM, backed by
    {!Tezos_context_memory.Context_binary}.

    This module provides the tree-based state representation and proof
    machinery needed to run and verify the WASM PVM without an on-disk
    Irmin context. *)

(** In-memory state implementation satisfying {!Wasm_pvm_sig.STATE_PROOF}.

    Uses {!Tezos_context_memory.Context_binary} as the underlying tree
    backend, providing proof production and verification over binary
    Merkle trees.

    The proof type is a composite: [Irmin_proof] for ticks at protocol
    versions below [VExperimental], and [Dual_proof] when an NDS
    backend is active. Both variants carry an Irmin Merkle tree proof;
    [Dual_proof] additionally carries an {!Tezos_scoru_wasm.Nds_proof.nds_proof}. *)
module State_in_memory : sig
  include
    Tezos_scoru_wasm.Wasm_pvm_sig.STATE_PROOF
      with type context = Tezos_context_memory.Context_binary.t
       and type state = Tezos_context_memory.Context_binary.tree

  (** The Irmin Merkle tree proof type used as a component of {!proof}. *)
  type irmin_proof =
    Tezos_context_memory.Context_binary.Proof.tree
    Tezos_context_memory.Context_binary.Proof.t
end

(** NDS proof helpers for the in-memory implementation.

    This module provides the [nds_state] record and proof production /
    verification helpers that orchestrate the NDS prove and verify
    backends. It is the only call site that knows about
    {!Octez_riscv_nds_memory.Prove} and {!Octez_riscv_nds_memory.Verify}.

    The PVM ({!Tezos_scoru_wasm}) is NOT modified; all proof mode
    logic lives here. *)
module Nds_proof_helpers : sig
  module Nds_memory = Octez_riscv_nds_memory

  (** State maintained alongside [pvm_state] for NDS proof support.

      Invariant: [nds] and [registry] refer to the same underlying
      Rust registry handle. [nds] is injected into [pvm_state.storage]
      as [Dual {durable; nds}]; [registry] is used directly by proof
      production without unwrapping the existential. *)
  type nds_state = {
    nds : Tezos_scoru_wasm.Nds.t;
    registry : Nds_memory.Normal.Registry.t;
  }

  (** [create_nds_state ()] allocates a fresh NDS registry. *)
  val create_nds_state : unit -> nds_state tzresult

  (** [inject_nds_into_pvm_state nds_state pvm_state] upgrades
      [pvm_state.storage] to [Dual {durable; nds = nds_state.nds}],
      preserving the existing [durable]. *)
  val inject_nds_into_pvm_state :
    nds_state ->
    Tezos_scoru_wasm.Wasm_pvm_state.Internal_state.pvm_state ->
    Tezos_scoru_wasm.Wasm_pvm_state.Internal_state.pvm_state

  (** [produce_dual_proof context tree nds_state step] produces a
      [Dual_proof] by running [step] under NDS prove mode and combining
      the Irmin and NDS proofs.

      TODO: https://gitlab.com/tezos/tezos/-/issues/TZX-113
      Full implementation requires Rust prove stubs. *)
  val produce_dual_proof :
    State_in_memory.context ->
    State_in_memory.state ->
    nds_state ->
    (State_in_memory.state -> (State_in_memory.state * 'a) Lwt.t) ->
    (State_in_memory.proof * 'a) option Lwt.t

  (** [verify_dual_proof irmin_pf nds_pf step] verifies a [Dual_proof]
      by verifying the Irmin and NDS components.

      TODO: https://gitlab.com/tezos/tezos/-/issues/TZX-113
      NDS verification requires Rust verify stubs. *)
  val verify_dual_proof :
    State_in_memory.irmin_proof ->
    Tezos_scoru_wasm.Nds_proof.nds_proof ->
    (State_in_memory.state -> (State_in_memory.state * 'a) Lwt.t) ->
    (State_in_memory.state * 'a) option Lwt.t
end

(** Full WASM PVM machine instantiated over {!State_in_memory}. *)
module Wasm_pvm_in_memory :
  Tezos_scoru_wasm.Wasm_pvm_sig.S
    with type context = State_in_memory.context
     and type state = State_in_memory.state
     and type proof = State_in_memory.proof
