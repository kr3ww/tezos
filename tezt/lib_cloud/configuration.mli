(*****************************************************************************)
(*                                                                           *)
(* SPDX-License-Identifier: MIT                                              *)
(* SPDX-FileCopyrightText: 2024 Nomadic Labs <contact@nomadic-labs.com>      *)
(*                                                                           *)
(*****************************************************************************)

type t = private {
  machine_type : string;
  max_run_duration : int option;
  os : string;
  docker_image : Env.docker_image;
  mount_points : (string * string) list;
  binaries_path : string;
}

val make :
  ?os:string ->
  ?binaries_path:string ->
  ?max_run_duration:int ->
  ?machine_type:string ->
  ?docker_image:Env.docker_image ->
  ?mount_points:(string * string) list ->
  unit ->
  t
