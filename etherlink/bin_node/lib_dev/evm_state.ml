(*****************************************************************************)
(*                                                                           *)
(* SPDX-License-Identifier: MIT                                              *)
(* Copyright (c) 2023 Nomadic Labs <contact@nomadic-labs.com>                *)
(*                                                                           *)
(*****************************************************************************)

open Ethereum_types

module Bare_context = struct
  module Tree = Irmin_context.Tree

  type t = Irmin_context.rw

  type index = Irmin_context.rw_index

  type nonrec tree = Irmin_context.tree

  let init ?patch_context:_ ?readonly:_ ?index_log_size:_ path =
    let open Lwt_syntax in
    let* res = Irmin_context.load ~cache_size:100_000 Read_write path in
    match res with
    | Ok res -> return res
    | Error _ -> Lwt.fail_with "could not initialize the context"

  let empty index = Irmin_context.empty index
end

module Config = struct
  let default_dal_pages_directory = "dal_pages"

  type t = {
    rollup_address : Tezos_protocol_alpha.Protocol.Alpha_context.Sc_rollup.t;
    preimage_directory : string;
    dal_pages_directory : string;
    kernel_debug : bool;
  }

  let config ~rollup_address ~preimage_directory
      ?(dal_pages_directory = default_dal_pages_directory) ~kernel_debug () =
    {rollup_address; preimage_directory; dal_pages_directory; kernel_debug}
end

type t = Irmin_context.PVMState.value

module Wasm_utils =
  Wasm_utils.Make (Tezos_tree_encoding.Encodings_util.Make (Bare_context))
module Wasm = Wasm_utils.Wasm

module Debugger_helpers = struct
  (* [error loc category msg] fails with the location of an error and a message,
     returned by either the parser of the typechecker of the WASM reference
     interpreter. *)
  let error at category msg =
    failwith
      "%s: %s: %s\n%!"
      (Tezos_webassembly_interpreter.Source.string_of_region at)
      category
      msg

  (* [trap_exn f] runs [f] and lifts it into the Lwt error monad. It traps any
     exception. *)
  let trap_exn f =
    let open Lwt_result_syntax in
    let open Tezos_webassembly_interpreter in
    let open Tezos_webassembly_interpreter_extra in
    let print_unknown ppf e =
      Format.fprintf ppf "Unknown exception: %s" (Printexc.to_string e)
    in
    Lwt.catch
      (fun () ->
        let*! v = f () in
        return v)
      (function
        | Decode.Code (at, msg) -> error at "decoding error" msg
        | Parse.Syntax (at, msg) -> error at "syntax error" msg
        | Valid.Invalid (at, msg) -> error at "invalid module" msg
        | Import.Unknown (at, msg) -> error at "link failure" msg
        | Eval.Link (at, msg) -> error at "link failure" msg
        | Eval.Trap (at, msg) -> error at "runtime trap" msg
        | Eval.Exhaustion (at, msg) -> error at "resource exhaustion" msg
        | Eval.Crash (at, msg) -> error at "runtime crash" msg
        | Encode.Code (at, msg) -> error at "encoding error" msg
        | exn ->
            failwith "%a" (Data_encoding.Json.print_error ~print_unknown) exn)

  let build_metadata config =
    Tezos_protocol_alpha.Protocol.Alpha_context.Sc_rollup.Metadata.(
      {
        address = config.Config.rollup_address;
        origination_level =
          Tezos_protocol_alpha.Protocol.Alpha_context.Raw_level.of_int32_exn 0l;
      }
      |> Data_encoding.Binary.to_string_exn encoding)

  let read_data_from_file path =
    let ch = open_in path in
    let s = really_input_string ch (in_channel_length ch) in
    close_in ch ;
    s

  let read_data ~kind ~directory ~filename =
    Lwt.catch
      (fun () ->
        let path = Filename.concat directory filename in
        let s = read_data_from_file path in
        Lwt.return s)
      (fun exn ->
        let open Lwt_syntax in
        let* () =
          Lwt_fmt.printf
            "%s %s not found in %s, or there was a reading error.\n"
            kind
            filename
            directory
        in
        Lwt.reraise exn)

  let reveal_preimage_builtin config hash =
    let hex = Tezos_protocol_alpha.Protocol.Sc_rollup_reveal_hash.to_hex hash in
    read_data
      ~kind:"Preimage"
      ~directory:config.Config.preimage_directory
      ~filename:hex

  let request_dal_page config published_level slot_index page_index =
    let open Tezos_protocol_alpha.Protocol in
    let filename =
      Format.asprintf
        "%a-%a-%a"
        Alpha_context.Raw_level.pp
        published_level
        Alpha_context.Dal.Slot_index.pp
        slot_index
        Dal_slot_repr.Page.Index.pp
        page_index
    in
    read_data
      ~kind:"DAL page"
      ~directory:config.Config.dal_pages_directory
      ~filename

  let reveals config request =
    let open Tezos_protocol_alpha.Protocol.Alpha_context.Sc_rollup in
    match Wasm_2_0_0PVM.decode_reveal request with
    | Reveal_raw_data hash -> reveal_preimage_builtin config hash
    | Reveal_metadata -> Lwt.return (build_metadata config)
    | Reveal_dal_parameters ->
        (* TODO: https://gitlab.com/tezos/tezos/-/issues/6547
           Support reveal_dal_parameters in the WASM debugger. *)
        Stdlib.failwith
          "The kernel tried to request DAL parameters, but this is not yet \
           supported by the debugger."
    | Request_dal_page {slot_id = {published_level; index}; page_index} ->
        request_dal_page config published_level index page_index

  let write_debug config =
    if config.Config.kernel_debug then
      Tezos_scoru_wasm.Builtins.Printer (fun msg -> Lwt_fmt.printf "%s%!" msg)
    else Tezos_scoru_wasm.Builtins.Noop

  (* Wrapper around {Wasm_utils.eval_until_input_requested}. *)
  let eval_until_input_requested ~wasm_entrypoint config tree =
    let open Lwt_syntax in
    trap_exn (fun () ->
        let* info_before = Wasm.get_info tree in
        let* tree =
          Wasm_utils.eval_until_input_requested
            ~wasm_entrypoint
            ~fast_exec:true
            ~reveal_builtins:(Some (reveals config))
            ~write_debug:(write_debug config)
            ~max_steps:Int64.max_int
            tree
        in
        let+ info_after = Wasm.get_info tree in
        ( tree,
          Z.to_int64 @@ Z.sub info_after.current_tick info_before.current_tick
        ))

  let start kernel version state =
    let open Lwt_result_syntax in
    let*! content =
      Lwt_io.(
        with_file ~mode:Input kernel (fun ic ->
            let*! len = length ic in
            let buffer = Bytes.make (Int64.to_int len) '\000' in
            let*! () = read_into_exactly ic buffer 0 (Int64.to_int len) in
            Lwt.return @@ Bytes.to_string buffer))
    in

    let* buffer =
      if Filename.(check_suffix kernel ".hex") then return content
      else
        let*? () =
          if Filename.check_suffix kernel ".wasm" then Result.return_unit
          else error_with "Kernels should have .wasm file extension"
        in
        return content
    in
    let open Tezos_protocol_alpha.Protocol.Alpha_context.Sc_rollup in
    let*! state =
      Wasm_utils.initial_tree
        ~version
        ~tree:state
        ~ticks_per_snapshot:(Z.to_int64 Wasm_2_0_0PVM.ticks_per_snapshot)
        ~outbox_validity_period:Wasm_2_0_0PVM.outbox_validity_period
        ~outbox_message_limit:Wasm_2_0_0PVM.outbox_message_limit
        ~from_binary:true
        buffer
    in
    let*! state = Wasm_utils.eval_until_input_requested state in
    return state

  let set_durable_value tree key value =
    let open Lwt_syntax in
    let open Tezos_scoru_wasm.Durable in
    let* durable_storage = Wasm_utils.wrap_as_durable_storage tree in
    let durable = Tezos_scoru_wasm.Durable.of_storage_exn durable_storage in
    let key = key_of_string_exn key in
    let* durable = set_value_exn durable key value in
    let durable_storage = Tezos_scoru_wasm.Durable.to_storage durable in
    let wrapped_tree =
      Tezos_webassembly_interpreter.Durable_storage.to_tree_exn durable_storage
    in
    Wasm_utils.Tree_encoding_runner.encode
      Tezos_tree_encoding.(scope ["durable"] wrapped_tree)
      wrapped_tree
      tree
end

let check_input_request state =
  let open Tezos_scoru_wasm in
  let open Lwt_syntax in
  let* info = Wasm.get_info state in
  match info.Wasm_pvm_state.input_request with
  | Input_required -> return_true
  | No_input_required -> return_false
  | Reveal_required _ -> return_false

let load_inbox state inputs level =
  Debugger_helpers.trap_exn (fun () ->
      Wasm_utils.set_full_input_step_gen
        (fun level counter ->
          Wasm.set_input_step (Wasm_utils.input_info level counter))
        inputs
        level
        state)

let eval ~wasm_entrypoint state config inbox level =
  let open Lwt_result_syntax in
  let*! status = check_input_request state in
  let* state = if status then load_inbox state inbox level else return state in
  let* state, _ =
    Debugger_helpers.eval_until_input_requested ~wasm_entrypoint config state
  in
  return state

let execute ?(wasm_entrypoint = Tezos_scoru_wasm.Constants.wasm_entrypoint)
    ~config evm_state inbox =
  let inbox = List.map (function `Input s -> s) inbox in
  eval ~wasm_entrypoint evm_state config inbox 0l

let init ~kernel =
  let open Lwt_result_syntax in
  let evm_state = Irmin_context.PVMState.empty () in
  let* evm_state =
    Debugger_helpers.start kernel Tezos_scoru_wasm.Wasm_pvm_state.V3 evm_state
  in

  return evm_state

let modify ~key ~value evm_state =
  Debugger_helpers.set_durable_value evm_state key value

let inspect evm_state key =
  let open Lwt_syntax in
  let key = Tezos_scoru_wasm.Durable.key_of_string_exn key in
  let* durable = Wasm_utils.wrap_as_durable_storage evm_state in
  let durable = Tezos_scoru_wasm.Durable.of_storage_exn durable in
  let* value = Tezos_scoru_wasm.Durable.find_value durable key in
  Option.map_s Tezos_lazy_containers.Chunked_byte_vector.to_bytes value

let current_block_height evm_state =
  let open Lwt_syntax in
  let* current_block_number =
    inspect evm_state Durable_storage_path.Block.current_number
  in
  match current_block_number with
  | None ->
      (* No block has been created yet and we are waiting for genesis,
         whose number will be [zero]. Since the semantics of [apply_blueprint]
         is to verify the block height has been incremented once, we default to
         [-1]. *)
      return (Block_height Z.(pred zero))
  | Some current_block_number ->
      let (Qty current_block_number) = decode_number current_block_number in
      return (Block_height current_block_number)

let current_block_hash evm_state =
  let open Lwt_result_syntax in
  let*! current_hash =
    inspect evm_state Durable_storage_path.Block.current_hash
  in
  match current_hash with
  | Some h -> return (decode_block_hash h)
  | None -> return genesis_parent_hash

let execute_and_inspect ?wasm_entrypoint ~config
    ~input:Simulation.Encodings.{messages; insight_requests; _} ctxt =
  let open Lwt_result_syntax in
  let keys =
    List.map
      (function
        | Simulation.Encodings.Durable_storage_key l ->
            "/" ^ String.concat "/" l
        (* We use only `Durable_storage_key` in simulation. *)
        | _ -> assert false)
      insight_requests
  in
  (* Messages from simulation requests are already valid inputs. *)
  let messages = List.map (fun s -> `Input s) messages in
  let* evm_state = execute ?wasm_entrypoint ~config ctxt messages in
  let*! values = List.map_p (fun key -> inspect evm_state key) keys in
  return values

type apply_result =
  | Apply_success of t * block_height * block_hash
  | Apply_failure

let apply_blueprint ~config evm_state (blueprint : Blueprint_types.payload) =
  let open Lwt_result_syntax in
  let exec_inputs =
    List.map
      (function `External payload -> `Input ("\001" ^ payload))
      blueprint
  in
  let*! (Block_height before_height) = current_block_height evm_state in
  let* evm_state =
    execute
      ~wasm_entrypoint:Tezos_scoru_wasm.Constants.wasm_entrypoint
      ~config
      evm_state
      exec_inputs
  in
  let*! (Block_height after_height) = current_block_height evm_state in
  let* block_hash = current_block_hash evm_state in
  if Z.(equal (succ before_height) after_height) then
    return (Apply_success (evm_state, Block_height after_height, block_hash))
  else return Apply_failure
