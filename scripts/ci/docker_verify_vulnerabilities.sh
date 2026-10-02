#!/bin/sh
#
# SPDX-License-Identifier: MIT
# SPDX-FileCopyrightText: 2026 Nomadic Labs <contact@nomadic-labs.com>
#
# Enforce the release vulnerability policy on Octez Docker image(s) using
# conftest (Open Policy Agent). A release is rejected when the image carries
# a CRITICAL/HIGH vulnerability that is not explicitly acknowledged in
# scripts/ci/policy/acknowledged_vulnerabilities.rego.
#
# This is the declarative, waiver-aware counterpart of the imperative gate
# in container_scanning_gcp.sh, and a sibling of docker_verify_signature.sh
# and docker_verify_attestation.sh in the release verification flow.
#
# See usage() below for the invocation modes.
#
# Environment:
#   CONFTEST_IMAGE   conftest image used to evaluate the policy
#                    (default below). Pinned by digest for reproducibility.
#   GCP_SIGN_KEY_URL public key URL, required in --image mode.

set -eu

# TODO: https://gitlab.com/tezos/tezos/-/issues/8320
#   Bake conftest into the alpine-docker-ci base image (like cosign) and run
#   it directly instead of via [docker run].
CONFTEST_IMAGE="${CONFTEST_IMAGE:-openpolicyagent/conftest:v0.56.0}"

# Resolved relative to the repository root; the CI jobs run from
# ${CI_PROJECT_DIR}.
POLICY_DIR="scripts/ci/policy"

usage() {
  cat >&2 << EOF
Usage:
  $0 <predicate.json>...  File mode. Evaluate the cosign-vuln predicate(s)
                          produced by container_scanning_gcp.sh (available
                          as the [vuln-predicate*.json] artifacts of the
                          docker:container_scanning job, one per released
                          image variant). Fails if any predicate carries
                          an unacknowledged blocking vulnerability.

  $0 --image <IMAGE:TAG>  Attested mode. Fetch and verify the [--type vuln]
                          cosign attestation actually attached to the
                          released image, then evaluate its predicate.
                          Requires GCP_SIGN_KEY_URL (as for
                          docker_verify_signature.sh).
EOF
  exit 1
}

# Self-test the policy before trusting it as a gate: run the Rego unit
# tests (*_test.rego in $POLICY_DIR) with [conftest verify]. A failing or
# unparsable policy must fail the job, not silently pass it.
run_conftest_verify() {
  echo "==> Running release vulnerability policy unit tests"
  docker run --rm \
    -v "${PWD}:/project" \
    -w /project \
    "${CONFTEST_IMAGE}" verify \
    --policy "${POLICY_DIR}"
}

# Evaluate the policy in $POLICY_DIR against the predicate files given as
# arguments. Conftest loads every .rego file in the policy directory
# (policy + waiver list), so no extra --data flag is needed.
run_conftest() {
  echo "==> Evaluating release vulnerability policy on $*"
  docker run --rm \
    -v "${PWD}:/project" \
    -w /project \
    "${CONFTEST_IMAGE}" test \
    --policy "${POLICY_DIR}" \
    "$@"
}

# --image mode: pull the cosign-vuln attestation attached to the image,
# verify it, and write its predicate to a temporary file for conftest.
verify_attested_image() {
  image_ref="$1"

  : "${GCP_SIGN_KEY_URL:?GCP_SIGN_KEY_URL must be set in --image mode}"

  # cosign is installed by docker_sign.sh / docker_verify_signature.sh
  # earlier in the release flow; install it defensively for standalone runs.
  command -v cosign > /dev/null 2>&1 || apk add --update cosign

  curl -fsSL -o publickey.pem "${GCP_SIGN_KEY_URL}"

  docker pull "${image_ref}"
  IMAGE_DIGEST="$(docker image inspect "${image_ref}" --format='{{index .RepoDigests 0}}')"
  echo "==> Verifying vuln attestation on ${IMAGE_DIGEST}"

  predicate_file="$(mktemp)"
  # cosign verify-attestation emits a DSSE envelope per attestation; decode
  # the in-toto statement and keep the predicate (the cosign-vuln document).
  cosign verify-attestation --key publickey.pem --type vuln "${IMAGE_DIGEST}" |
    jq -r '.payload' | base64 -d | jq '.predicate' > "${predicate_file}"

  run_conftest "${predicate_file}"
  rm -f "${predicate_file}"
}

case "${1:-}" in
"")
  usage
  ;;
--image)
  [ $# -eq 2 ] || usage
  echo "Starting release vulnerability policy check (attested image mode)..."
  run_conftest_verify
  verify_attested_image "$2"
  ;;
--*)
  usage
  ;;
*)
  for predicate in "$@"; do
    [ -f "${predicate}" ] || {
      echo "ERROR: predicate file not found: ${predicate}" >&2
      exit 1
    }
  done
  echo "Starting release vulnerability policy check (predicate file mode)..."
  run_conftest_verify
  run_conftest "$@"
  ;;
esac

echo "==> Release vulnerability policy satisfied."
