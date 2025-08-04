(*****************************************************************************)
(*                                                                           *)
(* SPDX-License-Identifier: MIT                                              *)
(* Copyright (c) 2025 Nomadic Labs <contact@nomadic-labs.com>                *)
(*                                                                           *)
(*****************************************************************************)

include Lib
open Core_bench

let path_to_data_dir = ref ""

let block_number = ref (-1)

let data_dir_flag = "--data-dir"

let block_number_flag = "--block-number"

let speclist =
  [
    ( data_dir_flag,
      Arg.Set_string path_to_data_dir,
      "Path to the node's data directory" );
    ( block_number_flag,
      Arg.Set_int block_number,
      "Number of block for which apply blueprint queries will be benchmarked. \
       Default is latest block." );
  ]

let usage_msg =
  "dune exec etherlink-tooling-comparison -- " ^ data_dir_flag
  ^ " <path/to/datadir> [" ^ block_number_flag ^ " <block_number>]"

let benchmark
    (store, level, payload, timestamp, block, transaction_list, context_hash) =
  Command_unix.run
    ?argv:(Some (Sys.executable_name :: []))
    (Bench.make_command
       [
         Bench.Test.create ~name:"Apply blueprint" (fun () ->
             ignore
               (let res =
                  Lwt_preemptive.run_in_main (fun () ->
                      Apply_blueprint.bench
                        store
                        level
                        (payload, timestamp)
                        block
                        transaction_list
                        context_hash)
                in
                match res with
                | Ok () -> ()
                | Error e ->
                    Format.fprintf
                      Format.err_formatter
                      "FATAL ERROR: Benchmark failed: %a"
                      Error_monad.pp_print_trace
                      e ;
                    assert false));
       ])

let parse_args () =
  match !path_to_data_dir with
  | "" -> failwith "Path not provided"
  | path -> (
      let*! exists = Lwt_unix.file_exists path in
      assert exists ;
      match !block_number with
      | -1 -> return (path, None)
      | n -> return (path, Some n))

let main () =
  Arg.parse speclist print_endline usage_msg ;
  let* path, block_number = parse_args () in
  let* ( store,
         base_level,
         block,
         payload,
         timestamp,
         transaction_list,
         context_hash ) =
    Setup.setup path block_number
  in
  let level = ref base_level in
  let*! _ =
    Lwt_preemptive.detach
      benchmark
      (store, level, payload, timestamp, block, transaction_list, context_hash)
  in
  let* _ = Cleanup.cleanup store base_level in
  return_unit

let () =
  let res = Lwt_main.run (main ()) in
  match res with
  | Ok _ -> ()
  | Error e ->
      Format.fprintf
        Format.err_formatter
        "FATAL ERROR: %a"
        Error_monad.pp_print_trace
        e ;
      assert false
