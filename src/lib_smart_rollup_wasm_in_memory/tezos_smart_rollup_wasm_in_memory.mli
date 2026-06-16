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

(** [wasm_pvm_machine ~config] returns a WASM PVM machine over
    {!State_in_memory}, closing over the supplied [config]. The env
    implementation builds the config via
    {!Tezos_scoru_wasm.Wasm_pvm_config.of_signals}. Non-protocol
    consumers (node, benchmarks, tests) pass
    {!Tezos_scoru_wasm.Wasm_pvm_config.empty}.

    The returned machine starts every state in the [Durable_only]
    storage variant.  Kernels that request NDS activation via the
    canonical sentinel will hit the [assert false] factory captured
    here — for the dual-state instantiation, see
    {!wasm_pvm_machine_dual}. *)
val wasm_pvm_machine :
  config:Tezos_scoru_wasm.Wasm_pvm_config.t ->
  (module Tezos_scoru_wasm.Wasm_pvm_sig.S
     with type context = State_in_memory.context
      and type state = State_in_memory.state
      and type proof = State_in_memory.proof)

(** Dual-storage state backend for the WASM PVM.

    {1 State shape}

    The [state] is a pair [(irmin, nds_state)]: the Irmin tree commits
    to the durable storage, and the [nds_state] tag carries the
    in-memory NDS handle alongside (or marks the state as
    pre-activation).  The two halves are kept consistent by the
    encoder, which writes the active NDS registry hash to the durable
    tree at [/readonly/nds_hash] whenever it serialises a [Dual] storage.

    - {b Before activation}: [nds_state = Inactive] and the durable
      tree has no value at [/readonly/nds_hash].  {!state_hash} (which
      hashes only the Irmin tree) commits only to the durable tree.
    - {b After activation}: [nds_state = Active nds] and the durable
      tree carries [nds]'s registry hash at [/readonly/nds_hash], so the
      Irmin tree's natural hash commits to the NDS state through the
      path's value — no external composition needed.

    {1 Proof model (per-step)}

    Each step's transition is attested by exactly one canonical proof
    variant (see {!proof}).  The variant is determined by whether
    the step performs any NDS host-function operations:

    {table
    {tr {th Pre-state} {th Post-state} {th Variant} {th NDS proof}}
    {tr {td Inactive} {td Inactive} {td [Irmin_only]} {td none — kernel touched no NDS state}}
    {tr {td Inactive} {td Active(fresh)} {td [Irmin_only]} {td none — the activation tick is host-function-free; the post-tree carries the canonical empty-registry hash at [/readonly/nds_hash] and the verifier mints a fresh empty registry to pair with the post-tree}}
    {tr {td Active}   {td Active}   {td [Dual]} {td real Prove session over the kernel's [Normal.Registry.t]}}}

    The fourth case ([Active -> Inactive], i.e. deactivation) is
    forbidden by the kernel contract and surfaces as
    [Invalid_argument] in {!Encoding_runner.encode}.

    Note that [Irmin_only] covers both the pre-activation case and
    the activation tick itself: the activation state is encoded
    entirely in the durable tree via the [/readonly/nds_hash] marker,
    which the Irmin proof already attests to.  The post-state's
    NDS handle is reconstructible from the marker's value (absent
    ⇒ [Inactive]; present and equal to the empty-registry hash ⇒
    [Active(fresh_nds)]).  A non-canonical post-marker is rejected
    by [verify_proof] as a contract violation — it would require a
    [Dual] proof to verify the operations that produced the
    non-empty registry.

    {1 Soundness}

    [Wasm_pvm_sig.S.produce_proof] and [Wasm_pvm_sig.S.verify_proof]
    apply variant-specific checks:

    - [Irmin_only]: the Irmin Merkle proof attests to the
      durable-tree transition (including any [/readonly/nds_hash]
      write).  The verifier reads [/readonly/nds_hash] from the
      post-tree to reconstruct the post-state's NDS handle — a
      missing marker means [Inactive], the canonical
      empty-registry hash means [Active(fresh_nds)], any other
      value is rejected.
    - [Dual]: two layered checks. {b Operation-by-operation replay}:
      during {!verify_proof}'s replay, each host-function call
      routed through the [Verify]-mode handle is checked against
      the proof's recorded sequence.  Mismatches raise
      {!Octez_riscv_nds_common.Nds_errors.Verification_failed},
      which [verify_proof] catches at the kernel-step boundary and
      turns into a clean rejection.  {b Hash cross-check}: the NDS
      proof's [start_state] and [stop_state] are compared against
      the durable's pre- and post-step [/readonly/nds_hash] values.
      Detects tampered proof metadata that survived the
      per-operation replay. *)
module Dual_state_in_memory : sig
  (** Activation tag carried alongside the Irmin tree.  [Inactive]
      models the pre-activation phase; [Active nds] carries the
      in-memory NDS handle the kernel is operating on. *)
  type nds_state = Inactive | Active of Octez_riscv_nds_common.Nds.t

  (** Composite proof bundling an Irmin proof of the durable-tree
      transition with an NDS proof of the host-function operations
      that ran against the active [Nds.t] during the same step.
      Private — readable and matchable but not directly
      constructible; see {!Internal_for_tests.make_dual_proof} for
      the test-only builder. *)
  type dual_proof = private {
    irmin_proof : State_in_memory.proof;
        (** Irmin Merkle proof of the durable-tree transition.
            Commits to the kernel's tick-level state changes
            including any update of [/readonly/nds_hash]. *)
    nds_proof : Octez_riscv_nds_memory.Proof.t;
        (** NDS proof recording each host-function operation the
            kernel performed against the Prove-mode handle.  Its
            [start_state] / [stop_state] hashes are cross-checked
            against the durable's [/readonly/nds_hash] before and
            after the step. *)
  }

  (** Per-step proof variant.  Each transition class produces
      exactly one canonical variant (see the table in the module
      docstring); the verifier rejects non-canonical pairings.

      - [Irmin_only p]: emitted for steps that perform no NDS
        host-function operations.  Covers two transition classes:
        the pre-activation tick ([Inactive -> Inactive]) and the
        activation tick itself ([Inactive -> Active(fresh_empty)]).
        The Irmin proof alone covers the durable-tree transition,
        including any [/readonly/nds_hash] write on the activation
        tick; the verifier reconstructs the post-state's NDS
        handle from the durable's marker value (missing ⇒
        [Inactive]; canonical empty-registry hash ⇒ a freshly
        minted [Active(fresh_nds)]).
      - [Dual d]: emitted for post-activation steps with a real
        Prove session capturing whatever host-function operations
        the kernel performed.

      Private — pattern-matching is allowed but direct
      construction goes through {!Internal_for_tests} so that
      production callers route proofs through {!produce_proof}
      and {!verify_proof} only. *)
  type proof = private
    | Irmin_only of State_in_memory.proof
    | Dual of dual_proof

  include
    Tezos_scoru_wasm.Wasm_pvm_sig.STATE_PROOF
      with type state = State_in_memory.state * nds_state
       and type context = State_in_memory.context
       and type proof := proof

  module Internal_for_tests : sig
    val insert_failure : state -> state Lwt.t

    (** Build a [Dual] proof from its two halves.  Test-only
        bypass of the [private] type so that swap-and-verify
        attack tests can construct malformed composite proofs
        and exercise the verifier's rejection paths. *)
    val make_dual_proof :
      irmin_proof:State_in_memory.proof ->
      nds_proof:Octez_riscv_nds_memory.Proof.t ->
      proof

    (** The [/readonly/nds_hash] key the encoder writes the active
        registry's hash to on every [Dual] encode.  Exposed for
        tests that need to read or stamp this marker directly. *)
    val nds_hash_key : Tezos_scoru_wasm.Durable.key
  end
end

(** [wasm_pvm_machine_dual ~config] returns a WASM PVM machine over
    {!Dual_state_in_memory}, closing over [config].  No
    [Normal.Registry.t] is allocated up-front: the
    {!Octez_riscv_nds_memory.make_empty_normal_nds} factory captured
    by [Wasm_vm.Make_vm] mints a fresh registry on demand at the
    [Padding -> Snapshot] activation boundary.

    Use this when the kernel-driven NDS activation must actually fire
    — i.e. for any scenario that exercises the [Nds_host_functions]
    gate. *)
val wasm_pvm_machine_dual :
  config:Tezos_scoru_wasm.Wasm_pvm_config.t ->
  (module Tezos_scoru_wasm.Wasm_pvm_sig.S
     with type context = Dual_state_in_memory.context
      and type state = Dual_state_in_memory.state
      and type proof = Dual_state_in_memory.proof)
