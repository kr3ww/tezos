(*****************************************************************************)
(*                                                                           *)
(* SPDX-License-Identifier: MIT                                              *)
(* SPDX-FileCopyrightText: 2026 Nomadic Labs <contact@nomadic-labs.com>      *)
(*                                                                           *)
(*****************************************************************************)

(** Periodic missing-block scanner.

    For each cached [(level, round, baker)] baking-right tuple where the
    level is "stale enough" that any honest block would have arrived, we
    issue [Db.insert_missing_block].  The SQL itself contains a LEFT JOIN
    against [blocks_reception] so the INSERT is a no-op when the block was
    actually observed; we therefore don't bother filtering on the OCaml side.

    Counterpart: [Router.persist_block] calls [Db.delete_missing_block]
    after writing the [blocks_reception] row, so newly-arrived blocks
    self-heal stale missing rows. *)

let log fmt = Format.kasprintf (fun s -> Format.printf "[missing] %s@." s) fmt

(* How far below head we consider a level "stale" enough to mark missing.
   On a healthy chain a block typically reaches a P2P peer within seconds;
   waiting [stale_after_levels] minimizes false positives. *)
let stale_after_levels = 5l

(* How far back we scan on each tick.  Bounds the work per scan and the
   memory cost of iterating the proposers cache. *)
let scan_window_levels = 200l

let interval_seconds = 30.

let scan_once ~pool ~headers ~rights ~self_node_name =
  let open Lwt.Syntax in
  match Header_store.current headers with
  | None -> Lwt.return_unit
  | Some (_, hdr) ->
      let head = hdr.Block_header.shell.level in
      let hi = Int32.sub head stale_after_levels in
      let lo = Int32.sub head scan_window_levels in
      if Int32.compare hi lo <= 0 then Lwt.return_unit
      else
        let tuples = ref [] in
        Rights.iter_proposers_in_range
          rights
          ~lo
          ~hi
          (fun ~level ~round ~baker ->
            tuples := (level, round, baker) :: !tuples) ;
        let* () =
          Lwt_list.iter_s
            (fun (level, round, baker_pkh) ->
              let* r =
                Db.insert_missing_block
                  pool
                  ~source:self_node_name
                  ~level
                  ~round
                  ~baker_pkh
              in
              match r with
              | Ok () -> Lwt.return_unit
              | Error e ->
                  log "insert failed: %s" (Caqti_error.show e) ;
                  Lwt.return_unit)
            !tuples
        in
        Lwt.return_unit

let run_loop ~pool ~headers ~rights ~self_node_name =
  let open Lwt.Syntax in
  let rec loop () =
    let* () = Lwt_unix.sleep interval_seconds in
    let* () =
      Lwt.catch
        (fun () -> scan_once ~pool ~headers ~rights ~self_node_name)
        (fun exn ->
          log "scan failed: %s" (Printexc.to_string exn) ;
          Lwt.return_unit)
    in
    loop ()
  in
  loop ()
