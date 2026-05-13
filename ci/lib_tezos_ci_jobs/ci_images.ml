(*****************************************************************************)
(*                                                                           *)
(* SPDX-License-Identifier: MIT                                              *)
(* Copyright (c) 2025 Nomadic Labs. <contact@nomadic-labs.com>               *)
(*                                                                           *)
(*****************************************************************************)

(* This module re-exports CI image definitions from [Tezos_ci.Images.CI].

   New code should use [Ci_images.x] instead of [Tezos_ci.Images.CI.x]
   or [Images.CI.x]. The definitions remain in [Tezos_ci.Images.CI] for
   now because [cacio] depends on [tezos_ci] but cannot depend on
   [tezos_ci_jobs]. *)

let builder_amd64 = Tezos_ci.Images.CI.job_docker_ci Amd64 ()

let builder_arm64 = Tezos_ci.Images.CI.job_docker_ci Arm64 ~storage:Ramfs ()

let runtime = Tezos_ci.Images.CI.runtime

let monitoring = Tezos_ci.Images.CI.monitoring

let prebuild = Tezos_ci.Images.CI.prebuild

let build = Tezos_ci.Images.CI.build

let test = Tezos_ci.Images.CI.test

let e2etest = Tezos_ci.Images.CI.e2etest

let release_page = Tezos_ci.Images.CI.release_page

let prebuild_master = Tezos_ci.Images.CI.prebuild_master

let build_master = Tezos_ci.Images.CI.build_master

let test_master = Tezos_ci.Images.CI.test_master
