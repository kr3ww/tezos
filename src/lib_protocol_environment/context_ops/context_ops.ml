(*****************************************************************************)
(*                                                                           *)
(* SPDX-License-Identifier: MIT                                              *)
(* Copyright (c) 2021-2024 Nomadic Labs <contact@nomadic-labs.com>           *)
(*                                                                           *)
(*****************************************************************************)

(* Backend-agnostic operations on the context *)

module Profiler =
  Tezos_protocol_environment.Environment_profiler.Context_ops_profiler

module Environment_context = Tezos_protocol_environment.Context
module Memory_context = Tezos_protocol_environment.Memory_context
module Brassaia = Tezos_context_brassaia.Tezos_context.Context

module Brassaia_memory =
  Tezos_context_brassaia_memory.Tezos_context_memory.Context

module Brassaia_memory_context =
  Tezos_protocol_environment.Brassaia_memory_context
module Tezedge = Tezos_context_tezedge.Context

let err_implementation_mismatch =
  Tezos_protocol_environment.err_implementation_mismatch

module Events = struct
  include Internal_event.Simple

  let section = ["node"; "context_ops"]

  let initializing_context =
    declare_2
      ~section
      ~level:Notice
      ~name:"initializing_context"
      ~msg:"initializing {context} context at {path}"
      ("context", Data_encoding.string)
      ("path", Data_encoding.string)

  let warning_experimental =
    declare_0
      ~section
      ~level:Warning
      ~name:"duocontext_warning_experimental"
      ~msg:"creating a duo context with Brassaia and Irmin."
      ()
end

module Duo_context = Duo_context_lib.Duo_context
module Duo_memory_context = Duo_context_lib.Duo_memory_context
module Duo_irmin_tezedge_context = Duo_context_lib.Duo_irmin_tezedge_context

(** Values of type [index] are used to [checkout] contexts specified by their hash. *)
type index =
  | Disk_index of Context.index
  | Memory_index of Tezos_context_memory.Context.index
  | Brassaia_index of Brassaia.index
  | Brassaia_memory_index of Brassaia_memory.index
  | Duo_index of Duo_context.index
  | Duo_memory_index of Duo_memory_context.index
  | Tezedge_index of Tezedge.index
  | Duo_irmin_tezedge_index of Duo_irmin_tezedge_context.index

open Environment_context

type t = Environment_context.t

type block_cache = Environment_context.block_cache

let err_impl_mismatch ~got =
  err_implementation_mismatch
    ~expected:"shell, memory, brassaia or brassaia_memory"
    ~got

let starts_with ~prefix s =
  let prefix_len = String.length prefix in
  String.length s >= prefix_len
  && String.equal (String.sub s 0 prefix_len) prefix

let string_contains ~sub s =
  let len = String.length s and sub_len = String.length sub in
  let rec aux idx =
    if idx + sub_len > len then false
    else if String.sub s idx sub_len = sub then true
    else aux (idx + 1)
  in
  if sub_len = 0 then true else aux 0

let concat_dir root context = Filename.(concat root context)

let backend_variable = "TEZOS_CONTEXT_BACKEND"

type disk_backend = Disk_irmin | Disk_brassaia | Disk_tezedge

type duo_disk_layout = {
  first_backend : disk_backend;
  first_context_path : string option;
  second_backend : disk_backend;
  second_context_path : string option;
}

type backend_kind =
  | Backend_brassaia
  | Backend_irmin
  | Backend_tezedge
  | Backend_duo

type backend_spec = {
  backend : backend_kind;
  duo_disk_layout : duo_disk_layout option;
}

let default_duo_disk_layout =
  {
    first_backend = Disk_irmin;
    first_context_path = Some "irmin_context";
    second_backend = Disk_brassaia;
    second_context_path = Some "brassaia_context";
  }

let default_duo_irmin_tezedge_layout =
  {
    first_backend = Disk_irmin;
    first_context_path = Some "irmin_context";
    second_backend = Disk_tezedge;
    second_context_path = Some "tezedge_context";
  }

let invalid_duo_backend_value value msg =
  Fmt.failwith "Invalid value for %s (%s): %s" backend_variable value msg

let disk_backend_to_string = function
  | Disk_irmin -> "irmin"
  | Disk_brassaia -> "brassaia"
  | Disk_tezedge -> "tezedge"

let disk_backend_of_string value =
  match String.lowercase_ascii (String.trim value) with
  | "irmin" -> Disk_irmin
  | "brassaia" -> Disk_brassaia
  | "tezedge" -> Disk_tezedge
  | other ->
      invalid_duo_backend_value
        value
        (Printf.sprintf "unknown context backend '%s'" other)

let default_duo_path = function
  | Disk_irmin -> "irmin_context"
  | Disk_brassaia -> "brassaia_context"
  | Disk_tezedge -> "tezedge_context"

let resolve_duo_path backend layout =
  let path_opt =
    if layout.first_backend = backend then layout.first_context_path
    else if layout.second_backend = backend then layout.second_context_path
    else
      invalid_duo_backend_value
        "duo"
        (Printf.sprintf
           "backend %s is missing from the duo specification"
           (disk_backend_to_string backend))
  in
  match path_opt with
  | Some path when String.trim path <> "" -> path
  | _ -> default_duo_path backend

type normalized_duo_layout =
  | Duo_irmin_brassaia of {irmin_path : string; brassaia_path : string}
  | Duo_irmin_tezedge of {irmin_path : string; tezedge_path : string}

let classify_duo_layout layout =
  let has backend =
    if layout.first_backend = backend || layout.second_backend = backend then
      Some (resolve_duo_path backend layout)
    else None
  in
  match (has Disk_irmin, has Disk_brassaia, has Disk_tezedge) with
  | Some irmin_path, Some brassaia_path, _ ->
      Duo_irmin_brassaia {irmin_path; brassaia_path}
  | Some irmin_path, _, Some tezedge_path ->
      Duo_irmin_tezedge {irmin_path; tezedge_path}
  | _ ->
      invalid_duo_backend_value
        "duo"
        "duo mode requires either (irmin, brassaia) or (irmin, tezedge) \
         contexts"

let rec skip_whitespace s idx =
  if idx < String.length s then
    match s.[idx] with
    | ' ' | '\t' | '\n' | '\r' -> skip_whitespace s (idx + 1)
    | _ -> idx
  else idx

let parse_parenthesized_section ~value s idx =
  let len = String.length s in
  let idx = skip_whitespace s idx in
  if idx >= len || s.[idx] <> '(' then
    invalid_duo_backend_value value "expected '(' when parsing duo backend"
  else
    let closing =
      try String.index_from s (idx + 1) ')'
      with Not_found ->
        invalid_duo_backend_value
          value
          "missing closing ')' when parsing duo backend"
    in
    let content = String.sub s (idx + 1) (closing - idx - 1) in
    let next_idx = closing + 1 in
    (content, next_idx)

let parse_duo_disk_layout ~value spec =
  let len = String.length spec in
  let entries_content, final_idx = parse_parenthesized_section ~value spec 0 in
  let final_idx = skip_whitespace spec final_idx in
  if final_idx <> len then
    invalid_duo_backend_value
      value
      "unexpected characters after duo specification" ;
  let entries =
    entries_content |> String.split_on_char ','
    |> List.filter_map (fun entry ->
           let trimmed = String.trim entry in
           if trimmed = "" then None else Some trimmed)
  in
  let parse_entry entry =
    let backend, path =
      match String.index_opt entry ':' with
      | None -> (entry, None)
      | Some sep ->
          let backend = String.sub entry 0 sep |> String.trim in
          let path =
            String.sub entry (sep + 1) (String.length entry - sep - 1)
            |> String.trim
          in
          (backend, if path = "" then None else Some path)
    in
    let backend =
      if backend = "" then
        invalid_duo_backend_value
          value
          "backend name cannot be empty in duo specification"
      else disk_backend_of_string backend
    in
    (backend, path)
  in
  match List.map parse_entry entries with
  | [(backend_a, path_a); (backend_b, path_b)] ->
      if backend_a = backend_b then
        invalid_duo_backend_value
          value
          "the same backend cannot be specified twice in duo mode" ;
      {
        first_backend = backend_a;
        first_context_path = path_a;
        second_backend = backend_b;
        second_context_path = path_b;
      }
  | _ ->
      invalid_duo_backend_value
        value
        "expected exactly two entries in duo specification"

let parse_duo_layout_from_value raw =
  let trimmed = String.trim raw in
  if String.length trimmed <= 3 then None
  else
    let spec =
      String.sub trimmed 3 (String.length trimmed - 3) |> String.trim
    in
    if spec = "" then None else Some (parse_duo_disk_layout ~value:trimmed spec)

let backend_spec () =
  let backend_value = Sys.getenv_opt backend_variable in
  let trimmed_backend = Option.map String.trim backend_value in
  let lower_backend = Option.map String.lowercase_ascii trimmed_backend in
  let parse_duo_layout () =
    match trimmed_backend with
    | Some raw -> parse_duo_layout_from_value raw
    | None -> None
  in
  let make_duo layout =
    {backend = Backend_duo; duo_disk_layout = Some layout}
  in
  match lower_backend with
  | Some "tezedge" -> {backend = Backend_tezedge; duo_disk_layout = None}
  | Some "duo_tezedge" -> make_duo default_duo_irmin_tezedge_layout
  | Some lower when starts_with ~prefix:"duo" lower ->
      let layout =
        Option.value (parse_duo_layout ()) ~default:default_duo_disk_layout
      in
      make_duo layout
  | Some "brassaia" -> {backend = Backend_brassaia; duo_disk_layout = None}
  | Some "irmin" -> {backend = Backend_irmin; duo_disk_layout = None}
  | None -> {backend = Backend_brassaia; duo_disk_layout = None}
  | Some other ->
      Fmt.failwith
        "You tried to initialise the context with %s, this is not a known \
         context. Try `irmin` or `brassaia`"
        other

let backend_spec () = backend_spec_from_env (Sys.getenv_opt backend_variable)

let context_dir root =
  let spec = backend_spec () in
  match spec.backend with
  | Backend_duo ->
      let layout =
        Option.value ~default:default_duo_disk_layout spec.duo_disk_layout
      in
      let path = resolve_duo_path layout.first_backend layout in
      concat_dir root path
  | Backend_brassaia | Backend_irmin | Backend_tezedge ->
      concat_dir root "context"

let do_not_use__brassaia_dir root = concat_dir root "brassaia_context"

let do_not_use__is_duo () =
  match backend_spec () with {backend = Backend_duo; _} -> true | _ -> false

type context_kind = Kind_irmin | Kind_brassaia | Kind_tezedge

let context_kind_to_string = function
  | Kind_irmin -> "irmin"
  | Kind_brassaia -> "brassaia"
  | Kind_tezedge -> "tezedge"

let context_kind_of_string = function
  | "irmin" -> Some Kind_irmin
  | "brassaia" -> Some Kind_brassaia
  | "tezedge" -> Some Kind_tezedge
  | _ -> None

let disk_backend_to_kind = function
  | Disk_irmin -> Kind_irmin
  | Disk_brassaia -> Kind_brassaia
  | Disk_tezedge -> Kind_tezedge

let marker_path ~data_dir ~dir_name =
  Filename.concat data_dir (dir_name ^ ".kind")

let read_context_kind ~data_dir ~dir_name =
  let open Lwt_syntax in
  let marker = marker_path ~data_dir ~dir_name in
  let* exists = Lwt_unix.file_exists marker in
  if not exists then return_none
  else
    let* contents =
      Lwt.catch
        (fun () ->
          Lwt_io.with_file ~mode:Lwt_io.Input marker (fun ic ->
              Lwt_io.read_line_opt ic))
        (fun _exn -> Lwt.return_none)
    in
    match contents with
    | None -> return_none
    | Some raw ->
        let normalized = String.lowercase_ascii (String.trim raw) in
        Lwt.return (context_kind_of_string normalized)

let ensure_marker_matches_backend ~data_dir ~dir_name backend =
  let open Lwt_syntax in
  let expected_kind = disk_backend_to_kind backend in
  let* existing_kind = read_context_kind ~data_dir ~dir_name in
  match existing_kind with
  | None -> return_unit
  | Some kind when kind = expected_kind -> return_unit
  | Some kind ->
      Fmt.failwith
        "The '%s' directory is tagged as %s but TEZOS_CONTEXT_BACKEND=%s. %s"
        dir_name
        (context_kind_to_string kind)
        (context_kind_to_string expected_kind)
        "Clean it or restart with the backend that created it to keep the data."

module Internal_for_tests = struct
  let backend_spec_from_string value = backend_spec_from_env value

  let check_marker_matches_backend ~data_dir ~dir_name backend =
    Lwt.catch
      (fun () ->
        let open Lwt_syntax in
        let* () = ensure_marker_matches_backend ~data_dir ~dir_name backend in
        Lwt.return (Ok ()))
      (fun exn -> Lwt.return (Error (Printexc.to_string exn)))

  let classify_duo_layout_from_string value =
    match backend_spec_from_env value with
    | {backend = Backend_duo; duo_disk_layout = Some layout} -> (
        try
          let _ = classify_duo_layout layout in
          Ok ()
        with Failure msg | Invalid_argument msg -> Error msg)
    | _ -> Error "not a duo backend"
end

let known_context_directories ~data_dir =
  let is_dir path =
    try (Unix.stat path).Unix.st_kind = Unix.S_DIR
    with Unix.Unix_error (_, _, _) -> false
  in
  let add_dir_if_exists path acc = if is_dir path then path :: acc else acc in
  let configured_paths =
    let spec = backend_spec () in
    match spec.backend with
    | Backend_brassaia | Backend_irmin | Backend_tezedge ->
        [concat_dir data_dir "context"]
    | Backend_duo -> (
        let layout =
          Option.value ~default:default_duo_disk_layout spec.duo_disk_layout
        in
        match classify_duo_layout layout with
        | Duo_irmin_brassaia {irmin_path; brassaia_path} ->
            [concat_dir data_dir irmin_path; concat_dir data_dir brassaia_path]
        | Duo_irmin_tezedge {irmin_path; tezedge_path} ->
            [concat_dir data_dir irmin_path; concat_dir data_dir tezedge_path])
  in
  let entries =
    try Array.to_list (Sys.readdir data_dir) with Sys_error _ -> []
  in
  let from_markers acc entry =
    if Filename.check_suffix entry ".kind" then
      let base = Filename.chop_suffix entry ".kind" in
      add_dir_if_exists (Filename.concat data_dir base) acc
    else acc
  in
  let context_like acc entry =
    let lower = String.lowercase_ascii entry in
    if string_contains ~sub:"context" lower then
      add_dir_if_exists (Filename.concat data_dir entry) acc
    else acc
  in
  configured_paths
  |> List.fold_left (fun acc path -> add_dir_if_exists path acc) []
  |> fun acc ->
  List.fold_left from_markers acc entries |> fun acc ->
  List.fold_left context_like acc entries |> List.sort_uniq String.compare

let init_backend ?duo_disk_layout ~kind ?patch_context ?readonly ?index_log_size
    ~data_dir () =
  let open Lwt_syntax in
  let* () =
    match backend_spec () with
    | {backend = Backend_brassaia; _} ->
        ensure_marker_matches_backend
          ~data_dir
          ~dir_name:"context"
          Disk_brassaia
    | {backend = Backend_irmin; _} ->
        ensure_marker_matches_backend ~data_dir ~dir_name:"context" Disk_irmin
    | {backend = Backend_tezedge; _} ->
        ensure_marker_matches_backend ~data_dir ~dir_name:"context" Disk_tezedge
    | {backend = Backend_duo; duo_disk_layout} -> (
        let layout =
          Option.value ~default:default_duo_disk_layout duo_disk_layout
        in
        let normalized = classify_duo_layout layout in
        match normalized with
        | Duo_irmin_brassaia {irmin_path; brassaia_path} ->
            let* () =
              ensure_marker_matches_backend
                ~data_dir
                ~dir_name:irmin_path
                Disk_irmin
            in
            ensure_marker_matches_backend
              ~data_dir
              ~dir_name:brassaia_path
              Disk_brassaia
        | Duo_irmin_tezedge {irmin_path; tezedge_path} ->
            let* () =
              ensure_marker_matches_backend
                ~data_dir
                ~dir_name:irmin_path
                Disk_irmin
            in
            ensure_marker_matches_backend
              ~data_dir
              ~dir_name:tezedge_path
              Disk_tezedge)
  in
  let init_context ?(context_path = "context") () =
    let context_dir = concat_dir data_dir context_path in
    let* () = Events.(emit initializing_context) ("irmin", context_path) in
    let patch_context =
      Option.map
        (fun f context ->
          let open Lwt_result_syntax in
          let* context = f (Shell_context.wrap_disk_context context) in
          return @@ Shell_context.unwrap_disk_context context)
        patch_context
    in
    Context.init ?patch_context ?readonly ?index_log_size context_dir
  in

  let init_brassaia_context ?(context_path = "context") () =
    let context_dir = concat_dir data_dir context_path in
    let* () = Events.(emit initializing_context) ("brassaia", context_dir) in
    let patch_context =
      Option.map
        (fun f context ->
          let open Lwt_result_syntax in
          let* context = f (Brassaia_context.wrap_disk_context context) in
          return @@ Brassaia_context.unwrap_disk_context context)
        patch_context
    in
    Brassaia.init ?patch_context ?readonly ?index_log_size context_dir
  in

  let default_context_dir = concat_dir data_dir "context" in

  let init_tezedge_context ?(context_path = "context") () =
    let context_dir = concat_dir data_dir context_path in
    let* () = Events.(emit initializing_context) ("tezedge", context_dir) in
    let patch_context =
      Option.map
        (fun f context ->
          let open Lwt_result_syntax in
          let* context = f (Tezedge_context.wrap_context context) in
          return @@ Tezedge_context.unwrap_disk_context context)
        patch_context
    in
    Lwt.return (Tezedge.init ?patch_context context_dir)
  in

  let open Lwt_syntax in
  match kind with
  | `Disk ->
      let+ index = init_context () in
      Disk_index index
  | `Memory ->
      let+ index =
        Tezos_context_memory.Context.init
          ?readonly
          ?index_log_size
          default_context_dir
      in
      Memory_index index
  | `Brassaia ->
      let+ index = init_brassaia_context () in
      Brassaia_index index
  | `Brassaia_memory ->
      let+ index =
        Brassaia_memory.init ?readonly ?index_log_size default_context_dir
      in
      Brassaia_memory_index index
  | `Duo_index -> (
      let layout =
        Option.value ~default:default_duo_disk_layout duo_disk_layout
      in
      let normalized = classify_duo_layout layout in
      match normalized with
      | Duo_irmin_brassaia {irmin_path; brassaia_path} ->
          let* irmin_index = init_context ~context_path:irmin_path () in
          let+ brassaia_index =
            init_brassaia_context ~context_path:brassaia_path ()
          in
          Duo_index (Duo_context.make_index irmin_index brassaia_index)
      | Duo_irmin_tezedge _ ->
          invalid_duo_backend_value
            "duo"
            "Irmin/Tezedge duo mode must be run with disk contexts and is \
             incompatible with the legacy Irmin/Brassaia duo backend.")
  | `Duo_index_memory -> (
      let layout =
        Option.value ~default:default_duo_disk_layout duo_disk_layout
      in
      match classify_duo_layout layout with
      | Duo_irmin_brassaia _ ->
          let* irmin_index =
            Tezos_context_memory.Context.init
              ?readonly
              ?index_log_size
              (concat_dir data_dir "irmin_memory_context")
          in
          let+ brassaia_index =
            Brassaia_memory.init
              ?readonly
              ?index_log_size
              (concat_dir data_dir "brassaia_memory_context")
          in
          Duo_memory_index
            (Duo_memory_context.make_index irmin_index brassaia_index)
      | Duo_irmin_tezedge _ ->
          invalid_duo_backend_value
            "duo"
            "Irmin/Tezedge duo mode is not supported for in-memory contexts.")
  | `Tezedge ->
      let* tezedge_index = init_tezedge_context () in
      return (Tezedge_index tezedge_index)
  | `Duo_tezedge -> (
      let layout =
        Option.value ~default:default_duo_irmin_tezedge_layout duo_disk_layout
      in
      match classify_duo_layout layout with
      | Duo_irmin_tezedge {irmin_path; tezedge_path} ->
          let* irmin_index = init_context ~context_path:irmin_path () in
          let+ tezedge_index =
            init_tezedge_context ~context_path:tezedge_path ()
          in
          Duo_irmin_tezedge_index
            (Duo_irmin_tezedge_context.make_index irmin_index tezedge_index)
      | Duo_irmin_brassaia _ ->
          invalid_duo_backend_value
            "duo"
            "Irmin/Brassaia duo mode cannot initialize the Tezedge backend.")

let init ~kind ?patch_context ?readonly ?index_log_size ~data_dir () =
  let open Lwt_syntax in
  () [@profiler.record {verbosity = Notice} "Context init"] ;
  let spec = backend_spec () in
  match spec.backend with
  | Backend_tezedge ->
      init_backend
        ~kind:`Tezedge
        ?patch_context
        ?readonly
        ?index_log_size
        ~data_dir
        ()
  | Backend_brassaia -> (
      match kind with
      | `Disk ->
          init_backend
            ~kind:`Brassaia
            ?patch_context
            ?readonly
            ?index_log_size
            ~data_dir
            ()
      | `Memory ->
          init_backend
            ~kind:`Brassaia_memory
            ?patch_context
            ?readonly
            ?index_log_size
            ~data_dir
            ()
      | _ ->
          init_backend
            ~kind
            ?patch_context
            ?readonly
            ?index_log_size
            ~data_dir
            ())
  | Backend_irmin ->
      init_backend ~kind ?patch_context ?readonly ?index_log_size ~data_dir ()
  | Backend_duo -> (
      let layout =
        Option.value ~default:default_duo_disk_layout spec.duo_disk_layout
      in
      let normalized_layout = classify_duo_layout layout in
      match kind with
      | `Disk -> (
          let* () = Events.(emit warning_experimental) () in
          match normalized_layout with
          | Duo_irmin_brassaia _ ->
              init_backend
                ~duo_disk_layout:layout
                ~kind:`Duo_index
                ?patch_context
                ?readonly
                ?index_log_size
                ~data_dir
                ()
          | Duo_irmin_tezedge _ ->
              init_backend
                ~duo_disk_layout:layout
                ~kind:`Duo_tezedge
                ?patch_context
                ?readonly
                ?index_log_size
                ~data_dir
                ())
      | `Memory -> (
          let* () = Events.(emit warning_experimental) () in
          match normalized_layout with
          | Duo_irmin_brassaia _ ->
              init_backend
                ~duo_disk_layout:layout
                ~kind:`Duo_index_memory
                ?patch_context
                ?readonly
                ?index_log_size
                ~data_dir
                ()
          | Duo_irmin_tezedge _ ->
              invalid_duo_backend_value
                "duo"
                "Irmin/Tezedge duo mode does not support in-memory contexts.")
      | _ ->
          init_backend
            ~duo_disk_layout:layout
            ~kind
            ?patch_context
            ?readonly
            ?index_log_size
            ~data_dir
            ())

let index (context : Environment_context.t) =
  match[@profiler.span_f {verbosity = Notice} ["context_ops"; "index"]]
    context
  with
  | Context {kind = Shell_context.Context; ctxt; _} ->
      Disk_index (Context.index ctxt)
  | Context {kind = Memory_context.Context; ctxt; _} ->
      Memory_index (Tezos_context_memory.Context.index ctxt)
  | Context {kind = Brassaia_context.Context; ctxt; _} ->
      Brassaia_index (Brassaia.index ctxt)
  | Context {kind = Brassaia_memory_context.Context; ctxt; _} ->
      Brassaia_memory_index (Brassaia_memory.index ctxt)
  | Context {kind = Duo_context.Context; ctxt; _} ->
      Duo_index (Duo_context.index ctxt)
  | Context {kind = Duo_memory_context.Context; ctxt; _} ->
      Duo_memory_index (Duo_memory_context.index ctxt)
  | Context {kind = Tezedge_context.Context; ctxt; _} ->
      Tezedge_index (Tezedge.index ctxt)
  | Context {kind = Duo_irmin_tezedge_context.Context; ctxt; _} ->
      Duo_irmin_tezedge_index (Duo_irmin_tezedge_context.index ctxt)
  | Context t -> err_impl_mismatch ~got:t.impl_name

let mem (context : Environment_context.t) key =
  match[@profiler.span_s {verbosity = Notice} ["context_ops"; "mem"]]
    context
  with
  | Context {kind = Shell_context.Context; ctxt; _} -> Context.mem ctxt key
  | Context {kind = Memory_context.Context; ctxt; _} ->
      Tezos_context_memory.Context.mem ctxt key
  | Context {kind = Brassaia_context.Context; ctxt; _} -> Brassaia.mem ctxt key
  | Context {kind = Duo_context.Context; ctxt; _} -> Duo_context.mem ctxt key
  | Context {kind = Duo_memory_context.Context; ctxt; _} ->
      Duo_memory_context.mem ctxt key
  | Context {kind = Tezedge_context.Context; ctxt; _} -> Tezedge.mem ctxt key
  | Context {kind = Duo_irmin_tezedge_context.Context; ctxt; _} ->
      Duo_irmin_tezedge_context.mem ctxt key
  | Context t -> err_impl_mismatch ~got:t.impl_name

let mem_tree (context : Environment_context.t) key =
  match[@profiler.span_s {verbosity = Notice} ["context_ops"; "mem_tree"]]
    context
  with
  | Context {kind = Shell_context.Context; ctxt; _} -> Context.mem_tree ctxt key
  | Context {kind = Memory_context.Context; ctxt; _} ->
      Tezos_context_memory.Context.mem_tree ctxt key
  | Context {kind = Brassaia_context.Context; ctxt; _} ->
      Brassaia.mem_tree ctxt key
  | Context {kind = Brassaia_memory_context.Context; ctxt; _} ->
      Brassaia_memory.mem_tree ctxt key
  | Context {kind = Duo_context.Context; ctxt; _} ->
      Duo_context.mem_tree ctxt key
  | Context {kind = Duo_memory_context.Context; ctxt; _} ->
      Duo_memory_context.mem_tree ctxt key
  | Context {kind = Tezedge_context.Context; ctxt; _} ->
      Tezedge.mem_tree ctxt key
  | Context {kind = Duo_irmin_tezedge_context.Context; ctxt; _} ->
      Duo_irmin_tezedge_context.mem_tree ctxt key
  | Context t -> err_impl_mismatch ~got:t.impl_name

let find (context : Environment_context.t) key =
  match[@profiler.span_s {verbosity = Notice} ["context_ops"; "find"]]
    context
  with
  | Context {kind = Shell_context.Context; ctxt; _} -> Context.find ctxt key
  | Context {kind = Memory_context.Context; ctxt; _} ->
      Tezos_context_memory.Context.find ctxt key
  | Context {kind = Brassaia_context.Context; ctxt; _} -> Brassaia.find ctxt key
  | Context {kind = Brassaia_memory_context.Context; ctxt; _} ->
      Brassaia_memory.find ctxt key
  | Context {kind = Duo_context.Context; ctxt; _} -> Duo_context.find ctxt key
  | Context {kind = Duo_memory_context.Context; ctxt; _} ->
      Duo_memory_context.find ctxt key
  | Context {kind = Tezedge_context.Context; ctxt; _} -> Tezedge.find ctxt key
  | Context {kind = Duo_irmin_tezedge_context.Context; ctxt; _} ->
      Duo_irmin_tezedge_context.find ctxt key
  | Context t -> err_impl_mismatch ~got:t.impl_name

let add (context : Environment_context.t) key data =
  let open Lwt_syntax in
  match[@profiler.span_s {verbosity = Notice} ["context_ops"; "add"]]
    context
  with
  | Context {kind = Shell_context.Context; ctxt; _} ->
      let+ ctxt = Context.add ctxt key data in
      Shell_context.wrap_disk_context ctxt
  | Context {kind = Memory_context.Context; ctxt; _} ->
      let+ ctxt = Tezos_context_memory.Context.add ctxt key data in
      Memory_context.wrap_memory_context ctxt
  | Context {kind = Brassaia_context.Context; ctxt; _} ->
      let+ ctxt = Brassaia.add ctxt key data in
      Brassaia_context.wrap_disk_context ctxt
  | Context {kind = Brassaia_memory_context.Context; ctxt; _} ->
      let+ ctxt = Brassaia_memory.add ctxt key data in
      Brassaia_memory_context.wrap_memory_context ctxt
  | Context {kind = Duo_context.Context; ctxt; _} ->
      let+ ctxt = Duo_context.add ctxt key data in
      Duo_context.wrap_context ctxt
  | Context {kind = Duo_memory_context.Context; ctxt; _} ->
      let+ ctxt = Duo_memory_context.add ctxt key data in
      Duo_memory_context.wrap_context ctxt
  | Context {kind = Tezedge_context.Context; ctxt; _} ->
      let+ ctxt = Tezedge.add ctxt key data in
      Tezedge_context.wrap_context ctxt
  | Context {kind = Duo_irmin_tezedge_context.Context; ctxt; _} ->
      let+ ctxt = Duo_irmin_tezedge_context.add ctxt key data in
      Duo_irmin_tezedge_context.wrap_context ctxt
  | Context t -> err_impl_mismatch ~got:t.impl_name

let fold_value ?depth (context : Environment_context.t) key ~order ~init ~f =
  match[@profiler.span_f {verbosity = Notice} ["context_ops"; "fold_value"]]
    context
  with
  | Context {kind = Shell_context.Context; ctxt; _} ->
      Context.fold ?depth ctxt key ~order ~init ~f:(fun k tree acc ->
          let v () = Context.Tree.to_value tree in
          f k v acc)
  | Context {kind = Memory_context.Context; ctxt; _} ->
      let open Tezos_context_memory in
      Context.fold ?depth ctxt key ~order ~init ~f:(fun k tree acc ->
          let v () = Context.Tree.to_value tree in
          f k v acc)
  | Context {kind = Brassaia_context.Context; ctxt; _} ->
      Brassaia.fold ?depth ctxt key ~order ~init ~f:(fun k tree acc ->
          let v () = Brassaia.Tree.to_value tree in
          f k v acc)
  | Context {kind = Brassaia_memory_context.Context; ctxt; _} ->
      Brassaia_memory.fold ?depth ctxt key ~order ~init ~f:(fun k tree acc ->
          let v () = Brassaia_memory.Tree.to_value tree in
          f k v acc)
  | Context {kind = Duo_context.Context; ctxt; _} ->
      Duo_context.fold ?depth ctxt key ~order ~init ~f:(fun k tree acc ->
          let v () = Duo_context.Tree.to_value tree in
          f k v acc)
  | Context {kind = Duo_memory_context.Context; ctxt; _} ->
      Duo_memory_context.fold ?depth ctxt key ~order ~init ~f:(fun k tree acc ->
          let v () = Duo_memory_context.Tree.to_value tree in
          f k v acc)
  | Context {kind = Tezedge_context.Context; ctxt; _} ->
      Tezedge.fold ?depth ctxt key ~order ~init ~f:(fun k tree acc ->
          let v () = Tezedge.Tree.to_value tree in
          f k v acc)
  | Context {kind = Duo_irmin_tezedge_context.Context; ctxt; _} ->
      Duo_irmin_tezedge_context.fold
        ?depth
        ctxt
        key
        ~order
        ~init
        ~f:(fun k tree acc ->
          let v () = Duo_irmin_tezedge_context.Tree.to_value tree in
          f k v acc)
  | Context t -> err_impl_mismatch ~got:t.impl_name

let add_protocol (context : Environment_context.t) proto_hash =
  let open Lwt_syntax in
  match[@profiler.span_s {verbosity = Notice} ["context_ops"; "add_protocol"]]
    context
  with
  | Context {kind = Shell_context.Context; ctxt; _} ->
      let+ ctxt = Context.add_protocol ctxt proto_hash in
      Shell_context.wrap_disk_context ctxt
  | Context {kind = Memory_context.Context; ctxt; _} ->
      let+ ctxt = Tezos_context_memory.Context.add_protocol ctxt proto_hash in
      Memory_context.wrap_memory_context ctxt
  | Context {kind = Brassaia_context.Context; ctxt; _} ->
      let+ ctxt = Brassaia.add_protocol ctxt proto_hash in
      Brassaia_context.wrap_disk_context ctxt
  | Context {kind = Brassaia_memory_context.Context; ctxt; _} ->
      let+ ctxt = Brassaia_memory.add_protocol ctxt proto_hash in
      Brassaia_memory_context.wrap_memory_context ctxt
  | Context {kind = Duo_context.Context; ctxt; _} ->
      let+ ctxt = Duo_context.add_protocol ctxt proto_hash in
      Duo_context.wrap_context ctxt
  | Context {kind = Duo_memory_context.Context; ctxt; _} ->
      let+ ctxt = Duo_memory_context.add_protocol ctxt proto_hash in
      Duo_memory_context.wrap_context ctxt
  | Context {kind = Tezedge_context.Context; ctxt; _} ->
      let+ ctxt = Tezedge.add_protocol ctxt proto_hash in
      Tezedge_context.wrap_context ctxt
  | Context {kind = Duo_irmin_tezedge_context.Context; ctxt; _} ->
      let+ ctxt = Duo_irmin_tezedge_context.add_protocol ctxt proto_hash in
      Duo_irmin_tezedge_context.wrap_context ctxt
  | Context t -> err_impl_mismatch ~got:t.impl_name

let get_protocol (context : Environment_context.t) =
  match[@profiler.span_s {verbosity = Notice} ["context_ops"; "get_protocol"]]
    context
  with
  | Context {kind = Shell_context.Context; ctxt; _} -> Context.get_protocol ctxt
  | Context {kind = Memory_context.Context; ctxt; _} ->
      Tezos_context_memory.Context.get_protocol ctxt
  | Context {kind = Brassaia_context.Context; ctxt; _} ->
      Brassaia.get_protocol ctxt
  | Context {kind = Brassaia_memory_context.Context; ctxt; _} ->
      Brassaia_memory.get_protocol ctxt
  | Context {kind = Duo_context.Context; ctxt; _} ->
      Duo_context.get_protocol ctxt
  | Context {kind = Duo_memory_context.Context; ctxt; _} ->
      Duo_memory_context.get_protocol ctxt
  | Context {kind = Tezedge_context.Context; ctxt; _} ->
      Tezedge.get_protocol ctxt
  | Context {kind = Duo_irmin_tezedge_context.Context; ctxt; _} ->
      Duo_irmin_tezedge_context.get_protocol ctxt
  | Context t -> err_impl_mismatch ~got:t.impl_name

let add_predecessor_block_metadata_hash (context : Environment_context.t) hash =
  let open Lwt_syntax in
  match[@profiler.span_s
         {verbosity = Notice}
           ["context_ops"; "add_predecessor_block_metadata_hash"]]
    context
  with
  | Context {kind = Shell_context.Context; ctxt; _} ->
      let+ ctxt = Context.add_predecessor_block_metadata_hash ctxt hash in
      Shell_context.wrap_disk_context ctxt
  | Context {kind = Memory_context.Context; ctxt; _} ->
      let+ ctxt =
        Tezos_context_memory.Context.add_predecessor_block_metadata_hash
          ctxt
          hash
      in
      Memory_context.wrap_memory_context ctxt
  | Context {kind = Brassaia_context.Context; ctxt; _} ->
      let+ ctxt = Brassaia.add_predecessor_block_metadata_hash ctxt hash in
      Brassaia_context.wrap_disk_context ctxt
  | Context {kind = Brassaia_memory_context.Context; ctxt; _} ->
      let+ ctxt =
        Brassaia_memory.add_predecessor_block_metadata_hash ctxt hash
      in
      Brassaia_memory_context.wrap_memory_context ctxt
  | Context {kind = Duo_context.Context; ctxt; _} ->
      let+ ctxt = Duo_context.add_predecessor_block_metadata_hash ctxt hash in
      Duo_context.wrap_context ctxt
  | Context {kind = Duo_memory_context.Context; ctxt; _} ->
      let+ ctxt =
        Duo_memory_context.add_predecessor_block_metadata_hash ctxt hash
      in
      Duo_memory_context.wrap_context ctxt
  | Context {kind = Tezedge_context.Context; ctxt; _} ->
      let+ ctxt = Tezedge.add_predecessor_block_metadata_hash ctxt hash in
      Tezedge_context.wrap_context ctxt
  | Context {kind = Duo_irmin_tezedge_context.Context; ctxt; _} ->
      let+ ctxt =
        Duo_irmin_tezedge_context.add_predecessor_block_metadata_hash ctxt hash
      in
      Duo_irmin_tezedge_context.wrap_context ctxt
  | Context t -> err_impl_mismatch ~got:t.impl_name

let add_predecessor_ops_metadata_hash (context : Environment_context.t) hash =
  let open Lwt_syntax in
  match[@profiler.span_s
         {verbosity = Notice}
           ["context_ops"; "add_predecessor_ops_metadata_hash"]]
    context
  with
  | Context {kind = Shell_context.Context; ctxt; _} ->
      let+ ctxt = Context.add_predecessor_ops_metadata_hash ctxt hash in
      Shell_context.wrap_disk_context ctxt
  | Context {kind = Memory_context.Context; ctxt; _} ->
      let+ ctxt =
        Tezos_context_memory.Context.add_predecessor_ops_metadata_hash ctxt hash
      in
      Memory_context.wrap_memory_context ctxt
  | Context {kind = Brassaia_context.Context; ctxt; _} ->
      let+ ctxt = Brassaia.add_predecessor_ops_metadata_hash ctxt hash in
      Brassaia_context.wrap_disk_context ctxt
  | Context {kind = Brassaia_memory_context.Context; ctxt; _} ->
      let+ ctxt = Brassaia_memory.add_predecessor_ops_metadata_hash ctxt hash in
      Brassaia_memory_context.wrap_memory_context ctxt
  | Context {kind = Duo_context.Context; ctxt; _} ->
      let+ ctxt = Duo_context.add_predecessor_ops_metadata_hash ctxt hash in
      Duo_context.wrap_context ctxt
  | Context {kind = Duo_memory_context.Context; ctxt; _} ->
      let+ ctxt =
        Duo_memory_context.add_predecessor_ops_metadata_hash ctxt hash
      in
      Duo_memory_context.wrap_context ctxt
  | Context {kind = Tezedge_context.Context; ctxt; _} ->
      let+ ctxt = Tezedge.add_predecessor_ops_metadata_hash ctxt hash in
      Tezedge_context.wrap_context ctxt
  | Context {kind = Duo_irmin_tezedge_context.Context; ctxt; _} ->
      let+ ctxt =
        Duo_irmin_tezedge_context.add_predecessor_ops_metadata_hash ctxt hash
      in
      Duo_irmin_tezedge_context.wrap_context ctxt
  | Context t -> err_impl_mismatch ~got:t.impl_name

let hash ~time ?message (context : Environment_context.t) =
  match[@profiler.span_f {verbosity = Notice} ["context_ops"; "hash"]]
    context
  with
  | Context {kind = Shell_context.Context; ctxt; _} ->
      Context.hash ~time ?message ctxt
  | Context {kind = Memory_context.Context; ctxt; _} ->
      Tezos_context_memory.Context.hash ~time ?message ctxt
  | Context {kind = Brassaia_context.Context; ctxt; _} ->
      Brassaia.hash ~time ?message ctxt
  | Context {kind = Brassaia_memory_context.Context; ctxt; _} ->
      Brassaia_memory.hash ~time ?message ctxt
  | Context {kind = Duo_context.Context; ctxt; _} ->
      Duo_context.hash ~time ?message ctxt
  | Context {kind = Duo_memory_context.Context; ctxt; _} ->
      Duo_memory_context.hash ~time ?message ctxt
  | Context {kind = Tezedge_context.Context; ctxt; _} ->
      Tezedge.hash ~time ?message ctxt
  | Context {kind = Duo_irmin_tezedge_context.Context; ctxt; _} ->
      Duo_irmin_tezedge_context.hash ~time ?message ctxt
  | Context t -> err_impl_mismatch ~got:t.impl_name

let get_test_chain (context : Environment_context.t) =
  match[@profiler.span_s {verbosity = Notice} ["context_ops"; "get_test_chain"]]
    context
  with
  | Context {kind = Shell_context.Context; ctxt; _} ->
      Context.get_test_chain ctxt
  | Context {kind = Memory_context.Context; _} ->
      Lwt.return Test_chain_status.Not_running
  | Context {kind = Brassaia_context.Context; ctxt; _} ->
      Brassaia.get_test_chain ctxt
  | Context {kind = Brassaia_memory_context.Context; ctxt; _} ->
      Brassaia_memory.get_test_chain ctxt
  | Context {kind = Duo_context.Context; ctxt; _} ->
      Duo_context.get_test_chain ctxt
  | Context {kind = Duo_memory_context.Context; ctxt; _} ->
      Duo_memory_context.get_test_chain ctxt
  | Context {kind = Tezedge_context.Context; ctxt; _} ->
      Tezedge.get_test_chain ctxt
  | Context {kind = Duo_irmin_tezedge_context.Context; ctxt; _} ->
      Duo_irmin_tezedge_context.get_test_chain ctxt
  | Context t -> err_impl_mismatch ~got:t.impl_name

let add_test_chain (context : Environment_context.t) status =
  let open Lwt_syntax in
  match[@profiler.span_s {verbosity = Notice} ["context_ops"; "add_test_chain"]]
    context
  with
  | Context {kind = Shell_context.Context; ctxt; _} ->
      let+ ctxt = Context.add_test_chain ctxt status in
      Shell_context.wrap_disk_context ctxt
  | Context {kind = Memory_context.Context; ctxt; _} ->
      let+ ctxt = Tezos_context_memory.Context.add_test_chain ctxt status in
      Memory_context.wrap_memory_context ctxt
  | Context {kind = Brassaia_context.Context; ctxt; _} ->
      let+ ctxt = Brassaia.add_test_chain ctxt status in
      Brassaia_context.wrap_disk_context ctxt
  | Context {kind = Brassaia_memory_context.Context; ctxt; _} ->
      let+ ctxt = Brassaia_memory.add_test_chain ctxt status in
      Brassaia_memory_context.wrap_memory_context ctxt
  | Context {kind = Duo_context.Context; ctxt; _} ->
      let+ ctxt = Duo_context.add_test_chain ctxt status in
      Duo_context.wrap_context ctxt
  | Context {kind = Duo_memory_context.Context; ctxt; _} ->
      let+ ctxt = Duo_memory_context.add_test_chain ctxt status in
      Duo_memory_context.wrap_context ctxt
  | Context {kind = Tezedge_context.Context; ctxt; _} ->
      let+ ctxt = Tezedge.add_test_chain ctxt status in
      Tezedge_context.wrap_context ctxt
  | Context {kind = Duo_irmin_tezedge_context.Context; ctxt; _} ->
      let+ ctxt = Duo_irmin_tezedge_context.add_test_chain ctxt status in
      Duo_irmin_tezedge_context.wrap_context ctxt
  | Context t -> err_impl_mismatch ~got:t.impl_name

let fork_test_chain (context : Environment_context.t) ~protocol ~expiration =
  let open Lwt_syntax in
  match[@profiler.span_s
         {verbosity = Notice} ["context_ops"; "fork_test_chain"]]
    context
  with
  | Context {kind = Shell_context.Context; ctxt; _} ->
      let+ ctxt = Context.fork_test_chain ctxt ~protocol ~expiration in
      Shell_context.wrap_disk_context ctxt
  | Context {kind = Memory_context.Context; ctxt; _} ->
      let+ ctxt =
        Tezos_context_memory.Context.fork_test_chain ctxt ~protocol ~expiration
      in
      Memory_context.wrap_memory_context ctxt
  | Context {kind = Brassaia_context.Context; ctxt; _} ->
      let+ ctxt = Brassaia.fork_test_chain ctxt ~protocol ~expiration in
      Brassaia_context.wrap_disk_context ctxt
  | Context {kind = Brassaia_memory_context.Context; ctxt; _} ->
      let+ ctxt = Brassaia_memory.fork_test_chain ctxt ~protocol ~expiration in
      Brassaia_memory_context.wrap_memory_context ctxt
  | Context {kind = Duo_context.Context; ctxt; _} ->
      let+ ctxt = Duo_context.fork_test_chain ctxt ~protocol ~expiration in
      Duo_context.wrap_context ctxt
  | Context {kind = Duo_memory_context.Context; ctxt; _} ->
      let+ ctxt =
        Duo_memory_context.fork_test_chain ctxt ~protocol ~expiration
      in
      Duo_memory_context.wrap_context ctxt
  | Context {kind = Tezedge_context.Context; ctxt; _} ->
      let+ ctxt = Tezedge.fork_test_chain ctxt ~protocol ~expiration in
      Tezedge_context.wrap_context ctxt
  | Context {kind = Duo_irmin_tezedge_context.Context; ctxt; _} ->
      let+ ctxt =
        Duo_irmin_tezedge_context.fork_test_chain ctxt ~protocol ~expiration
      in
      Duo_irmin_tezedge_context.wrap_context ctxt
  | Context t -> err_impl_mismatch ~got:t.impl_name

let commit ~time ?message (context : Environment_context.t) =
  match[@profiler.span_s {verbosity = Notice} ["context_ops"; "commit"]]
    context
  with
  | Context {kind = Shell_context.Context; ctxt; _} ->
      Context.commit ~time ?message ctxt
  | Context {kind = Memory_context.Context; ctxt; _} ->
      Tezos_context_memory.Context.commit ~time ?message ctxt
  | Context {kind = Brassaia_context.Context; ctxt; _} ->
      Brassaia.commit ~time ?message ctxt
  | Context {kind = Brassaia_memory_context.Context; ctxt; _} ->
      Brassaia_memory.commit ~time ?message ctxt
  | Context {kind = Duo_context.Context; ctxt; _} ->
      Duo_context.commit ~time ?message ctxt
  | Context {kind = Duo_memory_context.Context; ctxt; _} ->
      Duo_memory_context.commit ~time ?message ctxt
  | Context {kind = Tezedge_context.Context; ctxt; _} ->
      Tezedge.commit ~time ?message ctxt
  | Context {kind = Duo_irmin_tezedge_context.Context; ctxt; _} ->
      Duo_irmin_tezedge_context.commit ~time ?message ctxt
  | Context t -> err_impl_mismatch ~got:t.impl_name

let gc context_index context_hash =
  match[@profiler.span_s {verbosity = Notice} ["context_ops"; "gc"]]
    context_index
  with
  | Disk_index index -> Context.gc index context_hash
  | Memory_index index -> Tezos_context_memory.Context.gc index context_hash
  | Brassaia_index index -> Brassaia.gc index context_hash
  | Brassaia_memory_index index -> Brassaia_memory.gc index context_hash
  | Duo_index index -> Duo_context.gc index context_hash
  | Duo_memory_index index -> Duo_memory_context.gc index context_hash
  | Tezedge_index _ | Duo_irmin_tezedge_index _ -> Lwt.return_unit (* FIXME *)

let wait_gc_completion context_index =
  match[@profiler.span_s
         {verbosity = Notice} ["context_ops"; "wait_gc_completion"]]
    context_index
  with
  | Disk_index index -> Context.wait_gc_completion index
  | Memory_index index -> Tezos_context_memory.Context.wait_gc_completion index
  | Brassaia_index index -> Brassaia.wait_gc_completion index
  | Brassaia_memory_index index -> Brassaia_memory.wait_gc_completion index
  | Duo_index index -> Duo_context.wait_gc_completion index
  | Duo_memory_index index -> Duo_memory_context.wait_gc_completion index
  | Tezedge_index _ | Duo_irmin_tezedge_index _ -> Lwt.return_unit (* FIXME *)

let is_gc_allowed context_index =
  match[@profiler.span_f {verbosity = Notice} ["context_ops"; "is_gc_allowed"]]
    context_index
  with
  | Disk_index index -> Context.is_gc_allowed index
  | Memory_index index -> Tezos_context_memory.Context.is_gc_allowed index
  | Brassaia_index index -> Brassaia.is_gc_allowed index
  | Brassaia_memory_index index -> Brassaia_memory.is_gc_allowed index
  | Duo_index index -> Duo_context.is_gc_allowed index
  | Duo_memory_index index -> Duo_memory_context.is_gc_allowed index
  | Tezedge_index _ ->
      true
      (* snapshot export fails if is_gc_allowed returns false *)
      (* FIXME *)
  | Duo_irmin_tezedge_index index ->
      Duo_irmin_tezedge_context.is_gc_allowed index

let split context_index =
  match[@profiler.span_s {verbosity = Notice} ["context_ops"; "split"]]
    context_index
  with
  | Disk_index index -> Context.split index
  | Memory_index index -> Tezos_context_memory.Context.split index
  | Brassaia_index index -> Brassaia.split index
  | Brassaia_memory_index index -> Brassaia_memory.split index
  | Duo_index index -> Duo_context.split index
  | Duo_memory_index index -> Duo_memory_context.split index
  | Tezedge_index _ | Duo_irmin_tezedge_index _ -> Lwt.return_unit (* FIXME *)

let sync context_index =
  match[@profiler.span_s {verbosity = Notice} ["context_ops"; "sync"]]
    context_index
  with
  | Disk_index index -> Context.sync index
  | Memory_index index -> Tezos_context_memory.Context.sync index
  | Brassaia_index index -> Brassaia.sync index
  | Brassaia_memory_index index -> Brassaia_memory.sync index
  | Duo_index index -> Duo_context.sync index
  | Duo_memory_index index -> Duo_memory_context.sync index
  | Tezedge_index _ -> Lwt.return_unit (* FIXME *)
  | Duo_irmin_tezedge_index index -> Duo_irmin_tezedge_context.sync index

let commit_test_chain_genesis (context : Environment_context.t) block_header =
  match[@profiler.span_s
         {verbosity = Notice} ["context_ops"; "commit_test_chain_genesis"]]
    context
  with
  | Context {kind = Shell_context.Context; ctxt; _} ->
      Context.commit_test_chain_genesis ctxt block_header
  | Context {kind = Memory_context.Context; ctxt; _} ->
      Tezos_context_memory.Context.commit_test_chain_genesis ctxt block_header
  | Context {kind = Brassaia_context.Context; ctxt; _} ->
      Brassaia.commit_test_chain_genesis ctxt block_header
  | Context {kind = Brassaia_memory_context.Context; ctxt; _} ->
      Brassaia_memory.commit_test_chain_genesis ctxt block_header
  | Context {kind = Duo_context.Context; ctxt; _} ->
      Duo_context.commit_test_chain_genesis ctxt block_header
  | Context {kind = Duo_memory_context.Context; ctxt; _} ->
      Duo_memory_context.commit_test_chain_genesis ctxt block_header
  | Context {kind = Tezedge_context.Context; ctxt; _} ->
      Tezedge.commit_test_chain_genesis ctxt block_header
  | Context {kind = Duo_irmin_tezedge_context.Context; ctxt; _} ->
      Duo_irmin_tezedge_context.commit_test_chain_genesis ctxt block_header
  | Context t -> err_impl_mismatch ~got:t.impl_name

let compute_testchain_genesis (context : Environment_context.t) block_hash =
  match[@profiler.span_f
         {verbosity = Notice} ["context_ops"; "compute_testchain_genesis"]]
    context
  with
  | Context {kind = Shell_context.Context; _} ->
      Context.compute_testchain_genesis block_hash
  | Context {kind = Memory_context.Context; _} ->
      Tezos_context_memory.Context.compute_testchain_genesis block_hash
  | Context {kind = Brassaia_context.Context; _} ->
      Brassaia.compute_testchain_genesis block_hash
  | Context {kind = Brassaia_memory_context.Context; _} ->
      Brassaia_memory.compute_testchain_genesis block_hash
  | Context {kind = Duo_context.Context; _} ->
      Duo_context.compute_testchain_genesis block_hash
  | Context {kind = Duo_memory_context.Context; _} ->
      Duo_memory_context.compute_testchain_genesis block_hash
  | Context {kind = Tezedge_context.Context; _} ->
      Tezedge.compute_testchain_genesis block_hash
  | Context {kind = Duo_irmin_tezedge_context.Context; _} ->
      Duo_irmin_tezedge_context.compute_testchain_genesis block_hash
  | Context t -> err_impl_mismatch ~got:t.impl_name

let merkle_tree (context : Environment_context.t) leaf_kind path =
  match[@profiler.span_s {verbosity = Notice} ["context_ops"; "merkle_tree"]]
    context
  with
  | Context {kind = Shell_context.Context; ctxt; _} ->
      Context.merkle_tree ctxt leaf_kind path
  | Context {kind = Memory_context.Context; ctxt; _} ->
      Tezos_context_memory.Context.merkle_tree ctxt leaf_kind path
  | Context {kind = Brassaia_context.Context; ctxt; _} ->
      Brassaia.merkle_tree ctxt leaf_kind path
  | Context {kind = Brassaia_memory_context.Context; ctxt; _} ->
      Brassaia_memory.merkle_tree ctxt leaf_kind path
  | Context {kind = Duo_context.Context; ctxt; _} ->
      Duo_context.merkle_tree ctxt leaf_kind path
  | Context {kind = Duo_memory_context.Context; ctxt; _} ->
      Duo_memory_context.merkle_tree ctxt leaf_kind path
  | Context t -> err_impl_mismatch ~got:t.impl_name

let merkle_tree_v2 (context : Environment_context.t) leaf_kind path =
  match[@profiler.span_s {verbosity = Notice} ["context_ops"; "merkle_tree_v2"]]
    context
  with
  | Context {kind = Shell_context.Context; ctxt; _} ->
      Context.merkle_tree_v2 ctxt leaf_kind path
  | Context {kind = Memory_context.Context; ctxt; _} ->
      Tezos_context_memory.Context.merkle_tree_v2 ctxt leaf_kind path
  | Context {kind = Brassaia_context.Context; ctxt; _} ->
      Brassaia.merkle_tree_v2 ctxt leaf_kind path
  | Context {kind = Brassaia_memory_context.Context; ctxt; _} ->
      Brassaia_memory.merkle_tree_v2 ctxt leaf_kind path
  | Context {kind = Duo_context.Context; ctxt; _} ->
      Duo_context.merkle_tree_v2 ctxt leaf_kind path
  | Context {kind = Duo_memory_context.Context; ctxt; _} ->
      Duo_memory_context.merkle_tree_v2 ctxt leaf_kind path
  | Context {kind = Tezedge_context.Context; ctxt; _} ->
      Tezedge.merkle_tree_v2 ctxt leaf_kind path
  | Context {kind = Duo_irmin_tezedge_context.Context; ctxt; _} ->
      Duo_irmin_tezedge_context.merkle_tree_v2 ctxt leaf_kind path
  | Context t -> err_impl_mismatch ~got:t.impl_name

let commit_genesis context_index ~chain_id ~time ~protocol =
  match[@profiler.span_s {verbosity = Notice} ["context_ops"; "commit_genesis"]]
    context_index
  with
  | Disk_index index -> Context.commit_genesis index ~chain_id ~time ~protocol
  | Memory_index index ->
      Tezos_context_memory.Context.commit_genesis
        index
        ~chain_id
        ~time
        ~protocol
  | Brassaia_index index ->
      Brassaia.commit_genesis index ~chain_id ~time ~protocol
  | Brassaia_memory_index index ->
      Brassaia_memory.commit_genesis index ~chain_id ~time ~protocol
  | Tezedge_index index ->
      Tezedge.commit_genesis index ~chain_id ~time ~protocol
  | Duo_irmin_tezedge_index index ->
      Duo_irmin_tezedge_context.commit_genesis index ~chain_id ~time ~protocol
  | Duo_index index ->
      Duo_context.commit_genesis index ~chain_id ~time ~protocol
  | Duo_memory_index index ->
      Duo_memory_context.commit_genesis index ~chain_id ~time ~protocol

let checkout context_index context_hash =
  let open Lwt_syntax in
  match[@profiler.span_s {verbosity = Notice} ["context_ops"; "checkout"]]
    context_index
  with
  | Disk_index index ->
      let+ ctxt = Context.checkout index context_hash in
      Option.map Shell_context.wrap_disk_context ctxt
  | Memory_index index ->
      let+ ctxt = Tezos_context_memory.Context.checkout index context_hash in
      Option.map Memory_context.wrap_memory_context ctxt
  | Brassaia_index index ->
      let+ ctxt = Brassaia.checkout index context_hash in
      Option.map Brassaia_context.wrap_disk_context ctxt
  | Brassaia_memory_index index ->
      let+ ctxt = Brassaia_memory.checkout index context_hash in
      Option.map Brassaia_memory_context.wrap_memory_context ctxt
  | Tezedge_index index ->
      let context = Tezedge.checkout index context_hash in
      Lwt.return (Option.map Tezedge_context.wrap_context context)
  | Duo_irmin_tezedge_index index ->
      Duo_irmin_tezedge_context.checkout index context_hash
  | Duo_index index -> Duo_context.checkout index context_hash
  | Duo_memory_index index -> Duo_memory_context.checkout index context_hash

let checkout_exn context_index context_hash =
  let open Lwt_syntax in
  match[@profiler.span_s {verbosity = Notice} ["context_ops"; "checkout_exn"]]
    context_index
  with
  | Disk_index index ->
      let+ ctxt = Context.checkout_exn index context_hash in
      Shell_context.wrap_disk_context ctxt
  | Memory_index index ->
      let+ ctxt =
        Tezos_context_memory.Context.checkout_exn index context_hash
      in
      Memory_context.wrap_memory_context ctxt
  | Brassaia_index index ->
      let+ ctxt = Brassaia.checkout_exn index context_hash in
      Brassaia_context.wrap_disk_context ctxt
  | Brassaia_memory_index index ->
      let+ ctxt = Brassaia_memory.checkout_exn index context_hash in
      Brassaia_memory_context.wrap_memory_context ctxt
  | Tezedge_index index ->
      let+ ctxt = Tezedge.checkout_exn index context_hash in
      Tezedge_context.wrap_context ctxt
  | Duo_irmin_tezedge_index index ->
      Duo_irmin_tezedge_context.checkout_exn index context_hash
  | Duo_index index -> Duo_context.checkout_exn index context_hash
  | Duo_memory_index index -> Duo_memory_context.checkout_exn index context_hash

let exists context_index context_hash =
  match[@profiler.span_s {verbosity = Notice} ["context_ops"; "exists"]]
    context_index
  with
  | Disk_index index -> Context.exists index context_hash
  | Memory_index index -> Tezos_context_memory.Context.exists index context_hash
  | Brassaia_index index -> Brassaia.exists index context_hash
  | Brassaia_memory_index index -> Brassaia_memory.exists index context_hash
  | Duo_index index -> Duo_context.exists index context_hash
  | Duo_memory_index index -> Duo_memory_context.exists index context_hash
  | Tezedge_index index -> Lwt.return (Tezedge.exists index context_hash)
  | Duo_irmin_tezedge_index index ->
      Duo_irmin_tezedge_context.exists index context_hash

let close context_index =
  match[@profiler.span_s {verbosity = Notice} ["context_ops"; "close"]]
    context_index
  with
  | Disk_index index -> Context.close index
  | Memory_index index -> Tezos_context_memory.Context.close index
  | Brassaia_index index -> Brassaia.close index
  | Brassaia_memory_index index -> Brassaia_memory.close index
  | Duo_index index -> Duo_context.close index
  | Duo_memory_index index -> Duo_memory_context.close index
  | Tezedge_index index -> Lwt.return @@ Tezedge.close index
  | Duo_irmin_tezedge_index _index -> Lwt.return_unit (* FIXME *)

let compute_testchain_chain_id (context : Environment_context.t) block_hash =
  match[@profiler.span_f
         {verbosity = Notice} ["context_ops"; "compute_testchain_chain_id"]]
    context
  with
  | Context {kind = Shell_context.Context; _} ->
      Context.compute_testchain_chain_id block_hash
  | Context {kind = Memory_context.Context; _} ->
      Tezos_context_memory.Context.compute_testchain_chain_id block_hash
  | Context {kind = Brassaia_context.Context; _} ->
      Brassaia.compute_testchain_chain_id block_hash
  | Context {kind = Brassaia_memory_context.Context; _} ->
      Brassaia_memory.compute_testchain_chain_id block_hash
  | Context {kind = Duo_context.Context; _} ->
      Duo_context.compute_testchain_chain_id block_hash
  | Context {kind = Duo_memory_context.Context; _} ->
      Duo_memory_context.compute_testchain_chain_id block_hash
  | Context {kind = Tezedge_context.Context; _} ->
      Tezedge.compute_testchain_chain_id block_hash
  | Context {kind = Duo_irmin_tezedge_context.Context; _} ->
      Duo_irmin_tezedge_context.compute_testchain_chain_id block_hash
  | Context t -> err_impl_mismatch ~got:t.impl_name

let export_snapshot context_index context_hash ~path =
  match context_index with
  | Disk_index index -> Context.export_snapshot index context_hash ~path
  | Memory_index index ->
      Tezos_context_memory.Context.export_snapshot index context_hash ~path
  | Brassaia_index index -> Brassaia.export_snapshot index context_hash ~path
  | Brassaia_memory_index index ->
      Brassaia_memory.export_snapshot index context_hash ~path
  | Duo_index index -> Duo_context.export_snapshot index context_hash ~path
  | Duo_memory_index index ->
      Duo_memory_context.export_snapshot index context_hash ~path
  | Tezedge_index index ->
      Lwt.return (Tezedge.export_snapshot index context_hash ~path)
  | Duo_irmin_tezedge_index _ -> assert false

let integrity_check ?ppf ~root ~auto_repair ~always ~heads context_index =
  let open Lwt_syntax in
  (* FIXME: it needs to be provided by the backend and not by the context_ops *)
  match context_index with
  | Disk_index _ ->
      Context.Checks.Pack.Integrity_check.run
        ?ppf
        ~root:(concat_dir root "context")
        ~auto_repair
        ~always
        ~heads
        ()
  | Memory_index _ ->
      Fmt.failwith
        "An in memory context doesn't need to be checked for integrity"
  | Brassaia_index _ ->
      Brassaia.Checks.Pack.Integrity_check.run
        ?ppf
        ~root:(concat_dir root "context")
        ~auto_repair
        ~always
        ~heads
        ()
  | Brassaia_memory_index _ ->
      Fmt.failwith
        "An in memory context doesn't need to be checked for integrity"
  | Tezedge_index _ | Duo_irmin_tezedge_index _ -> Lwt.return_unit (* FIXME *)
  | Duo_index _ -> (
      let layout =
        match
          classify_duo_layout
            (Option.value
               ~default:default_duo_disk_layout
               (backend_spec ()).duo_disk_layout)
        with
        | layout -> layout
      in
      match layout with
      | Duo_irmin_brassaia {irmin_path; brassaia_path} ->
          let* () =
            Context.Checks.Pack.Integrity_check.run
              ?ppf
              ~root:(concat_dir root irmin_path)
              ~auto_repair
              ~always
              ~heads
              ()
          in
          Brassaia.Checks.Pack.Integrity_check.run
            ?ppf
            ~root:(concat_dir root brassaia_path)
            ~auto_repair
            ~always
            ~heads
            ()
      | Duo_irmin_tezedge {irmin_path; _} ->
          Context.Checks.Pack.Integrity_check.run
            ?ppf
            ~root:(concat_dir root irmin_path)
            ~auto_repair
            ~always
            ~heads
            ())
  | Duo_memory_index _ ->
      Fmt.failwith
        "An in memory context doesn't need to be checked for integrity"

let is_tezedge (context : Environment_context.t) =
  match context with
  | Context {kind = Tezedge_context.Context; _}
  | Context {kind = Duo_irmin_tezedge_context.Context; _} ->
      true
  | _ -> false
