# ---------------------------------------------------------------------------
# Variables
# ---------------------------------------------------------------------------

variable "PLATFORM" { default = "linux/amd64,linux/arm64" }
#variable GCP_REGISTRY = { default = "" }
variable "REGISTRY" { default = "" }
variable "TAG" { default = "latest" }
# TODO remove from versions.sh (BTW maybe split versions.sh into ci-versions.sh and code-versions.sh)
variable "ALPINE_VERSION" { default = "3.20" }
variable "OPAM_VERSION" { default = "2.3.0" }

# Common build args
# TODO add default values to test local build
# maybe update Makefile if it works? (and rm targets if they don't)
variable "CI_PIPELINE_ID" { default = "" }
variable "CI_PIPELINE_URL" { default = "" }
variable "CI_JOB_ID" { default = "" }
variable "CI_JOB_URL" { default = "" }
variable "CI_COMMIT_SHA" { default = "" }
variable "CI_COMMIT_SHORT_SHA" { default = "" }
variable "CI_COMMIT_REF_SLUG" { default = "" }

# Target-specific build args
# runtime
variable "BUILD_IMAGE" { default = "" }
# monitoring target
variable "GCLOUD_VERSION" { default = "543.0.0" }
# NPM_REGISTRY_DOMAIN and NPM_REGISTRY are set in Gitlab CI/CD
variable "NPM_REGISTRY_DOMAIN" { default = "" }
variable "NPM_REGISTRY" { default = "" }
# prebuild
variable "OPAM_VERSION" { default = "2.3.0" }
variable "OCAML_VERSION" { default = "5.3.0" } # needed?
variable "FOOBAR_ARG" { default = "" }

# ---------------------------------------------------------------------------
# Common base (not a real target, never built directly)
# ---------------------------------------------------------------------------

target "_common" {
  context = "."
  # push = true (doesn't work with docker-container driver)
  args = {
    # COMMON_ARG_A = COMMON_ARG_A
    # COMMON_ARG_B = COMMON_ARG_B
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
# Targets
# ---------------------------------------------------------------------------

target "runtime" {
  inherits   = ["_common"]
  dockerfile = "images/ci/Dockerfile.runtime-reporoot"
  tags       = ["${REGISTRY}/alpine-runtime:${TAG}"]
  args = {
     BUILD_IMAGE="alpine:${ALPINE_VERSION}"
  }
}

target "monitoring" {
  inherits   = ["_common"]
  dockerfile = "images/ci/Dockerfile.monitoring-reporoot"
  tags       = ["${REGISTRY}/alpine-monitoring:${TAG}"]
  secret     = ["id=npm_token,src=/tmp/npm_token.txt"]
  contexts = {
    runtime = "target:runtime"
  }
  args = {
     GCLOUD_VERSION="${GCLOUD_VERSION}"
     # Defined in the CI
     NPM_REGISTRY_DOMAIN="${NPM_REGISTRY_DOMAIN}"
     NPM_REGISTRY="${NPM_REGISTRY}"
  }
}

target "prebuild" {
  inherits   = ["_common"]
  dockerfile = "images/ci/Dockerfile.prebuild-reporoot"
  tags       = ["${REGISTRY}/alpine-prebuild:${TAG}"]
  args = {
     OPAM_VERSION="${OPAM_VERSION}"
     OCAML_VERSION="${OCAML_VERSION}"
  }
  contexts   = {
    monitoring = "target:monitoring"
  }
}

target "build" {
  inherits   = ["_common"]
  dockerfile = "images/ci/Dockerfile.build"
  tags       = ["${REGISTRY}/alpine-build:${TAG}"]
  contexts   = {
    prebuild = "target:prebuild"
  }
}

target "test" {
  inherits   = ["_common"]
  dockerfile = "images/ci/Dockerfile.test-reporoot"
  tags       = ["${REGISTRY}/alpine-test:${TAG}"]
  contexts   = {
    build = "target:build"
  }
}

target "release-page" {
  inherits   = ["_common"]
  dockerfile = "images/ci/Dockerfile.release-page"
  tags       = ["${REGISTRY}/alpine-release-page:${TAG}"]
  contexts   = {
    prebuild = "target:prebuild"
  }
}

target "e2etest" {
  inherits   = ["_common"]
  dockerfile = "images/ci/Dockerfile.e2etest-reporoot"
  tags       = ["${REGISTRY}/alpine-e2etest:${TAG}"]
  secret     = ["id=npm_token,src=/tmp/npm_token.txt"]
  args = {
     OCAML_VERSION="${OCAML_VERSION}"
     # Defined in the CI
     NPM_REGISTRY_DOMAIN="${NPM_REGISTRY_DOMAIN}"
     NPM_REGISTRY="${NPM_REGISTRY}"
  }
  contexts   = {
    monitoring = "target:monitoring"
    build = "target:build"
  }
}
# ARGS OCAML_VERSION NPM_REGISTRY_DOMAIN, NPM_REGISTRY (e2etest), OCAML_IMAGE, BUILD_IMAGE (build)

# target "bar" {
#   inherits   = ["_common"]
#   dockerfile = "Dockerfile.bar"
#   tags       = ["${REGISTRY}/bar:${TAG}"]
#   contexts = {
#     foobar = "target:foobar"
#   }
#   args = {
#     BAR_ARG = BAR_ARG
#   }
# }

# ---------------------------------------------------------------------------
# Groups
# ---------------------------------------------------------------------------

group "default" {
  #targets = ["runtime", "monitoring", "prebuild", "build", "release-page", "test", "e2etest"]
  #targets = ["prebuild", "build", "release-page", "test", "e2etest"]
  # Mini - to debug https://gitlab.com/tezos/tezos/-/jobs/13787176991
  targets = ["prebuild"]
}


# ARG NPM_REGISTRY_DOMAIN
# ARG NPM_REGISTRY
