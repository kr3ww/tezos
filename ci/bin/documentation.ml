(*****************************************************************************)
(*                                                                           *)
(* SPDX-License-Identifier: MIT                                              *)
(* Copyright (c) 2025 Nomadic Labs. <contact@nomadic-labs.com>               *)
(*                                                                           *)
(*****************************************************************************)

(* TODO write doc *)

open Gitlab_ci.Util
open Tezos_ci
open Common

let mk_artifact_dependencies ?(dependencies = Dependent []) jobs =
  List.fold_right
    (fun job dependencies ->
      dependencies_add_artifact_dependency dependencies job)
    jobs
    dependencies

(** Create an odoc job.

      The job will build the target [odoc] (resp. [odoc-lite]) in the
      directory [docs] if lite is [false] (resp. [true]), which is the
      default.

      This job is one of the prerequisites to {!job_build_all}. *)
let job_odoc ?(lite = false) ?rules ?dependencies () : tezos_job =
  let target = if lite then "odoc-lite" else "odoc" in
  job
    ~__POS__
    ~name:"documentation:odoc"
    ~image:Images.CI.test
    ~stage:Stages.build
    ?dependencies
    ?rules
    ~before_script:(before_script ~eval_opam:true [])
    ~artifacts:
      (artifacts
         ~when_:Always
         ~expire_in:(Duration (Hours 1))
         (* Path must be terminated with / to expose artifact (gitlab-org/gitlab#/36706) *)
         ["docs/_build/api/odoc/"; "docs/odoc.log"])
    [
      "export OPAMFETCH='wget'";
      "opam remote add default https://opam.ocaml.org/";
      "opam repo add archive \
       git+https://github.com/ocaml/opam-repository-archive";
      "opam update";
      "opam install --yes odoc.2.4.4";
      "make -C docs " ^ target;
    ]
  |> enable_cargo_cache |> enable_sccache

(** Create the manuals job.

      This job builds the command-line interface manuals (i.e [man])
      of octez binaries, for inclusion in the documentation.

      This job is one of the prerequisites to {!job_build_all}. *)
let job_manuals ?rules ?dependencies ~use_static_executables () : tezos_job =
  job
    ~__POS__
    ~name:"documentation:manuals"
    ~image:Images.CI.test
    ~stage:Stages.build
    ?dependencies
    ?rules
    ~before_script:(before_script ~eval_opam:true [])
    ~artifacts:
      (artifacts
         ~expire_in:(Duration (Weeks 1))
         [
           "docs/*/octez-*.html";
           "docs/api/octez-*.txt";
           "docs/developer/metrics.csv";
           "docs/developer/rollup_metrics.csv";
           "docs/user/node-config.json";
         ])
    (if use_static_executables then
       ["scripts/ci/documentation:manuals_static.sh"]
     else ["make -C docs -j octez-gen"])

(** Create the docgen job.

      This job builds various generated reference material, for
      inclusion in the documentation. This includes the RPC, P2p and
      error reference.

      This job is one of the prerequisites to {!job_build_all}. *)
let job_docgen ?rules ?dependencies () : tezos_job =
  job
    ~__POS__
    ~name:"documentation:docgen"
    ~image:Images.CI.test
    ~stage:Stages.build
    ?dependencies
    ?rules
    ~before_script:(before_script ~eval_opam:true [])
    ~artifacts:
      (artifacts
         ~expire_in:(Duration (Weeks 1))
         [
           "docs/alpha/rpc.rst";
           "docs/shell/rpc.rst";
           "docs/user/default-acl.json";
           "docs/api/errors.rst";
           "docs/shell/p2p_api.rst";
         ])
    ["make -C docs -j docexes-gen"]
  |> enable_cargo_cache |> enable_sccache

(** Create the [documentation:build_all] job.

      This jobs builds the RST sources in docs, which will include the
      the material from the prerequisite jobs: {!job_odoc},
      {!job_manuals}, {!job_docgen}, on whose artifacts the
      [documentation:build_all] job will depend. *)
let job_build_all ~job_odoc ~job_manuals ~job_docgen ?dependencies ?rules () :
    tezos_job =
  let dependencies =
    mk_artifact_dependencies ?dependencies [job_odoc; job_manuals; job_docgen]
  in
  job
    ~__POS__
    ~name:"documentation:build_all"
    ~image:Images.CI.test
    ~stage:Stages.build
    ~dependencies
    ?rules
    ~before_script:(before_script ~eval_opam:true ~init_python_venv:true [])
    ~artifacts:
      (artifacts
         ~expose_as:"Documentation - excluding old protocols"
         ~expire_in:(Duration (Weeks 1))
         (* Path must be terminated with / to expose artifact (gitlab-org/gitlab#/36706) *)
         ["docs/_build/"])
    ["make -C docs -j sphinx"; "make -C docs -j _build/octezdoc.txt"]

(** Create a [documentation:linkcheck] job. *)
let job_linkcheck ~job_manuals ~job_docgen ~job_build_all ?dependencies ?rules
    () : tezos_job =
  let dependencies =
    mk_artifact_dependencies
      ?dependencies
      [job_manuals; job_docgen; job_build_all]
  in
  job
    ~__POS__
    ~name:"documentation:linkcheck"
    ~image:Images.CI.test
    ~stage:Stages.test
    ~dependencies
      (* Warning: the [documentation:linkcheck] job must have at least the same
         restrictions in the rules as [documentation:build_all], otherwise the CI
         may complain that [documentation:linkcheck] depends on [documentation:build_all]
         which does not exist. *)
    ?rules
    ~allow_failure:Yes
    ~before_script:
      (before_script
         ~source_version:true
         ~eval_opam:true
         ~init_python_venv:true
         [])
    ["make -C docs redirectcheck"; "make -C docs linkcheck"]

(** Create a [publish:documentation] job.

      This job, for inclusion on [master_branch] pipelines, publishes
      built documentation received as artifact from a {!job_build_all}
      to [tezos.gitlab.io]. *)
let job_publish_documentation ~job_build_all ?dependencies ?rules () : tezos_job
    =
  let dependencies = mk_artifact_dependencies ?dependencies [job_build_all] in
  job
    ~__POS__
    ~name:"documentation:publish"
    ~image:Images.CI.test
    ~stage:Stages.publish
    ~dependencies
    ~before_script:
      (before_script
         ~eval_opam:true
           (* Load the environment poetry previously created in the docker image.
              Give access to the Python dependencies/executables. *)
         ~init_python_venv:true
         (* [CI_PK_GITLAB_DOC] and [CI_KH] are set in the projects
            GitLab setting and are only available on protected
            refs. [CI_PK_GITLAB_DOC] contains the private key used
            as deploy key for the Octez documentation on
            [tezos.gitlab.io]. [CI_KH] contains the host key of
            [gitlab.com], which is not really a secret (it's
            public!). *)
         [
           {|echo "${CI_PK_GITLAB_DOC}" > ~/.ssh/id_ed25519|};
           {|echo "${CI_KH}" > ~/.ssh/known_hosts|};
           {|chmod 400 ~/.ssh/id_ed25519|};
         ])
    ~interruptible:false
    ?rules
    ["./scripts/ci/doc_publish.sh"]
  |> enable_cargo_cache |> enable_sccache

(* TODO make

   1) let jobs_before_merging
   2) what about scheduled_extended_test? keep it for now, but at some point should be either
   - moved to its own scheduled testing pipeline
   - removed completely (if testing to bookworm is enough)
   3) make a mli that exposes only list of jobs for pipelines
*)

let jobs_schedule_documentation job_build_octez_executables : tezos_job list =
  let dependencies = Dependent [] in
  let job_odoc = job_odoc ~dependencies () in
  let job_manuals =
    job_manuals
      ~dependencies:(Dependent [Artifacts job_build_octez_executables])
      ~use_static_executables:true
      ()
  in
  let job_docgen = job_docgen ~dependencies () in
  let job_build_all = job_build_all ~job_odoc ~job_manuals ~job_docgen () in
  let job_publish_documentation : tezos_job =
    job_publish_documentation ~job_build_all ()
  in
  [
    Tezos_ci.job_datadog_pipeline_trace;
    job_build_octez_executables;
    job_odoc;
    job_manuals;
    job_docgen;
    job_build_all;
    job_publish_documentation;
  ]
  |> List.map (with_interruptible false)
