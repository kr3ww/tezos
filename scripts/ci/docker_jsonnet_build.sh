#!/bin/sh

set -eu

set -x

# jsonnet_image_name is set in the variables of '.gitlab-ci.yml'
# shellcheck disable=SC2154
image_base="${jsonnet_image_name}"

image_tag="${jsonnet_image_tag:-}"
if [ -z "$image_tag" ]; then
  # by default, tag with the hash of this image's input which is the set of paths
  # defined in images/rust-toolchain/inputs.
  image_tag=$(./images/image_tag.sh images/jsonnet)
fi
image_name="${image_base}:${image_tag}"

# shellcheck source=./scripts/ci/docker_registry.inc.sh
. ./scripts/ci/docker_registry.inc.sh
docker_image_ref_tag=$(echo "${CI_COMMIT_REF_NAME}" | sanitizeTag)

# Store the image name for jobs that use it.
echo "jsonnet_image_tag=$image_tag" > jsonnet_image_tag.env

./scripts/ci/docker_initialize.sh

# Build image unless it already exists in the registry.
if docker manifest inspect "${image_name}" > /dev/null; then
  echo "Image ${image_name} already exists in the registry, update tag ${image_base}:${CI_COMMIT_REF_SLUG}."
  regctl image copy "${image_name}" "${image_base}:${CI_COMMIT_REF_SLUG}"
  exit 0
fi

echo "Build ${image_name}"

./images/create_image.sh \
  "jsonnet" \
  "${image_base}" \
  "${image_tag}" \
  --build-arg=BUILDKIT_INLINE_CACHE=1 \
  --cache-from="${image_base}:${docker_image_ref_tag}" \
  --cache-from="${image_base}:${CI_DEFAULT_BRANCH}" \
  --label "com.tezos.build-pipeline-id"="${CI_PIPELINE_ID}" \
  --label "com.tezos.build-pipeline-url"="${CI_PIPELINE_URL}" \
  --label "com.tezos.build-job-id"="${CI_JOB_ID}" \
  --label "com.tezos.build-job-url"="${CI_JOB_URL}" \
  --label "com.tezos.build-tezos-revision"="${CI_COMMIT_SHA}" \
  -t "${image_base}:${docker_image_ref_tag}"

# Push image
docker push --all-tags "${image_base}"
