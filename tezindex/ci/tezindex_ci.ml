(******************************************************************************)
(*                                                                           *)
(* SPDX-License-Identifier: MIT                                              *)
(* Copyright (c) 2026 Nomadic Labs <contact@nomadic-labs.com>                *)
(*                                                                           *)
(******************************************************************************)

open Tezos_ci

module CI = Cacio.Make (struct
  let name = "tezindex"

  let paths = ["tezindex/**/*"]
end)

let job_build_tezindex =
  CI.job
    "build"
    ~__POS__
    ~stage:Build
    ~description:"Build the octez-tezindex binary."
    ~image:Images.CI.build
    ~artifacts:
      (Gitlab_ci.Util.artifacts
         ~name:"octez-tezindex"
         ~when_:On_success
         ~expire_in:(Duration (Days 1))
         ["octez-tezindex"])
    ~cargo_cache:true
    ~dune_cache:true
    [
      "./scripts/ci/take_ownership.sh";
      ". ./scripts/version.sh";
      "eval $(opam env)";
      "scripts/ci/dune.sh build tezindex/bin_tezindex/tezindex_main.exe";
      "cp _build/default/tezindex/bin_tezindex/tezindex_main.exe octez-tezindex";
    ]

let job_build_tezt =
  CI.job
    "build_tezt"
    ~__POS__
    ~stage:Build
    ~description:"Build the Tezindex Tezt executable."
    ~image:Images.CI.build
    ~artifacts:
      (Gitlab_ci.Util.artifacts
         ~name:"tezindex_tezt_exe"
         ~when_:On_success
         ~expire_in:(Duration (Days 1))
         ["_build/default/tezindex/tezt/tests/main.exe"])
    ~cargo_cache:true
    ~dune_cache:true
    [
      "./scripts/ci/take_ownership.sh";
      ". ./scripts/version.sh";
      "eval $(opam env)";
      "scripts/ci/dune.sh build tezindex/tezt/tests/main.exe";
    ]

let tezt_job =
  CI.tezt_job
    ~tezt_exe:"tezindex/tezt/tests/main.exe"
    ~only_if_changed:
      (Changeset.encode
         Tezos_ci_jobs.Changesets.(
           Changeset.(changeset_base @ changeset_octez_source_content))
      @ ["tezindex/**/*"])
    ~needs:[(Artifacts, job_build_tezt); (Artifacts, job_build_tezindex)]
    ~needs_legacy:
      [
        ( Artifacts,
          Tezos_ci_jobs.Code_verification.job_build_x86_64_release
            Before_merging );
        ( Artifacts,
          Tezos_ci_jobs.Code_verification.job_build_x86_64_exp Before_merging );
      ]

let job_tezt =
  Cacio.parameterize @@ fun pipeline ->
  tezt_job
    ""
    ~__POS__
    ~pipeline
    ~description:"Run Tezindex Tezt tests."
    ~test_selection:
      (Tezos_ci_jobs.Tezt.tests_tag_selector [Not (Has_tag "flaky")])
    ~parallel_jobs:1
    ~parallel_tests:3
    ~retry_jobs:2

let register () =
  CI.register_merge_request_jobs [(Auto, job_tezt `merge_request)]
