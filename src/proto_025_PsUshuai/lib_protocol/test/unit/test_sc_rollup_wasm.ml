(*****************************************************************************)
(*                                                                           *)
(* Open Source License                                                       *)
(* Copyright (c) 2022 Nomadic Labs <contact@nomadic-labs.com>                *)
(* Copyright (c) 2022 Trili Tech, <contact@trili.tech>                       *)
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

(** Testing
    -------
    Component:    Rollup layer 1 logic
    Invocation:   dune exec src/proto_025_PsUshuai/lib_protocol/test/unit/main.exe \
                  -- --file test_sc_rollup_wasm.ml
    Subject:      Unit test for the Wasm PVM
*)

open Protocol
open Tezos_micheline.Micheline
open Michelson_v1_primitives
open Tezos_webassembly_interpreter
module Context = Tezos_context_memory.Context_binary
open Wasm_utils

module Proof_encoding =
  Tezos_context_merkle_proof_encoding.Merkle_proof_encoding

module Wasm_context = struct
  module Tree = struct
    include Context.Tree

    type tree = Context.tree

    type t = Context.t

    type key = string list

    type value = bytes
  end

  type tree = Context.tree

  type proof = Context.Proof.tree Context.Proof.t

  let verify_proof p f =
    Lwt.map Result.to_option (Context.verify_tree_proof p f)

  let produce_proof context tree step =
    let open Lwt_syntax in
    let* context = Context.add_tree context [] tree in
    let* (_hash : Context_hash.t) =
      Context.commit ~time:Time.Protocol.epoch context
    in
    let index = Context.index context in
    match Context.Tree.kinded_key tree with
    | Some k ->
        let* p = Context.produce_tree_proof index k step in
        return_some p
    | None -> return_none

  let kinded_hash_to_state_hash = function
    | `Value hash | `Node hash ->
        Sc_rollup_repr.State_hash.context_hash_to_state_hash hash

  let proof_before proof = kinded_hash_to_state_hash proof.Context.Proof.before

  let proof_after proof = kinded_hash_to_state_hash proof.Context.Proof.after

  let cast_read_only proof = Context.Proof.{proof with after = proof.before}

  let proof_encoding = Proof_encoding.V2.Tree2.tree_proof_encoding
end

module Full_Wasm = Sc_rollup_wasm.V2_0_0.Make_pvm (struct
  include
    (val Tezos_smart_rollup_wasm_in_memory.wasm_pvm_machine
           ~config:Tezos_scoru_wasm.Wasm_pvm_config.empty)

  let compute_step =
    compute_step ~wasm_entrypoint:Tezos_scoru_wasm.Constants.wasm_entrypoint
end)

let test_metadata_size () =
  let address = Sc_rollup_repr.Address.of_bytes_exn (Bytes.make 20 '\000') in
  let metadata =
    Sc_rollup_metadata_repr.{address; origination_level = Raw_level_repr.root}
  in
  let bytes =
    Data_encoding.Binary.to_bytes_exn Sc_rollup_metadata_repr.encoding metadata
  in
  assert (
    Bytes.length bytes
    = Tezos_scoru_wasm.Host_funcs.Internal_for_tests.metadata_size) ;
  Lwt_result_syntax.return_unit

let test_l1_input_kind () =
  let open Lwt_result_wrap_syntax in
  let open Sc_rollup_inbox_message_repr in
  let open Tezos_scoru_wasm in
  let check_msg msg expected =
    let*?@ msg = serialize msg in
    let msg = unsafe_to_string msg |> Pvm_input_kind.from_raw_input in
    assert (msg = expected) ;
    return_unit
  in
  let* () = check_msg (Internal Start_of_level) (Internal Start_of_level) in
  let* () = check_msg (Internal End_of_level) (Internal End_of_level) in
  let* () = check_msg (External "payload") External in

  return_unit

let make_transaction value text contract =
  let entrypoint = Entrypoint_repr.default in
  let destination : Contract_hash.t =
    Contract_hash.of_bytes_exn @@ Bytes.of_string contract
  in
  let unparsed_parameters =
    strip_locations
    @@ Prim
         ( 0,
           I_TICKET,
           [Prim (0, I_PAIR, [Int (0, Z.of_int32 value); String (1, text)], [])],
           [] )
  in
  Sc_rollup_outbox_message_repr.{unparsed_parameters; entrypoint; destination}

let make_transactions () =
  let l =
    QCheck2.Gen.(
      generate1
      @@ list_size
           (return 3)
           (triple (string_size @@ return 20) int32 (small_string ~gen:char)))
  in
  List.map (fun (contract, i, s) -> make_transaction i s contract) l

(* This is simple "echo kernel" it spits out the first four inputs (SOL,
   Info_per_level, input, EOL) it receives. It uses the [write_output] host
   function and so it is used to test this function. *)
let test_output () =
  let open Lwt_result_wrap_syntax in
  let level_offset = 20 in
  let dst = 60 in
  let max_bytes = 3600 in
  let dst_without_header = dst + 2 in
  let modul =
    Format.sprintf
      {|
        (module
          (type $t0 (func (param i32 i32) (result i32)))
          (type $t3 (func (param i32 i32 i32) (result i32)))
          (import "smart_rollup_core" "read_input" (func $read_input (type $t3)))
          (import "smart_rollup_core" "write_output" (func $write_output (type $t0)))
          (memory 1)
          (export "memory" (memory 0))
          (func (export "kernel_run")
            (local $size i32)
            (local.set $size (call $read_input
                                   (i32.const %d)
                                   (i32.const %d)
                                   (i32.const %d)))
            (call $write_output (i32.const %d)
                                (i32.sub (local.get $size) (i32.const 2)))
            (local.set $size (call $read_input
                                   (i32.const %d)
                                   (i32.const %d)
                                   (i32.const %d)))
            (call $write_output (i32.const %d)
                                (i32.sub (local.get $size) (i32.const 2)))
            (local.set $size (call $read_input
                                   (i32.const %d)
                                   (i32.const %d)
                                   (i32.const %d)))
            (call $write_output (i32.const %d)
                                (i32.sub (local.get $size) (i32.const 2)))
            (local.set $size (call $read_input
                                   (i32.const %d)
                                   (i32.const %d)
                                   (i32.const %d)))
            (call $write_output (i32.const %d)
                                (local.get $size))
            drop)
          )

    |}
      level_offset
      dst
      max_bytes
      dst_without_header
      level_offset
      dst
      max_bytes
      dst_without_header
      level_offset
      dst
      max_bytes
      dst_without_header
      level_offset
      dst
      max_bytes
      dst_without_header
  in

  let*! dummy = Context.init "/tmp" in
  let dummy_context = Context.empty dummy in
  let (empty_tree : Wasm.state) = Context.Tree.empty dummy_context in
  let parsed = Parse.string_to_module modul in
  let parsed =
    match parsed.it with Script.Textual m -> m | _ -> assert false
  in
  let*! boot_sector = Encode.encode parsed in
  let*! tree =
    Wasm.initial_state Sc_rollup_wasm.V2_0_0.current_version empty_tree
  in
  let*! tree =
    Wasm.install_boot_sector
      ~ticks_per_snapshot:Sc_rollup_wasm.V2_0_0.ticks_per_snapshot
      ~outbox_validity_period:Sc_rollup_wasm.V2_0_0.outbox_validity_period
      ~outbox_message_limit:Sc_rollup_wasm.V2_0_0.outbox_message_limit
      boot_sector
      tree
  in
  let*! tree =
    Wasm.Internal_for_tests.set_max_nb_ticks (Z.of_int64 50_000_000L) tree
  in
  let transactions = make_transactions () in
  let out =
    Sc_rollup_outbox_message_repr.(Atomic_transaction_batch {transactions})
  in
  let string_input_message =
    Data_encoding.Binary.to_string_exn
      Sc_rollup_outbox_message_repr.encoding
      out
  in
  let*! tree = eval_until_input_requested tree in
  let*! tree = set_full_input_step [string_input_message] 0l tree in
  let*! final_tree = eval_until_input_requested tree in
  let*! output = Wasm.Internal_for_tests.get_output_buffer final_tree in
  let* last_outbox_level =
    match output.Tezos_webassembly_interpreter.Output_buffer.last_level with
    | Some level -> return level
    | None -> failwith "The PVM output buffer does not contain any outbox."
  in
  let*! last_outbox =
    Tezos_webassembly_interpreter.Output_buffer.Internal_for_tests.get_outbox
      output
      last_outbox_level
  in
  let* end_of_level_message_index =
    match
      Output_buffer.Internal_for_tests.get_outbox_last_message_index last_outbox
    with
    | Some index -> return index
    | None -> failwith "The PVM output buffer does not contain any outbox."
  in
  (* The last message in the outbox corresponds to EOL, due to the nature of the
     kernel. As such we must take the one preceding it. *)
  let message_index = Z.pred end_of_level_message_index in

  let*! bytes_output_message =
    Tezos_webassembly_interpreter.Output_buffer.(
      get_message output {outbox_level = last_outbox_level; message_index})
  in
  assert (string_input_message = Bytes.to_string bytes_output_message) ;
  let message =
    Data_encoding.Binary.of_bytes_exn
      Sc_rollup_outbox_message_repr.encoding
      bytes_output_message
  in
  assert (message = out) ;
  let*?@ outbox_level = Raw_level_repr.of_int32 last_outbox_level in
  let output =
    Sc_rollup_PVM_sig.{output_info = {outbox_level; message_index}; message}
  in

  let*! pf = Full_Wasm.produce_output_proof dummy_context final_tree output in

  match pf with
  | Ok proof ->
      let*! valid = Full_Wasm.verify_output_proof proof in
      fail_unless
        (Result.is_ok valid)
        (Exn (Failure "An output proof is not valid."))
  | Error _ -> failwith "Error during proof generation"

let test_reveal_compat_metadata () =
  let open Alpha_context.Sc_rollup in
  let open Tezos_scoru_wasm.Wasm_pvm_state in
  let (Reveal_raw metadata_scoru_wasm) = reveal_metadata in
  let metadata_protocol =
    Data_encoding.Binary.to_string_exn reveal_encoding Reveal_metadata
  in
  Assert.equal_string ~loc:__LOC__ metadata_scoru_wasm metadata_protocol

let test_reveal_compat_raw_data () =
  let open Alpha_context.Sc_rollup in
  let open Tezos_scoru_wasm.Wasm_pvm_state in
  let hash = Wasm_2_0_0PVM.well_known_reveal_hash in
  let hash_string =
    Data_encoding.Binary.to_string_exn Sc_rollup_reveal_hash.encoding hash
  in
  let (Reveal_raw raw_data_scoru_wasm) = reveal_raw_data hash_string in
  let raw_data_protocol =
    Data_encoding.Binary.to_string_exn reveal_encoding (Reveal_raw_data hash)
  in
  Assert.equal_string ~loc:__LOC__ raw_data_scoru_wasm raw_data_protocol

(* When snapshoting a new protocol, to fix this test, the following
   action should be done.

     - In [src/lib_scoru_wasm/constants.ml], add a new variable before
       [proto_alpha_name] using the name of the new protocol, and whose
       value is [Raw_context.version_value].
     - Update [src/lib_scoru_wasm/pvm_input_kind.ml] to add a new case
       to the type [protocol], and update the functions
       [protocol_from_raw] and [Internal_for_tests.proto_to_binary]
       accordingly (by copy/pasting the [U025] case and doing
       the necessary renaming.
     - Update [src/lib_scoru_wasm/wasm_vm.ml], more precisely the
       [version_for_protocol] function, to take into account the new
       protocol. The expected result is the same as for
       [U025]. *)
let test_protocol_names () =
  let open Alpha_context.Sc_rollup.Inbox_message in
  let protocol_migration_message_str =
    Data_encoding.Binary.to_string_exn
      encoding
      (Internal protocol_migration_internal_message)
  in
  let kind =
    Tezos_scoru_wasm.Pvm_input_kind.from_raw_input
      protocol_migration_message_str
  in
  assert (kind = Internal (Protocol_migration U025)) ;
  assert (
    protocol_migration_internal_message
    = Protocol_migration Tezos_scoru_wasm.Constants.proto_u025_name) ;
  Lwt_result_syntax.return_unit

let test_reveal_host_function_can_request_dal_pages () =
  let open Alpha_context in
  let wasm_hex str =
    String.concat
      ""
      (String.fold_right
         (fun c hex ->
           let x, y = Hex.of_char c in
           Format.sprintf "\\%c%c" x y :: hex)
         str
         [])
  in
  let request_dal_module level slot_index page_index payload_addr
      destination_addr max_bytes =
    let payload_value =
      Sc_rollup.Request_dal_page
        {
          slot_id =
            {published_level = Raw_level.of_int32_exn level; index = slot_index};
          page_index;
        }
    in
    let payload =
      Data_encoding.Binary.to_string_exn Sc_rollup.reveal_encoding payload_value
    in
    let kernel =
      Format.sprintf
        {|
      (module
        (import "smart_rollup_core" "reveal"
          (func $reveal (param i32 i32 i32 i32) (result i32)))
        (memory 1)
        (data (i32.const %ld) "%s")
        (export "mem" (memory 0))
        (func (export "kernel_run")
          (call $reveal (i32.const %ld) (i32.const %ld) (i32.const %ld) (i32.const %ld))))
    |}
        payload_addr
        (wasm_hex payload)
        payload_addr
        (String.length payload |> Int32.of_int)
        destination_addr
        max_bytes
    in
    (payload_value, kernel)
  in
  let payload_value, kernel =
    request_dal_module 10l Dal.Slot_index.zero 4 100l 200l 4_096l
  in
  let* tree = Wasm_utils.initial_state ~version:V3 kernel in
  let* tree = Wasm_utils.set_empty_inbox_step 0l tree in
  let* tree =
    Wasm_utils.eval_until_input_requested ~reveal_builtins:None tree
  in
  let* info = Wasm_utils.Wasm.get_info tree in
  match info.input_request with
  | Reveal_required (Reveal_raw payload) -> (
      match
        Data_encoding.Binary.of_string Sc_rollup.reveal_encoding payload
      with
      | Ok payload ->
          assert (payload_value = payload) ;
          Lwt_result_syntax.return_unit
      | Error _ -> assert false)
  | _ -> assert false

(* -------------------------------------------------------------------- *)
(* Dual-state (Irmin + NDS) proofs, verified by the protocol            *)
(* -------------------------------------------------------------------- *)

module Dual_lib = Tezos_smart_rollup_wasm_in_memory_dual
module Dual = Dual_lib.Dual_state

(** NDS activated on chain at level 0, so the NDS host functions are
    enabled at every level of these tests. The prover and the verifier both
    use it, as on a chain where the canonical rollup sent the signal. *)
let nds_signals =
  [(Tezos_scoru_wasm.Wasm_pvm_config.nds_host_functions_signal, 0l)]

(** A prover over the machine that the protocol environment verifies with.
    The [Make_pvm] of the protocol wraps it, so its proofs have the shape
    that the protocol reads. The protocol implementation cannot produce
    proofs: its [produce_proof] always returns [None]. *)
module Dual_prover = Sc_rollup_wasm.V2_0_0.Make_pvm (struct
  include
    (val Dual_lib.wasm_pvm_machine
           ~config:(Tezos_scoru_wasm.Wasm_pvm_config.of_signals nds_signals))

  let compute_step =
    compute_step ~wasm_entrypoint:Tezos_scoru_wasm.Constants.wasm_entrypoint
end)

(* Every reveal kind is enabled from the root level. These tests prove
   ordinary computation steps, so the predicate must only be the same on
   both sides of the proof. *)
let is_reveal_enabled =
  let reveal_enabled :
      Constants_parametric_repr.sc_rollup_reveal_activation_level =
    {
      raw_data = {blake2B = Raw_level_repr.root};
      metadata = Raw_level_repr.root;
      dal_page = Raw_level_repr.root;
      dal_parameters = Raw_level_repr.root;
      dal_attested_slots_validity_lag = 241_920;
    }
  in
  Sc_rollup_PVM_sig.is_reveal_enabled_predicate reveal_enabled

let noop_kernel =
  {|
(module
  (memory 1)
  (export "mem" (memory 0))
  (func (export "kernel_run")
    (nop)))
|}

(* Annotated because [Dual.state] and [Dual.mut_state] share their field
   labels, and the mutable one is declared last. *)
let inactive_state tree : Dual.state = {irmin = tree; nds = Inactive}

(** Change an [Inactive] state to [Active], as the activation boundary of
    the VM does. Install a new empty NDS handle, and let the dual encoder
    write its registry hash into the durable storage. *)
let activate_nds tree =
  let open Lwt_syntax in
  let open Tezos_scoru_wasm.Wasm_pvm_state.Internal_state in
  let inactive = inactive_state tree in
  let* storage = Dual.Encoding_runner.decode_storage inactive in
  let nds = Octez_riscv_nds_memory.make_empty_normal_nds () in
  Dual.Encoding_runner.encode_storage
    (Dual {durable = durable_of storage; nds})
    inactive

(** A booted [Active] state, and a context that can prove over it. *)
let activated_state () =
  let open Lwt_syntax in
  let* dummy = Context.init "/tmp" in
  let context = Context.empty dummy in
  let* tree =
    Wasm_utils.initial_state
      ~version:Sc_rollup_wasm.V2_0_0.current_version
      noop_kernel
  in
  let* state = activate_nds tree in
  return (context, state)

module Dual_machine = struct
  include
    (val Dual_lib.wasm_pvm_machine
           ~config:(Tezos_scoru_wasm.Wasm_pvm_config.of_signals nds_signals))

  let compute_step =
    compute_step ~wasm_entrypoint:Tezos_scoru_wasm.Constants.wasm_entrypoint
end

let input_info level message_counter =
  Tezos_scoru_wasm.Wasm_pvm_state.
    {
      inbox_level =
        Option.value_f ~default:(fun () -> assert false)
        @@ Tezos_base.Bounded.Non_negative_int32.of_value level;
      message_counter;
    }

let internal_input kind =
  Tezos_scoru_wasm.Pvm_input_kind.(
    Internal_for_tests.to_binary_input (Internal kind) None)

(** The verifier of the protocol accepts a [Dual] proof from the node-side
    machine, after the serialisation of the refutation game. The proof goes
    from the state before the step to the state after it. *)
let test_dual_proof_verified_by_protocol () =
  let open Lwt_result_wrap_syntax in
  let*! context, state = activated_state () in
  (* The PVM waits for an inbox level, so without one the proven step would
     leave the state unchanged. *)
  let*! state =
    Dual_machine.set_input_step
      (input_info 1l Z.zero)
      (internal_input Start_of_level)
      state
  in
  let*! state =
    Dual_machine.set_input_step
      (input_info 1l Z.one)
      (internal_input End_of_level)
      state
  in
  let*@ proof =
    Dual_prover.produce_proof context ~is_reveal_enabled None state
  in
  (* The pre-state is [Active], so the proof must carry the NDS half. *)
  (match proof with
  | Dual.Dual _ -> ()
  | Dual.Irmin_only _ ->
      Test.fail
        ~__LOC__
        "produce_proof emitted Irmin_only for a step from an NDS-active state; \
         expected Dual") ;
  let*! post_state = Dual_prover.eval state in
  let (module Verifier) =
    Sc_rollup_wasm.V2_0_0.protocol_implementation ~config:nds_signals
  in
  let bytes =
    Data_encoding.Binary.to_bytes_exn Dual_prover.proof_encoding proof
  in
  let proof = Data_encoding.Binary.of_bytes_exn Verifier.proof_encoding bytes in
  let*! pre_hash = Dual_prover.state_hash state in
  let*! post_hash = Dual_prover.state_hash post_state in
  if
    not
      (Sc_rollup_repr.State_hash.equal
         (Verifier.proof_start_state proof)
         pre_hash)
  then Test.fail ~__LOC__ "the proof does not start at the pre-state" ;
  if
    not
      (Sc_rollup_repr.State_hash.equal
         (Verifier.proof_stop_state proof)
         post_hash)
  then Test.fail ~__LOC__ "the proof does not stop at the post-state" ;
  let*@ (_ : Sc_rollup_PVM_sig.input_request) =
    Verifier.verify_proof ~is_reveal_enabled None proof
  in
  return_unit

(** The protocol rejects a [Dual] proof with inconsistent halves, and does
    not raise. The protocol calls [verify_proof] with no exception handler.
    An exception would stop the verification, and the author of the proof
    would not lose the game. *)
let test_crafted_dual_proof_rejected_by_protocol () =
  let open Lwt_result_wrap_syntax in
  let*! context, state = activated_state () in
  let*@ proof =
    Dual_prover.produce_proof context ~is_reveal_enabled None state
  in
  let nds_proof =
    match proof with
    | Dual.Dual {nds_proof; _} -> nds_proof
    | Dual.Irmin_only _ ->
        Test.fail ~__LOC__ "expected a Dual proof to take the NDS half from"
  in
  (* Join that NDS half to the Irmin half of a proof over a state without
     [/pvm/nds_hash]. The replay with the [Active] handle of the proof finds
     that the marker and the handle disagree. *)
  let*! inactive_context, inactive_state =
    let open Lwt_syntax in
    let* dummy = Context.init "/tmp" in
    let context = Context.empty dummy in
    let* tree =
      Wasm_utils.initial_state
        ~version:Sc_rollup_wasm.V2_0_0.current_version
        noop_kernel
    in
    return (context, inactive_state tree)
  in
  let*@ inactive_proof =
    Dual_prover.produce_proof
      inactive_context
      ~is_reveal_enabled
      None
      inactive_state
  in
  let irmin_proof =
    match inactive_proof with
    | Dual.Irmin_only p -> p
    | Dual.Dual _ ->
        Test.fail
          ~__LOC__
          "expected Irmin_only for a step from a pre-activation state"
  in
  let crafted =
    Dual.Internal_for_tests.make_dual_proof ~irmin_proof ~nds_proof
  in
  let (module Verifier) =
    Sc_rollup_wasm.V2_0_0.protocol_implementation ~config:nds_signals
  in
  let*! result =
    Lwt.catch
      (fun () -> Verifier.verify_proof ~is_reveal_enabled None crafted)
      (fun exn ->
        Test.fail
          ~__LOC__
          "verify_proof raised %s on a crafted Dual proof; it must be \
           rejected, not raise"
          (Printexc.to_string exn))
  in
  match result with
  | Error _ -> return_unit
  | Ok (_ : Sc_rollup_PVM_sig.input_request) ->
      Test.fail ~__LOC__ "the protocol accepted a crafted Dual proof"

(** A booted tree with no NDS, and a context that can prove over it. *)
let booted_state () =
  let open Lwt_syntax in
  let* dummy = Context.init "/tmp" in
  let context = Context.empty dummy in
  let* tree =
    Wasm_utils.initial_state
      ~version:Sc_rollup_wasm.V2_0_0.current_version
      noop_kernel
  in
  return (context, tree)

(** Before NDS is activated on chain, the verifier decodes proofs as an Octez
    without the dual-state machine does. An [Irmin_only] proof keeps its
    bytes. A [Dual] proof does not decode, so a refutation or an outbox
    execution that carries one fails at decoding on every Octez version. *)
let test_dual_proof_undecodable_before_activation () =
  let open Lwt_result_wrap_syntax in
  let (module Verifier) =
    Sc_rollup_wasm.V2_0_0.protocol_implementation ~config:[]
  in
  let*! context, tree = booted_state () in
  let*@ irmin_only =
    Dual_prover.produce_proof
      context
      ~is_reveal_enabled
      None
      (inactive_state tree)
  in
  let bytes =
    Data_encoding.Binary.to_bytes_exn Dual_prover.proof_encoding irmin_only
  in
  (match Data_encoding.Binary.of_bytes_opt Verifier.proof_encoding bytes with
  | Some proof ->
      let bytes' =
        Data_encoding.Binary.to_bytes_exn Verifier.proof_encoding proof
      in
      if not (Bytes.equal bytes bytes') then
        Test.fail ~__LOC__ "an Irmin_only proof changed its bytes"
  | None -> Test.fail ~__LOC__ "an Irmin_only proof does not decode") ;
  let*! context, state = activated_state () in
  let*@ dual =
    Dual_prover.produce_proof context ~is_reveal_enabled None state
  in
  let bytes =
    Data_encoding.Binary.to_bytes_exn Dual_prover.proof_encoding dual
  in
  match Data_encoding.Binary.of_bytes_opt Verifier.proof_encoding bytes with
  | None -> return_unit
  | Some _ ->
      Test.fail ~__LOC__ "a Dual proof decodes before NDS is activated on chain"

(** Before NDS is activated on chain, the verifier ignores a [/pvm/nds_hash]
    key in the start state, as an Octez without the dual-state machine does.
    Only the dual encoder writes that key, when the kernel originates the
    NDS, so an honest game has no such state before activation. Two colluding
    stakers can still play one, and every Octez version must then give the
    same verdict. *)
let test_marker_ignored_before_activation () =
  let open Lwt_result_wrap_syntax in
  let*! context, tree = booted_state () in
  let*! tree =
    Dual.Internal_for_tests.write_nds_hash
      tree
      Tezos_smart_rollup_wasm_dual_state.empty_registry_hash
  in
  (* The single-storage prover reads no marker, as an older node does. *)
  let*@ proof = Full_Wasm.produce_proof context ~is_reveal_enabled None tree in
  let bytes =
    Data_encoding.Binary.to_bytes_exn Full_Wasm.proof_encoding proof
  in
  let (module Verifier) =
    Sc_rollup_wasm.V2_0_0.protocol_implementation ~config:[]
  in
  let proof = Data_encoding.Binary.of_bytes_exn Verifier.proof_encoding bytes in
  let*@ (_ : Sc_rollup_PVM_sig.input_request) =
    Verifier.verify_proof ~is_reveal_enabled None proof
  in
  return_unit

(** [true] on the last [Padding] tick of a [kernel_run]. The next tick is the
    reboot boundary, where the NDS starts if the kernel asked for it. *)
let is_reboot_boundary
    (state : Tezos_scoru_wasm.Wasm_pvm_state.Internal_state.pvm_state) =
  match state.tick_state with
  | Padding ->
      Z.(
        leq
          (state.max_nb_ticks - one
          - (state.current_tick - state.last_top_level_call))
          zero)
  | _ -> false

(** The protocol verifies the tick where the kernel originates the NDS. The
    kernel writes the sentinel during a [kernel_run], and the NDS starts at
    the reboot boundary after it. The proof of that tick is [Irmin_only], and
    its post-state is [Active]. *)
let test_activation_tick_verified_by_protocol () =
  let open Lwt_result_wrap_syntax in
  let open Tezos_scoru_wasm.Wasm_pvm_state.Internal_state in
  let*! context, tree = booted_state () in
  let inactive = inactive_state tree in
  (* Write the sentinel as a kernel does. *)
  let*! storage = Dual.Encoding_runner.decode_storage inactive in
  let*! durable =
    Tezos_scoru_wasm.Durable.write_value_exn
      (durable_of storage)
      Tezos_scoru_wasm.Constants.activate_nds_flag_key
      0L
      ""
  in
  let*! state =
    Dual.Encoding_runner.encode_storage
      (update_durable storage durable)
      inactive
  in
  let rec boot (state : Dual.state) budget =
    let open Lwt_syntax in
    if budget <= 0 then Stdlib.failwith "boot exceeded its budget"
    else
      let* info = Dual_machine.get_info state in
      match info.input_request with
      | Tezos_scoru_wasm.Wasm_pvm_state.No_input_required ->
          let* state = Dual_machine.compute_step state in
          boot state (budget - 1)
      | _ -> return state
  in
  let*! state = boot state 100_000 in
  let*! state =
    Dual_machine.set_input_step
      (input_info 1l Z.zero)
      (internal_input Start_of_level)
      state
  in
  let*! state =
    Dual_machine.set_input_step
      (input_info 1l Z.one)
      (internal_input End_of_level)
      state
  in
  let*! (pre_state : Dual.state), _ =
    Dual_machine.Internal_for_tests.compute_step_many_until
      ~wasm_entrypoint:Tezos_scoru_wasm.Constants.wasm_entrypoint
      ~max_steps:Int64.max_int
      (fun state -> Lwt.return (not (is_reboot_boundary state)))
      state
  in
  (match pre_state.nds with
  | Inactive -> ()
  | Active _ | In_step _ ->
      Test.fail ~__LOC__ "the NDS started before the reboot boundary") ;
  let*@ proof =
    Dual_prover.produce_proof context ~is_reveal_enabled None pre_state
  in
  (match proof with
  | Dual.Irmin_only _ -> ()
  | Dual.Dual _ ->
      Test.fail ~__LOC__ "the activation tick must have an Irmin_only proof") ;
  let*! (post_state : Dual.state) = Dual_prover.eval pre_state in
  (match post_state.nds with
  | Active _ -> ()
  | Inactive | In_step _ ->
      Test.fail ~__LOC__ "the reboot boundary did not start the NDS") ;
  let (module Verifier) =
    Sc_rollup_wasm.V2_0_0.protocol_implementation ~config:nds_signals
  in
  let bytes =
    Data_encoding.Binary.to_bytes_exn Dual_prover.proof_encoding proof
  in
  let proof = Data_encoding.Binary.of_bytes_exn Verifier.proof_encoding bytes in
  let*! pre_hash = Dual_prover.state_hash pre_state in
  let*! post_hash = Dual_prover.state_hash post_state in
  if
    not
      (Sc_rollup_repr.State_hash.equal
         (Verifier.proof_start_state proof)
         pre_hash)
  then Test.fail ~__LOC__ "the proof does not start at the pre-state" ;
  if
    not
      (Sc_rollup_repr.State_hash.equal
         (Verifier.proof_stop_state proof)
         post_hash)
  then Test.fail ~__LOC__ "the proof does not stop at the post-state" ;
  let*@ (_ : Sc_rollup_PVM_sig.input_request) =
    Verifier.verify_proof ~is_reveal_enabled None proof
  in
  return_unit

(* TODO: https://linear.app/tezos/issue/L2-1988
   This test measures the proof of a noop step from a new, empty NDS
   registry: the smallest NDS half. A real tick that uses the NDS, with a
   deep registry and Merkle paths for each database that it touches,
   produces a larger proof. The worst-case bound against the limit is not
   argued yet. *)

(** A [Dual] proof fits the size budget of a refutation operation. The NDS
    half and the two length prefixes add weight to an encoding, and the size
    of this encoding keeps a rollup refutable. *)
let test_dual_proof_size_within_limit () =
  let open Lwt_result_wrap_syntax in
  let*! context, state = activated_state () in
  let*@ proof =
    Dual_prover.produce_proof context ~is_reveal_enabled None state
  in
  let size = Data_encoding.Binary.length Dual_prover.proof_encoding proof in
  let limit = Constants_repr.sc_max_wrapped_proof_binary_size in
  Log.info
    "Dual proof of a compute step: %d bytes, limit %d (%d spare)"
    size
    limit
    (limit - size) ;
  if size > limit then
    Test.fail
      ~__LOC__
      "a Dual proof encodes to %d bytes, over the %d-byte limit on wrapped \
       proofs"
      size
      limit ;
  return_unit

let tests =
  [
    Tztest.tztest "size of a rollup metadata" `Quick test_metadata_size;
    Tztest.tztest "l1 input kind" `Quick test_l1_input_kind;
    Tztest.tztest "output proofs" `Quick test_output;
    Tztest.tztest
      "lib_scoru_wasm reveal encoding compatibility: Reveal_metadata"
      `Quick
      test_reveal_compat_metadata;
    Tztest.tztest
      "lib_scoru_wasm reveal encoding compatibility: Reveal_raw_data"
      `Quick
      test_reveal_compat_raw_data;
    Tztest.tztest "protocol names consistency" `Quick test_protocol_names;
    Tztest.tztest
      "reveal host function can request DAL pages"
      `Quick
      test_reveal_host_function_can_request_dal_pages;
    Tztest.tztest
      "dual proof produced by the node machine verifies on-chain"
      `Quick
      test_dual_proof_verified_by_protocol;
    Tztest.tztest
      "crafted dual proof is rejected, not raised"
      `Quick
      test_crafted_dual_proof_rejected_by_protocol;
    Tztest.tztest
      "a Dual proof does not decode before NDS is activated on chain"
      `Quick
      test_dual_proof_undecodable_before_activation;
    Tztest.tztest
      "a marker in the start state is ignored before NDS is activated on chain"
      `Quick
      test_marker_ignored_before_activation;
    Tztest.tztest
      "the activation tick verifies on-chain"
      `Quick
      test_activation_tick_verified_by_protocol;
    Tztest.tztest
      "dual proof fits the wrapped-proof size limit"
      `Quick
      test_dual_proof_size_within_limit;
  ]

let () =
  Alcotest_lwt.run ~__FILE__ Protocol.name [("sc rollup wasm", tests)]
  |> Lwt_main.run
