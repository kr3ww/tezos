(*****************************************************************************)
(*                                                                           *)
(* SPDX-License-Identifier: MIT                                              *)
(* Copyright (c) 2025 Nomadic Labs <contact@nomadic-labs.com>                *)
(*                                                                           *)
(*****************************************************************************)

let capture_output : (string -> unit) option ref = ref None

(* Capture a string into a regression output. *)
let capture ?(eol = true) line =
  match !capture_output with
  | None -> ()
  | Some output ->
      output line ;
      if eol then output "\n"

(* Run [f] and capture the output of ran processes into the [output_file]. *)
let run_and_capture_output_to_file ~output_file (f : unit -> 'a Lwt.t) =
  let rec create_parent filename =
    let parent = Filename.dirname filename in
    if String.length parent < String.length filename then (
      create_parent parent ;
      if not (Sys.file_exists parent) then
        try Unix.mkdir parent 0o755
        with Unix.Unix_error (EEXIST, _, _) ->
          (* Can happen with [-j] in particular. *)
          ())
  in
  create_parent output_file ;
  let channel = open_out output_file in
  capture_output := Some (output_string channel) ;
  Lwt.finalize f @@ fun () ->
  capture_output := None ;
  close_out channel ;
  unit

let run_and_capture_output ~capture (f : unit -> 'a Lwt.t) =
  capture_output := Some capture ;
  Lwt.finalize f @@ fun () ->
  capture_output := None ;
  unit

let check_or_accept ~title ~generated_file f =
  if Cli.Options.reset_regressions then
    run_and_capture_output_to_file ~output_file:generated_file f
  else
    let* after =
      let buffer = Buffer.create 512 in
      let* () = run_and_capture_output ~capture:(Buffer.add_string buffer) f in
      Buffer.contents buffer |> String.split_on_char '\n' |> Array.of_list
      |> return
    in
    let before =
      read_file generated_file |> String.split_on_char '\n' |> Array.of_list
    in
    let diff =
      Diff.arrays
        ~equal:String.equal
        ~before:generated_file
        ~after:"captured"
        before
        after
    in
    if diff.different then (
      Diff.log (Diff.reduce_context diff) ;
      Test.fail
        "Regression output file contains differences: %s. To accept the \
         differences, use: --reset-regressions --title %s"
        (Log.quote_shell generated_file)
        (Log.quote_shell title)) ;
    unit

(** Wrapper over [Test.register] that captures the output of the test and
     compares it with an arbitrary file in the repo. Depending on a cli option,
     will either regenerate the file or test it's content. *)
let register_generating_test ~__FILE__ ~title ~tags ?uses ?uses_node
    ?uses_client ?uses_admin_client ?seed ~generated_file run_test =
  Test.register
    ~__FILE__
    ~title
    ~tags
    ?uses
    ?uses_node
    ?uses_client
    ?uses_admin_client
    ?seed
  @@ fun () -> check_or_accept ~title ~generated_file run_test
