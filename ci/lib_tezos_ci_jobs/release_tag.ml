(*****************************************************************************)
(*                                                                           *)
(* SPDX-License-Identifier: MIT                                              *)
(* Copyright (c) 2024 Nomadic Labs. <contact@nomadic-labs.com>               *)
(*                                                                           *)
(*****************************************************************************)

(* This module defines the jobs of the [octez_release] pipeline,
   and of the [schedule_test_release] pipeline which tests some of them.

   The [octez_release] pipeline runs on each push of a tag, unless it is
   the release tag of a component that has its own release pipelines.

   The goal of this pipeline is to create
   {{:https://gitlab.com/tezos/tezos/-/releases}Octez releases on
   GitLab}, and to publish the associated artifacts: GitLab packages,
   Docker images, and the release page. *)

open Tezos_ci

(* Some jobs have been migrated to Cacio, in the shared component. *)
module CI = Cacio.Shared

let job_docker_merge_manifests = Docker.job_docker_merge_manifests `released

let job_docker_mirror_to_gitlab_registry =
  Docker.job_docker_mirror_to_gitlab_registry `released

let vuln_predicate = "vuln-predicate.json"

let scanning_report = "gl-container-scanning-report.json"

let job_docker_container_scanning =
  Cacio.parameterize @@ fun mode ->
  CI.job
    "docker:container_scanning"
    ~__POS__
    ~description:
      "Scan released Docker images for vulnerabilities using GCP Artifact \
       Registry scanning"
    ~stage:(match mode with `release -> Test | `test | `docker_hub -> Publish)
    ?allow_failure:
      (match mode with
      (* In the [octez_release] pipeline, vulnerabilities must not block
         the release: a vulnerability can be published on the day of a
         release that cannot wait. The release manager reads the report,
         and can make a packaging revision later. *)
      | `release -> Some Gitlab_ci.Types.Yes
      | `test | `docker_hub -> None)
    ~image:Images.Base_images.alpine_docker_ci
    ~needs:[(Job, job_docker_merge_manifests mode)]
    ~artifacts:
      (Gitlab_ci.Util.artifacts
         ~reports:
           (Gitlab_ci.Util.reports ~container_scanning:scanning_report ())
         [vuln_predicate])
    ~variables:[Docker.docker_hub_variable mode]
    ~script:
      [
        "./scripts/ci/docker_image_names.sh";
        ". ./scripts/ci/docker.env";
        ". ./scripts/ci/docker.sh";
        sf
          "./scripts/ci/container_scanning_gcp.sh %s %s"
          scanning_report
          vuln_predicate;
      ]

(* Test [create_gitlab_package.sh] in [schedule_test_release] pipelines,
   which are not tag pipelines: create a fake tag. *)
let job_gitlab_publish_scheduled_test =
  CI.job
    "gitlab:publish"
    ~__POS__
    ~description:"Create a GitLab package (dry run)."
    ~image:Images.Base_images.ci_release
    ~stage:Publish
    ~needs:
      [
        ( Artifacts,
          Build.job_build_static_linux_released_binaries Amd64 `release );
        ( Artifacts,
          Build.job_build_static_linux_released_binaries Arm64 `release );
      ]
    ~variables:[("CI_COMMIT_TAG", "octez-v0.0")]
    ~id_tokens:Tezos_ci.id_tokens
    ~script:
      [
        "git tag octez-v0.0";
        "${CI_PROJECT_DIR}/scripts/ci/create_gitlab_package.sh --dry-run";
      ]

let release_page_variables ~mode =
  (* The S3_BUCKET and DISTRIBUTION_ID depend on the release type (tests or
     not). *)
  match mode with
  | `test ->
      [
        ("S3_BUCKET", "release-page-test.nomadic-labs.com");
        ("DISTRIBUTION_ID", "E19JF46UG3Z747");
      ]
  | `real ->
      [
        ("S3_BUCKET", "site-prod.octez.tezos.com");
        ("BUCKET_PATH", "/releases");
        ("URL", "octez.tezos.com");
        ("DISTRIBUTION_ID", "${CLOUDFRONT_DISTRIBUTION_ID}");
      ]

let () =
  (* Scheduled *)
  Cacio.register_jobs
    Tezos_ci_pipelines.schedule_test_release
    [
      (Auto, job_docker_merge_manifests `test);
      (Manual, job_docker_mirror_to_gitlab_registry `test);
      (Auto, job_docker_container_scanning `test);
      (Auto, job_gitlab_publish_scheduled_test);
    ] ;
  ()

(* Jobs of the [octez_release] pipeline.

   This pipeline does not depend on the kind of release.
   Build jobs are automatic. They push Docker images to the GCP registry.
   Jobs that publish are manual. Jobs that publish publicly come with twins
   that publish somewhere that users do not see
   (see [Tezos_ci_pipelines.tests_publication]). *)

(* This job has no twin: it only publishes in the current project,
   and it is useful in any project. *)
let job_docker_copy_to_gitlab_registry =
  CI.job
    "docker:mirror_to_gitlab_registry"
    ~__POS__
    ~only_if:Tezos_ci_pipelines.publishes_in_project
    ~description:
      "Copy the Docker images from the GCP registry into this repository's \
       GitLab container registry."
    ~stage:Publish
    ~image:Images.Base_images.alpine_docker_ci
    ~needs:[(Job, job_docker_merge_manifests `release)]
      (* No dind service, and no docker_initialize.sh: the job copies registry
         to registry with regctl, which talks to the registry API directly and
         never needs a Docker daemon. docker_image_names.sh is pure shell. *)
    ~variables:[Docker.docker_hub_variable `release]
    ~script:
      [
        "./scripts/ci/docker_image_names.sh";
        "./scripts/ci/docker_copy_images.sh --to gitlab-registry";
      ]

let job_docker_hub_publish =
  CI.job
    "docker_hub:publish"
    ~__POS__
    ~only_if:Tezos_ci_pipelines.publishes_publicly
    ~description:
      "Copy the Docker images from the GCP registry to Docker Hub, and verify \
       their signatures and attestations on Docker Hub."
    ~stage:Publish
    ~image:Images.Base_images.alpine_docker_ci
    ~needs:[(Job, job_docker_merge_manifests `release)]
    ~services:[{name = Images.Base_images.dind_service}]
    ~variables:
      [("DOCKER_VERSION", Docker.version); Docker.docker_hub_variable `release]
      (* Docker Hub credentials (CI_DOCKER_AUTH) and the production
         signer are scoped to the [docker-publish] environment. *)
    ~environment:Gitlab_ci.Types.{name = "docker-publish"; action = Some Access}
    ~script:
      [
        (* Compute the names of the images in the GCP registry. *)
        "./scripts/ci/docker_initialize.sh --image-names";
        "./scripts/ci/docker_copy_images.sh --to docker-hub";
        (* Compute the names of the images on Docker Hub, to verify them. *)
        "CI_DOCKER_HUB=true ./scripts/ci/docker_image_names.sh";
        "./scripts/ci/docker_verify_signature.sh";
        "./scripts/ci/docker_verify_attestation.sh";
      ]

(* Promote Docker images to another tag: in Docker Hub for real jobs,
   in the GCP registry for their twins.
   Real jobs need nothing, as they act on images that are already on
   Docker Hub: they can be run days after [docker_hub:publish].
   Twins act on images of the current pipeline, so they need
   the vulnerability scan (from which they take the vulnerability predicate)
   and thus the Docker images. *)
let make_job_docker_promote ~__POS__ ~name ~description ~script mode ~only_if =
  let registry =
    match mode with `real -> "docker_hub" | `twin -> "gcp_registry"
  in
  CI.job
    (registry ^ ":" ^ name)
    ~__POS__
    ~only_if
    ~description:
      (match mode with
      | `real -> description ^ " On Docker Hub."
      | `twin -> description ^ " In the GCP registry, not on Docker Hub.")
    ~stage:Publish
    ~image:Images.Base_images.alpine_docker_ci
    ~needs:
      (match mode with
      | `real -> []
      | `twin ->
          [
            (Job, job_docker_merge_manifests `release);
            (Artifacts, job_docker_container_scanning `release);
          ])
    ~retry:no_retry
    ~services:[{name = Images.Base_images.dind_service}]
    ~variables:
      (("DOCKER_VERSION", Docker.version)
      ::
      (match mode with
      | `real -> [("CI_DOCKER_HUB", "true")]
      | `twin ->
          [
            Docker.docker_hub_variable `release;
            ("VULN_PREDICATE", vuln_predicate);
          ]))
    ?environment:
      (match mode with
      | `real ->
          (* Docker Hub credentials (CI_DOCKER_AUTH) and the production
             signer are scoped to the [docker-publish] environment. *)
          Some Gitlab_ci.Types.{name = "docker-publish"; action = Some Access}
      | `twin -> None)
    ~script:["./scripts/ci/docker_initialize.sh --image-names"; script]

(* Tags of final versions and their packaging revisions,
   not of release candidates nor betas. *)
let octez_final_version_or_revision_tag =
  Cacio.Condition.variable_matches
    "CI_COMMIT_TAG"
    "octez-v\\d+\\.\\d+(?:-\\d+)?"

let make_job_docker_promote_to_latest =
  make_job_docker_promote
    ~__POS__
    ~name:"promote_to_latest"
    ~description:"Add the latest tag to the Docker images of this release."
    ~script:"./scripts/ci/docker_promote_to_latest.sh"

let job_docker_hub_promote_to_latest =
  make_job_docker_promote_to_latest
    `real
    ~only_if:
      Cacio.Condition.(
        octez_final_version_or_revision_tag
        && Tezos_ci_pipelines.publishes_publicly)

let job_gcp_registry_promote_to_latest =
  make_job_docker_promote_to_latest
    `twin
    ~only_if:
      Cacio.Condition.(
        octez_final_version_or_revision_tag
        && Tezos_ci_pipelines.tests_publication)

let make_job_docker_promote_revision_to_version =
  make_job_docker_promote
    ~__POS__
    ~name:"promote_revision_to_version"
    ~description:
      "Promote the Docker images from the packaging revision tag to the \
       canonical version tag (e.g., octez-v1.2 from octez-v1.2-1)."
    ~script:"./scripts/ci/docker_promote_to_version.sh"

let job_docker_hub_promote_revision_to_version =
  make_job_docker_promote_revision_to_version
    `real
    ~only_if:
      Cacio.Condition.(
        Tezos_ci_pipelines.octez_revision_tag
        && Tezos_ci_pipelines.publishes_publicly)

let job_gcp_registry_promote_revision_to_version =
  make_job_docker_promote_revision_to_version
    `twin
    ~only_if:
      Cacio.Condition.(
        Tezos_ci_pipelines.octez_revision_tag
        && Tezos_ci_pipelines.tests_publication)

let job_gitlab_create_package =
  CI.job
    "gitlab:create_package"
    ~__POS__
    ~only_if:Tezos_ci_pipelines.publishes_in_project
    ~description:
      "Create GitLab packages with the static executables and the source code."
    ~image:Images.Base_images.ci_release
    ~stage:Publish
    ~needs:
      [
        ( Artifacts,
          Build.job_build_static_linux_released_binaries Amd64 `release );
        ( Artifacts,
          Build.job_build_static_linux_released_binaries Arm64 `release );
      ]
    ~id_tokens:Tezos_ci.id_tokens
    ~allow_failure:No
    ~tag:Gcp_not_interruptible
    ~script:
      [
        (* We run the smoke test only for x86_64 since this job is executed on x86_64. *)
        "./scripts/ci/static_smoke_test.sh x86_64 version";
        "./scripts/ci/restrict_export_to_octez_source.sh";
        "./scripts/ci/create_gitlab_package.sh";
      ]

(* This job reads which packages and Docker images were published.
   So it does not need any other job: it can be run after them,
   and run again if it was run too early.
   It is also included for tags that are not versions, so that the release
   manager can decide whether such tags get a GitLab release. *)
let job_gitlab_release =
  CI.job
    "gitlab:release"
    ~__POS__
    ~only_if:Tezos_ci_pipelines.publishes_in_project
    ~description:
      "Create or update the GitLab release, with links to the published \
       packages and Docker images."
    ~image:Images.Base_images.ci_release
    ~stage:Publish
    ~resource_group:"gitlab-release"
    ~script:["./scripts/releases/create_gitlab_release.sh"]

let make_job_release_page_deploy_assets mode ~only_if =
  let bucket = match mode with `real -> `real | `twin -> `test in
  CI.job
    (match mode with
    | `real -> "release_page.deploy-assets"
    | `twin -> "release_page.deploy-assets-test-bucket")
    ~__POS__
    ~only_if
    ~image:Images.Base_images.alpine_release_page
    ~stage:Publish
    ~environment:Gitlab_ci.Types.{name = "release-page"; action = Some Access}
    ~resource_group:(Release_site_ci.resource_group bucket)
    ~description:
      (match mode with
      | `real ->
          "Deploy the Octez release assets and versions.json in the \
           [site.prod.octez.tezos.com] bucket. For packaging revisions, update \
           the build number and the assets of the version they revise."
      | `twin ->
          "Deploy the Octez release assets and versions.json in the \
           [release-page-test.nomadic-labs.com] bucket. For packaging \
           revisions, update the build number and the assets of the version \
           they revise.")
    ~needs:
      [
        ( Artifacts,
          Build.job_build_static_linux_released_binaries Amd64 `release );
        ( Artifacts,
          Build.job_build_static_linux_released_binaries Arm64 `release );
      ]
    ~variables:(release_page_variables ~mode:bucket)
    ~script:
      ["eval $(opam env)"; "./scripts/releases/deploy-release-page-assets.sh"]

let job_release_page_deploy_assets =
  make_job_release_page_deploy_assets
    `real
    ~only_if:
      Cacio.Condition.(
        Tezos_ci_pipelines.octez_version_or_revision_tag
        && Tezos_ci_pipelines.publishes_publicly)

let job_release_page_deploy_assets_test_bucket =
  make_job_release_page_deploy_assets
    `twin
    ~only_if:
      Cacio.Condition.(
        Tezos_ci_pipelines.octez_version_or_revision_tag
        && Tezos_ci_pipelines.tests_publication)

(* There is no way to test this job without triggering the actual pipeline
   of tez-capital/tezos-macos-pipeline, so it has no twin. *)
let job_dispatch_call_octez_release =
  CI.job
    "dispatch-call"
    ~__POS__
    ~only_if:
      Cacio.Condition.(
        Tezos_ci_pipelines.octez_version_tag
        && Tezos_ci_pipelines.publishes_publicly)
    ~image:Images.Base_images.alpine_prebuild
    ~stage:Publish
    ~description:
      "Trigger the release pipeline from tez-capital/tezos-macos-pipeline, \
       which builds macOS executables."
    ~environment:
      Gitlab_ci.Types.{name = "tezcapital-dispatch"; action = Some Access}
    ~script:["./scripts/releases/dispatch-call.sh"]

let () =
  Cacio.register_jobs
    Tezos_ci_pipelines.octez_release
    [
      (Auto, Build.job_build_static_linux_released_binaries Amd64 `release);
      (Auto, Build.job_build_static_linux_released_binaries Arm64 `release);
      (Auto, job_docker_merge_manifests `release);
      (Auto, job_docker_container_scanning `release);
      (Manual, job_docker_copy_to_gitlab_registry);
      (Manual, job_docker_hub_publish);
      (Manual, job_docker_hub_promote_to_latest);
      (Manual, job_gcp_registry_promote_to_latest);
      (Manual, job_docker_hub_promote_revision_to_version);
      (Manual, job_gcp_registry_promote_revision_to_version);
      (Manual, job_gitlab_create_package);
      (Manual, job_gitlab_release);
      (Manual, job_release_page_deploy_assets);
      (Manual, job_release_page_deploy_assets_test_bucket);
      (Manual, Release_site_ci.job_render_octez_release);
      (Manual, Release_site_ci.job_render_octez_release_test_bucket);
      (Manual, Release_site_ci.job_upload_octez_release);
      (Manual, Release_site_ci.job_upload_octez_release_test_bucket);
      (Manual, job_dispatch_call_octez_release);
    ]
