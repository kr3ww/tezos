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

This script creates all the tezos/tezos build-deps images from the
file 'Dockerfile'. Each image corresponds to a target in that
file. The set of all targets are in the variable 'docker_images' from
'docker.sh'.

Each image is named 'image_base/\$f_image_target:image_tag'. If 'image_base' is
omitted, it defaults to 'tezos/opam-repository'. The tag 'image_tag'
will be on the form '[tag_suffix]--[targetarch]'. 'tag_suffix'
typically identifies the revision of the repository. If omitted,
'targetarch' defaults to 'amd64'.

Images are built with buildkit inline layer caching. When building,
caches are fetched from 'image_base/\$f_image_target/\$image_tag_cache'. The tag
'image_tag_cache' is on the form
'target[--tag_cache_suffix][--targetarch]'. 'tag_cache_suffix'
typically identifies an older revision of the repository.

If 'tag_extra' is given, images are aliased with
'image_base/\$f_image_target:image_tag_extra' and caches are also fetched from
that same name. The tag 'image_tag_extra' will be on the form
'target[--tag_extra][--targetarch]'. 'tag_extra' typically identifies
the sanitized branch name.

Finally, 'layer_targets', if supplied, should be a space-separated list
of targets to build. By default all valid targets are built, which are:

- $(echo "$docker_images" | sed "s/ /\n- /g")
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
  echo "### (cache from: ${f_image_name_cache})"
  if [ -n "$tag_extra" ]; then
    echo "### (cache from: ${f_image_name_extra})"
  fi
  echo

  # shellcheck disable=SC2046
  docker_build \
    --target="$f_image_target" \
    --build-arg BUILDKIT_INLINE_CACHE=1 \
    --cache-from="$f_image_name_cache" \
    $(if [ -n "$tag_extra" ]; then echo "--cache-from $f_image_name_extra"; fi) \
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
