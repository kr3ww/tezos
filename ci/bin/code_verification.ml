(*****************************************************************************)
(*                                                                           *)
(* SPDX-License-Identifier: MIT                                              *)
(* Copyright (c) 2024 Nomadic Labs. <contact@nomadic-labs.com>               *)
(*                                                                           *)
(*****************************************************************************)

(* This module defines the jobs of the [code_verification] pipeline.

   This pipeline comes in two variants:

   - The [before_merging] pipeline runs on merge requests. Jobs in
   this pipeline are conditional on the set of [~changes] in the merge
   request. The goal is to only run those jobs whose outcome is
   affected by the merge request.

   - The [schedule_extended_test] pipeline runs daily on the [master]
   branch. It contains a set of jobs that are too slow to run in merge
   request pipelines and a large subset of the [before_merging]
   pipeline in addition. This subset excludes jobs that are irrelevant
   in a non-merge request context, like the commit title check. Jobs
   in this pipeline should run [Always] -- unless they depend on
   artifacts of another job in which case they should run
   [On_success]. The goal of this pipeline is to catch any breaking
   changes that might've slipped through the [before_merging]
   pipeline.

   When adding new jobs to the [code_verification] pipeline, make sure
   that it appears in both variants as applicable, with the
   appropriate rules. *)

open Gitlab_ci
open Gitlab_ci.Types
open Gitlab_ci.Util
open Tezos_ci
open Common

(* Encodes the conditional [before_merging] pipeline and its
   unconditional variant [schedule_extended_test]. *)
type code_verification_pipeline = Before_merging | Schedule_extended_test

(** Manual trigger configuration for [make_rules] *)
type manual =
  | No  (** Do not add rule for manual trigger. *)
  | Yes  (** Add rule for manual trigger. *)
  | On_changes of Changeset.t  (** Add manual trigger on certain [changes:] *)

(* Encodes the conditional [before_merging] pipeline and its unconditional variant
   [schedule_extended_test]. *)
let jobs pipeline_type =
  (* [make_rules] makes rules for jobs that are:
     - automatic in scheduled pipelines;
     - conditional in [before_merging] pipelines.

     If a job has non-optional dependencies, then [dependent] must be
     set to [true] to ensure that we only run the job in case previous
     jobs succeeded (setting [when: on_success]).

     If [label] is set, add rule that selects the job in
     [Before_merging] pipelines for merge requests with the given
     label. Rules for manual triggers can be configured using
     [manual].

     If [label], [changes] and [manual] are omitted, then rules will
     enable the job [On_success] in the [before_merging] pipeline. This
     is safe, but prefer specifying a [changes] clause if possible.

     If [margebot_disable] is set to true (default false), this job is
     disabled when marge-bot triggers the [before_merging] pipeline. *)
  let make_rules ?label ?changes ?(manual = No) ?(dependent = false)
      ?(margebot_disable = false) () =
    match pipeline_type with
    | Schedule_extended_test ->
        (* The scheduled pipeline always runs all jobs unconditionally
           -- unless they are dependent on a previous, non-trigger job, in the
           pipeline. *)
        [job_rule ~when_:(if dependent then On_success else Always) ()]
    | Before_merging -> (
        (* MR labels can be used to force tests to run. *)
        (if margebot_disable then
         [job_rule ~if_:Rules.triggered_by_marge_bot ~when_:Never ()]
        else [])
        @ (match label with
          | Some label ->
              [job_rule ~if_:Rules.(has_mr_label label) ~when_:On_success ()]
          | None -> [])
        (* Modifying some files can force tests to run. *)
        @ (match changes with
          | None -> []
          | Some changes ->
              [
                job_rule ~changes:(Changeset.encode changes) ~when_:On_success ();
              ])
        (* For some tests, it can be relevant to have a manual trigger. *)
        @
        match manual with
        | No -> []
        | Yes -> [job_rule ~when_:Manual ()]
        | On_changes changes ->
            [job_rule ~when_:Manual ~changes:(Changeset.encode changes) ()])
  in
  (* Common GitLab CI caches *)
  (* Collect coverage trace producing jobs *)
  (* Stages *)
  let trigger_stage, make_dependencies =
    match pipeline_type with
    | Schedule_extended_test ->
        let make_dependencies ~before_merging:_ ~schedule_extended_test =
          schedule_extended_test ()
        in
        ([], make_dependencies)
    | Before_merging ->
        (* Define the [trigger] job

           §1: The purpose of this job is to launch the CI manually in certain cases.
           The objective is not to run computing when it is not
           necessary and the decision to do so belongs to the developer

           §2: We also perform some fast sanity checks. *)
        let job_trigger =
          job
            ~__POS__
            ~image:Images.alpine
            ~stage:Stages.trigger
            ~allow_failure:No
            ~rules:
              [
                job_rule
                  ~if_:(If.not Rules.assigned_to_marge_bot)
                  ~allow_failure:No
                  ~when_:Manual
                  ();
                job_rule ~when_:Always ();
              ]
            ~timeout:(Minutes 10)
            ~name:"trigger"
            [
              "echo 'Trigger pipeline!'";
              (* Check that the Alpine version of the trigger job's image
                 corresponds to the value in scripts/version.sh. *)
              "./scripts/ci/check_alpine_version.sh";
            ]
        in
        let make_dependencies ~before_merging ~schedule_extended_test:_ =
          before_merging job_trigger
        in
        ([job_trigger], make_dependencies)
  in
  (* Short-cut for jobs that has no dependencies except [job_trigger]
     on [Before_merging] pipelines. *)
  (* There are no such jobs in POC pipeline. *)
  let _dependencies_needs_trigger =
    make_dependencies
      ~before_merging:(fun job_trigger -> Dependent [Job job_trigger])
      ~schedule_extended_test:(fun () -> Staged [])
  in
  (* Builds the [Images.runtime_*] (opam repository) images. *)
  let job_docker_opam_repo = job_docker_opam_repo ~__POS__ () in
  let images = [job_docker_opam_repo] in
  let sanity =
    let job_sanity_ci : tezos_job =
      job
        ~__POS__
        ~name:"sanity_ci"
          (* To use any of the [Images.runtime_*] images, the job must depend on
             [job_docker_opam_repo]. *)
        ~image:Images.runtime_build_dependencies
        ~dependencies:(Dependent [Artifacts job_docker_opam_repo])
        ~stage:Stages.sanity
        ~before_script:(before_script ~take_ownership:true ~eval_opam:true [])
        [
          "make -C manifest check";
          "./scripts/lint.sh --check-gitlab-ci-yml";
          (* Check that the opam-repo images' Alpine version corresponds to
             the value in scripts/version.sh. *)
          "./scripts/ci/check_alpine_version.sh";
          (* Check that .gitlab-ci.yml is up to date. *)
          "make -C ci check";
        ]
    in
    let job_docker_hadolint =
      job
        ~rules:(make_rules ~changes:changeset_hadolint_docker_files ())
        ~__POS__
        ~name:
          (* TODO: I'm not sure it makes sense to have different names for the same job *)
          ("docker:hadolint-"
          ^
          match pipeline_type with
          | Before_merging -> "before_merging"
          | Schedule_extended_test -> "schedule_extended_test")
        ~image:Images.hadolint
        ~stage:Stages.sanity
        ["hadolint build.Dockerfile"; "hadolint Dockerfile"]
    in
    [job_sanity_ci; job_docker_hadolint]
  in
  (* The build_x86_64 jobs are split in two to keep the artifact size
     under the 1GB hard limit set by GitLab. *)
  (* [job_build_x86_64_release] builds the released executables. *)
  let job_build_x86_64_release =
    job_build_dynamic_binaries
      ~__POS__
      ~arch:Amd64
        (* I just happen to know that these jobs uses a run-time image so I add the dependency by hand *)
      ~dependencies:(Dependent [Artifacts job_docker_opam_repo])
      ~release:true
      ~rules:(make_rules ~changes:changeset_octez ())
      ()
  in
  (* 'oc.build_x86_64-exp-dev-extra' builds the developer and experimental
     executables, as well as the tezt test suite used by the subsequent
     'tezt' jobs and TPS evaluation tool. *)
  let job_build_x86_64_exp_dev_extra =
    job_build_dynamic_binaries
      ~__POS__
      ~arch:Amd64
      ~dependencies:(Dependent [Artifacts job_docker_opam_repo])
      ~release:false
      ~rules:(make_rules ~changes:changeset_octez ())
      ()
  in
  let build =
    let job_ocaml_check : tezos_job =
      job
        ~__POS__
        ~name:"ocaml-check"
        ~image:Images.runtime_build_dependencies
        ~stage:Stages.build
        ~dependencies:(Dependent [Artifacts job_docker_opam_repo])
        ~rules:(make_rules ~changes:changeset_ocaml_check_files ())
        ~before_script:
          (before_script
             ~take_ownership:true
             ~source_version:true
             ~eval_opam:true
             [])
        ["dune build @check"]
    in
    [job_build_x86_64_release; job_build_x86_64_exp_dev_extra; job_ocaml_check]
  in
  let manual =
    match pipeline_type with
    | Before_merging ->
        (* Note: manual jobs in stage [manual] (which is the final
           stage) in [Before_merging] pipelines should be [Dependent]
           by default, and in particular [Dependent []] if they have
           no need for artifacts from other jobs. Making these
           dependent on [job_trigger] is redundant since they are
           already manual, and what's more, puts the pipeline in a
           confusing "pending state" with a yellow "pause" icon on the
           [manual] stage. *)
        let job_docker_amd64_test_manual : Tezos_ci.tezos_job =
          job_docker_build
            ~__POS__
            ~arch:Amd64
              (* If we were to start producing the evm artifacts in
                 the manual Docker jobs on before_merging pipelines
                 (we currently dont -- they are only produced on
                 master_branch), then these jobs jobs must have the
                 [job_docker_opam_repo] images to work. Not because
                 they run in them, but because they use them as inputs
                 to produce other images. However, manual jobs with
                 dependencies are a bit annoying.

                 I here add a dependency on [job_docker_opam_repo] as
                 if we're producing EVM artifacts just to show how to
                 depend on an internally produced image that the job
                 doesn't run in.

                 One alternative is to do as done in the Docker jobs
                 of the master branch and produce the input image
                 (rust_toolchain) in this same job. *)
            ~dependencies:(Dependent [Artifacts job_docker_opam_repo])
            Test_manual
        in
        let job_docker_arm64_test_manual : Tezos_ci.tezos_job =
          job_docker_build ~__POS__ ~arch:Arm64 Test_manual
        in
        let job_build_dpkg_amd64_manual =
          job_build_bin_package
            ~__POS__
            ~name:"oc.build:dpkg:amd64"
            ~target:Dpkg
            ~arch:Tezos_ci.Amd64
            ~rules:[job_rule ~when_:Manual ()]
              (* This job uses an external image *)
            ~dependencies:(Dependent [])
            ~stage:Stages.manual
            ()
        in
        let job_build_rpm_amd64_manual =
          job_build_bin_package
            ~__POS__
            ~name:"oc.build:rpm:amd64"
            ~target:Rpm
            ~arch:Tezos_ci.Amd64
            ~rules:[job_rule ~when_:Manual ()]
              (* This job uses an external image *)
            ~dependencies:(Dependent [])
            ~stage:Stages.manual
            ()
        in
        [
          job_docker_amd64_test_manual;
          job_docker_arm64_test_manual;
          job_build_dpkg_amd64_manual;
          job_build_rpm_amd64_manual;
        ]
    (* No manual jobs on the scheduled pipeline *)
    | Schedule_extended_test -> []
  in
  trigger_stage @ images @ sanity @ build @ manual
