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

  let archive_of rust_dep =
    match rust_dep with
    | EtherlinkWasmRuntime -> Etherlink_wasm_runtime
    | Wasmer_riscvPvm -> Rust_deps
    | ZCash -> Rustzcash_deps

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

  (** Linking dependencies only reduce by removing suplicates *)
  let reduce_link_deps link_deps =
    let dep_id d =
      match d with
      | ZCash -> 1
      | Wasmer_riscvPvm -> 2
      | EtherlinkWasmRuntime -> 3
    in
    let compare a b =
      match (a, b) with RustDep a, RustDep b -> compare (dep_id a) (dep_id b)
    in
    List.sort_uniq compare link_deps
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

  module RustDeps = struct
    module ArchiveImplMap = Map.Make (struct
      type t = archive

      let compare a b = compare (archive_level a) (archive_level b)
    end)

    let implementor_of_archive : TU.target ArchiveImplMap.t ref =
      ref ArchiveImplMap.empty

    let target_implementing_rust_lib archive =
      ArchiveImplMap.find archive !implementor_of_archive

    let register_target target archive =
      implementor_of_archive :=
        ArchiveImplMap.add archive target !implementor_of_archive
  end

  (** For an executable, obtain the linking libraries required given by the distinct linking dependencies. *)
  let executable_deps_of internal_link_deps =
    let rust_deps, other_deps =
      List.partition_map
        (fun ld -> match ld with RustDep rust_dep -> Either.left rust_dep)
        internal_link_deps
    in
    (* Check that all link-deps are from the allowed link_deps *)
    if List.length other_deps <> 0 then
      TU.error "Only rust dependencies allowed as link_deps (for now)" ;
    let rust_libs = List.map LinkTypes.archive_of rust_deps in
    let combined_rust_lib = LinkTypes.reduce_archives rust_libs in
    match combined_rust_lib with
    | None -> []
    | Some rust_lib -> [RustDeps.target_implementing_rust_lib rust_lib]

  let compute_deps ~target_kind:kind ~target_deps:deps ~link_deps =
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
    let deps_of_deps = List.filter_map TU.get_internal deps in
    let link_deps_of_deps =
      List.flatten @@ List.map TU.get_link_deps deps_of_deps
    in
    let all_link_deps = link_deps_of_deps @ link_deps in
    let link_deps = reduce_link_deps @@ all_link_deps in
    let deps =
      if TU.is_internal_kind_lib kind then
        (* For a library, nothing needs to be added *)
        deps
      else
        (* For an executable, compute minimum set of dependencies to add to satisfy linking requirements *)
        let added_deps = executable_deps_of link_deps in
        deps @ added_deps
    in
    (deps, link_deps)

  let register_target target archive =
    RustDeps.register_target target archive ;
    LinkTypes.deps_implemented_by archive
end
