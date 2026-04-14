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

type error += Derive_no_endpoint_for_kt1

type error += Derive_file_not_found of string

type error += Derive_parse_error of string

type error += Derive_no_entrypoints

type error += Derive_no_parameter_section

type error +=
  | Derive_callback_name_collision of {entrypoint : string; name : string}

type error += Derive_http_error of {uri : string; status : int}

type error += Derive_http_failure of {uri : string; reason : string}

let () =
  register_error_kind
    `Permanent
    ~id:"evm_node.derive_adapter.no_endpoint_for_kt1"
    ~title:"No endpoint for KT1"
    ~description:"An --endpoint is required when the target is a KT1 address."
    Data_encoding.unit
    (function Derive_no_endpoint_for_kt1 -> Some () | _ -> None)
    (fun () -> Derive_no_endpoint_for_kt1) ;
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
    ~id:"evm_node.derive_adapter.http_error"
    ~title:"HTTP error"
    ~description:"HTTP request to octez-node failed."
    Data_encoding.(obj2 (req "uri" string) (req "status" int31))
    (function
      | Derive_http_error {uri; status} -> Some (uri, status) | _ -> None)
    (fun (uri, status) -> Derive_http_error {uri; status}) ;
  register_error_kind
    `Permanent
    ~id:"evm_node.derive_adapter.http_failure"
    ~title:"HTTP failure"
    ~description:"HTTP request to octez-node failed (network error or timeout)."
    Data_encoding.(obj2 (req "uri" string) (req "reason" string))
    (function
      | Derive_http_failure {uri; reason} -> Some (uri, reason) | _ -> None)
    (fun (uri, reason) -> Derive_http_failure {uri; reason}) ;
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

(* -- Fetching entrypoints via RPC ---------------------------------------- *)

(* Fetch entrypoints from a live contract via the octez-node.

   [fetch_entrypoints_http] queries the
   `/chains/main/blocks/head/context/contracts/<KT1>/entrypoints`
   RPC. The response is a JSON object whose `entrypoints` field
   maps entrypoint names to their Micheline-encoded types. Each
   type is decoded through the canonical Micheline encoding back
   into a [(name, micheline_node)] pair, ready to be fed into
   [entrypoints_of_list] exactly like the file-parsed output.

   [get_entrypoints] dispatches on the target string: a value
   starting with "KT1" is treated as a contract address and
   requires an [endpoint]; anything else is parsed as a local
   `.tz` file. *)

let micheline_encoding =
  Micheline_encoding.canonical_encoding ~variant:"adapter" Data_encoding.string

let entrypoints_rpc_uri endpoint kt1 =
  let base_path =
    let p = Uri.path endpoint in
    if p = "" || p = "/" then "" else p
  in
  Uri.with_path
    endpoint
    (Format.asprintf
       "%s/chains/main/blocks/head/context/contracts/%s/entrypoints"
       base_path
       kt1)

(* Issue a GET against [uri] with a 30s timeout, return the body
   string. Network failures, timeouts, and non-200 responses are
   converted into the [Derive_http_*] error variants. *)
let http_get_body uri =
  let open Lwt_result_syntax in
  let*! result =
    Lwt.catch
      (fun () ->
        Lwt_unix.with_timeout 30. (fun () ->
            let open Lwt_syntax in
            let* resp, body = Cohttp_lwt_unix.Client.get uri in
            let* body_str = Cohttp_lwt.Body.to_string body in
            return_ok (resp, body_str)))
      (fun exn -> Lwt.return_error (Printexc.to_string exn))
  in
  match result with
  | Error reason ->
      tzfail (Derive_http_failure {uri = Uri.to_string uri; reason})
  | Ok (resp, body_str) ->
      let status = Cohttp.Response.status resp |> Cohttp.Code.code_of_status in
      if status <> 200 then
        tzfail (Derive_http_error {uri = Uri.to_string uri; status})
      else return body_str

(* Parse the RPC body and extract the [entrypoints] field, which
   maps entrypoint names to their JSON-encoded Micheline types. *)
let parse_entrypoints_json body_str =
  let open Result_syntax in
  match Data_encoding.Json.from_string body_str with
  | Error _ ->
      tzfail (Derive_parse_error "Invalid JSON response from octez-node")
  | Ok (`O fields) -> (
      match List.assoc_opt ~equal:String.equal "entrypoints" fields with
      | Some (`O ep_fields) -> return ep_fields
      | _ ->
          tzfail (Derive_parse_error "Missing 'entrypoints' field in response"))
  | Ok _ -> tzfail (Derive_parse_error "Expected JSON object from RPC")

(* Decode a single [(name, json_value)] pair into a [(name, node)]
   pair using the canonical Micheline encoding. *)
let decode_entrypoint (name, json_val) =
  let open Lwt_result_syntax in
  match Data_encoding.Json.destruct micheline_encoding json_val with
  | canonical -> return (name, Micheline.root canonical)
  | exception (Data_encoding.Json.Cannot_destruct _ as exn) ->
      tzfail
        (Derive_parse_error
           (Format.asprintf
              "Failed to decode entrypoint %S: %s"
              name
              (Printexc.to_string exn)))

let fetch_entrypoints_http endpoint kt1 =
  let open Lwt_result_syntax in
  let uri = entrypoints_rpc_uri endpoint kt1 in
  let* body_str = http_get_body uri in
  let*? ep_fields = parse_entrypoints_json body_str in
  List.map_es decode_entrypoint ep_fields

(* A [target] is treated as a KT1 contract address only when it
   decodes as a valid base58check [Contract_hash] (enforcing both the
   "KT1" prefix and the embedded checksum). *)
let is_kt1_address s =
  Option.is_some
    (Tezlink_imports.Imported_protocol.Contract_hash.of_b58check_opt s)

let get_entrypoints ~endpoint ~target =
  let open Lwt_result_syntax in
  (* An existing file on disk ALWAYS wins over a KT1 interpretation,
     even if the filename happens to decode as a valid base58check
     KT1. *)
  let*! target_exists = Lwt_unix.file_exists target in
  if (not target_exists) && is_kt1_address target then
    match endpoint with
    | None -> tzfail Derive_no_endpoint_for_kt1
    | Some ep -> fetch_entrypoints_http ep target
  else
    let* nodes = parse_tz_file target in
    match extract_parameter_type nodes with
    | None -> tzfail Derive_no_parameter_section
    | Some param_ty -> return (unfold_or_tree param_ty)

let generate ~endpoint ~target () =
  let open Lwt_result_syntax in
  let* entrypoints = get_entrypoints ~endpoint ~target in
  let*? eps = entrypoints_of_list entrypoints in
  if eps = [] then tzfail Derive_no_entrypoints else return eps
