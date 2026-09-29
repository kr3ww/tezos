(*****************************************************************************)
(*                                                                           *)
(* SPDX-License-Identifier: MIT                                              *)
(* SPDX-FileCopyrightText: 2026 Functori <contact@functori.com>              *)
(* SPDX-FileCopyrightText: 2026 Nomadic Labs <contact@nomadic-labs.com>      *)
(* SPDX-FileCopyrightText: 2026 Trilitech <contact@trili.tech>               *)
(*                                                                           *)
(*****************************************************************************)

(** NDS (RISC-V new durable storage, on-disk RocksDB backend) benchmark.

    The raw key/value workload runs on database [0L]. Trace-driven workloads
    model Etherlink's temporary world-state copy with two NDS databases:
    [0L] is [/evm/world_state], [1L] is [/tmp/evm/world_state]. NDS
    operations are synchronous, so the timed loops are plain [for]/[Array.iter]
    loops; the result is only wrapped in [Lwt.return] to match
    {!Bench.BACKEND}. *)

open Bench
module D = Octez_riscv_nds_disk

let name = "NDS (on-disk / RocksDB)"

let base_db_index = 0L

let tmp_db_index = 1L

let get_ok = function
  | Ok x -> x
  | Error _ -> Stdlib.failwith "nds: unexpected invalid-argument error"

let run params w =
  let dir = Filename.concat params.base_dir "nds" in
  Utils.mkdir_p dir ;
  let repo = D.Repo.create dir in
  let r = D.Normal.Registry.create repo in
  (* Two databases: base world-state and temporary world-state. Non-trace
     workloads only use [base_db_index]. *)
  get_ok (D.Normal.Registry.resize r 1L) ;
  get_ok (D.Normal.Registry.resize r 2L) ;
  let len = Int64.of_int params.value_size in
  let has_prefix ~prefix path =
    String.length path >= String.length prefix
    && String.sub path 0 (String.length prefix) = prefix
  in
  let world_state_prefix = "/evm/world_state" in
  let tmp_world_state_prefix = "/tmp/evm/world_state" in
  let relative_to_prefix ~prefix path =
    String.sub
      path
      (String.length prefix)
      (String.length path - String.length prefix)
  in
  let db_and_key_of_path path =
    if has_prefix ~prefix:tmp_world_state_prefix path then
      let suffix = relative_to_prefix ~prefix:tmp_world_state_prefix path in
      (tmp_db_index, path_to_nds_key suffix)
    else if has_prefix ~prefix:world_state_prefix path then
      let suffix = relative_to_prefix ~prefix:world_state_prefix path in
      (base_db_index, path_to_nds_key suffix)
    else (base_db_index, path_to_nds_key path)
  in
  let set_path_on registry path size =
    let db_index, key = db_and_key_of_path path in
    get_ok (D.Normal.Database.delete registry ~db_index ~key) ;
    let value = trace_value path size in
    if Bytes.length value = 0 then
      get_ok (D.Normal.Database.set registry ~db_index ~key ~value)
    else
      let offset = ref 0 in
      while !offset < Bytes.length value do
        let len = min 512 (Bytes.length value - !offset) in
        ignore
          (get_ok
             (D.Normal.Database.write
                registry
                ~db_index
                ~key
                ~offset:(Int64.of_int !offset)
                ~value:(Bytes.sub value !offset len))) ;
        offset := !offset + len
      done
  in
  let delete_path_on registry path =
    if path = "/tmp" || path = tmp_world_state_prefix then
      get_ok (D.Normal.Registry.clear registry tmp_db_index)
    else
      let db_index, key = db_and_key_of_path path in
      get_ok (D.Normal.Database.delete registry ~db_index ~key)
  in
  let populate_and_commit () =
    (* Populate. *)
    let t0 = now () in
    if w.initial_values <> [] then
      List.iter (fun (path, size) -> set_path_on r path size) w.initial_values
    else
      for i = 0 to w.n_populate - 1 do
        get_ok
          (D.Normal.Database.set
             r
             ~db_index:base_db_index
             ~key:w.keys.(i)
             ~value:w.insert_values.(i))
      done ;
    let populate_time = now () -. t0 in
    (* Commit. *)
    let t0 = now () in
    let commit_id = D.Normal.Registry.commit r in
    let commit_time = now () -. t0 in
    write_prepared_metadata dir params commit_id ;
    (populate_time, commit_time, commit_id)
  in
  let populate_time, commit_time, commit_id =
    if params.reuse_prepared then (0., 0., read_prepared_metadata dir params)
    else populate_and_commit ()
  in
  if params.prepare_only then
    Lwt.return
      (empty_result
         ~backend:name
         ~root_hash:commit_id
         ~populate_time
         ~commit_time)
  else
    (* Check out fresh (initial working state). *)
    let last_hash = ref commit_id in
    let t0 = now () in
    let r = ref (D.Normal.Registry.checkout repo !last_hash) in
    let checkout_time = now () -. t0 in
    (* Timed phase, block by block. Each block optionally checks out the
     committed context, applies its operations, then finalizes with either a
     commit (persist to disk, RPC-node style) or an in-memory root hash. *)
    let read_time = ref 0. and update_time = ref 0. and insert_time = ref 0. in
    let root_hash_time = ref 0. and n_root_hashes = ref 0 in
    let commit_loop_time = ref 0. and n_commits = ref 0 in
    let checkout_loop_time = ref 0. and n_checkouts = ref 0 in
    let apply_trace_op op =
      match op with
      | Store_has path ->
          let db_index, key = db_and_key_of_path path in
          ignore (get_ok (D.Normal.Database.exists !r ~db_index ~key))
      | Store_read (path, size)
      | Store_read_all (path, size)
      | Store_read_slice (path, size) ->
          let db_index, key = db_and_key_of_path path in
          ignore
            (D.Normal.Database.read
               !r
               ~db_index
               ~key
               ~offset:0L
               ~len:(Int64.of_int size))
      | Store_value_size path ->
          let db_index, key = db_and_key_of_path path in
          ignore (D.Normal.Database.value_length !r ~db_index ~key)
      | Store_write (path, size) | Store_write_all (path, size) ->
          set_path_on !r path size
      | Store_delete path -> delete_path_on !r path
      | Store_copy
          {from_path = "/evm/world_state"; to_path = "/tmp/evm/world_state"} ->
          get_ok
            (D.Normal.Registry.copy_database
               !r
               ~src:base_db_index
               ~dst:tmp_db_index)
      | Store_copy {from_path; to_path} ->
          Stdlib.failwith
            (Printf.sprintf
               "nds: unsupported trace Store_copy %s -> %s"
               from_path
               to_path)
      | Store_move
          {from_path = "/tmp/evm/world_state"; to_path = "/evm/world_state"} ->
          get_ok
            (D.Normal.Registry.move_database
               !r
               ~src:tmp_db_index
               ~dst:base_db_index)
      | Store_move {from_path; to_path} ->
          Stdlib.failwith
            (Printf.sprintf
               "nds: unsupported trace Store_move %s -> %s"
               from_path
               to_path)
      | Store_get_hash _path -> ignore (D.Normal.Registry.hash !r : bytes)
    in
    let apply_op op =
      let t0 = now () in
      (match op with
      | Read idx ->
          ignore
            (get_ok
               (D.Normal.Database.read
                  !r
                  ~db_index:base_db_index
                  ~key:w.keys.(idx)
                  ~offset:0L
                  ~len))
      | Update idx ->
          get_ok
            (D.Normal.Database.set
               !r
               ~db_index:base_db_index
               ~key:w.keys.(idx)
               ~value:w.update_values.(idx))
      | Insert idx ->
          get_ok
            (D.Normal.Database.set
               !r
               ~db_index:base_db_index
               ~key:w.keys.(idx)
               ~value:w.insert_values.(idx))
      | Trace op -> apply_trace_op op) ;
      let dt = now () -. t0 in
      match op with
      | Read _ -> read_time := !read_time +. dt
      | Update _ -> update_time := !update_time +. dt
      | Insert _ -> insert_time := !insert_time +. dt
      | Trace op ->
          if trace_op_is_read op then read_time := !read_time +. dt
          else update_time := !update_time +. dt
    in
    let checkout_block () =
      let t0 = now () in
      r := D.Normal.Registry.checkout repo !last_hash ;
      checkout_loop_time := !checkout_loop_time +. (now () -. t0) ;
      incr n_checkouts
    in
    let finalize_block () =
      if params.commit_per_block then (
        let t0 = now () in
        last_hash := D.Normal.Registry.commit !r ;
        commit_loop_time := !commit_loop_time +. (now () -. t0) ;
        incr n_commits)
      else
        let t0 = now () in
        ignore (D.Normal.Registry.hash !r : bytes) ;
        root_hash_time := !root_hash_time +. (now () -. t0) ;
        incr n_root_hashes
    in
    let n = Array.length w.ops in
    let every = commit_interval_ops params in
    let block_size = if every > 0 then every else n in
    let block_start = ref 0 in
    while !block_start < n do
      let block_end = min (!block_start + block_size) n in
      if params.checkout_per_block then checkout_block () ;
      for i = !block_start to block_end - 1 do
        apply_op w.ops.(i)
      done ;
      finalize_block () ;
      block_start := block_end
    done ;
    (* Final root hash for display, reflecting the end state (untimed). *)
    let root_hash = D.Normal.Registry.hash !r in
    Lwt.return
      {
        backend = name;
        root_hash;
        populate_time;
        commit_time;
        checkout_time;
        read_time = !read_time;
        update_time = !update_time;
        insert_time = !insert_time;
        n_root_hashes = !n_root_hashes;
        root_hash_time = !root_hash_time;
        n_commits = !n_commits;
        commit_loop_time = !commit_loop_time;
        n_checkouts = !n_checkouts;
        checkout_loop_time = !checkout_loop_time;
      }
