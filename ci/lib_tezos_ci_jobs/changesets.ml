(*****************************************************************************)
(*                                                                           *)
(* SPDX-License-Identifier: MIT                                              *)
(* Copyright (c) 2025 Nomadic Labs. <contact@nomadic-labs.com>               *)
(*                                                                           *)
(*****************************************************************************)

open Tezos_ci

(** {2 Changesets} *)

let octez_source_content =
  List.map
    (fun path -> if Sys.is_directory path then path ^ "/**/*" else path)
    (read_lines_from_file "script-inputs/octez-source-content")
  |> List.filter (fun f -> f <> "CHANGES.rst" && f <> "LICENSES/**/*")
  |> Changeset.make

(** Test data that the Octez test suites read at runtime. *)
let test_data = ["michelson_test_scripts/**/*"; "tzt_reference_test_suite/**/*"]

(** Only if octez source code has changed *)
let changeset_octez =
  Changeset.(octez_source_content @ make ("etherlink/**/*" :: test_data))

(** The parts of [etherlink/] that the global Tezt suite can depend on.

    [tezt/tests/main.exe] reaches [etherlink/] through a handful of runtime
    dependencies only: the [--version] tests of [tezt/tests/binaries.ml] use
    [octez-evm-node], [fa-bridge-watchtower] and
    [etherlink-governance-observer], and [octez-evm-node] links the WASM
    runtime. No Octez test depends on the kernels, on [etherlink/tezt/] or on
    the other Etherlink binaries — the only one that carries the [evm_kernel]
    tag is the meta-test of [tezt/tests/basic.ml], which is [ci_disabled].

    To re-derive this list, run for each subdirectory [d] of [etherlink/]:
    {v
      TSL=$(manifest/manifest --manifezt -- $(git ls-files etherlink/$d))
      _build/default/tezt/tests/main.exe "$TSL" --list-tsv
    v}
    and keep the subdirectories that select at least one test. *)
let etherlink_paths_used_by_octez_tezt =
  [
    "etherlink/bin_node/**/*";
    "etherlink/fa-bridge-watchtower/**/*";
    "etherlink/governance-metrics/**/*";
    "etherlink/lib_wasm_runtime/**/*";
    "etherlink/lib_wasm_runtime_callbacks/**/*";
  ]

(** Products outside of [script-inputs/octez-source-content] that the global
    Tezt suite nonetheless exercises: [tezt/tests/teztale_test.ml] and the
    Teztale [--version] tests, [tezt/tests/injector_test.ml], and the
    libraries linked into the Etherlink binaries tested by
    [tezt/tests/binaries.ml].

    Without these, a merge request that only touches one of them starts no
    Tezt job at all, even though Manifezt selects tests for it. Derived with
    the same recipe as {!etherlink_paths_used_by_octez_tezt}. *)
let other_paths_used_by_octez_tezt =
  [
    "teztale/**/*";
    "contrib/octez_injector_server/**/*";
    "websocket/**/*";
    "efunc-core/**/*";
  ]

(** What the global Tezt suite can actually exercise, i.e. what the Tezt jobs
    are gated on instead of {!changeset_octez}.

    Gating them on {!changeset_octez} makes an Etherlink-only merge request
    start the whole [tezt] job (34 parallel jobs), each of which boots a
    runner, downloads the build artifacts, and then has Manifezt select no
    test at all. Measured on a sample of merge request pipelines, that is
    ~1.4 runner-hours burnt per pipeline on ~79% of them. Conversely,
    {!changeset_octez} misses products that do have Tezt tests, so that this
    changeset is not a subset of it. *)
let changeset_octez_tezt =
  Changeset.(
    octez_source_content
    @ make
        (List.concat
           [
             etherlink_paths_used_by_octez_tezt;
             other_paths_used_by_octez_tezt;
             test_data;
           ]))
