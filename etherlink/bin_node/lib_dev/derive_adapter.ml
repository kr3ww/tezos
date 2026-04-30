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

type error += Derive_non_packable_type of {entrypoint : string; ty : string}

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
      Derive_callback_name_collision {entrypoint; name}) ;
  register_error_kind
    `Permanent
    ~id:"evm_node.derive_adapter.non_packable_type"
    ~title:"Non-packable type"
    ~description:
      "An entrypoint parameter type contains a non-packable Michelson type \
       (e.g., ticket, big_map, operation, sapling_state). The adapter cannot \
       PACK/UNPACK such values."
    Data_encoding.(obj2 (req "entrypoint" string) (req "type" string))
    (function
      | Derive_non_packable_type {entrypoint; ty} -> Some (entrypoint, ty)
      | _ -> None)
    (fun (entrypoint, ty) -> Derive_non_packable_type {entrypoint; ty})

(* -- Micheline helpers ---------------------------------------------------- *)

let no_loc = 0

let render_node (node : micheline_node) : string =
  let canon = Micheline.strip_locations node in
  let printable = Micheline_printer.printable Fun.id canon in
  Format.asprintf "%a" Micheline_printer.print_expr_unwrapped printable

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

(* -- Michelson code generation -------------------------------------------- *)

(* Build the adapter's parameter and storage layout.

   For each target entrypoint `%foo`, the adapter exposes:
   - `%foo : bytes`, which UNPACKs the EVM caller's params and
     forwards the call to the target contract;
   - one `%foo_<cb> : T` entrypoint per `contract T` callback
     carried by the target entrypoint.  The target dispatches its
     result to this entrypoint, which PACKs it and deposits the
     bytes via the TezosX gateway's `%collect_result` so that the
     EVM caller observes them as the return value of its
     precompile call.

   The adapter is stateless beyond the target address: the
   storage is simply the target's KT1 (annotated `%target`). *)

let prim ?(annots = []) name args = Micheline.Prim (no_loc, name, args, annots)

let seq instrs = Micheline.Seq (no_loc, instrs)

let int_node n = Micheline.Int (no_loc, Z.of_int n)

let string_node s = Micheline.String (no_loc, s)

(* Replace `contract X` with `address` so the type is packable. *)
let rec make_packable_type ty =
  match ty with
  | Micheline.Prim (_, "contract", _, annots) -> prim ~annots "address" []
  | Micheline.Prim (loc, name, args, annots) ->
      Micheline.Prim (loc, name, List.map make_packable_type args, annots)
  | other -> other

let storage_type = prim "address" []

let adapter_entrypoint_type ep = prim ~annots:["%" ^ ep.name] "bytes" []

let callback_entrypoint_type cb =
  (* Michelson types are always Prim — invariant enforced by the parser
     and the RPC codec.  Surface a clear error rather than [assert false]
     if it is ever violated. *)
  match cb.cb_type with
  | Micheline.Prim (loc, name, args, _annots) ->
      Micheline.Prim (loc, name, args, ["%" ^ cb.cb_name])
  | other ->
      Format.kasprintf
        invalid_arg
        "callback type must be a Prim, got %s"
        (render_node other)

let build_parameter_type eps =
  let rec build_or = function
    | [] -> assert false
    | [single] -> single
    | first :: rest -> prim "or" [first; build_or rest]
  in
  let all_types =
    List.concat_map
      (fun ep ->
        adapter_entrypoint_type ep
        :: List.map callback_entrypoint_type ep.callbacks)
      eps
  in
  build_or all_types

(* Generate the Michelson body of one forwarding entrypoint.

   On entry the stack is
       bytes : storage
   where `storage` is the target's address.  The body UNPACKs the
   params, reconstructs any `contract T` handles that were
   flattened to `address` at PACK time, and TRANSFER_TOKENS to the
   target on the caller's behalf:

       UNPACK packable_ty ; IF_NONE { ... FAILWITH } {} ;
       <reconstruct contract handles> ;
       DIP { DUP } ;                      (* expose target address *)
       SWAP ;
       CONTRACT %name ty_of_target ;
       IF_NONE { ... FAILWITH } {} ;
       PUSH mutez 0 ; DIG 2 ; TRANSFER_TOKENS ;
       NIL operation ; SWAP ; CONS ; PAIR

   The adapter has no pending state to manage: the EVM caller
   observes the call's result synchronously via the gateway's
   `%collect_result` mechanism (see [generate_callback_code]).

   [gen_reconstruct] rebuilds `contract T` handles inside
   composite types (pair / or / list / map / option) from the
   `address` placeholders used to make the parameter packable. *)

(* [fail_with msg] emits [PUSH string msg ; FAILWITH].
   Stack: S -> halts. *)
let fail_with msg =
  [prim "PUSH" [prim "string" []; string_node msg]; prim "FAILWITH" []]

(* Strip all annotations from a type tree. *)
let rec strip_annots ty =
  match ty with
  | Micheline.Prim (loc, name, args, _annots) ->
      Micheline.Prim (loc, name, List.map strip_annots args, [])
  | other -> other

let rec has_contract_type = function
  | Micheline.Prim (_, "contract", _, _) -> true
  | Micheline.Prim (_, _, args, _) -> List.exists has_contract_type args
  | Micheline.Seq (_, items) -> List.exists has_contract_type items
  | _ -> false

(* [gen_reconstruct ty] produces instructions that, given a value of the
   packable type [make_packable_type ty] on top of the stack, leave a
   value of the original [ty] on top of the stack (same depth — one
   item in / one item out).  No-op when [ty] contains no [contract]. *)
let rec gen_reconstruct ty =
  match ty with
  | Micheline.Prim (_, "contract", [inner_ty], _annots) ->
      (* Stack: address : S -> contract inner_ty : S *)
      [
        prim "CONTRACT" [inner_ty];
        prim "IF_NONE" [seq (fail_with "Invalid contract address"); seq []];
      ]
  | Micheline.Prim (_, "pair", first :: (_ :: _ :: _ as rest), _annots) ->
      (* N-ary right-combed pair (>= 3 args): treat as pair first (pair rest...) *)
      gen_reconstruct_pair first (prim "pair" rest)
  | Micheline.Prim (_, "pair", [left; right], _annots) ->
      gen_reconstruct_pair left right
  | Micheline.Prim (_, "or", [left; right], _)
    when has_contract_type left || has_contract_type right ->
      (* Stack: or packable_left packable_right : S -> or left right : S *)
      [
        prim
          "IF_LEFT"
          [
            seq (gen_reconstruct left @ [prim "LEFT" [strip_annots right]]);
            seq (gen_reconstruct right @ [prim "RIGHT" [strip_annots left]]);
          ];
      ]
  | Micheline.Prim (_, "list", [elem_ty], _) when has_contract_type elem_ty ->
      (* Stack: list packable_elem : S -> list elem : S *)
      [prim "MAP" [seq (gen_reconstruct elem_ty)]]
  | Micheline.Prim (_, "map", [_key_ty; value_ty], _)
    when has_contract_type value_ty ->
      (* Stack: map K packable_V : S -> map K V : S
         MAP body sees (k, v) as a pair: CDR drops the key (re-paired
         automatically by MAP) and reconstruct rewrites the value. *)
      [prim "MAP" [seq ([prim "CDR" []] @ gen_reconstruct value_ty)]]
  | Micheline.Prim (_, "option", [inner_ty], _) when has_contract_type inner_ty
    ->
      (* Stack: option packable_inner : S -> option inner : S *)
      [
        prim
          "IF_NONE"
          [
            seq [prim "NONE" [inner_ty]];
            seq (gen_reconstruct inner_ty @ [prim "SOME" []]);
          ];
      ]
  | _ -> []

(* [gen_reconstruct_pair left right] reconstructs a pair value.
   Stack: pair packable_left packable_right : S -> pair left right : S
   No-op when neither side contains a [contract]. *)
and gen_reconstruct_pair left right =
  let l = has_contract_type left in
  let r = has_contract_type right in
  if (not l) && not r then []
  else if l && not r then
    (* Stack: pair packable_l r : S
                -> packable_l : r : S      (UNPAIR)
                -> l : r : S               (gen_reconstruct left)
                -> pair l r : S            (PAIR) *)
    [prim "UNPAIR" []] @ gen_reconstruct left @ [prim "PAIR" []]
  else if (not l) && r then
    (* Stack: pair l packable_r : S
                -> l : packable_r : S      (UNPAIR)
                -> packable_r : l : S      (SWAP)
                -> r : l : S               (gen_reconstruct right)
                -> l : r : S               (SWAP)
                -> pair l r : S            (PAIR) *)
    [prim "UNPAIR" []; prim "SWAP" []]
    @ gen_reconstruct right
    @ [prim "SWAP" []; prim "PAIR" []]
  else
    (* Stack: pair packable_l packable_r : S
                -> packable_l : packable_r : S  (UNPAIR)
                -> l : packable_r : S            (gen_reconstruct left)
                -> packable_r : l : S            (SWAP)
                -> r : l : S                     (gen_reconstruct right)
                -> l : r : S                     (SWAP)
                -> pair l r : S                  (PAIR) *)
    [prim "UNPAIR" []]
    @ gen_reconstruct left
    @ [prim "SWAP" []]
    @ gen_reconstruct right
    @ [prim "SWAP" []; prim "PAIR" []]

let generate_forwarding_code ep =
  let packable_ty = strip_annots (make_packable_type ep.ty) in
  let reconstruct = gen_reconstruct ep.ty in
  seq
    ([
       (* Stack: bytes : storage *)
       prim "UNPACK" [packable_ty];
       (* Stack: option packable_ty : storage *)
       prim
         "IF_NONE"
         [seq (fail_with ("Failed to unpack params for " ^ ep.name)); seq []];
       (* Stack: packable_ty : storage *)
     ]
    @ reconstruct
    @ [
        (* Stack: ep.ty : storage *)
        prim "DIP" [seq [prim "DUP" []]];
        (* Stack: ep.ty : storage : storage *)
        prim "SWAP" [];
        (* Stack: storage : ep.ty : storage *)
        prim ~annots:["%" ^ ep.name] "CONTRACT" [strip_annots ep.ty];
        (* Stack: option (contract ep.ty) : ep.ty : storage *)
        prim "IF_NONE" [seq (fail_with "Target entrypoint not found"); seq []];
        (* Stack: contract ep.ty : ep.ty : storage *)
        (* Pass through the tez the gateway credited to the adapter
           (matches what gateway %call_evm/%call do for Michelson →
           EVM transfers).  Without this, any tez sent along with the
           EVM call would be stranded on the adapter. *)
        prim "AMOUNT" [];
        (* Stack: mutez : contract ep.ty : ep.ty : storage *)
        prim "DIG" [int_node 2];
        (* Stack: ep.ty : mutez : contract ep.ty : storage *)
        prim "TRANSFER_TOKENS" [];
        (* Stack: operation : storage *)
        prim "NIL" [prim "operation" []];
        (* Stack: list operation : operation : storage *)
        prim "SWAP" [];
        (* Stack: operation : list operation : storage *)
        prim "CONS" [];
        (* Stack: list operation : storage *)
        prim "PAIR" [];
        (* Stack: pair (list operation) storage *)
      ])

let gateway_address = "KT18oDJJKXMKhfE1bSuAPGp92pYcwVDiqsPw"

(* Generate the Michelson body of one callback entrypoint.

   A callback entrypoint is invoked by the target contract to
   deliver its result back to the EVM caller that initiated the
   cross-runtime call.  On entry the stack is
       callback_result : storage
   where `storage` is the target's address and `callback_result`
   has the shape expected by the target's original `contract T`
   parameter.

   The generated body:

   1. Verifies SENDER equals the stored target address.  Any other
      caller (including an unrelated Michelson contract trying to
      forge a callback) is rejected with `FAILWITH`.

   2. PACKs `callback_result` into its canonical Michelson bytes.

   3. TRANSFER_TOKENS the bytes to the TezosX gateway's
      `%collect_result : bytes` entrypoint.  The kernel stores
      those bytes in the current CRAC frame's result slot and
      surfaces them as the HTTP response body observed by the EVM
      caller — no adapter-side ABI encoding or `%call_evm` round
      trip is required.

   The EVM caller decodes the bytes using `Michelson.sol`
   helpers. *)

let generate_callback_code _cb =
  seq
    [
      (* Stack: callback_result : storage *)
      (* Reject any tez attached by the target — callbacks are
         signal-only (gateway's %collect_result does not forward
         value).  Without this guard a misbehaving target could
         strand tez on the adapter. *)
      prim "AMOUNT" [];
      (* Stack: mutez : callback_result : storage *)
      prim "PUSH" [prim "mutez" []; int_node 0];
      (* Stack: 0mutez : mutez : callback_result : storage *)
      prim "COMPARE" [];
      (* Stack: int : callback_result : storage *)
      prim "NEQ" [];
      (* Stack: bool : callback_result : storage *)
      prim "IF" [seq (fail_with "Callback must not carry tez"); seq []];
      (* Stack: callback_result : storage *)
      prim "SWAP" [];
      (* Stack: storage : callback_result *)
      prim "DUP" [];
      (* Stack: storage : storage : callback_result *)
      prim "SENDER" [];
      (* Stack: address : storage : storage : callback_result *)
      prim "COMPARE" [];
      (* Stack: int : storage : callback_result *)
      prim "NEQ" [];
      (* Stack: bool : storage : callback_result *)
      prim "IF" [seq (fail_with "Unauthorized callback sender"); seq []];
      (* Stack: storage : callback_result *)
      prim "SWAP" [];
      (* Stack: callback_result : storage *)
      prim "PACK" [];
      (* Stack: packed_bytes : storage *)
      prim "PUSH" [prim "address" []; string_node gateway_address];
      (* Stack: address : packed_bytes : storage *)
      prim ~annots:["%collect_result"] "CONTRACT" [prim "bytes" []];
      (* Stack: option (contract bytes) : packed_bytes : storage *)
      prim "IF_NONE" [seq (fail_with "Gateway not found"); seq []];
      (* Stack: gateway_contract : packed_bytes : storage *)
      prim "PUSH" [prim "mutez" []; int_node 0];
      (* Stack: 0mutez : gateway_contract : packed_bytes : storage *)
      prim "DIG" [int_node 2];
      (* Stack: packed_bytes : 0mutez : gateway_contract : storage *)
      prim "TRANSFER_TOKENS" [];
      (* Stack: operation : storage *)
      prim "NIL" [prim "operation" []];
      (* Stack: list operation : operation : storage *)
      prim "SWAP" [];
      (* Stack: operation : list operation : storage *)
      prim "CONS" [];
      (* Stack: list operation : storage *)
      prim "PAIR" [];
      (* Stack: pair (list operation) storage *)
    ]

(* Stack on entry: pair param storage
   After UNPAIR: param : storage
   IF_LEFT chain selects the matching block (each leaves
   pair (list operation) storage on the stack). *)
let build_code_section eps =
  let all_blocks =
    List.concat_map
      (fun ep ->
        generate_forwarding_code ep
        :: List.map generate_callback_code ep.callbacks)
      eps
  in
  let rec build_dispatch = function
    | [] -> assert false
    | [block] -> block
    | block :: rest -> prim "IF_LEFT" [block; seq [build_dispatch rest]]
  in
  seq [prim "UNPAIR" []; build_dispatch all_blocks]

let generate_contract eps =
  let parameter = prim "parameter" [build_parameter_type eps] in
  let storage = prim "storage" [storage_type] in
  let code = prim "code" [build_code_section eps] in
  Format.asprintf
    "%s ;\n%s ;\n%s\n"
    (render_node parameter)
    (render_node storage)
    (render_node code)

(* Michelson primitives that cannot be packed/unpacked.  Any
   occurrence in an entrypoint parameter type prevents adapter
   generation. *)
let non_packable_prims =
  ["ticket"; "big_map"; "operation"; "sapling_state"; "sapling_transaction"]

(* [lambda] bodies are opaque to [gen_reconstruct] — we have no way to
   rewrite an unpacked [address] back into a [contract T] inside a
   captured lambda.  Rather than emit an adapter that fails to
   typecheck at origination, treat any [lambda] containing a
   [contract] as non-packable. *)
let rec contains_contract = function
  | Micheline.Prim (_, "contract", _, _) -> true
  | Micheline.Prim (_, _, args, _) -> List.exists contains_contract args
  | Micheline.Seq (_, items) -> List.exists contains_contract items
  | _ -> false

let rec find_non_packable = function
  | Micheline.Prim (_, name, _, _)
    when List.mem ~equal:String.equal name non_packable_prims ->
      Some name
  | Micheline.Prim (_, "lambda", args, _)
    when List.exists contains_contract args ->
      Some "lambda"
  (* Stop at [contract T] boundaries: only the address slot is packed,
     so the inner type is irrelevant for PACK/UNPACK round-tripping. *)
  | Micheline.Prim (_, "contract", _, _) -> None
  | Micheline.Prim (_, _, args, _) -> List.find_map find_non_packable args
  | Micheline.Seq (_, items) -> List.find_map find_non_packable items
  | _ -> None

let validate_entrypoint ep =
  let open Lwt_result_syntax in
  match find_non_packable ep.ty with
  | Some prim_name ->
      tzfail (Derive_non_packable_type {entrypoint = ep.name; ty = prim_name})
  | None -> return_unit

let generate ~endpoint ~target () =
  let open Lwt_result_syntax in
  let* entrypoints = get_entrypoints ~endpoint ~target in
  let*? eps = entrypoints_of_list entrypoints in
  if eps = [] then tzfail Derive_no_entrypoints
  else
    let* () = List.iter_es validate_entrypoint eps in
    return (generate_contract eps)
