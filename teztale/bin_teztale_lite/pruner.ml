(*****************************************************************************)
(*                                                                           *)
(* SPDX-License-Identifier: MIT                                              *)
(* SPDX-FileCopyrightText: 2026 Nomadic Labs <contact@nomadic-labs.com>      *)
(*                                                                           *)
(*****************************************************************************)

(** Periodic retention pruner.

    Runs once per [interval] seconds.  On each tick:
    - looks up the head level from [Header_store];
    - converts [retention_days] into a level-count via the per-network
      block_time (passed in at construction);
    - deletes everything below [head_level - retained_levels] from the
      SQLite tables that have a [level] column, plus orphaned child rows.

    No-op until we have a head and a known block_time. *)

let log fmt = Format.kasprintf (fun s -> Format.printf "[pruner] %s@." s) fmt

type t = {
  pool : Db.t;
  headers : Header_store.t;
  retention_days : int;
  block_time_seconds : int;
  interval_seconds : float;
}

let create ~pool ~headers ~retention_days ~block_time_seconds ~interval_seconds
    =
  {pool; headers; retention_days; block_time_seconds; interval_seconds}

let levels_to_retain t =
  (* days * 86400 / block_time *)
  let seconds = t.retention_days * 86400 in
  seconds / t.block_time_seconds

let run_loop t =
  let open Lwt_syntax in
  let rec loop () =
    let* () = Lwt_unix.sleep t.interval_seconds in
    let* () =
      match Header_store.current t.headers with
      | None -> Lwt.return_unit
      | Some (_, hdr) -> (
          let head_level = hdr.Block_header.shell.level in
          let cutoff =
            Int32.sub head_level (Int32.of_int (levels_to_retain t))
          in
          if Int32.compare cutoff 1l < 0 then Lwt.return_unit
          else
            let* r = Retention.prune_below t.pool ~level:cutoff in
            match r with
            | Ok () ->
                log "pruned rows below level %ld (head=%ld)" cutoff head_level ;
                Lwt.return_unit
            | Error e ->
                log "prune failed: %s" (Caqti_error.show e) ;
                Lwt.return_unit)
    in
    loop ()
  in
  loop ()
