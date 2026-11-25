(*****************************************************************************)
(*                                                                           *)
(* SPDX-License-Identifier: MIT                                              *)
(* Copyright (c) 2026 Nomadic Labs. <contact@nomadic-labs.com>               *)
(*                                                                           *)
(*****************************************************************************)

open Tezos_ci

module CI = Cacio.Make (struct
  let name = "release_site"

  let paths = ["release_site/**/*"]
end)

let job_build =
  CI.job
    "build"
    ~__POS__
    ~stage:Build
    ~description:"Build the Release-page executable."
    ~image:Images.Base_images.alpine_release_page
    ~artifacts:
      (Gitlab_ci.Util.artifacts
         ~name:"release_site_exe"
         ~when_:On_success
         ~expire_in:(Duration (Days 1))
         [
           "_build/default/release_site/src/version_manager.exe";
           "_build/default/release_site/src/release_site.exe";
         ])
    ~script:["eval $(opam env)"; "make -C release_site/ build"]

let job_build_tezt =
  CI.job
    "build_tezt"
    ~__POS__
    ~stage:Build
    ~description:"Build the Release-page Tezt executable."
    ~image:Images.Base_images.alpine_release_page
    ~artifacts:
      (Gitlab_ci.Util.artifacts
         ~name:"release_page_tezt_exe"
         ~when_:On_success
         ~expire_in:(Duration (Days 1))
         ["_build/default/release_site/tezt/main.exe"])
    ~sccache:(Cacio.sccache ())
    ~script:["eval $(opam env)"; "dune build release_site/tezt/"]

let job_test =
  CI.tezt_job
    ""
    ~__POS__
    ~description:"Test the release page tools."
    ~pipeline:`merge_request
    ~needs:[(Artifacts, job_build); (Artifacts, job_build_tezt)]
    ~select_tezts:false
    ~tezt_exe:"release_site/tezt/main.exe"

let release_site_variables = function
  | `test ->
      (* The S3_BUCKET and DISTRIBUTION_ID depend on the release type (tests
         or not). *)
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

(* Jobs that read, modify and write the versions.json files of a bucket,
   or that render the site from them, must not run concurrently:
   they share a resource group per bucket. *)
let resource_group = function
  | `test -> "release-page-test-bucket"
  | `real -> "release-page"

let render_script = "./release_site/scripts/render_release_site.sh"

let upload_script = "./release_site/scripts/upload_release_site.sh"

(* With [~upload:true], the job also uploads the rendered site. *)
let make_job_render ?(needs = []) ?only_if ?resource_group ~upload ~name
    pipeline_type =
  CI.job
    name
    ~__POS__
    ?only_if
    ?resource_group
    ~image:Images.Base_images.alpine_release_page
    ~stage:Publish
    ~environment:Gitlab_ci.Types.{name = "release-page"; action = Some Access}
    ~description:
      (if upload then
         "Render the whole release site: regenerate every component's page \
          from its published versions.json, then upload the site. Reflects \
          what has been deployed by the [deploy-assets] jobs, so it neither \
          deploys assets nor depends on any build job."
       else
         "Render the whole release site, without uploading it: regenerate \
          every component's page from its published versions.json. Reflects \
          what has been deployed by the [deploy-assets] jobs, so it neither \
          deploys assets nor depends on any build job. The rendered site is an \
          artifact of the job.")
    ~needs
    ~artifacts:
      ((* Keep the rendered site so a release's output can be inspected from
          the job, and uploaded by another job. *)
       Gitlab_ci.Util.artifacts
         ~expire_in:(Duration (Days 1))
         ["_release_site"])
    ~variables:(release_site_variables pipeline_type)
    ~script:
      (["eval $(opam env)"; render_script]
      @ if upload then [upload_script] else [])
    ~retry:Gitlab_ci.Types.{max = 0; when_ = []}

let job_render ?needs pipeline_type =
  make_job_render ?needs ~upload:true ~name:"render" pipeline_type

(* Jobs of the [octez_release] pipeline.

   [render] only renders the site, so that the rendered site can be reviewed
   before [upload] publishes it. Their twins do the same with the test bucket.
   They are only included for tags of versions and packaging revisions:
   other tags add nothing to the release site.
   In scheduled pipelines of tezos/tezos, [render_check] checks that the
   published site can still be rendered, with the credentials of releases.
   It is [render], but automatic: a job has the same trigger in all the
   pipelines in which it is included, and [render] must be manual in tag
   pipelines, so it can only run after the [deploy-assets] jobs.
   They do not need the [deploy-assets] jobs, as those are manual: the
   release manager runs them once the assets they want to publish are
   deployed, and can run them again if needed. *)

let job_render_octez_release =
  make_job_render
    ~only_if:
      Cacio.Condition.(
        Tezos_ci_pipelines.octez_version_or_revision_tag
        && Tezos_ci_pipelines.publishes_publicly)
    ~resource_group:(resource_group `real)
    ~upload:false
    ~name:"render"
    `real

let job_render_check_octez_release =
  make_job_render
    ~only_if:
      Cacio.Condition.(
        Tezos_ci_pipelines.scheduled_test_release
        && variable_matches "CI_PROJECT_NAMESPACE" "tezos")
    ~resource_group:(resource_group `real)
    ~upload:false
    ~name:"render_check"
    `real

let job_render_octez_release_test_bucket =
  make_job_render
    ~only_if:
      Cacio.Condition.(
        Tezos_ci_pipelines.octez_version_or_revision_tag
        && Tezos_ci_pipelines.tests_publication)
    ~resource_group:(resource_group `test)
    ~upload:false
    ~name:"render-test-bucket"
    `test

let make_job_upload ~only_if ~name ~render pipeline_type =
  CI.job
    name
    ~__POS__
    ~only_if
    ~resource_group:(resource_group pipeline_type)
    ~image:Images.Base_images.alpine_release_page
    ~stage:Publish
    ~environment:Gitlab_ci.Types.{name = "release-page"; action = Some Access}
    ~description:
      "Upload the release site rendered by the render job, and invalidate the \
       CloudFront cache."
    ~needs:[(Artifacts, render)]
    ~variables:(release_site_variables pipeline_type)
    ~script:[upload_script]
    ~retry:Gitlab_ci.Types.{max = 0; when_ = []}

let job_upload_octez_release =
  make_job_upload
    ~only_if:
      Cacio.Condition.(
        Tezos_ci_pipelines.octez_version_or_revision_tag
        && Tezos_ci_pipelines.publishes_publicly)
    ~name:"upload"
    ~render:job_render_octez_release
    `real

let job_upload_octez_release_test_bucket =
  make_job_upload
    ~only_if:
      Cacio.Condition.(
        Tezos_ci_pipelines.octez_version_or_revision_tag
        && Tezos_ci_pipelines.tests_publication)
    ~name:"upload-test-bucket"
    ~render:job_render_octez_release_test_bucket
    `test

let () =
  Tezos_ci_pipelines.register_merge_request_jobs [(Auto, job_test)] ;
  Cacio.register_jobs
    Tezos_ci_pipelines.schedule_extended_test
    [(Auto, job_test)] ;
  Cacio.register_jobs
    Tezos_ci_pipelines.publish_release_page
    [(Manual, job_render `real)] ;
  Cacio.register_jobs
    Tezos_ci_pipelines.publish_test_release_page
    [(Manual, job_render `test)]
