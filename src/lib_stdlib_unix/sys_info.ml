(*****************************************************************************)
(* Open Source License                                                       *)
(* Copyright (c) 2018 Nomadic Labs, <contact@nomadic-labs.com>               *)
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

open Memory
open Error_monad

type Error_monad.error += Unix_system_info_failure of string

let () =
  Error_monad.register_error_kind
    `Temporary
    ~id:"unix.system_info"
    ~title:"Unix System_info failure"
    ~description:"Unix System_info failure"
    ~pp:(fun ppf s ->
      Format.fprintf ppf "@[<v 2>Unix system_info failure %s@]" s)
    Data_encoding.(obj1 (req "failure" string))
    (function Unix_system_info_failure s -> Some s | _ -> None)
    (fun s -> Unix_system_info_failure s)

let error_info process error =
  Unix_system_info_failure
    (Format.asprintf "Unix_system_info_failure (%s: %s)" process error)

type sysname = Linux | Darwin | Unknown of string

(* [with_command_output (prog, args) f] runs [prog] with [args] and the
   environment [LC_ALL=C], and applies [f] to a channel reading its standard
   output.

   [Lwt_process] relies on [Unix.fork], which OCaml 5 forbids for the rest of
   the process's life once a domain has been spawned. The node process spawns
   domains (e.g. the mempool's task workers, or the context GC of a
   single-process node). [Unix.create_process_env] uses [posix_spawn] and is
   not subject to this restriction. *)
let with_command_output (prog, args) f =
  let open Lwt_syntax in
  let pid, ic =
    let out_read, out_write = Unix.pipe ~cloexec:true () in
    match
      Fun.protect
        ~finally:(fun () -> Unix.close out_write)
        (fun () ->
          Unix.create_process_env
            prog
            args
            [|"LC_ALL=C"|]
            Unix.stdin
            out_write
            Unix.stderr)
    with
    | pid -> (pid, Lwt_io.of_unix_fd ~mode:Input out_read)
    | exception exn ->
        Unix.close out_read ;
        raise exn
  in
  Lwt.finalize
    (fun () -> f ic)
    (fun () ->
      let* () = Lwt_io.close ic in
      let* (_ : int * Unix.process_status) = Lwt_unix.waitpid [] pid in
      return_unit)

let uname () =
  Lwt.catch
    (fun () ->
      let open Lwt_syntax in
      let* s = with_command_output ("uname", [|"uname"|]) Lwt_io.read_line in
      match s with
      | "Linux" -> Lwt.return_ok Linux
      | "Darwin" -> Lwt.return_ok Darwin
      | os -> Lwt.return_ok (Unknown os))
    (function
      | exn -> Lwt.return_error (error_info "uname" (Printexc.to_string exn)))

let page_size sysname =
  let open Lwt_result_syntax in
  let get_conf_process =
    match sysname with
    | Linux -> Ok ("getconf", [|"getconf"; "PAGE_SIZE"|])
    | Darwin -> Ok ("pagesize", [|"pagesize"|])
    | Unknown _ -> Error (error_info "pagesize" "Unknown unix system")
  in
  let*? process = get_conf_process in
  Lwt.catch
    (fun () ->
      with_command_output process (fun ic ->
          let*! ps = Lwt_io.read_line ic in
          Lwt.return_ok (int_of_string ps)))
    (function
      | exn -> Lwt.return_error (error_info "pagesize" (Printexc.to_string exn)))

let linux_statm pid =
  Lwt.catch
    (fun () ->
      let open Lwt_syntax in
      let fname = Format.asprintf "/proc/%d/statm" pid in
      let* b = Lwt_unix.file_exists fname in
      match b with
      | true ->
          Lwt_io.with_file ~mode:Input fname (fun ic ->
              let* line = Lwt_io.read_line ic in
              match
                List.map Int64.of_string @@ TzString.split_no_empty ' ' line
              with
              | size :: resident :: shared :: text :: lib :: data :: dt :: _
                -> (
                  let* r = page_size Linux in
                  match r with
                  | Error e -> Lwt.return_error e
                  | Ok page_size ->
                      Lwt.return_ok
                        (Statm
                           {
                             page_size;
                             size;
                             resident;
                             shared;
                             text;
                             lib;
                             data;
                             dt;
                           }))
              | _ ->
                  Lwt.return_error
                    (error_info
                       "procfs statm"
                       "Unexpected proc/<pid>/statm format"))
      | false ->
          Lwt.return_error
            (error_info "procfs statm" (Format.asprintf "%s not found" fname)))
    (function
      | exn ->
      Lwt.return_error (error_info "procfs statm" (Printexc.to_string exn)))

let darwin_ps pid =
  Lwt.catch
    (fun () ->
      let open Lwt_syntax in
      with_command_output
        ("ps", [|"ps"; "-o"; "pid,%mem,rss"; "-p"; string_of_int pid|])
        (fun ic ->
          let* o = Lwt_io.read_line_opt ic in
          match o with
          | None ->
              Lwt.return_error
                (error_info "ps" "Unexpected ps answer (1st line)")
          | Some _ -> (
              (* first line is useless *)
              let* o = Lwt_io.read_line_opt ic in
              match o with
              | None ->
                  Lwt.return_error
                    (error_info "ps" "Unexpected ps answer (2nd line)")
              | Some ps_stats -> (
                  match TzString.split_no_empty ' ' ps_stats with
                  | _pid :: mem :: resident :: _ -> (
                      let* r = page_size Darwin in
                      match r with
                      | Error e -> Lwt.return_error e
                      | Ok page_size ->
                          Lwt.return_ok
                            (Ps
                               {
                                 page_size;
                                 mem = float_of_string mem;
                                 resident = Int64.of_string resident;
                               }))
                  | _ -> Lwt.return_error (error_info "ps" "Unexpected answer"))
              )))
    (function
      | exn -> Lwt.return_error (error_info "ps" (Printexc.to_string exn)))

let memory_stats () =
  let open Lwt_syntax in
  let pid = Unix.getpid () in
  let* r = uname () in
  match r with
  | Error e -> Lwt.return_error e
  | Ok Linux -> linux_statm pid
  | Ok Darwin -> darwin_ps pid
  | _ -> Lwt.return_error (error_info "memory_stats" "Unknown unix system")
