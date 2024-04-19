#!/bin/sh
set -eu

if [ "${TRACE:-}" ]; then set -x; fi

images_dir="$(cd "$(dirname "$0")" && echo "$(pwd -P)/")"
script_dir="$(dirname "$images_dir")/scripts"
repo_dir="$(dirname "$images_dir")"
cd "$repo_dir"

# shellcheck source=./images/opam-repository.inc.sh
. "$images_dir"/opam-repository.inc.sh

# shellcheck source=./scripts/version.sh
. "$script_dir"/version.sh

if [ "${1:-}" = "--help" ]; then
  cat << EOT
Usage: $0 [image_base [tag_suffix [tag_cache_suffix [tag_extra [targetarch [layer_targets]]]]]] [-- docker build args]

 - Catches are fetched from 'tag_cache_suffix' but images are not aliased to this tag (should thus point to e.g. master)
 - Catches are fetched from 'tag_extra' and images are aliased to this tag (should thus point to e.g. topic branches)

Creates all the tezos/tezos build-deps images from
'images/opam-repository/Dockerfile'. Each image corresponds to a
target in that file. The set of all targets are in the variable
'docker_images' of 'opam-repository.inc.sh'.

Each image is named 'image_base/image_target:image_tag'. If 'image_base' is
omitted, it defaults to 'tezos/opam-repository'. The tag 'image_tag'
will be on the form '[targetarch]--[tag_suffix]'. 'tag_suffix'
typically identifies an input hash. If omitted, 'targetarch' defaults
to 'amd64'.

Images use BuildKit inline layer caching. If 'tag_cache_suffix' is
supplied, then caches are fetched from
'image_base/image_target:image_tag_cache'. The tag 'image_tag_cache'
is set based on the target, the argument 'tag_cache_suffix' and the
architecture. It is on the form
'target[--tag_cache_suffix][--targetarch]'. 'tag_cache_suffix'
typically identifies an older input hash.

If 'tag_extra' is given, built images are also named
'image_base/image_target:image_tag_extra' and caches are also fetched
from that same name. The tag 'image_tag_extra' will be on the form
'target[--tag_extra][--targetarch]'. 'tag_extra' typically identifies
the sanitized branch name.

Finally, 'layer_targets', if supplied, should be a space-separated list
of targets to build. By default all valid targets are built, which are:

- $(echo "$docker_images" | sed "s/ /\n- /g")

EXAMPLES

With no argument, builds targets for amd64, tagged
[tezos/opam-repository/TARGET:amd64]. Caches are fetched from the
same tag:

  $ ./images/create_opam_repository_images.sh

We can parameterize the script to fetch caches from a CI build of the
build-deps images in a given branch. First, we use the same image base
as the tezos/tezos CI. The tag suffix is the input hash of the image
(as given by 'images/image_tag.sh'). The key is to set the 'tag_extra'
argument to the slugified version of the branch of interest -- here
'master'. Finally, we tag our image 'latest' and build only the two
first layers 'runtime-dependencies' and 'runtime-prebuild-dependencies':

  $ ./images/create_opam_repository_images.sh \\
        us-central1-docker.pkg.dev/nl-gitlab-runner/registry/tezos/tezos/opam-repository \\
        \$(./images/image_tag.sh images/opam-repository) \\
        master \\
        latest \\
        amd64 \\
        "runtime-dependencies runtime-prebuild-dependencies"
EOT
  exit 1
fi

if [ -n "${1:-}" ] && [ "${1:-}" != "--" ]; then
  image_base="$1"
  shift
fi
if [ -n "${1:-}" ] && [ "${1:-}" != "--" ]; then
  tag_suffix="$1"
  shift
fi
if [ -n "${1:-}" ] && [ "${1:-}" != "--" ]; then
  tag_cache_suffix="$1"
  shift
fi
if [ -n "${1:-}" ] && [ "${1:-}" != "--" ]; then
  tag_extra="$1"
  shift
fi
if [ -n "${1:-}" ] && [ "${1:-}" != "--" ]; then
  targetarch="$1"
  shift
fi
if [ -n "${1:-}" ] && [ "${1:-}" != "--" ]; then
  layer_targets="$1"
  shift
fi
if [ $# -gt 0 ] && [ "${1}" = "--" ]; then
  shift
fi

image_base="${image_base:-tezos/opam-repository}"
tag_suffix="${tag_suffix:-}"
tag_cache_suffix="${tag_cache_suffix:-}"
tag_extra="${tag_extra:-}"
targetarch="${targetarch:-amd64}"
layer_targets=${layer_targets-"$docker_images"}

build() {
  f_image_target="$1"
  shift

  f_image_tag=$(docker_tag "$targetarch" "$tag_suffix")
  f_image_tag_cache=$(docker_tag "$targetarch" "$tag_cache_suffix")
  f_image_tag_extra=$(docker_tag "$targetarch" "$tag_extra")

  f_image_name="${image_base}/${f_image_target}:${f_image_tag}"
  f_image_name_cache="${image_base}/${f_image_target}:${f_image_tag_cache}"
  f_image_name_extra="${image_base}/${f_image_target}:${f_image_tag_extra}"

  echo
  echo "### Building ${f_image_name} image ($(docker_cache_disabled_pp))"
  if [ -n "$tag_cache_suffix" ]; then
    echo "### (cache from: ${f_image_name_cache})"
  fi
  if [ -n "$tag_extra" ]; then
    echo "### (cache from: ${f_image_name_extra})"
  fi
  echo

  # shellcheck disable=SC2046
  docker_build \
    --target="$f_image_target" \
    --build-arg BUILDKIT_INLINE_CACHE=1 \
    $(if [ -n "$tag_cache_suffix" ]; then echo "--cache-from=$f_image_name_cache"; fi) \
    $(if [ -n "$tag_extra" ]; then echo "--cache-from=$f_image_name_extra"; fi) \
    --build-arg BUILD_IMAGE="alpine:${alpine_version}" \
    --build-arg OCAML_VERSION="${ocaml_version}" \
    --build-arg TARGETARCH="${targetarch}" \
    -t "$f_image_name" \
    $(if [ -n "$tag_extra" ]; then echo "-t $f_image_name_extra"; fi) \
    "images/opam-repository" \
    "$@"
}

for target in $layer_targets; do
  build "$target" "$@"
done
