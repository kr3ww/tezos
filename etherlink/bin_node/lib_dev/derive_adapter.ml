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

type error += Derive_invalid_evm_address of string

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
    (fun (entrypoint, ty) -> Derive_non_packable_type {entrypoint; ty}) ;
  register_error_kind
    `Permanent
    ~id:"evm_node.derive_adapter.invalid_evm_address"
    ~title:"Invalid EVM address"
    ~description:
      "The --for <evm_caller> argument must be a 0x-prefixed, 40-hex-digit \
       Ethereum address."
    Data_encoding.(obj1 (req "value" string))
    (function Derive_invalid_evm_address v -> Some v | _ -> None)
    (fun v -> Derive_invalid_evm_address v)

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
      list of [(name, type)] pairs, one per named entrypoint. The
      name is taken from the `%foo` field annotation; `"default"`
      is used as a fallback.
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

(* Unfold the or-tree of a parameter type into named entrypoints. *)
let unfold_or_tree node =
  let rec aux node =
    match node with
    | Micheline.Prim (_, "or", [left; right], _) -> aux left @ aux right
    | Micheline.Prim (_, _, _, annots) -> (
        match get_field_annot annots with
        | Some name -> [(name, node)]
        | None -> [("default", node)])
    | _ -> [("default", node)]
  in
  aux node

let find_contract_types ep_name ty =
  let open Result_syntax in
  let found = ref [] in
  let rec scan = function
    | Micheline.Prim (_, "contract", [inner_ty], annots) ->
        let cb_name =
          match get_field_annot annots with
          | Some name when name <> ep_name -> ep_name ^ "_" ^ name
          | _ -> ep_name ^ "_callback"
        in
        found := {cb_name; cb_type = inner_ty} :: !found
    | Micheline.Prim (_, _, args, _) -> List.iter scan args
    | Micheline.Seq (_, items) -> List.iter scan items
    | _ -> ()
  in
  scan ty ;
  let cbs = List.rev !found in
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

let fetch_entrypoints_http endpoint kt1 =
  let open Lwt_result_syntax in
  let base_path =
    let p = Uri.path endpoint in
    if p = "" || p = "/" then "" else p
  in
  let uri =
    Uri.with_path
      endpoint
      (Format.asprintf
         "%s/chains/main/blocks/head/context/contracts/%s/entrypoints"
         base_path
         kt1)
  in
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
  | Ok (resp, body_str) -> (
      let status = Cohttp.Response.status resp |> Cohttp.Code.code_of_status in
      if status <> 200 then
        tzfail (Derive_http_error {uri = Uri.to_string uri; status})
      else
        match Data_encoding.Json.from_string body_str with
        | Error _ ->
            tzfail (Derive_parse_error "Invalid JSON response from octez-node")
        | Ok json -> (
            match json with
            | `O fields -> (
                match
                  List.assoc_opt ~equal:String.equal "entrypoints" fields
                with
                | Some (`O ep_fields) ->
                    List.map_es
                      (fun (name, json_val) ->
                        match
                          try
                            Ok
                              (Data_encoding.Json.destruct
                                 micheline_encoding
                                 json_val)
                          with Data_encoding.Json.Cannot_destruct _ as exn ->
                            Error exn
                        with
                        | Ok canonical -> return (name, Micheline.root canonical)
                        | Error exn ->
                            tzfail
                              (Derive_parse_error
                                 (Format.asprintf
                                    "Failed to decode entrypoint %S: %s"
                                    name
                                    (Printexc.to_string exn))))
                      ep_fields
                | _ ->
                    tzfail
                      (Derive_parse_error
                         "Missing 'entrypoints' field in response"))
            | _ -> tzfail (Derive_parse_error "Expected JSON object from RPC")))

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
   - `%foo`, which will forward a call to the target contract
     (body generated in a later commit);
   - one entrypoint per callback carried by `%foo`, which will be
     invoked by the target when it calls back into the adapter
     (body generated in a later commit).

   When at least one target entrypoint carries a callback, a
   `%clear_pending : unit` entrypoint is appended so the adapter
   can atomically reset its pending-callback slot after a
   forwarding operation runs.

   The per-entrypoint shape differs:
   - No-callback entrypoints just carry `bytes` (the PACK'd target
     parameters).
   - Callback-bearing entrypoints carry a pair
         (pair %evm_callback (pair %evm_address string
                                   %evm_method  string)
               %packed_params bytes)
     The `%evm_callback` tells the gateway which EVM address and
     method to call back into; `%packed_params` is the PACK'd
     target parameters, with every `contract T` placeholder
     replaced by `address` (see [make_packable_type]) so the bytes
     can travel through PACK/UNPACK.

   The storage holds the target's address and an optional pending
   callback record:
       (pair %target  address
             %pending (option (pair string string))) *)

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

let storage_type =
  prim
    "pair"
    [
      prim ~annots:["%target"] "address" [];
      prim
        ~annots:["%pending"]
        "option"
        [prim "pair" [prim "string" []; prim "string" []]];
    ]

let adapter_entrypoint_type ep =
  if ep.callbacks <> [] then
    (* Callback-bearing entrypoint: evm_callback tells the gateway
       where to route the result, and packed_params contains the
       PACK'd target-parameter bytes (including callback addresses
       chosen by the EVM caller). *)
    prim
      ~annots:["%" ^ ep.name]
      "pair"
      [
        prim
          ~annots:["%evm_callback"]
          "pair"
          [
            prim ~annots:["%evm_address"] "string" [];
            prim ~annots:["%evm_method"] "string" [];
          ];
        prim ~annots:["%packed_params"] "bytes" [];
      ]
  else
    (* No-callback entrypoint: just the packed params. *)
    prim ~annots:["%" ^ ep.name] "bytes" []

let callback_entrypoint_type cb =
  (* Michelson types are always Prim; this invariant is enforced by the
     parser and the RPC codec. *)
  match cb.cb_type with
  | Micheline.Prim (loc, name, args, _annots) ->
      Micheline.Prim (loc, name, args, ["%" ^ cb.cb_name])
  | _ -> assert false

let has_any_callbacks eps = List.exists (fun ep -> ep.callbacks <> []) eps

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
  let all_types =
    if has_any_callbacks eps then
      all_types @ [prim ~annots:["%clear_pending"] "unit" []]
    else all_types
  in
  build_or all_types

(* Generate the Michelson body of one forwarding entrypoint.

   The job of a forwarding entrypoint is to UNPACK its bytes
   parameter, reconstruct any `contract T` handles that were
   flattened to `address` at PACK time, and TRANSFER_TOKENS to the
   target contract on the caller's behalf.

   For a no-callback entrypoint, on entry the stack is
       bytes : storage
   and the body emits roughly:
       UNPACK packable_ty ; IF_NONE { ... FAILWITH } {} ;
       <reconstruct contract handles> ;
       DIP { DUP ; CAR } ;                (* expose %target *)
       SWAP ;
       CONTRACT %name ty_of_target ;
       IF_NONE { ... FAILWITH } {} ;
       PUSH mutez 0 ; DIG 2 ; TRANSFER_TOKENS ;
       NIL operation ; SWAP ; CONS ; PAIR

   For a callback-bearing entrypoint, on entry the stack is
       (pair (pair evm_address evm_method) packed_bytes) : storage
   and the body additionally records the `%evm_callback` pair in
   the storage's `%pending` slot (refusing re-entry if a callback
   is already pending), and queues a `SELF %clear_pending` self-
   call so that the pending slot is reset if the target never
   calls back. Michelson evaluates emitted operations in DFS order,
   so the forwarding TRANSFER_TOKENS runs first and the
   `%clear_pending` reset runs last in the same transaction.

   [gen_reconstruct] rebuilds `contract T` handles inside
   composite types (pair / or / list / map / option) from the
   `address` placeholders used to make the parameter packable. *)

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

(* Generate instructions to convert a value of the packable type (on top of
   stack) into the original type by turning addresses back into typed
   contracts. *)
let rec gen_reconstruct ty =
  match ty with
  | Micheline.Prim (_, "contract", [inner_ty], _annots) ->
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
      [
        prim
          "IF_LEFT"
          [
            seq (gen_reconstruct left @ [prim "LEFT" [strip_annots right]]);
            seq (gen_reconstruct right @ [prim "RIGHT" [strip_annots left]]);
          ];
      ]
  | Micheline.Prim (_, "list", [elem_ty], _) when has_contract_type elem_ty ->
      [prim "MAP" [seq (gen_reconstruct elem_ty)]]
  | Micheline.Prim (_, "map", [_key_ty; value_ty], _)
    when has_contract_type value_ty ->
      [prim "MAP" [seq ([prim "CDR" []] @ gen_reconstruct value_ty)]]
  | Micheline.Prim (_, "option", [inner_ty], _) when has_contract_type inner_ty
    ->
      [
        prim
          "IF_NONE"
          [
            seq [prim "NONE" [inner_ty]];
            seq (gen_reconstruct inner_ty @ [prim "SOME" []]);
          ];
      ]
  | _ -> []

and gen_reconstruct_pair left right =
  let l = has_contract_type left in
  let r = has_contract_type right in
  if (not l) && not r then []
  else if l && not r then
    [prim "UNPAIR" []] @ gen_reconstruct left @ [prim "PAIR" []]
  else if (not l) && r then
    [prim "UNPAIR" []; prim "SWAP" []]
    @ gen_reconstruct right
    @ [prim "SWAP" []; prim "PAIR" []]
  else
    [prim "UNPAIR" []]
    @ gen_reconstruct left
    @ [prim "SWAP" []]
    @ gen_reconstruct right
    @ [prim "SWAP" []; prim "PAIR" []]

let generate_forwarding_code ?evm_caller_alias ep =
  let has_callbacks = ep.callbacks <> [] in
  let packable_ty = strip_annots (make_packable_type ep.ty) in
  let reconstruct = gen_reconstruct ep.ty in
  let sender_check =
    match evm_caller_alias with
    | None -> []
    | Some alias ->
        (* Verify that SENDER equals the baked-in Michelson alias of
           the authorized EVM caller. *)
        [
          prim "PUSH" [prim "address" []; string_node alias];
          prim "SENDER" [];
          prim "COMPARE" [];
          prim "NEQ" [];
          prim
            "IF"
            [
              seq
                (fail_with
                   "Unauthorized: SENDER is not the authorized EVM caller");
              seq [];
            ];
        ]
  in
  let unpack_and_prepare =
    if has_callbacks then
      sender_check
      @ [
          prim "SWAP" [];
          prim "UNPACK" [packable_ty];
          prim
            "IF_NONE"
            [seq (fail_with ("Failed to unpack params for " ^ ep.name)); seq []];
        ]
      @ reconstruct
      @ [
          prim "DUP" [int_node 3];
          prim "CDR" [];
          prim
            "IF_NONE"
            [
              seq [];
              seq (prim "DROP" [] :: fail_with "Callback already pending");
            ];
          prim "SWAP" [];
          prim "SOME" [];
          prim "DIG" [int_node 2];
          prim "CAR" [];
          prim "PAIR" [];
          prim "SWAP" [];
        ]
    else
      (* No-callback entrypoint: parameter is just bytes (no evm_callback).
         Stack on entry: bytes : storage *)
      sender_check
      @ [
          prim "UNPACK" [packable_ty];
          prim
            "IF_NONE"
            [seq (fail_with ("Failed to unpack params for " ^ ep.name)); seq []];
        ]
      @ reconstruct
  in
  let emit_ops =
    if has_callbacks then
      [
        (* forward_op : new_storage *)
        prim ~annots:["%clear_pending"] "SELF" [];
        prim "PUSH" [prim "mutez" []; int_node 0];
        prim "UNIT" [];
        prim "TRANSFER_TOKENS" [];
        (* clear_op : forward_op : new_storage *)
        prim "NIL" [prim "operation" []];
        prim "SWAP" [];
        prim "CONS" [];
        prim "SWAP" [];
        prim "CONS" [];
        prim "PAIR" [];
      ]
    else
      [
        prim "NIL" [prim "operation" []];
        prim "SWAP" [];
        prim "CONS" [];
        prim "PAIR" [];
      ]
  in
  let initial_unpair =
    (* Only callback entrypoints have a pair parameter; no-callback
       entrypoints take just bytes. *)
    if has_callbacks then [prim "UNPAIR" []] else []
  in
  seq
    (initial_unpair @ unpack_and_prepare
    @ [
        prim "DIP" [seq [prim "DUP" []; prim "CAR" []]];
        prim "SWAP" [];
        prim ~annots:["%" ^ ep.name] "CONTRACT" [strip_annots ep.ty];
        prim "IF_NONE" [seq (fail_with "Target entrypoint not found"); seq []];
        prim "PUSH" [prim "mutez" []; int_node 0];
        prim "DIG" [int_node 2];
        prim "TRANSFER_TOKENS" [];
      ]
    @ emit_ops)

let gateway_address = "KT18oDJJKXMKhfE1bSuAPGp92pYcwVDiqsPw"

(* Generate the Michelson body of one callback entrypoint.

   A callback entrypoint is invoked by the target contract to deliver
   its result back to the EVM caller that initiated the cross-runtime
   call. On entry the stack is
       callback_result : storage
   where `callback_result` has the shape expected by the target's
   original `contract T` parameter.

   The generated body:

   1. Verifies SENDER equals the stored `%target` address. Any other
      caller (including an unrelated Michelson contract trying to
      forge a callback) is rejected with `FAILWITH`.

   2. Reads the `%pending` evm_callback pair from storage (failing if
      empty), so that only a callback matching an in-flight forwarding
      call is accepted.

   3. PACKs `callback_result` into its canonical Michelson bytes, then
      wraps those bytes in Ethereum ABI `bytes` encoding:
          offset(32) ++ length(32) ++ data ++ zero_padding(32)
      The 32-byte length field is built by computing
      BYTES(2^256 + len) and SLICE-ing bytes [1..33) out of the
      resulting 33-byte value. That trick works for any length
      without truncation and avoids a custom nat-to-bytes loop.

   4. Builds the gateway's `%call_evm` parameter
          (pair string                      (* evm_address *)
                (pair string                (* evm_method *)
                      (pair bytes            (* ABI-encoded result *)
                            (option (contract bytes)))))
                                             (* no further callback *)
      and TRANSFER_TOKENS'es it to the gateway at [gateway_address].

   5. Clears the `%pending` slot (setting it to None) and emits the
      single outgoing operation. *)

let generate_callback_code _cb =
  seq
    [
      (* Verify SENDER is the target contract *)
      prim "SWAP" [];
      prim "DUP" [];
      prim "CAR" [];
      prim "SENDER" [];
      prim "COMPARE" [];
      prim "NEQ" [];
      prim "IF" [seq (fail_with "Unauthorized callback sender"); seq []];
      (* Stack: storage : callback_result *)
      prim "DUP" [];
      prim "CDR" [];
      prim "IF_NONE" [seq (fail_with "No pending callback"); seq []];
      prim "DIG" [int_node 2];
      prim "PACK" [];
      (* Stack: packed_bytes : (pair evm_addr evm_method) : storage *)
      (* ABI-encode packed_bytes as a (bytes) parameter:
         offset(32) ++ length(32) ++ data ++ zero_padding(32)
         Length is encoded as 32-byte big-endian via BYTES(2^256 + len)
         then SLICE to extract bytes [1..33). Works for any length. *)
      prim "DUP" [];
      prim "SIZE" [];
      (* len_nat : packed_bytes : ... *)
      prim
        "PUSH"
        [prim "nat" []; Micheline.Int (no_loc, Z.shift_left Z.one 256)];
      (* 2^256 : len_nat : packed_bytes : ... *)
      prim "ADD" [];
      prim "BYTES" [];
      (* 33-byte value : packed_bytes : ... *)
      (* Stack: 33-bytes : packed_bytes : ... *)
      (* SLICE :: nat(offset) : nat(length) : bytes : S -> option bytes : S *)
      prim "PUSH" [prim "nat" []; int_node 32];
      prim "PUSH" [prim "nat" []; int_node 1];
      (* Stack: 1 : 32 : 33-bytes : packed_bytes : ... *)
      prim "SLICE" [];
      prim "IF_NONE" [seq (fail_with "ABI length encoding failed"); seq []];
      (* abi_length(32) : packed_bytes : ... *)
      prim "SWAP" [];
      (* packed_bytes : abi_length : ... *)
      prim
        "PUSH"
        [prim "bytes" []; Micheline.Bytes (no_loc, Bytes.make 32 '\x00')];
      (* 32_zeros : packed_bytes : abi_length : ... *)
      prim "SWAP" [];
      prim "CONCAT" [];
      (* padded_data : abi_length : ... *)
      prim "SWAP" [];
      prim "CONCAT" [];
      (* (abi_length ++ padded_data) : (pair evm_addr evm_method) : storage *)
      prim
        "PUSH"
        [
          prim "bytes" [];
          Micheline.Bytes
            ( no_loc,
              let b = Bytes.make 32 '\x00' in
              Bytes.set b 31 '\x20' ;
              b );
        ];
      (* abi_offset : (abi_length ++ padded_data) : ... *)
      prim "CONCAT" [];
      (* abi_encoded_bytes : (pair evm_addr evm_method) : storage *)
      prim "SWAP" [];
      (* (pair evm_addr evm_method) : abi_encoded_bytes : storage *)
      prim "UNPAIR" [];
      (* evm_addr : evm_method : abi_encoded_bytes : storage *)
      prim
        "DIP"
        [
          seq
            [
              (* evm_method : abi_encoded_bytes : storage *)
              prim "SWAP" [];
              (* abi_encoded_bytes : evm_method : storage *)
              prim "NONE" [prim "contract" [prim "bytes" []]];
              prim "SWAP" [];
              prim "PAIR" [];
              prim "SWAP" [];
              prim "PAIR" [];
              (* (pair evm_method (pair abi_encoded_bytes None)) : storage *)
            ];
        ];
      (* evm_addr : (pair evm_method (pair packed_bytes None)) : storage *)
      prim "PAIR" [];
      prim "PUSH" [prim "address" []; string_node gateway_address];
      prim
        ~annots:["%call_evm"]
        "CONTRACT"
        [
          prim
            "pair"
            [
              prim "string" [];
              prim
                "pair"
                [
                  prim "string" [];
                  prim
                    "pair"
                    [
                      prim "bytes" [];
                      prim "option" [prim "contract" [prim "bytes" []]];
                    ];
                ];
            ];
        ];
      prim "IF_NONE" [seq (fail_with "Gateway not found"); seq []];
      prim "PUSH" [prim "mutez" []; int_node 0];
      prim "DIG" [int_node 2];
      prim "TRANSFER_TOKENS" [];
      prim "SWAP" [];
      prim "CAR" [];
      prim "NONE" [prim "pair" [prim "string" []; prim "string" []]];
      prim "SWAP" [];
      prim "PAIR" [];
      prim "SWAP" [];
      prim "NIL" [prim "operation" []];
      prim "SWAP" [];
      prim "CONS" [];
      prim "PAIR" [];
    ]

(* Generate the Michelson body of the adapter's `%clear_pending`
   entrypoint.

   This entrypoint is enqueued by [generate_forwarding_code] as a
   self-call that runs right after the forwarding TRANSFER_TOKENS.
   Its job is to reset the `%pending` callback slot to None so that
   a forwarding call which never results in a callback does not
   leave the adapter stuck with a stale pending record.

   On entry the stack is
       unit : storage

   The generated body:

   1. DROPs the `unit` parameter.
   2. Guards with `SENDER == SELF_ADDRESS`; any external caller is
      rejected with `FAILWITH`.
   3. Keeps `%target` unchanged and rebuilds the storage with
      `%pending = None`.
   4. Emits no operations.

   Michelson evaluates emitted operations in DFS order, so the
   forwarding TRANSFER_TOKENS runs before this self-call. If the
   target did call back during forwarding, the callback entrypoint
   has already cleared the slot; this self-call then re-clears an
   already-empty slot (a no-op). If the target did not call back,
   this self-call is the one that actually clears it. *)

let generate_clear_pending_code =
  seq
    [
      (* Stack: unit : storage *)
      prim "DROP" [];
      (* storage *)
      prim "SELF_ADDRESS" [];
      prim "SENDER" [];
      prim "COMPARE" [];
      prim "NEQ" [];
      prim "IF" [seq (fail_with "Unauthorized clear_pending caller"); seq []];
      (* storage *)
      prim "CAR" [];
      (* target *)
      prim "NONE" [prim "pair" [prim "string" []; prim "string" []]];
      (* None : target *)
      prim "SWAP" [];
      prim "PAIR" [];
      (* (target, None) *)
      prim "NIL" [prim "operation" []];
      prim "PAIR" [];
    ]

let build_code_section ?evm_caller_alias eps =
  let all_blocks =
    List.concat_map
      (fun ep ->
        generate_forwarding_code ?evm_caller_alias ep
        :: List.map generate_callback_code ep.callbacks)
      eps
  in
  let all_blocks =
    if has_any_callbacks eps then all_blocks @ [generate_clear_pending_code]
    else all_blocks
  in
  let rec build_dispatch = function
    | [] -> assert false
    | [block] -> block
    | block :: rest -> prim "IF_LEFT" [block; seq [build_dispatch rest]]
  in
  seq [prim "UNPAIR" []; build_dispatch all_blocks]

let generate_contract ?evm_caller_alias eps =
  let parameter = prim "parameter" [build_parameter_type eps] in
  let storage = prim "storage" [storage_type] in
  let code = prim "code" [build_code_section ?evm_caller_alias eps] in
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

let rec find_non_packable = function
  | Micheline.Prim (_, name, _, _)
    when List.mem ~equal:String.equal name non_packable_prims ->
      Some name
  | Micheline.Prim (_, _, args, _) -> List.find_map find_non_packable args
  | Micheline.Seq (_, items) -> List.find_map find_non_packable items
  | _ -> None

let validate_entrypoint ep =
  let open Lwt_result_syntax in
  match find_non_packable ep.ty with
  | Some prim_name ->
      tzfail (Derive_non_packable_type {entrypoint = ep.name; ty = prim_name})
  | None -> return_unit

(* Validate an EVM address string and return its canonical lowercase
   [0x]-prefixed form. The kernel lowercases before computing the
   Michelson alias; we must do the same so that a checksummed input
   produces the same KT1 alias as the runtime SENDER. *)
let normalize_evm_address evm_address =
  let open Result_syntax in
  match Misc.normalize_hex evm_address with
  | Error _ -> tzfail (Derive_invalid_evm_address evm_address)
  | Ok (`Hex hex) ->
      if String.length hex <> 40 then
        tzfail (Derive_invalid_evm_address evm_address)
      else return ("0x" ^ hex)

let compute_michelson_alias evm_address =
  (* Match the kernel's alias computation: BLAKE2b-160 of the
     lowercase EVM address string, encoded as KT1. *)
  let open Result_syntax in
  let* normalized = normalize_evm_address evm_address in
  let (Tezos_crypto.Hacl.Blake2b.Hash hash) =
    Tezos_crypto.Hacl.Blake2b.direct (Bytes.of_string normalized) 20
  in
  return
    Tezlink_imports.Imported_protocol.Contract_hash.(
      of_bytes_exn hash |> to_b58check)

let generate ~endpoint ~target ?evm_caller () =
  let open Lwt_result_syntax in
  let* entrypoints = get_entrypoints ~endpoint ~target in
  let*? eps = entrypoints_of_list entrypoints in
  if eps = [] then tzfail Derive_no_entrypoints
  else
    let* () = List.iter_es validate_entrypoint eps in
    let*? evm_caller_alias =
      match evm_caller with
      | None -> Ok None
      | Some addr ->
          let open Result_syntax in
          let* alias = compute_michelson_alias addr in
          return (Some alias)
    in
    return (generate_contract ?evm_caller_alias eps)
