#!/bin/sh
set -eu

### Check that the published Octez Docker images really contain the binaries
### they are supposed to, built from this commit.
###
### For every image variant (debug, bare, minimal) and every executable the
### image was built with, run [<binary> --version] inside the image and compare
### the commit hash it reports with the one being built.
###
### This runs against the multi-architecture tag assembled by
### docker_merge_manifests.sh, so it exercises whichever platform the job's
### runner is: register it per architecture to cover them all.
###
### Usage:
###   $0                  check every image in $docker_images
###   $0 <IMAGE:TAG>      check the provided image reference
###
### Reads $EXECUTABLE_FILES, the same variable the image was built with, so the
### list of binaries checked follows the image contents rather than a second
### copy of it.

if [ $# -gt 1 ]; then
  echo "Usage: $0 [<IMAGE:TAG>]" >&2
  exit 1
fi

current_dir=$(cd "$(dirname "${0}")" && pwd)

: "${EXECUTABLE_FILES:?EXECUTABLE_FILES is required}"

# The binaries live here in all three variants: [debug] copies them from the
# [intermediate] stage, [bare] and [minimal] from [stripper]. See Dockerfile.
BIN_DIR=/usr/local/bin

# The image ENTRYPOINT is a wrapper that interprets its first argument as a
# command name (see scripts/docker/entrypoint.sh), so it cannot be used to run
# a binary directly. Override it, as the wrapper's own help text instructs.
expected_sha=$(git rev-parse --short=8 HEAD)

# Executables to check, from the file(s) the image was built with. Each line is
# one binary name.
# shellcheck disable=SC2086
executables=$(cat ${EXECUTABLE_FILES} | sort -u)

# Check every executable of one image reference.
# Args: $1=image reference (with tag)
test_image() {
  _image="${1}"
  echo "### Checking binaries of ${_image} (expecting ${expected_sha})"

  # Collect every failure rather than stopping at the first, so one run reports
  # all the broken binaries of an image instead of one per pipeline.
  _failed=""
  for _binary in ${executables}; do
    if ! _output=$(docker run --rm --entrypoint "${BIN_DIR}/${_binary}" \
      "${_image}" --version 2>&1); then
      echo "###   ${_binary}: FAILED to run --version" >&2
      echo "${_output}" | sed 's/^/###     /' >&2
      _failed="${_failed} ${_binary}"
      continue
    fi

    # [--version] prints "<sha8> (<date>) (Octez <version> (build: <n>))".
    _sha=$(echo "${_output}" | head -1 | cut -d' ' -f1)
    if [ "${_sha}" != "${expected_sha}" ]; then
      echo "###   ${_binary}: built from ${_sha}, expected ${expected_sha}" >&2
      _failed="${_failed} ${_binary}"
      continue
    fi

    echo "###   ${_binary}: OK (${_sha})"
  done

  if [ -n "${_failed}" ]; then
    echo "### ${_image}: wrong or unusable binaries:${_failed}" >&2
    return 1
  fi

  echo "### ${_image}: all binaries OK"
  return 0
}

if [ $# -eq 1 ]; then
  test_image "${1}"
else
  # Read DOCKER_IMAGE_NAME / DOCKER_IMAGE_TAG, written by docker_image_names.sh.
  . scripts/ci/docker.env

  # shellcheck source=./scripts/ci/docker.sh
  . "${current_dir}/docker.sh"

  status=0
  for docker_image in ${docker_images}; do
    test_image "${docker_image}:${DOCKER_IMAGE_TAG}" || status=1
  done

  if [ "${status}" -ne 0 ]; then
    echo "### At least one image has wrong or unusable binaries" >&2
    exit 1
  fi
fi

echo "### Docker image binary check done."
