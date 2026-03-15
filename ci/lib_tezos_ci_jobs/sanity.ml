(*****************************************************************************)
(*                                                                           *)
(* SPDX-License-Identifier: MIT                                              *)
(* Copyright (c) 2025 Nomadic Labs. <contact@nomadic-labs.com>               *)
(*                                                                           *)
(*****************************************************************************)

(* This file defines sanity jobs that are not component-specific.
   As such, the jobs are defined in the [Shared] component.

   Sanity jobs are fast jobs that trigger without the need
   to click on the manual [trigger] job.
   Their purpose is to quickly detect some common mistakes
   before adding jobs to the merge train.
   Most of them also run in [schedule_extended_test]. *)

module CI = Cacio.Shared

let job_sanity_ci =
  CI.job
    "sanity_ci"
    ~__POS__
    ~description:
      "Check that generated dune, .opam and .yml files are up-to-date."
    ~image:Tezos_ci.Images.dagger_runner
    ~stage:Test
    ~only_if_changed:
      [
        "**/manifest/**/*";
        "**/dune";
        "opam/**/*";
        "**/ci/**/*";
        ".gitlab-ci.yml";
        ".gitlab/ci/pipelines/*.yml";
      ]
    ~variables:
      [
        ("DAGGER_MODULE", "sanity");
        ("DAGGER_FUNCTION", "check-generated-files");
      ]
    ["./scripts/ci/dagger-runner.sh"]

let job_docker_hadolint =
  CI.job
    "docker:hadolint"
    ~__POS__
    ~description:"Run hadolint on some Docker files."
    ~image:Tezos_ci.Images.dagger_runner
    ~stage:Test
    ~only_if_changed:["build.Dockerfile"; "Dockerfile"]
    ~variables:
      [
        ("DAGGER_MODULE", "sanity");
        ("DAGGER_FUNCTION", "hadolint");
      ]
    ["./scripts/ci/dagger-runner.sh"]

let job_oc_ocaml_fmt =
  CI.job
    "oc.ocaml_fmt"
    ~__POS__
    ~description:
      "Check that .ocamlformat files are all the same, and check that OCaml \
       source files are correctly formatted using ocamlformat."
    ~image:Tezos_ci.Images.dagger_runner
    ~stage:Test
    ~only_if_changed:["**/.ocamlformat"; "**/*.ml"; "**/*.mli"]
    ~variables:
      [
        ("DAGGER_MODULE", "sanity");
        ("DAGGER_FUNCTION", "ocaml-format");
      ]
    ["./scripts/ci/dagger-runner.sh"]

let job_semgrep =
  CI.job
    "oc.semgrep"
    ~__POS__
    ~description:"Run a linter on OCaml code."
    ~image:Tezos_ci.Images.dagger_runner
    ~stage:Test
    ~only_if_changed:
      ["src/**/*"; "tezt/**/*"; "devtools/**/*"; "scripts/semgrep/**/*"]
    ~variables:
      [
        ("DAGGER_MODULE", "sanity");
        ("DAGGER_FUNCTION", "semgrep");
      ]
    ["./scripts/ci/dagger-runner.sh"]

let job_oc_misc_checks =
  Cacio.parameterize @@ fun mode ->
  CI.job
    "oc.misc_checks"
    ~__POS__
    ~description:
      "Perform miscellaneous checks: lint, check WASM PVM regressions, check \
       EVM store migrations, check rollup node SQL migrations, check DAL store \
       migrations, check licences."
    ~image:Tezos_ci.Images.dagger_runner
    ~stage:Test
    ~only_if_changed:
      [
        "src/**/*";
        "tezt/**/*";
        "devtools/**/*";
        "scripts/**/*";
        "docs/**/*";
        "contrib/**/*";
        "client-libs/**/*";
        "etherlink/**/*";
      ]
    ~variables:
      (("DAGGER_MODULE", "sanity")
       :: ("DAGGER_FUNCTION", "misc-checks")
       :: (match mode with
           | `full -> [("DAGGER_ARGS", "--check-licenses=true")]
           | `no_license_check -> []))
    ["./scripts/ci/dagger-runner.sh"]

(* Note: this job's script includes a copy-paste of the script of [grafazos.build]. *)
let job_check_jsonnet =
  CI.job
    "check_jsonnet"
    ~__POS__
    ~image:Tezos_ci.Images.dagger_runner
    ~description:"Check jsonnet format and lint."
    ~stage:Test
    ~only_if_changed:["**/*.jsonnet"]
    ~variables:
      [
        ("DAGGER_MODULE", "sanity");
        ("DAGGER_FUNCTION", "check-jsonnet");
      ]
    ["./scripts/ci/dagger-runner.sh"]

let job_check_rust_fmt =
  CI.job
    "check_rust_fmt"
    ~__POS__
    ~description:"Check formatting on Rust source files."
    ~image:Tezos_ci.Images.dagger_runner
    ~stage:Test
    ~only_if_changed:["**/*.rs"]
    ~variables:
      [
        ("DAGGER_MODULE", "sanity");
        ("DAGGER_FUNCTION", "rust-format");
      ]
    ["./scripts/ci/dagger-runner.sh"]

(* Necromantic nix-related rites. *)
let job_nix =
  CI.job
    "nix"
    ~__POS__
    ~description:"Check that the Nix lock file is up-to-date."
    ~image:Tezos_ci.Images.dagger_runner
    ~stage:Test
    ~artifacts:(Gitlab_ci.Util.artifacts ~when_:On_failure ["flake.lock"])
    ~only_if_changed:["**/*.nix"; "flake.lock"; "scripts/version.sh"]
    ~cache:[Gitlab_ci.Util.cache ~key:"nix-store" ["/nix/store"]]
    ~variables:
      [
        ("DAGGER_MODULE", "sanity");
        ("DAGGER_FUNCTION", "nix-check");
      ]
    ["./scripts/ci/dagger-runner.sh"]

(* Note: checking commit titles only makes sense in merge request pipelines.
   In scheduled pipelines, it is too late to change commit titles. *)
let job_commit_titles =
  Cacio.parameterize @@ fun mode ->
  CI.job
    "commit_titles"
    ~__POS__
    ~description:"Check that commit titles match the developer guidelines."
    ~image:Tezos_ci.Images.dagger_runner
    ~stage:Test
    ~force:true
    ~allow_failure:
      (match mode with
      | `strict -> No
      | `lenient ->
          (* ./scripts/ci/check_commit_messages.sh exits with code 65
             when a git history contains invalid commits titles
             in situations where that is allowed. *)
          With_exit_codes [65])
    ~variables:
      (("DAGGER_MODULE", "sanity")
       :: ("DAGGER_FUNCTION", "commit-titles")
       :: (match mode with
           | `strict -> [("DAGGER_ARGS", "--strict=true")]
           | `lenient -> []))
    ["./scripts/ci/dagger-runner.sh"]

let register () =
  CI.register_merge_request_jobs
    [
      (Immediate, job_sanity_ci);
      (Immediate, job_docker_hadolint);
      (Immediate, job_oc_ocaml_fmt);
      (Immediate, job_semgrep);
      (Immediate, job_oc_misc_checks `full);
      (Immediate, job_check_jsonnet);
      (Immediate, job_check_rust_fmt);
      (Immediate, job_nix);
    ] ;
  CI.register_before_merging_jobs [(Immediate, job_commit_titles `lenient)] ;
  CI.register_merge_train_jobs [(Immediate, job_commit_titles `strict)] ;
  CI.register_schedule_extended_test_jobs
    [
      (Immediate, job_sanity_ci);
      (Immediate, job_docker_hadolint);
      (Immediate, job_oc_ocaml_fmt);
      (Immediate, job_semgrep);
      (Immediate, job_oc_misc_checks `no_license_check);
      (Immediate, job_check_jsonnet);
      (Immediate, job_check_rust_fmt);
    ] ;
  ()
