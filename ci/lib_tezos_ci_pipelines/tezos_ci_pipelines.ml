(*****************************************************************************)
(*                                                                           *)
(* SPDX-License-Identifier: MIT                                              *)
(* SPDX-FileCopyrightText: 2026 Nomadic Labs <contact@nomadic-labs.com>      *)
(*                                                                           *)
(*****************************************************************************)

(* Definition of the global pipelines of this repository.

   Global pipelines are pipelines that are shared between components:
   components add jobs to them with [Cacio.register_jobs], and no single
   component owns them. They are declared here, and registered with CIAO by
   [Cacio.close].

   This library exists so that Cacio itself does not have to know about the
   pipelines of this particular repository. It cannot be merged into
   [ci/lib_tezos_ci_jobs], which would be the natural place for it, because
   [tezos_ci_jobs] depends on the component libraries (release_site_ci,
   grafazos_ci, teztale_ci, rollup_node_ci and sdk_bindings_ci) while those
   components need to add jobs to global pipelines, i.e. they need to depend
   on this library. This dependency of [tezos_ci_jobs] on components could be
   removed, in which case this library could be merged into it. *)

open Gitlab_ci
open Tezos_ci

(* The "custom extended test" pipelines test the codebase with some particular options.
   This allows testing behaviors that are not enabled by default on the node,
   and are thus not tested in Tezt jobs of [before_merging] pipelines in particular.

   Note: this method is simple to implement but is not ideal.
   It duplicates a lot of tests that do not actually contribute
   to testing the special options, and there is no reason why at least some tests
   could be run with special options in dedicated jobs in [before_merging] pipelines. *)

(* All jobs in scheduled pipelines have "interruptible: false"
   to prevent them from being canceled after a push to master.
   Instead of modifying the definition of each job, we override the value
   by passing [~interruptible_pipeline:false] to [new_global_pipeline]. *)

let before_merging =
  Cacio.new_global_pipeline
    "before_merging"
    (lazy Rules.(If.(merge_request && not merge_train)))
    ~with_job_trigger:true
    ~merge_request:true
    ~with_datadog_pipeline_trace:false
    ~description:
      "Lints code in merge requests, checks that it compiles and runs tests.\n\n\
       This pipeline is created on each push to a branch with an associated \
       open merge request, typically by the developer. It runs sanity checks, \
       linters and checks that code of the MR compiles and that the tests \
       pass. Must be manually started through the job 'trigger'."

let merge_train =
  Cacio.new_global_pipeline
    "merge_train"
    (lazy
      Rules.(
        If.(
          merge_request && merge_train
          && (on_tezos_namespace || not merge_request_targets_default_branch))))
    ~merge_request:true
    ~allow_manual_jobs:false
    ~auto_cancel:Types.{on_job_failure = true; on_new_commit = false}
    ~description:
      "A merge-train-specific version of 'before_merging'.\n\n\
       This pipeline contains the same set of jobs as 'before_merging' but \
       with auto-cancelling enabled on job failures. That is, if one job in \
       the pipeline fails, the full pipeline is cancelled. This ensures that \
       pipelines running in a merge train, that are bound to fail (due to some \
       failing job), does so as early as possible. This prevents unneccessary \
       delays in merging MRs further down the train.\n\n\
       The merge train pipeline is created by GitLab when a merge request is \
       added to the merge train (typically by marge-bot)."

(* Add jobs to both the [before_merging] and the [merge_train] pipelines.

   Manual jobs are only added to [before_merging]: [merge_train] must finish
   ASAP so as to not block other MRs, so it does not make sense to have to wait
   on a manual action there. Manual, allowed to fail jobs would not block the
   pipeline, but they are better reserved for other pipelines. *)
let register_merge_request_jobs jobs =
  Cacio.register_jobs before_merging jobs ;
  let non_manual_jobs =
    List.filter
      (fun (trigger, _) ->
        match trigger with
        | Cacio.Manual -> false
        | Cacio.Auto | Cacio.Immediate -> true)
      jobs
  in
  Cacio.register_jobs merge_train non_manual_jobs

let master_branch =
  Cacio.new_global_pipeline
    "master_branch"
    (lazy Rules.(If.(on_tezos_namespace && push && on_default_branch)))
    ~interruptible_publish:true
    ~description:
      "Publishes artifacts (Docker images, static binaries) from master on \
       each merge.\n\n\
       This pipeline builds static binaries, and the 'master' tag of the Octez \
       Docker distribution. This pipeline is created automatically by GitLab \
       on each push, typically resulting from the merge of a merge request, to \
       the 'master' branch on tezos/tezos."

let has_any_tag tags =
  match List.map Rules.has_tag_match tags with
  | [] ->
      (* We could return [Rules.never], but this looks like a programming mistake. *)
      invalid_arg "has_any_tag: empty list"
  | [tag] -> tag
  | head :: tail -> List.fold_left If.( || ) head tail

(* Holds for tags that are not release tags of a component that has
   its own release pipelines.
   Lazy: [Cacio.get_release_tag_rexes] only knows all release tags once every
   component has declared its release pipelines. *)
let has_non_component_release_tag =
  lazy
    (let component_release_tags = Cacio.get_release_tag_rexes () in
     If.(
       Predefined_vars.ci_commit_tag != null
       && not (has_any_tag component_release_tags)))

let release_description =
  "\n\n\
   For more information on Octez' release system, see: \
   https://octez.tezos.com/docs/releases/releases.html"

(* Release pipeline for Octez, and for the components that are released
   together with Octez.

   This pipeline does not depend on the kind of release (major, minor,
   release candidate, beta, packaging revision): jobs that publish are manual,
   and the release manager decides which ones to run. Jobs that publish are
   only included for protected tags, and jobs that publish publicly only for
   protected tags of tezos/tezos. For protected tags of other projects, they
   are replaced by jobs with a different name that publish somewhere that
   users do not see, so that one can test releases on forks.

   It also runs on a schedule on [master] ([TZ_SCHEDULE_KIND=TEST_RELEASE]),
   to check that release jobs still work between releases. There is no tag in
   such pipelines, so they include no job that publishes.

   The rule of this pipeline must not overlap with the rules of the release
   pipelines of other components, as GitLab would include the jobs of both. *)
let octez_release =
  Cacio.new_global_pipeline
    "octez_release"
    (lazy
      Rules.(
        If.(
          (push && Lazy.force has_non_component_release_tag)
          || schedule_test_release)))
    ~variables:[("DOCKER_FORCE_BUILD", "true")]
    ~description:
      ("Release pipeline for Octez.\n\n\
        This pipeline is created when a tag is pushed, unless it is the \
        release tag of a component that has its own release pipelines. It \
        builds Octez automatically, but the jobs that publish are manual: the \
        release manager decides what to publish. Jobs that publish are only \
        included for protected tags, and jobs that publish publicly only for \
        protected tags of tezos/tezos. For protected tags of other projects, \
        jobs with other names, such as names starting with gcp_registry: or \
        ending with -test-bucket, are included instead, which publish \
        somewhere that users do not see.\n\n\
        This pipeline also runs on a schedule (TZ_SCHEDULE_KIND=TEST_RELEASE), \
        to check that release jobs still work. Such pipelines have no tag, so \
        they publish nothing." ^ release_description)

(* Conditions for the jobs of [octez_release]. *)

let octez_version_tag =
  Cacio.Condition.variable_matches
    "CI_COMMIT_TAG"
    "octez-v\\d+\\.\\d+(?:-(?:rc\\d+|beta\\d+))?"

let octez_revision_tag =
  Cacio.Condition.variable_matches "CI_COMMIT_TAG" "octez-v\\d+\\.\\d+-\\d+"

let octez_version_or_revision_tag =
  Cacio.Condition.variable_matches
    "CI_COMMIT_TAG"
    "octez-v\\d+\\.\\d+(?:-(?:rc\\d+|beta\\d+|\\d+))?"

let protected_ref =
  Cacio.Condition.variable_matches "CI_COMMIT_REF_PROTECTED" "true"

(* The pipeline is a tag pipeline, not a scheduled pipeline. *)
let tag_pipeline = Cacio.Condition.variable_matches "CI_COMMIT_TAG" ".+"

let scheduled_test_release =
  Cacio.Condition.variable_matches "CI_PIPELINE_SOURCE" "schedule"

let publishes_in_project = Cacio.Condition.(tag_pipeline && protected_ref)

let publishes_publicly =
  Cacio.Condition.(
    variable_matches "CI_PROJECT_NAMESPACE" "tezos" && publishes_in_project)

let tests_publication =
  Cacio.Condition.(
    not_ (variable_matches "CI_PROJECT_NAMESPACE" "tezos")
    && publishes_in_project)

(* Scheduled pipelines should not be interruptible.
   We don't want to cancel them just because we created another one. *)
let new_global_scheduled_pipeline =
  Cacio.new_global_pipeline ~interruptible_pipeline:false

let schedule_extended_test =
  new_global_scheduled_pipeline
    "schedule_extended_test"
    (lazy Rules.schedule_extended_tests)
    ~description:
      "Scheduled, full version of 'before_merging', daily on 'master'.\n\n\
       This pipeline unconditionally executes all jobs in 'before_merging' \
       pipelines, daily on the 'master_branch'. Regular 'before_merging' \
       pipelines run only subset of all jobs depending on files modified by \
       the MR. This \"safety net\"-pipeline ensures that all jobs run at least \
       daily."

let debian_daily =
  new_global_scheduled_pipeline
    "debian.daily"
    (lazy Rules.debian_daily)
    ~description:
      "Daily pipeline containing all Debian jobs (build and extended tests)."

let homebrew_daily =
  new_global_scheduled_pipeline
    "homebrew.daily"
    (lazy Rules.homebrew_daily)
    ~description:
      "Daily pipeline containing all Homebrew jobs (build and extended tests)."

(* Rebuilds the base images on the [master-ci-images] branch.
   [DOCKER_FORCE_BUILD] disables the Docker layer cache, so the images are
   rebuilt fresh. This periodic refresh is necessary to avoid image deletion
   due to the registry retention policy.
   [CI_COMMIT_REF_SLUG] is overridden to [master] so the rebuilt images are
   tagged [master-<sha>] rather than [master-ci-images-<sha>].
   TODO (#8374): drop the [CI_COMMIT_REF_SLUG] override once base-image tags
   no longer embed the ref slug. *)
let base_images_refresh =
  new_global_scheduled_pipeline
    "base_images.refresh"
    (lazy Rules.base_images_refresh)
    ~variables:
      [("CI_COMMIT_REF_SLUG", "master"); ("DOCKER_FORCE_BUILD", "true")]
    ~description:
      "Refresh pipeline: rebuild the base images from scratch on the \
       [master-ci-images] branch (same jobs as [base_images.daily])."

let base_images_daily =
  new_global_scheduled_pipeline
    "base_images.daily"
    (lazy Rules.base_images_daily)
    ~description:
      "Daily pipeline containing all Base Images jobs (build and merge)."

let schedule_extended_rpc_test =
  new_global_scheduled_pipeline
    "schedule_extended_rpc_test"
    (lazy Rules.schedule_extended_rpc_tests)
    ~description:
      "Scheduled run of all tezt tests with external RPC servers, weekly on \
       'master'.\n\n\
       This scheduled pipeline exercices the full tezt tests suites, but with \
       Octez nodes configured to use external RPC servers."

let schedule_extended_validation_test =
  new_global_scheduled_pipeline
    "schedule_extended_validation_test"
    (lazy Rules.schedule_extended_validation_tests)
    ~description:
      "Scheduled run of all tezt tests with single-process validation, weekly \
       on 'master'.\n\n\
       This scheduled pipeline exercices the full tezt tests suites, but with \
       Octez nodes configured to use single-process validation."

let schedule_extended_baker_remote_mode_test =
  new_global_scheduled_pipeline
    "schedule_extended_baker_remote_mode_test"
    (lazy Rules.schedule_extended_baker_remote_mode_tests)
    ~description:
      "Scheduled run of all tezt tests with baker using remote node, weekly on \
       'master'.\n\n\
       This scheduled pipeline exercices the full tezt tests suites."

let schedule_extended_dal_use_baker =
  new_global_scheduled_pipeline
    "schedule_extended_dal_use_baker"
    (lazy Rules.schedule_extended_dal_use_baker)
    ~description:
      "Scheduled run of all tezt tests with dal using baker commands weekly on \
       'master'.\n\n\
       This scheduled pipeline exercices the full tezt tests suites."

let custom_extended_test_pipelines =
  [
    schedule_extended_rpc_test;
    schedule_extended_validation_test;
    schedule_extended_baker_remote_mode_test;
    schedule_extended_dal_use_baker;
  ]

(* Add jobs to all the "custom extended test" pipelines.
   They all contain exactly the same jobs. *)
let register_custom_extended_test_jobs jobs =
  List.iter
    (fun pipeline -> Cacio.register_jobs pipeline jobs)
    custom_extended_test_pipelines

let schedule_security_scans =
  new_global_scheduled_pipeline
    "schedule_security_scans"
    (lazy Rules.schedule_security_scans)
    ~description:
      "Scheduled pipeline for various security scans. Currently scanning for \
       vulnerabilities in Docker images"

let schedule_docker_master_snapshot =
  new_global_scheduled_pipeline
    "schedule_docker_master_snapshot"
    (lazy Rules.schedule_docker_master_snapshot)
    ~description:
      "Scheduled pipeline publishing a dated master Docker image to Docker \
       Hub.\n\n\
       This pipeline publishes the Octez Docker image tagged as \
       [master-YYYYMMDD] (where the date is computed at build time) to \
       DockerHub (https://hub.docker.com/r/tezos/tezos), then promotes it to \
       the rolling [weekly] tag."

let schedule_docker_build_pipeline =
  new_global_scheduled_pipeline
    "schedule_docker_build_pipeline"
    (lazy Rules.schedule_docker_build)
    ~variables:[("DOCKER_FORCE_BUILD", "true")]
    ~description:
      "Scheduled pipeline for forcing building fresh Docker image (skipping \
       any cache mechanism) for the current master branch of Octez. The newly \
       built images should contains the latest available Alpine packages"

let publish_test_release_page =
  Cacio.new_global_pipeline
    "publish_test_release_page"
    (lazy Rules.(If.(api_release_page && not_on_tezos_namespace)))
    ~description:"Pipeline that updates and publishes the test release page."

let publish_release_page =
  Cacio.new_global_pipeline
    "publish_release_page"
    (lazy Rules.(If.(api_release_page && on_tezos_namespace)))
    ~description:"Pipeline that updates and publishes the release page."
