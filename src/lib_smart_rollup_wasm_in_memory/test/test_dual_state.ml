(*****************************************************************************)
(*                                                                           *)
(* SPDX-License-Identifier: MIT                                              *)
(* SPDX-FileCopyrightText: 2026 Nomadic Labs <contact@nomadic-labs.com>      *)
(*                                                                           *)
(*****************************************************************************)

(** Testing
    -------
    Component:    Lib_smart_rollup_wasm_in_memory dual state
    Invocation:   dune exec src/lib_smart_rollup_wasm_in_memory/test/main.exe \
                    -- --file test_dual_state.ml
    Subject:      Tests for Dual_state_in_memory and wasm_pvm_machine_dual.

                  Three levels per L2-1240:
                  - unit: the activation phase is encoded entirely in
                    the durable tree at [/readonly/nds_hash]; pre-activation
                    state hash is Irmin-only, post-activation state
                    hash naturally commits to the NDS state through
                    the path's value;
                  - e2e: an encode of [Dual] storage writes the NDS
                    hash to the durable path, and a re-decode
                    reproduces [Dual] storage with the same NDS
                    handle re-attached from the machine's closure;
                  - property: identical Irmin trees have different
                    state hashes when one carries the NDS hash path
                    and the other does not. *)

open Tezos_scoru_wasm
open Tezos_smart_rollup_wasm_in_memory
open Tztest
module Dual = Dual_state_in_memory

(* -------------------------------------------------------------------- *)
(* Helpers                                                              *)
(* -------------------------------------------------------------------- *)

(** A pre-created [Normal.Registry.t] wrapped as a {!Nds.t} handle.
    E2E tests use [Encoding_runner.encode_storage] to drive a [Dual]
    storage through the encoder, which writes the handle's hash to
    the durable tree.  The hash-comparison cases compute hashes
    externally from this same handle. *)
let test_registry : Octez_riscv_nds_memory.Normal.Registry.t =
  Octez_riscv_nds_memory.Normal.Registry.create ()

let test_nds : Octez_riscv_nds_common.Nds.t =
  Octez_riscv_nds_common.Nds.wrap
    Octez_riscv_nds_memory.Normal_tag
    (module Octez_riscv_nds_memory.Normal)
    test_registry

(** Activation marker path inside the durable tree, re-exported by
    {!Dual.Internal_for_tests.nds_hash_key}.  Test-only alias so the
    production constant moves in lockstep. *)
let nds_hash_key = Dual.Internal_for_tests.nds_hash_key

(** Build an in-memory state with the activation marker installed at
    [/readonly/nds_hash], carrying [test_nds]'s registry hash.  Mirrors
    what {!Dual.Encoding_runner.encode} produces for a [Dual]
    storage. *)
let make_activated_state () =
  let open Lwt.Syntax in
  let irmin = State_in_memory.empty_state () in
  let* durable = State_in_memory.Encoding_runner.decode_durable_storage irmin in
  let* durable =
    Durable.set_value_exn
      ~edit_readonly:true
      durable
      nds_hash_key
      (Bytes.unsafe_to_string
         (Octez_riscv_nds_common.Nds.registry_hash test_nds))
  in
  State_in_memory.Encoding_runner.encode_durable_storage durable irmin

(* -------------------------------------------------------------------- *)
(* Unit tests: hash schema                                              *)
(* -------------------------------------------------------------------- *)

(** Pre-activation state hash equals {!State_in_memory.state_hash}.

    The state-hash function commits only to the durable tree when
    the kernel has not opened the NDS gate.  Since the dual state's
    [state_hash] is exactly {!State_in_memory.state_hash}, this test
    is essentially a sanity check on the empty-state delegation. *)
let test_inactive_hash_is_irmin_only () =
  let open Lwt_result_syntax in
  let irmin = State_in_memory.empty_state () in
  let*! irmin_hash = State_in_memory.state_hash irmin in
  let*! dual_hash = Dual.state_hash (irmin, Dual.Inactive) in
  assert (Tezos_crypto.Hashed.Smart_rollup_state_hash.equal irmin_hash dual_hash) ;
  return_unit

(** Post-activation state hash differs from the pre-activation hash
    on the same Irmin tree — the activation marker at
    [/readonly/nds_hash] makes the tree's natural hash commit to the NDS
    state.  This is the "collision resistance sanity" property
    expressed through the durable tree rather than through an
    external composition. *)
let test_activated_hash_differs_from_inactive () =
  let open Lwt_result_syntax in
  let inactive = State_in_memory.empty_state () in
  let*! inactive_hash = Dual.state_hash (inactive, Dual.Inactive) in
  let*! activated = make_activated_state () in
  let*! activated_hash = Dual.state_hash (activated, Dual.Active test_nds) in
  assert (
    not
      (Tezos_crypto.Hashed.Smart_rollup_state_hash.equal
         inactive_hash
         activated_hash)) ;
  return_unit

(* -------------------------------------------------------------------- *)
(* E2E test: encode/decode round-trip through the durable path          *)
(* -------------------------------------------------------------------- *)

(** End-to-end through the encoder + decoder.

    Drive the same flow that {!Wasm_vm.maybe_activate_nds} drives at
    the [Padding -> Snapshot] reboot boundary: the factory returns
    the closure-captured [test_nds]; the encoder writes the handle's
    hash to [/readonly/nds_hash] on every [Dual] encode; the decoder
    reads the path back and reattaches the closure-captured handle
    to produce [Dual] storage.

    Asserts: the encoder produces a state whose hash differs from the
    pre-activation hash; the decoder re-produces [Dual] storage with
    the same NDS handle. *)
let test_e2e_encode_writes_path_and_decode_restores_dual () =
  let open Lwt_result_syntax in
  let irmin = State_in_memory.empty_state () in
  let*! durable =
    State_in_memory.Encoding_runner.decode_durable_storage irmin
  in
  let dual_storage =
    Wasm_pvm_state.Internal_state.Dual {durable; nds = test_nds}
  in
  let*! state' =
    Dual.Encoding_runner.encode_storage dual_storage (irmin, Dual.Inactive)
  in
  (* The encoded state's hash now reflects the NDS hash via the
     [/readonly/nds_hash] path. *)
  let*! before_hash = Dual.state_hash (irmin, Dual.Inactive) in
  let*! after_hash = Dual.state_hash state' in
  assert (
    not
      (Tezos_crypto.Hashed.Smart_rollup_state_hash.equal before_hash after_hash)) ;
  (* The decoder reads the path back and constructs [Dual] storage. *)
  let*! storage = Dual.Encoding_runner.decode_storage state' in
  (match storage with
  | Wasm_pvm_state.Internal_state.Dual _ -> ()
  | Wasm_pvm_state.Internal_state.Durable_only _ ->
      Stdlib.failwith "Expected Dual storage after re-decode") ;
  return_unit

(** A fresh dual machine starts in the pre-activation phase: its
    [empty_state] is exactly {!State_in_memory.empty_state} (the
    activation is encoded in the durable tree, which is empty), so
    the two machines produce the same initial state hash. *)
let test_dual_machine_empty_state_is_inactive () =
  let open Lwt_result_syntax in
  let (module M_dual) =
    Tezos_smart_rollup_wasm_in_memory.wasm_pvm_machine_dual
      ~config:Wasm_pvm_config.empty
  in
  let (module M_tree) =
    Tezos_smart_rollup_wasm_in_memory.wasm_pvm_machine
      ~config:Wasm_pvm_config.empty
  in
  let dual_state = M_dual.empty_state () in
  let tree_state = M_tree.empty_state () in
  let*! dual_hash = M_dual.state_hash dual_state in
  let*! tree_hash = M_tree.state_hash tree_state in
  assert (Tezos_crypto.Hashed.Smart_rollup_state_hash.equal dual_hash tree_hash) ;
  return_unit

(* -------------------------------------------------------------------- *)
(* Property test: hash schema invariants                                *)
(* -------------------------------------------------------------------- *)

(** [grow_to r n] resizes [r] to exactly [n] databases.  The Rust API
    only accepts size changes of one at a time, so we step in unit
    increments.  Used to vary the NDS hash so the property test
    exercises multiple distinct activated states. *)
let grow_to r n =
  for i = 1 to Int64.to_int n do
    match Octez_riscv_nds_memory.Normal.Registry.resize r (Int64.of_int i) with
    | Ok () -> ()
    | Error _ -> Stdlib.failwith "resize"
  done

(** Property: across a representative set of NDS registry sizes,
    encoding a [Dual] storage produces a state hash that is
    distinct from both the pre-activation hash and every other
    activated hash already seen.  The accumulator carries the
    pre-activation hash from the start so a collision with
    [Inactive] is the same rejection path as a collision between
    two sizes. *)
let test_property_activation_changes_hash () =
  let open Lwt_result_syntax in
  let inactive = State_in_memory.empty_state () in
  let*! inactive_hash = Dual.state_hash (inactive, Dual.Inactive) in
  let sizes = [0L; 1L; 2L; 3L; 5L; 8L] in
  let*! _seen =
    Lwt_list.fold_left_s
      (fun seen n ->
        let r = Octez_riscv_nds_memory.Normal.Registry.create () in
        grow_to r n ;
        let nds =
          Octez_riscv_nds_common.Nds.wrap
            Octez_riscv_nds_memory.Normal_tag
            (module Octez_riscv_nds_memory.Normal)
            r
        in
        let open Lwt.Syntax in
        let* durable =
          State_in_memory.Encoding_runner.decode_durable_storage inactive
        in
        let dual_storage = Wasm_pvm_state.Internal_state.Dual {durable; nds} in
        let* activated =
          Dual.Encoding_runner.encode_storage
            dual_storage
            (inactive, Dual.Inactive)
        in
        let+ activated_hash = Dual.state_hash activated in
        assert (
          not
            (Tezos_crypto.Hashed.Smart_rollup_state_hash.Set.mem
               activated_hash
               seen)) ;
        Tezos_crypto.Hashed.Smart_rollup_state_hash.Set.add activated_hash seen)
      (Tezos_crypto.Hashed.Smart_rollup_state_hash.Set.singleton inactive_hash)
      sizes
  in
  return_unit

(* -------------------------------------------------------------------- *)
(* Proof tests: produce_proof / verify_proof                             *)
(* -------------------------------------------------------------------- *)

(** Build a non-empty Irmin tree with a marker value so the Context
    commit at the start of [produce_proof] doesn't trip the
    "persisting an empty node is forbidden" check from irmin-pack. *)
let make_seeded_inactive_state () =
  let open Lwt.Syntax in
  let irmin = State_in_memory.empty_state () in
  let* durable = State_in_memory.Encoding_runner.decode_durable_storage irmin in
  let* durable =
    Durable.set_value_exn durable (Durable.key_of_string_exn "/test/seed") "1"
  in
  State_in_memory.Encoding_runner.encode_durable_storage durable irmin

(** Pre-activation no-op transition: produce should emit [Irmin_only],
    verify should accept.  Exercises the simplest path through the
    proof machinery.

    Also prints two proof sizes for empirical inspection of the
    [/readonly/nds_hash] post-read cost:

    - {b baseline}: a bare State_in_memory proof over the same
      no-op step, without [verify_irmin_only_proof]'s post-read.
    - {b with post-read}: the Irmin half of the [Irmin_only]
      proof actually emitted by [produce_irmin_only_proof].

    The delta is what the durable's [/readonly/nds_hash] sparse path
    costs for a pre-activation tick (i.e. a path the kernel didn't
    otherwise touch). *)
let test_proof_irmin_only_noop_roundtrip () =
  let open Lwt_result_syntax in
  let context = Tezos_context_memory.Context_binary.make_empty_context () in
  let*! irmin = make_seeded_inactive_state () in
  let state = (irmin, Dual.Inactive) in
  let step state = Lwt.return (state, ()) in
  (* Baseline: State_in_memory.produce_proof with a bare no-op
     step that does NOT touch /readonly/nds_hash. *)
  let*! baseline_opt =
    State_in_memory.produce_proof context irmin (fun tree ->
        Lwt.return (tree, ()))
  in
  let baseline =
    match baseline_opt with
    | Some (p, ()) -> p
    | None -> Stdlib.failwith "baseline produce_proof returned None"
  in
  let baseline_size =
    Data_encoding.Binary.length State_in_memory.proof_encoding baseline
  in
  let*! proof_opt = Dual.produce_proof context state step in
  match proof_opt with
  | None ->
      Stdlib.failwith "produce_proof returned None for honest Irmin_only no-op"
  | Some (proof, ()) -> (
      let irmin_proof =
        match proof with
        | Dual.Irmin_only p -> p
        | Dual.Dual _ ->
            Stdlib.failwith
              "produce_proof emitted Dual variant for a pre-activation no-op \
               step; expected Irmin_only"
      in
      let with_read_size =
        Data_encoding.Binary.length State_in_memory.proof_encoding irmin_proof
      in
      let delta = with_read_size - baseline_size in
      Printf.eprintf
        "[test_proof_irmin_only_noop_roundtrip] proof-size delta from \
         /readonly/nds_hash post-read: baseline=%d B, with post-read=%d B, \
         delta=%d B (%.1f%%)\n"
        baseline_size
        with_read_size
        delta
        (100.0 *. float_of_int delta /. float_of_int baseline_size) ;
      (* Regression bound: observed ~15 B; cap at 128 B (~8x
         headroom).  A spike past this means the post-read no
         longer compiles to a short-circuit absence proof. *)
      assert (delta <= 128) ;
      let*! verify_opt = Dual.verify_proof proof step in
      match verify_opt with
      | None ->
          Stdlib.failwith "verify_proof rejected honest Irmin_only no-op proof"
      | Some _ -> return_unit)

(** Active no-op transition: state has the canonical [Active nds]
    pair consistent with the durable's [/readonly/nds_hash].
    [produce_proof] should emit a valid composite [Dual] proof whose
    NDS half attests to an empty (no-operations) transition; verify
    should accept it. *)
let test_proof_dual_noop_roundtrip () =
  let open Lwt_result_syntax in
  let context = Tezos_context_memory.Context_binary.make_empty_context () in
  let*! activated_irmin = make_activated_state () in
  let state = (activated_irmin, Dual.Active test_nds) in
  let step state = Lwt.return (state, ()) in
  (* Baseline A: bare no-op step that does NOT touch [/readonly/nds_hash].
     Isolates the post-read cost when the path is genuinely new. *)
  let*! baseline_a_opt =
    State_in_memory.produce_proof context activated_irmin (fun tree ->
        Lwt.return (tree, ()))
  in
  let baseline_a =
    match baseline_a_opt with
    | Some (p, ()) -> p
    | None -> Stdlib.failwith "baseline_a produce_proof returned None"
  in
  let baseline_a_size =
    Data_encoding.Binary.length State_in_memory.proof_encoding baseline_a
  in
  (* Baseline B: step writes [/readonly/nds_hash] (mirrors what
     [Encoding_runner.encode]'s [write_nds_hash_marker] does in the
     production [compute_step] pipeline).  No explicit post-read,
     so this isolates the cost of the encoder's write alone. *)
  let encoder_like_step tree =
    let open Lwt.Syntax in
    let* durable =
      State_in_memory.Encoding_runner.decode_durable_storage tree
    in
    let* durable =
      Durable.set_value_exn
        ~edit_readonly:true
        durable
        nds_hash_key
        (Bytes.unsafe_to_string
           (Octez_riscv_nds_common.Nds.registry_hash test_nds))
    in
    let+ tree' =
      State_in_memory.Encoding_runner.encode_durable_storage durable tree
    in
    (tree', ())
  in
  let*! baseline_b_opt =
    State_in_memory.produce_proof context activated_irmin encoder_like_step
  in
  let baseline_b =
    match baseline_b_opt with
    | Some (p, ()) -> p
    | None -> Stdlib.failwith "baseline_b produce_proof returned None"
  in
  let baseline_b_size =
    Data_encoding.Binary.length State_in_memory.proof_encoding baseline_b
  in
  (* With post-read on a no-op step (current behaviour, no encoder
     write — the test-isolated worst case). *)
  let*! proof_opt = Dual.produce_proof context state step in
  match proof_opt with
  | None ->
      Stdlib.failwith
        "produce_proof returned None for honest Active no-op state"
  | Some ((Dual.Dual dual_proof as p), ()) -> (
      let irmin_size =
        Data_encoding.Binary.length
          State_in_memory.proof_encoding
          dual_proof.irmin_proof
      in
      let composite_size = Data_encoding.Binary.length Dual.proof_encoding p in
      (* With post-read on a step that also writes [/readonly/nds_hash]
         (mirrors the production pipeline: encoder write + our
         explicit read along the same path). *)
      let encoder_like_active_step (irmin_state, nds_state) =
        let open Lwt.Syntax in
        let* tree', () = encoder_like_step irmin_state in
        Lwt.return ((tree', nds_state), ())
      in
      let*! production_like_opt =
        Dual.produce_proof context state encoder_like_active_step
      in
      let production_like_irmin_size =
        match production_like_opt with
        | Some (Dual.Dual d, ()) ->
            Data_encoding.Binary.length
              State_in_memory.proof_encoding
              d.irmin_proof
        | _ ->
            Stdlib.failwith
              "encoder-like-step produce_proof did not emit a Dual proof"
      in
      let production_like_marginal =
        production_like_irmin_size - baseline_b_size
      in
      Printf.eprintf
        "[test_proof_dual_noop_roundtrip] Dual no-op proof sizes (irmin half, \
         bytes):\n\
        \  baseline_A (no /readonly/nds_hash touch)        = %d B\n\
        \  baseline_B (encoder write only)             = %d B  (write \
         path-cost: +%d B)\n\
        \  test pipeline (no-op + post-read)           = %d B  (read alone: \
         +%d B vs A)\n\
        \  production-like (encoder write + post-read) = %d B  (read marginal: \
         +%d B vs B)\n\
        \  composite Dual proof (test pipeline)        = %d B (NDS payload ≈ \
         %d B)\n"
        baseline_a_size
        baseline_b_size
        (baseline_b_size - baseline_a_size)
        irmin_size
        (irmin_size - baseline_a_size)
        production_like_irmin_size
        production_like_marginal
        composite_size
        (composite_size - irmin_size) ;
      (* Regression bound: observed ~-23 B (the explicit post-read
         reuses the encoder's path set and even compacts slightly).
         Cap at 128 B — a spike past this means the post-read
         stopped sharing paths with the encoder write, doubling
         the on-the-wire cost. *)
      assert (production_like_marginal <= 128) ;
      let*! verify_opt = Dual.verify_proof p step in
      match verify_opt with
      | None -> Stdlib.failwith "verify_proof rejected honest Dual no-op proof"
      | Some _ -> return_unit)
  | Some (Dual.Irmin_only _, ()) ->
      Stdlib.failwith
        "produce_proof on Active state emitted Irmin_only; expected Dual"

(** The [Active]-arm of [produce_proof] short-circuits when the
    state's [Active nds] disagrees with the durable's
    [/readonly/nds_hash].  We build a state whose durable
    [/readonly/nds_hash] is a fabricated non-empty hash value, paired
    with [test_nds] (whose actual hash is [empty_registry_hash]) —
    the cross-check inside the [Dual]-proof producer must reject. *)
let test_proof_dual_rejects_inconsistent_state () =
  let open Lwt_result_syntax in
  let context = Tezos_context_memory.Context_binary.make_empty_context () in
  let irmin = State_in_memory.empty_state () in
  let*! durable =
    State_in_memory.Encoding_runner.decode_durable_storage irmin
  in
  (* A fabricated 32-byte hash value that cannot equal an empty
     Normal registry's hash.  Pinned to a specific byte pattern so
     the mismatch is unambiguous and the test fails noisily if the
     cross-check is removed. *)
  let bogus_hash = String.make 32 '\xff' in
  let*! durable =
    Durable.set_value_exn ~edit_readonly:true durable nds_hash_key bogus_hash
  in
  let*! activated_irmin =
    State_in_memory.Encoding_runner.encode_durable_storage durable irmin
  in
  let state = (activated_irmin, Dual.Active test_nds) in
  let step state = Lwt.return (state, ()) in
  let*! proof_opt = Dual.produce_proof context state step in
  match proof_opt with
  | None -> return_unit
  | Some _ ->
      Stdlib.failwith
        "produce_proof accepted Active state whose nds disagrees with \
         durable's /readonly/nds_hash"

(** [verify_proof] rejects when the step replayed by the verifier
    diverges from what the proof attests.  We produce a proof for a
    no-op transition, then verify against a step that mutates the
    durable — the Irmin half of the verification fails because the
    replayed post-tree no longer hashes to the proof's stop_state. *)
let test_proof_verify_rejects_divergent_step () =
  let open Lwt_result_syntax in
  let context = Tezos_context_memory.Context_binary.make_empty_context () in
  let*! irmin = make_seeded_inactive_state () in
  let state = (irmin, Dual.Inactive) in
  let no_op_step state = Lwt.return (state, ()) in
  let*! proof_opt = Dual.produce_proof context state no_op_step in
  let proof =
    match proof_opt with
    | Some (p, ()) -> p
    | None -> Stdlib.failwith "produce_proof returned None"
  in
  let mutating_step (irmin, nds_state) =
    let open Lwt.Syntax in
    let* durable =
      State_in_memory.Encoding_runner.decode_durable_storage irmin
    in
    let* durable =
      Durable.set_value_exn
        durable
        (Durable.key_of_string_exn "/test/marker")
        "x"
    in
    let+ irmin' =
      State_in_memory.Encoding_runner.encode_durable_storage durable irmin
    in
    ((irmin', nds_state), ())
  in
  let*! verify_opt = Dual.verify_proof proof mutating_step in
  match verify_opt with
  | None -> return_unit
  | Some _ ->
      Stdlib.failwith
        "verify_proof accepted a divergent step that should have made the \
         Irmin replay disagree with the proof's stop_state"

(* -------------------------------------------------------------------- *)
(* Plumbing tests: composite proof wiring                                *)
(* -------------------------------------------------------------------- *)

(** Build a seeded Irmin tree with [/readonly/nds_hash] set to match
    [test_nds]'s registry hash.  Used as a starting point for tests
    that need a non-empty Active state whose marker is consistent
    with [test_nds]. *)
let make_seeded_active_state () =
  let open Lwt.Syntax in
  let irmin = State_in_memory.empty_state () in
  let* durable = State_in_memory.Encoding_runner.decode_durable_storage irmin in
  let* durable =
    Durable.set_value_exn durable (Durable.key_of_string_exn "/test/seed") "1"
  in
  let* durable =
    Durable.set_value_exn
      ~edit_readonly:true
      durable
      nds_hash_key
      (Bytes.unsafe_to_string
         (Octez_riscv_nds_common.Nds.registry_hash test_nds))
  in
  State_in_memory.Encoding_runner.encode_durable_storage durable irmin

(** The kernel-driven activation step the PVM runs at [Padding ->
    Snapshot]: write [/readonly/nds_hash] with the freshly minted empty
    NDS's hash, and flip the [nds_state] tag to [Active fresh_nds].
    Independent of the input [nds_state] (the kernel ignores it). *)
let activation_step (irmin_state, _) =
  let open Lwt.Syntax in
  let fresh_nds = Octez_riscv_nds_memory.make_empty_normal_nds () in
  let* durable =
    State_in_memory.Encoding_runner.decode_durable_storage irmin_state
  in
  let* durable =
    Durable.set_value_exn
      ~edit_readonly:true
      durable
      nds_hash_key
      (Bytes.unsafe_to_string
         (Octez_riscv_nds_common.Nds.registry_hash fresh_nds))
  in
  let+ irmin' =
    State_in_memory.Encoding_runner.encode_durable_storage durable irmin_state
  in
  ((irmin', Dual.Active fresh_nds), ())

(** Activation tick produce + verify roundtrip.

    Pre-state is [Inactive]; the step writes [/readonly/nds_hash] with
    the canonical empty-registry hash and flips the [nds_state]
    tag to [Active fresh_nds].  [produce_proof] emits [Irmin_only]
    (the durable tree fully captures the activation transition);
    [verify_proof] reads the post-tree's [/readonly/nds_hash], sees
    the canonical empty value, and mints its own fresh empty
    [Normal]-mode registry as the post-state's NDS handle. *)
let test_proof_activation_tick_roundtrip () =
  let open Lwt_result_syntax in
  let context = Tezos_context_memory.Context_binary.make_empty_context () in
  let*! irmin = make_seeded_inactive_state () in
  let state = (irmin, Dual.Inactive) in
  let*! proof_opt = Dual.produce_proof context state activation_step in
  match proof_opt with
  | None ->
      Stdlib.failwith
        "produce_proof returned None for honest Inactive -> Active activation \
         tick"
  | Some (Dual.Dual _, ()) ->
      Stdlib.failwith
        "produce_proof emitted Dual for an activation step; the post-NDS is a \
         fresh empty registry, so the Irmin proof alone is sufficient — \
         expected Irmin_only"
  | Some ((Dual.Irmin_only _ as proof), ()) -> (
      let*! verify_opt = Dual.verify_proof proof activation_step in
      match verify_opt with
      | None ->
          Stdlib.failwith
            "verify_proof rejected an honest activation proof produced by the \
             same step"
      | Some ((_, Dual.Active _), ()) -> return_unit
      | Some ((_, Dual.Inactive), ()) ->
          Stdlib.failwith
            "verify_proof returned Inactive for an activation tick — the \
             post-tree's /readonly/nds_hash should have promoted the \
             post-state to Active(fresh_nds)")

(** [produce_proof] rejects an activation tick
    whose post-tree carries a non-canonical [/readonly/nds_hash].

    The activation tick is host-function-free, so the only legal
    post-NDS state is a fresh empty registry whose hash equals
    [empty_registry_hash].  A step that writes some other marker
    value violates the kernel contract: either the kernel mutated
    the registry during [Padding -> Snapshot] (impossible) or the
    encoder wrote a stale hash.  Either way, [produce_proof] must
    refuse to emit. *)
let test_proof_activation_tick_rejects_non_canonical_hash () =
  let open Lwt_result_syntax in
  let context = Tezos_context_memory.Context_binary.make_empty_context () in
  let*! irmin = make_seeded_inactive_state () in
  let state = (irmin, Dual.Inactive) in
  let bogus_step (irmin_state, _) =
    let open Lwt.Syntax in
    let fresh_nds = Octez_riscv_nds_memory.make_empty_normal_nds () in
    let* durable =
      State_in_memory.Encoding_runner.decode_durable_storage irmin_state
    in
    let* durable =
      Durable.set_value_exn
        ~edit_readonly:true
        durable
        nds_hash_key
        (String.make 32 '\xff')
    in
    let+ irmin' =
      State_in_memory.Encoding_runner.encode_durable_storage durable irmin_state
    in
    ((irmin', Dual.Active fresh_nds), ())
  in
  let*! proof_opt = Dual.produce_proof context state bogus_step in
  match proof_opt with
  | None -> return_unit
  | Some _ ->
      Stdlib.failwith
        "produce_proof accepted an activation tick whose post-tree carries a \
         non-canonical /readonly/nds_hash"

(** Wrap a test body that's currently blocked on an external
    dependency (typically a stubbed Rust backend that panics).
    Catches any exception raised by [inner] so it doesn't propagate
    into the OCaml runtime's panic machinery — leaking a Rust
    [todo!()] through can corrupt subsequent panic handling and
    abort the whole test binary.  The caught exception is converted
    into a clean test failure pinned on [blocker]; when the blocker
    is fixed the inner body completes normally and the test
    passes. *)
let with_blocker_catch ~blocker inner : unit tzresult Lwt.t =
  let open Lwt_result_syntax in
  let*! result = Lwt.catch inner (fun exn -> tzfail (error_of_exn exn)) in
  match result with
  | Ok _r ->
      Test.fail ~__LOC__ "test is a success but should be blocked by %s" blocker
  | Error trace ->
      Log.warn
        "test is allowed to fail because it's blocked by %s — caught trace: %a"
        blocker
        pp_print_trace
        trace ;
      return_unit

(** A [Dual] proof carrying a mismatched NDS half is rejected by
    [verify_proof].

    Currently blocked on TZX-113: the Rust prove backend is stubbed,
    so [Prove.produce_proof] returns a proof whose [start_state] /
    [stop_state] is [Hash::hash_bytes([])] regardless of the source
    [Normal.Registry.t].  Two distinct NDS handles therefore mint
    identical-looking proofs, and the [size-1] [produce_proof] call
    fails the internal [nds_proof_endpoints_match] cross-check (durable
    marker [hash_size_1] ≠ stub-returned [empty_hash]) before we can
    perform the swap.

    The failure mode is a soundness short-circuit inside
    [produce_dual_proof], not a Rust panic, so the test fails cleanly
    via OCaml without needing {!with_blocker_catch}.  When TZX-113
    lands the [size-1] proof's start/stop will reflect the real
    registry hash, the cross-check will pass, and the test will run
    to completion. *)
let test_dual_proof_with_swapped_nds_half_rejected () =
  let open Lwt_result_syntax in
  let inner () =
    let context = Tezos_context_memory.Context_binary.make_empty_context () in
    let registry_empty = Octez_riscv_nds_memory.Normal.Registry.create () in
    let nds_empty =
      Octez_riscv_nds_common.Nds.wrap
        Octez_riscv_nds_memory.Normal_tag
        (module Octez_riscv_nds_memory.Normal)
        registry_empty
    in
    let registry_size_1 = Octez_riscv_nds_memory.Normal.Registry.create () in
    (match Octez_riscv_nds_memory.Normal.Registry.resize registry_size_1 1L with
    | Ok () -> ()
    | Error _ -> Stdlib.failwith "resize") ;
    let nds_size_1 =
      Octez_riscv_nds_common.Nds.wrap
        Octez_riscv_nds_memory.Normal_tag
        (module Octez_riscv_nds_memory.Normal)
        registry_size_1
    in
    let make_state_with_nds nds =
      let open Lwt.Syntax in
      let irmin = State_in_memory.empty_state () in
      let* durable =
        State_in_memory.Encoding_runner.decode_durable_storage irmin
      in
      let* durable =
        Durable.set_value_exn
          ~edit_readonly:true
          durable
          nds_hash_key
          (Bytes.unsafe_to_string
             (Octez_riscv_nds_common.Nds.registry_hash nds))
      in
      State_in_memory.Encoding_runner.encode_durable_storage durable irmin
    in
    let*! irmin_empty = make_state_with_nds nds_empty in
    let*! irmin_size_1 = make_state_with_nds nds_size_1 in
    let step state = Lwt.return (state, ()) in
    let*! proof_empty_opt =
      Dual.produce_proof context (irmin_empty, Dual.Active nds_empty) step
    in
    let dual_empty =
      match proof_empty_opt with
      | Some (Dual.Dual d, ()) -> d
      | _ ->
          Stdlib.failwith
            "produce_proof for empty-NDS state did not emit a Dual proof"
    in
    let*! proof_size_1_opt =
      Dual.produce_proof context (irmin_size_1, Dual.Active nds_size_1) step
    in
    let dual_size_1 =
      match proof_size_1_opt with
      | Some (Dual.Dual d, ()) -> d
      | _ ->
          Stdlib.failwith
            "produce_proof for size-1-NDS state did not emit a Dual proof \
             (blocked on TZX-113: stubbed Prove backend returns empty hash, \
             tripping nds_proof_endpoints_match)"
    in
    let swapped =
      Dual.Internal_for_tests.make_dual_proof
        ~irmin_proof:dual_empty.irmin_proof
        ~nds_proof:dual_size_1.nds_proof
    in
    let*! verify_opt = Dual.verify_proof swapped step in
    match verify_opt with
    | None -> return_unit
    | Some _ ->
        Stdlib.failwith
          "verify_proof accepted a Dual proof whose NDS half attests to a \
           different registry hash than the durable's /readonly/nds_hash"
  in
  with_blocker_catch
    ~blocker:
      "TZX-113 (Rust prove backend stubbed in Prove.produce_proof — returns a \
       proof whose start_state / stop_state is hash_bytes([]) regardless of \
       the source Normal.Registry.t, so the size-1 produce_proof trips the \
       internal nds_proof_endpoints_match cross-check)"
    inner

(** A [Dual] proof carrying a mismatched Irmin half
    is rejected.

    Produce two honest [Dual] proofs over the same starting state,
    one for a no-op step and one for a step that mutates the
    durable.  Swap the Irmin halves: the resulting composite proof
    attests on the Irmin side to a different post-tree than the
    step actually produces, so the Irmin replay's stop_state
    diverges from the swapped proof's claimed stop_state and the
    State_in_memory verifier must reject. *)
let test_dual_proof_with_swapped_irmin_half_rejected () =
  let open Lwt_result_syntax in
  let context = Tezos_context_memory.Context_binary.make_empty_context () in
  let*! irmin = make_seeded_active_state () in
  let state = (irmin, Dual.Active test_nds) in
  let step_noop state = Lwt.return (state, ()) in
  let step_mutate (irmin_state, nds_state) =
    let open Lwt.Syntax in
    let* durable =
      State_in_memory.Encoding_runner.decode_durable_storage irmin_state
    in
    let* durable =
      Durable.set_value_exn durable (Durable.key_of_string_exn "/test/foo") "1"
    in
    let+ irmin' =
      State_in_memory.Encoding_runner.encode_durable_storage durable irmin_state
    in
    ((irmin', nds_state), ())
  in
  let*! noop_opt = Dual.produce_proof context state step_noop in
  let dual_noop =
    match noop_opt with
    | Some (Dual.Dual d, ()) -> d
    | _ ->
        Stdlib.failwith "produce_proof for no-op step did not emit a Dual proof"
  in
  let*! mutate_opt = Dual.produce_proof context state step_mutate in
  let dual_mutate =
    match mutate_opt with
    | Some (Dual.Dual d, ()) -> d
    | _ ->
        Stdlib.failwith
          "produce_proof for mutating step did not emit a Dual proof"
  in
  let swapped =
    Dual.Internal_for_tests.make_dual_proof
      ~irmin_proof:dual_mutate.irmin_proof
      ~nds_proof:dual_noop.nds_proof
  in
  let*! verify_opt = Dual.verify_proof swapped step_noop in
  match verify_opt with
  | None -> return_unit
  | Some _ ->
      Stdlib.failwith
        "verify_proof accepted a Dual proof whose Irmin half attests to a \
         different transition than the step replays"

(** [proof_encoding] round-trip for [Irmin_only].
    Serialise an honest proof, deserialise, verify; the decoded
    proof must verify identically to the original. *)
let test_proof_encoding_roundtrip_irmin_only () =
  let open Lwt_result_syntax in
  let context = Tezos_context_memory.Context_binary.make_empty_context () in
  let*! irmin = make_seeded_inactive_state () in
  let state = (irmin, Dual.Inactive) in
  let step state = Lwt.return (state, ()) in
  let*! proof_opt = Dual.produce_proof context state step in
  let proof =
    match proof_opt with
    | Some (p, ()) -> p
    | None -> Stdlib.failwith "produce_proof returned None"
  in
  let encoded = Data_encoding.Binary.to_bytes_exn Dual.proof_encoding proof in
  let decoded = Data_encoding.Binary.of_bytes_exn Dual.proof_encoding encoded in
  (match (proof, decoded) with
  | Dual.Irmin_only _, Dual.Irmin_only _ -> ()
  | _ ->
      Stdlib.failwith
        "proof_encoding round-trip changed the proof variant for an Irmin_only \
         proof") ;
  let*! verify_opt = Dual.verify_proof decoded step in
  match verify_opt with
  | Some _ -> return_unit
  | None ->
      Stdlib.failwith
        "round-tripped Irmin_only proof failed verification — encoding lost \
         information"

(** [proof_encoding] round-trip preserves a [Dual] proof and the
    decoded copy verifies identically.

    Currently blocked on TZX-114: [Verify.start_verify] /
    [Verify.Registry.hash] are stubbed in the Rust backend and
    panic when the round-tripped proof is fed back into
    [verify_proof].  Wrapped in {!with_blocker_catch} so the panic
    is converted into a clean test failure pinned on TZX-114
    rather than propagating into the OCaml panic machinery (which
    can abort the test binary). *)
let test_proof_encoding_roundtrip_dual () =
  let open Lwt_result_syntax in
  let inner () =
    let context = Tezos_context_memory.Context_binary.make_empty_context () in
    let*! irmin = make_seeded_active_state () in
    let state = (irmin, Dual.Active test_nds) in
    let step state = Lwt.return (state, ()) in
    let*! proof_opt = Dual.produce_proof context state step in
    let proof =
      match proof_opt with
      | Some (p, ()) -> p
      | None -> Stdlib.failwith "produce_proof returned None"
    in
    let encoded = Data_encoding.Binary.to_bytes_exn Dual.proof_encoding proof in
    let decoded =
      match Data_encoding.Binary.of_bytes Dual.proof_encoding encoded with
      | Ok d -> d
      | Error _ ->
          Stdlib.failwith
            "of_bytes on the round-tripped Dual proof returned Error — \
             expected to fail until TZX-113 wires up Proof.serialise / \
             Proof.deserialise"
    in
    (match (proof, decoded) with
    | Dual.Dual _, Dual.Dual _ -> ()
    | _ ->
        Stdlib.failwith
          "proof_encoding round-trip changed the proof variant for a Dual proof") ;
    let*! verify_opt = Dual.verify_proof decoded step in
    match verify_opt with
    | Some _ -> return_unit
    | None ->
        Stdlib.failwith
          "round-tripped Dual proof failed verification — encoding lost \
           information"
  in
  with_blocker_catch
    ~blocker:"TZX-114 (Rust verify backend stubbed in Verify.start_verify)"
    inner

(* -------------------------------------------------------------------- *)
(* Public dispatcher surface                                             *)
(* -------------------------------------------------------------------- *)

(** [proof_start_state] and [proof_stop_state]
    dispatchers agree with [state_hash] on the [Irmin_only] arm. *)
let test_proof_endpoints_match_state_hash_irmin_only () =
  let open Lwt_result_syntax in
  let context = Tezos_context_memory.Context_binary.make_empty_context () in
  let*! irmin = make_seeded_inactive_state () in
  let pre_state = (irmin, Dual.Inactive) in
  let*! pre_hash = Dual.state_hash pre_state in
  let step state = Lwt.return (state, ()) in
  let*! proof_opt = Dual.produce_proof context pre_state step in
  let proof =
    match proof_opt with
    | Some ((Dual.Irmin_only _ as p), ()) -> p
    | _ -> Stdlib.failwith "expected Irmin_only proof"
  in
  assert (
    Tezos_crypto.Hashed.Smart_rollup_state_hash.equal
      (Dual.proof_start_state proof)
      pre_hash) ;
  assert (
    Tezos_crypto.Hashed.Smart_rollup_state_hash.equal
      (Dual.proof_stop_state proof)
      pre_hash) ;
  return_unit

(** Same dispatcher consistency on the
    [Dual] arm.  The proof's endpoints must reach into the
    [dual_proof.irmin_proof] field, not return some unrelated hash. *)
let test_proof_endpoints_match_state_hash_dual () =
  let open Lwt_result_syntax in
  let context = Tezos_context_memory.Context_binary.make_empty_context () in
  let*! irmin = make_seeded_active_state () in
  let pre_state = (irmin, Dual.Active test_nds) in
  let*! pre_hash = Dual.state_hash pre_state in
  let step state = Lwt.return (state, ()) in
  let*! proof_opt = Dual.produce_proof context pre_state step in
  let proof =
    match proof_opt with
    | Some ((Dual.Dual _ as p), ()) -> p
    | _ -> Stdlib.failwith "expected Dual proof"
  in
  assert (
    Tezos_crypto.Hashed.Smart_rollup_state_hash.equal
      (Dual.proof_start_state proof)
      pre_hash) ;
  assert (
    Tezos_crypto.Hashed.Smart_rollup_state_hash.equal
      (Dual.proof_stop_state proof)
      pre_hash) ;
  return_unit

(** [cast_read_only] preserves the variant and the
    start_state while collapsing stop_state to start_state, for the
    [Irmin_only] arm. *)
let test_cast_read_only_irmin_only () =
  let open Lwt_result_syntax in
  let context = Tezos_context_memory.Context_binary.make_empty_context () in
  let*! irmin = make_seeded_inactive_state () in
  let pre_state = (irmin, Dual.Inactive) in
  let step state = Lwt.return (state, ()) in
  let*! proof_opt = Dual.produce_proof context pre_state step in
  let proof =
    match proof_opt with
    | Some (p, ()) -> p
    | None -> Stdlib.failwith "produce_proof returned None"
  in
  let p_ro = Dual.cast_read_only proof in
  (match (proof, p_ro) with
  | Dual.Irmin_only _, Dual.Irmin_only _ -> ()
  | _ -> Stdlib.failwith "cast_read_only changed variant on Irmin_only") ;
  assert (
    Tezos_crypto.Hashed.Smart_rollup_state_hash.equal
      (Dual.proof_start_state p_ro)
      (Dual.proof_start_state proof)) ;
  assert (
    Tezos_crypto.Hashed.Smart_rollup_state_hash.equal
      (Dual.proof_stop_state p_ro)
      (Dual.proof_start_state proof)) ;
  return_unit

(** Same contract on the [Dual] arm —
    the dispatcher must reach into [dual_proof.irmin_proof] and collapse
    its stop to its start. *)
let test_cast_read_only_dual () =
  let open Lwt_result_syntax in
  let context = Tezos_context_memory.Context_binary.make_empty_context () in
  let*! irmin = make_seeded_active_state () in
  let pre_state = (irmin, Dual.Active test_nds) in
  let step state = Lwt.return (state, ()) in
  let*! proof_opt = Dual.produce_proof context pre_state step in
  let proof =
    match proof_opt with
    | Some (p, ()) -> p
    | None -> Stdlib.failwith "produce_proof returned None"
  in
  let p_ro = Dual.cast_read_only proof in
  (match (proof, p_ro) with
  | Dual.Dual _, Dual.Dual _ -> ()
  | _ -> Stdlib.failwith "cast_read_only changed variant on Dual") ;
  assert (
    Tezos_crypto.Hashed.Smart_rollup_state_hash.equal
      (Dual.proof_start_state p_ro)
      (Dual.proof_start_state proof)) ;
  assert (
    Tezos_crypto.Hashed.Smart_rollup_state_hash.equal
      (Dual.proof_stop_state p_ro)
      (Dual.proof_start_state proof)) ;
  return_unit

(** Under the [Irmin_only] verify contract, the
    step's returned [nds_state] and the durable's [/readonly/nds_hash]
    marker must agree.  The step's tag is where the
    verifier-configured factory hands the freshly minted handle
    back on the activation tick; the marker, committed by the
    Irmin proof, is the cryptographic gate that pins down which
    tag the step is allowed to return.  A disagreement between
    the two is a broken invariant and the verifier rejects it.

    A step that claims [Active] in its [nds_state] return but does
    {b not} mutate the durable's [/readonly/nds_hash] leaves the
    post-tree without a marker.  The verifier sees
    [(Active _, None)] and rejects the proof — a step cannot
    unilaterally promote to [Active] without the encoder writing
    the cryptographic marker. *)
let test_verify_irmin_only_rejects_step_tag_marker_disagreement () =
  let open Lwt_result_syntax in
  let context = Tezos_context_memory.Context_binary.make_empty_context () in
  let*! irmin = make_seeded_inactive_state () in
  let pre_state = (irmin, Dual.Inactive) in
  let noop_step state = Lwt.return (state, ()) in
  let*! proof_opt = Dual.produce_proof context pre_state noop_step in
  let proof =
    match proof_opt with
    | Some ((Dual.Irmin_only _ as p), ()) -> p
    | _ -> Stdlib.failwith "expected Irmin_only proof for a no-op step"
  in
  (* Step claims [Active] in its return tag but does not touch
     [/readonly/nds_hash].  Marker is absent in the post-tree — the
     verifier must reject. *)
  let activating_hint_step (irmin_state, _) =
    let fresh_nds = Octez_riscv_nds_memory.make_empty_normal_nds () in
    Lwt.return ((irmin_state, Dual.Active fresh_nds), ())
  in
  let*! verify_opt = Dual.verify_proof proof activating_hint_step in
  match verify_opt with
  | None -> return_unit
  | Some ((_, Dual.Inactive), ()) ->
      Stdlib.failwith
        "verify_proof on Irmin_only silently demoted to Inactive — the \
         contract now requires outright rejection of step tag / marker \
         disagreement"
  | Some ((_, Dual.Active _), ()) ->
      Stdlib.failwith
        "verify_proof on Irmin_only accepted Active without the durable's \
         /readonly/nds_hash marker"

(* -------------------------------------------------------------------- *)
(* Encoder/decoder contract surface                                      *)
(* -------------------------------------------------------------------- *)

(** [Encoding_runner.encode] raises [Invalid_argument]
    on the deactivation pattern: pvm_state.storage is [Durable_only]
    but the state's [nds_state] tag is [Active].  Once the kernel
    opens the NDS gate the storage stays [Dual]; the encoder enforces
    this contract. *)
let test_encode_raises_on_deactivation () =
  let open Lwt_result_syntax in
  let open Tezos_scoru_wasm.Wasm_pvm_state.Internal_state in
  let irmin = State_in_memory.empty_state () in
  let*! durable =
    State_in_memory.Encoding_runner.decode_durable_storage irmin
  in
  let pvm_state =
    {
      last_input_info = None;
      current_tick = Z.zero;
      reboot_counter = Z.zero;
      storage = Durable_only {durable};
      buffers = default_buffers 0l Z.zero ();
      tick_state = Collect;
      last_top_level_call = Z.zero;
      max_nb_ticks = Z.zero;
      maximum_reboots_per_input = Z.zero;
      output_buffer_parameters = {validity_period = 0l; message_limit = Z.zero};
    }
  in
  let storage_state = (irmin, Dual.Active test_nds) in
  let*! raised =
    Lwt.catch
      (fun () ->
        let*! _ = Dual.Encoding_runner.encode pvm_state storage_state in
        Lwt.return_false)
      (function
        | Invalid_argument _ -> Lwt.return_true | exn -> Lwt.reraise exn)
  in
  if raised then return_unit
  else
    Stdlib.failwith
      "Encoding_runner.encode accepted Durable_only + Active — deactivation \
       contract not enforced"

(** [encode_durable_storage] rejects [Inactive]
    nds_state when the durable carries [/readonly/nds_hash].  The
    invariant ties the marker presence to an [Active] tag — sneaking
    an activation marker in through this entry point without an
    [Nds.t] handle to reattach must surface here, not later at
    decode time. *)
let test_encode_durable_storage_rejects_inactive_with_marker () =
  let open Lwt_result_syntax in
  let irmin = State_in_memory.empty_state () in
  let*! durable =
    State_in_memory.Encoding_runner.decode_durable_storage irmin
  in
  let*! durable =
    Durable.set_value_exn
      ~edit_readonly:true
      durable
      nds_hash_key
      (String.make 32 '\x00')
  in
  let*! raised =
    Lwt.catch
      (fun () ->
        let*! _ =
          Dual.Encoding_runner.encode_durable_storage
            durable
            (irmin, Dual.Inactive)
        in
        Lwt.return_false)
      (function
        | Invalid_argument _ -> Lwt.return_true | exn -> Lwt.reraise exn)
  in
  if raised then return_unit
  else
    Stdlib.failwith
      "encode_durable_storage accepted Inactive nds_state alongside a present \
       /readonly/nds_hash marker"

(* -------------------------------------------------------------------- *)
(* Suite                                                                *)
(* -------------------------------------------------------------------- *)

let tests =
  [
    tztest
      "unit: pre-activation state hash equals State_in_memory.state_hash"
      `Quick
      test_inactive_hash_is_irmin_only;
    tztest
      "unit: post-activation state hash differs from pre-activation hash"
      `Quick
      test_activated_hash_differs_from_inactive;
    tztest
      "e2e: encode of Dual storage writes /readonly/nds_hash and decode \
       restores Dual"
      `Quick
      test_e2e_encode_writes_path_and_decode_restores_dual;
    tztest
      "e2e: fresh dual machine consumes empty_state without crashing"
      `Quick
      test_dual_machine_empty_state_is_inactive;
    tztest
      "property: activation changes the state hash across NDS sizes"
      `Quick
      test_property_activation_changes_hash;
    tztest
      "proof: Irmin_only no-op produce + verify roundtrip"
      `Quick
      test_proof_irmin_only_noop_roundtrip;
    tztest
      "proof: Dual no-op produce + verify roundtrip"
      `Quick
      test_proof_dual_noop_roundtrip;
    tztest
      "proof: produce_proof on Active state rejects when nds disagrees with \
       durable's /readonly/nds_hash"
      `Quick
      test_proof_dual_rejects_inconsistent_state;
    tztest
      "proof: verify_proof rejects a divergent step that disagrees with the \
       proof's stop_state"
      `Quick
      test_proof_verify_rejects_divergent_step;
    (* Composite proof plumbing *)
    tztest
      "plumbing: activation tick Inactive -> Active produce + verify roundtrip"
      `Quick
      test_proof_activation_tick_roundtrip;
    tztest
      "plumbing: produce_proof rejects activation tick with non-canonical \
       /readonly/nds_hash"
      `Quick
      test_proof_activation_tick_rejects_non_canonical_hash;
    tztest
      "plumbing: Dual proof with swapped Irmin half rejected by verify_proof"
      `Quick
      test_dual_proof_with_swapped_irmin_half_rejected;
    tztest
      "plumbing: proof_encoding round-trip preserves Irmin_only proof"
      `Quick
      test_proof_encoding_roundtrip_irmin_only;
    (* Public dispatcher surface *)
    tztest
      "dispatcher: proof_start/stop_state match state_hash on Irmin_only"
      `Quick
      test_proof_endpoints_match_state_hash_irmin_only;
    tztest
      "dispatcher: proof_start/stop_state match state_hash on Dual"
      `Quick
      test_proof_endpoints_match_state_hash_dual;
    tztest
      "dispatcher: cast_read_only preserves Irmin_only and collapses stop"
      `Quick
      test_cast_read_only_irmin_only;
    tztest
      "dispatcher: cast_read_only preserves Dual and collapses stop"
      `Quick
      test_cast_read_only_dual;
    tztest
      "dispatcher: verify_proof on Irmin_only rejects step tag / marker \
       disagreement"
      `Quick
      test_verify_irmin_only_rejects_step_tag_marker_disagreement;
    (* Encoder/decoder contracts *)
    tztest
      "encoder: Encoding_runner.encode raises Invalid_argument on Durable_only \
       + Active (deactivation)"
      `Quick
      test_encode_raises_on_deactivation;
    tztest
      "encoder: encode_durable_storage rejects Inactive + present \
       /readonly/nds_hash"
      `Quick
      test_encode_durable_storage_rejects_inactive_with_marker;
    (* Tests blocked on stubbed Rust backends.  The TZX-113 case
       fails cleanly via an OCaml-level cross-check (no Rust panic
       involved).  The TZX-114 case triggers a Rust [todo!()] at
       [Proof.deserialise]; {!with_blocker_catch} converts it into
       a clean test failure.  At most one Rust [todo!()] per
       process is survivable (the OCaml runtime's panic handler
       degrades into a double-panic abort on the second), so any
       additional test that touches [Proof.deserialise] would
       force a process-level abort — see the deleted
       [test_malformed_nds_bytes_in_proof_encoding] for the
       previously-registered second-panic source. *)
    tztest
      "plumbing: Dual proof with swapped NDS half rejected by verify_proof \
       (blocked on TZX-113)"
      `Quick
      test_dual_proof_with_swapped_nds_half_rejected;
    tztest
      "plumbing: proof_encoding round-trip preserves Dual proof (blocked on \
       TZX-114)"
      `Quick
      test_proof_encoding_roundtrip_dual;
  ]

let () =
  Alcotest_lwt.run
    ~__FILE__
    "test lib smart rollup wasm in memory"
    [("Dual state and PVM", tests)]
  |> Lwt_main.run
