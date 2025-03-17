(*****************************************************************************)
(*                                                                           *)
(* SPDX-License-Identifier: MIT                                              *)
(* SPDX-FileCopyrightText: 2025 TriliTech <contact@trili.tech>               *)
(*                                                                           *)
(*****************************************************************************)

module LinkTypes = struct
  type rust_dep = ZCash | Wasmer_riscvPvm | EtherlinkWasmRuntime

  type archive = Rustzcash_deps | Rust_deps | Etherlink_wasm_runtime

  (* A sum type was chosen to signal currently only rust deps are supported. *)
  type t = RustDep of rust_dep

  let name link_dep =
    match link_dep with
    | RustDep ZCash -> "zcash"
    | RustDep Wasmer_riscvPvm -> "wasmer_riscv"
    | RustDep EtherlinkWasmRuntime -> "etherlink"

  let compare_link_deps a b =
    let dep_id ld =
      match ld with
      | RustDep ZCash -> 1
      | RustDep Wasmer_riscvPvm -> 2
      | RustDep EtherlinkWasmRuntime -> 3
    in
    compare (dep_id a) (dep_id b)

  module LinkDepSet = Set.Make (struct
    type nonrec t = t

    let compare = compare_link_deps
  end)

  (** Hard coded path of rust lib targets used "behind the scenes" 
      to avoid more confusion in the manifest *)
  let path_of_rust_lib lib =
    match lib with
    | Rustzcash_deps -> "src/rustzcash_deps"
    | Rust_deps -> "src/rust_deps"
    | Etherlink_wasm_runtime -> "etherlink/lib_wasm_runtime"

  let rust_lib_of_path path =
    match path with
    | path when path = path_of_rust_lib Rustzcash_deps -> Some Rustzcash_deps
    | path when path = path_of_rust_lib Rust_deps -> Some Rust_deps
    | path when path = path_of_rust_lib Etherlink_wasm_runtime ->
        Some Etherlink_wasm_runtime
    | _ -> None

  (* These deps are used as arguments to [link_deps] option of manifest targets.
     The hard coded archives have relations of "A contains B".
     We only return the added dependency set versus the next lower archive
     in order to only use the minimal archive necessary, minimising compile times *)
  let deps_implemented_by archive =
    RustDep
      (match archive with
      | Rustzcash_deps -> ZCash
      | Rust_deps -> Wasmer_riscvPvm
      | Etherlink_wasm_runtime -> EtherlinkWasmRuntime)

  let archive_of link_dep =
    match link_dep with
    | RustDep rust_dep -> (
        match rust_dep with
        | EtherlinkWasmRuntime -> Etherlink_wasm_runtime
        | Wasmer_riscvPvm -> Rust_deps
        | ZCash -> Rustzcash_deps)

  let archive_level archive =
    match archive with
    | Rustzcash_deps -> 1
    | Rust_deps -> 2
    | Etherlink_wasm_runtime -> 3

  let reduce_archives archives =
    let reduce lib1 lib2 =
      if archive_level lib1 < archive_level lib2 then lib2 else lib1
    in
    match archives with
    | [] -> None
    | head :: tail -> Some (List.fold_left reduce head tail)

  let link_flags_of archive =
    let archive_name_arg =
      match archive with
      | Rustzcash_deps -> "-loctez_rustzcash_deps"
      | Rust_deps -> "-loctez_rust_deps"
      | Etherlink_wasm_runtime -> "-loctez_evm_node_rust_deps"
    in
    ["-cclib"; archive_name_arg]

  (** Linking dependencies only reduce by removing suplicates *)
  let reduce_link_deps link_deps = List.sort_uniq compare_link_deps link_deps
end

type t = LinkTypes.t

module type TargetUtilsSig = sig
  type target

  type internal_target

  type target_kind

  val get_internal : target -> internal_target option

  val get_link_deps : internal_target -> t list

  val is_internal_kind_lib : target_kind -> bool

  val path_of_internal_target : internal_target -> string

  val debug_name : target -> string

  val debug_kind : target_kind -> string

  val error : ('a, unit, string, unit) format4 -> 'a
end

module LinkDeps (TU : TargetUtilsSig) = struct
  open LinkTypes

  module LinkSets = struct
    let registered_link_sets : string list ref = ref []

    (** Generates the cargo workspace member name from a set of rust deps.
      Name is "octez_rust_deps_<deps>" where deps is the concatenation 
      of the distinct rust deps *)
    let dep_set_name link_deps =
      link_deps |> LinkDepSet.to_list |> List.map name
      |> List.map (String.cat "_")
      |> List.fold_left String.cat "octez_rust_deps"

    let add_link_dep_set dep_set =
      if Bool.not @@ LinkDepSet.is_empty dep_set then
        let name = dep_set_name dep_set in
        let to_add =
          if List.mem name !registered_link_sets then [] else [name]
        in
        registered_link_sets := !registered_link_sets @ to_add

    let all_link_flavours () = !registered_link_sets
  end

  (** For an executable, obtain the rust library required given by the declared linking dependencies. *)
  let compute_archive_of all_link_deps =
    let unique_link_deps = reduce_link_deps all_link_deps in
    let archive =
      unique_link_deps
      |> List.map LinkTypes.archive_of
      |> LinkTypes.reduce_archives
    in
    (archive, LinkDepSet.of_list unique_link_deps)

  let compute_inline archive inline_tests inline_tests_libraries
      inline_tests_link_flags =
    (* This check is needed in order to not add inline_tests options for targets
       which do not define inline_tests, causing a crash in later checks in the manifest *)
    if Option.is_none inline_tests then
      (inline_tests, inline_tests_libraries, inline_tests_link_flags, false)
    else
      let inline_tests_link_flags =
        Option.value ~default:[] inline_tests_link_flags
      in
      let inline_tests_libraries =
        Option.value ~default:[] inline_tests_libraries
      in
      let rust_lib_target =
        archive |> Option.map RustDeps.target_implementing_archive
      in
      let link_flags =
        archive
        |> Option.map LinkTypes.link_flags_of
        |> Option.to_list |> List.flatten
      in
      ( inline_tests,
        Some (inline_tests_libraries @ [rust_lib_target]),
        Some (inline_tests_link_flags @ link_flags),
        true )

  let compute_link_deps kind link_deps deps =
    let reduced_link_deps =
      deps
      |> List.filter_map TU.get_internal
      |> List.map TU.get_link_deps |> List.flatten |> List.append link_deps
      |> reduce_link_deps
    in
    let link_set = LinkDepSet.of_list reduced_link_deps in
    let extra_link_set, required =
      if TU.is_internal_kind_lib kind then (None, false)
      else (Some link_set, true)
    in
    (* Only need to add to concrete dependencies if target is an executable *)
    (deps, reduced_link_deps, extra_link_set, required)

  let compute_opts ~kind ~deps ~link_deps ~inline_tests ~inline_tests_libraries
      ~inline_tests_link_flags =
    let is_linking_dep t =
      Option.is_some @@ Option.join
      @@ Option.map LinkTypes.rust_lib_of_path
      @@ Option.map TU.path_of_internal_target
      @@ TU.get_internal t
    in
    List.iter
      (fun d ->
        if is_linking_dep d then
          TU.error
            "The linking dependecy %s for target %s was specified as a normal \
             dependency. This is not allowed, they instead should only be \
             specified as linking dependencies using 'link_deps'"
            (TU.debug_name d)
            (TU.debug_kind kind))
      deps ;
    List.iter
      (fun d ->
        if is_linking_dep d then
          TU.error
            "The linking dependecy %s for target %s was specified as an inline \
             tests dependency. This is not allowed, they instead are deduced \
             transitively from using `link_deps`. "
            (TU.debug_name d)
            (TU.debug_kind kind))
      (List.filter_map Fun.id @@ List.flatten
      @@ Option.to_list inline_tests_libraries) ;
    let deps, link_deps, archive, link_dep_set, exe_required =
      compute_link_deps kind link_deps deps
    in
    let ( inline_tests,
          inline_tests_libraries,
          inline_tests_link_flags,
          inline_required ) =
      compute_inline
        archive
        inline_tests
        inline_tests_libraries
        inline_tests_link_flags
    in
    (* Register the link dep set if an executable might need it.
       The archive needs registered if it is non empty and if either:
        - the current target defines an executable
        - an inline test requires it *)
    let some_str = if Option.is_some archive then "Some " else "None " in
    let exe_str = if exe_required then "EXE " else "0 " in
    let inl_str = if inline_required then "INL " else "0 " in
    print_string @@ "\n >> target: " ^ TU.debug_kind kind ^ ": " ^ some_str
    ^ "&& (" ^ exe_str ^ "|| " ^ inl_str ^ ")" ^ "   Link deps cnt = "
    ^ Int.to_string (List.length link_deps) ;

    if Option.is_some archive && (exe_required || inline_required) then
      LinkSets.add_link_dep_set link_dep_set ;
    ( deps,
      link_deps,
      inline_tests,
      inline_tests_libraries,
      inline_tests_link_flags )

  let register_target target archive = LinkTypes.deps_implemented_by archive

  let all_link_flavours = LinkSets.all_link_flavours
end
