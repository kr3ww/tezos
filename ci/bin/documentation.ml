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

(* Creates a job that tests installation of the python environment in [image] *)
(*
let job_install_python ~__POS__ ~name ~image ~project ~branch =
  job
    ~__POS__
    ~name
    ~image
    ~stage:Stages.test
    ~dependencies:dependencies_needs_start
    ~rules:
      (make_rules
         ~changes:
           (Changeset.make
              [
                "docs/developer/install-python-debian-ubuntu.sh";
                "pyproject.toml";
                "poetry.lock";
              ])
         ~manual:Yes
         ~label:"ci--docs"
         ())
    [sf "./docs/developer/install-python-debian-ubuntu.sh %s %s" project branch]

(*      let jobs_documentation_before_merging = *)

(*       needs from code_verification.ml: *)

let rules = make_rules ~changes:changeset_octez_docs ~label:"ci--docs" ()

let dependencies = dependencies_needs_start

(* Short-cut for jobs that have no dependencies except [job_start] on
   [Before_merging] pipelines. These jobs must also depend on all
   jobs in the stage [sanity], such that they do not run if this
   stage does not succeed. Since some sanity jobs are conditional,
   we make these dependencies optional. *)
let dependencies_needs_start =
  make_dependencies
    ~before_merging:(fun job_start -> Dependent [Job job_start])
    ~schedule_extended_test:(fun () -> Staged [])


let make_rules ?label ?changes ?(manual = No) ?(dependent = false)
      ?(final_pipeline_disable = false) () =
    match pipeline_type with
    | Schedule_extended_test ->
        (* The scheduled pipeline always runs all jobs unconditionally
           -- unless they are dependent on a previous job (which is
           not [job_start] defined below), in the pipeline. *)
        [job_rule ~when_:(if dependent then On_success else Always) ()]
    | Before_merging | Merge_train -> (
        (* MR labels can be used to force tests to run. *)
        (if final_pipeline_disable then
           [job_rule ~if_:Rules.is_final_pipeline ~when_:Never ()]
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
        (* It can be relevant to start some jobs manually. *)
        @
        match manual with
        | No -> []
        | Yes -> [job_rule ~when_:Manual ()]
        | On_changes changes ->
        [job_rule ~when_:Manual ~changes:(Changeset.encode changes) ()])

 *)

(* TODO rename schedule_documentation as schedule_publish_documentation? *)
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
