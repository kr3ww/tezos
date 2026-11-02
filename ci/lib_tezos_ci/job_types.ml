(*****************************************************************************)
(*                                                                           *)
(* SPDX-License-Identifier: MIT                                              *)
(* Copyright (c) 2023 Nomadic Labs. <contact@nomadic-labs.com>               *)
(*                                                                           *)
(*****************************************************************************)

(* The job record and its name accessors, shared by the job builder, the
   pipeline registry and the configuration output. *)

type tezos_job = {
  job : Gitlab_ci.Types.generic_job;
  source_position : string * int * int * int;
  description : string option;
  stage : Stage.t;
  template : Gitlab_ci.Types.template option;
}

let name_of_generic_job (generic_job : Gitlab_ci.Types.generic_job) =
  match generic_job with Job {name; _} | Trigger_job {name; _} -> name

let name_of_tezos_job tezos_job = name_of_generic_job tezos_job.job
