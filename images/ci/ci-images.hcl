# ---------------------------------------------------------------------------
# Variables
# ---------------------------------------------------------------------------

variable "PLATFORM" { default = "linux/amd64,linux/arm64" }
#variable GCP_REGISTRY = { default = "" }
variable "REGISTRY" { default = "" }
variable "TAG" { default = "latest" }
# TODO remove from versions.sh (BTW maybe split versions.sh into ci-versions.sh and code-versions.sh)
variable "ALPINE_VERSION" { default = "3.20" }

# Common build args
variable "CI_PIPELINE_ID" { default = "" }
variable "CI_PIPELINE_URL" { default = "" }
variable "CI_JOB_ID" { default = "" }
variable "CI_JOB_URL" { default = "" }
variable "CI_COMMIT_SHA" { default = "" }
variable "CI_COMMIT_SHORT_SHA" { default = "" }
variable "CI_COMMIT_REF_SLUG" { default = "" }

# Target-specific build args
variable "BUILD_IMAGE" { default = "" }
# monitoring target
variable "GCLOUD_VERSION" { default = "543.0.0" }
# NPM_REGISTRY_DOMAIN and NPM_REGISTRY are set in Gitlab CI/CD
variable "NPM_REGISTRY_DOMAIN" { default = "" }
variable "NPM_REGISTRY" { default = "" }
variable "BAR_ARG" { default = "" }
variable "FOOBAR_ARG" { default = "" }

# ---------------------------------------------------------------------------
# Common base (not a real target, never built directly)
# ---------------------------------------------------------------------------

target "_common" {
  context = "images/ci"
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
  dockerfile = "Dockerfile.runtime"
  tags       = ["${REGISTRY}/alpine-runtime:${TAG}"]
  args = {
     BUILD_IMAGE="alpine:${ALPINE_VERSION}"
  }
}

target "monitoring" {
  inherits   = ["_common"]
  dockerfile = "Dockerfile.monitoring"
  tags       = ["${REGISTRY}/alpine-monitoring:${TAG}"]
  secret     = ["id=npm_token,src=/tmp/npm_token.txt"]
  contexts = {
    runtime = "target:runtime"
  }
  args = {
     BUILD_IMAGE="runtime"
     GCLOUD_VERSION="${GCLOUD_VERSION}"
     NPM_REGISTRY_DOMAIN="${NPM_REGISTRY_DOMAIN}"
     NPM_REGISTRY="${NPM_REGISTRY}"
  }
}

target "prebuild" {
  inherits   = ["_common"]
  dockerfile = "Dockerfile.prebuild"
  tags       = ["${REGISTRY}/alpine-prebuild:${TAG}"]
  contexts   = {
    monitoring = "target:monitoring"
  }
}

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
  targets = ["runtime", "monitoring", "prebuild"]
}


# ARG NPM_REGISTRY_DOMAIN
# ARG NPM_REGISTRY
