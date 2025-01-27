(*****************************************************************************)
(*                                                                           *)
(* SPDX-License-Identifier: MIT                                              *)
(* SPDX-FileCopyrightText: 2025 Nomadic Labs <contact@nomadic-labs.com>      *)
(*                                                                           *)
(*****************************************************************************)

open Eio

let backref_env : Eio_unix.Stdenv.base option ref = ref None

let backref_switch = ref None

(* Get the Eio environment from the farm at some point *)
let env () =
  match !backref_env with
  | None -> Stdlib.failwith "Eio main loop not initialized"
  | Some e -> e

let switch () =
  match !backref_switch with
  | None -> Stdlib.failwith "Eio main loop not initialized"
  | Some e -> e

let rec create_dir ?(perm = 0o755) dir =
  let dir_exists = Path.is_directory dir in
  if not dir_exists then
    match Path.split dir with
    | None -> Stdlib.failwith "Not a directory"
    | Some (parent_dir, _) -> (
        create_dir parent_dir ;
        try Path.mkdir ~perm dir with
        | Unix.Unix_error (Unix.EEXIST, _, _)
        | Exn.Io (Exn.X (Eio_unix.Unix_error (Unix.EEXIST, _, _)), _) ->
            (* This is the case where the directory has been created
               by another Eio call, after the call to Path.is_directory. *)
            ()
        | e -> raise e)
  else
    let Eio.File.Stat.{kind; _} = Eio.Path.stat ~follow:true dir in
    match kind with `Directory -> () | _ -> Stdlib.failwith "Not a directory"

let mkpath path = Path.(Stdenv.fs (env ()) / path)

let create_dir ?perm dir =
  let path = mkpath dir in
  create_dir ?perm path

let protect_no_canceler ?on_error t =
  let open Error_monad.Result_syntax in
  let res = try t () with exn -> tzfail (Error_monad.Exn exn) in
  match res with
  | Ok _ -> res
  | Error trace -> (
      match on_error with
      | None -> res
      | Some on_error -> (
          try on_error trace with exn -> tzfail (Error_monad.Exn exn)))

let protect ?on_error ?canceler:_ t = protect_no_canceler ?on_error t

let openfile path ~fresh perm =
  let path = mkpath path in
  let append, create =
    if fresh then (false, `Or_truncate perm) else (true, `If_missing perm)
  in
  Eio.Path.open_out ~sw:(switch ()) ~append ~create path

module Json = struct
  let to_root = function
    | `O ctns -> `O ctns
    | `A ctns -> `A ctns
    | `Null -> `O []
    | oth -> `A [oth]

  let write_file file json =
    let path = mkpath file in
    let json = to_root json in
    (* 0o666 is the default permission in Lwt *)
    let create = `Or_truncate 0o666 in
    protect (fun () ->
        Eio.Path.with_open_out ~create path (fun fd ->
            let str = Data_encoding.Json.to_string ~minify:false json in
            Eio.Flow.copy_string str fd ;
            Ok ()))

  let read_file file =
    let path = mkpath file in
    protect (fun () ->
        Eio.Path.with_open_in path (fun fd ->
            let str = Eio.Flow.read_all fd in
            Ok (Ezjsonm.from_string str :> Data_encoding.json)))
end
