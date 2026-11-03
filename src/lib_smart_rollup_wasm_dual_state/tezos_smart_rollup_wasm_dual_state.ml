(*****************************************************************************)
(*                                                                           *)
(* SPDX-License-Identifier: MIT                                              *)
(* SPDX-FileCopyrightText: 2025-2026 Nomadic Labs <contact@nomadic-labs.com> *)
(*                                                                           *)
(*****************************************************************************)

module type NDS_BACKEND = sig
  module Proof : Octez_riscv_nds_common.Intf.PROOF

  type prove_session

  val open_prove_session :
    Octez_riscv_nds_common.Nds.t -> prove_session * Octez_riscv_nds_common.Nds.t

  val produce_proof : prove_session -> Proof.t

  val open_verify_session : Proof.t -> Octez_riscv_nds_common.Nds.t

  val persist : Octez_riscv_nds_common.Nds.t -> bytes
end

exception Marker_handle_mismatch of string

exception Invalid_nds_access of string

(* Documented in the .mli.  Hardcoded as a literal — rather than
   computed from an in-memory registry — so this library need not link
   the in-memory NDS FFI.  The value is the content hash of a fresh
   empty registry (hex
   5acf012a6bf720adac5156e7b970dde14033ff12b594999e0ff6c6158977c872) and
   is guarded against drift by [test_empty_registry_hash_is_canonical] in
   src/lib_smart_rollup_wasm_in_memory/test/test_dual_state.ml, which
   recomputes it from the in-memory backend. *)
let empty_registry_hash =
  Bytes.of_string
    "\x5a\xcf\x01\x2a\x6b\xf7\x20\xad\xac\x51\x56\xe7\xb9\x70\xdd\xe1\x40\x33\xff\x12\xb5\x94\x99\x9e\x0f\xf6\xc6\x15\x89\x77\xc8\x72"

let nds_hash_path = ["pvm"; "nds_hash"]

module Make
    (Irmin : sig
      include Tezos_scoru_wasm.Wasm_pvm_sig.STATE_PROOF

      val proof_compact_encoding : proof Data_encoding.Compact.t

      val find_value : state -> string list -> bytes option Lwt.t

      val set_value : state -> string list -> bytes -> state Lwt.t
    end)
    (Backend : NDS_BACKEND) =
struct
  module Dual_state = struct
    module Nds = Octez_riscv_nds_common.Nds

    type step = {mutable running : bool}

    type step_handle = {handle : Nds.t option; step : step}

    type nds_state =
      | Inactive
      | Active of Nds.Snapshot.t
      | In_step of step_handle

    type state = {irmin : Irmin.state; nds : nds_state}

    let invalid_access msg = raise (Invalid_nds_access ("Dual_state: " ^ msg))

    let step_handle_exn {handle; step} =
      if step.running then handle
      else invalid_access "the step that used this NDS handle has ended"

    let handle_of = function
      | Inactive -> `Inactive
      | Active snapshot -> `Snapshot snapshot
      | In_step step_handle -> (
          match step_handle_exn step_handle with
          | None -> `Inactive
          | Some nds -> `Step nds)

    let nds_active = function
      | Inactive -> false
      | Active _ -> true
      | In_step {handle; _} -> Option.is_some handle

    type context = Irmin.context

    type dual_proof = {irmin_proof : Irmin.proof; nds_proof : Backend.Proof.t}

    type proof = Irmin_only of Irmin.proof | Dual of dual_proof

    let dual_proof_encoding =
      let open Data_encoding in
      (* [conv_with_guard]'s decoder returns [(_, string) result], so
         a malformed NDS proof surfaces as a clean decoder error
         instead of an exception thrown out of the deserialisation
         pipeline.

         Both fields carry an explicit [dynamic_size] (Uint30) length
         prefix so off-chain tooling inspecting a [submit_proof] L1
         operation can delineate the Irmin and NDS halves without parsing
         the Irmin proof grammar. This only affects the [Dual] wire form
         (emitted post-activation); [Irmin_only] is unframed and stays
         byte-identical to a bare [Irmin.proof_encoding]. *)
      conv_with_guard
        (fun {irmin_proof; nds_proof} ->
          (irmin_proof, Backend.Proof.serialise nds_proof))
        (fun (irmin_proof, nds_bytes) ->
          match Backend.Proof.deserialise nds_bytes with
          | Ok nds_proof -> Ok {irmin_proof; nds_proof}
          | Error _ ->
              Error
                "Dual_state: malformed NDS proof in composite proof_encoding")
        (obj2
           (req "irmin" (dynamic_size Irmin.proof_encoding))
           (req "nds" (dynamic_size bytes)))

    let proof_encoding =
      let open Data_encoding in
      (* A [Compact.union] joining the tag space of the bare Irmin proof
         compact.  A compact union writes [case_index << inner_tag_bits
         lor inner_tag] as its tag byte, so [Irmin_only] (case 0) keeps
         the bare proof's tag values — and hence its bytes — verbatim,
         and [Dual] claims a tag byte no bare proof uses.  Byte-identity
         keeps pre-activation proofs interchangeable with a legacy
         node's (refutations, output proofs); the disjoint tag makes a
         legacy decoder reject [Dual] proofs outright.  Unlike a
         [Variable]-classified scheme, the union is [`Dynamic] like the
         bare encoding, so it survives embedding in [obj]s with
         following fields (the protocol's [output_proof_encoding] in
         [Sc_rollup_wasm.Make_pvm]). *)
      Compact.(
        make ~tag_size:`Uint8
        @@ union
             ~union_tag_bits:1
             ~cases_tag_bits:2
             [
               case
                 ~title:"Irmin_only"
                 Irmin.proof_compact_encoding
                 (function Irmin_only p -> Some p | Dual _ -> None)
                 (fun p -> Irmin_only p);
               case
                 ~title:"Dual"
                 (payload dual_proof_encoding)
                 (function Dual d -> Some d | Irmin_only _ -> None)
                 (fun d -> Dual d);
             ])

    let nds_hash_path = nds_hash_path

    let read_nds_hash_marker irmin_state =
      Irmin.find_value irmin_state nds_hash_path

    let write_nds_hash_marker irmin_state hash =
      Irmin.set_value irmin_state nds_hash_path hash

    let empty_state () = {irmin = Irmin.empty_state (); nds = Inactive}

    let state_hash {irmin; _} = Irmin.state_hash irmin

    let proof_start_state = function
      | Irmin_only p -> Irmin.proof_start_state p
      | Dual {irmin_proof; _} -> Irmin.proof_start_state irmin_proof

    let proof_stop_state = function
      | Irmin_only p -> Irmin.proof_stop_state p
      | Dual {irmin_proof; _} -> Irmin.proof_stop_state irmin_proof

    let cast_read_only = function
      | Irmin_only p -> Irmin_only (Irmin.cast_read_only p)
      | Dual d -> Dual {d with irmin_proof = Irmin.cast_read_only d.irmin_proof}

    module Encoding_runner = struct
      (** Rebuild [pvm_storage] from [durable], the NDS-hash [marker], and
          the [nds_state] tag.  Rejects two disagreements: presence (marker
          present iff [Active]) and value (marker bytes must equal
          {!Octez_riscv_nds_common.Nds.registry_hash} of the [Active]
          handle).  The value check is a no-op on a coherently-built pair;
          it guards on-disk, where marker (Irmin repo) and handle (separate
          NDS store) come from two stores that can drift apart.

          Disagreements raise {!Marker_handle_mismatch}, which
          {!verify_proof} turns into a rejected proof — there the marker
          comes from an untrusted tree.  Elsewhere it propagates. *)
      let reconstruct_pvm_storage_of_marker durable marker nds_state =
        let check_marker marker hash =
          if not (Bytes.equal marker hash) then
            raise
              (Marker_handle_mismatch
                 "Dual_state.Encoding_runner.reconstruct_pvm_storage_of_marker: \
                  the nds_hash marker does not match the registry hash of the \
                  Nds.t handle — the marker and the handle were sourced from \
                  stores that have drifted apart")
        in
        match (marker, handle_of nds_state) with
        | None, `Inactive ->
            Tezos_scoru_wasm.Wasm_pvm_state.Internal_state.Durable_only
              {durable}
        | Some marker, `Snapshot snapshot ->
            check_marker marker (Nds.Snapshot.registry_hash snapshot) ;
            Tezos_scoru_wasm.Wasm_pvm_state.Internal_state.Dual
              {durable; nds = Nds.Snapshot.writable_copy snapshot}
        | Some marker, `Step nds ->
            check_marker marker (Nds.registry_hash nds) ;
            Tezos_scoru_wasm.Wasm_pvm_state.Internal_state.Dual {durable; nds}
        | None, (`Snapshot _ | `Step _) ->
            raise
              (Marker_handle_mismatch
                 "Dual_state.Encoding_runner.reconstruct_pvm_storage_of_marker: \
                  nds_state is Active but the state carries no nds_hash marker \
                  — the producer broke the marker / tag invariant")
        | Some _, `Inactive ->
            raise
              (Marker_handle_mismatch
                 "Dual_state.Encoding_runner.reconstruct_pvm_storage_of_marker: \
                  the state carries an nds_hash marker but nds_state is \
                  Inactive — no Nds.t handle available to reattach")

      (* Stamp the active registry's hash into the state via
         {!write_nds_hash_marker}, after the base encoder has written the
         durable and PVM metadata.  Pre-activation states write no
         marker, so their state hash stays Irmin-only. *)
      let stamp_marker irmin_state nds_state =
        let open Lwt.Syntax in
        let stamp hash =
          let+ irmin_state = write_nds_hash_marker irmin_state hash in
          {irmin = irmin_state; nds = nds_state}
        in
        match handle_of nds_state with
        | `Inactive -> Lwt.return {irmin = irmin_state; nds = nds_state}
        | `Snapshot snapshot -> stamp (Nds.Snapshot.registry_hash snapshot)
        | `Step nds -> stamp (Nds.registry_hash nds)

      (* The storage's handle is authoritative: usually the one [decode]
         attached, but an evaluation may replace it — the activation tick
         installs a fresh one, the fast engine's interpreter fallback
         replays from a snapshot.  [Durable_only] storage under an
         [Active] tag is a producer error: deactivation is not part of
         the kernel contract. *)
      let nds_state_of_storage storage nds_state =
        match (storage, handle_of nds_state) with
        | ( Tezos_scoru_wasm.Wasm_pvm_state.Internal_state.Durable_only _,
            `Inactive ) ->
            nds_state
        | Durable_only _, (`Snapshot _ | `Step _) ->
            invalid_arg
              "Dual_state.encode: pvm storage is Durable_only but nds_state is \
               Active — deactivation is not part of the kernel contract"
        | Dual {nds; _}, _ -> (
            match nds_state with
            | In_step step_handle ->
                In_step {step_handle with handle = Some nds}
            | Inactive | Active _ -> Active (Nds.Snapshot.take nds))

      let encode pvm_state {irmin = irmin_state; nds = nds_state} =
        let open Lwt.Syntax in
        let nds_state' =
          nds_state_of_storage
            Tezos_scoru_wasm.Wasm_pvm_state.Internal_state.(pvm_state.storage)
            nds_state
        in
        let* irmin_state = Irmin.Encoding_runner.encode pvm_state irmin_state in
        stamp_marker irmin_state nds_state'

      let decode {irmin = irmin_state; nds = nds_state} =
        let open Lwt.Syntax in
        let* pvm_state = Irmin.Encoding_runner.decode irmin_state in
        let durable =
          Tezos_scoru_wasm.Wasm_pvm_state.Internal_state.durable_of
            pvm_state.storage
        in
        let+ marker = read_nds_hash_marker irmin_state in
        {
          pvm_state with
          storage = reconstruct_pvm_storage_of_marker durable marker nds_state;
        }

      let decode_durable_storage {irmin = irmin_state; _} =
        Irmin.Encoding_runner.decode_durable_storage irmin_state

      let encode_storage storage {irmin = irmin_state; nds = nds_state} =
        let open Lwt.Syntax in
        let nds_state' = nds_state_of_storage storage nds_state in
        let* irmin' =
          Irmin.Encoding_runner.encode_storage storage irmin_state
        in
        stamp_marker irmin' nds_state'

      let decode_storage {irmin = irmin_state; nds = nds_state} =
        let open Lwt.Syntax in
        let* durable =
          Irmin.Encoding_runner.decode_durable_storage irmin_state
        in
        let+ marker = read_nds_hash_marker irmin_state in
        reconstruct_pvm_storage_of_marker durable marker nds_state

      let decode_buffers {irmin = irmin_state; _} =
        Irmin.Encoding_runner.decode_buffers irmin_state
    end

    (** Soundness gate shared by {!produce_dual_proof} and
        {!verify_dual_proof}: the NDS proof's start/stop hashes must
        equal the [/pvm/nds_hash] marker before/after the step. *)
    let nds_proof_endpoints_match ~expected_pre ~expected_post nds_proof =
      Bytes.equal (Backend.Proof.start_state nds_proof) expected_pre
      && Bytes.equal (Backend.Proof.stop_state nds_proof) expected_post

    (* A step uses [handle] through the [In_step] state only while [f] runs. *)
    let with_step_handle handle f =
      let step = {running = true} in
      Lwt.finalize
        (fun () -> f (In_step {handle; step}))
        (fun () ->
          step.running <- false ;
          Lwt.return_unit)

    (** Produce the proof for a post-activation step ([Active]
        pre-state): open a [Prove]-mode session over the handle
        ({!NDS_BACKEND.open_prove_session}), replay [step] against the
        [Prove]-mode handle so its NDS operations are recorded, pair the
        minted NDS proof with the Irmin proof, and emit [Dual] only if the
        proof's endpoints match the durable marker
        ({!nds_proof_endpoints_match}); otherwise [None]. *)
    let produce_dual_proof context ~irmin:irmin_state ~nds step =
      let open Lwt.Syntax in
      let prove_session, prove_nds = Backend.open_prove_session nds in
      let* pre_nds_hash = read_nds_hash_marker irmin_state in
      with_step_handle (Some prove_nds) @@ fun prove_nds ->
      let irmin_step irmin_state =
        (* Step's returned [nds_state] is discarded: deactivation is
           forbidden by the kernel contract and rejected one layer
           up in {!Encoding_runner.encode}, so a step reaching here
           can only return [Active _]. *)
        let* {irmin = irmin'; nds = nds'}, a =
          step {irmin = irmin_state; nds = prove_nds}
        in
        let+ post_nds_hash = read_nds_hash_marker irmin' in
        (irmin', (nds', post_nds_hash, a))
      in
      let* irmin_step_res =
        Irmin.produce_proof context irmin_state irmin_step
      in
      match irmin_step_res with
      | None -> Lwt.return_none
      | Some (irmin_proof, (nds', post_nds_hash, a)) -> (
          (* Pre-state's [nds_state] is [Active], so the encoder must
             have written [/pvm/nds_hash] both before and after the
             step.  A missing hash on either side is a broken encoder
             invariant — refuse to emit rather than paper over it. *)
          match (nds_active nds', pre_nds_hash, post_nds_hash) with
          | false, _, _ | _, None, _ | _, _, None -> Lwt.return_none
          | true, Some pre, Some post ->
              let nds_proof = Backend.produce_proof prove_session in
              if
                nds_proof_endpoints_match
                  ~expected_pre:pre
                  ~expected_post:post
                  nds_proof
              then Lwt.return_some (Dual {irmin_proof; nds_proof}, a)
              else Lwt.return_none)

    (** Produce the proof for an [Inactive] pre-state.  Both legal
        transitions emit [Irmin_only] — [Inactive -> Inactive] and the
        host-function-free activation tick [Inactive -> Active(fresh)],
        whose only NDS effect is the [empty_registry_hash] marker the
        Irmin proof already attests to.  The per-arm cases below reject
        the inconsistent tag/marker combinations. *)
    let produce_irmin_only_proof context irmin_state step =
      let open Lwt.Syntax in
      (* Thread the post-step [nds_state] and [/pvm/nds_hash]
         through ['a] so the dispatch below can branch on them
         without ref cells. *)
      let irmin_step irmin_state =
        let* {irmin = irmin'; nds = nds'}, a =
          step {irmin = irmin_state; nds = Inactive}
        in
        let+ post_nds_hash = read_nds_hash_marker irmin' in
        (irmin', (nds', post_nds_hash, a))
      in
      let* irmin_step_res =
        Irmin.produce_proof context irmin_state irmin_step
      in
      match irmin_step_res with
      | None -> Lwt.return_none
      | Some (irmin, (Inactive, None, a)) ->
          (* Stayed pre-activation: Irmin proof alone is canonical. *)
          Lwt.return_some (Irmin_only irmin, a)
      | Some (_, (In_step _, _, _)) -> Lwt.return_none
      | Some (_, (Inactive, Some _, _)) ->
          (* [Inactive] tag with a present [/pvm/nds_hash] is a
             broken encoder invariant — reject. *)
          Lwt.return_none
      | Some (_, (Active _, None, _)) ->
          (* [Active] post-tag without [/pvm/nds_hash] in the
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

    (** Proof-production entry point ({!STATE_PROOF.produce_proof}):
        dispatch on the pre-state's tag — [Active] to
        {!produce_dual_proof}, [Inactive] to {!produce_irmin_only_proof}. *)
    let produce_proof context {irmin = irmin_state; nds = nds_state} step =
      match handle_of nds_state with
      | `Snapshot snapshot ->
          produce_dual_proof
            context
            ~irmin:irmin_state
            ~nds:(Nds.Snapshot.writable_copy snapshot)
            step
      | `Step nds -> produce_dual_proof context ~irmin:irmin_state ~nds step
      | `Inactive -> produce_irmin_only_proof context irmin_state step

    (** Verify a [Dual] proof, mirroring {!produce_dual_proof}: open a
        [Verify]-mode session against the NDS proof
        ({!NDS_BACKEND.open_verify_session}), replay [step] against the
        [Verify]-mode handle, verify the Irmin half, then run the
        {!nds_proof_endpoints_match} cross-check.  Operation-level
        mismatches surface as {!Nds_errors.Verification_failed}, caught at
        the {!Nds.with_verification} boundary. *)
    let verify_dual_proof {irmin_proof; nds_proof} step =
      let open Lwt.Syntax in
      let verify_nds = Backend.open_verify_session nds_proof in
      with_step_handle (Some verify_nds) @@ fun step_nds ->
      (* Snapshot the [/pvm/nds_hash] marker before and after the
         kernel's step and thread the readings through ['a] so the
         cross-check below sees them. *)
      let irmin_step irmin_state =
        let* pre = read_nds_hash_marker irmin_state in
        (* Step's returned [nds_state] is discarded: deactivation is
           forbidden by the execution, so a step reaching here can only
           return [Active _]. *)
        let* {irmin = irmin'; _}, a =
          step {irmin = irmin_state; nds = step_nds}
        in
        let+ post = read_nds_hash_marker irmin' in
        (irmin', (pre, post, a))
      in
      let* result =
        Nds.with_verification verify_nds @@ fun _ ->
        Irmin.verify_proof irmin_proof irmin_step
      in
      match result with
      | Error _ | Ok None -> Lwt.return_none
      | Ok (Some (irmin', (pre_nds_hash, post_nds_hash, a))) -> (
          (* Same cross-check as {!produce_dual_proof}: the proof
             asserts NDS-active before and after, so the durable must
             carry [/pvm/nds_hash] on both ends, and the proof's
             start/stop must match those readings. *)
          match (pre_nds_hash, post_nds_hash) with
          | None, _ | _, None -> Lwt.return_none
          | Some pre, Some post ->
              if
                nds_proof_endpoints_match
                  ~expected_pre:pre
                  ~expected_post:post
                  nds_proof
              then Lwt.return_some ({irmin = irmin'; nds = step_nds}, a)
              else Lwt.return_none)

    (** Verify an [Irmin_only] proof: replay [step] from [Inactive] and
        verify the Irmin half.  The [/pvm/nds_hash] marker
        (committed by the Irmin proof) is the soundness gate that pins
        down the post-state's NDS handle; the per-arm cases below accept
        the two canonical transitions and reject the rest. *)
    let verify_irmin_only_proof irmin_p step =
      let open Lwt.Syntax in
      (* Read [/pvm/nds_hash] only on an activation tick.

         A tick that left NDS inactive can come from a single-state
         prover, which has no notion of the marker and never reads that
         path. On a real state, where [/pvm] exists, its absence is not
         provable from the nodes such a proof carries, so reading it here
         would fail the verification. The step's tag already reports NDS
         stayed inactive, and only the encoder writes the marker, solely
         when promoting to [Active].

         An activation tick can only come from a prover that ran the
         boundary, which read the marker itself. *)
      let irmin_step irmin_state =
        let* {irmin = irmin'; nds = nds_state'}, v =
          step {irmin = irmin_state; nds = Inactive}
        in
        match nds_state' with
        | Inactive -> Lwt.return (irmin', (`Stayed_inactive, v))
        | Active nds ->
            let+ post_nds_hash = read_nds_hash_marker irmin' in
            (irmin', (`Activated (nds, post_nds_hash), v))
        | In_step _ ->
            invalid_access "a replay from Inactive returned a step handle"
      in
      let* result = Irmin.verify_proof irmin_p irmin_step in
      match result with
      | None -> Lwt.return_none
      | Some (irmin', (`Stayed_inactive, v)) ->
          (* Pre-activation tick that stayed pre-activation: the step's
             tag reports [Inactive], so no marker was read.  Accept. *)
          Lwt.return_some ({irmin = irmin'; nds = Inactive}, v)
      | Some (irmin', (`Activated (nds, Some post_nds_hash), v))
        when Bytes.equal post_nds_hash empty_registry_hash ->
          (* Activation tick: step minted a fresh [Active] handle via
             the verifier-configured factory and the encoder wrote
             the canonical empty-registry hash to [/pvm/nds_hash].
             Reuse the step's handle. *)
          Lwt.return_some ({irmin = irmin'; nds = Active nds}, v)
      | Some (_, (`Activated (_, None), _)) ->
          (* Step says [Active] but the tree carries no marker —
             a step cannot unilaterally promote to [Active] without
             the encoder committing the cryptographic marker. *)
          Lwt.return_none
      | Some (_, (`Activated (_, Some _), _)) ->
          (* Step's tag and marker agree on [Active] but the marker
             is not the canonical [empty_registry_hash] — the kernel
             mutated the registry within this tick (impossible for a
             single activation tick) or the proof is non-canonical
             and a [Dual] proof would be required. *)
          Lwt.return_none

    (** Proof-verification entry point, mirror of {!produce_proof}:
        dispatch on the proof variant — [Irmin_only] to
        {!verify_irmin_only_proof}, [Dual] to {!verify_dual_proof}.

        The proof is untrusted, so a marker / handle disagreement while
        replaying it is a property of the proof, not a bug, and becomes a
        rejection.  Both arms need the guard: [Dual] replays [Active], so a
        proof whose tree carries no matching marker hits the mismatch
        before the endpoint check, and [Irmin_only] replays [Inactive], so
        one whose tree does carry a marker hits it too. *)
    let verify_proof p step =
      Lwt.catch
        (fun () ->
          match p with
          | Irmin_only irmin_p -> verify_irmin_only_proof irmin_p step
          | Dual dual -> verify_dual_proof dual step)
        (function
          | Marker_handle_mismatch _ -> Lwt.return_none | exn -> Lwt.reraise exn)

    (* The single holder of a writeable handle. *)
    type owner = {
      mutable handle : Nds.t option;
      mutable writes : int;
      mutable step_running : bool;
    }

    type mut_state = {
      mutable irmin : Irmin.state;
      mutable owner : owner;
      mutable writes_seen : int;
      writable : bool;
    }

    let ensure_up_to_date m =
      if m.owner.step_running then
        invalid_access "a step is running on this NDS handle"
      else if m.writes_seen <> m.owner.writes then
        invalid_access
          "another state wrote this NDS handle since this state read it"

    let create ~irmin handle =
      {
        irmin;
        owner = {handle; writes = 0; step_running = false};
        writes_seen = 0;
        writable = true;
      }

    let irmin m = m.irmin

    let is_active m = Option.is_some m.owner.handle

    let share m ~irmin =
      ensure_up_to_date m ;
      {m with irmin}

    let readonly m = {m with writable = false}

    let replace m ~by ~irmin =
      ensure_up_to_date by ;
      m.irmin <- irmin ;
      m.owner <- by.owner ;
      m.writes_seen <- by.writes_seen

    let registry_hash m =
      ensure_up_to_date m ;
      Option.map Nds.registry_hash m.owner.handle

    let persist m =
      ensure_up_to_date m ;
      Option.iter
        (fun nds ->
          if not (Bytes.equal (Backend.persist nds) (Nds.registry_hash nds))
          then
            invalid_arg
              "Dual_state.persist: the commit id differs from the registry \
               hash; the NDS hashing and commit schemes have diverged")
        m.owner.handle

    let to_imm m =
      ensure_up_to_date m ;
      {
        irmin = m.irmin;
        nds =
          (match m.owner.handle with
          | None -> Inactive
          | Some nds -> Active (Nds.Snapshot.take nds));
      }

    let from_imm s =
      let handle =
        match handle_of s.nds with
        | `Inactive -> None
        | `Snapshot snapshot -> Some (Nds.Snapshot.writable_copy snapshot)
        | `Step nds -> Some Nds.Snapshot.(writable_copy (take nds))
      in
      create ~irmin:s.irmin handle

    let run_step m f =
      let open Lwt.Syntax in
      if not m.writable then
        invalid_access "a read-only state cannot be evaluated" ;
      ensure_up_to_date m ;
      let owner = m.owner in
      owner.step_running <- true ;
      let step = {running = true} in
      let install (s : state) =
        let handle =
          match s.nds with
          | In_step step_handle when step_handle.step == step ->
              step_handle.handle
          | In_step _ ->
              invalid_access "a step returned a handle it did not use"
          | Active snapshot -> Some (Nds.Snapshot.writable_copy snapshot)
          | Inactive ->
              if Option.is_some owner.handle then
                invalid_access "a step deactivated the NDS" ;
              None
        in
        m.irmin <- s.irmin ;
        owner.handle <- handle ;
        owner.writes <- owner.writes + 1 ;
        m.writes_seen <- owner.writes
      in
      Lwt.finalize
        (fun () ->
          Lwt.catch
            (fun () ->
              let+ s, a =
                f {irmin = m.irmin; nds = In_step {handle = owner.handle; step}}
              in
              install s ;
              a)
            (fun exn ->
              (* The step may have written the handle: no state can use it. *)
              owner.writes <- owner.writes + 1 ;
              Lwt.reraise exn))
        (fun () ->
          step.running <- false ;
          owner.step_running <- false ;
          Lwt.return_unit)

    module Internal_for_tests = struct
      let insert_failure {irmin = irmin_state; nds = nds_state} =
        let open Lwt.Syntax in
        let+ irmin' = Irmin.Internal_for_tests.insert_failure irmin_state in
        {irmin = irmin'; nds = nds_state}

      let make_dual_proof ~irmin_proof ~nds_proof =
        Dual {irmin_proof; nds_proof}

      let write_nds_hash = write_nds_hash_marker

      let read_nds_hash = read_nds_hash_marker

      let with_step_handle handle f = with_step_handle (Some handle) f

      let registry_hash = registry_hash
    end
  end

  let wasm_pvm_machine_dual ~config ~make_empty_nds =
    let module Vm = Tezos_scoru_wasm.Wasm_vm.Make_vm (struct
      let config = config

      let make_empty_nds = Some make_empty_nds
    end) in
    let nds_signalled =
      Option.is_some
        (Tezos_scoru_wasm.Wasm_pvm_config.activation_level
           config
           Nds_host_functions)
    in
    (* Until Layer 1 records the NDS signal, the machine reads proofs and
       states as the single-storage machine does (see the .mli). Thus Octez
       versions with and without the dual-state machine give the same verdict
       on every refutation or outbox proof of a released protocol. *)
    let module State = struct
      include Dual_state

      let proof_encoding =
        if nds_signalled then proof_encoding
        else
          Data_encoding.conv
            (function
              | Irmin_only proof -> proof
              | Dual _ ->
                  invalid_arg
                    "Dual_state: a Dual proof has no encoding before Layer 1 \
                     records the NDS signal")
            (fun proof -> Irmin_only proof)
            Irmin.proof_encoding

      module Encoding_runner = struct
        include Dual_state.Encoding_runner

        let decode (state : state) =
          if (not nds_signalled) && not (nds_active state.nds) then
            Irmin.Encoding_runner.decode state.irmin
          else Dual_state.Encoding_runner.decode state

        let decode_storage (state : state) =
          if (not nds_signalled) && not (nds_active state.nds) then
            Irmin.Encoding_runner.decode_storage state.irmin
          else Dual_state.Encoding_runner.decode_storage state
      end
    end in
    (module Tezos_scoru_wasm.Wasm_pvm.Make_pvm (Vm) (State)
    : Tezos_scoru_wasm.Wasm_pvm_sig.S
      with type context = Dual_state.context
       and type state = Dual_state.state
       and type proof = Dual_state.proof)
end
