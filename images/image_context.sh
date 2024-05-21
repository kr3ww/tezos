#!/bin/sh

set -eu

images_dir="$(cd "$(dirname "$0")" && echo "$(pwd -P)/")"
src_dir="$(dirname "$images_dir")"

usage() {
  cat << EOT
Usage: $0 images/[image]

Copy the build context for [image] to a temporary directory and print
its path.

The build context will contain all the files in images/[image]. If
present, all paths in images/[image]/includes will be copied to the
root of the context. If there a name conflict between the files in
images/[image] and the paths listed in images/[image]/includes, the
this script will fail. To see the list of copied files, set the
environment variable VERBOSE.

Example. Assume 'images/foobar' contains:

  ./inputs
  ./includes
  ./my_script.sh

and the contents of 'images/foobar/include' is:

  ./scripts/version.sh

(paths in 'inputs' and 'includes' are relative the root of the
project)

Then the build context will contain:

  ./inputs
  ./includes
  ./my_script.sh
  ./version.sh
EOT
  exit 1
}

if [ "${1:-}" = "--help" ]; then
  usage
fi

# Paths in the 'inputs' and 'includes' files are relative to the root, so go there first.
cd "$src_dir"

image_directory="${1:-}"
if [ ! -f "${image_directory}/inputs" ]; then
  echo "Argument '${image_directory}' must be point to a directory in 'images/' containing an 'inputs' file." >&2
  exit 1
fi

build_context=$(mktemp -d)
cp_() {
  if [ -n "${VERBOSE:-}" ]; then
    cp -v "$@"
  else
    cp "$@"
  fi
}

cp_ -r "$image_directory"/* "$build_context"

# Same thing for includes.
if [ -f "${image_directory}/includes" ]; then
  while read -r include; do
    if [ -e "${build_context}/$(basename "$include")" ]; then
      echo "File '$include' from '${image_directory}/includes' would overwrite the file of the same name from '${image_directory}', bailing out." >&2
      rm -rf "$build_context"
      exit 1
    fi
    cp_ -r "$include" "$build_context"
  done < "${image_directory}/includes"
fi

echo "$build_context"
