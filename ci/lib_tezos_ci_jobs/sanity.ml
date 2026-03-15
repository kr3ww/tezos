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

(* ── Legacy variants (shadow mode) ────────────────────────────
   These run the original shell scripts with the original CI images,
   in parallel with the Dagger jobs above. Comparing pass/fail and
   duration validates the migration before the legacy jobs are removed. *)

let job_sanity_ci_legacy =
  CI.job
    "sanity_ci_legacy"
    ~__POS__
    ~description:
      "[Legacy] Check that generated dune, .opam and .yml files are \
       up-to-date."
    ~image:Tezos_ci.Images.CI.build_master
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
    [
      "./scripts/ci/take_ownership.sh";
      "eval $(opam env)";
      "make --silent -C manifest check";
      "make --silent -C ci check";
    ]

let job_docker_hadolint_legacy =
  let files_to_lint = ["build.Dockerfile"; "Dockerfile"] in
  CI.job
    "docker:hadolint_legacy"
    ~__POS__
    ~description:"[Legacy] Run hadolint on some Docker files."
    ~image:Tezos_ci.Images.hadolint
    ~stage:Test
    ~only_if_changed:files_to_lint
    (List.map (( ^ ) "hadolint ") files_to_lint)

let job_oc_ocaml_fmt_legacy =
  CI.job
    "oc.ocaml_fmt_legacy"
    ~__POS__
    ~description:
      "[Legacy] Check that .ocamlformat files are all the same, and check \
       that OCaml source files are correctly formatted using ocamlformat."
    ~image:Tezos_ci.Images.CI.build_master
    ~stage:Test
    ~only_if_changed:["**/.ocamlformat"; "**/*.ml"; "**/*.mli"]
    ~dune_cache:true
    [
      "./scripts/ci/take_ownership.sh";
      ". ./scripts/version.sh";
      "eval $(opam env)";
      "scripts/lint.sh --check-ocamlformat";
      "scripts/ci/dune.sh build --profile=dev @fmt";
    ]

let job_semgrep_legacy =
  CI.job
    "oc.semgrep_legacy"
    ~__POS__
    ~description:"[Legacy] Run a linter on OCaml code."
    ~image:Tezos_ci.Images.semgrep_agent
    ~stage:Test
    ~only_if_changed:
      ["src/**/*"; "tezt/**/*"; "devtools/**/*"; "scripts/semgrep/**/*"]
    [
      "echo \"OCaml code linting. For information on how to reproduce locally, \
       check out scripts/semgrep/README.md\"";
      "sh ./scripts/semgrep/lint-all-ocaml-sources.sh";
    ]

let job_oc_misc_checks_legacy =
  Cacio.parameterize @@ fun mode ->
  CI.job
    "oc.misc_checks_legacy"
    ~__POS__
    ~description:
      "[Legacy] Perform miscellaneous checks: lint, check WASM PVM \
       regressions, check EVM store migrations, check rollup node SQL \
       migrations, check DAL store migrations, check licences."
    ~image:Tezos_ci.Images.CI.test_master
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
    (List.flatten
       [
         [
           "./scripts/ci/take_ownership.sh";
           ". ./scripts/version.sh";
           "eval $(opam env)";
           ". $HOME/.venv/bin/activate";
         ];
         [
           "./scripts/ci/lint_misc_check.sh";
           "scripts/check_wasm_pvm_regressions.sh check";
           "etherlink/scripts/check_evm_store_migrations.sh check";
           "./scripts/check_rollup_node_sql_migrations.sh check";
           "./src/lib_dal_node/scripts/check_dal_store_migrations.sh check";
         ];
         (match mode with
         | `full -> ["./scripts/ci/lint_check_licenses.sh"]
         | `no_license_check -> []);
       ])

let job_check_jsonnet_legacy =
  CI.job
    "check_jsonnet_legacy"
    ~__POS__
    ~image:Tezos_ci.Images.jsonnet_master
    ~description:"[Legacy] Check jsonnet format and lint."
    ~stage:Test
    ~only_if_changed:["**/*.jsonnet"]
    [
      "cd grafazos/";
      "jb install github.com/grafana/grafonnet/gen/grafonnet-v11.1.0@1ce5aec";
      "cd ../";
      "scripts/lint.sh --check-jsonnet-format";
      "scripts/lint.sh --check-jsonnet-lint";
    ]

let job_check_rust_fmt_legacy =
  CI.job
    "check_rust_fmt_legacy"
    ~__POS__
    ~description:"[Legacy] Check formatting on Rust source files."
    ~image:Tezos_ci.Images.Base_images.rust_toolchain_trixie
    ~stage:Test
    ~only_if_changed:["**/*.rs"]
    ["scripts/check-format-rust.sh"]

let job_nix_legacy =
  CI.job
    "nix_legacy"
    ~__POS__
    ~description:"[Legacy] Check that the Nix lock file is up-to-date."
    ~image:Tezos_ci.Images.nix
    ~stage:Test
    ~artifacts:(Gitlab_ci.Util.artifacts ~when_:On_failure ["flake.lock"])
    ~only_if_changed:["**/*.nix"; "flake.lock"; "scripts/version.sh"]
    ~cache:[Gitlab_ci.Util.cache ~key:"nix-store" ["/nix/store"]]
    [
      "mkdir -p ~/.config/nix";
      "echo 'extra-experimental-features = flakes nix-command' > \
       ~/.config/nix/nix.conf";
      "nix run .#ci-check-version-sh-lock";
    ]

let job_commit_titles_legacy =
  Cacio.parameterize @@ fun mode ->
  CI.job
    "commit_titles_legacy"
    ~__POS__
    ~description:
      "[Legacy] Check that commit titles match the developer guidelines."
    ~image:Tezos_ci.Images.CI.prebuild_master
    ~stage:Test
    ~force:true
    ~allow_failure:
      (match mode with
      | `strict -> No
      | `lenient -> With_exit_codes [65])
    ["./scripts/ci/check_commit_messages.sh || exit $?"]

let register () =
  CI.register_merge_request_jobs
    [
      (* Dagger jobs *)
      (Immediate, job_sanity_ci);
      (Immediate, job_docker_hadolint);
      (Immediate, job_oc_ocaml_fmt);
      (Immediate, job_semgrep);
      (Immediate, job_oc_misc_checks `full);
      (Immediate, job_check_jsonnet);
      (Immediate, job_check_rust_fmt);
      (Immediate, job_nix);
      (* Legacy shadow jobs *)
      (Immediate, job_sanity_ci_legacy);
      (Immediate, job_docker_hadolint_legacy);
      (Immediate, job_oc_ocaml_fmt_legacy);
      (Immediate, job_semgrep_legacy);
      (Immediate, job_oc_misc_checks_legacy `full);
      (Immediate, job_check_jsonnet_legacy);
      (Immediate, job_check_rust_fmt_legacy);
      (Immediate, job_nix_legacy);
    ] ;
  CI.register_before_merging_jobs
    [
      (Immediate, job_commit_titles `lenient);
      (Immediate, job_commit_titles_legacy `lenient);
    ] ;
  CI.register_merge_train_jobs
    [
      (Immediate, job_commit_titles `strict);
      (Immediate, job_commit_titles_legacy `strict);
    ] ;
  CI.register_schedule_extended_test_jobs
    [
      (* Dagger jobs *)
      (Immediate, job_sanity_ci);
      (Immediate, job_docker_hadolint);
      (Immediate, job_oc_ocaml_fmt);
      (Immediate, job_semgrep);
      (Immediate, job_oc_misc_checks `no_license_check);
      (Immediate, job_check_jsonnet);
      (Immediate, job_check_rust_fmt);
      (* Legacy shadow jobs *)
      (Immediate, job_sanity_ci_legacy);
      (Immediate, job_docker_hadolint_legacy);
      (Immediate, job_oc_ocaml_fmt_legacy);
      (Immediate, job_semgrep_legacy);
      (Immediate, job_oc_misc_checks_legacy `no_license_check);
      (Immediate, job_check_jsonnet_legacy);
      (Immediate, job_check_rust_fmt_legacy);
    ] ;
  ()
