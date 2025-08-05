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

let is_spec_flag f =
  let flagsfromspec = List.map (fun (f, _, _) -> f) speclist in
  List.mem ~equal:(fun a b -> a = b) f flagsfromspec

(*remove_flags and keep_flags assume that the spec_flags are key-value options (they are for now)*)
let rec remove_flags args =
  match args with
  | f :: x :: list ->
      if is_spec_flag f then remove_flags list else f :: remove_flags (x :: list)
  | _ -> args

let rec keep_flags args =
  match args with
  | f :: x :: list ->
      if f = Sys.argv.(0) then f :: keep_flags (x :: list)
      else if is_spec_flag f then f :: x :: keep_flags list
      else keep_flags (x :: list)
  | x :: [] -> if is_spec_flag x then x :: [] else []
  | [] -> []

let parse_args () =
  match !path_to_data_dir with
  | "" -> failwith "Path not provided"
  | path -> (
      let*! exists = Lwt_unix.file_exists path in
      assert exists ;
      match !block_number with
      | -1 -> return (path, None)
      | n -> return (path, Some n))

let benchmark
    ( args,
      store,
      level,
      payload,
      timestamp,
      block,
      transaction_list,
      context_hash ) =
  Command_unix.run
    ?argv:(Some args)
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

let main () =
  let program_args = keep_flags (Array.to_list Sys.argv) in
  Arg.parse_argv
    ~current:(ref 0)
    (Array.of_list program_args)
    speclist
    print_endline
    usage_msg ;
  let bench_args = remove_flags (Array.to_list Sys.argv) in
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
      ( bench_args,
        store,
        level,
        payload,
        timestamp,
        block,
        transaction_list,
        context_hash )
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
