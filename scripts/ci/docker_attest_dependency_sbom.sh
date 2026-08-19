#!/bin/sh
#
# SPDX-License-Identifier: MIT
# SPDX-FileCopyrightText: 2026 Nomadic Labs <contact@nomadic-labs.com>
#
# Attach the dependency SBOM produced by generate_dependency_sbom.sh to
# released Docker image(s) as a cosign attestation.
#
# This complements the BuildKit SBOM, which covers the image filesystem (the
# Alpine runtime packages) but not the statically linked Rust crates and OCaml
# packages the binaries are built from.
#
# The attestation is a DSSE envelope created by [cosign attest], not a BuildKit
# OCI referrer, so unlike the BuildKit ones it is retrievable and verifiable
# with [cosign verify-attestation --type spdxjson].
#
# Usage:
# - "$0 <SBOM> <IMAGE:TAG>..." : attest the provided image references
# - "$0 <SBOM>"                : attest every image listed in $docker_images at
#                                the tag $DOCKER_IMAGE_TAG (loaded via docker.sh)
#
# Several references are accepted in one call because authenticating and
# installing cosign takes about as long as an attestation: a caller with six
# tags to attest should not pay that six times.
#
# Reads the same signing environment as docker_sign.sh:
#  - GCP_SIGNER_SERVICE_ACCOUNT: signer service account key, base64-encoded
#  - GCP_SIGN_KEY: the KMS key reference used to sign

set -eu

if [ -z "${GCP_SIGNER_SERVICE_ACCOUNT:-}" ]; then
  echo "GCP_SIGNER_SERVICE_ACCOUNT is not set; cannot attest the Docker images." >&2
  exit 1
fi

# Checked here rather than where cosign is called: under [set -u] an unset key
# aborts the script anyway, but only after authenticating to GCP and installing
# cosign, and with a bare "parameter not set".
if [ -z "${GCP_SIGN_KEY:-}" ]; then
  echo "GCP_SIGN_KEY is not set; cannot attest the Docker images." >&2
  exit 1
fi

if [ $# -lt 1 ]; then
  echo "Usage: $0 <SBOM> [<IMAGE:TAG>...]" >&2
  exit 1
fi

SBOM="$1"
shift

if [ ! -f "${SBOM}" ]; then
  echo "ERROR: SBOM file not found: ${SBOM}" >&2
  exit 1
fi

# Validate every reference up front: authenticating and then failing on the
# third of six tags would leave the attestations half applied.
for ref in "$@"; do
  image="${ref%:*}"
  tag="${ref##*:}"
  case "${tag}" in */*) tag="" ;; esac
  if [ "${ref}" = "${image}" ] || [ -z "${image}" ] || [ -z "${tag}" ]; then
    echo "Format error: [${ref}] must respect the <IMAGE:TAG> format" >&2
    exit 1
  fi
done

echo "Starting dependency SBOM attestation..."

# Same retry envelope as docker_sign.sh: cosign can fail transiently on the
# Rekor transparency log upload.
MAX_RETRY_ATTEMPTS=5
SLEEP_TIME=5

echo "${GCP_SIGNER_SERVICE_ACCOUNT}" | base64 -d > signer_sa.json
trap 'rm -f signer_sa.json' EXIT
gcloud auth activate-service-account --key-file=signer_sa.json
gcloud auth configure-docker us-central1-docker.pkg.dev
gcloud auth print-access-token |
  docker login -u oauth2accesstoken --password-stdin https://us-central1-docker.pkg.dev
export GOOGLE_APPLICATION_CREDENTIALS=signer_sa.json

command -v cosign > /dev/null 2>&1 || apk add --update cosign
cosign version

attest_image() {
  retry_attempt=0
  IMAGE_DIGEST=''
  until [ "${retry_attempt}" -ge "${MAX_RETRY_ATTEMPTS}" ]; do
    # [jq] exits 0 on a manifest without a [.digest] field and prints the
    # string "null", which would otherwise be attested as [image@null]; the
    # [||] only catches a non-zero status, and that status is [jq]'s.
    _digest=$(docker buildx imagetools inspect "$1:$2" --format "{{json .Manifest}}" |
      jq -r '.digest') || _digest=''
    if [ -n "${_digest}" ] && [ "${_digest}" != "null" ]; then
      IMAGE_DIGEST="$1@${_digest}"
      break
    fi
    retry_attempt="$((retry_attempt + 1))"
    echo "Empty digest for $1:$2, retrying in ${SLEEP_TIME}s..."
    sleep "${SLEEP_TIME}"
  done
  if [ -z "${IMAGE_DIGEST}" ]; then
    echo "Fatal: Failed to retrieve digest for $1:$2 after ${MAX_RETRY_ATTEMPTS} attempts." >&2
    exit 1
  fi

  echo "==> Attesting dependency SBOM on ${IMAGE_DIGEST}"

  set +e
  retry_attempt=0
  until [ "${retry_attempt}" -ge "${MAX_RETRY_ATTEMPTS}" ]; do
    cosign attest --key "${GCP_SIGN_KEY}" \
      --type spdxjson \
      --predicate "${SBOM}" \
      "${IMAGE_DIGEST}" -y && break
    retry_attempt="$((retry_attempt + 1))"
    if [ "${retry_attempt}" -ge "${MAX_RETRY_ATTEMPTS}" ]; then
      echo "Fatal: Failed to attest ${IMAGE_DIGEST} after ${MAX_RETRY_ATTEMPTS} attempts." >&2
      exit 1
    fi
    echo "Attestation failed, retrying in ${SLEEP_TIME}s..."
    sleep "${SLEEP_TIME}"
  done
  set -e
}

if [ $# -gt 0 ]; then
  for ref in "$@"; do
    attest_image "${ref%:*}" "${ref##*:}"
  done
else
  current_dir=$(cd "$(dirname "${0}")" && pwd)
  # shellcheck source=./scripts/ci/docker.env
  . "${current_dir}/docker.env"
  # shellcheck source=./scripts/ci/docker.sh
  . "${current_dir}/docker.sh"

  for docker_image in ${docker_images}; do
    attest_image "${docker_image}" "${DOCKER_IMAGE_TAG}"
  done
fi

echo "Dependency SBOM attestation done."
