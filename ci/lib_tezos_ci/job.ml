(*****************************************************************************)
(*                                                                           *)
(* SPDX-License-Identifier: MIT                                              *)
(* Copyright (c) 2025 Nomadic Labs. <contact@nomadic-labs.com>               *)
(*                                                                           *)
(*****************************************************************************)

type tezos_job = {
  job : Gitlab_ci.Types.generic_job;
  source_position : string * int * int * int;
  description : string option;
  stage : Stage.t;
  template : Gitlab_ci.Types.template option;
  image_builders : tezos_job list;
}
