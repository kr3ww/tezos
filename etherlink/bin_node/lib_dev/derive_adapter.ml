(*****************************************************************************)
(*                                                                           *)
(* SPDX-License-Identifier: MIT                                              *)
(* SPDX-FileCopyrightText: 2026 Nomadic Labs <contact@nomadic-labs.com>      *)
(*                                                                           *)
(*****************************************************************************)

open Tezos_micheline

type micheline_node = (int, string) Micheline.node

type callback_info = {cb_name : string; cb_type : micheline_node}

type entrypoint = {
  name : string;
  ty : micheline_node;
  callbacks : callback_info list;
}

(* -- Errors --------------------------------------------------------------- *)

type error += Derive_file_not_found of string

type error += Derive_parse_error of string

type error += Derive_no_entrypoints

type error += Derive_no_parameter_section

type error +=
  | Derive_callback_name_collision of {entrypoint : string; name : string}

let () =
  register_error_kind
    `Permanent
    ~id:"evm_node.derive_adapter.file_not_found"
    ~title:"File not found"
    ~description:"The specified .tz file was not found."
    Data_encoding.(obj1 (req "path" string))
    (function Derive_file_not_found p -> Some p | _ -> None)
    (fun p -> Derive_file_not_found p) ;
  register_error_kind
    `Permanent
    ~id:"evm_node.derive_adapter.parse_error"
    ~title:"Parse error"
    ~description:"Failed to parse Michelson source."
    Data_encoding.(obj1 (req "message" string))
    (function Derive_parse_error m -> Some m | _ -> None)
    (fun m -> Derive_parse_error m) ;
  register_error_kind
    `Permanent
    ~id:"evm_node.derive_adapter.no_entrypoints"
    ~title:"No entrypoints"
    ~description:"No entrypoints were found in the target contract."
    Data_encoding.unit
    (function Derive_no_entrypoints -> Some () | _ -> None)
    (fun () -> Derive_no_entrypoints) ;
  register_error_kind
    `Permanent
    ~id:"evm_node.derive_adapter.no_parameter_section"
    ~title:"No parameter section"
    ~description:"The contract has no parameter section."
    Data_encoding.unit
    (function Derive_no_parameter_section -> Some () | _ -> None)
    (fun () -> Derive_no_parameter_section) ;
  register_error_kind
    `Permanent
    ~id:"evm_node.derive_adapter.callback_name_collision"
    ~title:"Callback name collision"
    ~description:
      "Two `contract T` callbacks within the same target entrypoint resolve to \
       the same adapter entrypoint name. Disambiguate by giving them distinct \
       field annotations."
    Data_encoding.(obj2 (req "entrypoint" string) (req "name" string))
    (function
      | Derive_callback_name_collision {entrypoint; name} ->
          Some (entrypoint, name)
      | _ -> None)
    (fun (entrypoint, name) ->
      Derive_callback_name_collision {entrypoint; name})

(* -- Micheline helpers ---------------------------------------------------- *)

let no_loc = 0

let get_field_annot annots =
  List.find_map
    (fun a ->
      if String.length a > 1 && a.[0] = '%' then
        Some (String.sub a 1 (String.length a - 1))
      else None)
    annots

(* -- Parsing .tz files ---------------------------------------------------- *)

(* Extract the list of target entrypoints from a local `.tz` source.

   The pipeline is:

   1. [parse_tz_file] reads the file and runs the standard Michelson
      parser to produce a list of top-level Micheline nodes.
   2. [extract_parameter_type] walks those nodes to find the
      `parameter T` declaration and returns [T].
   3. [unfold_or_tree] flattens the top-level or-tree of [T] into a
      list of [(name, type)] pairs, one per named entrypoint. Names
      come from `%foo` field annotations; unannotated branches are
      skipped (they are not entrypoints under Michelson semantics).
      The implicit `"default"` entrypoint, mapped to the whole
      parameter type, is produced only when no annotation appears
      anywhere in the or-tree.
   4. [find_contract_types] recursively scans each entrypoint type
      for `contract X` sub-terms, producing the list of callback
      parameters the adapter will need to wrap. Duplicate callback
      names are disambiguated with a numeric suffix.
   5. [entrypoints_of_list] assembles [{name; ty; callbacks}]
      records from the [(name, type)] pairs. *)

let parse_tz_file path =
  let open Lwt_result_syntax in
  let*! exists = Lwt_unix.file_exists path in
  if not exists then tzfail (Derive_file_not_found path)
  else
    let*! content = Lwt_utils_unix.read_file path in
    let open Micheline_parser in
    match no_parsing_error (tokenize content) with
    | Error _ -> tzfail (Derive_parse_error "Tokenization failed")
    | Ok tokens -> (
        match no_parsing_error (parse_toplevel ~check:false tokens) with
        | Error _ -> tzfail (Derive_parse_error "Parse failed")
        | Ok nodes ->
            let nodes =
              List.map
                (fun n -> Micheline.map_node (fun _ -> no_loc) Fun.id n)
                nodes
            in
            return nodes)

let extract_parameter_type nodes =
  let rec find = function
    | [] -> None
    | Micheline.Prim (_, "parameter", [ty], _) :: _ -> Some ty
    | Micheline.Seq (_, items) :: rest -> (
        match find items with Some _ as r -> r | None -> find rest)
    | _ :: rest -> find rest
  in
  find nodes

(* Unfold the or-tree of a parameter type into named entrypoints.

   In Michelson, an entrypoint is any node of the parameter type that
   carries a [%name] field annotation; unannotated branches of an
   or-tree are not entrypoints in their own right. The implicit
   ["default"] entrypoint always refers to the whole parameter type,
   and only when no other annotation has claimed that name. *)
let unfold_or_tree node =
  let rec aux node =
    match node with
    | Micheline.Prim (_, "or", [left; right], annots) -> (
        match get_field_annot annots with
        | Some name -> [(name, node)]
        | None -> aux left @ aux right)
    | Micheline.Prim (_, _, _, annots) -> (
        match get_field_annot annots with
        | Some name -> [(name, node)]
        | None -> [])
    | _ -> []
  in
  match aux node with [] -> [("default", node)] | eps -> eps

let find_contract_types ep_name ty =
  let open Result_syntax in
  let rec scan acc = function
    | Micheline.Prim (_, "contract", [inner_ty], annots) ->
        let cb_name =
          match get_field_annot annots with
          | Some name when name <> ep_name -> ep_name ^ "_" ^ name
          | _ -> ep_name ^ "_callback"
        in
        {cb_name; cb_type = inner_ty} :: acc
    | Micheline.Prim (_, _, args, _) -> List.fold_left scan acc args
    | Micheline.Seq (_, items) -> List.fold_left scan acc items
    | _ -> acc
  in
  let cbs = List.rev (scan [] ty) in
  (* Disambiguate duplicate names *)
  let seen = Stdlib.Hashtbl.create 4 in
  let* () =
    List.iter_e
      (fun cb ->
        if Stdlib.Hashtbl.mem seen cb.cb_name then
          tzfail
            (Derive_callback_name_collision
               {entrypoint = ep_name; name = cb.cb_name})
        else (
          Stdlib.Hashtbl.add seen cb.cb_name () ;
          return_unit))
      cbs
  in
  return cbs

let entrypoints_of_list l =
  let open Result_syntax in
  List.map_e
    (fun (name, ty) ->
      let* callbacks = find_contract_types name ty in
      return {name; ty; callbacks})
    l

let generate ~endpoint:_ ~target () =
  let open Lwt_result_syntax in
  let* nodes = parse_tz_file target in
  match extract_parameter_type nodes with
  | None -> tzfail Derive_no_parameter_section
  | Some param_ty ->
      let*? eps = entrypoints_of_list (unfold_or_tree param_ty) in
      if eps = [] then tzfail Derive_no_entrypoints else return ""
