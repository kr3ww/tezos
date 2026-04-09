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
    Merkle trees. *)
module State_in_memory :
  Tezos_scoru_wasm.Wasm_pvm_sig.STATE_PROOF
    with type context = Tezos_context_memory.Context_binary.t
     and type state = Tezos_context_memory.Context_binary.tree
     and type proof =
      Tezos_context_memory.Context_binary.Proof.tree
      Tezos_context_memory.Context_binary.Proof.t

(** Full WASM PVM machine instantiated over {!State_in_memory}. *)
module Wasm_pvm_in_memory :
  Tezos_scoru_wasm.Wasm_pvm_sig.S
    with type context = State_in_memory.context
     and type state = State_in_memory.state
     and type proof = State_in_memory.proof

(** NDS registry mode. The variant encodes which backend mode is
    active — [Normal] for regular execution, [Prove] during proof
    production, [Verify] during proof verification. *)
type registry =
  | Normal of Octez_riscv_nds_memory.Normal.Registry.t
  | Prove of Octez_riscv_nds_memory.Prove.Registry.t
  | Verify of Octez_riscv_nds_memory.Verify.Registry.t

(** NDS phase in the outer state.
    [Augmentable] carries the registry before activation (Irmin-only hash).
    [In_used] carries the registry after activation (combined hash). *)
type registry_state = Augmentable of registry | In_used of registry

(** Phase-aware dual-storage state backend for the WASM PVM.

    The [state] type pairs an Irmin tree with a {!registry_state},
    making the NDS backend phase and mode explicit.

    {b Before VExperimental activation} (Augmentable_irmin phase):

    - [Encoding_runner.decode] produces [Augmentable_irmin] storage.
    - [state_hash] returns the Irmin-only hash, identical to
      {!State_in_memory.state_hash}.
    - Proofs use {!State_in_memory} exclusively (wrapped as
      [Irmin_only_proof]).

    {b After VExperimental activation} (Dual phase):

    - [Encoding_runner.decode] produces [Dual] storage.
    - [state_hash] combines the Irmin and NDS hashes.
    - Proofs are composite ([Dual_proof]) covering both backends.

    The phase is encoded by {!registry_state}: [Augmentable] before
    activation, [In_used] after. The transition happens in [encode]
    when [apply_migration VExperimental] has produced [Dual] storage.
    The same mutable [Normal.Registry.t] object lives in both the
    outer {!registry_state} and the [Nds.t] inside [Dual] storage. *)
module Dual_state_in_memory :
  Tezos_scoru_wasm.Wasm_pvm_sig.STATE_PROOF
    with type context = State_in_memory.context
     and type state = State_in_memory.state * registry_state

(** Full WASM PVM machine instantiated over {!Dual_state_in_memory}.

    Uses dual storage (Irmin + NDS) for all PVM operations, enabling
    the VExperimental migration path that requires an NDS backend. *)
module Dual_wasm_pvm_in_memory :
  Tezos_scoru_wasm.Wasm_pvm_sig.S
    with type context = Dual_state_in_memory.context
     and type state = Dual_state_in_memory.state
