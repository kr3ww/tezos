(*****************************************************************************)
(*                                                                           *)
(* SPDX-License-Identifier: MIT                                              *)
(* Copyright (c) 2024 Nomadic Labs <contact@nomadic-labs.com>                *)
(*                                                                           *)
(*****************************************************************************)

let patch_kernel ~kernel evm_state =
  let open Lwt_result_syntax in
  let* content, binary = Wasm_debugger.read_kernel kernel in
  let*! kernel =
    if binary then Lwt.return content else Wasm_utils_functor.wat2wasm content
  in
  let*! evm_state =
    Evm_state.modify ~key:"/kernel/boot.wasm" ~value:kernel evm_state
  in
  return evm_state

let level_verbosity = function
  | Events.Debug -> 3
  | Info -> 2
  | Error -> 1
  | Fatal -> 0

let patch_verbosity ~kernel_verbosity evm_state =
  let open Lwt_result_syntax in
  let value = Bytes.make 1 '\000' in
  Bytes.set_uint8 value 0 (level_verbosity kernel_verbosity) ;
  let*! evm_state =
    Evm_state.modify
      ~key:"/evm/logging_verbosity"
      ~value:(Bytes.to_string value)
      evm_state
  in
  return evm_state

let alter_evm_state ~kernel ~kernel_verbosity evm_state =
  let open Lwt_result_syntax in
  let* evm_state =
    match kernel with
    | None -> return evm_state
    | Some kernel -> patch_kernel ~kernel evm_state
  in
  match kernel_verbosity with
  | None -> return evm_state
  | Some kernel_verbosity -> patch_verbosity ~kernel_verbosity evm_state

let main ?profile ?kernel ?kernel_verbosity ~data_dir config number =
  let open Lwt_result_syntax in
  let filename = "gas_per_block.csv" in
  let unexepected_behavior_filename = "unexpected.logs" in
  let nb_blocks_in_a_day = Z.of_int 75_000 in
  (* in reality it's 86_400, it's just to go a bit faster *)
  let*! oc = Lwt_io.open_file ~mode:Lwt_io.Output filename in
  let*! un_oc =
    Lwt_io.open_file ~mode:Lwt_io.Output unexepected_behavior_filename
  in
  let*! () =
    Lwt_io.fprintf
      oc
      "block_number,gas_without_hc,gas_with_hc,percentage_change\n"
  in
  let* ro_ctxt = Evm_ro_context.load ~data_dir config in
  let* legacy_block_storage =
    Evm_store.(use ro_ctxt.store Block_storage_mode.legacy)
  in
  if not legacy_block_storage then
    Block_storage_setup.enable ~keep_alive:config.keep_alive ro_ctxt.store ;
  let alter_evm_state_with_kernel = alter_evm_state ~kernel ~kernel_verbosity in
  let alter_evm_state = alter_evm_state ~kernel:None ~kernel_verbosity in
  let (Ethereum_types.Qty base_number) = number in
  let rec store_in_csv number =
    let (Ethereum_types.Qty number_z) = number in
    if number_z == Z.(base_number - nb_blocks_in_a_day) then return_unit
    else
      let* apply_result_with_kernel =
        Evm_ro_context.replay
          ro_ctxt
          ?profile
          ~alter_evm_state:alter_evm_state_with_kernel
          number
      in
      let* apply_result =
        Evm_ro_context.replay ro_ctxt ?profile ~alter_evm_state number
      in
      match (apply_result, apply_result_with_kernel) with
      | Apply_success {block; _}, Apply_success {block = hot_cold_block; _} ->
          let (Qty block_gas_used) = block.gasUsed in
          let (Qty hot_cold_block_gas_used) = hot_cold_block.gasUsed in
          let percentage_change =
            if Z.equal block_gas_used Z.zero then "N/A"
            else
              let gas_used = Z.to_float block_gas_used in
              let hot_cold_used = Z.to_float hot_cold_block_gas_used in
              let percentage =
                (hot_cold_used -. gas_used) /. gas_used *. 100.
              in
              Format.sprintf "%.2f" percentage
          in
          let*! () =
            Lwt_io.fprintf
              oc
              "%s,%s,%s,%s\n"
              (Format.asprintf "%a" Ethereum_types.pp_quantity number)
              (Format.asprintf "%a" Ethereum_types.pp_quantity block.gasUsed)
              (Format.asprintf
                 "%a"
                 Ethereum_types.pp_quantity
                 hot_cold_block.gasUsed)
              percentage_change
          in
          let*! () = Lwt_io.flush oc in
          store_in_csv (Qty Z.(number_z - one))
      | _ ->
          let*! () =
            Lwt_io.fprintf
              un_oc
              "UNEXPECTED BLOCK NUMBER %s\n"
              (Format.asprintf "%a" Ethereum_types.pp_quantity number)
          in
          let*! () = Lwt_io.flush un_oc in
          store_in_csv (Qty Z.(number_z - one))
  in
  store_in_csv number
