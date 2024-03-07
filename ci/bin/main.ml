(*****************************************************************************)
(*                                                                           *)
(* SPDX-License-Identifier: MIT                                              *)
(* Copyright (c) 2023 Nomadic Labs. <contact@nomadic-labs.com>               *)
(*                                                                           *)
(*****************************************************************************)

(* Main entrypoint of CI-in-OCaml.

   Here we register the set of pipelines, stages and images and
   generate the GitLab CI configuration file. *)

open Gitlab_ci
open Gitlab_ci.Types
open Gitlab_ci.Util
open Tezos_ci

let () = Tezos_ci.Cli.init ()

(* Sets up the [default:] top-level configuration element. *)
let default = default ~interruptible:true ()

(* Define [stages:]

   The "manual" stage exists to fix a UI problem that occurs when mixing
   manual and non-manual jobs. *)
module Stages = struct
  let trigger = Stage.register "trigger"

  let sanity = Stage.register "sanity"

  let build = Stage.register "build"

  let test = Stage.register "test"

  let test_coverage = Stage.register "test_coverage"

  let packaging = Stage.register "packaging"

  let doc = Stage.register "doc"

  let prepare_release = Stage.register "prepare_release"

  let publish_release_gitlab = Stage.register "publish_release_gitlab"

  let publish_release = Stage.register "publish_release"

  let publish_package_gitlab = Stage.register "publish_package_gitlab"

  let manual = Stage.register "manual"
end

(* Get the [build_deps_image_version] from the environment, which is
   typically set by sourcing [scripts/version.sh]. This is used to write
   [build_deps_image_version] in the top-level [variables:], used to
   specify the versions of the [build_deps] images. *)
let build_deps_image_version =
  match Sys.getenv_opt "opam_repository_tag" with
  | None ->
      failwith
        "Please set the environment variable [opam_repository_tag], by e.g. \
         sourcing [scripts/version.sh] before running."
  | Some v -> v

(* Get the [alpine_version] from the environment, which is typically
   set by sourcing [scripts/version.sh]. This is used to set the tag
   of the image {!Images.alpine}. *)
let alpine_version =
  match Sys.getenv_opt "alpine_version" with
  | None ->
      failwith
        "Please set the environment variable [alpine_version], by e.g. \
         sourcing [scripts/version.sh] before running."
  | Some v -> v

(* Top-level [variables:] *)
let variables : variables =
  [
    (* /!\ CI_REGISTRY is overriden to use a private Docker registry mirror in AWS ECR
       in GitLab namespaces `nomadic-labs` and `tezos`
       /!\ This value MUST be the same as `opam_repository_tag` in `scripts/version.sh` *)
    ("build_deps_image_version", build_deps_image_version);
    ("build_deps_image_name", "${CI_REGISTRY}/tezos/opam-repository");
    ( "rust_toolchain_image_name",
      "${GCP_REGISTRY}/${CI_PROJECT_PATH}/rust-toolchain" );
    ( "client_libs_dependencies_image_name",
      "${GCP_REGISTRY}/${CI_PROJECT_PATH}/client-libs-dependencies" );
    ("GIT_STRATEGY", "fetch");
    ("GIT_DEPTH", "1");
    ("GET_SOURCES_ATTEMPTS", "2");
    ("ARTIFACT_DOWNLOAD_ATTEMPTS", "2");
    (* Sets the number of tries before failing opam downloads. *)
    ("OPAMRETRIES", "5");
    (* An addition to working around a bug in gitlab-runner's default
       unzipping implementation
       (https://gitlab.com/gitlab-org/gitlab-runner/-/issues/27496),
       this setting cuts cache creation time. *)
    ("FF_USE_FASTZIP", "true");
    (* If RUNTEZTALIAS is true, then Tezt tests are included in the
       @runtest alias. We set it to false to deactivate these tests in
       the unit test jobs, as they already run in the Tezt jobs. It is
       set to true in the opam jobs where we want to run the tests
       --with-test. *)
    ("RUNTEZTALIAS", "false");
    (* TODO: https://gitlab.com/tezos/tezos/-/issues/6764
       "false" is the GitLab default but we've overridden it in the runner settings.
       This should be fixed at the runner level but we reset it to the
       default here in the meantime. *)
    ("FF_KUBERNETES_HONOR_ENTRYPOINT", "false");
  ]

(* Register images.

   The set of registered images are written to
   [.gitlab/ci/jobs/shared/images.yml] for interoperability with
   hand-written .yml files.

   For documentation on the [runtime_X_dependencies] and the
   [rust_toolchain] images, refer to
   {{:https://gitlab.com/tezos/opam-repository/}
   tezos/opam-repository}. *)
module Images = struct
  let runtime_e2etest_dependencies =
    Image.register
      ~name:"runtime_e2etest_dependencies"
      ~image_path:
        "${build_deps_image_name}:runtime-e2etest-dependencies--${build_deps_image_version}"

  let runtime_build_test_dependencies =
    Image.register
      ~name:"runtime_build_test_dependencies"
      ~image_path:
        "${build_deps_image_name}:runtime-build-test-dependencies--${build_deps_image_version}"

  let runtime_build_dependencies =
    Image.register
      ~name:"runtime_build_dependencies"
      ~image_path:
        "${build_deps_image_name}:runtime-build-dependencies--${build_deps_image_version}"

  let runtime_prebuild_dependencies =
    Image.register
      ~name:"runtime_prebuild_dependencies"
      ~image_path:
        "${build_deps_image_name}:runtime-prebuild-dependencies--${build_deps_image_version}"

  let client_libs_dependencies =
    Image.register
      ~name:"client_libs_dependencies"
      ~image_path:
        "${client_libs_dependencies_image_name}:${client_libs_dependencies_image_tag}"

  let rust_toolchain =
    (* Warning: we are relying on ill-specified behavior from GitLab that allows
       the expansion of dotenv variables (here: $rust_toolchain_image_tag) in
       the image field.
       See: https://gitlab.com/gitlab-org/gitlab-runner/-/issues/37361. *)
    Image.register
      ~name:"rust_toolchain"
      ~image_path:"${rust_toolchain_image_name}:${rust_toolchain_image_tag}"

  (* Match GitLab executors version and directly use the Docker socket
     The Docker daemon is already configured, experimental features are enabled
     The following environment variables are already set:
     - [BUILDKIT_PROGRESS]
     - [DOCKER_DRIVER]
     - [DOCKER_VERSION]
     For more info, see {{:https://docs.gitlab.com/ee/ci/docker/using_docker_build.html#use-docker-socket-binding}} here.

     This image is defined in {{:https://gitlab.com/tezos/docker-images/ci-docker}tezos/docker-images/ci-docker}. *)
  let docker =
    Image.register
      ~name:"docker"
      ~image_path:"${CI_REGISTRY}/tezos/docker-images/ci-docker:v1.9.0"

  (* The Alpine version should be kept up to date with the version
     used for the [build_deps_image_name] images and specified in the
     variable [alpine_version] in [scripts/version.sh]. This is
     checked by the jobs [trigger] and [sanity_ci]. *)
  let alpine =
    Image.register ~name:"alpine" ~image_path:("alpine:" ^ alpine_version)

  let debian_bookworm =
    Image.register ~name:"debian_bookworm" ~image_path:"debian:bookworm"

  let debian_bullseye =
    Image.register ~name:"debian_bullseye" ~image_path:"debian:bullseye"

  let ubuntu_focal =
    Image.register
      ~name:"ubuntu_focal"
      ~image_path:"public.ecr.aws/lts/ubuntu:20.04_stable"

  let ubuntu_jammy =
    Image.register
      ~name:"ubuntu_jammy"
      ~image_path:"public.ecr.aws/lts/ubuntu:22.04_stable"

  let fedora_37 = Image.register ~name:"fedora_37" ~image_path:"fedora:37"

  let fedora_39 = Image.register ~name:"fedora_39" ~image_path:"fedora:39"

  let ci_release =
    Image.register
      ~name:"ci_release"
      ~image_path:"${CI_REGISTRY}/tezos/docker-images/ci-release:v1.1.0"

  let opam_ubuntu_focal =
    Image.register
      ~name:"opam_ubuntu_focal"
      ~image_path:"ocaml/opam:ubuntu-20.04"

  let opam_ubuntu_mantic =
    Image.register
      ~name:"opam_ubuntu_mantic"
      ~image_path:"ocaml/opam:ubuntu-23.10"

  let opam_debian_bullseye =
    Image.register
      ~name:"opam_debian_bullseye"
      ~image_path:"ocaml/opam:debian-11"

  let hadolint =
    Image.register ~name:"hadolint" ~image_path:"hadolint/hadolint:2.9.3-debian"

  (* We specify the semgrep image by hash to avoid flakiness. Indeed, if we took the
     latest release, then an update in the parser or analyser could result in new
     errors being found even if the code doesn't change. This would place the
     burden for fixing the code on the wrong dev (the devs who happen to open an
     MR coinciding with the semgrep update rather than the dev who wrote the
     infringing code in the first place).
     Update the hash in scripts/semgrep/README.md too when updating it here
     Last update: 2022-01-03 *)
  let semgrep_agent =
    Image.register
      ~name:"semgrep_agent"
      ~image_path:"returntocorp/semgrep-agent:sha-c6cd7cf"
end

let before_script ?(take_ownership = false) ?(source_version = false)
    ?(eval_opam = false) ?(init_python_venv = false) ?(install_js_deps = false)
    before_script =
  let toggle t x = if t then [x] else [] in
  (* FIXME: https://gitlab.com/tezos/tezos/-/issues/2865 *)
  toggle take_ownership "./scripts/ci/take_ownership.sh"
  @ toggle source_version ". ./scripts/version.sh"
    (* TODO: this must run in the before_script of all jobs that use the opam environment.
       how to enforce? *)
  @ toggle eval_opam "eval $(opam env)"
  (* Load the environment poetry previously created in the docker image.
     Give access to the Python dependencies/executables *)
  @ toggle init_python_venv ". $HOME/.venv/bin/activate"
  @ toggle install_js_deps ". ./scripts/install_build_deps.js.sh"
  @ before_script

(** Add variable for bisect_ppx instrumentation.

    This template should be extended by jobs that build OCaml targets
    that should be instrumented for coverage output. This set of job
    includes build jobs (like [oc.build_x86_64_*]). It also includes
    OCaml unit test jobs like [oc.unit:*-x86_64] as they build the test
    runners before their execution. *)
let enable_coverage_instrumentation : tezos_job -> tezos_job =
  Tezos_ci.append_variables
    [("COVERAGE_OPTIONS", "--instrument-with bisect_ppx")]

(** Add variable specifying coverage trace storage.

    This function should be applied to jobs that either produce (like
    test jobs) or consume (like the [unified_coverage] job) coverage
    traces. In addition to specifying the location of traces, setting
    this variable also _enables_ coverage trace output for
    instrumented binaries. *)
let enable_coverage_location : tezos_job -> tezos_job =
  Tezos_ci.append_variables
    [("BISECT_FILE", "$CI_PROJECT_DIR/_coverage_output/")]

(** Add variable enabling sccache.

    This function should be applied to jobs that build rust files and
    which has a configured sccache Gitlab CI cache. *)
let enable_sccache ?(sccache_dir = "$CI_PROJECT_DIR/_sccache") :
    tezos_job -> tezos_job =
  Tezos_ci.append_variables
    [("SCCACHE_DIR", sccache_dir); ("RUSTC_WRAPPER", "sccache")]

(* TODO: this will not work very well -- for instance if we had
   several different pipeline types that both produce and report
   coverage information, but for which the set of test jobs differs. *)
let jobs_with_coverage_output : tezos_job list ref = ref []

(** Add variables for bisect_ppx output and store the traces as an
    artifact.

    This function should be applied to test jobs that produce coverage. *)
let enable_coverage_output_artifact ?(expire_in = Days 1) :
    tezos_job -> tezos_job =
 fun job ->
  jobs_with_coverage_output := job :: !jobs_with_coverage_output ;
  job |> enable_coverage_location
  |> Tezos_ci.add_artifacts
       ~expire_in
       ~name:"coverage-files-$CI_JOB_ID"
       ~when_:On_success
       ["$BISECT_FILE"]

let changeset_octez =
  [
    "src/**/*";
    "etherlink/**/*";
    "tezt/**/*";
    ".gitlab/**/*";
    ".gitlab-ci.yml";
    "michelson_test_scripts/**/*";
    "tzt_reference_test_suite/**/*";
  ]

let changeset_octez_or_kernels =
  ["images/**/*"; "scripts/ci/**/*"; "kernels.mk"; "etherlink.mk"]
  @ changeset_octez

let changeset_octez_docs =
  [
    "scripts/**/*/";
    "script-inputs/**/*/";
    "src/**/*";
    "tezt/**/*";
    "vendors/**/*";
    "dune";
    "dune-project";
    "dune-workspace";
    "docs/**/*";
    ".gitlab/**/*";
    ".gitlab-ci.yml";
  ]

let changeset_kaitai_e2e_files =
  [
    "images/**/*";
    "src/**/*";
    "contrib/*kaitai*/**/*";
    ".gitlab/**/*";
    ".gitlab-ci.yml";
  ]

(* Dummy job.

   This fixes the "configuration must contain at least one
   visible job" error in GitLab when using includes.

   For more info, see: https://gitlab.com/gitlab-org/gitlab/-/issues/341693 *)
let job_dummy : job =
  Util.job
    ~rules:
      [job_rule ~if_:If.(var "foo" == str "bar" && var "foo" != str "bar") ()]
    ~name:"dummy_job"
    ~script:[{|echo "This job will never execute"|}]
    ()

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
      (* Check that [.gitlab-ci.yml]'s [build_deps_image_version] and
         [scripts/version.sh]'s [opam_repository_tag] are the same. *)
      "./scripts/ci/check_opam_repository_tag.sh";
      (* Check that the Alpine version of the trigger job's image
         corresponds to the value in scripts/version.sh. *)
      "./scripts/ci/check_alpine_version.sh";
    ]
  |> job_external

(** Helper to create jobs that uses the docker deamon.

    It:
    - Sets the appropriate image.
    - Activates the Docker daemon as a service.
    - It sets up authentification with docker registries *)
let job_docker_authenticated ?(skip_docker_initialization = false) ?artifacts
    ?variables ?rules ?dependencies ?arch ?when_ ?allow_failure ~__POS__ ~stage
    ~name script : Tezos_ci.tezos_job =
  let docker_version = "24.0.6" in
  job
    ?rules
    ?dependencies
    ?artifacts
    ?arch
    ?when_
    ?allow_failure
    ~__POS__
    ~image:Images.docker
    ~variables:
      ([("DOCKER_VERSION", docker_version)] @ Option.value ~default:[] variables)
    ~before_script:
      (if not skip_docker_initialization then
       ["./scripts/ci/docker_initialize.sh"]
      else [])
    ~services:[{name = "docker:${DOCKER_VERSION}-dind"}]
    ~stage
    ~name
    script

let job_docker_promote_to_latest ~ci_docker_hub : tezos_job =
  job_docker_authenticated
    ~__POS__
    ~stage:Stages.publish_release
    ~name:"docker:promote_to_latest"
    ~variables:[("CI_DOCKER_HUB", Bool.to_string ci_docker_hub)]
    ["./scripts/ci/docker_promote_to_latest.sh"]

(* This version of the job builds both released and experimental executables.
   It is used in the following pipelines:
   - Before merging: check whether static executables still compile,
     i.e. that we do pass the -static flag and that when we do it does compile
   - Master branch: executables (including experimental ones) are used in some test networks
   Variants:
   - an arm64 variant exist, but is only used in the master branch pipeline
     (no need to test that we pass the -static flag twice)
   - released variants exist, that are used in release tag pipelines
     (they do not build experimental executables) *)
let job_build_static_binaries ~__POS__ ~arch ?(release = false)
    ?(needs_trigger = false) ?rules () : Tezos_ci.tezos_job =
  let arch_string =
    match arch with Tezos_ci.Amd64 -> "x86_64" | Arm64 -> "arm64"
  in
  let name = "oc.build:static-" ^ arch_string ^ "-linux-binaries" in
  let artifacts =
    (* Extend the lifespan to prevent failure for external tools using artifacts. *)
    let expire_in = if release then Some (Days 90) else None in
    artifacts ?expire_in ["octez-binaries/$ARCH/*"]
  in
  let executable_files =
    "script-inputs/released-executables"
    ^ if not release then " script-inputs/experimental-executables" else ""
  in
  let dependencies =
    (* Even though not many tests depend on static executables, some
       of those that do are limiting factors in the total duration of
       pipelines. So when requested through [needs_trigger] we start
       this job as early as possible, without waiting for
       sanity_ci. *)
    if needs_trigger then Dependent [Optional job_trigger] else Staged []
  in
  job
    ?rules
    ~__POS__
    ~stage:Stages.build
    ~arch
    ~name
    ~image:Images.runtime_build_dependencies
    ~before_script:(before_script ~take_ownership:true ~eval_opam:true [])
    ~variables:[("ARCH", arch_string); ("EXECUTABLE_FILES", executable_files)]
    ~dependencies
    ~artifacts
    ["./scripts/ci/build_static_binaries.sh"]

let rules_static_build_other = [job_rule ~changes:changeset_octez ()]

let _job_static_arm64_experimental =
  job_build_static_binaries
    ~__POS__
    ~arch:Arm64
    ~rules:rules_static_build_other
    ()
  |> job_external ~filename_suffix:"experimental"

let job_static_x86_64_experimental =
  job_build_static_binaries
    ~__POS__
    ~arch:Amd64
    ~needs_trigger:true
    ~rules:rules_static_build_other
    ()
  |> job_external ~filename_suffix:"experimental"

let job_docker_rust_toolchain ?rules ?dependencies ~__POS__ () =
  job_docker_authenticated
    ?rules
    ?dependencies
    ~__POS__
    ~skip_docker_initialization:true
    ~stage:Stages.build
    ~name:"oc.docker:rust-toolchain"
    ~variables:[("CI_DOCKER_HUB", "false")]
    ~artifacts:
      (artifacts
         ~reports:(reports ~dotenv:"rust_toolchain_image_tag.env" ())
         [])
    ["./scripts/ci/docker_rust_toolchain_build.sh"]

let job_docker_rust_toolchain_before_merging =
  job_docker_rust_toolchain
    ~__POS__
    ~dependencies:(Dependent [Optional job_trigger])
    ~rules:
      [
        job_rule ~changes:changeset_octez_or_kernels ~when_:On_success ();
        job_rule ~when_:Manual ();
      ]
    ()
  |> job_external ~filename_suffix:"before_merging"

let job_docker_rust_toolchain_other =
  job_docker_rust_toolchain ~__POS__ () |> job_external ~filename_suffix:"other"

let job_docker_client_libs_dependencies ?rules ?dependencies ~__POS__ () =
  job_docker_authenticated
    ?rules
    ?dependencies
    ~__POS__
    ~skip_docker_initialization:true
    ~stage:Stages.build
    ~name:"oc.docker:client-libs-dependencies"
    ~variables:[("CI_DOCKER_HUB", "false")]
    ~artifacts:
      (artifacts
         ~reports:(reports ~dotenv:"client_libs_dependencies_image_tag.env" ())
         [])
    ["./scripts/ci/docker_client_libs_dependencies_build.sh"]

let job_docker_client_libs_dependencies_before_merging =
  job_docker_client_libs_dependencies
    ~__POS__
    ~rules:[job_rule ~changes:changeset_kaitai_e2e_files ~when_:On_success ()]
    ()
  |> job_external ~filename_suffix:"before_merging"

let job_docker_client_libs_dependencies_other =
  job_docker_client_libs_dependencies ~__POS__ ()
  |> job_external ~filename_suffix:"other"

(** Type of Docker build jobs.

    The semantics of the type is summed up in this table:

    |                       | Release    | Experimental | Test   | Test_manual |
    |-----------------------+------------+--------------+--------+-------------|
    | Image registry        | Docker hub | Docker hub   | GitLab | GitLab      |
    | Experimental binaries | no         | yes          | yes    | yes         |
    | EVM Kernels           | no         | On amd64     | no     | On amd64    |
    | Manual job            | no         | no           | no     | yes         |

    - [Release] Docker builds include only released executables whereas other
      types also includes experimental ones.
    - [Test_manual] and [Experimental] Docker builds include the EVM kernels in
      amd64 builds.
    - [Release] and [Experimental] Docker builds are pushed to Docker hub,
      whereas other types are pushed to the GitLab registry.
    - [Test_manual] Docker builds are triggered manually, put in the stage
      [manual] and their failure is allowed. The other types are in the build
      stage, run [on_success] and are not allowed to fail. *)
type docker_build_type = Experimental | Release | Test | Test_manual

(** Creates a Docker build job of the given [arch] and [docker_build_type].

    If [external_] is set to true (default [false]), then the job is
    also written to an external file. *)
let job_docker_build ?rules ?dependencies ~__POS__ ~arch ?(external_ = false)
    docker_build_type : Tezos_ci.tezos_job =
  let arch_string =
    match arch with Tezos_ci.Amd64 -> "amd64" | Arm64 -> "arm64"
  in
  let variables =
    [
      ( "DOCKER_BUILD_TARGET",
        match (arch, docker_build_type) with
        | Amd64, (Test_manual | Experimental) -> "with-evm-artifacts"
        | _ -> "without-evm-artifacts" );
      ("IMAGE_ARCH_PREFIX", arch_string ^ "_");
      ( "CI_DOCKER_HUB",
        Bool.to_string
          (match docker_build_type with
          | Release | Experimental -> true
          | Test | Test_manual -> false) );
      ( "EXECUTABLE_FILES",
        match docker_build_type with
        | Release -> "script-inputs/released-executables"
        | Test | Test_manual | Experimental ->
            "script-inputs/released-executables \
             script-inputs/experimental-executables" );
    ]
  in
  let stage, when_, (allow_failure : allow_failure_job option) =
    match docker_build_type with
    | Test_manual -> (Stages.manual, Some Manual, Some Yes)
    | _ -> (Stages.build, None, None)
  in
  let name = "oc.docker:" ^ arch_string in
  let filename_suffix =
    match docker_build_type with
    | Release -> "release"
    | Experimental -> "experimental"
    | Test -> "test"
    | Test_manual -> "test_manual"
  in
  let job =
    job_docker_authenticated
      ?when_
      ?allow_failure
      ?rules
      ?dependencies
      ~__POS__
      ~stage
      ~arch
      ~name
      ~variables
      ["./scripts/ci/docker_release.sh"]
  in
  if external_ then job_external ~directory:"build" ~filename_suffix job
  else job

let changeset_octez_docker_changes_or_master =
  [
    "scripts/**/*";
    "script-inputs/**/*";
    "src/**/*";
    "tezt/**/*";
    "vendors/**/*";
    "dune";
    "dune-project";
    "dune-workspace";
    "opam";
    "Makefile";
    "kernels.mk";
    "build.Dockerfile";
    "Dockerfile";
    ".gitlab/**/*";
    ".gitlab-ci.yml";
  ]

let rules_octez_docker_changes_or_master =
  [
    job_rule ~if_:Rules.on_master ~when_:Always ();
    job_rule ~changes:changeset_octez_docker_changes_or_master ();
  ]

let _job_docker_amd64_test_manual : Tezos_ci.tezos_job =
  job_docker_build
    ~__POS__
    ~external_:true (* TODO: see above *)
    ~dependencies:
      (Dependent [Artifacts job_docker_rust_toolchain_before_merging])
    ~arch:Amd64
    Test_manual

let _job_docker_arm64_test_manual : Tezos_ci.tezos_job =
  job_docker_build
    ~__POS__
    ~external_:true (* TODO: see above *)
    ~dependencies:
      (Dependent [Artifacts job_docker_rust_toolchain_before_merging])
    ~arch:Arm64
    Test_manual

(* Note: here we rely on [$IMAGE_ARCH_PREFIX] to be empty.
   Otherwise, [$DOCKER_IMAGE_TAG] would contain [$IMAGE_ARCH_PREFIX] too.
   [$IMAGE_ARCH_PREFIX] is only used when building Docker images,
   here we handle all architectures so there is no such variable. *)
let job_docker_merge_manifests ~__POS__ ~ci_docker_hub ~job_docker_amd64
    ~job_docker_arm64 : Tezos_ci.tezos_job =
  job_docker_authenticated
    ~__POS__
    ~stage:Stages.prepare_release
    ~name:"docker:merge_manifests"
      (* This job merges the images produced in the jobs
         [docker:{amd64,arm64}] into a single multi-architecture image, and
         so must be run after these jobs. *)
    ~dependencies:(Dependent [Job job_docker_amd64; Job job_docker_arm64])
    ~variables:[("CI_DOCKER_HUB", Bool.to_string ci_docker_hub)]
    ["./scripts/ci/docker_merge_manifests.sh"]

type bin_package_target = Dpkg | Rpm

let job_build_bin_package ?rules ~__POS__ ~name ?(stage = Stages.build) ~arch
    ~target () : Tezos_ci.tezos_job =
  let arch_string =
    match arch with Tezos_ci.Amd64 -> "amd64" | Arm64 -> "arm64"
  in
  let target_string = match target with Dpkg -> "dpkg" | Rpm -> "rpm" in
  let image =
    match target with Dpkg -> Images.debian_bookworm | Rpm -> Images.fedora_39
  in
  let artifacts =
    let artifact_path =
      "octez-*." ^ match target with Dpkg -> "deb" | Rpm -> "rpm"
    in
    artifacts
      ~expire_in:(Days 1)
      ~when_:On_success
      ~name:"${TARGET}-$ARCH-$CI_COMMIT_REF_SLUG"
      [artifact_path]
  in
  let before_script =
    ". ./scripts/version.sh"
    ::
    (match target with
    | Dpkg ->
        [
          "apt update";
          "apt-get install -y rsync git m4 build-essential patch unzip wget \
           opam jq bc autoconf cmake libev-dev libffi-dev libgmp-dev \
           libhidapi-dev pkg-config zlib1g-dev libprotobuf-dev \
           protobuf-compiler libsqlite3-dev jq";
        ]
    | Rpm ->
        [
          "dnf update -y";
          "dnf install -y libev-devel gmp-devel hidapi-devel libffi-devel \
           zlib-devel libpq-devel m4 perl git pkg-config rpmdevtools \
           python3-devel python3-setuptools wget opam rsync which cargo \
           autoconf mock systemd systemd-rpm-macros cmake python3-wheel \
           python3-tox-current-env gcc-c++ protobuf-compiler protobuf-devel \
           sqlite-devel jq";
        ])
  in
  job
    ?rules
    ~__POS__
    ~name
    ~arch
    ~image
    ~stage
    ~dependencies:(Dependent [])
    ~variables:
      [
        ("TARGET", target_string);
        ("OCTEZ_PKGMAINTAINER", "nomadic-labs");
        ("BLST_PORTABLE", "yes");
        ("ARCH", arch_string);
      ]
    ~artifacts
    ~before_script
    [
      "wget https://sh.rustup.rs/rustup-init.sh";
      "chmod +x rustup-init.sh";
      "./rustup-init.sh --profile minimal --default-toolchain  \
       $recommended_rust_version -y";
      ". $HOME/.cargo/env";
      "export OPAMYES=\"true\"";
      "opam init --bare --disable-sandboxing";
      "make build-deps";
      "eval $(opam env)";
      "make $TARGET";
    ]

let job_build_dpkg_amd64 =
  job_build_bin_package
    ~__POS__
    ~name:"oc.build:dpkg:amd64"
    ~target:Dpkg
    ~arch:Tezos_ci.Amd64
    ()
  |> job_external

let job_build_rpm_amd64 =
  job_build_bin_package
    ~__POS__
    ~name:"oc.build:rpm:amd64"
    ~target:Rpm
    ~arch:Tezos_ci.Amd64
    ()
  |> job_external

let _job_build_dpkg_amd64_manual =
  job_build_bin_package
    ~__POS__
    ~name:"oc.build:dpkg:amd64"
    ~target:Dpkg
    ~arch:Tezos_ci.Amd64
    ~rules:[job_rule ~when_:Manual ()]
    ~stage:Stages.manual
    ()
  |> job_external ~directory:"build" ~filename_suffix:"manual"

let _job_build_rpm_amd64_manual =
  job_build_bin_package
    ~__POS__
    ~rules:[job_rule ~when_:Manual ()]
    ~name:"oc.build:rpm:amd64"
    ~target:Rpm
    ~arch:Tezos_ci.Amd64
    ~stage:Stages.manual
    ()
  |> job_external ~directory:"build" ~filename_suffix:"manual"

(** Type of release tag pipelines.

    The semantics of the type is summed up in this table:

   |                       | Release_tag | Beta_release_tag | Non_release_tag |
   |-----------------------+-------------+------------------+-----------------|
   | GitLab release type   | Release     | Release          | Create          |
   | Experimental binaries | No          | No               | No              |
   | Docker build type     | Release     | Release          | Release         |
   | Publishes to opam     | Yes         | No               | No              |

    - All release tag pipelines types publish [Release] type Docker builds.
    - No release tag pipelines include experimental binaries.
    - [Release_tag] and [Beta_release_tag] pipelines creates GitLab
    and publishes releases. [Non_release_tag] pipelines creates the
    GitLab release but do not publish them.
    - Only [Release_tag] pipelines publish to opam. *)
type release_tag_pipeline_type =
  | Release_tag
  | Beta_release_tag
  | Non_release_tag

(** Create a release tag pipeline of type {!release_tag_pipeline_type}.

    If [test] is true (default is [false]), then the Docker images are
    built of the [Test] type and are published to the GitLab registry
    instead of Docker hub. *)
let release_tag_pipeline ?(test = false) release_tag_pipeline_type =
  let job_docker_rust_toolchain = job_docker_rust_toolchain ~__POS__ () in
  let job_docker_amd64 =
    job_docker_build
      ~__POS__
      ~dependencies:(Dependent [Artifacts job_docker_rust_toolchain])
      ~arch:Amd64
      (if test then Test else Release)
  in
  let job_docker_arm64 =
    job_docker_build
      ~__POS__
      ~dependencies:(Dependent [Artifacts job_docker_rust_toolchain])
      ~arch:Arm64
      (if test then Test else Release)
  in
  let job_docker_merge =
    job_docker_merge_manifests
      ~__POS__
      ~ci_docker_hub:(not test)
      ~job_docker_amd64
      ~job_docker_arm64
  in
  let job_static_arm64_release =
    job_build_static_binaries ~__POS__ ~arch:Arm64 ~release:true ()
  in
  let job_static_x86_64_release =
    job_build_static_binaries
      ~__POS__
      ~arch:Amd64
      ~release:true
      ~needs_trigger:true
      ()
  in
  let job_gitlab_release ~dependencies : Tezos_ci.tezos_job =
    job
      ~__POS__
      ~image:Images.ci_release
      ~stage:Stages.publish_release_gitlab
      ~interruptible:false
      ~dependencies
      ~name:"gitlab:release"
      [
        "./scripts/ci/restrict_export_to_octez_source.sh";
        "./scripts/ci/gitlab-release.sh";
      ]
  in
  let job_gitlab_publish ~dependencies : Tezos_ci.tezos_job =
    job
      ~__POS__
      ~image:Images.ci_release
      ~stage:Stages.publish_package_gitlab
      ~interruptible:false
      ~dependencies
      ~name:"gitlab:publish"
      ["${CI_PROJECT_DIR}/scripts/ci/create_gitlab_package.sh"]
  in
  let job_gitlab_release_or_publish =
    let dependencies =
      Dependent
        [
          Artifacts job_static_x86_64_release;
          Artifacts job_static_arm64_release;
          Artifacts job_build_dpkg_amd64;
          Artifacts job_build_rpm_amd64;
        ]
    in
    match release_tag_pipeline_type with
    | Non_release_tag -> job_gitlab_publish ~dependencies
    | _ -> job_gitlab_release ~dependencies
  in
  let job_opam_release : Tezos_ci.tezos_job =
    job
      ~__POS__
      ~image:Images.runtime_build_test_dependencies
      ~stage:Stages.publish_release
      ~interruptible:false
      ~name:"opam:release"
      ["./scripts/ci/opam-release.sh"]
  in
  [
    job_docker_rust_toolchain;
    job_static_x86_64_release;
    job_static_arm64_release;
    job_docker_amd64;
    job_docker_arm64;
    job_build_dpkg_amd64;
    job_build_rpm_amd64;
    job_docker_merge;
    job_gitlab_release_or_publish;
  ]
  @
  match (test, release_tag_pipeline_type) with
  | false, Release_tag -> [job_opam_release]
  | _ -> []

let arm64_build_extra =
  [
    "src/bin_tps_evaluation/main_tps_evaluation.exe";
    "src/bin_octogram/octogram_main.exe tezt/tests/main.exe";
  ]

let amd64_build_extra =
  [
    "src/bin_tps_evaluation/main_tps_evaluation.exe";
    "src/bin_octogram/octogram_main.exe";
    "tezt/tests/main.exe";
    "contrib/octez_injector_server/octez_injector_server.exe";
  ]

let job_build_dynamic_binaries ?rules ~__POS__ ~arch ?(release = false)
    ?(needs_trigger = false) () =
  let arch_string = match arch with Amd64 -> "x86_64" | Arm64 -> "arm64" in
  let name =
    sf
      "oc.build_%s-%s"
      arch_string
      (if release then "released" else "exp-dev-extra")
  in
  let executable_files =
    if release then "script-inputs/released-executables"
    else "script-inputs/experimental-executables script-inputs/dev-executables"
  in
  let build_extra =
    match (release, arch) with
    | true, _ -> None
    | false, Amd64 -> Some amd64_build_extra
    | false, Arm64 -> Some arm64_build_extra
  in
  let variables =
    [("ARCH", arch_string); ("EXECUTABLE_FILES", executable_files)]
    @
    match build_extra with
    | Some build_extra -> [("BUILD_EXTRA", String.concat " " build_extra)]
    | None -> []
  in
  let artifacts =
    artifacts
      ~name:"build-$ARCH-$CI_COMMIT_REF_SLUG"
      ~when_:On_success
      ~expire_in:(Days 1)
      (* TODO: [paths] can be refined based on [release] *)
      [
        "octez-*";
        "src/proto_*/parameters/*.json";
        "_build/default/src/lib_protocol_compiler/bin/main_native.exe";
        "_build/default/tezt/tests/main.exe";
        "_build/default/contrib/octez_injector_server/octez_injector_server.exe";
      ]
  in
  let dependencies =
    (* Even though not many tests depend on static executables, some
       of those that do are limiting factors in the total duration of
       pipelines. So when requested through [needs_trigger] we start
       this job as early as possible, without waiting for
       sanity_ci. *)
    if needs_trigger then Dependent [Optional job_trigger] else Staged []
  in
  let job =
    job
      ?rules
      ~__POS__
      ~stage:Stages.build
      ~arch
      ~name
      ~image:Images.runtime_build_dependencies
      ~before_script:
        (before_script
           ~take_ownership:true
           ~source_version:true
           ~eval_opam:true
           [])
      ~variables
      ~dependencies
      ~artifacts
      ["./scripts/ci/build_full_unreleased.sh"]
  in
  (* Disable coverage for arm64 *)
  if arch = Amd64 then enable_coverage_instrumentation job else job

let build_arm_rules =
  [
    job_rule ~if_:Rules.schedule_extended_tests ~when_:Always ();
    job_rule ~if_:Rules.(has_mr_label "ci--arm64") ~when_:On_success ();
    job_rule
      ~changes:["src/**/*"; ".gitlab/**/*"; ".gitlab-ci.yml"]
      ~when_:Manual
      ~allow_failure:Yes
      ();
  ]

(* Write external files for build_arm64_jobs.

   Used in external pipelines [before_merging] and [schedule_extended_test]. *)
let job_build_arm64_release : tezos_job =
  job_build_dynamic_binaries
    ~__POS__
    ~arch:Arm64
    ~needs_trigger:false
    ~release:true
    ~rules:build_arm_rules
    ()
  |> job_external

let job_build_arm64_exp_dev_extra : tezos_job =
  job_build_dynamic_binaries
    ~__POS__
    ~arch:Arm64
    ~needs_trigger:false
    ~release:false
    ~rules:build_arm_rules
    ()
  |> job_external

(* Used in [before_merging] and [schedule_extended_test] pipelines *)
let job_build_x86_64_release =
  job_build_dynamic_binaries
    ~__POS__
    ~arch:Amd64
    ~needs_trigger:true
    ~release:true
    ~rules:[job_rule ~changes:changeset_octez ()]
    ()
  |> job_external

(* Used in [before_merging] and [schedule_extended_test] pipelines *)
let job_build_x86_64_exp_dev_extra =
  job_build_dynamic_binaries
    ~__POS__
    ~arch:Amd64
    ~needs_trigger:true
    ~release:false
    ~rules:[job_rule ~changes:changeset_octez ()]
    ()
  |> job_external

let enable_coverage_report job : tezos_job =
  job
  |> Tezos_ci.add_artifacts
       ~expose_as:"Coverage report"
       ~reports:
         (reports
            ~coverage_report:
              {
                coverage_format = Cobertura;
                path = "_coverage_report/cobertura.xml";
              }
            ())
       ~expire_in:(Days 15)
       ~when_:Always
       ["_coverage_report/"; "$BISECT_FILE"]
  |> Tezos_ci.append_variables [("SLACK_COVERAGE_CHANNEL", "C02PHBE7W73")]

(* The set of [changes:] that trigger opam jobs *)
let changeset_opam_jobs =
  [
    "**/dune";
    "**/dune.inc";
    "**/*.dune.inc";
    "**/dune-project";
    "**/dune-workspace";
    "**/*.opam";
    ".gitlab/ci/jobs/packaging/opam:prepare.yml";
    ".gitlab/ci/jobs/packaging/opam_package.yml";
    "manifest/manifest.ml";
    "manifest/main.ml";
    "scripts/opam-prepare-repo.sh";
    "scripts/version.sh";
  ]

type opam_package_group = Executable | All

type opam_package = {
  name : string;
  group : opam_package_group;
  batch_index : int;
}

let opam_rules ~only_marge_bot ?batch_index () =
  let when_ =
    match batch_index with
    | Some batch_index -> Delayed (Minutes batch_index)
    | None -> On_success
  in
  [
    job_rule ~if_:Rules.schedule_extended_tests ~when_ ();
    job_rule ~if_:(Rules.has_mr_label "ci--opam") ~when_ ();
    job_rule
      ~if_:
        (if only_marge_bot then
         If.(Rules.merge_request && Rules.triggered_by_marge_bot)
        else Rules.merge_request)
      ~changes:changeset_opam_jobs
      ~when_
      ();
    job_rule ~when_:Never ();
  ]

let job_opam_prepare : tezos_job =
  job
    ~__POS__
    ~name:"opam:prepare"
    ~image:Images.runtime_prebuild_dependencies
    ~stage:Stages.packaging
    ~dependencies:(Dependent [Optional job_trigger])
    ~before_script:(before_script ~eval_opam:true [])
    ~artifacts:(artifacts ["_opam-repo-for-release/"])
    ~rules:(opam_rules ~only_marge_bot:false ~batch_index:1 ())
    [
      "git init _opam-repo-for-release";
      "./scripts/opam-prepare-repo.sh dev ./ ./_opam-repo-for-release";
      "git -C _opam-repo-for-release add packages";
      "git -C _opam-repo-for-release commit -m \"tezos packages\"";
    ]
  |> job_external

let job_opam_package {name; group; batch_index} : tezos_job =
  job
    ~__POS__
    ~name:("opam:" ^ name)
    ~image:Images.runtime_prebuild_dependencies
    ~stage:Stages.packaging
      (* FIXME: https://gitlab.com/nomadic-labs/tezos/-/issues/663
         FIXME: https://gitlab.com/nomadic-labs/tezos/-/issues/664
         At the time of writing, the opam tests were quite flaky.
         Therefore, a retry was added. This should be removed once the
         underlying tests have been fixed. *)
    ~retry:2
    ~dependencies:(Dependent [Artifacts job_opam_prepare])
    ~rules:(opam_rules ~only_marge_bot:(group = All) ~batch_index ())
    ~variables:
      [
        (* See [.gitlab-ci.yml] for details on [RUNTEZTALIAS] *)
        ("RUNTEZTALIAS", "true");
        ("package", name);
        ("SCCACHE_ERROR_LOG", "$CI_PROJECT_DIR/opam_logs/sccache.log");
        ("SCCACHE_IDLE_TIMEOUT", "0");
        ("SCCACHE_LOG", "debug");
      ]
    ~before_script:
      (before_script
         ~eval_opam:true
         [
           "mkdir -p $CI_PROJECT_DIR/opam_logs";
           ". ./scripts/ci/sccache-start.sh";
         ])
    [
      "opam remote add dev-repo ./_opam-repo-for-release";
      "opam install --yes ${package}.dev";
      "opam reinstall --yes --with-test ${package}.dev";
    ]
    (* Stores logs in opam_logs for artifacts and outputs an excerpt on
       failure. [after_script] runs in a separate shell and so requires
       a second opam environment initialization. *)
    ~after_script:
      [
        "sccache --stop-server || true";
        "eval $(opam env)";
        "OPAM_LOGS=opam_logs ./scripts/ci/opam_handle_output.sh";
      ]
    ~artifacts:(artifacts ~expire_in:(Weeks 1) ~when_:Always ["opam_logs/"])
    ~cache:[{key = "opam-sccache"; paths = ["_build/_sccache"]}]
  |> (* We store caches in [_build] for two reasons: (1) the [_build]
        folder is excluded from opam's rsync. (2) gitlab ci cache
        requires that cached files are in a sub-folder of the checkout. *)
  enable_sccache ~sccache_dir:"$CI_PROJECT_DIR/_build/_sccache"

let ci_opam_package_tests = "script-inputs/ci-opam-package-tests"

let read_opam_packages =
  Fun.flip List.filter_map (read_lines_from_file ci_opam_package_tests)
  @@ fun line ->
  let fail () =
    failwith
      (sf "failed to parse %S: invalid line: %S" ci_opam_package_tests line)
  in
  if line = "" then None
  else
    match String.split_on_char '\t' line with
    | [name; group; batch_index] ->
        let batch_index =
          match int_of_string_opt batch_index with
          | Some i -> i
          | None -> fail ()
        in
        let group =
          match group with "exec" -> Executable | "all" -> All | _ -> fail ()
        in
        Some {name; group; batch_index}
    | _ -> fail ()

let make_opam_packages (packages : opam_package list) : tezos_job list =
  let jobs = List.map job_opam_package packages in
  jobs_external ~path:"packaging/opam_package.yml" jobs

let (jobs_opam_package : tezos_job list) = make_opam_packages read_opam_packages

let enable_kernels =
  Tezos_ci.append_variables
    [
      ("CC", "clang");
      ("CARGO_HOME", "$CI_PROJECT_DIR/cargo");
      ("NATIVE_TARGET", "x86_64-unknown-linux-musl");
    ]

(* Used in [before_merging] and [schedule_extended_tests] pipeline *)
let job_build_kernels : tezos_job =
  job
    ~__POS__
    ~name:"oc.build_kernels"
    ~image:Images.rust_toolchain
    ~stage:Stages.build
    ~dependencies:
      (Dependent
         [
           (* TODO: depends on the pipeline in question, must be
              modified when generated for pipeline. *)
           Artifacts job_docker_rust_toolchain_other;
         ])
    ~rules:[job_rule ~changes:changeset_octez_or_kernels ()]
    [
      "make -f kernels.mk build";
      "make -f etherlink.mk evm_kernel.wasm";
      "make -C src/risc_v risc-v-sandbox risc-v-dummy.elf";
      "make -C src/risc_v/tests/ build";
    ]
    ~artifacts:
      (artifacts
         ~name:"build-kernels-$CI_COMMIT_REF_SLUG"
         ~expire_in:(Days 1)
         ~when_:On_success
         [
           "evm_kernel.wasm";
           "smart-rollup-installer";
           "sequenced_kernel.wasm";
           "tx_kernel.wasm";
           "tx_kernel_dal.wasm";
           "dal_echo_kernel.wasm";
           "src/risc_v/risc-v-sandbox";
           "src/risc_v/risc-v-dummy.elf";
           "src/risc_v/tests/inline_asm/rv64-inline-asm-tests";
         ])
    ~cache:
      [
        {key = "kernels"; paths = ["cargo/"]};
        {key = "kernels-sccache"; paths = ["_sccache"]};
      ]
  |> enable_kernels |> enable_sccache |> job_external

type install_octez_distribution = Ubuntu_focal | Ubuntu_jammy | Fedora_37

let image_of_distribution = function
  | Ubuntu_focal -> Images.ubuntu_focal
  | Ubuntu_jammy -> Images.ubuntu_jammy
  | Fedora_37 -> Images.fedora_37

(** The set of installation test jobs *)
let jobs_install_octez : tezos_job list =
  let changeset_install_jobs =
    ["docs/introduction/install*.sh"; "docs/introduction/compile*.sh"]
  in
  let install_octez_rules =
    [
      job_rule ~if_:Rules.schedule_extended_tests ~when_:Always ();
      job_rule
        ~if_:Rules.merge_request
        ~changes:changeset_install_jobs
        ~when_:On_success
        ();
      job_rule ~when_:Manual ~allow_failure:Yes ();
    ]
  in
  let dependencies = Dependent [Optional job_trigger] in
  let job_install_bin ~__POS__ ~name ?allow_failure ?(rc = false) distribution =
    let distribution_string =
      match distribution with
      | Ubuntu_focal | Ubuntu_jammy -> "ubuntu"
      | Fedora_37 -> "fedora"
    in
    let script =
      sf "./docs/introduction/install-bin-%s.sh" distribution_string
      ^ if rc then " rc" else ""
    in
    job
      ?allow_failure
      ~__POS__
      ~name
      ~image:(image_of_distribution distribution)
      ~dependencies
      ~rules:install_octez_rules
      ~stage:Stages.test
      [script]
  in
  let job_install_opam_focal ~__POS__ ~name ~image =
    job
      ~__POS__
      ~name
      ~image
      ~dependencies
      ~rules:
        [
          job_rule
            ~if_:Rules.schedule_extended_tests
            ~when_:Always
            ~allow_failure:Yes
            ();
          (* temporarily disable until these jobs are optimized *)
          job_rule ~when_:Manual ~allow_failure:Yes ();
        ]
      ~stage:Stages.test
        (* The default behavior of opam is to use `nproc` to determine its level of
           parallelism. This returns the number of CPU of the "host" CI runner
           instead of the number of cores a single CI job can reasonably use. *)
      ~variables:[("OPAMJOBS", "4")]
      ["./docs/introduction/install-opam.sh"]
  in
  let job_compile_sources ~__POS__ ~name ~image ~project ~branch =
    job
      ~__POS__
      ~name
      ~image
      ~dependencies
      ~rules:install_octez_rules
      ~stage:Stages.test
      [sf "./docs/introduction/compile-sources.sh %s %s" project branch]
  in
  [
    (* Test installing binary / binary RC distributions in all distributions *)
    job_install_bin ~__POS__ ~name:"oc.install_bin_fedora_37" Fedora_37;
    job_install_bin
      ~__POS__
      ~name:"oc.install_bin_rc_fedora_37"
      ~rc:true
      Fedora_37;
    (* The Ubuntu jobs currently fail because the last rc packages can't be installed anymore.
       See https://gitlab.com/tezos/tezos/-/issues/6902.
       TODO: https://gitlab.com/tezos/tezos/-/issues/6915
       This should be removed after the next release candidate. *)
    job_install_bin
      ~__POS__
      ~name:"oc.install_bin_ubuntu_focal"
      ~allow_failure:Yes
      Ubuntu_focal;
    job_install_bin
      ~__POS__
      ~name:"oc.install_bin_ubuntu_jammy"
      ~allow_failure:Yes
      Ubuntu_jammy;
    job_install_bin
      ~__POS__
      ~name:"oc.install_bin_rc_ubuntu_focal"
      ~allow_failure:Yes
      ~rc:true
      Ubuntu_focal;
    job_install_bin
      ~__POS__
      ~name:"oc.install_bin_rc_ubuntu_jammy"
      ~allow_failure:Yes
      ~rc:true
      Ubuntu_jammy;
    (* Test installing through opam *)
    job_install_opam_focal
      ~__POS__
      ~name:"oc.install_opam_focal"
      ~image:Images.opam_ubuntu_focal;
    (* Test compiling the [latest-release] branch on Bullseye *)
    job_compile_sources
      ~__POS__
      ~name:"oc.compile_release_sources_bullseye"
      ~image:Images.opam_debian_bullseye
      ~project:"tezos/tezos"
      ~branch:"latest-release";
    (* Test compiling the [master] branch on Bullseye *)
    job_compile_sources
      ~__POS__
      ~name:"oc.compile_sources_bullseye"
      ~image:Images.opam_debian_bullseye
      ~project:"${CI_MERGE_REQUEST_SOURCE_PROJECT_PATH:-tezos/tezos}"
      ~branch:"${CI_MERGE_REQUEST_SOURCE_BRANCH_NAME:-master}";
    job_compile_sources
      ~__POS__
      ~name:"oc.compile_sources_mantic"
      ~image:Images.opam_ubuntu_mantic
      ~project:"${CI_MERGE_REQUEST_SOURCE_PROJECT_PATH:-tezos/tezos}"
      ~branch:"${CI_MERGE_REQUEST_SOURCE_BRANCH_NAME:-master}";
  ]
  |> jobs_external ~path:"test/install_octez.yml"

(* Used on [before_merging] and [schedule_extended_tests].

   Fetch records for Tezt generated on the last merge request pipeline
   on the most recently merged MR and makes them available in artifacts
   for future merge request pipelines. *)
let job_tezt_fetch_records : tezos_job =
  job
    ~__POS__
    ~name:"oc.tezt:fetch-records"
    ~image:Images.runtime_build_dependencies
    ~stage:Stages.build
    ~before_script:
      (before_script
         ~take_ownership:true
         ~source_version:true
         ~eval_opam:true
         [])
    ~rules:[job_rule ~changes:changeset_octez ()]
    [
      "dune exec scripts/ci/update_records/update.exe -- --log-file \
       tezt-fetch-records.log --from last-successful-schedule-extended-test \
       --info";
    ]
    ~after_script:["./scripts/ci/filter_corrupted_records.sh"]
      (* Allow failure of this job, since Tezt can use the records
         stored in the repo as backup for balancing. *)
    ~allow_failure:Yes
    ~artifacts:
      (artifacts
         ~expire_in:(Hours 4)
         ~when_:Always
         [
           "tezt-fetch-records.log";
           "tezt/records/*.json";
           (* Keep broken records for debugging *)
           "tezt/records/*.json.broken";
         ])
  |> job_external

(* Used in [before_merging] and [schedule_extended_tests].

   Fetch records for Tezt generated on the last merge request pipeline
   on the most recently merged MR and makes them available in artifacts
   for future merge request pipelines. *)
let job_select_tezts : tezos_job =
  job
    ~__POS__
    ~name:"select_tezts"
      (* We need:
         - Git (to run git diff)
         - ocamlyacc, ocamllex and ocamlc (to build manifest/manifest) *)
    ~image:Images.runtime_prebuild_dependencies
    ~stage:Stages.build
    ~before_script:(before_script ~take_ownership:true ~eval_opam:true [])
    ["scripts/ci/select_tezts.sh || exit $?"]
    ~allow_failure:(With_exit_codes [17])
    ~artifacts:
      (artifacts ~expire_in:(Days 3) ~when_:Always ["selected_tezts.tsl"])
  |> job_external

let job_tezt ~__POS__ ?rules ?parallel ?(tags = ["gcp_tezt"]) ~name ~tezt_tests
    ?(retry = 2) ?(tezt_retry = 1) ?(tezt_parallel = 1) ?(tezt_variant = "")
    ?(before_script = before_script ~source_version:true ~eval_opam:true [])
    ~dependencies () : tezos_job =
  let variables =
    [
      ("JUNIT", "tezt-junit.xml");
      ("TEZT_VARIANT", tezt_variant);
      ("TESTS", tezt_tests);
      ("TEZT_RETRY", string_of_int tezt_retry);
      ("TEZT_PARALLEL", string_of_int tezt_parallel);
    ]
  in
  let artifacts =
    artifacts
      ~reports:(reports ~junit:"$JUNIT" ())
      [
        "selected_tezts.tsv";
        "tezt.log";
        "tezt-*.log";
        "tezt-results-${CI_NODE_INDEX:-1}${TEZT_VARIANT}.json";
        "$JUNIT";
      ]
      (* The record artifacts [tezt-results-$CI_NODE_INDEX.json]
         should be stored for as long as a given commit on master is
         expected to be HEAD in order to support auto-balancing. At
         the time of writing, we have approximately 6 merges per day,
         so 1 day should more than enough. However, we set it to 3
         days to keep records over the weekend. The tezt artifacts
         (including records and coverage) take up roughly 2MB /
         job. Total artifact storage becomes [N*P*T*W] where [N] is
         the days of retention (3 atm), [P] the number of pipelines
         per day (~200 atm), [T] the number of Tezt jobs per pipeline
         (60) and [W] the artifact size per tezt job (2MB). This makes
         35GB which is less than 0.5% than our
         {{:https://gitlab.com/tezos/tezos/-/artifacts}total artifact
         usage}. *)
      ~expire_in:(Days 7)
      ~when_:Always
  in
  let print_variables =
    [
      "TESTS";
      "JUNIT";
      "CI_NODE_INDEX";
      "CI_NODE_TOTAL";
      "TEZT_PARALLEL";
      "TEZT_VARIANT";
    ]
  in
  let retry = if retry = 0 then None else Some retry in
  job
    ~__POS__
    ~image:Images.runtime_e2etest_dependencies
    ~name
    ?parallel
    ~tags
    ~stage:Stages.test
    ?rules
    ~artifacts
    ~variables
    ~dependencies
    ?retry
    ~before_script
    [
      (* Print [print_variables] in a shell-friendly manner for easier debugging *)
      "echo \""
      ^ String.concat
          " "
          (List.map (fun var -> sf {|%s=\"${%s}\"|} var var) print_variables)
      ^ "\"";
      (* Store the list of tests that have been scheduled for execution for later debugging.
         It is imperative this this first call to tezt receives any flags passed to the
         second call that affect test selection. *)
      "./scripts/ci/tezt.sh ${TESTS} --from-record tezt/records --job \
       ${CI_NODE_INDEX:-1}/${CI_NODE_TOTAL:-1} --list-tsv > selected_tezts.tsv";
      (* For Tezt tests, there are multiple timeouts:
         - --global-timeout is the internal timeout of Tezt, which only works if tests
           are cooperative;
         - the "timeout" command, which we set to send SIGTERM to Tezt 60s after --global-timeout
           in case tests are not cooperative;
         - the "timeout" command also sends SIGKILL 60s after having sent SIGTERM in case
           Tezt is still stuck;
         - the CI timeout.
         The use of the "timeout" command is to make sure that Tezt eventually exits,
         because if the CI timeout is reached, there are no artefacts,
         and thus no logs to investigate.
         See also: https://gitlab.com/gitlab-org/gitlab/-/issues/19818 *)
      "./scripts/ci/exit_code.sh timeout -k 60 1860 ./scripts/ci/tezt.sh \
       ${TESTS} --color --log-buffer-size 5000 --log-file tezt.log \
       --global-timeout 1800 --on-unknown-regression-files fail --junit \
       ${JUNIT} --from-record tezt/records --job \
       ${CI_NODE_INDEX:-1}/${CI_NODE_TOTAL:-1} --record \
       tezt-results-${CI_NODE_INDEX:-1}${TEZT_VARIANT}.json --job-count \
       ${TEZT_PARALLEL:-3} --retry ${TEZT_RETRY:-1}";
      "if [ -n \"${BISECT_FILE:-}\" ]; then ./scripts/ci/merge_coverage.sh; fi";
    ]

(** Tezt tags for tests that should never be executed in the CI. *)
let tezt_tags_always_disable = ["ci_disabled"]

(** [tezt_tags_exclusive_tags] partitions the set of tests into separate jobs.

    In other words, the tests corresponding to each of these tags will
    run in their own job. *)
let tezt_tags_exclusive_tags =
  ["memory_3k"; "memory_4k"; "time_sensitive"; "slow"; "flaky"]

(** [tezt_tests tags] the tag selector string for jobs running [tags].

    It returns the tag selector that:
     - deselects all tests from {!tezt_tags_always_disable};
     - deselects all tests from {!tezt_tags_exclusive_tags} except those in [tags];
     - selects [tags]. *)
let tezt_tests tags =
  let always_disable = String_set.of_list tezt_tags_always_disable in
  let exclusive_tags = String_set.of_list tezt_tags_exclusive_tags in
  String_set.(
    union always_disable (diff exclusive_tags (of_list tags))
    |> map (fun tag -> "/" ^ tag)
    |> elements)
  @ tags
  |> String.concat " "

let job_tezt_flaky ~__POS__ ~rules ~job_select_tezts ~job_build_x86_64_release
    ~job_build_x86_64_exp_dev_extra ~job_build_kernels ~job_tezt_fetch_records :
    tezos_job =
  job_tezt
    ~__POS__
    ~name:"tezt-flaky"
    ~rules
    ~tezt_tests:(tezt_tests ["flaky"])
    ~tezt_variant:"-flaky"
      (* To handle flakiness, consider tweaking [~tezt_parallel] (passed to
         Tezt's '--job-count'), and [~tezt_retry] (passed to Tezt's
         '--retry') *)
    ~retry:2
    ~tezt_retry:3
    ~tezt_parallel:1
    ~dependencies:
      (Dependent
         [
           Artifacts job_select_tezts;
           Artifacts job_build_x86_64_release;
           Artifacts job_build_x86_64_exp_dev_extra;
           Artifacts job_build_kernels;
           Artifacts job_tezt_fetch_records;
         ])
    ()

let _job_tezt_flaky_before_merging : tezos_job =
  job_tezt_flaky
    ~__POS__
    ~rules:[job_rule ~changes:changeset_octez ~when_:Manual ()]
    ~job_select_tezts
    ~job_build_x86_64_release
    ~job_build_x86_64_exp_dev_extra
    ~job_build_kernels
    ~job_tezt_fetch_records
  |> job_external ~filename_suffix:"before_merging"

let job_tezt_flaky_schedule_extended_test : tezos_job =
  job_tezt_flaky
    ~__POS__
    ~rules:[job_rule ~changes:changeset_octez ~when_:On_success ()]
    ~job_select_tezts
    ~job_build_x86_64_release
    ~job_build_x86_64_exp_dev_extra
    ~job_build_kernels
    ~job_tezt_fetch_records
  |> job_external ~filename_suffix:"schedule_extended_test"

let job_tezt_slow ~__POS__ ~rules ~job_select_tezts ~job_build_x86_64_release
    ~job_build_x86_64_exp_dev_extra ~job_build_kernels ~job_tezt_fetch_records :
    tezos_job =
  job_tezt
    ~__POS__
    ~name:"tezt-slow"
    ~rules
    ~tezt_tests:(tezt_tests ["slow"])
    ~tezt_variant:"-slow"
      (* To handle flakiness, consider tweaking [~tezt_parallel] (passed to
         Tezt's '--job-count'), and [~tezt_retry] (passed to Tezt's
         '--retry') *)
    ~retry:2
    ~tezt_parallel:3
    ~parallel:10
    ~dependencies:
      (Dependent
         [
           Artifacts job_select_tezts;
           Artifacts job_build_x86_64_release;
           Artifacts job_build_x86_64_exp_dev_extra;
           Artifacts job_build_kernels;
           Artifacts job_tezt_fetch_records;
         ])
    ()

let _job_tezt_slow_before_merging : tezos_job =
  job_tezt_slow
    ~__POS__
    ~rules:[job_rule ~changes:changeset_octez ~when_:Manual ()]
    ~job_select_tezts
    ~job_build_x86_64_release
    ~job_build_x86_64_exp_dev_extra
    ~job_build_kernels
    ~job_tezt_fetch_records
  |> job_external ~filename_suffix:"before_merging"

let job_tezt_slow_schedule_extended_test : tezos_job =
  job_tezt_slow
    ~__POS__
    ~rules:[job_rule ~changes:changeset_octez ~when_:On_success ()]
    ~job_select_tezts
    ~job_build_x86_64_release
    ~job_build_x86_64_exp_dev_extra
    ~job_build_kernels
    ~job_tezt_fetch_records
  |> job_external ~filename_suffix:"schedule_extended_test"

(** {2 Documentation jobs} *)

let jobs_documentation : tezos_job list =
  let rules = [job_rule ~changes:changeset_octez_docs ()] in
  let job_odoc =
    job
      ~__POS__
      ~name:"documentation:odoc"
      ~image:Images.runtime_build_test_dependencies
      ~stage:Stages.doc
      ~rules
      ~dependencies:(Dependent [Optional job_trigger])
      ~before_script:(before_script ~eval_opam:true [])
      ~artifacts:
        (artifacts
           ~expire_in:(Hours 1)
           (* Path must be terminated with / to expose artifact (gitlab-org/gitlab#/36706) *)
           ["docs/_build/api/odoc/"])
      ["make -C docs odoc-lite"]
  in
  let job_manuals =
    job
      ~__POS__
      ~name:"documentation:manuals"
      ~image:Images.runtime_build_test_dependencies
      ~stage:Stages.doc
      ~rules
      ~dependencies:(Dependent [Optional job_trigger])
      ~before_script:(before_script ~eval_opam:true [])
      ~artifacts:
        (artifacts
           ~expire_in:(Hours 1)
           [
             "docs/*/octez-*.html";
             "docs/api/octez-*.txt";
             "docs/developer/metrics.csv";
             "docs/user/node-config.json";
           ])
      ["./.gitlab/ci/jobs/doc/documentation:manuals.sh"]
  in
  let job_docgen =
    job
      ~__POS__
      ~name:"documentation:docgen"
      ~image:Images.runtime_build_test_dependencies
      ~stage:Stages.doc
      ~rules
      ~dependencies:(Dependent [Optional job_trigger])
      ~before_script:(before_script ~eval_opam:true [])
      ~artifacts:
        (artifacts
           ~expire_in:(Hours 1)
           [
             "docs/alpha/rpc.rst";
             "docs/shell/rpc.rst";
             "docs/user/default-acl.json";
             "docs/api/errors.rst";
             "docs/shell/p2p_api.rst";
           ])
      ["make -C docs -j docexes-gen"]
  in
  let job_build_all =
    job
      ~__POS__
      ~name:"documentation:build_all"
      ~image:Images.runtime_build_test_dependencies
      ~stage:Stages.doc
        (* Warning: the [documentation:linkcheck] job must have at least the same
           restrictions in the rules as [documentation:build_all], otherwise the CI
           may complain that [documentation:linkcheck] depends on [documentation:build_all]
           which does not exist. *)
      ~rules
      ~dependencies:
        (Dependent
           [Artifacts job_odoc; Artifacts job_manuals; Artifacts job_docgen])
      ~before_script:(before_script ~eval_opam:true ~init_python_venv:true [])
      ~artifacts:
        (artifacts
           ~expose_as:"Documentation - excluding old protocols"
           ~expire_in:(Weeks 1)
           (* Path must be terminated with / to expose artifact (gitlab-org/gitlab#/36706) *)
           ["docs/_build/"])
      ["make -C docs -j sphinx"]
  in
  [job_odoc; job_manuals; job_docgen; job_build_all]
  |> jobs_external ~path:"doc/documentation.yml"

let job_documentation_linkcheck ~__POS__ ?rules () : tezos_job =
  job
    ?rules
    ~__POS__
    ~name:"documentation:linkcheck"
    ~image:Images.runtime_build_test_dependencies
    ~stage:Stages.doc
    ~dependencies:(Dependent [])
    ~allow_failure:Yes
    ~before_script:
      (before_script
         ~source_version:true
         ~eval_opam:true
         ~init_python_venv:true
         [])
    [
      "make all";
      "make -C docs html";
      "make -C docs redirectcheck";
      "make -C docs linkcheck";
    ]

(** The [documentation:linkcheck] job as included on [before_merging] and
    [schedule_extended_test] pipelines. *)
let job_documentation_linkcheck_before_merging_scheduled : tezos_job =
  job_documentation_linkcheck
    ~__POS__
    ~rules:
      [
        job_rule ~if_:Rules.schedule_extended_tests ~when_:Always ();
        job_rule ~if_:(Rules.has_mr_label "ci--docs") ();
        job_rule ~when_:Manual ();
      ]
    ()
  |> job_external

(** Creates a job that tests installation of the python environment in [image] *)
let job_install_python ~__POS__ ~name ~image =
  job
    ~__POS__
    ~name
    ~image
    ~stage:Stages.doc
    ~dependencies:(Dependent [Optional job_trigger])
    ~rules:
      [
        job_rule ~if_:Rules.schedule_extended_tests ~when_:Always ();
        job_rule
          ~if_:Rules.merge_request
          ~changes:["docs/developer/install-python-debian-ubuntu.sh"]
          ~when_:On_success
          ();
        job_rule ~if_:(Rules.has_mr_label "ci--docs") ();
        job_rule ~when_:Manual ~allow_failure:Yes ();
      ]
    [
      "./docs/developer/install-python-debian-ubuntu.sh \
       ${CI_MERGE_REQUEST_SOURCE_PROJECT_PATH:-tezos/tezos} \
       ${CI_MERGE_REQUEST_SOURCE_BRANCH_NAME:-master}";
    ]

(** The set of python installation test jobs. *)
let jobs_install_python =
  [
    job_install_python
      ~__POS__
      ~name:"oc.install_python_focal"
      ~image:Images.ubuntu_focal;
    job_install_python
      ~__POS__
      ~name:"oc.install_python_jammy"
      ~image:Images.ubuntu_jammy;
    job_install_python
      ~__POS__
      ~name:"oc.install_python_bullseye"
      ~image:Images.debian_bullseye;
  ]
  |> jobs_external ~path:"doc/oc.install_python.yml"

let job_sanity_ci : tezos_job =
  job
    ~__POS__
    ~name:"sanity_ci"
    ~image:Images.runtime_build_dependencies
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
  |> job_external

let changeset_docker_files = ["build.Dockerfile"; "Dockerfile"]

let job_docker_hadolint ?rules ~__POS__ ~name () : tezos_job =
  job
    ?rules
    ~__POS__
    ~name
    ~image:Images.hadolint
    ~stage:Stages.sanity
    ["hadolint build.Dockerfile"; "hadolint Dockerfile"]

let _job_docker_hadolint_before_merging : tezos_job =
  job_docker_hadolint
    ~__POS__
    ~name:"docker:hadolint-before_merging"
    ~rules:[job_rule ~changes:changeset_docker_files ()]
    ()
  |> job_external

let job_docker_hadolint_schedule_extended_tests : tezos_job =
  job_docker_hadolint ~__POS__ ~name:"docker:hadolint-schedule_extended_test" ()
  |> job_external

let changeset_ocaml_files =
  ["src/**/*"; "tezt/**/*"; ".gitlab/**/*"; ".gitlab-ci.yml"; "devtools/**/*"]

let job_ocaml_check : tezos_job =
  job
    ~__POS__
    ~name:"ocaml-check"
    ~image:Images.runtime_build_dependencies
    ~stage:Stages.build
    ~dependencies:(Dependent [Optional job_trigger])
    ~rules:[job_rule ~changes:changeset_ocaml_files ()]
    ~before_script:
      (before_script
         ~take_ownership:true
         ~source_version:true
         ~eval_opam:true
         [])
    ["dune build @check"]
  |> job_external

(* Misc checks *)

(* The linting job runs over the set of [source_directories]
   defined in [scripts/lint.sh] that must be included here: *)
let changeset_lint_files =
  [
    "src/**/*";
    "tezt/**/*";
    "devtools/**/*";
    "scripts/**/*";
    "docs/**/*";
    "contrib/**/*";
    "etherlink/**/*";
    ".gitlab-ci.yml";
    ".gitlab/**/*";
  ]

let job_oc_misc_checks ?rules ~__POS__ ~check_licenses () : tezos_job =
  job
    ?rules
    ~__POS__
    ~name:"oc.misc_checks"
    ~image:Images.runtime_build_test_dependencies
    ~stage:Stages.test
    ~dependencies:(Dependent [Optional job_trigger])
    ~before_script:
      (before_script
         ~take_ownership:true
         ~source_version:true
         ~eval_opam:true
         ~init_python_venv:true
         [])
    ([
       "./scripts/ci/lint_misc_check.sh";
       "scripts/check_wasm_pvm_regressions.sh check";
     ]
    @ if check_licenses then ["./scripts/ci/lint_check_licenses.sh"] else [])

let _job_oc_misc_checks_before_merging : tezos_job =
  job_oc_misc_checks
    ~__POS__
    ~rules:[job_rule ~changes:changeset_lint_files ()]
    ~check_licenses:true
    ()
  |> job_external ~filename_suffix:"before_merging"

let job_oc_misc_checks_schedule_extended_test =
  job_oc_misc_checks ~__POS__ ~check_licenses:false ()
  |> job_external ~filename_suffix:"schedule_extended_test"

(* check that ksy files are still up-to-date with octez *)
let job_kaitai_checks : tezos_job =
  job
    ~__POS__
    ~name:"kaitai_checks"
    ~image:Images.runtime_build_dependencies
    ~stage:Stages.test
    ~dependencies:(Dependent [Optional job_trigger])
    ~rules:[job_rule ~changes:changeset_kaitai_e2e_files ()]
    ~before_script:(before_script ~source_version:true ~eval_opam:true [])
    [
      "make -C ${CI_PROJECT_DIR} check-kaitai-struct-files || (echo 'Octez \
       encodings and Kaitai files seem to be out of sync. You might need to \
       run `make check-kaitai-struct-files` and commit the resulting diff.' ; \
       false)";
    ]
  |> job_external

let job_kaitai_e2e_checks =
  job
    ~__POS__
    ~name:"kaitai_e2e_checks"
    ~image:Images.client_libs_dependencies
    ~stage:Stages.test
    ~dependencies:
      (Dependent
         [
           (* TODO: make sure this job is in the same pipeline. *)
           Artifacts job_docker_client_libs_dependencies_before_merging;
           Job job_kaitai_checks;
         ])
    ~rules:[job_rule ~changes:changeset_kaitai_e2e_files ()]
    ~before_script:
      (before_script
         ~source_version:true
           (* TODO: https://gitlab.com/tezos/tezos/-/issues/5026
              As observed for the `unit:js_components` running `npm i`
              everytime we run a job is inefficient.

              The benefit of this approach is that we specify node version
              and npm dependencies (package.json) in one place, and that the local
              environment is then the same as CI environment. *)
         ~install_js_deps:true
         [])
    [
      "./contrib/kaitai-struct-files/scripts/kaitai_e2e.sh \
       contrib/kaitai-struct-files/files contrib/kaitai-struct-files/input";
    ]
  |> job_external

let changeset_lift_limits_patch =
  [
    "src/bin_tps_evaluation/lift_limits.patch";
    "src/proto_alpha/lib_protocol/main.ml";
    ".gitlab/**/*";
    ".gitlab-ci.yml";
  ]

let job_oc_check_lift_limits_patch =
  job
    ~__POS__
    ~name:"oc.check_lift_limits_patch"
    ~image:Images.runtime_build_dependencies
    ~stage:Stages.test
    ~dependencies:(Dependent [Optional job_trigger])
    ~rules:[job_rule ~changes:changeset_lift_limits_patch ()]
    ~before_script:(before_script ~source_version:true ~eval_opam:true [])
    [
      (* Check that the patch only modifies the
         src/proto_alpha/lib_protocol. If not, the rules above have to be
         updated. *)
      "[ $(git apply --numstat src/bin_tps_evaluation/lift_limits.patch | cut \
       -f3) = \"src/proto_alpha/lib_protocol/main.ml\" ]";
      "git apply src/bin_tps_evaluation/lift_limits.patch";
      "dune build @src/proto_alpha/lib_protocol/check";
    ]
  |> job_external

let job_misc_opam_checks =
  job
    ~__POS__
    ~name:"misc_opam_checks"
    ~image:Images.runtime_build_dependencies
    ~stage:Stages.test
    ~retry:2
    ~dependencies:(Dependent [Optional job_trigger])
    ~rules:[job_rule ~changes:changeset_octez ()]
    ~before_script:(before_script ~source_version:true ~eval_opam:true [])
    [
      (* checks that all deps of opam packages are already installed *)
      "./scripts/opam-check.sh";
    ]
    ~artifacts:(artifacts ~when_:Always ["opam_repo.patch"] ~expire_in:(Days 1))
  |> job_external

let changeset_semgrep_files =
  [
    "src/**/*";
    "tezt/**/*";
    "devtools/**/*";
    "scripts/semgrep/**/*";
    ".gitlab/**/*";
    ".gitlab-ci.yml";
  ]

let job_semgrep =
  job
    ~__POS__
    ~name:"oc.semgrep"
    ~image:Images.semgrep_agent
    ~stage:Stages.test
    ~dependencies:(Dependent [Optional job_trigger])
    ~rules:[job_rule ~changes:changeset_semgrep_files ()]
    [
      "echo \"OCaml code linting. For information on how to reproduce locally, \
       check out scripts/semgrep/README.md\"";
      "sh ./scripts/semgrep/lint-all-ocaml-sources.sh";
    ]
  |> job_external

let changeset_unit_test_arm64 = ["src/**/*"; ".gitlab/**/*"; ".gitlab-ci.yml"]

let jobs_unit_tests : tezos_job list =
  let build_dependencies = function
    | Amd64 ->
        Dependent
          [Job job_build_x86_64_release; Job job_build_x86_64_exp_dev_extra]
    | Arm64 ->
        Dependent
          [Job job_build_arm64_release; Job job_build_arm64_exp_dev_extra]
  in
  let job_unit_test ~__POS__ ?(image = Images.runtime_build_dependencies)
      ?timeout ?parallel ~arch ~name ?(enable_coverage = true)
      ?(rules = [job_rule ~changes:changeset_octez ()]) ~make_targets () :
      tezos_job =
    let arch_string =
      match arch with Tezos_ci.Amd64 -> "x86_64" | Arm64 -> "arm64"
    in
    let script =
      ["make $MAKE_TARGETS"]
      @ if enable_coverage then ["./scripts/ci/merge_coverage.sh"] else []
    in
    let dependencies = build_dependencies arch in
    let variables =
      [("ARCH", arch_string); ("MAKE_TARGETS", String.concat " " make_targets)]
      @
      (* When parallel is set to non-zero (translating to the
         [parallel:] clause), set the variable
         [DISTRIBUTE_TESTS_TO_PARALLELS] to [true], so that
         [scripts/test_wrapper.sh] partitions the set of @runtest
         targets to build. *)
      match parallel with
      | Some n when n > 1 -> [("DISTRIBUTE_TESTS_TO_PARALLELS", "true")]
      | _ -> []
    in
    let job =
      job
        ?timeout
        ?parallel
        ~__POS__
        ~retry:2
        ~name
        ~stage:Stages.test
        ~image
        ~arch
        ~dependencies
        ~rules
        ~variables
        ~artifacts:
          (artifacts
             ~name:"$CI_JOB_NAME-$CI_COMMIT_SHA-${ARCH}"
             ["test_results"]
             ~reports:(reports ~junit:"test_results/*.xml" ())
             ~expire_in:(Days 1)
             ~when_:Always)
        ~before_script:(before_script ~source_version:true ~eval_opam:true [])
        script
    in
    if enable_coverage then
      job |> enable_coverage_instrumentation |> enable_coverage_output_artifact
    else job
  in
  let oc_unit_non_proto_x86_64 =
    job_unit_test
      ~__POS__
      ~name:"oc.unit:non-proto-x86_64"
      ~arch:Amd64 (* The [lib_benchmark] unit tests require Python *)
      ~image:Images.runtime_build_test_dependencies
      ~make_targets:["test-nonproto-unit"]
      ()
  in
  let oc_unit_other_x86_64 =
    (* Runs unit tests for contrib. *)
    job_unit_test
      ~__POS__
      ~name:"oc.unit:other-x86_64"
      ~arch:Amd64
      ~make_targets:["test-other-unit"]
      ()
  in
  let oc_unit_proto_x86_64 =
    (* Runs unit tests for contrib. *)
    job_unit_test
      ~__POS__
      ~name:"oc.unit:proto-x86_64"
      ~arch:Amd64
      ~make_targets:["test-proto-unit"]
      ()
  in
  let oc_unit_non_proto_arm64 =
    job_unit_test
      ~__POS__
      ~name:"oc.unit:non-proto-arm64"
      ~parallel:2
      ~arch:Arm64 (* The [lib_benchmark] unit tests require Python *)
      ~image:Images.runtime_build_test_dependencies
      ~rules:
        [
          job_rule ~if_:Rules.schedule_extended_tests ~when_:Always ();
          job_rule ~changes:changeset_unit_test_arm64 ();
        ]
      ~make_targets:["test-nonproto-unit"; "test-webassembly"]
        (* No coverage for arm64 jobs -- the code they test is a
           subset of that tested by x86_64 unit tests. *)
      ~enable_coverage:false
      ()
  in
  let oc_unit_webassembly_x86_64 =
    job
      ~__POS__
      ~name:"oc.unit:webassembly-x86_64"
      ~arch:Amd64 (* The wasm tests are written in Python *)
      ~image:Images.runtime_build_test_dependencies
      ~stage:Stages.test
      ~dependencies:(build_dependencies Amd64)
      ~rules:[job_rule ~changes:changeset_octez ()]
      ~before_script:(before_script ~source_version:true ~eval_opam:true [])
        (* TODO: https://gitlab.com/tezos/tezos/-/issues/4663
           This test takes around 2 to 4min to complete, but it sometimes
           hangs. We use a timeout to retry the test in this case. The
           underlying issue should be fixed eventually, turning this timeout
           unnecessary. *)
      ~timeout:(Minutes 20)
      ["make test-webassembly"]
  in
  let oc_unit_js_components =
    job
      ~__POS__
      ~name:"oc.unit:js_components"
      ~arch:Amd64
      ~image:Images.runtime_build_test_dependencies
      ~stage:Stages.test
      ~dependencies:(build_dependencies Amd64)
      ~rules:[job_rule ~changes:changeset_octez ()]
      ~retry:2
      ~variables:[("RUNTEZTALIAS", "true")]
      ~before_script:
        (before_script
           ~take_ownership:true
           ~source_version:true
           ~eval_opam:true
           ~install_js_deps:true
           [])
      ["make test-js"]
  in
  let oc_unit_protocol_compiles =
    job
      ~__POS__
      ~name:"oc.unit:protocol_compiles"
      ~arch:Amd64
      ~image:Images.runtime_build_dependencies
      ~stage:Stages.test
      ~dependencies:(build_dependencies Amd64)
      ~rules:[job_rule ~changes:changeset_octez ()]
      ~before_script:(before_script ~source_version:true ~eval_opam:true [])
      ["dune build @runtest_compile_protocol"]
  in
  [
    oc_unit_non_proto_x86_64;
    oc_unit_other_x86_64;
    oc_unit_proto_x86_64;
    oc_unit_non_proto_arm64;
    oc_unit_webassembly_x86_64;
    oc_unit_js_components;
    oc_unit_protocol_compiles;
  ]
  |> jobs_external ~path:"test/oc.unit.yml"

let job_oc_integration_compiler_rejections : tezos_job =
  job
    ~__POS__
    ~name:"oc.integration:compiler-rejections"
    ~stage:Stages.test
    ~image:Images.runtime_build_dependencies
    ~rules:[job_rule ~changes:changeset_octez ()]
    ~dependencies:
      (Dependent
         [Job job_build_x86_64_release; Job job_build_x86_64_exp_dev_extra])
    ~before_script:(before_script ~source_version:true ~eval_opam:true [])
    ["dune build @runtest_rejections"]
  |> job_external

let changeset_script_snapshot_alpha_and_link =
  [
    "src/proto_alpha/**/*";
    ".gitlab/**/*";
    ".gitlab-ci.yml";
    "scripts/snapshot_alpha_and_link.sh";
    "scripts/snapshot_alpha.sh";
    "scripts/user_activated_upgrade.sh";
  ]

let job_oc_script_snapshot_alpha_and_link : tezos_job =
  job
    ~__POS__
    ~name:"oc.script:snapshot_alpha_and_link"
    ~stage:Stages.test
    ~image:Images.runtime_build_dependencies
    ~rules:
      [
        job_rule
          ~if_:Rules.merge_request
          ~changes:changeset_script_snapshot_alpha_and_link
          ();
      ]
      (* Note: this job actually probably doesn't need the oc.build_x86_64 job
         to have finished, but we don't want to start before oc.build_x86_64 has finished either.
         However, when oc.build_x86_64-* don't exist, we don't need to wait for them. *)
    ~dependencies:
      (Dependent
         [
           Optional job_trigger;
           Optional job_build_x86_64_release;
           Optional job_build_x86_64_exp_dev_extra;
         ])
    ~before_script:
      (before_script
         ~take_ownership:true
         ~source_version:true
         ~eval_opam:true
         [])
    ["./.gitlab/ci/jobs/test/script:snapshot_alpha_and_link.sh"]
  |> job_external

let job_oc_script_test_gen_genesis : tezos_job =
  job
    ~__POS__
    ~name:"oc.script:test-gen-genesis"
    ~stage:Stages.test
    ~image:Images.runtime_build_dependencies
    ~rules:[job_rule ~changes:changeset_octez ()]
    ~dependencies:(Dependent [Optional job_trigger])
    ~before_script:(before_script ~eval_opam:true ["cd scripts/gen-genesis"])
    ["dune build gen_genesis.exe"]
  |> job_external

let job_oc_script_test_release_versions : tezos_job =
  job
    ~__POS__
    ~name:"oc.script:test_release_versions"
    ~stage:Stages.test
    ~image:Images.runtime_build_dependencies
    ~rules:[job_rule ~changes:changeset_octez ()]
    ~dependencies:
      (Dependent
         [Job job_build_x86_64_release; Job job_build_x86_64_exp_dev_extra])
    ~before_script:
      (before_script
         ~take_ownership:true
         ~source_version:true
         ~eval_opam:true
         [])
    ["./scripts/test_release_version.sh"]
  |> job_external

let changeset_script_b58_prefix =
  [
    "scripts/b58_prefix/b58_prefix.py";
    "scripts/b58_prefix/test_b58_prefix.py";
    ".gitlab/**/*";
    ".gitlab-ci.yml";
  ]

let job_oc_script_b58_prefix =
  job
    ~__POS__
    ~name:"oc.script:b58_prefix"
    ~stage:Stages.test
      (* Requires Python. Can be changed to a python image, but using
         the build docker image to keep in sync with the python
         version used for the tests *)
    ~image:Images.runtime_build_test_dependencies
    ~rules:[job_rule ~changes:changeset_script_b58_prefix ()]
    ~dependencies:(Dependent [Optional job_trigger])
    ~before_script:
      (before_script ~source_version:true ~init_python_venv:true [])
    [
      "poetry run pylint scripts/b58_prefix/b58_prefix.py \
       --disable=missing-docstring --disable=invalid-name";
      "poetry run pytest scripts/b58_prefix/test_b58_prefix.py";
    ]
  |> job_external

let changeset_test_liquidity_baking_scripts =
  [
    "src/**/*";
    "scripts/ci/test_liquidity_baking_scripts.sh";
    "scripts/check-liquidity-baking-scripts.sh";
    ".gitlab/**/*";
    ".gitlab-ci.yml";
  ]

let job_oc_test_liquidity_baking_scripts : tezos_job =
  job
    ~__POS__
    ~name:"oc.test-liquidity-baking-scripts"
    ~stage:Stages.test
    ~image:Images.runtime_build_dependencies
    ~rules:[job_rule ~changes:changeset_test_liquidity_baking_scripts ()]
    ~dependencies:
      (Dependent
         [
           Artifacts job_build_x86_64_release;
           Artifacts job_build_x86_64_exp_dev_extra;
         ])
    ~before_script:(before_script ~source_version:true ~eval_opam:true [])
    ["./scripts/ci/test_liquidity_baking_scripts.sh"]
  |> job_external

let jobs_tezt =
  let dependencies =
    Dependent
      [
        Artifacts job_select_tezts;
        Artifacts job_build_x86_64_release;
        Artifacts job_build_x86_64_exp_dev_extra;
        Artifacts job_build_kernels;
        Artifacts job_tezt_fetch_records;
      ]
  in
  let rules = [job_rule ~changes:changeset_octez ()] in
  let coverage_expiry = Days 3 in
  let tezt : tezos_job =
    job_tezt
      ~__POS__
      ~name:"tezt"
      ~tezt_tests:(tezt_tests [])
      ~tezt_parallel:3
      ~parallel:60
      ~rules
      ~dependencies
      ()
    |> enable_coverage_output_artifact ~expire_in:coverage_expiry
  in
  let tezt_memory_4k : tezos_job =
    job_tezt
      ~__POS__
      ~name:"tezt-memory-4k"
      ~tezt_tests:(tezt_tests ["memory_4k"])
      ~tezt_variant:"-memory_4k"
      ~parallel:4
      ~dependencies
      ~rules
      ()
    |> enable_coverage_output_artifact ~expire_in:coverage_expiry
  in

  let tezt_memory_3k : tezos_job =
    job_tezt
      ~__POS__
      ~name:"tezt-memory-3k"
      ~tezt_tests:(tezt_tests ["memory_3k"])
      ~tezt_variant:"-memory_3k"
      ~dependencies
      ~rules
      ()
    |> enable_coverage_output_artifact ~expire_in:coverage_expiry
  in
  let tezt_time_sensitive : tezos_job =
    (* the following tests are executed with [~tezt_parallel:1] to ensure
       that other tests do not affect their executions. However, these
       tests are not particularly cpu/memory-intensive hence they do not
       need to run on a particular machine contrary to performance
       regression tests. *)
    job_tezt
      ~__POS__
      ~name:"tezt-time-sensitive"
      ~tezt_tests:(tezt_tests ["time_sensitive"])
      ~tezt_variant:"-time_sensitive"
      ~dependencies
      ~rules
      ()
    |> enable_coverage_output_artifact ~expire_in:coverage_expiry
  in
  let tezt_static_binaries : tezos_job =
    job_tezt (* TODO: this job might as well run on [gcp_tezt] *)
      ~__POS__
      ~tags:["gcp"]
      ~name:"tezt:static-binaries"
      ~tezt_tests:(tezt_tests ["cli"])
      ~tezt_parallel:3
      ~retry:0
      ~dependencies:
        (Dependent
           [
             Artifacts job_select_tezts;
             Artifacts job_build_x86_64_exp_dev_extra;
             Artifacts job_static_x86_64_experimental;
             Artifacts job_tezt_fetch_records;
           ])
      ~rules
      ~before_script:(before_script ["mv octez-binaries/x86_64/octez-* ."])
      ()
  in
  jobs_external
    ~path:"test/tezt.yml"
    [
      tezt;
      tezt_memory_4k;
      tezt_memory_3k;
      tezt_time_sensitive;
      tezt_static_binaries;
    ]

let changeset_test_kernels =
  [
    ".gitlab-ci.yml";
    (* Run if the [rust-toolchain] image is updated *)
    "images/**/*";
    "kernels.mk";
    "src/kernel_*/**/*";
    ".gitlab/**/*";
    ".gitlab-ci.yml";
  ]

let job_test_kernels ?rules ~__POS__ ~job_docker_rust_toolchain () : tezos_job =
  job
    ?rules
    ~__POS__
    ~name:"test_kernels"
    ~image:Images.rust_toolchain
    ~stage:Stages.test
    ~dependencies:(Dependent [Artifacts job_docker_rust_toolchain])
    ["make -f kernels.mk check"; "make -f kernels.mk test"]
    ~cache:[{key = "kernels"; paths = ["cargo/"]}]
  |> enable_kernels

let job_test_kernels : tezos_job =
  job_test_kernels
    ~__POS__
    ~rules:[job_rule ~changes:changeset_test_kernels ()]
    ~job_docker_rust_toolchain:job_docker_rust_toolchain_before_merging
    ()
  |> job_external

let changeset_test_etherlink_kernel =
  [
    (* Run if the [rust-toolchain] image is updated *)
    "images/**/*";
    "etherlink.mk";
    "etherlink/kernel_evm/**/*";
    "src/kernel_sdk/**/*";
    ".gitlab/**/*";
    ".gitlab-ci.yml";
  ]

let job_test_etherlink_kernel ?rules ~__POS__ ~job_docker_rust_toolchain () :
    tezos_job =
  job
    ?rules
    ~__POS__
    ~name:"test_etherlink_kernel"
    ~image:Images.rust_toolchain
    ~stage:Stages.test
    ~dependencies:(Dependent [Artifacts job_docker_rust_toolchain])
    ["make -f etherlink.mk check"; "make -f etherlink.mk test"]
    ~cache:[{key = "kernels"; paths = ["cargo/"]}]
  |> enable_kernels

let _job_test_etherlink_kernel_before_merging : tezos_job =
  job_test_etherlink_kernel
    ~__POS__
    ~rules:[job_rule ~changes:changeset_test_etherlink_kernel ()]
    ~job_docker_rust_toolchain:job_docker_rust_toolchain_before_merging
    ()
  |> job_external ~filename_suffix:"before_merging"

let job_test_etherlink_kernel_schedule_extended_test : tezos_job =
  job_test_etherlink_kernel
    ~__POS__
    ~job_docker_rust_toolchain:job_docker_rust_toolchain_other
    ()
  |> job_external ~filename_suffix:"schedule_extended_test"

let changeset_test_evm_compatibility =
  [
    (* Run if the [rust-toolchain] image is updated *)
    "images/**/*";
    "etherlink.mk";
    "etherlink/kernel_evm/evm_execution/**/*";
    "etherlink/kernel_evm/evm_evaluation/**/*";
    ".gitlab/**/*";
    ".gitlab-ci.yml";
  ]

let job_test_evm_compatibility ?rules ~__POS__ ~job_docker_rust_toolchain () :
    tezos_job =
  job
    ?rules
    ~__POS__
    ~name:"test_evm_compatibility"
    ~image:Images.rust_toolchain
    ~stage:Stages.test
    ~dependencies:(Dependent [Artifacts job_docker_rust_toolchain])
    [
      "make -f etherlink.mk EVM_EVALUATION_FEATURES=disable-file-logs \
       evm-evaluation-assessor";
      "git clone --depth 1 --branch v13 https://github.com/ethereum/tests \
       ethereum_tests";
      "./evm-evaluation-assessor --eth-tests ./ethereum_tests/ --resources \
       ./etherlink/kernel_evm/evm_evaluation/resources/ -c";
    ]
    ~cache:[{key = "kernels"; paths = ["cargo/"]}]
  |> enable_kernels

let job_test_evm_compatibility : tezos_job =
  job_test_evm_compatibility
    ~__POS__
      (* TODO: change-conditional rules don't make sense in the scheduled pipeline and will be removed in the next commit *)
    ~rules:[job_rule ~changes:changeset_test_evm_compatibility ()]
    ~job_docker_rust_toolchain:job_docker_rust_toolchain_before_merging
    ()
  |> job_external

let changeset_test_risc_v_kernels =
  [
    (* Run if the [rust-toolchain] image is updated *)
    "images/**/*";
    "src/kernel_sdk/**/*";
    (* Note: the following line is redundant w.r.t. the one that follows *)
    "src/risc_v/Makefile";
    "src/risc_v/**/*";
    ".gitlab/**/*";
    ".gitlab-ci.yml";
  ]

let job_test_risc_v_kernels ?rules ~__POS__ ~job_docker_rust_toolchain () :
    tezos_job =
  job
    ?rules
    ~__POS__
    ~name:"test_risc_v_kernels"
    ~image:Images.rust_toolchain
    ~stage:Stages.test
    ~dependencies:(Dependent [Artifacts job_docker_rust_toolchain])
    ["make -C src/risc_v check"; "make -C src/risc_v test"]
    ~cache:[{key = "kernels"; paths = ["cargo/"]}]
  |> enable_kernels

let _job_test_risc_v_kernels_before_merging : tezos_job =
  job_test_risc_v_kernels
    ~__POS__
    ~rules:[job_rule ~changes:changeset_test_risc_v_kernels ()]
    ~job_docker_rust_toolchain:job_docker_rust_toolchain_before_merging
    ()
  |> job_external ~filename_suffix:"before_merging"

let job_test_risc_v_kernels_schedule_extended_test : tezos_job =
  job_test_risc_v_kernels
    ~__POS__
    ~job_docker_rust_toolchain:job_docker_rust_toolchain_other
    ()
  |> job_external ~filename_suffix:"schedule_extended_test"

(* This job fetches coverage files by precedent test stage. It creates
   the html, summary and cobertura reports. It also provide a coverage %
   for the merge request. *)
let _job_unified_coverage_before_merging : tezos_job =
  let dependencies = List.rev !jobs_with_coverage_output in
  job
    ~__POS__
    ~image:Images.runtime_e2etest_dependencies
    ~name:"oc.unified_coverage"
    ~stage:Stages.test_coverage
    ~coverage:"/Coverage: ([^%]+%)/"
    ~rules:
      [
        job_rule ~if_:Rules.triggered_by_marge_bot ~when_:Never ();
        job_rule ~changes:changeset_octez ();
      ]
    ~variables:
      [
        (* This inhibites the Makefile's opam version check, which
           this job's opam-less image
           ([runtime_e2etest_dependencies]) cannot pass. *)
        ("TEZOS_WITHOUT_OPAM", "true");
      ]
    ~dependencies:(Staged dependencies)
    (* On the development branches, we compute coverage.
       TODO: https://gitlab.com/tezos/tezos/-/issues/6173
       We propagate the exit code to temporarily allow corrupted coverage files. *)
    ["./scripts/ci/report_coverage.sh || exit $?"]
    ~allow_failure:(With_exit_codes [64])
  |> enable_coverage_location |> enable_coverage_report
  |> job_external ~directory:"coverage" ~filename_suffix:"before_merging"

(* Register pipelines types. Pipelines types are used to generate
   workflow rules and includes of the files where the jobs of the
   pipeline is defined. At the moment, all these pipelines are defined
   manually in .yml, but will eventually be generated. *)
let () =
  (* Matches release tags, e.g. [v1.2.3] or [v1.2.3-rc4]. *)
  let release_tag_re = "/^v\\d+\\.\\d+(?:\\-rc\\d+)?$/" in
  (* Matches beta release tags, e.g. [v1.2.3-beta5]. *)
  let beta_release_tag_re = "/^v\\d+\\.\\d+\\-beta\\d*$/" in
  let open Rules in
  let open Pipeline in
  (* Matches either release tags or beta release tags, e.g. [v1.2.3],
     [v1.2.3-rc4] or [v1.2.3-beta5]. *)
  let has_any_release_tag =
    If.(has_tag_match release_tag_re || has_tag_match beta_release_tag_re)
  in
  let has_non_release_tag =
    If.(Predefined_vars.ci_commit_tag != null && not has_any_release_tag)
  in
  register "before_merging" If.(on_tezos_namespace && merge_request) ;
  register
    "latest_release"
    ~jobs:[job_docker_promote_to_latest ~ci_docker_hub:true]
    If.(on_tezos_namespace && push && on_branch "latest-release") ;
  register
    "latest_release_test"
    If.(not_on_tezos_namespace && push && on_branch "latest-release-test")
    ~jobs:[job_docker_promote_to_latest ~ci_docker_hub:false] ;
  register
    "master_branch"
    If.(on_tezos_namespace && push && on_branch "master")
    ~jobs:
      (let job_docker_rust_toolchain =
         job_docker_rust_toolchain
           ~__POS__
           ~rules:[job_rule ~when_:Always ()]
           ()
       in
       let job_docker_amd64_experimental : tezos_job =
         job_docker_build
           ~__POS__
           ~dependencies:(Dependent [Artifacts job_docker_rust_toolchain])
           ~rules:rules_octez_docker_changes_or_master
           ~arch:Amd64
           Experimental
       in
       let job_docker_arm64_experimental : tezos_job =
         job_docker_build
           ~__POS__
           ~dependencies:(Dependent [Artifacts job_docker_rust_toolchain])
           ~rules:rules_octez_docker_changes_or_master
           ~arch:Arm64
           Experimental
       in
       let job_docker_merge_manifests =
         job_docker_merge_manifests
           ~__POS__
           ~ci_docker_hub:true
             (* TODO: In theory, actually uses either release or
                experimental variant of docker jobs depending on
                pipeline. In practice, this does not matter as these jobs
                have the same name in the generated files
                ([oc.build:ARCH]). However, when the merge_manifest jobs
                are created directly in the appropriate pipeline, the
                correcty variant must be used. *)
           ~job_docker_amd64:job_docker_amd64_experimental
           ~job_docker_arm64:job_docker_arm64_experimental
       in
       let job_static_arm64 =
         job_build_static_binaries
           ~__POS__
           ~arch:Arm64
           ~rules:[job_rule ~when_:Always ()]
           ()
       in
       let job_static_x86_64 =
         job_build_static_binaries
           ~__POS__
           ~arch:Amd64
             (* TODO: this job doesn't actually need trigger and there is no
                need to set it optional since we know this job is only on the master branch. *)
           ~needs_trigger:true
           ~rules:[job_rule ~when_:Always ()]
           ()
       in
       let job_unified_coverage_default : tezos_job =
         job
           ~__POS__
           ~image:Images.runtime_build_test_dependencies
           ~name:"oc.unified_coverage"
           ~stage:Stages.test_coverage
           ~variables:
             [
               ("PROJECT", Predefined_vars.(show ci_project_path));
               ("DEFAULT_BRANCH", Predefined_vars.(show ci_commit_sha));
             ]
           ~allow_failure:Yes
           ~before_script:
             ((* sets COVERAGE_OUTPUT *)
              before_script ~source_version:true [])
           ~when_:Always
           ~coverage:"/Coverage: ([^%]+%)/"
           [
             (* On the project default branch, we fetch coverage from the last merged MR *)
             "mkdir -p _coverage_report";
             "dune exec scripts/ci/download_coverage/download.exe -- -a \
              from=last-merged-pipeline --info --log-file \
              _coverage_report/download_coverage.log";
             "./scripts/ci/report_coverage.sh";
           ]
         |> enable_coverage_location |> enable_coverage_report
       in
       let job_publish_documentation : tezos_job =
         job
           ~__POS__
           ~name:"publish:documentation"
           ~image:Images.runtime_build_test_dependencies
           ~stage:Stages.doc
           ~dependencies:(Dependent [])
           ~before_script:
             (before_script
                ~eval_opam:true
                  (* Load the environment poetry previously created in the docker image.
                     Give access to the Python dependencies/executables. *)
                ~init_python_venv:true
                [
                  {|echo "${CI_PK_GITLAB_DOC}" > ~/.ssh/id_ed25519|};
                  {|echo "${CI_KH}" > ~/.ssh/known_hosts|};
                  {|chmod 400 ~/.ssh/id_ed25519|};
                ])
           ~interruptible:false
           ~rules:[job_rule ~changes:changeset_octez_docs ~when_:On_success ()]
           ["./scripts/ci/doc_publish.sh"]
       in
       (* Smart Rollup: Kernel SDK

          See [src/kernel_sdk/RELEASE.md] for more information. *)
       let job_publish_kernel_sdk : tezos_job =
         job
           ~__POS__
           ~name:"publish_kernel_sdk"
           ~image:Images.rust_toolchain
           ~stage:Stages.manual
           ~rules:
             [
               (* This job is in the last stage {!Stages.manual} so we
                  can disallow failure without blocking the pipeline.
                  Furthermore, unlike other manual jobs, this is not
                  an "optional" job for which failures are
                  tolerated. *)
               job_rule ~when_:Manual ~allow_failure:No ();
             ]
           ~allow_failure:Yes
           ~dependencies:(Dependent [Artifacts job_docker_rust_toolchain])
           ~interruptible:false
           ~variables:
             [("CARGO_HOME", Predefined_vars.(show ci_project_dir) // "cargo")]
           ~cache:[{key = "kernels"; paths = ["cargo/"]}]
           [
             "make -f kernels.mk publish-sdk-deps";
             (* Manually set SSL_CERT_DIR as default setting points to empty dir *)
             "SSL_CERT_DIR=/etc/ssl/certs CC=clang make -f kernels.mk \
              publish-sdk";
           ]
       in
       [
         (* Stage: build *)
         job_docker_rust_toolchain;
         job_static_x86_64;
         job_static_arm64;
         job_build_arm64_release;
         job_build_arm64_exp_dev_extra;
         job_docker_amd64_experimental;
         job_docker_arm64_experimental;
         (* Stage: test_coverage *)
         job_unified_coverage_default;
         (* Stage: doc *)
         job_publish_documentation;
         (* Stage: prepare_release *)
         job_docker_merge_manifests;
         (* Stage: manual *)
         job_publish_kernel_sdk;
       ]) ;
  register
    "release_tag"
    If.(on_tezos_namespace && push && has_tag_match release_tag_re)
    ~jobs:(release_tag_pipeline Release_tag) ;
  register
    "beta_release_tag"
    If.(on_tezos_namespace && push && has_tag_match beta_release_tag_re)
    ~jobs:(release_tag_pipeline Beta_release_tag) ;
  register
    "release_tag_test"
    If.(not_on_tezos_namespace && push && has_any_release_tag)
    ~jobs:(release_tag_pipeline ~test:true Release_tag) ;
  register
    "non_release_tag"
    If.(on_tezos_namespace && push && has_non_release_tag)
    ~jobs:(release_tag_pipeline Non_release_tag) ;
  register
    "non_release_tag_test"
    If.(not_on_tezos_namespace && push && has_non_release_tag)
    ~jobs:(release_tag_pipeline ~test:true Non_release_tag) ;
  register
    "schedule_extended_test"
    schedule_extended_tests
    ~jobs:
      (let sanity =
         [job_sanity_ci; job_docker_hadolint_schedule_extended_tests]
       in
       let build =
         [
           job_build_arm64_exp_dev_extra;
           job_build_arm64_release;
           (* Check that binary packages build *)
           job_build_rpm_amd64;
           job_build_dpkg_amd64;
           job_select_tezts;
           job_docker_rust_toolchain_other;
           job_docker_client_libs_dependencies_other;
           job_build_x86_64_exp_dev_extra;
           job_build_x86_64_release;
           job_build_kernels;
           job_tezt_fetch_records;
           job_ocaml_check;
           job_static_x86_64_experimental;
         ]
       in
       let packaging = job_opam_prepare :: jobs_opam_package in
       let test =
         jobs_install_octez @ jobs_unit_tests @ jobs_tezt
         @ [
             job_tezt_flaky_schedule_extended_test;
             job_tezt_slow_schedule_extended_test;
             job_kaitai_checks;
             job_kaitai_e2e_checks;
             job_oc_check_lift_limits_patch;
             job_oc_misc_checks_schedule_extended_test;
             job_misc_opam_checks;
             job_semgrep;
             job_oc_integration_compiler_rejections;
             job_oc_script_snapshot_alpha_and_link;
             job_oc_script_test_gen_genesis;
             job_oc_script_test_release_versions;
             job_oc_script_b58_prefix;
             job_oc_test_liquidity_baking_scripts;
             job_test_kernels;
             job_test_etherlink_kernel_schedule_extended_test;
             job_test_evm_compatibility;
             job_test_risc_v_kernels_schedule_extended_test;
           ]
       in
       let doc =
         jobs_documentation @ jobs_install_python
         @ [job_documentation_linkcheck_before_merging_scheduled]
       in
       sanity @ build @ packaging @ test @ doc)

(* Split pipelines and writes image templates *)
let config () =
  (* Split pipelines types into workflow and includes *)
  let workflow, includes = Pipeline.workflow_includes () in
  (* Write image templates.

     This is a temporary stop-gap and only necessary for jobs that are
     not define in OCaml. Once all jobs have been migrated, this can
     be removed. *)
  let image_templates_include =
    let filename = ".gitlab/ci/jobs/shared/images.yml" in
    let image_template (name, image_path) : string * Yaml.value =
      let name = ".image_template__" ^ name in
      (name, `O [("image", `String (Image.name image_path))])
    in
    let config : Yaml.value = `O (List.map image_template (Image.all ())) in
    Base.write_yaml ~header:Tezos_ci.header filename config ;
    {local = filename; rules = []}
  in
  let includes =
    image_templates_include
    :: {local = ".gitlab/ci/jobs/shared/templates.yml"; rules = []}
    :: includes
  in
  Pipeline.write () ;
  [
    Workflow workflow;
    Default default;
    Variables variables;
    Stages (Stage.to_string_list ());
    Job job_dummy;
    Include includes;
  ]

let () =
  (* If argument --verbose is set, then log generation info.
     If argument --inline-source, then print generation info in yml files. *)
  let filename = Base.(project_root // ".gitlab-ci.yml") in
  To_yaml.to_file ~header:Tezos_ci.header ~filename (config ())
