(*****************************************************************************)
(*                                                                           *)
(* SPDX-License-Identifier: MIT                                              *)
(* Copyright (c) 2025 Nomadic Labs, <contact@nomadic-labs.com>               *)
(* Copyright (c) 2025 Functori,     <contact@functori.com>                   *)
(*                                                                           *)
(*****************************************************************************)

[@@@warning "-a"]

open Lwt.Infix
module Hashtbl = Stdlib.Hashtbl

let verbose = false

module Proof_capture = struct
  type child_kind = [`Node of Context_hash.t | `Value of Context_hash.t]

  type visit =
    | VBlob of {hash : Context_hash.t; data : bytes option}
    | VNode of {
        hash : Context_hash.t;
        children : (string * child_kind) list; (* keep kinds *)
        seen : string list;
      }

  type t = {visits : (string list, visit) Hashtbl.t}

  let current : t option ref = ref None

  let pp_child_kind fmt = function
    | `Node hash -> Format.fprintf fmt "Node %a@." Context_hash.pp hash
    | `Value hash -> Format.fprintf fmt "Value %a@." Context_hash.pp hash

  let pp_visit_map (visits : (string list, visit) Hashtbl.t) =
    if verbose then (
      let entries = Hashtbl.to_seq visits |> List.of_seq in
      let entries = List.sort (fun (k1, _) (k2, _) -> compare k1 k2) entries in
      Format.eprintf "[pp-ing_visit_map]=====@." ;
      List.iter
        (fun (path, visit) ->
          let path_str = String.concat "/" path in
          match visit with
          | VBlob {hash; data} ->
              Format.eprintf
                "PATH:[%s] -> VBlob : %a (data=%s)@."
                path_str
                Context_hash.pp
                hash
                (if Option.is_some data then "Some" else "None")
          | VNode {hash; children; seen} ->
              Format.eprintf
                "PATH:[%s] -> VNode : %a@."
                path_str
                Context_hash.pp
                hash ;
              List.iter
                (fun (s, kd) ->
                  Format.eprintf
                    ">     child %s (seen? %b)-> %a@."
                    s
                    (List.mem ~equal:String.equal s seen)
                    pp_child_kind
                    kd)
                children)
        entries ;
      Format.eprintf "[pp-ed_visit_map]=====@.")

  let pp_visit_map_opt () = ()
  (*
    if verbose then
      match !current with None -> () | Some t -> pp_visit_map t.visits
*)

  let begin_ () =
    let t = {visits = Hashtbl.create 4096} in
    current := Some t ;
    t

  let finish () =
    match !current with
    | None -> None
    | Some t ->
        current := None ;
        pp_visit_map t.visits ;
        Some t

  let active () = Option.is_some !current

  let mark_seen ~path ~label =
    match !current with
    | None -> ()
    | Some t -> (
        match Hashtbl.find_opt t.visits path with
        | Some (VNode v) ->
            if not (List.exists (String.equal label) v.seen) then (
              if verbose then
                Format.eprintf
                  "Visits.replace path %s + VNode@."
                  (String.concat "/" path) ;
              Hashtbl.replace
                t.visits
                path
                (VNode {v with seen = label :: v.seen}))
        | _ -> ())

  let rec mark_seen_rec path =
    (match List.rev path with
    | [] -> ()
    | label :: rev_path ->
        let path = List.rev rev_path in
        mark_seen ~path ~label ;
        mark_seen_rec path) ;
    pp_visit_map_opt ()

  let record_node ~__LOC__ ~path ~hash ~children =
    if verbose then
      Format.eprintf
        "[PROOF_CAPTURE: %s] record node at path %S with hash %a and children \
         %s@."
        __LOC__
        (String.concat "/" path)
        Context_hash.pp
        hash
        (String.concat ", " (List.map fst children)) ;
    pp_visit_map_opt () ;
    match !current with
    | Some t when Hashtbl.mem t.visits path = false ->
        let children =
          List.sort (fun (a, _) (b, _) -> String.compare a b) children
        in
        let seen =
          match Hashtbl.find_opt t.visits path with
          | Some (VNode v) -> v.seen
          | _ -> []
        in
        if verbose then
          Format.eprintf
            "Visits.replace path %s + VNode 1@."
            (String.concat "/" path) ;
        Hashtbl.replace t.visits path (VNode {hash; children; seen}) ;
        mark_seen_rec path
    | _ -> ()

  let record_blob ~__LOC__ ~path ~hash ~data =
    if verbose then
      Format.eprintf
        "[PROOF_CAPTURE: %s] record blob at path %S with hash %a and data %s@."
        __LOC__
        (String.concat "/" path)
        Context_hash.pp
        hash
        (if Option.is_some data then "Some" else "None") ;
    pp_visit_map_opt () ;
    match !current with
    | None -> ()
    | Some t -> (
        match Hashtbl.find_opt t.visits path with
        | Some (VBlob {hash = _; data = Some _} | VNode _) ->
            (* Keep the one with Some data, if any. *)
            ()
        | _ ->
            if verbose then
              Format.eprintf
                "Visits.replace path %s + Blob@."
                (String.concat "/" path) ;
            Hashtbl.replace t.visits path (VBlob {hash; data}) ;
            mark_seen_rec path)

  let mark_seen ~path ~label =
    pp_visit_map_opt () ;
    mark_seen ~path ~label

  let find_path_for_node_hash (h : Context_hash.t) : string list option =
    match !current with
    | None -> None
    | Some t -> (
        Hashtbl.to_seq t.visits
        |> Seq.filter_map (fun (p, v) ->
               match v with
               | VNode {hash; _} when Context_hash.equal hash h -> Some p
               | _ -> None)
        |> fun seq ->
        match seq () with Seq.Nil -> None | Seq.Cons (p, _) -> Some p)
end

open Tezos_context_encoding.Context

module type DB = Irmin.Generic_key.S with module Schema = Schema

(* Minimal config functor (dup of context.ml; consider dedup later). *)
module Make_config (Conf : Conf) = struct
  let equal_config = Tezos_context_sigs.Config.equal

  let config _ =
    Tezos_context_sigs.Config.v
      ~entries:Conf.entries
      ~stable_hash:Conf.stable_hash
      ~inode_child_order:Conf.inode_child_order
end

(* Raw tree representation (dup of context.ml; consider dedup later). *)
type raw = [`Value of bytes | `Tree of raw String.Map.t]

(* Encoding for [raw] (dup of context.ml; consider dedup later). *)
let raw_encoding : raw Data_encoding.t =
  let open Data_encoding in
  mu "Tree.raw" (fun encoding ->
      let map_encoding =
        conv
          String.Map.bindings
          (fun bindings -> String.Map.of_seq (List.to_seq bindings))
          (list (tup2 string encoding))
      in
      union
        [
          case
            ~title:"tree"
            (Tag 0)
            map_encoding
            (function `Tree t -> Some t | `Value _ -> None)
            (fun t -> `Tree t);
          case
            ~title:"value"
            (Tag 1)
            bytes
            (function `Value v -> Some v | `Tree _ -> None)
            (fun v -> `Value v);
        ])

module Make_tree_ng (Conf : Tezos_context_encoding.Context.Conf) (Store : DB) =
struct
  let foo = ""
end

(* Instrumented tree functor (extends the one in context.ml). *)
module Make_tree (Conf : Tezos_context_encoding.Context.Conf) (Store : DB) =
struct
  include Store.Tree
  include Make_config (Conf)
  module Hashtbl = Stdlib.Hashtbl

  let pp = Irmin.Type.pp Store.tree_t

  let empty _ = Store.Tree.empty ()

  let equal = Irmin.Type.(unstage (equal Store.tree_t))

  let is_empty t = equal (Store.Tree.empty ()) t

  let hash t = Hash.to_context_hash (Store.Tree.hash t)

  let add t k v = Store.Tree.add t k v

  let kind t =
    match Store.Tree.destruct t with `Contents _ -> `Value | `Node _ -> `Tree

  exception Context_dangling_hash of string

  (* -------- absolute-path tracking for subtree handles -------- *)

  (* We record proof paths using absolute paths under the proof root.
     Irmin operations on a subtree are relative to that subtree's root.
     To reconcile both, map each subtree value (by its Merkle hash) to
     its absolute base path under the proof root. *)
  module Base_path = struct
    module TreeTbl = Hashtbl.Make (struct
      type t = Store.tree

      let equal (a : t) (b : t) = a == b (* physical identity *)

      let hash (x : t) = Hashtbl.hash x (* hash of OCaml address *)
    end)

    let tbl : string list TreeTbl.t = TreeTbl.create 4096

    let get_opt (t : Store.tree) : string list option = TreeTbl.find_opt tbl t

    let get (t : Store.tree) : string list =
      match get_opt t with
      | Some p -> p
      | None -> (
          if verbose then
            Format.eprintf
              "[Base_path] get path of tree whose hash is %a not found. \
               returning []@."
              Context_hash.pp
              (Store.Tree.hash t |> Hash.to_context_hash) ;
          (* Fallback: try to recover the absolute base path by the node hash
             seen earlier. *)
          let h = Hash.to_context_hash (Store.Tree.hash t) in
          match Proof_capture.find_path_for_node_hash h with
          | Some p ->
              if verbose then
                Format.eprintf "[Base_path] Got from Proof_capture@." ;
              TreeTbl.replace tbl t p ;
              (* cache for next time *)
              p
          | None ->
              if verbose then
                Format.eprintf "[Base_path] Not found in Proof_capture@." ;
              [])

    let set (t : Store.tree) (abs : string list) : unit =
      TreeTbl.replace tbl t abs

    let clear () = TreeTbl.reset tbl
  end

  let ctx_hash_of_tree (t : Store.tree) : Context_hash.t =
    Hash.to_context_hash (Store.Tree.hash t)

  (* -------- instrumented helpers -------- *)

  (* List immediate children under [local_path] of [t] (relative to [t]),
     record the current node and its children at the absolute path
     (Base_path.get t @ local_path), and return (label * subtree) list.

     Also pre-register each child's absolute base path so that subsequent calls
     on a subtree handle can reconstruct the absolute path correctly. *)
  let list_and_record (t : Store.tree) (local_path : string list) :
      (string * Store.tree) list Lwt.t =
    let abs_base = Base_path.get t in
    let abs_path = abs_base @ local_path in
    Lwt.catch
      (fun () ->
        Store.Tree.list ~cache:true t local_path >>= fun children ->
        let kids_with_hashes =
          List.map
            (fun (lbl, sub) ->
              let h = ctx_hash_of_tree sub in
              let kind =
                match Store.Tree.destruct sub with
                | `Contents _ -> (`Value h : Proof_capture.child_kind)
                | `Node _ -> (`Node h : Proof_capture.child_kind)
              in
              Base_path.set sub (abs_path @ [lbl]) ;
              (lbl, kind, sub))
            children
        in
        (* cross-check hashes *)
        List.iter
          (fun (lbl, kind, sub) ->
            match kind with
            | `Node h | `Value h ->
                let h' = ctx_hash_of_tree sub in
                if not (Context_hash.equal h h') then
                  if verbose then
                    Format.eprintf
                      "[WARN] child %s declared=%a but sub-hash=%a at %s@."
                      lbl
                      Context_hash.pp
                      h
                      Context_hash.pp
                      h'
                      (String.concat "/" (abs_path @ [lbl])))
          kids_with_hashes ;

        Store.Tree.find_tree t local_path >>= function
        | None ->
            Lwt.return (List.map (fun (l, _, s) -> (l, s)) kids_with_hashes)
        | Some here -> (
            match Store.Tree.destruct here with
            | `Node _ ->
                let children_pairs =
                  List.map (fun (l, k, _) -> (l, k)) kids_with_hashes
                in
                Proof_capture.record_node
                  ~__LOC__
                  ~path:abs_path
                  ~hash:(ctx_hash_of_tree here)
                  ~children:children_pairs ;
                Lwt.return (List.map (fun (l, _, s) -> (l, s)) kids_with_hashes)
            | `Contents _ ->
                (* leaf path: record a blob with unknown bytes (blinded) *)
                Proof_capture.record_blob
                  ~__LOC__
                  ~path:abs_path
                  ~hash:(ctx_hash_of_tree here)
                  ~data:None ;
                Lwt.return []))
      (function
        | Store.Backend.Node.Val.Dangling_hash {context; hash}
        | Store.Tree.Dangling_hash {context; hash} ->
            let str =
              Fmt.str
                "%s encountered dangling hash %a"
                context
                (Irmin.Type.pp Hash.t)
                hash
            in
            raise (Context_dangling_hash str)
        | exn -> Lwt.reraise exn)

  (* Descend one step: ensure the parent is recorded and mark the edge as seen.
     When switching to the child subtree handle, reset the local path to []. *)
  let goto_and_mark (t : Store.tree) (local_path : string list) (label : string)
      : Store.tree option Lwt.t =
    list_and_record t local_path >|= fun kids ->
    match Stdlib.List.assoc_opt label kids with
    | None -> None
    | Some child ->
        let abs = Base_path.get t @ local_path in
        Proof_capture.mark_seen ~path:abs ~label ;
        Some child

  (* Descend along [k] (relative to [t]); return (subtree_handle, absolute_path).
     IMPORTANT: once we switch to a child subtree, the next local path restarts at []. *)
  let rec descend (t : Store.tree) (local_path : string list) (k : string list)
      : (Store.tree * string list) option Lwt.t =
    match k with
    | [] ->
        let abs = Base_path.get t @ local_path in
        Lwt.return_some (t, abs)
    | lbl :: rest -> (
        goto_and_mark t local_path lbl >>= function
        | None -> Lwt.return_none
        | Some t' ->
            (* now rooted at the child subtree; local path restarts at [] *)
            descend t' [] rest)

  (* -------- instrumented API -------- *)

  let find t key =
    Lwt.catch
      (fun () ->
        if verbose then Format.eprintf "find@." ;
        Store.Tree.find t key >>= function
        | None -> Lwt.return_none
        | Some v ->
            if Proof_capture.active () then
              descend t [] key >>= function
              | None -> Lwt.return_some v
              | Some (_leaf_handle, abs_path) -> (
                  (* record the blob at the absolute path *)
                  if verbose then Format.eprintf "(find_tree)@." ;
                  Store.Tree.find_tree t key >>= function
                  | None -> Lwt.return_some v
                  | Some leaf ->
                      let h = ctx_hash_of_tree leaf in
                      Proof_capture.record_blob
                        ~__LOC__
                        ~path:abs_path
                        ~hash:h
                        ~data:(Some v) ;
                      Lwt.return_some v)
            else Lwt.return_some v)
      (function
        | Store.Backend.Node.Val.Dangling_hash {context; hash}
        | Store.Tree.Dangling_hash {context; hash} ->
            let str =
              Fmt.str
                "%s encountered dangling hash %a"
                context
                (Irmin.Type.pp Hash.t)
                hash
            in
            raise (Context_dangling_hash str)
        | exn -> Lwt.reraise exn)

  let list t ?offset ?length key =
    if not (Proof_capture.active ()) then
      Store.Tree.list ?offset ?length ~cache:true t key
    else
      (* During capture, ignore pagination to avoid incomplete child sets. *)
      list_and_record t key

  let get t key =
    (* Implement in terms of our instrumented [find] to ensure capture. *)
    find t key >>= function
    | Some v -> Lwt.return v
    | None -> Lwt.fail Not_found

  let get_tree t key =
    (* Implement in terms of our instrumented [find_tree] to ensure base-path propagation. *)
    find_tree t key >>= function
    | Some sub -> Lwt.return sub
    | None -> Lwt.fail Not_found

  let mem t key =
    if Proof_capture.active () then
      (* Mark the edge as seen on the path to [key]. *)
      descend t [] key >>= fun _ -> Store.Tree.mem t key
    else Store.Tree.mem t key

  let mem_tree t key =
    if Proof_capture.active () then
      (* Mark the edge as seen on the path to [key]; also snapshot the parent node's children. *)
      list_and_record t [] >>= fun _ ->
      descend t [] key >>= fun _ -> Store.Tree.mem_tree t key
    else Store.Tree.mem_tree t key

  (* Capture-aware wrapper for: val find_all : t -> path -> (contents * metadata) option Lwt.t *)
  let find_all t key =
    Lwt.catch
      (fun () ->
        Store.Tree.find_all t key >>= function
        | None -> Lwt.return_none
        | Some (v, meta) ->
            if Proof_capture.active () then
              (* Reconstruct absolute path and record the blob payload. *)
              descend t [] key >>= function
              | None -> Lwt.return_some (v, meta)
              | Some (_leaf_handle, abs_path) -> (
                  Store.Tree.find_tree t key >>= function
                  | None -> Lwt.return_some (v, meta)
                  | Some leaf ->
                      let h = ctx_hash_of_tree leaf in
                      Proof_capture.record_blob
                        ~__LOC__
                        ~path:abs_path
                        ~hash:h
                        ~data:(Some v) ;
                      Lwt.return_some (v, meta))
            else Lwt.return_some (v, meta))
      (function
        | Store.Backend.Node.Val.Dangling_hash {context; hash}
        | Store.Tree.Dangling_hash {context; hash} ->
            let str =
              Fmt.str
                "%s encountered dangling hash %a"
                context
                (Irmin.Type.pp Hash.t)
                hash
            in
            raise (Context_dangling_hash str)
        | exn -> Lwt.reraise exn)

  (* Capture-aware wrapper for: val get_all : t -> path -> (contents * metadata) Lwt.t *)
  let get_all t key =
    Lwt.catch
      (fun () ->
        Store.Tree.get_all t key >>= fun (v, meta) ->
        if Proof_capture.active () then
          (* Reconstruct absolute path and record the blob payload. *)
          descend t [] key >>= function
          | None -> Lwt.return (v, meta)
          | Some (_leaf_handle, abs_path) -> (
              Store.Tree.find_tree t key >>= function
              | None -> Lwt.return (v, meta)
              | Some leaf ->
                  let h = ctx_hash_of_tree leaf in
                  Proof_capture.record_blob
                    ~__LOC__
                    ~path:abs_path
                    ~hash:h
                    ~data:(Some v) ;
                  Lwt.return (v, meta))
        else Lwt.return (v, meta))
      (function
        | Store.Backend.Node.Val.Dangling_hash {context; hash}
        | Store.Tree.Dangling_hash {context; hash} ->
            let str =
              Fmt.str
                "%s encountered dangling hash %a"
                context
                (Irmin.Type.pp Hash.t)
                hash
            in
            raise (Context_dangling_hash str)
        | exn -> Lwt.reraise exn)

  (* -------- rest of the API (unchanged) -------- *)

  let to_value t =
    match Store.Tree.destruct t with
    | `Contents (c, _) -> Store.Tree.Contents.force_exn c >|= fun v -> Some v
    | `Node _ -> Lwt.return_none

  let of_value _ v = Store.Tree.add (Store.Tree.empty ()) [] v

  let fold ?depth t k ~(order : [`Sorted | `Undefined]) ~init ~f =
    find_tree t k >>= function
    | None -> Lwt.return init
    | Some t_root ->
        let order =
          (order :> [`Random of Random.State.t | `Sorted | `Undefined])
        in
        (* Absolute path of the fold root. *)
        let root_abs =
          if Proof_capture.active () then Base_path.get t_root else []
        in
        Store.Tree.fold
          ?depth
          ~force:`True
          ~cache:false
          ~uniq:`False
          ~order
          ~tree:(fun k sub acc ->
            (* Propagate absolute path annotation to the subtree handle
               before calling user code. *)
            if Proof_capture.active () then Base_path.set sub (root_abs @ k) ;
            match kind sub with
            | `Value -> if k = [] then Lwt.return acc else f k sub acc
            | `Tree -> f k sub acc)
          t_root
          init

  type raw = [`Value of bytes | `Tree of raw String.Map.t]

  type concrete = Store.Tree.concrete

  let rec raw_of_concrete : type a. (raw -> a) -> concrete -> a =
   fun k -> function
    | `Tree l -> raw_of_node (fun l -> k (`Tree (String.Map.of_seq l))) l
    | `Contents (v, _) -> k (`Value v)

  and raw_of_node :
      type a. ((string * raw) Seq.t -> a) -> (string * concrete) list -> a =
   fun k -> function
    | [] -> k Seq.empty
    | (n, v) :: t ->
        raw_of_concrete
          (fun v -> raw_of_node (fun t -> k (fun () -> Seq.Cons ((n, v), t))) t)
          v

  let to_raw t =
    Store.Tree.to_concrete t >|= fun c -> raw_of_concrete (fun t -> t) c

  let rec concrete_of_raw : type a. (concrete -> a) -> raw -> a =
   fun k -> function
    | `Tree l -> concrete_of_node (fun l -> k (`Tree l)) (String.Map.to_seq l)
    | `Value v -> k (`Contents (v, ()))

  and concrete_of_node :
      type a. ((string * concrete) list -> a) -> (string * raw) Seq.t -> a =
   fun k seq ->
    match seq () with
    | Nil -> k []
    | Cons ((n, v), t) ->
        concrete_of_raw
          (fun v -> concrete_of_node (fun t -> k ((n, v) :: t)) t)
          v

  let of_raw = concrete_of_raw Store.Tree.of_concrete

  let raw_encoding = raw_encoding

  let unshallow t = to_raw t >|= fun r -> of_raw r

  type repo = Store.repo

  let make_repo =
    let prng_state = lazy (Random.State.make_self_init ()) in
    let random_store_name () =
      let prng_state = Lazy.force prng_state in
      String.init 64 (fun _ -> Char.chr (Random.State.int prng_state 256))
    in
    fun () -> Store.Repo.v @@ Irmin_pack.config @@ random_store_name ()

  let kinded_key t =
    match Store.Tree.key t with
    | (None | Some (`Node _)) as r -> r
    | Some (`Contents (v, ())) -> Some (`Value v)

  let is_shallow tree =
    match Store.Tree.inspect tree with
    | `Node `Key -> true
    | `Node (`Map | `Value | `Portable_dirty | `Pruned) | `Contents -> false

  (* NOTE: do not re-wrap [list] or [find_tree] again below, to preserve instrumentation. *)
  let length tree key = Store.Tree.length ~cache:true tree key

  let add_tree tree key value =
    Lwt.catch
      (fun () -> Store.Tree.add_tree tree key value)
      (function
        | Store.Backend.Node.Val.Dangling_hash {context; hash}
        | Store.Tree.Dangling_hash {context; hash} ->
            let str =
              Fmt.str
                "%s encountered dangling hash %a"
                context
                (Irmin.Type.pp Hash.t)
                hash
            in
            raise (Context_dangling_hash str)
        | exn ->
            if verbose then
              Format.eprintf
                "add_tree failed with %s@."
                (Printexc.to_string exn) ;
            Lwt.reraise exn)

  (* Ensure exactly one value is made visible under an existing subtree (to avoid fully blinded nodes). *)
  let rec peek_one_value (sub : Store.tree) (abs_path : string list) :
      unit Lwt.t =
    match Store.Tree.destruct sub with
    | `Contents (c, _) ->
        Store.Tree.Contents.force_exn c >>= fun v ->
        Proof_capture.record_blob
          ~__LOC__
          ~path:abs_path
          ~hash:(ctx_hash_of_tree sub)
          ~data:(Some v) ;
        Lwt.return_unit
    | `Node _ -> (
        (* pick first child in stable order, mark seen, and descend *)
        list_and_record sub []
        >>= fun kids ->
        let kids = List.sort (fun (a, _) (b, _) -> String.compare a b) kids in
        match kids with
        | [] -> Lwt.return_unit
        | (lbl, child) :: _ ->
            let child_abs = abs_path @ [lbl] in
            Proof_capture.mark_seen ~path:abs_path ~label:lbl ;
            Base_path.set child child_abs ;
            peek_one_value child child_abs)

  (* Capture the write path: open one level and peek exactly one leaf before writes. *)
  let rec capture_write_path (t : Store.tree) (k : string list) : unit Lwt.t =
    if not (Proof_capture.active ()) then Lwt.return_unit
    else
      let rec loop (cur : Store.tree) (local : string list) (rest : string list)
          =
        (* snapshot parent's children for the proof *)
        list_and_record cur local >>= fun _ ->
        match rest with
        | [] -> Lwt.return_unit
        | lbl :: rest' -> (
            (* try to descend in the BEFORE state *)
            goto_and_mark cur local lbl
            >>= function
            | None ->
                (* child did not exist before: mark the edge and stop *)
                let abs = Base_path.get cur @ local in
                Proof_capture.mark_seen ~path:abs ~label:lbl ;
                Lwt.return_unit
            | Some child ->
                let child_abs = Base_path.get cur @ local @ [lbl] in
                Base_path.set child child_abs ;
                if rest' = [] then
                  (* last hop = destination subtree: ensure at least
                     one leaf is visible before writing *)
                  list_and_record child [] >>= fun _ ->
                  peek_one_value child child_abs
                else
                  (* continue, restarting local path at the child handle *)
                  loop child [] rest')
      in
      loop t [] k

  let find_tree t key =
    Lwt.catch
      (fun () ->
        if verbose then Format.eprintf "find_tree@." ;
        Store.Tree.find_tree t key >>= function
        | None -> Lwt.return_none
        | Some sub -> (
            if not (Proof_capture.active ()) then Lwt.return_some sub
            else
              descend t [] key >>= function
              | None -> Lwt.return_some sub
              | Some (_leaf_handle, abs_path) -> (
                  (* remember the absolute base for the returned subtree handle *)
                  Base_path.set sub abs_path ;
                  match Store.Tree.destruct sub with
                  | `Contents (c, _) ->
                      (* leaf: record the read blob *)
                      Store.Tree.Contents.force_exn c >>= fun v ->
                      let h = ctx_hash_of_tree sub in
                      Proof_capture.record_blob
                        ~__LOC__
                        ~path:abs_path
                        ~hash:h
                        ~data:(Some v) ;
                      Lwt.return_some sub
                  | `Node _ ->
                      (* open one level to avoid a fully blinded node in the proof *)
                      list_and_record sub [] >>= fun _ ->
                      peek_one_value sub abs_path >>= fun () ->
                      Lwt.return_some sub)))
      (function
        | Store.Backend.Node.Val.Dangling_hash {context; hash}
        | Store.Tree.Dangling_hash {context; hash} ->
            let str =
              Fmt.str
                "%s encountered dangling hash %a"
                context
                (Irmin.Type.pp Hash.t)
                hash
            in
            raise (Context_dangling_hash str)
        | exn -> Lwt.reraise exn)

  let add t k v =
    capture_write_path t k >>= fun () ->
    if verbose then Format.eprintf "add@." ;
    Store.Tree.add t k v

  (* shadow the earlier [add_tree] by wrapping it with capture_write_path *)
  let add_tree t k value =
    capture_write_path t k >>= fun () ->
    if verbose then Format.eprintf "add_tree@." ;
    add_tree t k value
end

module Make_proof
    (Store : DB)
    (Store_conf : Tezos_context_encoding.Context.Conf) =
struct
  module T = Make_tree (Store_conf) (Store)
  module PT = Tezos_context_sigs.Context.Proof_types
  module DB_proof = Store.Tree.Proof

  let is_binary =
    if Store_conf.entries = 2 then true
    else if Store_conf.entries = 32 then false
    else assert false

  let encode_proof_version ~is_stream ~is_binary =
    (* same encoder as earlier snippet *)
    let stream_mask = 0b1 and binary_mask = 0b10 in
    (if is_stream then stream_mask else 0)
    lor if is_binary then binary_mask else 0

  (* MSB-first, one bit per inode level *)
  let index_of_step_binary ~(depth : int) (step : string) : int =
    let digest = Context_hash.(hash_string [step] |> to_bytes) in
    let byte_idx = depth / 8 in
    let bit_idx = depth mod 8 in
    if byte_idx >= Bytes.length digest then 0
    else
      let b = Char.code (Bytes.get digest byte_idx) in
      (b lsr (7 - bit_idx)) land 0x01

  (* Build the proof state from BEFORE + visits. *)
  let build_state_from_visits ~is_binary tree0 visits =
    let module PT = Tezos_context_sigs.Context.Proof_types in
    let open Lwt_syntax in
    let inode_threshold = if is_binary then 2 else 32 in

    (* MSB-first, one bit per inode level *)
    let index_of_step_binary ~(depth : int) (step : string) : int =
      let digest = Context_hash.(hash_string [step] |> to_bytes) in
      let byte_idx = depth / 8 in
      let bit_idx = depth mod 8 in
      if byte_idx >= Bytes.length digest then 0
      else
        let b = Char.code (Bytes.get digest byte_idx) in
        (b lsr (7 - bit_idx)) land 0x01
    in

    let debug_build path tree kind =
      if verbose then
        Format.eprintf
          "[build] render %s with hash %a as a %s@."
          (String.concat "/" path)
          Context_hash.pp
          (Hash.to_context_hash (Store.Tree.hash tree))
          kind
    in

    let rec build ~depth path =
      let* here_opt = Store.Tree.find_tree tree0 path in

      match here_opt with
      | None ->
          (* conservative fallback *)
          if verbose then
            Format.eprintf
              "[build] find tree at path %s returned nothing. The path doesn't \
               exist@."
              (String.concat "/" path) ;
          Lwt.return (PT.Blinded_node (T.hash tree0))
      | Some here -> (
          if verbose then
            Format.eprintf
              "[build] find tree at path %s returned something. tree is empty? \
               %b@."
              (String.concat "/" path)
              (T.is_empty here) ;

          match Store.Tree.destruct here with
          | `Contents (c, _) -> (
              (* Only include the Value if the blob was actually read. *)
              match Hashtbl.find_opt visits path with
              | Some (Proof_capture.VBlob {data = Some _; _}) ->
                  debug_build path here "Value" ;
                  let* v = Store.Tree.Contents.force_exn c in
                  Lwt.return (PT.Value v)
              | _ ->
                  debug_build path here "Blinded_Value" ;
                  Lwt.return (PT.Blinded_value (T.hash here)))
          | `Node _ ->
              (* children "seen" at this level *)
              let seen_labels =
                match Hashtbl.find_opt visits path with
                | Some (Proof_capture.VNode {seen; _}) ->
                    List.sort String.compare seen
                | _ -> []
              in
              (* If nothing was seen here, blind the whole node like Irmin. *)
              if seen_labels = [] then
                let () =
                  debug_build path here "Blinded_node (seen_labels = [])"
                in
                Lwt.return (PT.Blinded_node (T.hash here))
              else
                (* load ALL actual children from BEFORE *)
                let* children = Store.Tree.list ~cache:true tree0 path in
                let kinds = Hashtbl.create 17 in
                let* () =
                  Lwt_list.iter_p
                    (fun (lbl, sub) ->
                      let h = T.hash sub in
                      match Store.Tree.destruct sub with
                      | `Node _ ->
                          Hashtbl.replace kinds lbl (`Node h) ;
                          Lwt.return_unit
                      | `Contents _ ->
                          Hashtbl.replace kinds lbl (`Value h) ;
                          Lwt.return_unit)
                    children
                in
                let all_labels =
                  children |> List.map fst |> List.sort String.compare
                in
                let n_children = List.length all_labels in

                if n_children > inode_threshold then
                  (* === INODE (binary) case: recursively split until <= threshold === *)

                  (* helper: blinded child from its kind *)
                  let blinded_of_kind l =
                    match Hashtbl.find kinds l with
                    | `Node h -> PT.Blinded_node h
                    | `Value h -> PT.Blinded_value h
                  in

                  (* recursively build binary buckets until <= inode_threshold *)
                  let rec build_bucket ~depth (labels : string list) :
                      (int * PT.inode_tree) list Lwt.t =
                    (* partition by bit at 'depth' *)
                    let g0, g1 = (ref [], ref []) in
                    List.iter
                      (fun l ->
                        match index_of_step_binary ~depth l with
                        | 0 -> g0 := l :: !g0
                        | 1 -> g1 := l :: !g1
                        | _ -> assert false)
                      labels ;
                    let handle idx grp =
                      match List.length grp with
                      | 0 -> Lwt.return_none
                      | n when n <= inode_threshold ->
                          let grp = List.sort String.compare grp in
                          Lwt_list.map_s
                            (fun l ->
                              if List.mem ~equal:String.equal l seen_labels then
                                let subp = path @ [l] in
                                build ~depth:0 subp >|= fun tchild -> (l, tchild)
                              else Lwt.return (l, blinded_of_kind l))
                            grp
                          >|= fun pairs -> Some (idx, PT.Inode_values pairs)
                      | _ ->
                          build_bucket ~depth:(depth + 1) grp >|= fun proofs ->
                          Some
                            ( idx,
                              PT.Inode_tree {length = List.length grp; proofs}
                            )
                    in
                    let* a = handle 0 !g0 in
                    let* b = handle 1 !g1 in
                    Lwt.return (List.filter_map (fun x -> x) [a; b])
                  in

                  let* proofs = build_bucket ~depth:0 all_labels in
                  Lwt.return (PT.Inode {length = n_children; proofs})
                else
                  (* === NODE (<= threshold): include ALL children === *)
                  let is_seen l = List.mem ~equal:String.equal l seen_labels in
                  let* built_rev =
                    Lwt_list.fold_left_s
                      (fun acc l ->
                        let subp = path @ [l] in
                        let* tchild =
                          if is_seen l then build ~depth:0 subp
                          else
                            Lwt.return
                              (match Hashtbl.find kinds l with
                              | `Node h -> PT.Blinded_node h
                              | `Value h -> PT.Blinded_value h)
                        in
                        Lwt.return ((l, tchild) :: acc))
                      []
                      all_labels
                  in
                  let children_pairs =
                    built_rev |> List.rev
                    |> List.sort (fun (a, _) (b, _) -> String.compare a b)
                  in
                  Lwt.return (PT.Node children_pairs))
    in
    build ~depth:0 []

  (*
  let force_read_all tree0 =
    let rec force_read_all (path_prefix : string list) (path_ext : string list)
        : unit Lwt.t =
      let open Lwt_syntax in
      let abs_path = path_prefix @ path_ext in
      let abs_path_str = String.concat "/" abs_path in
      Format.eprintf "[force_read_all] Subtree at path %S?@." abs_path_str ;
      let* () =
        Lwt.catch
          (fun () ->
            Format.eprintf "[force_read_all] Value at path %s ?@." abs_path_str ;
            let* _ = T.find tree0 abs_path in
            (* for mark *)
            Format.eprintf
              "[[force_read_all]] forced read: %S succeeded@."
              abs_path_str ;
            Lwt.return_unit)
          (fun exn ->
            Format.eprintf
              "[force_read_all] forced read at %S failed with %s@."
              abs_path_str
              (Printexc.to_string exn) ;
            Lwt.return_unit)
      in
      let* entries = T.list ~length:max_int tree0 abs_path in

      let* () =
        if abs_path = ["wasm"] then (
          let* () =
            Lwt_list.iter_s
              (fun (k, _tree_k) ->
                Format.eprintf ">>> child-of_wasm %s of %s@." k abs_path_str ;
                Lwt.return_unit)
              entries
          in
          let child_path = ["wasm"; "value"; "module_kont"; "value"] in
          let abs_path_str = String.concat "/" child_path in

          let* subtree_k = T.find_tree tree0 child_path in

          Format.eprintf
            ">>> child-of_wasm %s of %s ??? %s@."
            "value"
            abs_path_str
            (if Option.is_some subtree_k then "Some" else "None") ;
          Lwt.return_unit)
        else Lwt.return_unit
      in

      Lwt_list.iter_s
        (fun (k, _tree_k) ->
          Format.eprintf ">>> child %s of %s@." k abs_path_str ;
          let child_path = abs_path @ [k] in
          (* for mark *)
          let* subtree_k = T.find_tree tree0 child_path in
          match subtree_k with
          | None -> Lwt.return_unit
          | Some subtree_k -> force_read_all abs_path [k])
        entries
    in
    force_read_all [] []
*)

  (* === PRODUCE: generic (read-only) === *)
  let produce_tree_proof (repo : Store.repo)
      (key : [`Node of Store.node_key | `Value of Store.contents_key])
      (f : Store.tree -> (Store.tree * 'a) Lwt.t) : (PT.tree PT.t * 'a) Lwt.t =
    let open Lwt_syntax in
    (* 1) import root (same idea as Irmin) *)
    let kinded =
      match key with `Node n -> `Node n | `Value v -> `Contents (v, ())
    in
    let* tree0_opt = Store.Tree.of_key repo kinded in
    let tree0 =
      match tree0_opt with
      | Some tree0 -> tree0
      | None -> Stdlib.failwith "produce_tree_proof: dangling key"
    in

    (* start capture *)
    let _session = Proof_capture.begin_ () in

    T.Base_path.clear () ;
    (* ensure root is recorded *)
    T.Base_path.set tree0 [] ;
    let hroot = T.hash tree0 in
    Proof_capture.record_node ~__LOC__ ~path:[] ~hash:hroot ~children:[] ;

    (* 2) execute f on the instrumented tree *)
    if verbose then Format.eprintf "BEFORE APPLYING f@." ;

    let* tree_after, res = f tree0 in
    let visits =
      match Proof_capture.finish () with
      | None -> Hashtbl.create 0
      | Some s -> s.visits
    in
    let* state = build_state_from_visits ~is_binary:true tree0 visits in
    let after = `Node (T.hash tree_after) in
    if verbose then Format.eprintf "AFTER APPLYING f@." ;

    (* 3) build state from visits *)
    let version = encode_proof_version ~is_stream:false ~is_binary in

    if verbose then (
      Format.eprintf "Visits has size %d@." (Hashtbl.length visits) ;
      Format.eprintf "Proof built. ...@.") ;

    (* "before" is the hash of the initial tree we loaded *)
    let before_hash = T.hash tree0 in
    let before =
      match key with
      | `Node _ -> `Node before_hash
      | `Value _ -> `Value before_hash
    in

    let proof = PT.{version; before; after; state} in
    (* NOTE: returning [res] from the first run of [f] *)
    Lwt.return (proof, res)

  (* === VERIFY: minimal skeleton (TODO) === *)
  let verify_tree_proof (_proof : PT.tree PT.t)
      (_f : Store.tree -> (Store.tree * 'a) Lwt.t) =
    (* TODO: reconstruct a virtual store from proof.state, replay f,
       recompute after, and compare. *)
    let open Lwt_syntax in
    Lwt.return (Error (`Proof_mismatch "verify_tree_proof not implemented yet"))
end
