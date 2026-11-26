#!/bin/sh

# SPDX-License-Identifier: MIT
# SPDX-FileCopyrightText: 2026 Nomadic Labs <contact@nomadic-labs.com>

## This script is not meant to be executed interactively. Instead it is meant
## to be sourced to provide the constants that belong to the CI alone. For now
## that is the version tag of the CI base images and the dune version they
## carry; the CI-only constants still sitting in scripts/version.sh belong here
## too.
##
## Like scripts/version.sh, it must stay compatible with both sh and make
## syntax (only `export var=value` lines and comments), as it may be sourced by
## shell scripts and included by makefiles.
##
## The CI generator ([ci/bin/main.exe]) reads these constants from the
## environment (see [Images.Base_images] in [ci/lib_tezos_ci/tezos_ci.ml]), so
## this file is sourced by the CI build (see [ci/makefile]).

## Version tag shared by all base images (built together by the
## [base_images.daily] pipeline). Current version created by
## https://gitlab.com/tezos/tezos/-/pipelines/3108743088 (commit 31bfd6e2).
export base_images_tag=master-31bfd6e2

## Version of dune in the base images above. It is part of the key of the dune
## caches, so that two versions of dune never share a cache: each one ignores
## the files of the other, which then stay in the cache forever
## (https://gitlab.com/tezos/tezos/-/issues/8436).
##
## Update it together with [base_images_tag]; the [sanity_dune_version] job
## checks it against the images whenever this file changes. It is the version
## locked at the commit the images were built from:
##   git show 31bfd6e2:opam/virtual/octez-deps.opam.locked | grep '"dune" '
export base_images_dune_version=3.20.2
