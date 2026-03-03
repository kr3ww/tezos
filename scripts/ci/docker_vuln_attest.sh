#!/bin/sh
set -eu

# Attach a signed in-toto vuln predicate to the release-tagged image.
#
# The predicate file (VULN_PREDICATE) is produced by a prior trivy scan
# job and passed as a CI artifact. This script attaches it as a cosign
# attestation of type "vuln" to each release-tagged Docker image so that
# it can later be verified by conforma (ec validate image).
#
# Required environment variables:
#   VULN_PREDICATE                - path to the vuln predicate JSON file
#   GCP_SIGNER_SERVICE_ACCOUNT    - base64-encoded GCP SA key for signing
#   GCP_SIGN_KEY                  - cosign KMS key reference

current_dir=$(cd "$(dirname "${0}")" && pwd)

. scripts/ci/docker.env

# shellcheck source=./scripts/ci/docker.sh
. "${current_dir}/docker.sh"

if [ ! -f "${VULN_PREDICATE}" ]; then
  echo "Error: vulnerability predicate not found: ${VULN_PREDICATE}"
  exit 1
fi

# Install cosign
apk add --update cosign
cosign version

# Setup GCP credentials for cosign signing
echo "${GCP_SIGNER_SERVICE_ACCOUNT}" | base64 -d > signer_sa.json
export GOOGLE_APPLICATION_CREDENTIALS=signer_sa.json

for docker_image in ${docker_images}; do
  IMAGE_DIGEST="${docker_image}@$(docker buildx imagetools inspect \
    "${docker_image}:${DOCKER_IMAGE_TAG}" \
    --format '{{json .Manifest}}' | jq -r '.digest')"
  echo "==> Attesting ${IMAGE_DIGEST} with vuln predicate"
  cosign attest --predicate "${VULN_PREDICATE}" --type vuln \
    --key "${GCP_SIGN_KEY}" "${IMAGE_DIGEST}" -y
done

rm -f signer_sa.json
echo "Vulnerability attestation complete."
