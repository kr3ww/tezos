#!/bin/sh

# SPDX-License-Identifier: MIT
# SPDX-FileCopyrightText: 2026 Nomadic Labs <contact@nomadic-labs.com>

## This script is not meant to be executed interactively. Instead it is meant
## to be sourced to provide the version tag of the CI base images.
##
## Like scripts/version.sh, it must stay compatible with both sh and make
## syntax (only `export var=value` lines and comments), as it may be sourced by
## shell scripts and included by makefiles.
##
## The CI generator ([ci/bin/main.exe]) reads [base_images_tag] from the
## environment (see [Images.Base_images] in [ci/lib_tezos_ci/tezos_ci.ml]), so
## this file is sourced by the CI build (see [ci/makefile]).

## Version tag shared by all base images (built together by the
## [base_images.daily] pipeline). Current version created by
## https://gitlab.com/tezos/tezos/-/pipelines/2690710152 (commit 73a6a3d6).
export base_images_tag=master-deadbeef
