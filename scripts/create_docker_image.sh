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

options=$(getopt -o h \
  -l help,image-name:,image-version:,ci-image-name:,ci-image-version:,executables:,commit-short-sha:,variants:,docker-target:,rust-toolchain-image-name:,rust-toolchain-image-tag:,commit-datetime:,commit-tag: -- "$@")
eval set - "$options"
# parse options and flags
while true; do
  case "$1" in
  --image-name)
    shift
    image_name="$1"
    ;;
  --image-version)
    shift
    image_version="$1"
    ;;
  --ci-image-name)
    shift
    ci_image_name="$1"
    ;;
  --ci-image-version)
    shift
    ci_image_version="$1"
    ;;
  --executables)
    shift
    executables="$1"
    ;;
  --commit-short-sha)
    shift
    commit_short_sha="$1"
    ;;
  --variants)
    shift
    variants="$1"
    for variant in $variants; do
      case "$variant" in
      debug | minimal | bare) ;;
      *)
        echo "Invalid variant '$variant'. Should be one of 'debug', 'minimal', or 'bare'. See --help."
        exit 1
        ;;
      esac
    done

    ;;
  --docker-target)
    shift
    docker_target="$1"
    ;;
  --rust-toolchain-image-name)
    shift
    rust_toolchain_image_name="$1"
    ;;
  --rust-toolchain-image-tag)
    shift
    rust_toolchain_image_tag="$1"
    ;;
  --commit-datetime)
    shift
    commit_datetime="$1"
    ;;
  --commit-tag)
    shift
    commit_tag="$1"
    ;;
  -h | --help)
    usage
    exit 1
    ;;
  --)
    # This artificial option is added by 'getopt' and is required to recognize
    # the end arguments.
    shift
    break
    ;;
  :) # If expected argument omitted:
    usage
    exit 1
    ;;
  *) # If unknown (any other) option:
    usage
    exit 1
    ;;
  esac
  shift
done

build_image_name="${image_name}build"

echo "Executables to include in Docker images:"
for executable in $executables; do
  echo "- $executable"
done

image_test="${ci_image_name}/build:${ci_image_version}"
if ! docker inspect --type=image "$image_test" > /dev/null 2>&1; then
  echo "CI image $image_test does not exist locally, attempt pull."
  # This pull is just to check whether the image exists
  # remotely. Although costly, it would've been pulled regardless in
  # the docker builds below.
  if ! docker pull "$image_test" > /dev/null 2>&1; then
    echo "Failed to pull CI image $image_test."
    echo "If you have modified any inputs to the CI images, then you have to rebuild them locally through ./images/create_ci_images.sh."
    exit 1
  fi
fi

echo "### Building tezos..."

docker build \
  --network host \
  -t "$build_image_name:$image_version" \
  -f build.Dockerfile \
  --target "$docker_target" \
  --cache-from "$build_image_name:$image_version" \
  --build-arg "BASE_IMAGE=$ci_image_name" \
  --build-arg "BASE_IMAGE_VERSION=build:$ci_image_version" \
  --build-arg "OCTEZ_EXECUTABLES=${executables}" \
  --build-arg "GIT_SHORTREF=${commit_short_sha}" \
  --build-arg "GIT_DATETIME=${commit_datetime}" \
  --build-arg "GIT_VERSION=${commit_tag}" \
  --build-arg "RUST_TOOLCHAIN_IMAGE_NAME=$rust_toolchain_image_name" \
  --build-arg "RUST_TOOLCHAIN_IMAGE_TAG=$rust_toolchain_image_tag" \
  "$src_dir"

echo "### Successfully built docker image: $build_image_name:$image_version"

for variant in $variants; do
  case "$variant" in
  debug)
    docker build \
      --network host \
      -t "${image_name}debug:$image_version" \
      --build-arg "BASE_IMAGE=$ci_image_name" \
      --build-arg "BASE_IMAGE_VERSION=runtime:$ci_image_version" \
      --build-arg "BASE_IMAGE_VERSION_NON_MIN=build:$ci_image_version" \
      --build-arg "BUILD_IMAGE=${build_image_name}" \
      --build-arg "BUILD_IMAGE_VERSION=${image_version}" \
      --build-arg "COMMIT_SHORT_SHA=${commit_short_sha}" \
      --target=debug \
      "$src_dir"

    echo "### Successfully built docker image: ${image_name}debug:$image_version"
    ;;

  bare)
    docker build \
      --network host \
      -t "${image_name}bare:$image_version" \
      --build-arg "BASE_IMAGE=$ci_image_name" \
      --build-arg "BASE_IMAGE_VERSION=runtime:$ci_image_version" \
      --build-arg "BASE_IMAGE_VERSION_NON_MIN=build:$ci_image_version" \
      --build-arg "BUILD_IMAGE=${build_image_name}" \
      --build-arg "BUILD_IMAGE_VERSION=${image_version}" \
      --build-arg "COMMIT_SHORT_SHA=${commit_short_sha}" \
      --target=bare \
      "$src_dir"

    echo "### Successfully built docker image: ${image_name}bare:$image_version"
    ;;

  minimal)
    docker build \
      --network host \
      -t "${image_name%?}:$image_version" \
      --build-arg "BASE_IMAGE=$ci_image_name" \
      --build-arg "BASE_IMAGE_VERSION=runtime:$ci_image_version" \
      --build-arg "BASE_IMAGE_VERSION_NON_MIN=build:$ci_image_version" \
      --build-arg "BUILD_IMAGE=${build_image_name}" \
      --build-arg "BUILD_IMAGE_VERSION=${image_version}" \
      --build-arg "COMMIT_SHORT_SHA=${commit_short_sha}" \
      --target=minimal \
      "$src_dir"

    echo "### Successfully built docker image: ${image_name%?}:$image_version"
    ;;
  esac
done
