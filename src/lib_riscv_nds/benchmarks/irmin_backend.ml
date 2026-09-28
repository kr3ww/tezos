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
      in
      let dt = now () -. t0 in
      (match op with
      | Read _ -> read_time := !read_time +. dt
      | Update _ -> update_time := !update_time +. dt
      | Insert _ -> insert_time := !insert_time +. dt) ;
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
