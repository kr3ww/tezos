#!/bin/bash
set -eu

# shellcheck source=./scripts/ci/data-encoding-release.sh
. ./scripts/ci/data-encoding-release.sh

# Adds export-ignore for each part of the repo that is not part of data-encoding
ignore="$(comm -2 -3 <(find . -maxdepth 1 | sed 's|^./||' | sort) <(sort "${data_encoding_source_content}"))"
for e in $ignore; do
  if ! [ "$e" = "." ] && ! [ "$e" = ".." ]; then
    echo "$e export-ignore" >> ./.gitattributes
  fi
done
