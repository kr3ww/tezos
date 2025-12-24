(*****************************************************************************)
(*                                                                           *)
(* SPDX-License-Identifier: MIT                                              *)
(* Copyright (c) 2025 Nomadic Labs. <contact@nomadic-labs.com>               *)
(*                                                                           *)
(*****************************************************************************)

(* This file defines helper jobs for the CI. I.e. jobs that are useful
   to help maintenance and development of the CI. Typically jobs
   helpful for CI observability. *)

module CI = Cacio.Make (struct
  let name = "ci_utils"

  let paths = []
end)

let job_mirror_master_unprotected =
  CI.job
    "mirror-master-unprotected"
    ~__POS__
    ~image:Tezos_ci.Images.CI.monitoring
    ~stage:Test
    ~description:"Clones [master] in [master-unprotected]"
    [
      (* Add the current workspace to safe.directory *)
      "git config --global --add safe.directory /builds/tezos/tezos";
      "git fetch origin master-unprotected; git checkout master-unprotected";
      (* should be removed once merged *)
      "git fetch origin master ; git rebase origin/master ; git push -f";
    ]

let register () =
  CI.register_scheduled_pipeline
    "daily"
    ~description:"Daily refresh of [master-unprotected]"
    [(Auto, job_mirror_master_unprotected)] ;
  ()
