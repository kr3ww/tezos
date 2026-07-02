#!/bin/sh

# Resolve the tags of the base images published on the protected registry.
#
# For each base image family, reconstruct the immutable-style tag
# (master-<short sha>) of the latest image published on the protected
# registry, by reading the 'com.tezos.build-tezos-revision' label of the
# floating '<name>:<release>' tag (both are pushed by
# scripts/ci/build-base-images.sh). The result is written to
# 'base_image_tag.env', exposed as a dotenv report artifact by the
# 'resolve-base-image-tags' job.
#
# Jobs that use a base image consume these variables in their 'image:'
# field. Jobs that rebuild a base image in the same pipeline write the
# same variables to their own dotenv report, which takes precedence
# because they are listed after this job in the consumers' 'needs:'.
# This way, a pipeline that rebuilds a base image tests the freshly
# built image, and all other pipelines use the latest published one.
#
# Resilience: this job gates most of the pipeline, so it must not fail
# on transient conditions. Every registry operation is retried with a
# backoff, and if the reconstructed tag cannot be resolved or verified
# (e.g. it was pruned by the registry retention policy), the script
# falls back to the floating '<release>-master' branch tag, which is
# refreshed by the base_images.daily pipeline. The job only fails when
# the registry is genuinely unreachable — a condition under which the
# consumer jobs could not pull any image anyway.

set -eu

env_file="base_image_tag.env"
registry="${GCP_PROTECTED_REGISTRY}/tezos/tezos"

# retry <command...>
#
# Run a command, retrying up to 3 attempts with an increasing delay,
# for resilience against transient registry or network errors.
retry() {
  t_attempt=1
  while ! "$@"; do
    if [ "$t_attempt" -ge 3 ]; then
      echo "Giving up after ${t_attempt} attempts: $*" >&2
      return 1
    fi
    echo "Attempt ${t_attempt} failed, retrying: $*" >&2
    sleep $((t_attempt * 5))
    t_attempt=$((t_attempt + 1))
  done
}

# Authenticate to the GCP registry with the runner's identity, as
# scripts/ci/docker_registry_auth.sh does for Docker. regctl reads
# credentials from Docker's config file; write it directly rather than
# using [regctl registry login], whose flags vary across regctl
# versions (there is no Docker daemon in this job).
registry_host="${GCP_PROTECTED_REGISTRY%%/*}"
token=$(retry gcloud auth print-access-token)
auth=$(printf 'oauth2accesstoken:%s' "$token" | base64 | tr -d '\n')
mkdir -p "$HOME/.docker"
printf '{"auths":{"%s":{"auth":"%s"}}}' "$registry_host" "$auth" \
  > "$HOME/.docker/config.json"

: > "$env_file"

# verify_releases <name> <tag suffix> <release> [<release>...]
#
# Check that <name>:<release>-<tag suffix> exists for every <release>.
verify_releases() {
  v_name="$1"
  v_tag="$2"
  shift 2
  for v_release in "$@"; do
    echo "Checking that ${registry}/${v_name}:${v_release}-${v_tag} exists"
    retry regctl manifest head \
      "${registry}/${v_name}:${v_release}-${v_tag}" > /dev/null || return 1
  done
}

# resolve <name> <release> [<release>...]
#
# Emit the BASE_IMG_<NAME>_{REPO,TAG} variable pair for the base image
# family <name>, checking that the resolved tag exists for every given
# <release>.
resolve() {
  r_name="$1"
  shift
  r_var="BASE_IMG_$(echo "$r_name" | tr '[:lower:]' '[:upper:]' | tr '-' '_')"
  # Preferred: reconstruct the immutable-style tag from the revision
  # label of the latest published image.
  r_tag=""
  if r_revision=$(retry regctl image config "${registry}/${r_name}:$1" \
    --format '{{ index .Config.Labels "com.tezos.build-tezos-revision" }}') &&
    [ -n "$r_revision" ]; then
    r_tag="master-$(printf '%.8s' "$r_revision")"
    if ! verify_releases "$r_name" "$r_tag" "$@"; then
      echo "Warning: reconstructed tag ${r_tag} unavailable for ${r_name}" >&2
      r_tag=""
    fi
  fi
  if [ -z "$r_tag" ]; then
    # Degraded mode: fall back to the floating branch tag. It is
    # mutable (less precise than the reconstructed tag) but keeps
    # pipelines going, e.g. when the reconstructed tag was pruned by
    # the registry retention policy.
    echo "Warning: falling back to the floating master tag for ${r_name}" >&2
    r_tag="master"
    verify_releases "$r_name" "$r_tag" "$@"
  fi
  {
    echo "${r_var}_REPO=${registry}/${r_name}"
    echo "${r_var}_TAG=${r_tag}"
  } >> "$env_file"
}

resolve debian-jsonnet trixie

echo "Resolved base image tags:"
cat "$env_file"
