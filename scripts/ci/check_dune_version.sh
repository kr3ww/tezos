#!/bin/sh

# Check that [base_images_dune_version], in ci/ci_version.sh, is the version of
# dune in the image this script runs in.
#
# The key of the dune caches of the CI contains that constant, so that two
# versions of dune never share a cache: each one ignores the files of the
# other, which then stay in the cache forever
# (https://gitlab.com/tezos/tezos/-/issues/8436). The constant is written by
# hand next to [base_images_tag], which selects the images: this script is
# what tells that one was changed without the other.
#
# It is run by the [sanity_dune_version] job, in an image at [base_images_tag],
# whenever ci/ci_version.sh changes.

set -eu

script_dir="$(cd "$(dirname "$0")" && echo "$(pwd -P)/")"
src_dir="$(dirname "$(dirname "$script_dir")")"

# shellcheck source=ci/ci_version.sh
. "$src_dir/ci/ci_version.sh"

expected="$base_images_dune_version"
actual="$(opam exec -- dune --version)"

if [ "$actual" != "$expected" ]; then
  cat >&2 << EOT
Error: ci/ci_version.sh says that the base images have dune $expected
(base_images_dune_version), but this image has dune $actual.

Set base_images_dune_version to $actual, next to the base_images_tag that
selects the images, then regenerate the CI configuration with 'make -C ci'.
Until then, the jobs of this branch write to the dune caches of dune $expected.
EOT
  exit 1
fi

echo "dune $actual, as recorded in ci/ci_version.sh."
