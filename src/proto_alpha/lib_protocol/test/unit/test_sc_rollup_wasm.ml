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
    Invocation:   dune exec src/proto_alpha/lib_protocol/test/unit/main.exe \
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
       accordingly (by copy/pasting the [Proto_alpha] case and doing
       the necessary renaming.
     - Update [src/lib_scoru_wasm/wasm_vm.ml], more precisely the
       [version_for_protocol] function, to take into account the new
       protocol. The expected result is the same as for
       [Proto_alpha]. *)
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
  assert (kind = Internal (Protocol_migration Proto_alpha)) ;
  assert (
    protocol_migration_internal_message
    = Protocol_migration Tezos_scoru_wasm.Constants.proto_alpha_name) ;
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

(* -------------------------------------------------------------------- *)
(* A proof that blinds the subtree the kernel reads                     *)
(* -------------------------------------------------------------------- *)

module Nds = Octez_riscv_nds_common.Nds
module Memory_nds = Octez_riscv_nds_memory

(** A kernel whose [kernel_run] performs one NDS read. *)
let nds_reading_kernel =
  {|
(module
 (import "smart_rollup_core" "nds_store_read"
         (func $nds_store_read (param i64 i32 i32 i64 i32 i32) (result i32)))
 (data (i32.const 300) "/k0")
 (memory 1)
 (export "mem" (memory 0))
 (func (export "kernel_run")
   (drop (call $nds_store_read (i64.const 0) (i32.const 300) (i32.const 3)
                               (i64.const 0) (i32.const 600)
                               (i32.const 2)))))
|}

(** A registry with one database, which holds the key that the kernel reads
    and a sibling key. Both keys are necessary. An empty registry answers
    [Nds_database_out_of_bounds] from the index check alone. For a missing
    key, the root in the proof proves its absence, so the read gives an
    honest "not found". *)
let populated_registry () =
  let r = Memory_nds.Normal.Registry.create () in
  (match Memory_nds.Normal.Registry.resize r 1L with
  | Ok () -> ()
  | Error _ -> Stdlib.failwith "registry resize failed") ;
  let set k v =
    match
      Memory_nds.Normal.Database.set
        r
        ~db_index:0L
        ~key:(Bytes.of_string k)
        ~value:(Bytes.of_string v)
    with
    | Ok () -> ()
    | Error _ -> Stdlib.failwith ("database set failed for " ^ k)
  in
  set "/k0" "v0" ;
  set "/k1" "v1" ;
  r

(** An NDS proof over [registry] that records the path of the sibling key
    and blinds the subtree of [/k0]. *)
let blinded_nds_proof registry =
  let session = Memory_nds.Prove.start_proof registry in
  (match
     Memory_nds.Prove.Database.read
       session
       ~db_index:0L
       ~key:(Bytes.of_string "/k1")
       ~offset:0L
       ~len:2L
   with
  | Ok _ -> ()
  | Error _ -> Stdlib.failwith "prove-mode read of the sibling failed") ;
  Memory_nds.Prove.produce_proof session

let verify_session_of nds_proof =
  Nds.wrap
    Memory_nds.Verify_tag
    (module Memory_nds.Verify)
    (Memory_nds.Verify.start_verify nds_proof)

(** The start state of the crafted proof below: the NDS is [Active] over
    {!populated_registry}, the kernel is booted, and level 1 is open. NDS is
    activated on chain at level 0, so the NDS host functions are enabled at
    level 1 and the kernel reaches its NDS call. Returns the state whose next
    tick is the read. *)
let state_before_uncovered_read () =
  let open Lwt_syntax in
  let registry = populated_registry () in
  let nds =
    Nds.wrap Memory_nds.Normal_tag (module Memory_nds.Normal) registry
  in
  let* dummy = Context.init "/tmp" in
  let context = Context.empty dummy in
  let* tree =
    Wasm_utils.initial_state
      ~version:Sc_rollup_wasm.V2_0_0.current_version
      nds_reading_kernel
  in
  let inactive = inactive_state tree in
  let* storage = Dual.Encoding_runner.decode_storage inactive in
  let open Tezos_scoru_wasm.Wasm_pvm_state.Internal_state in
  (* The encoder writes [/pvm/nds_hash] for this registry, so a proof over
     this registry has the start hash of the marker. *)
  let* activated =
    Dual.Encoding_runner.encode_storage
      (Dual {durable = durable_of storage; nds})
      inactive
  in
  let verify = verify_session_of (blinded_nds_proof registry) in
  Dual.Internal_for_tests.with_step_handle verify @@ fun nds ->
  let rec boot (state : Dual.state) budget =
    if budget <= 0 then Stdlib.failwith "boot exceeded its budget"
    else
      let* info = Dual_machine.get_info state in
      match info.input_request with
      | Tezos_scoru_wasm.Wasm_pvm_state.No_input_required ->
          let* state = Dual_machine.compute_step state in
          boot state (budget - 1)
      | _ -> return state
  in
  let* state = boot {irmin = activated.irmin; nds} 100_000 in
  let* state =
    Dual_machine.set_input_step
      (input_info 1l Z.zero)
      (internal_input Start_of_level)
      state
  in
  let* state =
    Dual_machine.set_input_step
      (input_info 1l Z.one)
      (internal_input End_of_level)
      state
  in
  (* Step until the tick that performs the read, and return the state just
     before it. With the [Verification_failed] arm of [next_tick_state], that
     tick raises. Without the arm, the tick gives [Stuck]. The loop stops on
     both, so a run that regenerates the proof and a run that checks it use
     the same start state. *)
  let rec find (state : Dual.state) budget =
    if budget <= 0 then Stdlib.failwith "the kernel never reached its NDS read"
    else
      let* next =
        Lwt.catch
          (fun () ->
            let* next = Dual_machine.compute_step state in
            let* tick = Dual_machine.Internal_for_tests.get_tick_state next in
            match tick with
            | Tezos_scoru_wasm.Wasm_pvm_state.Internal_state.Stuck _ ->
                return None
            | _ -> return (Some next))
          (function
            | Octez_riscv_nds_common.Nds_errors.Verification_failed _ ->
                return None
            | exn -> Lwt.reraise exn)
      in
      match next with
      | Some next -> find next (budget - 1)
      | None -> return (context, state)
  in
  find state 200_000

(** A [Dual] proof. Its Irmin half attests to the [Stuck] state of the tick
    without the [Verification_failed] arm of [next_tick_state]. Its NDS half
    blinds the subtree that the kernel reads.

    The proof is recorded because the current prover cannot produce it. The
    Irmin half claims a post-state that occurs only when the replay turns
    [Nds_errors.Verification_failed] into a [Stuck]. To regenerate it, remove
    the [Verification_failed] arm from [next_tick_state] in
    [src/lib_scoru_wasm/wasm_vm.ml]. Then take
    {!state_before_uncovered_read}: its [find] loop stops on the [Stuck]
    tick, not on the exception. Then print
    [Data_encoding.Binary.to_string_exn Dual.proof_encoding] of
    [Dual.Internal_for_tests.make_dual_proof], applied to
    [Dual_lib.Irmin.produce_proof] over that tick and to
    {!blinded_nds_proof}. *)
let forged_stuck_proof_hex =
  "04000010a30300020e83b939b2c8687ad5abbc1323a746bebbe12f3a4e561c141232ae1fb4deeacc4b5f50dff58e21fc03974cf5c4cf063edf64788f102478431e7bfb2a45ca2fb30005820764757261626c6582066b65726e656cd0f4490aafd624361e74ee81c9b130317141b5df9d1237513850bf99c20b25438e08726561646f6e6c7982066b65726e656cd07a4e68e90ca9e3690229eebe4cb0f31f4d57bdf2dfe81c40bdfad18439e37ad10c7761736d5f76657273696f6e8101408208636f6e74656e7473810130c10200322e302e302d7236000000000000000000000000000000000000000000000000000000000000000000000000000000000000000000000000000000000000000000000000000000000000000000000000000000000000000000000000000000000000000000000000000000000000000000000000000000000000000000000000000000000000000000000000000000000000000000000000000000000000000000000000000000000000000000000000000000000000000000000000000000000000000000000000000000000000000000000000000000000000000000000000000000000000000000000000000000000000000000000000000000000000000000000000000000000000000000000000000000000000000000000000000000000000000000000000000000000000000000000000000000000000000000000000000000000000000000000000000000000000000000000000000000000000000000000000000000000000000000000000000000000000000000000000000000000000000000000000000000000000000000000000000000000000000000000000000000000000000000000000000000000000000000000000000000000000000000000000000000000000000000000000000000000000000000000000000000000000000000000000000000000000000000000000000000000000000000000000066c656e677468c008000000000000000803746167c00800000004536f6d650003810370766d00060005000482086e64735f68617368c02047729bb43eaf15b64b00eae46ad84078aad70721ce1694ab121b5e31dcd6cd23166f7574626f785f76616c69646974795f706572696f64c0040000000a82136c6173745f746f705f6c6576656c5f63616c6cc003a08d06196d6178696d756d5f7265626f6f74735f7065725f696e707574c002e80781146f7574626f785f6d6573736167655f6c696d6974c002a401810c6d61785f6e625f7469636b73c003a08d06820576616c7565810370766d8107627566666572738205696e7075740003810468656164c001008208636f6e74656e7473d02dd0715a433c71aae272ef1c766c1c4cedcb825944971f906d4698755a9e7f0e066c656e677468c00102066f75747075740004820132810a6c6173745f6c6576656cc004000000010133810f76616c69646974795f706572696f64c0040000000a82013181086f7574626f786573d0c7fce6d493fff4dde9dca5415d11b4cdce6ca6a4c6a4bf5ba01bda2b2983db540134810d6d6573736167655f6c696d6974c002a401047761736d00058205696e707574c005000000010103746167c008000000046576616c0003e00003820e7265626f6f745f636f756e746572c002e8070576616c75658206636f6e6669678210737461636b5f73697a655f6c696d6974c0040000ea6009737465705f6b6f6e748203746167c00b00000007534b5f4e6578740576616c7565000382037273740003810468656164c004ffffffff8208636f6e74656e7473d0c98c61cff653bd954d07b6035f66b2bb1f9a1b2690a5dc1ce839edc3d7359438066c656e677468c0040000000103746f70000382056172697479c004000000000a6c6162656c5f6b6f6e748203746167c00f0000000b4c6162656c5f737461636b0576616c75658203727374820468656164c00400000000066c656e677468c0040000000003746f70000481056172697479c004000000000003820b6c6162656c5f627265616b8103746167c008000000044e6f6e650676616c7565730003810468656164c004fffffffa8208636f6e74656e747300060003e0000382022d358203746167c00b000000074e756d547970650576616c7565c0050000000258022d368203746167c00b000000074e756d547970650576616c7565c005000000000281022d318203746167c00b000000074e756d547970650576616c7565c009010000000000000000000381022d348203746167c00b000000074e756d547970650576616c7565c00901000000000000000082022d328203746167c00b000000074e756d547970650576616c7565c005000000012c022d338203746167c00b000000074e756d547970650576616c7565c0050000000003066c656e677468c00400000006810c696e737472756374696f6e730003810468656164c004ffffffff8208636f6e74656e7473d06e104c2a5a9ba1a1dd3b3e9c3294f3851baa11b4d9401ff31472b62dcdbc090e066c656e677468c0040000000281056672616d6582066c6f63616c73820468656164c00400000000066c656e677468c00400000000066d6f64756c65c008000000046d61696e81046b6f6e748203746167c0120000000e4c535f43726166745f6672616d650576616c7565820b696e766f6b655f6b6f6e748203746167c00d00000009496e765f73746172740576616c75650003e00003820466756e638203746167c00800000004486f73740576616c7565820131820131810b747970655f706172616d730003810468656164c004000000008208636f6e74656e7473d0456bf17047515c49ca432033df4bfb8e8e8cd6ea9cfaebb7a8b5bffab2d8b4ea066c656e677468c004000000060132810b747970655f726573756c740003810468656164c004000000008208636f6e74656e7473d07eb43e7a9d9878c241c03d6363ea9efa12dd2bce1a2e76fb46d6119c39b23c95066c656e677468c00400000001013281046e616d65c0120000000e6e64735f73746f72655f726561640676616c7565730003810468656164c004fffffffa8208636f6e74656e747300060003e0000382022d358203746167c00b000000074e756d547970650576616c7565c0050000000258022d368203746167c00b000000074e756d547970650576616c7565c005000000000281022d318203746167c00b000000074e756d547970650576616c7565c009010000000000000000000381022d348203746167c00b000000074e756d547970650576616c7565c00901000000000000000082022d328203746167c00b000000074e756d547970650576616c7565c005000000012c022d338203746167c00b000000074e756d547970650576616c7565c0050000000003066c656e677468c00400000006810c696e737472756374696f6e730003810468656164c004000000008208636f6e74656e7473d0eaba2150e7486462bf2bf78690aca04814726368525c6d2077395c75e381c744066c656e677468c004000000010a6c6162656c5f6b6f6e748203746167c00f0000000b4c6162656c5f737461636b0576616c75658203727374820468656164c00400000000066c656e677468c0040000000003746f70000481056172697479c004000000000003820b6c6162656c5f627265616b8103746167c008000000044e6f6e650676616c7565730003810468656164c004fffffffa8208636f6e74656e747300060003e0000382022d358203746167c00b000000074e756d547970650576616c7565c0050000000258022d368203746167c00b000000074e756d547970650576616c7565c005000000000281022d318203746167c00b000000074e756d547970650576616c7565c009010000000000000000000381022d348203746167c00b000000074e756d547970650576616c7565c00901000000000000000082022d328203746167c00b000000074e756d547970650576616c7565c005000000012c022d338203746167c00b000000074e756d547970650576616c7565c0050000000003066c656e677468c00400000006810c696e737472756374696f6e730003810468656164c004ffffffff8208636f6e74656e7473d06e104c2a5a9ba1a1dd3b3e9c3294f3851baa11b4d9401ff31472b62dcdbc090e066c656e677468c00400000002076d6f64756c657381046d61696e00090005820132810966756e6374696f6e730003810468656164c004000000008208636f6e74656e7473d0ab06228ac34357076f277159a65aeb2b882b7cd85fdafba2888c999ffbcec630066c656e677468c0040000000201378108656c656d656e7473820468656164c00400000000066c656e677468c00400000000000381013381067461626c6573820468656164c00400000000066c656e677468c004000000008201358107676c6f62616c73820468656164c00400000000066c656e677468c004000000000136d0c14b2bd66fd3a72d0056c295b77108e01f0575180e711d781f539ad4fc70da0e0004820131810574797065730003810468656164c004000000008208636f6e74656e7473d0c63612cf34010ab04df77363ab77de6e61a96ab4b5a3a9d6365b0dc886b6f1bb066c656e677468c004000000020139820131810b626c6f636b2d7461626c650003810468656164c004000000008208636f6e74656e7473d0fd47430f2d563b4eb23e885ef95fa85a42eacb79429cc7517d034d17d858dabd066c656e677468c004000000030132810b64617461732d7461626c650003810468656164c004000000008208636f6e74656e7473d00102fd9b7e3f22e1e54f49a424e7d15f92313d3ff3142de789e18f42f5aaf974066c656e677468c0040000000282013481086d656d6f726965730003810468656164c004000000008208636f6e74656e747381013082013181036d696ec00400000001013381066368756e6b738208636f6e74656e7473810130c102000000000000000000000000000000000000000000000000000000000000000000000000000000000000000000000000000000000000000000000000000000000000000000000000000000000000000000000000000000000000000000000000000000000000000000000000000000000000000000000000000000000000000000000000000000000000000000000000000000000000000000000000000000000000000000000000000000000000000000000000000000000000000000000000000000000000000000000000000000000000000000000000000000000000000000000000000000000000000000000000000000000000000000000000000000000000000000000000000000000000000000000000000000000000000000000000000000000000000000000000002f6b300000000000000000000000000000000000000000000000000000000000000000000000000000000000000000000000000000000000000000000000000000000000000000000000000000000000000000000000000000000000000000000000000000000000000000000000000000000000000000000000000000000000000000000000000000000000000000000000000000000000000000000000000000000000000000000000000000000000000000000000000000000000000000000000000000000000000000000000000000000000066c656e677468c0080000000000010000066c656e677468c004000000010138810564617461730003810468656164c004000000008208636f6e74656e7473d04e07d3687bf730f66b4948eaf0604655b4bc1ee650901e7b9852a6bb8ca95cc8066c656e677468c00400000001810c63757272656e745f7469636bc003c69006000000eb000000e747729bb43eaf15b64b00eae46ad84078aad70721ce1694ab121b5e31dcd6cd23000301000000000000000003010003010000000000000003032f6b3002e299bc910cba78591763d97c414cc972ff19530a09fe85b8e71230b2586f3478022bf4d007e0cefcaf167e4641bb0f343b402775122dbff17b11514e9cbd21eefa0003010003000000000000000003032f6b31000302000000000000000302000000000000007631022bf4d007e0cefcaf167e4641bb0f343b402775122dbff17b11514e9cbd21eefa022bf4d007e0cefcaf167e4641bb0f343b402775122dbff17b11514e9cbd21eefa"

(** The protocol must reject a proof that blinds the subtree the kernel
    reads.

    If the protocol accepts it, a refutation opponent can prove an arbitrary
    [Stuck]. The NDS read of the replay diverges. If the replay commits this
    divergence as a [Stuck], it matches the post-state of the Irmin half,
    and the whole proof verifies. With the [Verification_failed] arm, the
    divergence escapes the tick as an exception, and the protocol rejects
    the proof.

    The start-state check makes this test meaningful. A rejection alone
    proves nothing, because the protocol also rejects a stale fixture. Thus
    the test pins the recorded proof to the state that it builds again. *)
let test_forged_stuck_proof_rejected_by_protocol () =
  let open Lwt_result_syntax in
  let*! _context, state = state_before_uncovered_read () in
  let*! expected_start = Dual.state_hash state in
  let crafted =
    Data_encoding.Binary.of_string_exn
      Dual.proof_encoding
      (Hex.to_string (`Hex forged_stuck_proof_hex)
      |> WithExceptions.Option.get ~loc:__LOC__)
  in
  let actual_start = Dual.proof_start_state crafted in
  Check.(
    (Tezos_crypto.Hashed.Smart_rollup_state_hash.to_b58check actual_start
    = Tezos_crypto.Hashed.Smart_rollup_state_hash.to_b58check expected_start)
      string
      ~__LOC__
      ~error_msg:
        "The recorded proof starts from %L but this test now builds %R. The \
         fixture no longer describes the state it was taken over, so a \
         rejection below would prove nothing; regenerate it (see \
         [forged_stuck_proof_hex]).") ;
  let (module Verifier) =
    Sc_rollup_wasm.V2_0_0.protocol_implementation ~config:nds_signals
  in
  let*! result =
    Lwt.catch
      (fun () ->
        let open Lwt_syntax in
        let* result = Verifier.verify_proof ~is_reveal_enabled None crafted in
        return (`Verified result))
      (fun exn -> Lwt.return (`Raised exn))
  in
  match result with
  | `Raised exn ->
      Test.fail
        ~__LOC__
        "verify_proof raised %s; a blinded-subtree proof must be rejected, not \
         raise."
        (Printexc.to_string exn)
  | `Verified (Error _) -> return_unit
  | `Verified (Ok (_ : Sc_rollup_PVM_sig.input_request)) ->
      Test.fail
        ~__LOC__
        "The protocol accepted a proof that blinds the subtree the kernel \
         reads, so an opponent could prove an arbitrary [Stuck]."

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
    Tztest.tztest
      "a proof blinding the subtree the kernel reads is rejected"
      `Quick
      test_forged_stuck_proof_rejected_by_protocol;
  ]

let () =
  Alcotest_lwt.run ~__FILE__ Protocol.name [("sc rollup wasm", tests)]
  |> Lwt_main.run
