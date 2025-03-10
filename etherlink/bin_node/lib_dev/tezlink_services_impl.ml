(*****************************************************************************)
(*                                                                           *)
(* SPDX-License-Identifier: MIT                                              *)
(* Copyright (c) 2025 Nomadic Labs <contact@nomadic-labs.com>                *)
(*                                                                           *)
(*****************************************************************************)

open Evm_ro_context
open Tezos_services

let current_level ctxt blocks_per_cycle chain block level_query =
  let open Lwt_result_syntax in
  (* TODO: take chain into account *)
  let* () =
    match chain with `Main -> return_unit | _ -> failwith "Unsupported chain"
  in

  (* TODO: take block into account *)
  let* () =
    match block with
    | `Head _ -> return_unit
    | _ -> failwith "Unsupported block"
  in

  let* Qty current_block_number, _ =
    Evm_store.use ctxt.store Evm_store.Context_hashes.get_latest
  in

  let current_block_number = Z.to_int32 current_block_number in
  let offset = level_query.offset in

  return
    ( (* level *)
      Int32.add current_block_number offset,
      (* level_position *)
      Int32.add (Int32.sub current_block_number Int32.one) offset,
      (* cycle *)
      Int32.div (Int32.add current_block_number offset) blocks_per_cycle,
      (* cycle_position *)
      Int32.rem (Int32.add current_block_number offset) blocks_per_cycle,
      (* expected_commitment *)
      false )

let levels_in_current_cycle ctxt blocks_per_cycle chain block level_query =
  (* TODO: implement this stub*)
  ignore ctxt ;
  ignore blocks_per_cycle ;
  ignore chain ;
  ignore block ;
  ignore level_query ;
  failwith "Not implemented"

let round ctxt blocks_per_cycle chain block () =
  (* TODO: implement this stub*)
  ignore ctxt ;
  ignore blocks_per_cycle ;
  ignore chain ;
  ignore block ;
  failwith "Not implemented"

let michelson_services_methods ctxt blocks_per_cycle =
  {
    current_level = current_level ctxt blocks_per_cycle;
    levels_in_current_cycle = levels_in_current_cycle ctxt blocks_per_cycle;
    round = round ctxt blocks_per_cycle;
  }
