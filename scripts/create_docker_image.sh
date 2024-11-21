#!/bin/sh

set -e

script_dir="$(cd "$(dirname "$0")" && echo "$(pwd -P)/")"
src_dir="$(dirname "$script_dir")"
cd "$src_dir"

# shellcheck source=scripts/version.sh
. "$script_dir"/version.sh

# defaults
image_name="tezos-"
image_version="latest"
# BUG ARCH is unset, so arch is always amd46 ;
# TODO if uname -m = arm64 then arm64 else amd64
# modified here https://gitlab.com/tezos/tezos/-/commit/6d586be487e309f8dfcbe012b5778d060c8784ab#70c8549d356f00d89b60c441efdea55e5ecc91fe
# https://gitlab.com/tezos/tezos/-/merge_requests/13627
# cf. scripts/pkg-common/install-opam.sh l.298 sq
arch=${ARCH:-amd64}
# Use the version of the CI images that corresponds to the state of the repo.
# The image will be fetched from 'ci_image_name' from 'scripts/version.sh'.
ci_image_version=${arch}--$(./images/image_tag.sh images/ci)
executables=$(cat script-inputs/released-executables)
commit_short_sha=$(git rev-parse --short HEAD)
variants="debug bare minimal"
docker_target="without-evm-artifacts"
rust_toolchain_image_name="us-central1-docker.pkg.dev/nl-gitlab-runner/protected-registry/tezos/tezos/rust-toolchain"
rust_toolchain_image_tag="master"
commit_datetime=$(git show -s --pretty=format:%ci HEAD)
commit_tag=$(git describe --tags --always)

# usage and help
usage() {
  cat << EOF

CUSTOMISED HELP MESSAGE FROM [create_docker_image.sh]

GCP_REGISTRY UNSET OR EMPTY BUG
    GCP_REGISTRY: $GCP_REGISTRY
    CI_IMAGE_NAME: $ci_image_name

UNSET ARCHITECTURE BUG
    CI_IMAGE_VERSION: $ci_image_version
    ARCH: $ARCH
    arch: $arch
    uname -m: $(uname -m)
EOF
}

usage
exit 1
