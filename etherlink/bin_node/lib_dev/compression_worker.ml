(*****************************************************************************)
(*                                                                           *)
(* SPDX-License-Identifier: MIT                                              *)
(* SPDX-FileCopyrightText: 2026 Nomadic Labs <contact@nomadic-labs.com>      *)
(* SPDX-FileCopyrightText: 2026 Functori <contact@functori.com>              *)
(*                                                                           *)
(*****************************************************************************)

(* The compression worker runs incremental maintenance to train
   dictionaries and compress rows that were inserted before the
   dictionaries existed. Once all dictionaries are trained, the
   inline-compressing INSERT/UPDATE triggers handle compression at
   write time, and this worker shuts itself down. *)

module Name = struct
  type t = unit

  let encoding = Data_encoding.unit

  let base = ["evm_node_worker"; "compression"]

  let pp _ _ = ()

  let equal () () = true
end

module Request = struct
  type ('a, 'b) t = Incremental_maintenance : (unit, tztrace) t

  let name : type a b. (a, b) t -> string = function
    | Incremental_maintenance -> "Incremental_maintenance"

  type view = View : _ t -> view

  let view req = View req

  let encoding =
    let open Data_encoding in
    conv
      (fun (View Incremental_maintenance) -> ())
      (fun () -> View Incremental_maintenance)
      unit

  let pp _ppf (View Incremental_maintenance) = ()
end

module Types = struct
  type state = {
    store : Evm_store.t;
    db_load : float;
    maintenance_interval : int;
    maintenance_chunk_duration : float;
  }

  type parameters = state
end

module Worker = Octez_telemetry.Worker.MakeSingle (Name) (Request) (Types)

type worker = Worker.dropbox Worker.t

module Handlers = struct
  type self = worker

  let on_request : type r request_error.
      worker -> (r, request_error) Request.t -> (r, request_error) result Lwt.t
      =
   fun w request ->
    let state = Worker.state w in
    match request with
    | Request.Incremental_maintenance ->
        protect @@ fun () ->
        let open Lwt_result_syntax in
        let t0 = Ptime_clock.now () in
        let rec loop () =
          let* result =
            Evm_store.use state.store @@ fun conn ->
            Sqlite_zstd.incremental_maintenance
              conn
              ~duration:(Duration_seconds state.maintenance_chunk_duration)
              ~db_load:state.db_load
          in
          match result with Done -> return_unit | More_work_remains -> loop ()
        in
        let* () = loop () in
        let elapsed = Ptime.diff (Ptime_clock.now ()) t0 in
        let*! () = Sqlite_compression_events.(emit maintenance_done) elapsed in
        (* After maintenance completes, check if all dictionaries are now
           trained. If so, the inline-compressing triggers handle everything
           and we can shut down. *)
        let* all_trained =
          Evm_store.use state.store @@ fun conn ->
          Sqlite_zstd.all_dicts_trained conn
        in
        if all_trained then (
          let*! () =
            Sqlite_compression_events.(emit worker_shutdown_dicts_trained) ()
          in
          Worker.trigger_shutdown w ;
          return_unit)
        else return_unit

  type launch_error = error trace

  let on_launch _w () (parameters : Types.parameters) =
    Lwt_result_syntax.return parameters

  let on_error (type a b) _w _st (r : (a, b) Request.t) (errs : b) :
      [`Continue | `Shutdown] tzresult Lwt.t =
    let open Lwt_result_syntax in
    match r with
    | Request.Incremental_maintenance ->
        let*! () = Sqlite_compression_events.(emit maintenance_error) errs in
        return `Continue

  let on_completion _ _ _ _ = Lwt.return_unit

  let on_no_request _ = Lwt.return_unit

  let on_close _ = Lwt.return_unit
end

let table =
  Worker.create_table
    (Dropbox {merge = (fun _w new_request _old -> Some new_request)})

let worker_ref : worker option ref = ref None

let worker () =
  match !worker_ref with
  | Some w when not (Worker.is_shutting_down w) -> Some w
  | _ -> None

let start ~store ~(config : Configuration.sqlite_compression_config)
    ?(db_load = 1.) () =
  let open Lwt_result_syntax in
  (* Check if all dictionaries are already trained. If so, the
     inline-compressing triggers are already effective and we don't
     need the worker at all. *)
  let* all_trained =
    Evm_store.use store @@ fun conn -> Sqlite_zstd.all_dicts_trained conn
  in
  if all_trained then
    let*! () = Sqlite_compression_events.(emit inline_compression_active) () in
    return_unit
  else
    let*! () = Sqlite_compression_events.(emit worker_started) db_load in
    let+ w =
      Worker.launch
        table
        ()
        {
          store;
          db_load;
          maintenance_interval = config.maintenance_interval;
          maintenance_chunk_duration = config.maintenance_chunk_duration;
        }
        (module Handlers)
    in
    worker_ref := Some w

let incremental_maintenance ~next_blueprint_number =
  match worker () with
  | None -> ()
  | Some w ->
      let interval = (Worker.state w).maintenance_interval in
      if
        interval > 0 && Z.rem next_blueprint_number (Z.of_int interval) = Z.zero
      then Worker.Dropbox.put_request w Request.Incremental_maintenance
