(*****************************************************************************)
(*                                                                           *)
(* SPDX-License-Identifier: MIT                                              *)
(* SPDX-FileCopyrightText: 2026 Nomadic Labs <contact@nomadic-labs.com>      *)
(*                                                                           *)
(*****************************************************************************)

(** SQLite persistence layer (teztale-compatible schema).

    Schema and statements are intentionally identical to those used by
    [teztale-server] so the existing teztale JSON API
    ({!Lib_teztale_server.Exporter}, served by {!Server}) reads the data
    exactly as it expects.  Two responsibilities live here:

    - bootstrap: open the connection pool, run CREATE TABLE / CREATE INDEX,
      insert the single self-row in [nodes];
    - typed writers for every table our ingest path populates
      (blocks, operations, endorsing_rights, cycles, missing_blocks, ...).

    Retention (the [prune_*] family) lives in
    {!Lib_teztale_server.Retention} so it can be reused by [teztale-server]. *)

(* === Connection pool === *)

type t = (Caqti_lwt.connection, Caqti_error.t) Caqti_lwt_unix.Pool.t

(* === Schema bootstrap ===

   Both the placeholder-substitution env and the full CREATE TABLE /
   CREATE INDEX list live in [Lib_teztale_server.Sql_requests], so the
   schema cannot drift between this binary and [teztale-server-bin]. *)

let exec_statement (module C : Caqti_lwt.CONNECTION) stmt =
  let q = Caqti_request.Infix.(Caqti_type.(unit ->. unit)) stmt in
  C.exec q ()

let ensure_schema (pool : t) =
  let open Lwt_syntax in
  Caqti_lwt_unix.Pool.use
    (fun conn ->
      let rec go = function
        | [] -> Lwt.return_ok ()
        | s :: rest -> (
            let* r = exec_statement conn s in
            match r with Error _ as e -> Lwt.return e | Ok () -> go rest)
      in
      go Sql_requests.create_tables)
    pool

(* Shorthand for [Lib_teztale_server.Sql_requests.Type] — same custom
   Caqti type encoders as teztale-server (block_hash, operation_hash,
   public_key_hash, time_protocol, ...). *)
module Type = Sql_requests.Type

(* === Self-node insertion === *)

let ensure_self_node (pool : t) ~name =
  Caqti_lwt_unix.Pool.use
    (fun (module C : Caqti_lwt.CONNECTION) ->
      C.exec Sql_requests.maybe_insert_source name)
    pool

(* === Rights writers (delegates, endorsing_rights, cycles) === *)

let insert_delegate pool pkh =
  Caqti_lwt_unix.Pool.use
    (fun (module C : Caqti_lwt.CONNECTION) ->
      C.exec Sql_requests.maybe_insert_delegate pkh)
    pool

let insert_endorsing_right pool ~level ~delegate_pkh ~first_slot
    ~endorsing_power =
  Caqti_lwt_unix.Pool.use
    (fun (module C : Caqti_lwt.CONNECTION) ->
      C.exec
        Sql_requests.maybe_insert_attesting_right
        (level, first_slot, endorsing_power, delegate_pkh))
    pool

let insert_cycle pool ~cycle ~start_level ~size =
  Caqti_lwt_unix.Pool.use
    (fun (module C : Caqti_lwt.CONNECTION) ->
      C.exec Sql_requests.maybe_insert_cycle (cycle, start_level, size))
    pool

(* === Block + consensus-op writers === *)

(* [Sql_requests.maybe_insert_block] joins on [delegates.address = ?] for the
   baker pkh; if that pkh isn't yet in delegates the SELECT yields zero rows
   and the INSERT is a no-op.  We rely on this to silently skip blocks whose
   rights haven't been fetched yet — a future ingest at the same level will
   retry the insert once the delegate row exists. *)
let insert_block pool ~level ~timestamp ~hash ~round ~predecessor ~baker_pkh =
  Caqti_lwt_unix.Pool.use
    (fun (module C : Caqti_lwt.CONNECTION) ->
      C.exec
        Sql_requests.maybe_insert_block
        ((level, timestamp, hash, round), (predecessor, baker_pkh)))
    pool

let maybe_insert_block_reception =
  Caqti_request.Infix.(
    Caqti_type.(t4 string string Type.block_hash string ->. unit))
    "INSERT INTO blocks_reception (application_timestamp, \
     validation_timestamp, block, source) SELECT ?, ?, blocks.id, nodes.id \
     FROM blocks, nodes WHERE blocks.hash = ? AND nodes.name = ? ON CONFLICT \
     DO NOTHING"

let insert_block_reception pool ~iso_timestamp ~block_hash ~source =
  Caqti_lwt_unix.Pool.use
    (fun (module C : Caqti_lwt.CONNECTION) ->
      C.exec
        maybe_insert_block_reception
        (iso_timestamp, iso_timestamp, block_hash, source))
    pool

(* Consensus operation insertion.  The operation's [endorser] FK is resolved
   from [delegates.address = ?] (the endorser pkh that we look up via
   [Rights.endorser]).  For aggregated operations [endorser] is an arbitrary
   representative (the first-committee-slot's delegate), [is_aggregated]
   is TRUE, and the full committee goes into [aggregated_operations] via
   {!insert_aggregated_operation}. *)
let maybe_insert_operation =
  Caqti_request.Infix.(
    Caqti_type.(
      t2
        (t4 int32 Type.operation_hash bool (option int32))
        (t2 Type.public_key_hash bool)
      ->. unit))
    "INSERT INTO operations (level, hash, endorsement, endorser, round, \
     is_aggregated) SELECT $1, $2, $3, delegates.id, $4, $6 FROM delegates \
     WHERE delegates.address = $5 ON CONFLICT DO NOTHING"

let insert_operation pool ~level ~hash ~endorsement ~round ~endorser_pkh
    ~is_aggregated =
  Caqti_lwt_unix.Pool.use
    (fun (module C : Caqti_lwt.CONNECTION) ->
      C.exec
        maybe_insert_operation
        ((level, hash, endorsement, round), (endorser_pkh, is_aggregated)))
    pool

let maybe_insert_operation_reception =
  Caqti_request.Infix.(
    Caqti_type.(t3 string Type.operation_hash string ->. unit))
    "INSERT INTO operations_reception (timestamp, operation, source, errors) \
     SELECT ?, operations.id, nodes.id, NULL FROM operations, nodes WHERE \
     operations.hash = ? AND nodes.name = ? ON CONFLICT DO NOTHING"

let insert_operation_reception pool ~iso_timestamp ~op_hash ~source =
  Caqti_lwt_unix.Pool.use
    (fun (module C : Caqti_lwt.CONNECTION) ->
      C.exec maybe_insert_operation_reception (iso_timestamp, op_hash, source))
    pool

let maybe_insert_operation_inclusion =
  Caqti_request.Infix.(
    Caqti_type.(t2 Type.block_hash Type.operation_hash ->. unit))
    "INSERT INTO operations_inclusion (block, operation) SELECT blocks.id, \
     operations.id FROM blocks, operations WHERE blocks.hash = ? AND \
     operations.hash = ? ON CONFLICT DO NOTHING"

let insert_operation_inclusion pool ~block_hash ~op_hash =
  Caqti_lwt_unix.Pool.use
    (fun (module C : Caqti_lwt.CONNECTION) ->
      C.exec maybe_insert_operation_inclusion (block_hash, op_hash))
    pool

(* One row per committee member of an aggregated consensus op. *)
let insert_aggregated_operation pool ~op_hash ~delegate_pkh =
  Caqti_lwt_unix.Pool.use
    (fun (module C : Caqti_lwt.CONNECTION) ->
      C.exec
        Sql_requests.insert_aggregated_operation_delegate
        (op_hash, delegate_pkh))
    pool

(* === Missing-block detection ===

   Both statements are lifted verbatim from
   [lib_teztale_server.Sql_requests]; see comments there.  We re-bind them
   into thin wrappers for symmetry with the other Db writers. *)

let insert_missing_block pool ~source ~level ~round ~baker_pkh =
  Caqti_lwt_unix.Pool.use
    (fun (module C : Caqti_lwt.CONNECTION) ->
      C.exec Sql_requests.insert_missing_block (source, level, round, baker_pkh))
    pool

let delete_missing_block pool ~source ~level ~round =
  Caqti_lwt_unix.Pool.use
    (fun (module C : Caqti_lwt.CONNECTION) ->
      C.exec Sql_requests.delete_missing_block (source, level, round))
    pool

(* === Top-level init === *)

let init ~uri ~self_node_name =
  let open Lwt_result_syntax in
  let*? pool =
    Caqti_lwt_unix.connect_pool ~env:Sql_requests.env (Uri.of_string uri)
  in
  let* () = ensure_schema pool in
  let* () = ensure_self_node pool ~name:self_node_name in
  return pool
