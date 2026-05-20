(*****************************************************************************)
(*                                                                           *)
(* SPDX-License-Identifier: MIT                                              *)
(* SPDX-FileCopyrightText: 2025-2026 Nomadic Labs <contact@nomadic-labs.com> *)
(*                                                                           *)
(*****************************************************************************)

(** Re-export of the base in-memory [State_in_memory] so the moved
    dual-state code below refers to it unqualified, exactly as it did
    when it lived in the same module. *)
module State_in_memory = Tezos_smart_rollup_wasm_in_memory.State_in_memory

module Dual_state_in_memory = struct
  (** Durable path at which the encoder writes the current NDS
      registry hash.  Embedding the hash in the durable tree means
      the Irmin tree's natural state hash already commits to the
      NDS state — no external composition needed.  Pre-activation
      kernels never write this path, so the Irmin tree's natural
      hash matches the Tree-only machine's hash on identical
      durables. *)
  let nds_hash_key =
    Tezos_scoru_wasm.Durable.key_of_string_exn "/readonly/nds_hash"

  type nds_state = Inactive | Active of Octez_riscv_nds_common.Nds.t

  type state = State_in_memory.state * nds_state

  type context = State_in_memory.context

  type dual_proof = {
    irmin_proof : State_in_memory.proof;
    nds_proof : Octez_riscv_nds_memory.Proof.t;
  }

  type proof = Irmin_only of State_in_memory.proof | Dual of dual_proof

  let dual_proof_encoding =
    let open Data_encoding in
    (* [conv_with_guard]'s decoder returns [(_, string) result], so
       a malformed NDS proof surfaces as a clean decoder error
       instead of an exception thrown out of the deserialisation
       pipeline. *)
    conv_with_guard
      (fun {irmin_proof; nds_proof} ->
        (irmin_proof, Octez_riscv_nds_memory.Proof.serialise nds_proof))
      (fun (irmin_proof, nds_bytes) ->
        match Octez_riscv_nds_memory.Proof.deserialise nds_bytes with
        | Ok nds_proof -> Ok {irmin_proof; nds_proof}
        | Error _ ->
            Error
              "Dual_state_in_memory: malformed NDS proof in composite \
               proof_encoding")
      (obj2 (req "irmin" State_in_memory.proof_encoding) (req "nds" bytes))

  let proof_encoding =
    let open Data_encoding in
    union
      [
        case
          (Tag 0)
          ~title:"Irmin_only"
          State_in_memory.proof_encoding
          (function Irmin_only p -> Some p | _ -> None)
          (fun p -> Irmin_only p);
        case
          (Tag 1)
          ~title:"Dual"
          dual_proof_encoding
          (function Dual d -> Some d | _ -> None)
          (fun d -> Dual d);
      ]

  (** Read [/readonly/nds_hash] from an Irmin tree by going through the
      durable decoder.  Returns [None] when the marker is absent
      (the canonical pre-activation case). *)
  let read_nds_hash_marker tree =
    let open Lwt.Syntax in
    let* durable =
      State_in_memory.Encoding_runner.decode_durable_storage tree
    in
    let* v = Tezos_scoru_wasm.Durable.find_value durable nds_hash_key in
    Option.map_s Tezos_lazy_containers.Chunked_byte_vector.to_bytes v

  let empty_state () = (State_in_memory.empty_state (), Inactive)

  let state_hash (irmin, _) = State_in_memory.state_hash irmin

  let proof_start_state = function
    | Irmin_only p -> State_in_memory.proof_start_state p
    | Dual {irmin_proof; _} -> State_in_memory.proof_start_state irmin_proof

  let proof_stop_state = function
    | Irmin_only p -> State_in_memory.proof_stop_state p
    | Dual {irmin_proof; _} -> State_in_memory.proof_stop_state irmin_proof

  let cast_read_only = function
    | Irmin_only p -> Irmin_only (State_in_memory.cast_read_only p)
    | Dual d ->
        Dual {d with irmin_proof = State_in_memory.cast_read_only d.irmin_proof}

  module Encoding_runner = struct
    (** [write_nds_hash_marker durable nds] writes [nds]'s current
        registry hash to [/readonly/nds_hash] in [durable].  Called
        from every encode arm that emits an [Active] tag, so the
        marker is always in sync with the live handle.  The
        invariant "marker present ⇔ tag is [Active]" is what
        {!decode_pvm_storage} relies on to decide between
        [Durable_only] and [Dual] storage on decode. *)
    let write_nds_hash_marker durable nds =
      let hash_str =
        Bytes.unsafe_to_string (Octez_riscv_nds_common.Nds.registry_hash nds)
      in
      Tezos_scoru_wasm.Durable.set_value_exn
        ~edit_readonly:true
        durable
        nds_hash_key
        hash_str

    (** [decode_pvm_storage durable nds_state] reconstructs the
        [pvm_storage] from the decoded durable tree and the state's
        [nds_state] tag.  The durable's [/readonly/nds_hash] marker and
        the tag must agree: both [Inactive] (no marker, no handle)
        or both [Active] (marker present, handle reattached).  Any
        mismatch is a contract violation — every {!encode_*} entry
        point that emits an [Active] tag also writes the marker via
        {!write_nds_hash_marker}, and vice versa, so a mismatched pair
        can only reach this function via a malformed external
        producer. *)
    let decode_pvm_storage durable nds_state =
      let open Lwt.Syntax in
      let+ v = Tezos_scoru_wasm.Durable.find_value durable nds_hash_key in
      match (v, nds_state) with
      | None, Inactive ->
          (* Pre-activation state: the durable carries no
             [/readonly/nds_hash] marker and the tag agrees.
             Reconstruct [Durable_only] storage — the kernel
             hasn't opened the [Nds_host_functions] gate in any
             prior tick. *)
          Tezos_scoru_wasm.Wasm_pvm_state.Internal_state.Durable_only {durable}
      | Some _, Active nds ->
          (* Post-activation state: the durable carries the marker
             and the tag carries the matching live [Nds.t] handle.
             Reattach the handle and reconstruct [Dual] storage. *)
          Tezos_scoru_wasm.Wasm_pvm_state.Internal_state.Dual {durable; nds}
      | None, Active _ ->
          (* Inconsistent input: tag says [Active] but the durable
             carries no [/readonly/nds_hash] marker.  Every encode
             entry point that emits an [Active] tag also writes
             the marker via {!write_nds_hash_marker}, so this pair
             can only reach us through a malformed external
             producer.  Surface as [Invalid_argument] so the
             caller can catch a recoverable contract violation. *)
          invalid_arg
            "Dual_state_in_memory.Encoding_runner.decode_pvm_storage: \
             nds_state is Active but durable carries no /readonly/nds_hash \
             marker — the producer broke the marker / tag invariant"
      | Some _, Inactive ->
          (* Symmetric inconsistency: durable carries the marker
             but the tag has no live [Nds.t] handle to reattach.
             Every encode entry point that writes the marker also
             carries the [Nds.t] forward in the tag, so this pair
             is unreachable through honest producers.  Surface as
             [Invalid_argument]. *)
          invalid_arg
            "Dual_state_in_memory.Encoding_runner.decode_pvm_storage: durable \
             carries /readonly/nds_hash but nds_state is Inactive — no Nds.t \
             handle available to reattach"

    let encode pvm_state (irmin_state, nds_state) =
      let open Lwt.Syntax in
      let* pvm_state, nds_state' =
        match
          ( (pvm_state
              : Tezos_scoru_wasm.Wasm_pvm_state.Internal_state.pvm_state)
              .storage,
            nds_state )
        with
        | ( Tezos_scoru_wasm.Wasm_pvm_state.Internal_state.Durable_only _,
            Inactive ) ->
            (* Pre-activation step: the kernel didn't open the
               [Nds_host_functions] gate during this tick.  Storage
               and tag agree on [Inactive], no [/readonly/nds_hash]
               marker to sync — pass through unchanged. *)
            Lwt.return (pvm_state, Inactive)
        | ( Tezos_scoru_wasm.Wasm_pvm_state.Internal_state.Durable_only _,
            Active _ ) ->
            (* Inconsistent input: the tag claims [Active] but the
               pvm_state's storage is [Durable_only].  Deactivation
               is not part of the kernel contract — once the kernel
               opens the NDS gate the storage stays [Dual] for the
               machine's lifetime.  A stale [Active] tag paired
               with [Durable_only] storage can only mean the
               producer wrongly tried to deactivate.  Surface as
               [Invalid_argument] rather than [Assert_failure] so
               the caller can catch a recoverable contract
               violation. *)
            invalid_arg
              "Dual_state_in_memory.encode: pvm storage is Durable_only but \
               nds_state is Active — deactivation is not part of the kernel \
               contract"
        | Dual {durable; nds}, Active _ ->
            (* Post-activation step: storage and tag both reflect
               an active NDS.  The kernel may have mutated [nds]
               during the step through host-function calls, so
               sync [/readonly/nds_hash] to its current registry hash
               before re-encoding.  Output tag is [Active nds] so
               the next decode reattaches the same handle. *)
            let+ durable = write_nds_hash_marker durable nds in
            ({pvm_state with storage = Dual {durable; nds}}, Active nds)
        | Dual {durable; nds}, Inactive ->
            (* Activation tick: input tag was [Inactive] but the
               step transitioned the storage to [Dual] via
               {!Wasm_vm.maybe_activate_nds} (kernel wrote the
               sentinel and the [Padding -> Snapshot] boundary
               fired the factory).  Sync [/readonly/nds_hash] to the
               freshly minted handle's hash and bump the tag to
               [Active nds]. *)
            let+ durable = write_nds_hash_marker durable nds in
            ({pvm_state with storage = Dual {durable; nds}}, Active nds)
      in
      let+ irmin_state =
        State_in_memory.Encoding_runner.encode pvm_state irmin_state
      in
      (irmin_state, nds_state')

    let decode (irmin_state, nds_state) =
      let open Lwt.Syntax in
      let* pvm_state = State_in_memory.Encoding_runner.decode irmin_state in
      let durable =
        Tezos_scoru_wasm.Wasm_pvm_state.Internal_state.durable_of
          pvm_state.storage
      in
      let+ storage = decode_pvm_storage durable nds_state in
      {pvm_state with storage}

    let decode_durable_storage (irmin_state, _) =
      State_in_memory.Encoding_runner.decode_durable_storage irmin_state

    let encode_storage storage (irmin_state, _) =
      let open Lwt.Syntax in
      let* storage, nds_state' =
        match storage with
        | Tezos_scoru_wasm.Wasm_pvm_state.Internal_state.Durable_only _ ->
            Lwt.return (storage, Inactive)
        | Dual {durable; nds} ->
            let+ durable = write_nds_hash_marker durable nds in
            ( Tezos_scoru_wasm.Wasm_pvm_state.Internal_state.Dual {durable; nds},
              Active nds )
      in
      let+ irmin' =
        State_in_memory.Encoding_runner.encode_storage storage irmin_state
      in
      (irmin', nds_state')

    let decode_storage (irmin_state, nds_state) =
      let open Lwt.Syntax in
      let* durable =
        State_in_memory.Encoding_runner.decode_durable_storage irmin_state
      in
      decode_pvm_storage durable nds_state

    let decode_buffers (irmin_state, _) =
      State_in_memory.Encoding_runner.decode_buffers irmin_state
  end

  (** Canonical hash of an empty {!Normal.Registry.t}, computed
      once at module load.  Used as the expected [post_nds_hash]
      that {!produce_irmin_only_proof} asserts on the activation
      tick (and that {!verify_irmin_only_proof} re-checks on
      replay).  Every empty [Normal] registry hashes to this same
      value, so the cross-check is uniform regardless of which
      concrete registry the kernel or verifier minted. *)
  let empty_registry_hash =
    Octez_riscv_nds_memory.Normal.Registry.hash
      (Octez_riscv_nds_memory.Normal.Registry.create ())

  (** Soundness gate shared by
      {!produce_dual_proof} and
      {!verify_dual_proof}: the NDS proof's recorded start/stop
      hashes must equal the durable's [/readonly/nds_hash] readings
      before/after the step. *)
  let nds_proof_endpoints_match ~expected_pre ~expected_post nds_proof =
    Bytes.equal
      (Octez_riscv_nds_memory.Proof.start_state nds_proof)
      expected_pre
    && Bytes.equal
         (Octez_riscv_nds_memory.Proof.stop_state nds_proof)
         expected_post

  (** Open a Prove session over the [Normal.Registry.t] backing an
      [Active] {!Nds.t} handle.  Returns the underlying Prove
      registry (used to mint the proof at the end of the step)
      paired with the [Prove_tag]-carrying {!Nds.t} that's
      substituted into the state during the step so the kernel's
      host-function calls are recorded.  Raises [Invalid_argument]
      if the handle is not [Normal]-mode — only kernel-driven
      host-function execution should be proved. *)
  let open_prove_session nds =
    match Octez_riscv_nds_memory.unwrap_normal nds with
    | None ->
        invalid_arg
          "Dual_state_in_memory.open_prove_session: NDS handle is not \
           [Normal]-mode — only kernel-driven host-function execution should \
           be proved"
    | Some normal_registry ->
        let prove_registry =
          Octez_riscv_nds_memory.Prove.start_proof normal_registry
        in
        let prove_nds =
          Octez_riscv_nds_common.Nds.wrap
            Octez_riscv_nds_memory.Prove_tag
            (module Octez_riscv_nds_memory.Prove)
            prove_registry
        in
        (prove_registry, prove_nds)

  module Internal_for_tests = struct
    let insert_failure (irmin_state, nds_state) =
      let open Lwt.Syntax in
      let+ irmin' =
        State_in_memory.Internal_for_tests.insert_failure irmin_state
      in
      (irmin', nds_state)

    let make_dual_proof ~irmin_proof ~nds_proof = Dual {irmin_proof; nds_proof}

    let nds_hash_key = nds_hash_key
  end

  (** Produce a proof for a post-activation step ([Active] pre-state).

      {b Flow}: open a Prove session over the [Normal.Registry.t]
      backing the active [Nds.t]; substitute the [Prove_tag] handle
      into [nds_state] for the duration of [step]; end the session
      to mint the NDS half.  The Irmin half is produced in parallel
      by {!State_in_memory.produce_proof}, attesting to the
      durable-tree transition (which includes the updated
      [/readonly/nds_hash] value the encoder wrote during the step).

      {b Soundness cross-check}: see {!nds_proof_endpoints_match}.  A
      disagreement means the [Nds.t] did not actually back the
      durable state we were asked to prove against — emitting would
      be unsound, so we return [None]. *)
  let produce_dual_proof context (irmin_state, nds) step =
    let open Lwt.Syntax in
    let prove_registry, prove_nds = open_prove_session nds in
    let* pre_nds_hash = read_nds_hash_marker irmin_state in
    let irmin_step irmin_state =
      (* Step's returned [nds_state] is discarded: deactivation is
         forbidden by the kernel contract and rejected one layer
         up in {!Encoding_runner.encode}, so a step reaching here
         can only return [Active _]. *)
      let* (irmin', _), a = step (irmin_state, Active prove_nds) in
      let+ post_nds_hash = read_nds_hash_marker irmin' in
      (irmin', (post_nds_hash, a))
    in
    let* irmin_opt =
      State_in_memory.produce_proof context irmin_state irmin_step
    in
    match irmin_opt with
    | None -> Lwt.return_none
    | Some (irmin_proof, (post_nds_hash, a)) -> (
        (* Pre-state's [nds_state] is [Active], so the encoder must
           have written [/readonly/nds_hash] both before and after the
           step.  A missing hash on either side is a broken encoder
           invariant — refuse to emit rather than paper over it. *)
        match (pre_nds_hash, post_nds_hash) with
        | None, _ | _, None -> Lwt.return_none
        | Some pre, Some post ->
            let nds_proof =
              Octez_riscv_nds_memory.Prove.produce_proof prove_registry
            in
            if
              nds_proof_endpoints_match
                ~expected_pre:pre
                ~expected_post:post
                nds_proof
            then Lwt.return_some (Dual {irmin_proof; nds_proof}, a)
            else Lwt.return_none)

  (** Produce a proof for a pre-activation step ([Inactive]
      pre-state).  Both legal transition classes from [Inactive]
      emit [Irmin_only]: the Irmin proof alone attests to the
      durable-tree transition, and the post-state's NDS handle is
      reconstructible by the verifier from the durable's
      [/readonly/nds_hash] marker.

      - [Inactive -> Inactive] (pre-activation tick that doesn't
        cross the boundary): the post-tree carries no
        [/readonly/nds_hash] marker; the verifier returns [Inactive].
      - [Inactive -> Active fresh_nds] (the activation tick at the
        [Padding -> Snapshot] reboot boundary): the post-tree
        carries [/readonly/nds_hash = empty_registry_hash] — the only
        legal post-NDS state for a host-function-free activation
        tick.  The verifier reads this and mints its own fresh
        empty registry.

      Inconsistent post-states (tag and durable [/readonly/nds_hash]
      disagreeing, or an [Active] post-tag whose [/readonly/nds_hash]
      is not the empty-registry canonical) are broken encoder /
      kernel invariants and are rejected. *)
  let produce_irmin_only_proof context irmin_state step =
    let open Lwt.Syntax in
    (* Thread the post-step [nds_state] and [/readonly/nds_hash]
       through ['a] so the dispatch below can branch on them
       without ref cells. *)
    let irmin_step irmin_state =
      let* (irmin', nds'), a = step (irmin_state, Inactive) in
      let+ post_nds_hash = read_nds_hash_marker irmin' in
      (irmin', (nds', post_nds_hash, a))
    in
    let* irmin_opt =
      State_in_memory.produce_proof context irmin_state irmin_step
    in
    match irmin_opt with
    | None -> Lwt.return_none
    | Some (irmin, (Inactive, None, a)) ->
        (* Stayed pre-activation: Irmin proof alone is canonical. *)
        Lwt.return_some (Irmin_only irmin, a)
    | Some (_, (Inactive, Some _, _)) ->
        (* [Inactive] tag with a present [/readonly/nds_hash] is a
           broken encoder invariant — reject. *)
        Lwt.return_none
    | Some (_, (Active _, None, _)) ->
        (* [Active] post-tag without [/readonly/nds_hash] in the
           durable is a broken encoder invariant — reject. *)
        Lwt.return_none
    | Some (irmin, (Active _, Some post_nds_hash, a)) ->
        (* Activation tick: the kernel performs no host-function
           calls during [Padding -> Snapshot], so the post-NDS
           must be a fresh empty registry — its hash equals the
           canonical [empty_registry_hash].  A mismatch means the
           kernel mutated the registry during the activation tick
           (or the encoder wrote a stale hash) — refuse to emit. *)
        if Bytes.equal post_nds_hash empty_registry_hash then
          Lwt.return_some (Irmin_only irmin, a)
        else Lwt.return_none

  (** Dispatcher entry point for proof production, matching the
      {!STATE_PROOF.produce_proof} contract.  Picks the canonical
      proof shape based on the pre-state's [nds_state]:

      - [Active _]: delegate to {!produce_dual_proof}.
      - [Inactive]: delegate to {!produce_irmin_only_proof}, which
        emits [Irmin_only] for both [Inactive -> Inactive] and the
        activation tick [Inactive -> Active(fresh)]. *)
  let produce_proof context (irmin_state, nds_state) step =
    match nds_state with
    | Active nds -> produce_dual_proof context (irmin_state, nds) step
    | Inactive -> produce_irmin_only_proof context irmin_state step

  (** Verify a [Dual {irmin_proof; nds_proof}] proof.  Mirror of
      {!produce_dual_proof}: open a Verify session against
      [nds_proof]; substitute the [Verify_tag] handle into
      [nds_state] for the duration of [step]; verify the Irmin
      half; then run the same {!nds_proof_endpoints_match}
      cross-check as on emit.  Proof-mismatches detected
      operation-by-operation by the Verify backend surface as
      {!Nds_errors.Verification_failed}, which
      {!Nds.with_verification} catches at the step boundary. *)
  let verify_dual_proof {irmin_proof; nds_proof} step =
    let open Lwt.Syntax in
    let verify_registry =
      Octez_riscv_nds_memory.Verify.start_verify nds_proof
    in
    let verify_nds =
      Octez_riscv_nds_common.Nds.wrap
        Octez_riscv_nds_memory.Verify_tag
        (module Octez_riscv_nds_memory.Verify)
        verify_registry
    in
    (* Snapshot the durable's [/readonly/nds_hash] before and after the
       kernel's step and thread the readings through ['a] so the
       cross-check below sees them. *)
    let irmin_step verify_nds irmin_state =
      let* pre = read_nds_hash_marker irmin_state in
      (* Step's returned [nds_state] is discarded: deactivation is
         forbidden by the execution, so a step reaching here can only
         return [Active _]. *)
      let* (irmin', _), a = step (irmin_state, Active verify_nds) in
      let+ post = read_nds_hash_marker irmin' in
      (irmin', (pre, post, a))
    in
    let* result =
      Octez_riscv_nds_common.Nds.with_verification verify_nds
      @@ fun verify_nds ->
      State_in_memory.verify_proof irmin_proof (irmin_step verify_nds)
    in
    match result with
    | Error _ | Ok None -> Lwt.return_none
    | Ok (Some (irmin', (pre_nds_hash, post_nds_hash, a))) -> (
        (* Same cross-check as {!produce_dual_proof}: the proof
           asserts NDS-active before and after, so the durable must
           carry [/readonly/nds_hash] on both ends, and the proof's
           start/stop must match those readings. *)
        match (pre_nds_hash, post_nds_hash) with
        | None, _ | _, None -> Lwt.return_none
        | Some pre, Some post ->
            if
              nds_proof_endpoints_match
                ~expected_pre:pre
                ~expected_post:post
                nds_proof
            then Lwt.return_some ((irmin', Active verify_nds), a)
            else Lwt.return_none)

  (** Verify an [Irmin_only p] proof.  Replays [step] from
      [Inactive] and verifies the Irmin half via
      {!State_in_memory.verify_proof}.

      The post-state's NDS handle comes from the step's returned
      [nds_state]: on the activation tick,
      {!Tezos_scoru_wasm.Wasm_vm.maybe_activate_nds} fires the
      verifier-configured [make_empty_nds] callback and the encoder
      hands the freshly minted handle back through the tag.  The
      durable's [/readonly/nds_hash] marker, committed by the Irmin
      proof, is the soundness gate that pins down which tag the
      step is allowed to return:

      - tag [Inactive] + marker absent ⇒ pre-activation tick stayed
        pre-activation; accept.
      - tag [Active _] + marker present and equal to
        [empty_registry_hash] ⇒ activation tick (the kernel just
        opened the NDS gate at [Padding -> Snapshot]); accept and
        reuse the step's handle.
      - tag [Active _] + marker present but non-canonical ⇒ reject.
        The kernel mutated the registry within this tick
        (impossible for a single activation tick) or the proof is
        non-canonical and a [Dual] proof would be required.
      - any other tag/marker combination ⇒ reject (broken
        encoder / kernel invariant). *)
  let verify_irmin_only_proof irmin_p step =
    let open Lwt.Syntax in
    (* Read [/readonly/nds_hash] inside [irmin_step] so the verifier
       traces the same path as the prover's
       [produce_irmin_only_proof].  Reading outside the wrapped step
       would walk the sparse post-tree along a path the proof
       didn't capture, hitting a pruned hash. *)
    let irmin_step irmin_state =
      let* (irmin', nds_state'), v = step (irmin_state, Inactive) in
      let+ post_nds_hash = read_nds_hash_marker irmin' in
      (irmin', (nds_state', post_nds_hash, v))
    in
    let* result = State_in_memory.verify_proof irmin_p irmin_step in
    match result with
    | None -> Lwt.return_none
    | Some (irmin', (Inactive, None, v)) ->
        (* Pre-activation tick that stayed pre-activation: step's
           tag and the durable agree on [Inactive].  Accept. *)
        Lwt.return_some ((irmin', Inactive), v)
    | Some (irmin', ((Active _ as nds_state'), Some post_nds_hash, v))
      when Bytes.equal post_nds_hash empty_registry_hash ->
        (* Activation tick: step minted a fresh [Active] handle via
           the verifier-configured factory and the encoder wrote
           the canonical empty-registry hash to [/readonly/nds_hash].
           Reuse the step's handle. *)
        Lwt.return_some ((irmin', nds_state'), v)
    | Some (_, (Inactive, Some _, _)) ->
        (* Step says [Inactive] but the durable carries
           [/readonly/nds_hash] — the encoder wrote a marker without a
           handle to back it.  Broken invariant. *)
        Lwt.return_none
    | Some (_, (Active _, None, _)) ->
        (* Step says [Active] but the durable carries no marker —
           a step cannot unilaterally promote to [Active] without
           the encoder committing the cryptographic marker. *)
        Lwt.return_none
    | Some (_, (Active _, Some _, _)) ->
        (* Step's tag and marker agree on [Active] but the marker
           is not the canonical [empty_registry_hash] — the kernel
           mutated the registry within this tick (impossible for a
           single activation tick) or the proof is non-canonical
           and a [Dual] proof would be required. *)
        Lwt.return_none

  (** Dispatcher entry point for proof verification, mirror of
      {!produce_proof}.  Picks the verification flow from the proof
      variant:

      - [Irmin_only p]: delegate to {!verify_irmin_only_proof}.
      - [Dual dual]: delegate to {!verify_dual_proof}. *)
  let verify_proof p step =
    match p with
    | Irmin_only irmin_p -> verify_irmin_only_proof irmin_p step
    | Dual dual -> verify_dual_proof dual step
end

let wasm_pvm_machine_dual ~config =
  (* No per-machine registry allocation:
     {!Octez_riscv_nds_memory.make_empty_normal_nds} mints a fresh
     in-memory Normal registry at the activation boundary, and
     {!Dual_state_in_memory.produce_proof} recovers it from the
     state's [nds_state] via {!Octez_riscv_nds_memory.unwrap_normal}. *)
  let module Vm = Tezos_scoru_wasm.Wasm_vm.Make_vm (struct
    let config = config

    let make_empty_nds = Some Octez_riscv_nds_memory.make_empty_normal_nds
  end) in
  (module Tezos_scoru_wasm.Wasm_pvm.Make_pvm (Vm) (Dual_state_in_memory)
  : Tezos_scoru_wasm.Wasm_pvm_sig.S
    with type context = Dual_state_in_memory.context
     and type state = Dual_state_in_memory.state
     and type proof = Dual_state_in_memory.proof)
