(*****************************************************************************)
(*                                                                           *)
(* SPDX-License-Identifier: MIT                                              *)
(* SPDX-FileCopyrightText: 2026 Nomadic Labs <contact@nomadic-labs.com>      *)
(*                                                                           *)
(*****************************************************************************)

(** Teztale-compatible JSON read API.

    Exposes the read-side subset of routes served by [octez-teztale-server],
    reusing the same [Exporter] + [Data] codecs so existing teztale-API
    clients work against this binary unchanged:

    - [GET /ping] / [GET /health] — liveness check.
    - [GET /head.json] — highest level recorded in the DB.
    - [GET /<level>.json] — observations at a single level.
    - [GET /<lo>-<hi>.json] — observations across a level range.
    - [GET /<lo>-<hi>/available.json] — list of [(level, round, has_succ)]
      tuples actually present in the DB.
    - [GET /<lo>-<hi>/missing.json] — list of [(level, round, baker,
      was_observed)] tuples marked as missing.
    - [GET /timestamp/<unix_ts>] — lower/upper bracketing levels for a
      Unix-epoch timestamp.

    POST endpoints from teztale-server (archiver feed, admin, import) are
    deliberately omitted: this binary is its own archiver and doesn't accept
    third-party feeds. *)

open Cohttp_lwt_unix

let log fmt = Format.kasprintf (fun s -> Format.printf "[http] %s@." s) fmt

let cors_and_json_headers =
  Cohttp.Header.of_list
    [
      ("content-type", "application/json");
      ("access-control-allow-origin", "*");
      ("access-control-allow-methods", "GET, OPTIONS");
      ("access-control-allow-headers", "content-type");
    ]

let respond_json json =
  let body = Data_encoding.Json.to_string json in
  Server.respond_string ~headers:cors_and_json_headers ~status:`OK ~body ()

let respond_text_ok body = Server.respond_string ~status:`OK ~body ()

let respond_not_found () =
  Server.respond_string ~status:`Not_found ~body:"not found" ()

let respond_caqti_error e =
  log "db error: %s" (Caqti_error.show e) ;
  Server.respond_string ~status:`Internal_server_error ~body:"db error" ()

(* Minimal Config.t accepted by [Exporter.data_at_level_range].  The function
   only consults [with_metrics] (false here — we don't run the
   teztale-server-bin metrics pipeline). *)
let exporter_conf =
  Lib_teztale_server.Config.
    {
      db_uri = "";
      network_interfaces = [];
      public_directory = None;
      admins = [];
      users = [];
      max_batch_size = 1000l;
      with_transaction = NONE;
      with_metrics = false;
      verbosity = Lib_teztale_base.Log.INFO;
    }

(* === Handlers === *)

let respond_level pool level =
  let open Lwt.Syntax in
  let* r = Exporter.data_at_level_range exporter_conf pool (level, level) in
  match r with
  | Ok batch ->
      let data =
        match batch with
        | item :: _ -> item.Lib_teztale_base.Data.data
        | [] -> Lib_teztale_base.Data.empty
      in
      respond_json
        (Data_encoding.Json.construct Lib_teztale_base.Data.encoding data)
  | Error e -> respond_caqti_error e

let respond_range pool lo hi =
  let open Lwt.Syntax in
  let* r = Exporter.data_at_level_range exporter_conf pool (lo, hi) in
  match r with
  | Ok batch ->
      respond_json
        (Data_encoding.Json.construct
           Lib_teztale_base.Data.batch_encoding
           batch)
  | Error e -> respond_caqti_error e

(* SELECT MAX(level) FROM blocks → { "level": N } | null. *)
let head_query =
  Caqti_request.Infix.(Caqti_type.(unit ->? int32))
    "SELECT MAX(level) FROM blocks"

let respond_head pool =
  let open Lwt.Syntax in
  let* r =
    Caqti_lwt_unix.Pool.use
      (fun (module C : Caqti_lwt.CONNECTION) -> C.find_opt head_query ())
      pool
  in
  match r with
  | Ok lvl_opt ->
      let payload =
        Option.map (fun level -> Lib_teztale_base.Data.{level}) lvl_opt
      in
      respond_json
        (Data_encoding.Json.construct
           (Data_encoding.option Lib_teztale_base.Data.head_encoding)
           payload)
  | Error e -> respond_caqti_error e

(* /N-M/available.json — list of (level, round, has_predecessor). *)
let available_query =
  Caqti_request.Infix.(
    Caqti_type.(t2 int32 int32) ->* Caqti_type.(t3 int32 int32 bool))
    "SELECT b.level, b.round, n.id IS NOT NULL FROM blocks b LEFT JOIN blocks \
     n ON b.id = n.predecessor WHERE b.level >= ? AND b.level <= ?"

let respond_available pool lo hi =
  let open Lwt.Syntax in
  let* r =
    Caqti_lwt_unix.Pool.use
      (fun (module C : Caqti_lwt.CONNECTION) ->
        C.fold available_query List.cons (lo, hi) [])
      pool
  in
  match r with
  | Ok rows ->
      respond_json
        (Data_encoding.Json.construct
           Data_encoding.(list (tup3 int32 int32 bool))
           rows)
  | Error e -> respond_caqti_error e

(* /N-M/missing.json — list of (level, round, baker_pkh, was_observed_later). *)
let missing_query =
  Caqti_request.Infix.(
    Caqti_type.(t2 int32 int32)
    ->* Caqti_type.(t4 int32 int32 Sql_requests.Type.public_key_hash bool))
    "SELECT DISTINCT missing_blocks.level, missing_blocks.round, \
     delegates.address, EXISTS (SELECT 1 FROM blocks LEFT JOIN \
     blocks_reception ON blocks_reception.block = blocks.id WHERE blocks.level \
     = missing_blocks.level AND blocks.round = missing_blocks.round AND \
     blocks_reception.id IS NOT NULL) FROM missing_blocks JOIN delegates ON \
     delegates.id = missing_blocks.baker WHERE missing_blocks.level >= ? AND \
     missing_blocks.level <= ?"

let respond_missing pool lo hi =
  let open Lwt.Syntax in
  let* r =
    Caqti_lwt_unix.Pool.use
      (fun (module C : Caqti_lwt.CONNECTION) ->
        C.fold missing_query List.cons (lo, hi) [])
      pool
  in
  match r with
  | Ok rows ->
      respond_json
        (Data_encoding.Json.construct
           Data_encoding.(
             list
               (tup4
                  int32
                  int32
                  Tezos_crypto.Signature.Public_key_hash.encoding
                  bool))
           rows)
  | Error e -> respond_caqti_error e

(* /timestamp/N — lower and upper levels bracketing the timestamp.  Lifted
   from teztale-server's [get_levels_at_timestamp]. *)
let timestamp_lower_query =
  Caqti_request.Infix.(Caqti_type.(int32 ->* t2 int32 int32))
    "SELECT level, MIN(timestamp) FROM blocks, (SELECT MAX(level) AS m FROM \
     blocks WHERE timestamp <= ?) WHERE level = m OR level = m + 1 GROUP BY \
     level"

let timestamp_upper_query =
  Caqti_request.Infix.(Caqti_type.(int32 ->* t2 int32 int32))
    "SELECT level, MIN(timestamp) FROM blocks, (SELECT MIN(level) AS m FROM \
     blocks WHERE timestamp >= ?) WHERE level = m OR level = m - 1 GROUP BY \
     level"

let respond_timestamp pool ts =
  let open Lwt.Syntax in
  let collect q =
    Caqti_lwt_unix.Pool.use
      (fun (module C : Caqti_lwt.CONNECTION) -> C.collect_list q ts)
      pool
  in
  let* r = collect timestamp_lower_query in
  match r with
  | Error e -> respond_caqti_error e
  | Ok lower_rows -> (
      let* rows =
        match lower_rows with
        | [] -> collect timestamp_upper_query
        | l -> Lwt.return_ok l
      in
      match rows with
      | Error e -> respond_caqti_error e
      | Ok rows ->
          let surrounding =
            match rows with
            | [] -> (None, None)
            | [((_, t) as r)] ->
                if Int32.compare ts t = -1 then (None, Some r)
                else (Some r, None)
            | ((_, t1) as a) :: ((_, t2) as b) :: _ ->
                if Int32.compare t1 t2 = -1 then (Some a, Some b)
                else (Some b, Some a)
          in
          respond_json
            (Data_encoding.Json.construct
               Lib_teztale_base.Data.surrounding_levels_encoding
               surrounding))

(* === Path parsing === *)

type route =
  | Ping
  | Head
  | Single of int32
  | Range of int32 * int32
  | Available of int32 * int32
  | Missing of int32 * int32
  | Timestamp of int32
  | Not_found

(* Parse the path component (no host, no query string). *)
let parse_path p =
  let split_dash body =
    match String.index_opt body '-' with
    | None -> None
    | Some i -> (
        let lo = String.sub body 0 i in
        let hi = String.sub body (i + 1) (String.length body - i - 1) in
        match (Int32.of_string_opt lo, Int32.of_string_opt hi) with
        | Some lo, Some hi when Int32.compare lo hi <= 0 -> Some (lo, hi)
        | _ -> None)
  in
  match p with
  | "/" | "/ping" | "/health" -> Ping
  | "/head.json" -> Head
  | _ when String.length p > 11 && String.sub p 0 11 = "/timestamp/" -> (
      let tail = String.sub p 11 (String.length p - 11) in
      match Int32.of_string_opt tail with
      | Some n -> Timestamp n
      | None -> Not_found)
  | _ when String.length p > 6 && Filename.check_suffix p ".json" -> (
      let trimmed = String.sub p 1 (String.length p - 1) in
      let no_json = Filename.chop_suffix trimmed ".json" in
      (* Try /<lo>-<hi>/available.json or /<lo>-<hi>/missing.json *)
      let try_suffix suffix mk =
        if Filename.check_suffix no_json suffix then
          let body = Filename.chop_suffix no_json suffix in
          Option.map mk (split_dash body)
        else None
      in
      match try_suffix "/available" (fun (lo, hi) -> Available (lo, hi)) with
      | Some r -> r
      | None -> (
          match try_suffix "/missing" (fun (lo, hi) -> Missing (lo, hi)) with
          | Some r -> r
          | None -> (
              match split_dash no_json with
              | Some (lo, hi) -> Range (lo, hi)
              | None -> (
                  match Int32.of_string_opt no_json with
                  | Some lvl -> Single lvl
                  | None -> Not_found))))
  | _ -> Not_found

(* === Dispatch === *)

let callback pool _conn req _body =
  let path = Uri.path (Cohttp.Request.uri req) in
  match (Cohttp.Request.meth req, path) with
  | `OPTIONS, _ ->
      Server.respond_string
        ~headers:cors_and_json_headers
        ~status:`OK
        ~body:""
        ()
  | `GET, p -> (
      match parse_path p with
      | Ping -> respond_text_ok "ok"
      | Head -> respond_head pool
      | Single lvl -> respond_level pool lvl
      | Range (lo, hi) -> respond_range pool lo hi
      | Available (lo, hi) -> respond_available pool lo hi
      | Missing (lo, hi) -> respond_missing pool lo hi
      | Timestamp ts -> respond_timestamp pool ts
      | Not_found -> respond_not_found ())
  | _ -> respond_not_found ()

let serve ~pool ~port =
  let mode = `TCP (`Port port) in
  log "JSON API listening on 0.0.0.0:%d" port ;
  Server.create ~mode (Server.make ~callback:(callback pool) ())
