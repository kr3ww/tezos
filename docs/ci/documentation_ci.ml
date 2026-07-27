(*****************************************************************************)
(*                                                                           *)
(* SPDX-License-Identifier: MIT                                              *)
(* Copyright (c) 2025 Nomadic Labs. <contact@nomadic-labs.com>               *)
(*                                                                           *)
(*****************************************************************************)

module Files = struct
  let rst = ["**/*.rst"]

  let python_install_script =
    [
      "docs/developer/install-python-debian-ubuntu.sh";
      "pyproject.toml";
      "poetry.lock";
    ]

  (* Copied from changeset_octez_docs in common.ml,
     which will be removed once all documentation jobs are migrated to Cacio.
     In particular, the TODO was copy-pasted as-is, it does not come from this MR. *)
  let odoc =
    [
      (* TODO: refine scripts. *)
      "scripts/**/*/";
      "script-inputs/**/*/";
      "src/**/*.ml*";
      "tezt/**/*.ml*";
      "brassaia/**/*.ml*";
      "irmin/**/*.ml*";
      "etherlink/**/*.ml*";
      "data-encoding/**/*.ml*";
      "vendors/**/*.ml*";
      "dune";
      "dune-project";
      "dune-workspace";
      "**/*.rst";
      (* Nota: stays as it is, many non-rst files in this folder *)
      "docs/**/*";
      "grafazos/doc/**/*";
    ]

  let all = rst @ python_install_script @ odoc
end

module CI = Cacio.Make (struct
  let name = "documentation"

  let paths = Files.all
end)

let job_rst_check =
  CI.job
    "rst-check"
    ~__POS__
    ~image:Tezos_ci.Images.CI.test_master
    ~stage:Test
    ~description:"Check ReStructured Text files."
    ~only_if_changed:Files.rst
    ~script:[". $HOME/.venv/bin/activate"; "make --silent -C docs sphinx-check"]

let job_install_python =
  Cacio.parameterize @@ fun os_distribution ->
  Cacio.parameterize @@ fun branch ->
  let os_distribution_name, image =
    let open Tezos_ci in
    match os_distribution with
    | `ubuntu_22_04 -> ("22_04", Images.Base_images.ubuntu_22_04)
    | `ubuntu_24_04 -> ("24_04", Images.Base_images.ubuntu_24_04)
    | `debian_trixie -> ("trixie", Images.Base_images.debian_trixie)
  in
  let project, branch =
    match branch with
    | `master -> ("tezos/tezos", "master")
    | `current_branch ->
        ( "${CI_MERGE_REQUEST_SOURCE_PROJECT_PATH:-tezos/tezos}",
          "${CI_MERGE_REQUEST_SOURCE_BRANCH_NAME:-master}" )
  in
  CI.job
    ("install_python_" ^ os_distribution_name)
    ~__POS__
    ~image
    ~stage:Test
    ~description:
      "Check that the Python installation script from the documentation \
       actually work."
    ~only_if_changed:Files.python_install_script
    ~force_if_label:["ci--docs"]
    ~script:
      [
        sf
          "./docs/developer/install-python-debian-ubuntu.sh %s %s"
          project
          branch;
      ]

let job_odoc =
  Cacio.parameterize @@ fun mode ->
  let target = match mode with `lite -> "odoc-lite" | `full -> "odoc" in
  CI.job
    "odoc"
    ~__POS__
    ~image:Tezos_ci.Images.CI.test
    ~stage:Build
    ~description:
      ("Build the documentation of our OCaml libraries (make -C docs " ^ target
     ^ ").")
    ~cpu:Tezos_ci.Runner.CPU.Very_high
    ~only_if_changed:Files.odoc
    ~force_if_label:["ci--docs"]
    ~artifacts:
      (Gitlab_ci.Util.artifacts
         ~when_:Always
         ~expire_in:(Duration (Hours 4))
         (* Path must be terminated with / to expose artifact (gitlab-org/gitlab#/36706) *)
         ["docs/_build/api/odoc/"; "docs/odoc.log"])
    ~cargo_cache:true
    ~sccache:(Cacio.sccache ())
    ~script:["eval $(opam env)"; "make -C docs " ^ target]

let job_manuals =
  CI.job
    "manuals"
    ~__POS__
    ~image:Tezos_ci.Images.CI.test
    ~stage:Build
    ~description:
      "Build the command-line interface manuals (man pages) of Octez \
       executables."
    ~needs:
      [
        (Artifacts, Tezos_ci_jobs.Build.job_build_released Amd64);
        (Artifacts, Tezos_ci_jobs.Build.job_build_extra_dev Amd64);
      ]
    ~only_if_changed:Files.odoc
    ~force_if_label:["ci--docs"]
    ~artifacts:
      (Gitlab_ci.Util.artifacts
         ~expire_in:(Duration (Weeks 1))
         [
           "docs/*/octez-*.html";
           "docs/api/octez-*.txt";
           "docs/developer/metrics.csv";
           "docs/developer/rollup_metrics.csv";
           "docs/user/node-config.json";
         ])
    ~script:["eval $(opam env)"; "make -C docs -j octez-gen"]

let job_docgen =
  CI.job
    "docgen"
    ~__POS__
    ~image:Tezos_ci.Images.CI.test
    ~stage:Build
    ~description:
      "Build various generated reference material. This includes the RPC, P2P \
       and error reference."
    ~cpu:Tezos_ci.Runner.CPU.Very_high
    ~only_if_changed:Files.odoc
    ~force_if_label:["ci--docs"]
    ~artifacts:
      (Gitlab_ci.Util.artifacts
         ~expire_in:(Duration (Weeks 1))
         [
           "docs/alpha/rpc.rst";
           "docs/shell/rpc.rst";
           "docs/user/default-acl.json";
           "docs/api/errors.rst";
           "docs/shell/p2p_api.rst";
         ])
    ~cargo_cache:true
    ~sccache:(Cacio.sccache ())
    ~script:["eval $(opam env)"; "make -C docs -j docexes-gen"]

(* The documentation website is multi-version (see scripts/ci/doc_publish.sh
   for the layout). Some publication targets need values baked into the built
   HTML: the base URL of the tree the build is published under (canonical
   links, sitemap) and the URL of the switcher.json file that feeds the
   version dropdown (which differs between the production website and the
   staging bucket). Both have production defaults in docs/conf.py.

   The [`artifact] target is for builds that are reviewed through the GitLab
   artifact browser (merge request pipelines): the switcher URL points to a
   switcher.json generated inside the job's own artifacts (see
   scripts/ci/doc_artifact_switcher.sh), which is same-origin with the
   artifact pages, so the version dropdown works in the preview without any
   CORS configuration. *)
let build_target_variables = function
  | `prod_root -> []
  | `artifact ->
      [
        ( "OCTEZ_DOCS_SWITCHER_URL",
          "https://${CI_PROJECT_NAMESPACE}.gitlab.io/-/${CI_PROJECT_NAME}/-/jobs/${CI_JOB_ID}/artifacts/docs/_build/switcher.json"
        );
      ]
  | `prod_master ->
      [("OCTEZ_DOCS_BASEURL", "https://octez.tezos.com/docs/master/")]
  | `staging_root ->
      [
        ( "OCTEZ_DOCS_BASEURL",
          "https://release-page-test.nomadic-labs.com/docs/" );
        ( "OCTEZ_DOCS_SWITCHER_URL",
          "https://release-page-test.nomadic-labs.com/docs/switcher.json" );
      ]
  | `staging_master ->
      [
        ( "OCTEZ_DOCS_BASEURL",
          "https://release-page-test.nomadic-labs.com/docs/master/" );
        ( "OCTEZ_DOCS_SWITCHER_URL",
          "https://release-page-test.nomadic-labs.com/docs/switcher.json" );
      ]

let job_build_all =
  Cacio.parameterize @@ fun mode ->
  Cacio.parameterize @@ fun target ->
  CI.job
    "build_all"
    ~__POS__
    ~image:Tezos_ci.Images.CI.test
    ~stage:Build
    ~description:"Build the RSTs. Include material from previous build jobs."
    ~only_if_changed:Files.odoc
    ~force_if_label:["ci--docs"]
    ~variables:(build_target_variables target)
    ~needs:
      [
        (Artifacts, job_odoc mode);
        (Artifacts, job_manuals);
        (Artifacts, job_docgen);
      ]
    ~artifacts:
      (Gitlab_ci.Util.artifacts
         ~expose_as:"Documentation - excluding old protocols"
         ~expire_in:(Duration (Weeks 1))
         (* Path must be terminated with / to expose artifact (gitlab-org/gitlab#/36706) *)
         ["docs/_build/"])
    ~script:
      ([
         "eval $(opam env)";
         ". $HOME/.venv/bin/activate";
         "make -C docs -j sphinx";
         "make -C docs -j _build/octezdoc.txt";
       ]
      @
      match target with
      | `artifact -> ["./scripts/ci/doc_artifact_switcher.sh"]
      | _ -> [])

let job_linkcheck =
  Cacio.parameterize @@ fun mode ->
  CI.job
    "linkcheck"
    ~__POS__
    ~image:Tezos_ci.Images.CI.test
    ~stage:Test
    ~description:"Check links in the documentation."
    ~only_if_changed:Files.odoc
    ~force_if_label:["ci--docs"]
    ~needs:
      [
        (Artifacts, job_manuals);
        (Artifacts, job_docgen);
        (* [`artifact]: linkcheck only runs in merge request and daily
           pipelines, whose build_all instance is the artifact-preview
           one (both jobs must reference the same instance to appear in
           the same pipeline). *)
        (Artifacts, job_build_all mode `artifact);
      ]
    ~allow_failure:Yes
    ~script:
      [
        ". ./scripts/version.sh";
        "eval $(opam env)";
        ". $HOME/.venv/bin/activate";
        "make -C docs redirectcheck";
        "make -C docs linkcheck";
      ]

(* Publication parameters of the documentation website.

   [`real] publishes to the production bucket behind octez.tezos.com;
   [`test] publishes to the staging bucket of the release page
   (release-page-test.nomadic-labs.com), which allows testing the
   multi-version layout, the version dropdown and the publication scripts
   without touching the production website. The staging bucket belongs to
   the [release-page] environment, hence the different credentials. *)
let publish_variables ~mode =
  match mode with
  | `real ->
      [
        ("DOCS_S3_BUCKET", "site-prod.octez.tezos.com");
        ("DOCS_DISTRIBUTION_ID", "${CLOUDFRONT_DISTRIBUTION_ID}");
        ("VERSIONS_S3_PATH", "site-prod.octez.tezos.com/releases");
        ("DOCS_URL", "https://octez.tezos.com");
      ]
  | `test ->
      [
        ("DOCS_S3_BUCKET", "release-page-test.nomadic-labs.com");
        ("DOCS_DISTRIBUTION_ID", "E19JF46UG3Z747");
        ("VERSIONS_S3_PATH", "release-page-test.nomadic-labs.com");
        ("DOCS_URL", "https://release-page-test.nomadic-labs.com");
      ]

let job_publish =
  Cacio.parameterize @@ fun kind ->
  Cacio.parameterize @@ fun mode ->
  (* [kind] is what is being published: the documentation built from master
     (to docs/master/) or the documentation built from a release tag (to its
     docs/vX.../ tree, and to the docs/ root if it is the latest stable
     release). See scripts/ci/doc_publish.sh. *)
  let build_target =
    match (kind, mode) with
    | `master, `real -> `prod_master
    | `master, `test -> `staging_master
    | `release, `real -> `prod_root
    | `release, `test -> `staging_root
  in
  (* The _redirects file is only pushed to gitlab.io when publishing master
     to production, as before the website became multi-version. *)
  let push_redirects =
    match (kind, mode) with `master, `real -> true | _ -> false
  in
  let description =
    match (kind, mode) with
    | `master, `real ->
        "Publish the documentation built from master to \
         octez.tezos.com/docs/master."
    | `master, `test ->
        "Publish the documentation built from master to the staging bucket \
         (release-page-test.nomadic-labs.com/docs/master)."
    | `release, `real ->
        "Publish the documentation built from the release tag to \
         octez.tezos.com/docs."
    | `release, `test ->
        "Publish the documentation built from the release tag to the staging \
         bucket (release-page-test.nomadic-labs.com/docs)."
  in
  CI.job
    "publish"
    ~__POS__
    ~image:Tezos_ci.Images.CI.test
    ~stage:Publish
    ~description
    ~needs:
      ((Artifacts, job_build_all `full build_target)
      ::
      (match kind with
      | `master -> []
      | `release ->
          (* The release documentation must be published after the release
             assets: versions.json, deployed with the assets, decides
             whether the release is promoted to the docs/ root and feeds
             switcher.json. *)
          [(Job, Tezos_ci_jobs.Release_tag.job_deploy_release_page_assets mode)])
      )
    ~cargo_cache:true
    ~sccache:(Cacio.sccache ())
    ~environment:
      (match mode with
      | `real -> Gitlab_ci.Types.{name = "documentation"; action = Some Access}
      | `test -> Gitlab_ci.Types.{name = "release-page"; action = Some Access})
    ~variables:
      (publish_variables ~mode
      @ if push_redirects then [("PUSH_GITLAB_REDIRECTS", "true")] else [])
    ~script:
      ((* Assert that all variables scoped to the environment are actually
          injected, so that a mis-scoped variable fails loudly instead of
          being silently written as an empty value. *)
       [
         {|test -n "${AWS_ACCESS_KEY_ID}" || { echo "AWS_ACCESS_KEY_ID is empty"; exit 1; }|};
         {|test -n "${AWS_SECRET_ACCESS_KEY}" || { echo "AWS_SECRET_ACCESS_KEY is empty"; exit 1; }|};
       ]
      @ (if push_redirects then
           [
             {|test -n "${CI_PK_GITLAB_DOC}" || { echo "CI_PK_GITLAB_DOC is empty"; exit 1; }|};
             {|test -n "${CI_KH}" || { echo "CI_KH is empty"; exit 1; }|};
             {|echo "${CI_PK_GITLAB_DOC}" > ~/.ssh/id_ed25519|};
             {|echo "${CI_KH}" > ~/.ssh/known_hosts|};
             "chmod 400 ~/.ssh/id_ed25519";
           ]
         else [])
      @ [
          "eval $(opam env)";
          ("./scripts/ci/doc_publish.sh "
          ^ match kind with `master -> "master" | `release -> "release");
        ])

let register () =
  Cacio.register_merge_request_jobs
    [
      (Immediate, job_rst_check);
      (Auto, job_install_python `debian_trixie `current_branch);
      (Auto, job_build_all `lite `artifact);
      (Manual, job_linkcheck `lite);
    ] ;
  CI.register_scheduled_pipeline
    "daily"
    ~description:"Daily tests to run for the documentation."
    [
      (Auto, job_rst_check);
      (Auto, job_install_python `ubuntu_22_04 `master);
      (Auto, job_install_python `ubuntu_24_04 `master);
      (Auto, job_install_python `debian_trixie `master);
      (Auto, job_build_all `lite `artifact);
      (Auto, job_linkcheck `lite);
    ] ;
  CI.register_scheduled_pipeline
    "update"
    ~description:
      "Generate and push the master documentation to octez.com/docs/master \
       without being interrupted."
    [(Auto, job_publish `master `real)] ;
  CI.register_scheduled_pipeline
    "staging"
    ~description:
      "Generate and push the master documentation to the staging bucket \
       (release-page-test.nomadic-labs.com/docs), to test changes to the \
       documentation website layout or publication scripts before they reach \
       the production website."
    [(Auto, job_publish `master `test)] ;
  (* Publish the documentation of each release: to its docs/vX.../ tree,
     and to the docs/ root if it is the latest stable release. Test release
     pipelines publish to the staging bucket instead. *)
  List.iter
    (fun pipeline ->
      Cacio.register_jobs pipeline [(Auto, job_publish `release `real)])
    Cacio.[Major_release_tag; Minor_release_tag; Beta_release_tag] ;
  List.iter
    (fun pipeline ->
      Cacio.register_jobs pipeline [(Auto, job_publish `release `test)])
    Cacio.
      [Major_release_tag_test; Minor_release_tag_test; Beta_release_tag_test] ;
  ()
