(*****************************************************************************)
(*                                                                           *)
(* SPDX-License-Identifier: MIT                                              *)
(* Copyright (c) 2026 Nomadic Labs. <contact@nomadic-labs.com>               *)
(*                                                                           *)
(*****************************************************************************)

(* Advisory check on backport merge requests.

   It compares every commit of a backport against the upstream original it
   claims to reproduce, and reports which ones are mechanical cherry-picks and
   which ones diverged. Its output is a JUnit report, rendered in the merge
   request widget, plus a summary in the job log.

   The job is always included in [before_merging] pipelines and decides for
   itself whether the merge request is a backport, by reading its title and
   labels from the API. That decision cannot be expressed as a job rule:
   [rules:if] is evaluated when the pipeline is created, and retitling a merge
   request does not create one, so a rule-based gate would permanently miss any
   merge request retitled after the fact. *)

module CI = Cacio.Shared

let job_backport_fidelity =
  CI.job
    "backport_fidelity"
    ~__POS__
    ~description:
      "On backport merge requests, check which commits reproduce their \
       upstream original verbatim."
      (* python3 comes from the [monitoring] image, which [prebuild] is built
         from. Taking the [_master] variant matters: it is prebuilt, whereas
         the plain one would drag the CI image build into every merge request
         pipeline. *)
    ~image:Tezos_ci.Images.CI.prebuild_master
    ~stage:Test
    ~force:true
      (* Advisory only. A divergence from the upstream commit is frequently a
         legitimate adaptation to the release branch, so this must never stand
         between a backport and its merge. *)
    ~allow_failure:Yes
    ~timeout:(Minutes 20)
    ~artifacts:
      (Gitlab_ci.Util.artifacts
         ["test_results"]
         ~reports:(Gitlab_ci.Util.reports ~junit:"test_results/*.xml" ())
         ~expire_in:(Duration (Days 1))
         ~when_:Always)
    ~script:
      [
        (* The unit tests are milliseconds and guard the parsing and
           classification the report depends on. *)
        "./scripts/ci/test_backport_fidelity.py";
        "./scripts/ci/check_backport_fidelity.py";
      ]

let register () =
  Cacio.register_jobs Before_merging [(Immediate, job_backport_fidelity)]
