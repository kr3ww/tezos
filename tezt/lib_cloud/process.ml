(*****************************************************************************)
(*                                                                           *)
(* SPDX-License-Identifier: MIT                                              *)
(* SPDX-FileCopyrightText: 2024 Nomadic Labs <contact@nomadic-labs.com>      *)
(*                                                                           *)
(*****************************************************************************)

include Tezt.Process

let replace_variables string =
  (* let replacements = [("/home/\\w*/", "/home/<user>/")] in *)
  let replacements = [] in
  List.fold_left
    (fun string (replace, by) ->
      replace_string ~all:true (rex replace) ~by string)
    string
    replacements

let hooks =
  {
    on_log = (fun _str -> ());
    on_spawn =
      (fun cmd args ->
        let message =
          if cmd = "true" then
            match args with
            | cmd :: args -> Tezt.Log.quote_shell_command cmd args
            | _ -> assert false
          else Tezt.Log.quote_shell_command cmd args
        in
        let message = replace_variables message in
        print_endline message);
  }

let make_dummy_process cmd args =
  spawn ~log_command:false ~hooks "true" (cmd :: args)

let rec override ?runner cmd args f =
  (* We can't use [Env] because of circular dependencies. *)
  if Cli.mockup then
    match cmd :: args with
    | "docker" :: _ -> make_dummy_process cmd args
    | "gcloud" :: _ -> make_dummy_process cmd args
    | "terraform" :: _ -> make_dummy_process cmd args
    | "ssh" :: _ -> (
        (* The last argument is the command which is actually run over ssh. *)
        match String.split_on_char ' ' (List.rev args |> List.hd) with
        | cmd :: args -> override cmd args f
        | _ -> override "<error>" [] f)
    | _ -> f ?runner:None cmd args
  else f ?runner cmd args

let spawn ?runner ?log_command ?log_status_on_exit ?log_output ?name ?color ?env
    ?(hooks = hooks) cmd args =
  override ?runner cmd args @@ fun ?runner cmd args ->
  spawn
    ?runner
    ?log_command
    ?log_status_on_exit
    ?log_output
    ?name
    ?color
    ?env
    ~hooks
    cmd
    args

let run ?log_status_on_exit ?name ?color ?env ?(hooks = hooks) ?expect_failure
    command arguments =
  run
    ?log_status_on_exit
    ?name
    ?color
    ?env
    ~hooks
    ?expect_failure
    command
    arguments

let run_and_read_stdout ?log_status_on_exit ?name ?color ?env ?(hooks = hooks)
    ?expect_failure command arguments =
  let process =
    spawn
      ~log_command:false
      ?log_status_on_exit
      ?name
      ?color
      ?env
      ~hooks
      command
      arguments
  in
  check_and_read_stdout ?expect_failure process
