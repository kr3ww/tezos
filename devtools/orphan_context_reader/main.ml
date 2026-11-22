(*****************************************************************************)
(*                                                                           *)
(* SPDX-License-Identifier: MIT                                              *)
(* SPDX-FileCopyrightText: 2026 Nomadic Labs <contact@nomadic-labs.com>      *)
(*                                                                           *)
(*****************************************************************************)

(** Read-only tool to inspect orphan (dangling) context commits.

    It opens a brassaia / irmin-pack context store [<data_dir>/context]
    read-only, enumerates every commit object via the pack index
    ([Index.iter], filtering on the [Commit_v1] / [Commit_v2] pack kinds), and
    reports the commits whose parent set contains one of the anchor (canonical)
    context hashes provided on the command line.

    These children are typically dangling commits (resulting contexts of orphan
    blocks) that are still on disk but not reachable from any branch. A child
    that is itself one of the anchors is flagged [CANONICAL]; the others are
    flagged [ORPHAN].

    For each such child, the value stored at the given context [path] is read
    from the commit's tree and printed as hex (or reported absent). The [path]
    is the full path into the context tree; protocol data typically lives under
    [data/] (e.g. [data/cycle/292/delegate_stake_info]).

    Usage:
      dune exec devtools/orphan_context_reader/main.exe -- \
        <data_dir> <context_path> <anchor_hash> [<anchor_hash> ...]

    The store is never written to. *)

module Encoding = Tezos_context_brassaia_encoding.Context

(* Replicate the exact on-disk store definition used by the brassaia disk
   context (src/lib_context_brassaia/disk/context.ml). *)
module Store = struct
  module Maker = Brassaia_pack_unix.Maker (Encoding.Conf)
  include Maker.Make (Encoding.Schema)
end

module Hash = Encoding.Hash
module Index = Brassaia_pack_unix.Index.Make (Hash)

let hex_of_bytes b = Hex.show (Hex.of_bytes b)

(* The on-disk index value is (offset, length, kind). We only care about the
   commit kinds. *)
let is_commit_kind (kind : Brassaia_pack_unix.Pack_value.Kind.t) =
  match kind with Commit_v1 | Commit_v2 -> true | _ -> false

let enumerate_commit_hashes ~index_root ~log_size =
  let index = Index.init_exn ~readonly:true ~fresh:false ~log_size index_root in
  let commits = ref [] in
  Index.iter
    (fun key (_off, _len, kind) ->
      if is_commit_kind kind then commits := key :: !commits)
    index ;
  Index.close_exn index ;
  !commits

(* Get the parent hashes of a commit given its hash, using the high-level
   Store. Returns [None] if the commit cannot be loaded. *)
let parent_hashes repo (h : Hash.t) =
  let open Lwt_syntax in
  let* commit_opt = Store.Commit.of_hash repo h in
  match commit_opt with
  | None -> return_none
  | Some commit ->
      let parent_keys = Store.Commit.parents commit in
      (* parents are commit keys; resolve each to its hash. *)
      let* parents =
        Lwt_list.filter_map_s
          (fun pkey ->
            let* p = Store.Commit.of_key repo pkey in
            match p with
            | None -> return_none
            | Some p -> return_some (Store.Commit.hash p))
          parent_keys
      in
      return_some (commit, parents)

(* Read the bytes leaf at [path] from a commit's tree. *)
let read_value_at repo (h : Hash.t) path =
  let open Lwt_syntax in
  let* commit_opt = Store.Commit.of_hash repo h in
  match commit_opt with
  | None -> return_none
  | Some commit -> Store.Tree.find (Store.Commit.tree commit) path

let pp_hash h = Context_hash.to_b58check (Hash.to_context_hash h)

let run data_dir path anchors_b58 =
  let open Lwt_syntax in
  let context_root = Filename.concat data_dir "context" in
  (* [Brassaia_pack_unix.Index.Make.init] appends ["index"] to the root it is
     given, so the index root is the context store directory itself. *)
  let index_root = context_root in
  Format.printf "Context store: %s@." context_root ;
  (* Parse anchor hashes. *)
  let anchors =
    List.map (fun s -> (s, Context_hash.of_b58check_exn s)) anchors_b58
  in
  let anchor_set = List.map fst anchors in
  (* Enumerate all commit hashes from the index. *)
  let log_size = 2_500_000 in
  Format.printf "Enumerating commits from index...@." ;
  let commit_hashes = enumerate_commit_hashes ~index_root ~log_size in
  Format.printf
    "Found %d commit objects in index.@."
    (List.length commit_hashes) ;
  (* Open the store read-only to resolve parents and read values. *)
  let indexing_strategy = Brassaia_pack.Indexing_strategy.minimal in
  let* repo =
    Store.Repo.init
      (Brassaia_pack.config
         ~readonly:true
         ~indexing_strategy
         ~index_log_size:log_size
         context_root)
  in
  (* For each commit, check if any parent is one of the anchors. *)
  let* children =
    Lwt_list.filter_map_s
      (fun ch ->
        let* res = parent_hashes repo ch in
        match res with
        | None -> return_none
        | Some (_commit, parents) ->
            let parent_chs = List.map Hash.to_context_hash parents in
            let matching =
              List.filter_map
                (fun (b58, ch) ->
                  if List.exists (fun p -> Context_hash.equal p ch) parent_chs
                  then Some b58
                  else None)
                anchors
            in
            if matching = [] then return_none else return_some (ch, matching))
      commit_hashes
  in
  Format.printf
    "@.Commits whose parent set includes an anchor: %d@.@."
    (List.length children) ;
  let path_str = String.concat "/" path in
  let* () =
    Lwt_list.iter_s
      (fun (ch, matching) ->
        let ch_b58 = pp_hash ch in
        let kind =
          if List.mem ~equal:String.equal ch_b58 anchor_set then
            "CANONICAL (is itself an anchor)"
          else "ORPHAN"
        in
        Format.printf "Child commit: %s  [%s]@." ch_b58 kind ;
        List.iter (fun a -> Format.printf "  child of anchor: %s@." a) matching ;
        let* v = read_value_at repo ch path in
        (match v with
        | None -> Format.printf "  %s: absent@." path_str
        | Some bytes ->
            Format.printf "  %s (hex): %s@." path_str (hex_of_bytes bytes)) ;
        Format.printf "@." ;
        return_unit)
      children
  in
  let* () = Store.Repo.close repo in
  return_unit

let () =
  match Array.to_list Sys.argv with
  | _ :: data_dir :: path_str :: (_ :: _ as anchors) ->
      let path =
        String.split_on_char '/' path_str |> List.filter (fun s -> s <> "")
      in
      Lwt_main.run (run data_dir path anchors)
  | _ ->
      Format.eprintf
        "Usage: %s <data_dir> <context_path> <anchor_context_hash> \
         [<anchor_context_hash> ...]@."
        Sys.argv.(0) ;
      exit 1
