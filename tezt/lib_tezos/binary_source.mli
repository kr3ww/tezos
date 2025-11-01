(*****************************************************************************)
(*                                                                           *)
(* SPDX-License-Identifier: MIT                                              *)
(*                                                                           *)
(*****************************************************************************)

(** Minimal abstraction describing where Tezt should grab Octez executables. *)

type t

(** Absolute directory that holds the binaries (for logging/debug). *)
val root : t -> string

(** Return the path to a given executable (e.g. ["octez-node"]).  Fails with
    [Test.fail] if the file is missing or not executable. *)
val binary_path : t -> name:string -> string Lwt.t

(** Same as {!binary_path} but returns the computed path immediately without
    checking for existence or permissions.  Useful when a synchronous path is
    required (e.g. to populate daemon records) and validation will happen later
    when the process is spawned. *)
val resolve : t -> name:string -> string

(** Resolve the path to [binary_name] using either an explicit [binary_source],
    a [binary_dir] fallback (converted with {!of_local_dir}), or a provided
    [default] path when no override is supplied.  Passing both [binary_source]
    and [binary_dir] raises [Invalid_argument]. *)
val resolve_with_fallback :
  default:string ->
  binary_name:string ->
  ?binary_source:t ->
  ?binary_dir:string ->
  unit ->
  string

(** Resolve using the metadata provided by a [Uses.t].  The default path is
    [Uses.path use] and the binary name is its basename. *)
val resolve_of_use :
  ?binary_source:t ->
  ?binary_dir:string ->
  Tezt_wrapper.Uses.t ->
  string

(** Use binaries from an existing directory (another worktree, locally built
    bundle, etc.).  Optional [label] shows up in logs; defaults to ["local"]. *)
val of_local_dir : ?label:string -> string -> t

(** Resolve a [Uses.t] using the same lookup table Tezt already relies on. *)
val binary_for_uses : t -> Tezt_wrapper.Uses.t -> string Lwt.t

(** Download a tarball of static binaries, unpack it once into the cache, and
    return a source pointing at the unpacked directory.

    - [url]: HTTP(S) URL of the archive.
    - [cache_key]: unique key used as the directory name under the cache root.
      Passing the same key skips the download on subsequent runs.
    - [checksum]: optional sha256 hex digest; enforced when provided.
    - [label]: human-readable name in logs; defaults to [cache_key].

    The cache root defaults to [$TEZT_BINARY_CACHE] or
    [~/.cache/tezt-binaries] and is created on demand.  Errors during download
    or extraction raise [Test.fail].

    {[
      let* head = Binary_source.of_local_dir Tezt.Base.project_root in
      let* release =
        Binary_source.from_url
          ~label:"v21.5"
          ~cache_key:"octez-v21.5-linux-x86_64"
          ~url:"https://example.com/octez-v21.5-linux_x86_64.tar.gz"
          ()
      in
      let* node =
        Node.init ~binary_source:release ~name:"legacy-node" Node.[Connections 0]
      in
      let* baker =
        Baker.create ~binary_source:head ~protocol:Protocol.Alpha client
      in
      unit
    ]}
*)
val from_url :
  cache_key:string ->
  url:string ->
  ?checksum:string ->
  ?label:string ->
  unit ->
  t Lwt.t

(** Directory where downloaded archives are stored.  Exported so manual tests
    can share or override it if needed. *)
val cache_root : unit -> string
