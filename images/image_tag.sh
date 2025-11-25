#!/bin/sh

set -eu

images_dir="$(cd "$(dirname "$0")" && echo "$(pwd -P)/")"
src_dir="$(dirname "$images_dir")"

usage() {
  cat << EOT
Usage: $0 images/[image] [base_image]

Compute tag for [image] based on its input committed or staged state.

Note that the tag of an image on changes if changes to its input are
staged or committed in git.

Example:
  $0 images/rust-toolchain/ [image name]

EOT
  exit 1
}

if [ "${1:-}" = "--help" ]; then
  usage
fi

# Paths in the 'inputs'  file are relative to the root, so go there first.
cd "$src_dir"

image_directory="${1:-}"
base_image="${2:-}"
if [ ! -f "${image_directory}/inputs" ]; then
  echo "Argument must be a path in 'images/' containing an 'inputs' file, i.e. one of:"
  find "${images_dir}" -mindepth 2 -maxdepth 2 -name inputs -exec dirname \{\} \; | while read -r image_dir; do
    echo "${image_dir#"${src_dir}"/}"
  done
  exit 1
fi

# Sanity check that each line in the image's inputs corresponds to an
# existing file or directory and its git status:
while read -r input; do
  if [ ! -e "$input" ]; then
    echo "${image_directory}/inputs: ${input} does not exist" >&2
    exit 1
  fi
  if ! git diff-files --quiet -- "$input"; then
    echo "Warning: ${image_directory}/inputs: ${input} has unstaged changes which will be ignored." >&2
  fi
done < "${image_directory}/inputs"

# the tag is the hash of this image's input which is the set of paths
# defined in images/${image_directory}/inputs. Requires wordsplitting
# on the inputs.
# shellcheck disable=SC2046
hash=$(git ls-files --stage -- $(cat "${image_directory}/inputs") | git hash-object --stdin)

# We compute the hash from the content of the image
# and the name of the base image passed as argument.
#
# If the base image is not provided we default to the hash of the inputs file
if [ -z "${base_image}" ]; then
  echo "$hash"
else
  echo "${hash} ${base_image}" | sha256sum | cut -d' ' -f1 | cut -c1-32
fi
