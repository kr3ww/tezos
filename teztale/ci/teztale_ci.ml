(*****************************************************************************)
(*                                                                           *)
(* SPDX-License-Identifier: MIT                                              *)
(* Copyright (c) 2025 Nomadic Labs. <contact@nomadic-labs.com>               *)
(*                                                                           *)
(*****************************************************************************)

module CI = Cacio.Make (struct
  let name = "teztale"

  let paths = ["teztale/**/*"]
end)

let job_build =
  Cacio.parameterize @@ fun mode ->
  Cacio.parameterize @@ fun arch ->
  let arch_string = Tezos_ci.Runner.Arch.show_easy_to_distinguish arch in
  CI.job
    ("build-" ^ arch_string)
    ~__POS__
    ~arch
    ?cpu:(match arch with Amd64 -> Some Very_high | Arm64 -> None)
    ~image:Tezos_ci.Images.Base_images.alpine_build
    ~stage:(match mode with `test -> Test | `release -> Build)
    ~description:"Build Teztale."
    ~artifacts:
      (Gitlab_ci.Util.artifacts
         ~name:"teztale-binaries"
         ~expire_in:
           (match mode with
           | `test -> Gitlab_ci.Types.(Duration (Days 1))
           | `release -> Gitlab_ci.Types.Never)
         ~when_:On_success
         ["teztale-binaries/" ^ arch_string ^ "/octez-teztale-*"])
    ~variables:[("PROFILE", "static")]
    ~cargo_cache:true
    ~sccache:(Cacio.sccache ())
    ~script:
      [
        "./scripts/ci/take_ownership.sh";
        ". ./scripts/version.sh";
        "eval $(opam env)";
        "make teztale";
        "mkdir -p ./teztale-binaries/" ^ arch_string;
        "mv octez-teztale-* ./teztale-binaries/" ^ arch_string ^ "/";
      ]

let job_gitlab_release =
  CI.job
    "gitlab_release"
    ~__POS__
    ~image:Tezos_ci.Images.Base_images.ci_release
    ~stage:Publish
    ~description:"Create a GitLab release for Teztale."
    ~needs:
      [
        (Artifacts, job_build `release Amd64);
        (Artifacts, job_build `release Arm64);
      ]
    ~script:["./teztale/scripts/releases/create_gitlab_release.sh"]

let release_page_variables = function
  | `test ->
      [
        ("S3_BUCKET", "release-page-test.nomadic-labs.com");
        ("DISTRIBUTION_ID", "E19JF46UG3Z747");
      ]
  | `real ->
      [
        ("S3_BUCKET", "site-prod.octez.tezos.com");
        ("URL", "octez.tezos.com");
        ("BUCKET_PATH", "/releases");
        ("DISTRIBUTION_ID", "${CLOUDFRONT_DISTRIBUTION_ID}");
      ]

let make_job_deploy_release_page_assets ?only_if ?resource_group ~name
    pipeline_type =
  CI.job
    name
    ~__POS__
    ?only_if
    ?resource_group
    ~image:Tezos_ci.Images.Base_images.alpine_release_page
    ~stage:Publish
    ~environment:Gitlab_ci.Types.{name = "release-page"; action = Some Access}
    ~description:
      "Deploy the Teztale release assets and versions.json. If running in a \
       test pipeline, the assets are pushed in the \
       [release-page-test.nomadic-labs.com] bucket. Otherwise they are pushed \
       in [site.prod.octez.tezos.com]."
    ~needs:
      [
        (Artifacts, job_build `release Amd64);
        (Artifacts, job_build `release Arm64);
      ]
    ~variables:(release_page_variables pipeline_type)
    ~script:
      [
        "eval $(opam env)";
        "./teztale/scripts/releases/deploy_release_page_assets.sh";
      ]

let job_deploy_release_page_assets =
  Cacio.parameterize @@ fun pipeline_type ->
  make_job_deploy_release_page_assets
    ~name:"release-page-deploy-assets"
    pipeline_type

(* [release-page-deploy-assets] for the [octez_release] pipeline,
   in which Teztale is released together with Octez,
   and its twin, which deploys to the test bucket. *)
let job_deploy_release_page_assets_octez_release =
  make_job_deploy_release_page_assets
    ~only_if:
      Cacio.Condition.(
        Tezos_ci_pipelines.octez_version_tag
        && Tezos_ci_pipelines.publishes_publicly)
    ~resource_group:(Release_site_ci.resource_group `real)
    ~name:"release-page-deploy-assets"
    `real

let job_deploy_release_page_assets_octez_release_test_bucket =
  make_job_deploy_release_page_assets
    ~only_if:
      Cacio.Condition.(
        Tezos_ci_pipelines.octez_version_tag
        && Tezos_ci_pipelines.tests_publication)
    ~resource_group:(Release_site_ci.resource_group `test)
    ~name:"release-page-deploy-assets-test-bucket"
    `test

let () =
  Tezos_ci_pipelines.register_merge_request_jobs
    [(Auto, job_build `test Amd64); (Auto, job_build `test Arm64)] ;
  CI.register_scheduled_pipeline
    "daily"
    ~description:"Daily tests to run for Teztale."
    [(Auto, job_build `test Amd64); (Auto, job_build `test Arm64)] ;
  Tezos_ci_pipelines.register_release_jobs
    [(Manual, job_deploy_release_page_assets `real)] ;
  Tezos_ci_pipelines.register_test_release_jobs
    [(Manual, job_deploy_release_page_assets `test)] ;
  Cacio.register_jobs
    Tezos_ci_pipelines.non_release_tag
    [(Auto, job_build `release Amd64); (Auto, job_build `release Arm64)] ;
  Cacio.register_jobs
    Tezos_ci_pipelines.non_release_tag_test
    [(Auto, job_build `release Amd64); (Auto, job_build `release Arm64)] ;
  Cacio.register_jobs
    Tezos_ci_pipelines.schedule_test_release
    [
      (* The build jobs run to exercise them during the scheduled test release.
         No manual job is registered here: it is not relevant to have manual
         jobs in a pipeline that is triggered automatically on a schedule. The
         release page is tested using test release tags instead. *)
      (Auto, job_build `release Amd64);
      (Auto, job_build `release Arm64);
    ] ;
  CI.register_dedicated_release_pipeline
    [
      (Auto, job_gitlab_release);
      (Manual, job_deploy_release_page_assets `real);
      (* Re-render the whole site once Teztale's assets are deployed. *)
      ( Auto,
        Release_site_ci.job_render
          `real
          ~needs:[(Job, job_deploy_release_page_assets `real)] );
    ] ;
  CI.register_dedicated_test_release_pipeline
    [
      (Auto, job_gitlab_release);
      (Manual, job_deploy_release_page_assets `test);
      ( Auto,
        Release_site_ci.job_render
          `test
          ~needs:[(Job, job_deploy_release_page_assets `test)] );
    ] ;
  (* Teztale is released together with Octez,
     if the release manager runs the deploy jobs.
     The builds are automatic, so that they are ready when the release
     manager decides to release Teztale, and so that scheduled pipelines
     check them. They are included in all [octez_release] pipelines:
     a job has the same condition in all the pipelines that include it,
     and these builds are also used by the release pipelines of Teztale. *)
  Cacio.register_jobs
    Tezos_ci_pipelines.octez_release
    [
      (Auto, job_build `release Amd64);
      (Auto, job_build `release Arm64);
      (Manual, job_deploy_release_page_assets_octez_release);
      (Manual, job_deploy_release_page_assets_octez_release_test_bucket);
    ] ;
  ()
