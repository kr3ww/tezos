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

type path = {absolute : bool; path : string}

let path_of_string path =
  let path = String.lowercase_ascii @@ String.trim path in
  let absolute = String.starts_with ~prefix:"/" path in
  {absolute; path}

let expand_path data_dir {absolute; path} =
  if absolute then path else Filename.(concat data_dir path)

module Events = struct
  include Internal_event.Simple

  let section = ["node"; "context_ops"]

  let pp_path ppf path =
    Format.fprintf ppf "%s" (path_of_string path |> expand_path "")

  let initializing_context =
    declare_2
      ~section
      ~level:Notice
      ~name:"initializing_context"
      ~msg:"initializing {context} context at {path}"
      ~pp2:pp_path
      ("context", Data_encoding.string)
      ("path", Data_encoding.string)

  let warning_experimental =
    declare_4
      ~section
      ~level:Warning
      ~name:"duocontext_warning_experimental"
      ~msg:
        "creating a duo context with {backend1}:{path1} and {backend2}:{path2}."
      ~pp2:pp_path
      ~pp4:pp_path
      ("backend1", Data_encoding.string)
      ("path1", Data_encoding.(string))
      ("backend2", Data_encoding.(string))
      ("path2", Data_encoding.string)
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

let default_dir = "context"

let brassaia_dir = "brassaia_context"

let tezedge_dir = "tezedge_context"

let backend_variable = "TEZOS_CONTEXT_BACKEND"

let ( // ) = Filename.Infix.( // )

let default_context_dir root = root // default_dir

let brassaia_context_dir root = root // brassaia_dir

let tezedge_context_dir root = root // tezedge_dir

let do_not_use__is_duo () =
  Sys.getenv backend_variable
  |> String.lowercase_ascii
  |> String.starts_with ~prefix:"duo"

(** Utility functions for the duo context *)

type backend = Irmin | Brassaia | Tezedge

let backend_of_string backend =
  match String.lowercase_ascii @@ String.trim backend with
  | "irmin" -> Irmin
  | "brassaia" -> Brassaia
  | "tezedge" -> Tezedge
  | _ -> assert false

type duo = {
  backend1 : backend;
  path1 : path option;
  backend2 : backend;
  path2 : path option;
}

(** Returns the expected duo layout. Currently [Irmin | Brassaia] or [Irmin | Tezedge] *)
let categorize_duo duo =
  match (duo.backend1, duo.backend2) with
  | Irmin, Brassaia -> `IrminBrassaia (duo.path1, duo.path2)
  | Brassaia, Irmin -> `IrminBrassaia (duo.path2, duo.path1)
  | Irmin, Tezedge -> `IrminTezedge (duo.path1, duo.path2)
  | Tezedge, Irmin -> `IrminTezedge (duo.path2, duo.path1)
  | _ ->
      Fmt.failwith
        "Duo context only accepts Irmin | Brassaia or Irmin | Tezedge"

(** [parse_duo s] parses [s] to return a duo context layout.
    [s] should match the [duo(<backend>:<path>?,<backend>:<path>?)] regexp with:
     - [backend] being [irmin], [brassaia] or [tezedge]
     - [path] being an optional path for the context (not checked when parsing the regexp)
       * if [path] is absolute, the path is used as is otherwise it's considered
         relative to the data_dir *)
let parse_duo env_value =
  let regexp =
    Re.(
      compile
        (Perl.re
           {|duo\((irmin|brassaia|tezedge)\s*(?::([^,]+))?,\s*(irmin|brassaia|tezedge)\s*(?::([^,]+))?\)|}))
  in
  match Re.exec_opt regexp env_value with
  | Some (group : Re.Group.t) ->
      let backend1 = Re.Group.get group 1 |> backend_of_string in
      let path1 = Re.Group.get_opt group 2 |> Option.map path_of_string in
      let backend2 = Re.Group.get group 3 |> backend_of_string in
      let path2 = Re.Group.get_opt group 4 |> Option.map path_of_string in
      {backend1; path1; backend2; path2}
  | None ->
      Fmt.failwith
        "@[<v 2>The duo_context regexp should match [duo(<backend>:<path>?, \
         <backend>:<path>?)] with:@,\
         - [backend] being [irmin], [brassaia] or [tezedge]@,\
         - [path] being an optional path for the context (not checked when \
         parsing the regexp)@[<v 4>@,\
         * if [path] is absolute, the path is used as is otherwise it's \
         considered relative to the data_dir@]@]"

(** [create_duo_path data_dir (path1, path2)] returns [path1, path2]
    making sure they are different and expanding  *)
let create_duo_path data_dir paths =
  let path1, path2 =
    match paths with
    | Some p1, Some p2 ->
        if String.equal p1.path p2.path then
          Fmt.failwith
            "Duo_context paths should be different, received %s and %s"
            p1.path
            p2.path
        else (expand_path data_dir p1, expand_path data_dir p2)
    | Some p, None ->
        if String.equal p.path default_dir then
          ( expand_path data_dir p,
            Filename.(concat data_dir ("duo_" ^ default_dir)) )
        else (expand_path data_dir p, Filename.(concat data_dir default_dir))
    | None, Some p ->
        if String.equal p.path default_dir then
          ( Filename.(concat data_dir ("duo_" ^ default_dir)),
            expand_path data_dir p )
        else (default_context_dir data_dir, expand_path data_dir p)
    | None, None ->
        ( default_context_dir data_dir,
          Filename.(concat data_dir ("duo_two_" ^ default_dir)) )
  in
  (path1, path2)

let context_dir =
  let returned_context = ref None in
  fun root ->
    match !returned_context with
    | Some context -> context
    | None ->
        let context =
          match Sys.getenv backend_variable |> String.lowercase_ascii with
          | "tezedge" | "irmin" | "brassaia" | (exception Not_found) ->
              default_context_dir root
          | s when String.starts_with ~prefix:"duo" s -> (
              match parse_duo s |> categorize_duo with
              | `IrminBrassaia paths | `IrminTezedge paths ->
                  let path1, _path2 = create_duo_path root paths in
                  path1)
          | s ->
              Fmt.failwith
                "You tried to initialise the context with %s, this is not a \
                 known context. Try `irmin` or `brassaia`"
                s
        in
        returned_context := Some context ;
        context

let do_not_use__duo_context_dir =
  let returned_context = ref None in
  fun root ->
    match !returned_context with
    | Some context -> context
    | None ->
        let context =
          match Sys.getenv backend_variable |> String.lowercase_ascii with
          | s when String.starts_with ~prefix:"duo" s -> (
              match parse_duo s |> categorize_duo with
              | `IrminBrassaia paths | `IrminTezedge paths ->
                  let _path1, path2 = create_duo_path root paths in
                  path2)
          | _ | (exception Not_found) -> assert false
        in
        returned_context := Some context ;
        context

let init ~kind ?patch_context ?readonly ?index_log_size ~data_dir () =
  let open Lwt_result_syntax in
  let init_context ~path =
    let*! () = Events.(emit initializing_context) ("irmin", path) in
    let patch_context =
      Option.map
        (fun f context ->
          let open Lwt_result_syntax in
          let* context = f (Shell_context.wrap_disk_context context) in
          return @@ Shell_context.unwrap_disk_context context)
        patch_context
    in
    let*! index = Context.init ?patch_context ?readonly ?index_log_size path in
    let* () = Context_metadata.write_metadata_file path Irmin in
    return index
  in

  let init_brassaia_context ~path =
    let*! () = Events.(emit initializing_context) ("brassaia", path) in
    let patch_context =
      Option.map
        (fun f context ->
          let open Lwt_result_syntax in
          let* context = f (Brassaia_context.wrap_disk_context context) in
          return @@ Brassaia_context.unwrap_disk_context context)
        patch_context
    in
    let*! index = Brassaia.init ?patch_context ?readonly ?index_log_size path in
    let* () = Context_metadata.write_metadata_file path Brassaia in
    return index
  in

  let init_tezedge_context ~path =
    let*! () = Events.(emit initializing_context) ("tezedge", path) in
    let patch_context =
      Option.map
        (fun f context ->
          let open Lwt_result_syntax in
          let* context = f (Tezedge_context.wrap_context context) in
          return @@ Tezedge_context.unwrap_disk_context context)
        patch_context
    in
    let index = Tezedge.init ?patch_context path in
    let* () = Context_metadata.write_metadata_file path Tezedge in
    return index
  in

  match kind with
  | `Disk ->
      let+ index = init_context ~path:(default_context_dir data_dir) in
      Disk_index index
  | `Memory ->
      let*! index =
        Tezos_context_memory.Context.init
          ?readonly
          ?index_log_size
          (default_context_dir data_dir)
      in
      return @@ Memory_index index
  | `Brassaia ->
      let+ index = init_brassaia_context ~path:(default_context_dir data_dir) in
      Brassaia_index index
  | `Brassaia_memory ->
      let*! index =
        Brassaia_memory.init
          ?readonly
          ?index_log_size
          (default_context_dir data_dir)
      in
      return @@ Brassaia_memory_index index
  | `Duo_index (path1, path2) ->
      let* irmin_index = init_context ~path:path1 in
      let+ brassaia_index = init_brassaia_context ~path:path2 in
      Duo_index (Duo_context.make_index irmin_index brassaia_index)
  | `Duo_index_memory (path1, path2) ->
      let*! irmin_index =
        Tezos_context_memory.Context.init ?readonly ?index_log_size path1
      in
      let*! brassaia_index =
        Brassaia_memory.init ?readonly ?index_log_size path2
      in
      return
      @@ Duo_memory_index
           (Duo_memory_context.make_index irmin_index brassaia_index)
  | `Tezedge ->
      let* tezedge_index =
        init_tezedge_context ~path:(default_context_dir data_dir)
      in
      return (Tezedge_index tezedge_index)
  | `Duo_tezedge (path1, path2) ->
      let* irmin_index = init_context ~path:path1 in
      let+ tezedge_index = init_tezedge_context ~path:path2 in
      Duo_irmin_tezedge_index
        (Duo_irmin_tezedge_context.make_index irmin_index tezedge_index)

(* Wrapper over init that uses an environment variable ('TEZOS_CONTEXT_BACKEND')
   to select the backend between Memory|Brassaia_memory and Disk|Brassaia.
   [data_dir] stands for the root directory in which the context directory is
   expected to be find. *)
let init ~(kind : [`Disk | `Memory]) ?patch_context ?readonly ?index_log_size
    ~data_dir () =
  let open Lwt_result_syntax in
  (* Gather the initialisation profiling otherwise aggregates will behave
     like records and create a section for each call *)
  () [@profiler.record {verbosity = Notice} "Context init"] ;
  let*! existing_backend =
    let context_dir = context_dir data_dir in
    let*! context_dir_exists = Lwt_unix.file_exists context_dir in
    if context_dir_exists then
      Lwt.map Option.of_result (Context_metadata.read_metadata_file context_dir)
    else Lwt.return_none
  in
  let backend_env_var =
    Sys.getenv_opt backend_variable |> Option.map String.lowercase_ascii
  in
  match (backend_env_var, existing_backend) with
  | Some "tezedge", None | None, Some Tezedge | Some "tezedge", Some Tezedge ->
      init ~kind:`Tezedge ?patch_context ?readonly ?index_log_size ~data_dir ()
  | Some "irmin", None | None, Some Irmin | Some "irmin", Some Irmin ->
      init ~kind ?patch_context ?readonly ?index_log_size ~data_dir ()
  | Some "brassaia", None
  | None, Some Brassaia
  | Some "brassaia", Some Brassaia
  | None, None (* makes Brassaia the default context backend *) -> (
      match kind with
      | `Disk ->
          init
            ~kind:`Brassaia
            ?patch_context
            ?readonly
            ?index_log_size
            ~data_dir
            ()
      | `Memory ->
          init
            ~kind:`Brassaia_memory
            ?patch_context
            ?readonly
            ?index_log_size
            ~data_dir
            ())
  | Some s, _ when String.starts_with ~prefix:"duo" s -> (
      match parse_duo s |> categorize_duo with
      | `IrminBrassaia paths -> (
          let ((path1, path2) as paths) = create_duo_path data_dir paths in
          let*! () =
            Events.(emit warning_experimental)
              ("irmin", path1, "brassaia", path2)
          in
          match kind with
          | `Disk ->
              init
                ~kind:(`Duo_index paths)
                ?patch_context
                ?readonly
                ?index_log_size
                ~data_dir
                ()
          | `Memory ->
              init
                ~kind:(`Duo_index_memory paths)
                ?patch_context
                ?readonly
                ?index_log_size
                ~data_dir
                ())
      | `IrminTezedge paths ->
          let ((path1, path2) as paths) = create_duo_path data_dir paths in
          let*! () =
            Events.(emit warning_experimental) ("irmin", path1, "tezedge", path2)
          in
          init
            ~kind:(`Duo_tezedge paths)
            ?patch_context
            ?readonly
            ?index_log_size
            ~data_dir
            ())
  | Some backend_env_var, Some backend ->
      failwith
        "Found %a context backend while %s=%s"
        Context_metadata.pp
        backend
        backend_variable
        backend_env_var
  | Some backend_env_var, None ->
      failwith
        "Unexpected %s value: expected irmin or brassaia, found %s"
        backend_variable
        backend_env_var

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
  (* FIXME: it needs to be provided by the backend and not by the context_ops *)
  match context_index with
  | Disk_index _ ->
      Context.Checks.Pack.Integrity_check.run
        ?ppf
        ~root:(context_dir root)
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
        ~root:(context_dir root)
        ~auto_repair
        ~always
        ~heads
        ()
  | Brassaia_memory_index _ ->
      Fmt.failwith
        "An in memory context doesn't need to be checked for integrity"
  | Tezedge_index _ | Duo_irmin_tezedge_index _ -> Lwt.return_unit (* FIXME *)
  | Duo_index i ->
      Duo_context.integrity_check ?ppf ~root ~auto_repair ~always ~heads i
  | Duo_memory_index _ ->
      Fmt.failwith
        "An in memory context doesn't need to be checked for integrity"

let is_tezedge (context : Environment_context.t) =
  match context with
  | Context {kind = Tezedge_context.Context; _}
  | Context {kind = Duo_irmin_tezedge_context.Context; _} ->
      true
  | _ -> false

module Upgrade = struct
  (* v_3_3_upgrade:
    - Unifies all context directories ("context", "brassaia_context",
      "tezedge_context") in "context", fails on conflicts.
    - Adds a metadata.json file in the context directory to identify the context
    backend
    - Default backend switch from irmin to brassaia
    - Irmin nodes migrate to brassaia unless explicitely opted-out by running
      with TEZOS_CONTEXT_BACKEND=irmin *)
  let v_3_3_upgrade ~data_dir =
    let open Lwt_result_syntax in
    let context_dir = context_dir data_dir in
    let brassaia_dir = brassaia_context_dir data_dir in
    let tezedge_dir = tezedge_context_dir data_dir in
    let*! existing_dirs =
      Lwt_list.filter_s
        Lwt_unix.file_exists
        [context_dir; brassaia_dir; tezedge_dir]
    in
    match existing_dirs with
    | [] -> return_unit
    | [dir] when dir = context_dir -> (
        (* migrate Irmin context to Brassaia unless explicitely opted-out *)
        let backend_env_var =
          Sys.getenv_opt backend_variable |> Option.map String.lowercase_ascii
        in
        match backend_env_var with
        | Some "irmin" -> Context_metadata.write_metadata_file dir Irmin
        | None | Some "brassaia" ->
            Context_metadata.write_metadata_file dir Brassaia
        | Some str ->
            failwith
              "Unexpected %s value: expected irmin or brassaia, found %s"
              backend_variable
              str)
    | [dir] (* when dir <> context_dir *) ->
        let* () =
          if dir = brassaia_dir then
            Context_metadata.write_metadata_file dir Brassaia
          else Context_metadata.write_metadata_file dir Tezedge
        in
        Lwt_result.ok @@ Lwt_unix.rename dir context_dir
    | _ ->
        failwith
          "Found too many context directories : %a."
          (Format.pp_print_list Format.pp_print_string)
          existing_dirs
end
