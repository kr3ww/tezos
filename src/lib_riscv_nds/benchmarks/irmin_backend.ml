(*****************************************************************************)
(*                                                                           *)
(* SPDX-License-Identifier: MIT                                              *)
(* SPDX-FileCopyrightText: 2026 Functori <contact@functori.com>              *)
(* SPDX-FileCopyrightText: 2026 Nomadic Labs <contact@nomadic-labs.com>      *)
(* SPDX-FileCopyrightText: 2026 Trilitech <contact@trili.tech>               *)
(*                                                                           *)
(*****************************************************************************)

(** Irmin (irmin-pack) benchmark, mirroring {!Nds_backend}.

    The "single database" is a single flat Irmin tree: keys are stored at
    path [\[key\]] and values are the raw bytes. The working tree is held in
    a [tree ref] and mutated in place (Irmin trees are immutable, so each
    write rebinds the ref). Commit/checkout go through {!Irmin_context}.

    Irmin's API is [Lwt]-based; to keep the 1M-op loops stack-safe we insert
    a periodic {!Lwt.pause} so the bind chain does not grow without bound. *)

open Bench
module Ctx = Irmin_context

let name = "Irmin (irmin-pack)"

(* Cache size for the Irmin LRU. This is the default used by the rollup
   node, kept here so the comparison reflects production settings. *)
let cache_size = 100_000

(* Insert a pause every [pause_every] iterations to bound the Lwt bind
   chain depth (and hence the OCaml stack) on the large op loops. *)
let pause_every = 0xFFF

let chunk_size = 512

let int64_bytes i = Data_encoding.Binary.to_bytes_exn Data_encoding.int64 i

let irmin_empty_vector () =
  Irmin_context.Tree.add
    (Irmin_context.Tree.empty ())
    ["length"]
    (int64_bytes 0L)

let irmin_set_vector tree key bytes =
  let open Lwt_syntax in
  let* vector = irmin_empty_vector () in
  let* vector =
    Irmin_context.Tree.add
      vector
      ["length"]
      (int64_bytes (Int64.of_int (Bytes.length bytes)))
  in
  let rec add_chunks vector offset index =
    if offset >= Bytes.length bytes then Lwt.return vector
    else
      let len = min chunk_size (Bytes.length bytes - offset) in
      let chunk = Bytes.sub bytes offset len in
      let* vector =
        Irmin_context.Tree.add vector ["contents"; string_of_int index] chunk
      in
      add_chunks vector (offset + len) (index + 1)
  in
  let* vector = add_chunks vector 0 0 in
  Irmin_context.Tree.add_tree tree (key @ ["@"]) vector

let irmin_vector_length vector =
  let open Lwt_syntax in
  let+ len_bytes = Irmin_context.Tree.find vector ["length"] in
  match len_bytes with
  | Some len_bytes ->
      Int64.to_int
        (Data_encoding.Binary.of_bytes_exn Data_encoding.int64 len_bytes)
  | None -> 0

let irmin_get_vector tree key = Irmin_context.Tree.find_tree tree (key @ ["@"])

let irmin_read_vector tree key size =
  let open Lwt_syntax in
  let* vector = irmin_get_vector tree key in
  match vector with
  | None -> Lwt.return_unit
  | Some vector ->
      let* len = irmin_vector_length vector in
      let to_read = if size = 0 then len else min size len in
      let rec loop offset index =
        if offset >= to_read then Lwt.return_unit
        else
          let* _chunk =
            Irmin_context.Tree.find vector ["contents"; string_of_int index]
          in
          loop (offset + chunk_size) (index + 1)
      in
      loop 0 0

let run params w =
  let open Lwt_syntax in
  let dir = Filename.concat params.base_dir "irmin" in
  (* irmin-pack creates the store directory itself and rejects a
     pre-existing (empty) one with [Invalid_layout], so only ensure the
     parent exists. *)
  Utils.mkdir_p params.base_dir ;
  let* index =
    let* res = Ctx.load ~cache_size Access_mode.Read_write dir in
    match res with
    | Ok index -> Lwt.return index
    | Error _ -> Lwt.fail_with "irmin: could not load context"
  in
  (* Precompute the [string list] keys once (untimed). *)
  let keys = Array.map (fun k -> [Bytes.to_string k]) w.keys in
  let populate_and_commit () =
    (* Populate. *)
    let st = ref (Ctx.Tree.empty ()) in
    let t0 = now () in
    let* () =
      if w.initial_values <> [] then
        Lwt_list.iter_s
          (fun (path, size) ->
            let* tree =
              irmin_set_vector
                !st
                (path_to_irmin_key path)
                (trace_value path size)
            in
            st := tree ;
            Lwt.return_unit)
          w.initial_values
      else
        let rec loop i =
          if i >= w.n_populate then Lwt.return_unit
          else
            let* tree = Ctx.Tree.add !st keys.(i) w.insert_values.(i) in
            st := tree ;
            if i land pause_every = 0 then
              let* () = Lwt.pause () in
              loop (i + 1)
            else loop (i + 1)
        in
        loop 0
    in
    let populate_time = now () -. t0 in
    (* Commit the working tree directly. *)
    let t0 = now () in
    let ctxt = {Context_sigs.index; state = st} in
    let* hash = Ctx.commit ctxt in
    let commit_time = now () -. t0 in
    let context_hash = Ctx.context_hash_of_hash hash in
    let encoded_hash =
      Data_encoding.Binary.to_bytes_exn
        Smart_rollup_context_hash.encoding
        context_hash
    in
    write_prepared_metadata dir params encoded_hash ;
    Lwt.return (populate_time, commit_time, hash)
  in
  let* populate_time, commit_time, hash =
    if params.reuse_prepared then
      Lwt.return
        (let encoded_hash = read_prepared_metadata dir params in
         let context_hash =
           Data_encoding.Binary.of_bytes_exn
             Smart_rollup_context_hash.encoding
             encoded_hash
         in
         (0., 0., Ctx.hash_of_context_hash context_hash))
    else populate_and_commit ()
  in
  if params.prepare_only then
    let* () = Ctx.close index in
    Lwt.return
      (empty_result
         ~backend:name
         ~root_hash:
           (Data_encoding.Binary.to_bytes_exn
              Smart_rollup_context_hash.encoding
              (Ctx.context_hash_of_hash hash))
         ~populate_time
         ~commit_time)
  else
    (* Check out fresh (initial working state); the returned context holds a
     fresh working ref. *)
    let last_hash = ref hash in
    let t0 = now () in
    let* checked_out = Ctx.checkout index !last_hash in
    let ctxt =
      match checked_out with
      | Some ctxt -> ctxt
      | None -> Stdlib.failwith "irmin: checkout returned None"
    in
    let checkout_time = now () -. t0 in
    let st = ctxt.Context_sigs.state in
    (* Timed phase, block by block. Each block optionally checks out the
     committed context, applies its operations, then finalizes with either a
     commit (persist to disk, RPC-node style) or an in-memory root hash
     ([Ctx.Tree.hash] is synchronous; [Ctx.commit] is not). *)
    let read_time = ref 0. and update_time = ref 0. and insert_time = ref 0. in
    let root_hash_time = ref 0. and n_root_hashes = ref 0 in
    let commit_loop_time = ref 0. and n_commits = ref 0 in
    let checkout_loop_time = ref 0. and n_checkouts = ref 0 in
    let apply_trace_op = function
      | Store_has path ->
          let key = path_to_irmin_key path in
          let* _value_exists = Ctx.Tree.mem_tree !st (key @ ["@"]) in
          let* _num_subtrees = Ctx.Tree.length !st key in
          Lwt.return_unit
      | Store_read (path, size)
      | Store_read_all (path, size)
      | Store_read_slice (path, size) ->
          irmin_read_vector !st (path_to_irmin_key path) size
      | Store_value_size path -> (
          let* vector = irmin_get_vector !st (path_to_irmin_key path) in
          match vector with
          | None -> Lwt.return_unit
          | Some vector ->
              let* _ = irmin_vector_length vector in
              Lwt.return_unit)
      | Store_write (path, size) | Store_write_all (path, size) ->
          let* tree =
            irmin_set_vector
              !st
              (path_to_irmin_key path)
              (trace_value path size)
          in
          st := tree ;
          Lwt.return_unit
      | Store_delete path ->
          let* tree = Ctx.Tree.remove !st (path_to_irmin_key path) in
          st := tree ;
          Lwt.return_unit
      | Store_copy {from_path; to_path} -> (
          let* subtree = Ctx.Tree.find_tree !st (path_to_irmin_key from_path) in
          match subtree with
          | None -> Lwt.return_unit
          | Some subtree ->
              let* tree =
                Ctx.Tree.add_tree !st (path_to_irmin_key to_path) subtree
              in
              st := tree ;
              Lwt.return_unit)
      | Store_move {from_path; to_path} -> (
          let* subtree = Ctx.Tree.find_tree !st (path_to_irmin_key from_path) in
          match subtree with
          | None -> Lwt.return_unit
          | Some subtree ->
              let* tree =
                Ctx.Tree.add_tree !st (path_to_irmin_key to_path) subtree
              in
              let* tree = Ctx.Tree.remove tree (path_to_irmin_key from_path) in
              st := tree ;
              Lwt.return_unit)
      | Store_get_hash path ->
          let* subtree = Ctx.Tree.find_tree !st (path_to_irmin_key path) in
          Option.iter
            (fun tree -> ignore (Ctx.Tree.hash tree : Context_hash.t))
            subtree ;
          Lwt.return_unit
    in
    let apply_op k =
      let op = w.ops.(k) in
      let t0 = now () in
      let* () =
        match op with
        | Read idx ->
            let* _ = Ctx.Tree.find !st keys.(idx) in
            Lwt.return_unit
        | Update idx ->
            let* tree = Ctx.Tree.add !st keys.(idx) w.update_values.(idx) in
            st := tree ;
            Lwt.return_unit
        | Insert idx ->
            let* tree = Ctx.Tree.add !st keys.(idx) w.insert_values.(idx) in
            st := tree ;
            Lwt.return_unit
        | Trace op -> apply_trace_op op
      in
      let dt = now () -. t0 in
      (match op with
      | Read _ -> read_time := !read_time +. dt
      | Update _ -> update_time := !update_time +. dt
      | Insert _ -> insert_time := !insert_time +. dt
      | Trace op ->
          if trace_op_is_read op then read_time := !read_time +. dt
          else update_time := !update_time +. dt) ;
      Lwt.return_unit
    in
    let checkout_block () =
      let t0 = now () in
      let* checked_out = Ctx.checkout index !last_hash in
      (match checked_out with
      | Some ctxt -> st := !(ctxt.Context_sigs.state)
      | None -> Stdlib.failwith "irmin: block checkout returned None") ;
      checkout_loop_time := !checkout_loop_time +. (now () -. t0) ;
      incr n_checkouts ;
      Lwt.return_unit
    in
    let finalize_block () =
      if params.commit_per_block then (
        let t0 = now () in
        let ctxt = {Context_sigs.index; state = st} in
        let* h = Ctx.commit ctxt in
        last_hash := h ;
        commit_loop_time := !commit_loop_time +. (now () -. t0) ;
        incr n_commits ;
        Lwt.return_unit)
      else
        let t0 = now () in
        ignore (Ctx.Tree.hash !st : Context_hash.t) ;
        root_hash_time := !root_hash_time +. (now () -. t0) ;
        incr n_root_hashes ;
        Lwt.return_unit
    in
    let n = Array.length w.ops in
    let every = commit_interval_ops params in
    let block_size = if every > 0 then every else n in
    let* () =
      let rec ops_loop k stop =
        if k >= stop then Lwt.return_unit
        else
          let* () = apply_op k in
          if k land pause_every = 0 then
            let* () = Lwt.pause () in
            ops_loop (k + 1) stop
          else ops_loop (k + 1) stop
      in
      let rec block_loop start =
        if start >= n then Lwt.return_unit
        else
          let stop = min (start + block_size) n in
          let* () =
            if params.checkout_per_block then checkout_block ()
            else Lwt.return_unit
          in
          let* () = ops_loop start stop in
          let* () = finalize_block () in
          block_loop stop
      in
      block_loop 0
    in
    (* Final root hash for display, reflecting the end state (untimed). *)
    let root_hash = Context_hash.to_bytes (Ctx.Tree.hash !st) in
    let* () = Ctx.close index in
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
