(*****************************************************************************)
(*                                                                           *)
(* SPDX-License-Identifier: MIT                                              *)
(* Copyright (c) 2023 Nomadic Labs. <contact@nomadic-labs.com>               *)
(*                                                                           *)
(*****************************************************************************)

type action =
  | Write
  | Overview_pipelines
  | List_pipelines
  | Describe_pipeline of {name : string}

type config = {
  mutable verbose : bool;
  mutable inline_source_info : bool;
  mutable remove_extra_files : bool;
  mutable action : action;
}

let config =
  {
    verbose = false;
    inline_source_info = false;
    remove_extra_files = false;
    action = Write;
  }

let verbose fmt =
  Format.kasprintf (if config.verbose then print_endline else fun _ -> ()) fmt

let has_error = ref false

let error fmt =
  Format.kasprintf
    (fun s ->
      has_error := true ;
      prerr_endline s)
    fmt

let info fmt = Format.kasprintf print_endline fmt

let init () =
  let speclist =
    Arg.align
      [
        ( "--verbose",
          Arg.Unit (fun () -> config.verbose <- true),
          " Show debug output, including the location of each generated job." );
        ( "--inline-source-info",
          Arg.Unit (fun () -> config.inline_source_info <- true),
          " Comment each generated job with source information." );
        ( "--remove-extra-files",
          Arg.Unit (fun () -> config.remove_extra_files <- true),
          " Remove files that are neither generated nor excluded." );
        ( "--overview-pipelines",
          Arg.Unit (fun () -> config.action <- Overview_pipelines),
          " List registered pipelines." );
        ( "--list-pipelines",
          Arg.Unit (fun () -> config.action <- List_pipelines),
          " List registered pipelines." );
        ( "--describe-pipeline",
          Arg.String (fun name -> config.action <- Describe_pipeline {name}),
          "NAME Describe a pipeline." );
      ]
  in
  Arg.parse
    speclist
    (fun s ->
      Arg.(usage speclist (sf "No anonymous arguments (got %s)" s)) ;
      exit 1)
    (sf "Usage: %s [options]\n\nOptions are:" Sys.argv.(0))
