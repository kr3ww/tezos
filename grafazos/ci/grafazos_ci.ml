(*****************************************************************************)
(*                                                                           *)
(* SPDX-License-Identifier: MIT                                              *)
(* Copyright (c) 2025 Nomadic Labs. <contact@nomadic-labs.com>               *)
(*                                                                           *)
(*****************************************************************************)

module CI = Cacio.Make (struct
  let name = "grafazos"

  let paths = ["grafazos/**/*"]
end)

let job_build =
  Cacio.parameterize @@ fun stage ->
  CI.job
    "build"
    ~__POS__
    ~image:Tezos_ci.Images.Base_images.debian_jsonnet_trixie
    ~stage
    ~description:"Build the Grafazos dashboards."
    ~artifacts:
      (Gitlab_ci.Util.artifacts
         ~name:"grafazos-dashboards"
         ~expire_in:(Duration (Days 1))
         ~when_:On_success
         ["grafazos/output/**/*.json"])
    ~script:
      [
        "cd grafazos/";
        (* For security, we explicitly install v11.1.0
           which corresponds to commit [1ce5aec]. *)
        "jb install \
         github.com/grafana/grafonnet/gen/grafonnet-v11.1.0@1ce5aec95ce32336fe47c8881361847c475b5254";
        "make";
      ]

let job_gitlab_release =
  CI.job
    "gitlab_release"
    ~__POS__
    ~image:Tezos_ci.Images.Base_images.ci_release
    ~stage:Publish
    ~description:"Create a GitLab release for Grafazos."
    ~needs:[(Artifacts, job_build Build)]
    ~script:["./grafazos/scripts/releases/create_gitlab_release.sh"]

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
      "Deploy the Grafazos release assets and versions.json. If running in a \
       test pipeline, the assets are pushed in the \
       [release-page-test.nomadic-labs.com] bucket. Otherwise they are pushed \
       in [site.prod.octez.tezos.com]."
    ~needs:[(Artifacts, job_build Build)]
    ~variables:(release_page_variables pipeline_type)
    ~script:
      [
        "eval $(opam env)";
        "./grafazos/scripts/releases/deploy_release_page_assets.sh";
      ]

let job_deploy_release_page_assets =
  Cacio.parameterize @@ fun pipeline_type ->
  make_job_deploy_release_page_assets
    ~name:"release-page-deploy-assets"
    pipeline_type

(* [release-page-deploy-assets] for the [octez_release] pipeline,
   in which Grafazos is released together with Octez,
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
  Tezos_ci_pipelines.register_merge_request_jobs [(Auto, job_build Test)] ;
  CI.register_scheduled_pipeline
    "daily"
    ~description:"Daily tests to run for Grafazos."
    [(Auto, job_build Test)] ;
  Tezos_ci_pipelines.register_release_jobs
    [(Manual, job_deploy_release_page_assets `real)] ;
  Tezos_ci_pipelines.register_test_release_jobs
    [(Manual, job_deploy_release_page_assets `test)] ;
  Cacio.register_jobs
    Tezos_ci_pipelines.non_release_tag
    [(Auto, job_build Build)] ;
  Cacio.register_jobs
    Tezos_ci_pipelines.non_release_tag_test
    [(Auto, job_build Build)] ;
  Cacio.register_jobs
    Tezos_ci_pipelines.schedule_test_release
    [
      (* The build job runs to exercise it during the scheduled test release.
         No manual job is registered here: it is not relevant to have manual
         jobs in a pipeline that is triggered automatically on a schedule. The
         release page is tested using test release tags instead. *)
      (Auto, job_build Build);
    ] ;
  CI.register_dedicated_release_pipeline
    [
      (Auto, job_gitlab_release);
      (Manual, job_deploy_release_page_assets `real);
      (* Re-render the whole site once Grafazos's assets are deployed. *)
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
  (* Grafazos is released together with Octez,
     if the release manager runs the deploy jobs.
     The build is automatic, so that it is ready when the release
     manager decides to release Grafazos, and so that scheduled pipelines
     check it. It is included in all [octez_release] pipelines:
     a job has the same condition in all the pipelines that include it,
     and this build is also used by the release pipelines of Grafazos. *)
  Cacio.register_jobs
    Tezos_ci_pipelines.octez_release
    [
      (Auto, job_build Build);
      (Manual, job_deploy_release_page_assets_octez_release);
      (Manual, job_deploy_release_page_assets_octez_release_test_bucket);
    ] ;
  ()
