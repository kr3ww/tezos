# SPDX-License-Identifier: MIT
# SPDX-FileCopyrightText: 2026 Nomadic Labs <contact@nomadic-labs.com>

# PROTOTYPE (#8368): the CI image chain built as ONE multi-stage build
# (images/ci/Dockerfile.ci) with a SINGLE shared mode=max registry cache.
#
# The previous design built each image as its own bake target linked by
# [target:] contexts, each exporting its own per-image cache manifest. BuildKit's
# cache-key chain only survives within one manifest / one build graph, so on a
# warm build only the alpine-base layers were reused and the whole
# runtime->monitoring->prebuild->build chain rebuilt (no speedup). Consolidating
# into one build graph with one shared cache reuses the entire chain.
#
# Scope of this prototype: the core chain runtime -> monitoring -> prebuild ->
# build (which holds the expensive opam/rust/apk layers). test, release-page and
# e2etest extend the same single-Dockerfile pattern and are added in the
# production change.

# ---------------------------------------------------------------------------
# Variables
# ---------------------------------------------------------------------------

variable "REGISTRY" { default = "" }
variable "TAG" { default = "latest" }

# Single shared layer-cache tag for the whole build graph, set by the CI job.
# Empty (e.g. local builds) => no registry cache is read or written.
# CACHE_TAG is the per-branch cache (read + refreshed every build);
# CACHE_TAG_FALLBACK is read-only (the cache the scheduled base_images.daily
# pipeline refreshes on the protected 'master-ci-images' branch).
variable "CACHE_TAG" { default = "" }
variable "CACHE_TAG_FALLBACK" { default = "" }

# ONE shared cache manifest for the whole graph (mode=max exports intermediate
# stages too). Because every target is built from the same Dockerfile in one
# bake invocation (one build graph), a single manifest reuses the entire chain
# -- unlike the old per-image cache tags.
function "cache_from" {
  params = []
  result = concat(
    CACHE_TAG == "" ? [] : ["type=registry,ref=${REGISTRY}/alpine-ci-cache:${CACHE_TAG}"],
    CACHE_TAG_FALLBACK == "" ? [] : ["type=registry,ref=${REGISTRY}/alpine-ci-cache:${CACHE_TAG_FALLBACK}"],
  )
}

function "cache_to" {
  params = []
  result = CACHE_TAG == "" ? [] : ["type=registry,ref=${REGISTRY}/alpine-ci-cache:${CACHE_TAG},mode=max"]
}

# Versions (defaults kept in sync with scripts/version.sh).
variable "ALPINE_VERSION" { default = "3.20" }
variable "OPAM_VERSION" { default = "2.3.0" }
variable "OCAML_VERSION" { default = "5.3.0" }
variable "GCLOUD_VERSION" { default = "543.0.0" }

# Image labels, set by the CI job.
variable "CI_PIPELINE_ID" { default = "" }
variable "CI_PIPELINE_URL" { default = "" }
variable "CI_JOB_ID" { default = "" }
variable "CI_JOB_URL" { default = "" }
variable "CI_COMMIT_SHA" { default = "" }

# ---------------------------------------------------------------------------
# Common base (not built directly): one Dockerfile, one shared cache, shared
# args. Each image target below just selects its stage via [target].
# ---------------------------------------------------------------------------

target "_common" {
  context    = "."
  dockerfile = "images/ci/Dockerfile.ci"
  cache-from = cache_from()
  cache-to   = cache_to()
  args = {
    BUILD_IMAGE   = "alpine:${ALPINE_VERSION}"
    GCLOUD_VERSION = "${GCLOUD_VERSION}"
    OPAM_VERSION  = "${OPAM_VERSION}"
    OCAML_VERSION = "${OCAML_VERSION}"
  }
  labels = {
    "com.tezos.build-pipeline-id"    = CI_PIPELINE_ID
    "com.tezos.build-pipeline-url"   = CI_PIPELINE_URL
    "com.tezos.build-job-id"         = CI_JOB_ID
    "com.tezos.build-job-url"        = CI_JOB_URL
    "com.tezos.build-tezos-revision" = CI_COMMIT_SHA
  }
}

# ---------------------------------------------------------------------------
# Targets (stages of images/ci/Dockerfile.ci)
# ---------------------------------------------------------------------------

target "runtime" {
  inherits = ["_common"]
  target   = "runtime"
  tags     = ["${REGISTRY}/alpine-runtime:${TAG}"]
}

target "monitoring" {
  inherits = ["_common"]
  target   = "monitoring"
  tags     = ["${REGISTRY}/alpine-monitoring:${TAG}"]
}

target "prebuild" {
  inherits = ["_common"]
  target   = "prebuild"
  tags     = ["${REGISTRY}/alpine-prebuild:${TAG}"]
}

target "build" {
  inherits = ["_common"]
  target   = "build"
  tags     = ["${REGISTRY}/alpine-build:${TAG}"]
}

# ---------------------------------------------------------------------------
# Groups
# ---------------------------------------------------------------------------

group "default" {
  targets = ["runtime", "monitoring", "prebuild", "build"]
}
